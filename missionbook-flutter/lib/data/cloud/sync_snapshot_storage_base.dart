import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../application/cloud/sync_snapshot.dart';

const _domainBaselineFormat = 'mission-book-domain-baseline';
const _domainBaselineFormatVersion = 2;

Uint8List encodeDomainBaselineFile(StoredDomainBaseline baseline) {
  final json = {
    'format': _domainBaselineFormat,
    'formatVersion': _domainBaselineFormatVersion,
    'domain': baseline.domain.name,
    'version': baseline.version,
    'snapshot': baseline.snapshot.toJson(),
  };
  return GZipEncoder().encodeBytes(utf8.encode(canonicalJson(json)));
}

StoredDomainBaseline decodeDomainBaselineFile(Uint8List bytes) {
  final decoded = jsonDecode(
    utf8.decode(GZipDecoder().decodeBytes(bytes)),
  );
  if (decoded is! Map ||
      decoded['format'] != _domainBaselineFormat ||
      decoded['formatVersion'] != _domainBaselineFormatVersion ||
      decoded['version'] is! int ||
      decoded['snapshot'] is! Map) {
    throw const FormatException('本机分域同步基线文件格式无效');
  }
  final domain = SyncScopeCategory.tryParse(decoded['domain']);
  final version = decoded['version'] as int;
  if (domain == null || version < 1) {
    throw const FormatException('本机分域同步基线域或版本号无效');
  }
  final snapshot = SyncSnapshot.fromJson(
    Map<String, Object?>.from(decoded['snapshot'] as Map),
  );
  if (snapshot.domain != domain.name) {
    throw const FormatException('本机分域基线快照域标识不一致');
  }
  return StoredDomainBaseline(
    domain: domain,
    version: version,
    snapshot: snapshot,
  );
}

Uint8List encodePreSyncFile(SyncSnapshot snapshot) =>
    snapshot.encodeGzip();

SyncSnapshot decodePreSyncFile(Uint8List bytes) =>
    SyncSnapshot.decodeGzip(bytes);

/// 按业务域分区的本机同步基线（`domains/<domain>.json.gz`）与同步前快照（保留 5 份）。
abstract interface class SnapshotSyncFileStorage {
  Future<Map<SyncScopeCategory, StoredDomainBaseline>> readDomainBaselines();

  Future<void> saveDomainBaseline(StoredDomainBaseline baseline);

  Future<void> clearDomainBaseline(SyncScopeCategory domain);

  Future<void> clearAllBaselines();

  Future<LocalDiskUsage> diskUsage();

  Future<void> clearHistory();

  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots();

  Future<SyncSnapshot> readPreSyncSnapshot(String name);

  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot);

  /// 同步前快照清单中仍引用的附件键，用于避免启动清理删除可还原的原件。
  Future<Set<String>> preSyncAttachmentKeys();
}
