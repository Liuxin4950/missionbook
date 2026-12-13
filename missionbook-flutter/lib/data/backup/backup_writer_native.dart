import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../application/settings/device_settings_ports.dart';
import '../local/app_database.dart';

/// 原生平台内存与临时文件均可支撑更大的流式备份，总上限放宽到 4 GiB。
const maxBackupArchiveBytes = 4 * 1024 * 1024 * 1024;
const maxExpandedBackupArchiveBytes = 4 * 1024 * 1024 * 1024;

Future<AppDatabase> openBackupValidationDatabase() async =>
    AppDatabase(executor: NativeDatabase.memory());

typedef BackupTempDirectory = Future<Directory> Function();

/// 原生平台的流式包写入器：条目逐个追加到临时 ZIP，不把整包驻留内存。
abstract interface class BackupWriteSink {
  Future<void> addBytes(String entry, Uint8List bytes);

  /// 原生以文件流追加，`file` 直接交给压缩器按流读取。
  Future<void> addFile(String entry, File file);

  /// Web 才返回内存结果；原生没有内存整包语义。
  Future<Uint8List> finish();

  /// 原生返回临时包路径；Web 不支持。
  Future<String?> finishToPath();

  /// 结束打包并保存到用户位置；失败或取消时由 [discard] 清理临时文件。
  Future<String?> saveTo(AppDevice device, String fileName);

  /// 清理临时目录，可重复调用。
  Future<void> discard();
}

BackupWriteSink createBackupWriteSink() => NativeBackupWriteSink();

/// 把导出器填充的条目流式打包并保存；无论成功失败都清理临时文件。
Future<String?> writeBackup({
  required AppDevice device,
  required String fileName,
  required Future<void> Function(BackupWriteSink sink) fill,
}) async {
  final sink = createBackupWriteSink();
  try {
    await fill(sink);
    return await sink.saveTo(device, fileName);
  } finally {
    await sink.discard();
  }
}

class NativeBackupWriteSink implements BackupWriteSink {
  NativeBackupWriteSink({BackupTempDirectory? directory})
    : _directoryProvider = directory ?? getTemporaryDirectory;

  final BackupTempDirectory _directoryProvider;
  ZipFileEncoder? _encoder;
  Directory? _directory;
  String? _path;
  bool _closed = false;

  Future<ZipFileEncoder> _ensureEncoder() async {
    final existing = _encoder;
    if (existing != null) return existing;
    final root = await _directoryProvider();
    final directory = await root.createTemp('mission-book-backup-');
    _directory = directory;
    final path = '${directory.path}/backup-${const Uuid().v4()}.zip';
    final encoder = ZipFileEncoder();
    encoder.create(path);
    _path = path;
    _encoder = encoder;
    return encoder;
  }

  @override
  Future<void> addBytes(String entry, Uint8List bytes) async {
    if (_closed) throw StateError('备份包已经结束');
    final encoder = await _ensureEncoder();
    encoder.addArchiveFile(
      ArchiveFile.stream(entry, InputMemoryStream(bytes)),
    );
  }

  @override
  Future<void> addFile(String entry, File file) async {
    if (_closed) throw StateError('备份包已经结束');
    final encoder = await _ensureEncoder();
    await encoder.addFile(file, entry);
  }

  @override
  Future<Uint8List> finish() async =>
      throw UnsupportedError('原生导出请使用 finishToPath');

  @override
  Future<String?> finishToPath() async {
    final encoder = await _ensureEncoder();
    await _close(encoder);
    return _path;
  }

  @override
  Future<String?> saveTo(AppDevice device, String fileName) async {
    final path = await finishToPath();
    if (path == null) return null;
    try {
      return await device.saveBackupFile(File(path), fileName);
    } finally {
      await discard();
    }
  }

  Future<void> _close(ZipFileEncoder encoder) async {
    if (_closed) return;
    _closed = true;
    await encoder.close();
  }

  @override
  Future<void> discard() async {
    final encoder = _encoder;
    if (encoder != null) {
      try {
        await _close(encoder);
      } on Object catch (_) {
        // 清理阶段的关闭失败不覆盖原始导出错误，临时目录仍尝试删除。
      }
    }
    _encoder = null;
    _path = null;
    final directory = _directory;
    _directory = null;
    if (directory != null) await directory.delete(recursive: true);
  }
}