import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/attachments/attachment_file_service.dart';

AttachmentStore createImageStore() =>
    NativeAttachmentStore(applicationDirectory: getApplicationSupportDirectory);
ImageAttachmentPicker createImagePicker() => NativeImageAttachmentPicker();
FileAttachmentPicker createFilePicker() => NativeFileAttachmentPicker();

class NativeFileAttachmentPicker implements FileAttachmentPicker {
  @override
  Future<SelectedAttachment?> pick() async {
    final file = await FileSelectorPlatform.instance.openFile(
      confirmButtonText: '添加文件',
    );
    if (file == null) return null;
    return SelectedAttachment(
      fileName: file.name,
      mimeType: file.mimeType,
      byteLength: await file.length(),
      readBytes: () => _readSelectedFile(file),
    );
  }
}

Future<Uint8List> _readSelectedFile(XFile file) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (builder.length + chunk.length > AttachmentFileService.maxBytes) {
      throw ArgumentError('每个附件不能超过 20 MiB');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

/// Windows 使用已注册的官方选择器；Android 复用应用的 ACTION_OPEN_DOCUMENT 通道。
class NativeImageAttachmentPicker implements ImageAttachmentPicker {
  @override
  Future<SelectedAttachment?> pick() async {
    final file = await FileSelectorPlatform.instance.openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '图片',
          extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'],
          mimeTypes: ['image/*'],
        ),
      ],
      confirmButtonText: '添加图片',
    );
    if (file == null) return null;
    return SelectedAttachment(
      fileName: file.name,
      byteLength: await file.length(),
      readBytes: () => _readSelectedFile(file),
    );
  }
}

/// 只读写应用支持目录下的 attachments；测试传入独立临时目录。
class NativeAttachmentStore implements AttachmentStore {
  NativeAttachmentStore({required this.applicationDirectory});
  final Future<Directory> Function() applicationDirectory;

  Future<Directory> _root({bool create = false}) async {
    final base = await applicationDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}attachments');
    await _checkDirectory(root, create: create);
    return root;
  }

  Future<void> _checkDirectory(
    Directory directory, {
    required bool create,
  }) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.link ||
        (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.directory)) {
      throw StateError('图片目录异常，已停止访问');
    }
    if (create && type == FileSystemEntityType.notFound) {
      await directory.create(recursive: true);
    }
  }

  Future<File> _file(String key, {bool createDirectory = false}) async {
    final parts = validateAttachmentKey(key);
    final root = await _root(create: createDirectory);
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}${parts[1]}',
    );
    await _checkDirectory(directory, create: createDirectory);
    final file = File('${directory.path}${Platform.pathSeparator}${parts[2]}');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw StateError('图片文件异常，已停止访问');
    }
    return file;
  }

  @override
  Future<void> writeNew(String storageKey, Uint8List bytes) async {
    final file = await _file(storageKey, createDirectory: true);
    // 先以原子排他方式占住正式键，再写同目录临时文件并改名覆盖占位文件：
    // 并发写同一键只有一个成功，半截内容也不会以正式键暴露。
    await file.create(exclusive: true);
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // 临时文件由启动后的过期 .part 清理回收。
      }
      try {
        if (await file.exists() && await file.length() == 0) {
          await file.delete();
        }
      } catch (_) {
        // 清理占位文件失败时保留原状，避免误删其他内容。
      }
      rethrow;
    }
  }

  @override
  Future<Uint8List> read(String storageKey) async {
    final file = await _file(storageKey);
    if (!await file.exists()) throw StateError('图片文件已缺失，请检查备份或原始材料');
    if (await file.length() > AttachmentFileService.maxBytes) {
      throw StateError('图片文件大小异常');
    }
    return file.readAsBytes();
  }

  @override
  Future<void> delete(String storageKey) async {
    final file = await _file(storageKey);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<Set<String>> listKeys() async {
    final root = await _root();
    if (!await root.exists()) return {};
    final keys = <String>{};
    final staleParts = <File>[];
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    // 不跟随符号链接，也不递归删除目录；仅返回本应用生成的合法文件键。
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      if (entry.path.endsWith('.part')) {
        try {
          final modified = await entry.lastModified();
          if (modified.isBefore(cutoff)) staleParts.add(entry);
        } catch (_) {
          // 读取时间失败时不处理该文件。
        }
        continue;
      }
      final relative = entry.path
          .substring(root.path.length + 1)
          .replaceAll('\\', '/');
      final key = 'attachments/$relative';
      try {
        validateAttachmentKey(key);
        keys.add(key);
      } on ArgumentError {
        // 不认识的文件保留，避免清理意外扩展到其他内容。
      }
    }
    for (final stale in staleParts) {
      try {
        await stale.delete();
      } catch (_) {
        // 过期临时文件删除失败不影响已识别键。
      }
    }
    return keys;
  }
}
