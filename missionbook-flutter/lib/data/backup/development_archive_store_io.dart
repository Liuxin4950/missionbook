import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'development_archive_store.dart';
import 'development_backup.dart';

DevelopmentArchiveStore createDevelopmentArchiveStore() =>
    IoDevelopmentArchiveStore();

/// 归档落在 `<应用支持目录>/development-archives/<backupId>/`。
/// 先写临时目录再整体改名，失败时不会留下半份归档覆盖旧结果。
class IoDevelopmentArchiveStore implements DevelopmentArchiveStore {
  IoDevelopmentArchiveStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  static final _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');
  static const _archiveRoot = 'development-archives';
  static const _sessionEntryPrefix = 'development/sessions/';

  @override
  bool get supportsWrite => true;

  @override
  Future<int> writeArchives(
    DevelopmentArchive archive,
    Map<String, Uint8List> files,
  ) async {
    if (!_safeId.hasMatch(archive.backupId)) {
      throw const FormatException('开发归档标识无效');
    }
    final root = '${(await _directory()).path}/$_archiveRoot';
    final target = Directory('$root/${archive.backupId}');
    final staging = Directory('${target.path}.tmp-${const Uuid().v4()}');
    try {
      await staging.create(recursive: true);
      final expected = {
        for (final session in archive.sessions) session.entry: session,
      };
      for (final entry in files.entries) {
        if (entry.key != developmentManifestEntry &&
            !entry.key.startsWith(_sessionEntryPrefix)) {
          throw FormatException('开发归档条目名称无效：${entry.key}');
        }
        if (entry.key.contains('..') || entry.key.contains('\\')) {
          throw FormatException('开发归档条目名称无效：${entry.key}');
        }
        final session = expected[entry.key];
        if (session != null && entry.value.length != session.bytes) {
          throw FormatException('开发归档字节数与清单不一致：${session.sessionId}');
        }
        final file = File('${staging.path}/${entry.key}');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value, flush: true);
      }
      // 清单中的会话必须都有实际 ZIP，缺一即整批回滚。
      for (final entry in expected.keys) {
        if (!files.containsKey(entry)) {
          throw FormatException('开发归档缺少会话文件：$entry');
        }
      }
      // 同一备份重复导入时保留旧归档。只有全量写入完成才使新目录可见。
      final destination = await target.exists()
          ? '${target.path}-${const Uuid().v4()}'
          : target.path;
      await staging.rename(destination);
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
    return archive.sessions.length;
  }
}
