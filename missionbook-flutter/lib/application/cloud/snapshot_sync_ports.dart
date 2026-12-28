import 'dart:convert';
import 'dart:typed_data';

import 'sync_preferences.dart';
import 'three_way_merge.dart';
import 'sync_snapshot.dart';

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

class RemoteSnapshotHead {
  const RemoteSnapshotHead({
    required this.version,
    required this.sha256,
    required this.size,
    required this.schemaVersion,
    required this.schemaFingerprint,
    required this.deviceId,
    required this.createdAt,
  });

  final int version;
  final String sha256;
  final int size;
  final int schemaVersion;
  final String schemaFingerprint;
  final String deviceId;
  final DateTime createdAt;
}

class SyncBinding {
  const SyncBinding({required this.server, required this.account});
  final String server;
  final String account;

  String encode() => '$server\u0000$account';
}

class StoredBaseline {
  StoredBaseline({
    required this.version,
    required this.snapshot,
    Set<SyncScopeCategory>? syncedScopes,
  }) : syncedScopes = Set.unmodifiable(
         syncedScopes ?? SyncScope.all.categories,
       );

  final int version;

  /// 记录对应版本上的完整云端快照（含本机未勾选类别的云端原样，供未变更时免下载复用）。
  final SyncSnapshot snapshot;

  /// 上次完成同步且仍在持续跟踪的业务类别；取消勾选后重新勾选的类别不在此集合中，
  /// 下次合并时按无基线安全并集合并，避免把离线改动误判为删除。
  final Set<SyncScopeCategory> syncedScopes;

  StoredBaseline copyWith({
    int? version,
    SyncSnapshot? snapshot,
    Set<SyncScopeCategory>? syncedScopes,
  }) => StoredBaseline(
    version: version ?? this.version,
    snapshot: snapshot ?? this.snapshot,
    syncedScopes: syncedScopes ?? this.syncedScopes,
  );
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

class PendingUpload {
  const PendingUpload({
    required this.uploadId,
    required this.baseVersion,
    required this.sha256,
    this.createdAtMillis,
  });

  final String uploadId;
  final int baseVersion;
  final String sha256;
  final int? createdAtMillis;

  Map<String, Object?> toJson() => {
    'uploadId': uploadId,
    'baseVersion': baseVersion,
    'sha256': sha256,
    if (createdAtMillis != null) 'createdAtMillis': createdAtMillis,
  };

  static PendingUpload? tryFromJson(String? raw) {
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map &&
          decoded['uploadId'] is String &&
          decoded['baseVersion'] is int &&
          decoded['sha256'] is String) {
        return PendingUpload(
          uploadId: decoded['uploadId'] as String,
          baseVersion: decoded['baseVersion'] as int,
          sha256: decoded['sha256'] as String,
          createdAtMillis: decoded['createdAtMillis'] is int
              ? decoded['createdAtMillis'] as int
              : null,
        );
      }
    } catch (_) {
      // 无效待确认上传元数据直接忽略。
    }
    return null;
  }
}

/// 云端快照与附件接口（HTTP 实现位于 data 层）。
abstract interface class SnapshotSyncRemote {
  Future<RemoteSnapshotHead?> headSnapshot(String accessToken);

  Future<Uint8List> downloadSnapshot(String accessToken, int version);

  /// 返回 null 表示 baseVersion 落后（409），由调用方重新拉取合并。
  Future<RemoteSnapshotHead?> uploadSnapshot(
    String accessToken, {
    required int baseVersion,
    required String uploadId,
    required String deviceId,
    required Uint8List bytes,
    required SyncSnapshot snapshot,
  });

  Future<bool> hasFile(String accessToken, String sha256);

  Future<Uint8List> downloadFile(String accessToken, String sha256);

  Future<void> uploadFile(String accessToken, String sha256, Uint8List bytes);
}

/// 本机快照采集、基线/同步前快照、隔离校验、增量应用与附件存储。
abstract interface class SnapshotSyncStore {
  Future<void> initialize();

  Future<SyncBinding?> readBinding();

  Future<void> bind(String server, String account);

  Future<void> unbind();

  Future<int?> readLastSuccessAt();

  Future<void> writeLastSuccessAt(DateTime at);

  Future<int> readPendingConflictCount();

  Future<void> writePendingConflictCount(int count);

  Future<StoredBaseline?> readBaseline();

  Future<void> saveBaseline(StoredBaseline baseline);

  Future<void> clearBaseline();

  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots();

  Future<SyncSnapshot> readPreSyncSnapshot(String name);

  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot);

  Future<CapturedLocalSnapshot> captureLocalSnapshot();

  Future<bool> hasLocalChanges(
    SyncSnapshot baseline, {
    SyncScope scope = SyncScope.all,
  });

  /// 当前本机同步表的聚合摘要（不读取附件字节），仅覆盖 [scope] 内的类别。
  Future<String> localContentDigest({SyncScope scope = SyncScope.all});

  Stream<void> get localChanges;

  Future<String> localFingerprint();

  Future<MergeResult> validateMerge(
    MergeResult merge, {
    required List<SnapshotAttachment> attachments,
    List<SnapshotAttachment>? remoteAttachments,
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

  Future<PendingUpload?> readPendingUpload();

  Future<void> savePendingUpload(PendingUpload? upload);
}
