import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';
import 'sync_snapshot_storage_base.dart';

SnapshotSyncFileStorage createSnapshotSyncFileStorage() =>
    IoSnapshotSyncFileStorage();

/// 原生平台把按域基线与同步前快照放在应用支持目录的 `cloud_sync/` 下。
class IoSnapshotSyncFileStorage implements SnapshotSyncFileStorage {
  IoSnapshotSyncFileStorage({
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;

  static const _legacyBaselineName = 'base.json.gz';
  static const _domainsDirectory = 'domains';
  static const _preSyncDirectory = 'pre-sync';
  static const _retainedPreSync = 5;
  static final _preSyncName = RegExp(r'^presync-(\d+)(?:-\d+)?\.json\.gz$');

  Future<Directory> _root({bool create = false}) async {
    final base = await _directory();
    final root = Directory(
      '${base.path}${Platform.pathSeparator}cloud_sync',
    );
    if (create) await root.create(recursive: true);
    return root;
  }

  Future<Directory> _domainsDir({bool create = false}) async {
    final root = await _root(create: create);
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}$_domainsDirectory',
    );
    if (create) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _domainBaselineFile(
    SyncScopeCategory domain, {
    bool create = false,
  }) async {
    final dir = await _domainsDir(create: create);
    return File('${dir.path}${Platform.pathSeparator}${domain.name}.json.gz');
  }

  Future<File> _legacyBaselineFile() async {
    final root = await _root();
    return File('${root.path}${Platform.pathSeparator}$_legacyBaselineName');
  }

  Future<Directory> _preSyncDirectoryPath({bool create = false}) async {
    final root = await _root(create: create);
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}$_preSyncDirectory',
    );
    if (create) await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<Map<SyncScopeCategory, StoredDomainBaseline>>
  readDomainBaselines() async {
    final dir = await _domainsDir();
    if (!await dir.exists()) return const {};
    final baselines = <SyncScopeCategory, StoredDomainBaseline>{};
    for (final domain in SyncScopeCategory.values) {
      final file = File(
        '${dir.path}${Platform.pathSeparator}${domain.name}.json.gz',
      );
      if (!await file.exists()) continue;
      try {
        final decoded = decodeDomainBaselineFile(await file.readAsBytes());
        if (decoded.domain != domain) {
          throw const FormatException('本机分域基线文件名与内容域不一致');
        }
        baselines[domain] = decoded;
      } on FormatException {
        rethrow;
      } catch (_) {
        throw const FormatException('本机同步基线文件损坏或无法读取');
      }
    }
    return baselines;
  }

  @override
  Future<void> saveDomainBaseline(StoredDomainBaseline baseline) async {
    final file = await _domainBaselineFile(baseline.domain, create: true);
    await _writeAtomic(file, encodeDomainBaselineFile(baseline));
  }

  @override
  Future<void> clearDomainBaseline(SyncScopeCategory domain) async {
    final file = await _domainBaselineFile(domain);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> clearAllBaselines() async {
    final dir = await _domainsDir();
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) await entity.delete();
      }
    }
    final legacy = await _legacyBaselineFile();
    if (await legacy.exists()) await legacy.delete();
  }

  @override
  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots() async {
    final dir = await _preSyncDirectoryPath();
    if (!await dir.exists()) return const [];
    final infos = <PreSyncSnapshotInfo>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final match = _preSyncName.firstMatch(name);
      if (match == null) continue;
      final millis = int.tryParse(match.group(1)!);
      if (millis == null) continue;
      infos.add(
        PreSyncSnapshotInfo(
          name: name,
          savedAt: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
        ),
      );
    }
    infos.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return infos;
  }

  @override
  Future<SyncSnapshot> readPreSyncSnapshot(String name) async {
    if (!_preSyncName.hasMatch(name)) {
      throw const FormatException('同步前快照名称无效');
    }
    final dir = await _preSyncDirectoryPath();
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    if (!await file.exists()) {
      throw StateError('同步前快照不存在');
    }
    return decodePreSyncFile(await file.readAsBytes());
  }

  @override
  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot) async {
    final dir = await _preSyncDirectoryPath(create: true);
    var millis = _clock().toUtc().millisecondsSinceEpoch;
    while (true) {
      final name = 'presync-$millis.json.gz';
      final target = File('${dir.path}${Platform.pathSeparator}$name');
      if (!await target.exists()) {
        await _writeAtomic(target, encodePreSyncFile(snapshot));
        await _prune(dir);
        return name;
      }
      millis++;
    }
  }

  Future<void> _prune(Directory dir) async {
    final files = <({File file, int millis})>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final match = _preSyncName.firstMatch(name);
      final millis = match == null ? null : int.tryParse(match.group(1)!);
      if (millis == null) continue;
      files.add((file: entity, millis: millis));
    }
    files.sort((a, b) => b.millis.compareTo(a.millis));
    for (final item in files.skip(_retainedPreSync)) {
      try {
        await item.file.delete();
      } catch (_) {
        // 清理失败不影响本次保存，下次保存继续轮转。
      }
    }
  }

  @override
  Future<LocalDiskUsage> diskUsage() async {
    final dir = await _preSyncDirectoryPath();
    final domainsDir = await _domainsDir();
    final legacy = await _legacyBaselineFile();
    final files = <File>[
      if (await legacy.exists()) legacy,
      if (await domainsDir.exists())
        await for (final entity in domainsDir.list(followLinks: false))
          if (entity is File) entity,
      for (final item in await listPreSyncSnapshots())
        File.fromUri(dir.uri.resolve(item.name)),
    ];
    var bytes = 0;
    for (final file in files) {
      bytes += await file.length();
    }
    final support = await _directory();
    final total = await _measureDirectory(support.path);
    return (total: total, historyBytes: bytes, historyCount: files.length);
  }

  @override
  Future<void> clearHistory() async {
    final dir = await _preSyncDirectoryPath();
    for (final item in await listPreSyncSnapshots()) {
      await File.fromUri(dir.uri.resolve(item.name)).delete();
    }
    await clearAllBaselines();
  }

  @override
  Future<Set<String>> preSyncAttachmentKeys() async {
    final dir = await _preSyncDirectoryPath();
    if (!await dir.exists()) return const {};
    final keys = <String>{};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!_preSyncName.hasMatch(name)) continue;
      try {
        final snapshot = decodePreSyncFile(await entity.readAsBytes());
        keys.addAll(snapshot.attachments.map((attachment) => attachment.key));
      } catch (_) {
        // 损坏的同步前快照不参与附件保留，避免阻止清理。
      }
    }
    return keys;
  }

  Future<void> _writeAtomic(File target, Uint8List bytes) async {
    final parent = target.parent;
    await parent.create(recursive: true);
    final temp = File(
      '${target.path}.${const Uuid().v4()}.tmp',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // 临时文件失败清理忽略，不影响原文件。
      }
      rethrow;
    }
  }
}

/// 独立线程统计应用支持目录下的普通文件。绝不跟随指向用户项目的链接。
Future<int?> _measureDirectory(String path) => Isolate.run(() {
  var bytes = 0;
  try {
    for (final entity
        in Directory(path).listSync(recursive: true, followLinks: false)) {
      if (entity is File) bytes += entity.lengthSync();
    }
    return bytes;
  } on FileSystemException {
    return null;
  }
});
