import 'dart:convert';
import 'dart:typed_data';

import 'sync_preferences.dart';
import 'sync_snapshot.dart';
import 'three_way_merge.dart';

class SnapshotSyncException implements Exception {
  const SnapshotSyncException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SnapshotSyncBindingConflictException extends SnapshotSyncException {
  const SnapshotSyncBindingConflictException(super.message);
}

class SnapshotSyncLocalChangedException extends SnapshotSyncException {
  const SnapshotSyncLocalChangedException(super.message);
}

class SnapshotSyncSchemaMismatchException extends SnapshotSyncException {
  const SnapshotSyncSchemaMismatchException(super.message);
}

/// 当前有助手/导入等前台操作，延后到稍后自动重试；未开始停止或写入。
class SnapshotSyncDeferredException extends SnapshotSyncException {
  const SnapshotSyncDeferredException(super.message);
}

/// 单个业务域的云端最新版本与历史占用元数据。
class RemoteDomainHead {
  const RemoteDomainHead({
    required this.domain,
    required this.version,
    required this.sha256,
    required this.size,
    required this.schemaVersion,
    required this.schemaFingerprint,
    required this.deviceId,
    required this.createdAt,
    this.historyCount = 1,
    int? historyBytes,
  }) : historyBytes = historyBytes ?? size;

  final SyncScopeCategory domain;
  final int version;
  final String sha256;
  final int size;
  final int schemaVersion;
  final String schemaFingerprint;
  final String deviceId;
  final DateTime createdAt;
  final int historyCount;
  final int historyBytes;
}

/// 云端模型配置域状态摘要（仅元数据，绝不含密钥载荷）。
class RemoteModelConfigSummary {
  const RemoteModelConfigSummary({
    required this.enabled,
    required this.version,
  });

  static const empty = RemoteModelConfigSummary(enabled: false, version: 0);

  final bool enabled;
  final int version;
}

/// 云端统一同步头视图：一次请求获取 6 个业务域最新状态、去重附件占用与模型配置摘要。
class RemoteSyncHead {
  RemoteSyncHead({
    required Map<SyncScopeCategory, RemoteDomainHead> domains,
    this.fileBytes = 0,
    this.modelConfig = RemoteModelConfigSummary.empty,
  }) : domains = Map.unmodifiable(domains);

  static const empty = RemoteSyncHead._empty();

  const RemoteSyncHead._empty()
    : domains = const {},
      fileBytes = 0,
      modelConfig = RemoteModelConfigSummary.empty;

  final Map<SyncScopeCategory, RemoteDomainHead> domains;
  final int fileBytes;
  final RemoteModelConfigSummary modelConfig;

  bool get isEmpty => domains.isEmpty;

  int get totalSnapshotBytes =>
      domains.values.fold<int>(0, (sum, head) => sum + head.historyBytes);

  int get totalDiskBytes => totalSnapshotBytes + fileBytes;
}

/// 单次多域原子提交中单个业务域的上传负载。
class DomainCommitPayload {
  const DomainCommitPayload({
    required this.domain,
    required this.baseVersion,
    required this.sha256,
    required this.bytes,
    required this.snapshot,
  });

  final SyncScopeCategory domain;
  final int baseVersion;
  final String sha256;
  final Uint8List bytes;
  final SyncSnapshot snapshot;
}

/// 单事务多域原子提交响应。
class DomainCommitResult {
  DomainCommitResult({
    required Map<SyncScopeCategory, RemoteDomainHead> committed,
    required this.head,
  }) : committed = Map.unmodifiable(committed);

  final Map<SyncScopeCategory, RemoteDomainHead> committed;
  final RemoteSyncHead head;
}

class SyncBinding {
  const SyncBinding({required this.server, required this.account});
  final String server;
  final String account;

  String encode() => '$server\u0000$account';
}

/// 单个业务域的本机同步基线（未勾选的域不保留基线，零磁盘占用）。
class StoredDomainBaseline {
  const StoredDomainBaseline({
    required this.domain,
    required this.version,
    required this.snapshot,
  });

  final SyncScopeCategory domain;
  final int version;
  final SyncSnapshot snapshot;
}

class PreSyncSnapshotInfo {
  const PreSyncSnapshotInfo({required this.name, required this.savedAt});
  final String name;
  final DateTime savedAt;
}

class CapturedLocalSnapshot {
  const CapturedLocalSnapshot({
    required this.snapshot,
    required this.fingerprint,
  });
  final SyncSnapshot snapshot;
  final String fingerprint;
}

class ApplySyncResult {
  const ApplySyncResult({required this.changedRows});
  final int changedRows;
}

/// 待确认的多域原子提交元数据，用于在响应丢失后复用同一 `commitId` 幂等重试。
class PendingDomainCommit {
  PendingDomainCommit({
    required this.commitId,
    required Map<SyncScopeCategory, int> domainBaseVersions,
    required Map<SyncScopeCategory, String> domainDigests,
    required this.createdAtMillis,
  }) : domainBaseVersions = Map.unmodifiable(domainBaseVersions),
       domainDigests = Map.unmodifiable(domainDigests);

  final String commitId;
  final Map<SyncScopeCategory, int> domainBaseVersions;
  final Map<SyncScopeCategory, String> domainDigests;
  final int createdAtMillis;

  Map<String, Object?> toJson() => {
    'commitId': commitId,
    'domainBaseVersions': {
      for (final entry in domainBaseVersions.entries)
        entry.key.name: entry.value,
    },
    'domainDigests': {
      for (final entry in domainDigests.entries) entry.key.name: entry.value,
    },
    'createdAtMillis': createdAtMillis,
  };

  static PendingDomainCommit? tryFromJson(String? raw) {
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final commitId = decoded['commitId'];
      final rawVersions = decoded['domainBaseVersions'];
      final rawDigests = decoded['domainDigests'];
      final createdAtMillis = decoded['createdAtMillis'];
      if (commitId is! String ||
          commitId.isEmpty ||
          rawVersions is! Map ||
          rawDigests is! Map ||
          createdAtMillis is! int) {
        return null;
      }
      final versions = <SyncScopeCategory, int>{};
      for (final entry in rawVersions.entries) {
        final domain = SyncScopeCategory.tryParse(entry.key);
        final version = entry.value;
        if (domain == null || version is! int || version < 0) return null;
        versions[domain] = version;
      }
      final digests = <SyncScopeCategory, String>{};
      for (final entry in rawDigests.entries) {
        final domain = SyncScopeCategory.tryParse(entry.key);
        final digest = entry.value;
        if (domain == null || digest is! String || digest.isEmpty) return null;
        digests[domain] = digest;
      }
      if (versions.isEmpty || versions.length != digests.length) return null;
      return PendingDomainCommit(
        commitId: commitId,
        domainBaseVersions: versions,
        domainDigests: digests,
        createdAtMillis: createdAtMillis,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 统一云端分域同步与附件接口（HTTP 实现位于 data 层，对应 `/api/v2/sync`）。
abstract interface class SnapshotSyncRemote {
  Future<RemoteSyncHead> headDomains(String accessToken);

  Future<Uint8List> downloadDomainSnapshot(
    String accessToken,
    SyncScopeCategory domain,
    int version,
  );

  /// 单事务多域原子提交；返回 `null` 表示至少一个目标域版本落后（409），由调用方重新拉取合并。
  Future<DomainCommitResult?> commitDomains(
    String accessToken, {
    required String commitId,
    required String deviceId,
    required int schemaVersion,
    required String schemaFingerprint,
    Map<SyncScopeCategory, DomainCommitPayload> domains = const {},
    Map<SyncScopeCategory, int> pruneDomains = const {},
    bool cleanup = false,
  });

  Future<bool> hasFile(String accessToken, String sha256);

  Future<Uint8List> downloadFile(String accessToken, String sha256);

  Future<void> uploadFile(String accessToken, String sha256, Uint8List bytes);
}

/// 本机快照采集、按域基线/同步前快照、单侧隔离校验、增量应用与附件存储。
abstract interface class SnapshotSyncStore {
  Future<void> initialize();

  Future<SyncBinding?> readBinding();

  Future<void> bind(String server, String account);

  Future<void> unbind();

  Future<int?> readLastSuccessAt();

  Future<void> writeLastSuccessAt(DateTime at);

  Future<int> readPendingConflictCount();

  Future<void> writePendingConflictCount(int count);

  Future<Map<SyncScopeCategory, StoredDomainBaseline>> readDomainBaselines();

  Future<void> saveDomainBaseline(StoredDomainBaseline baseline);

  Future<void> clearDomainBaseline(SyncScopeCategory domain);

  Future<void> clearAllBaselines();

  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots();

  Future<SyncSnapshot> readPreSyncSnapshot(String name);

  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot);

  Future<CapturedLocalSnapshot> captureLocalSnapshot();

  Future<bool> hasLocalDomainChanges(
    Map<SyncScopeCategory, StoredDomainBaseline> baselines, {
    required SyncScope scope,
  });

  /// 当前本机同步表的聚合摘要（不读取附件字节），仅覆盖 [scope] 内的类别。
  Future<String> localContentDigest({SyncScope scope = SyncScope.all});

  Stream<void> get localChanges;

  Future<String> localFingerprint();

  Future<MergeResult> validateMerge(
    MergeResult merge, {
    required List<SnapshotAttachment> attachments,
  });

  Future<ApplySyncResult> applyMerged(
    MergeResult merge, {
    required String expectedLocalFingerprint,
    required SyncSnapshot preSyncSnapshot,
  });

  Future<void> restorePreSyncSnapshot(SyncSnapshot snapshot);

  Future<bool> hasAttachment(String key);

  Future<Uint8List> readAttachment(String key);

  Future<void> writeAttachment(SnapshotAttachment attachment, Uint8List bytes);

  Future<Set<String>> preservedAttachmentKeys();

  Future<PendingDomainCommit?> readPendingCommit();

  Future<void> savePendingCommit(PendingDomainCommit? commit);
}
