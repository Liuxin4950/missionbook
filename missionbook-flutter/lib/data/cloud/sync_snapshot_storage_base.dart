import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';

const _baselineFormat = 'mission-book-sync-baseline';
const _baselineFormatVersion = 1;

Uint8List encodeBaselineFile(StoredBaseline baseline) {
  final scopes = [
    for (final category in SyncScopeCategory.values)
      if (baseline.syncedScopes.contains(category)) category.name,
  ];
  final json = {
    'format': _baselineFormat,
    'formatVersion': _baselineFormatVersion,
    'version': baseline.version,
    'syncedScopes': scopes,
    'snapshot': baseline.snapshot.toJson(),
  };
  return GZipEncoder().encodeBytes(utf8.encode(canonicalJson(json)));
}

StoredBaseline decodeBaselineFile(Uint8List bytes) {
  final decoded = jsonDecode(
    utf8.decode(GZipDecoder().decodeBytes(bytes)),
  );
  if (decoded is! Map ||
      decoded['format'] != _baselineFormat ||
      decoded['formatVersion'] != _baselineFormatVersion ||
      decoded['version'] is! int ||
      decoded['snapshot'] is! Map) {
    throw const FormatException('本机同步基线文件格式无效');
  }
  final rawScopes = decoded['syncedScopes'];
  final Set<SyncScopeCategory> syncedScopes;
  if (rawScopes is List) {
    syncedScopes = {
      for (final item in rawScopes) ?SyncScopeCategory.tryParse(item),
    };
  } else {
    // 兼容旧版未写入 syncedScopes 的基线文件：视为全量跟踪。
    syncedScopes = SyncScope.all.categories;
  }
  return StoredBaseline(
    version: decoded['version'] as int,
    syncedScopes: syncedScopes,
    snapshot: SyncSnapshot.fromJson(
      Map<String, Object?>.from(decoded['snapshot'] as Map),
    ),
  );
}

Uint8List encodePreSyncFile(SyncSnapshot snapshot) =>
    snapshot.encodeGzip();

SyncSnapshot decodePreSyncFile(Uint8List bytes) =>
    SyncSnapshot.decodeGzip(bytes);

/// 基线（base.json.gz）与同步前快照（保留 5 份）的本机文件存储。
abstract interface class SnapshotSyncFileStorage {
  Future<StoredBaseline?> readBaseline();

  Future<void> saveBaseline(StoredBaseline baseline);

  Future<void> clearBaseline();
  Future<LocalDiskUsage> diskUsage();
  Future<void> clearHistory();

  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots();

  Future<SyncSnapshot> readPreSyncSnapshot(String name);

  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot);

  /// 同步前快照清单中仍引用的附件键，用于避免启动清理删除可还原的原件。
  Future<Set<String>> preSyncAttachmentKeys();
}
