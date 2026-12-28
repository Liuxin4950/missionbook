import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import 'cloud_account_models.dart';
import 'model_config_sync_service.dart';
import 'snapshot_sync_ports.dart';
import 'sync_catalog.dart';
import 'sync_conflict_view.dart';
import 'sync_preferences.dart';
import 'sync_snapshot.dart';
import 'three_way_merge.dart';

typedef CloudAuthorizedRunner =
    Future<T> Function<T>(Future<T> Function(String accessToken) action);

typedef SnapshotApplyGuard = Future<T> Function<T>(Future<T> Function() action);

class SyncRunResult {
  const SyncRunResult({
    required this.added,
    required this.updated,
    required this.conflicts,
    required this.applied,
    required this.uploaded,
    required this.changed,
  });

  final int added;
  final int updated;
  final int conflicts;
  final bool applied;
  final bool uploaded;
  final bool changed;

  bool get hasConflicts => conflicts > 0;
}

class _MergeAttempt {
  const _MergeAttempt({
    required this.scope,
    required this.remoteHead,
    required this.remoteSnapshot,
    required this.baseline,
    required this.localCaptured,
    required this.localDataset,
    required this.remoteDataset,
    required this.mergeResult,
    required this.localAttachments,
    required this.remoteAttachments,
    required this.enabledAttachments,
  });

  final SyncScope scope;
  final RemoteSnapshotHead? remoteHead;
  final SyncSnapshot? remoteSnapshot;
  final StoredBaseline? baseline;
  final CapturedLocalSnapshot localCaptured;
  final SyncDataset localDataset;
  final SyncDataset remoteDataset;
  final MergeResult mergeResult;
  final List<SnapshotAttachment> localAttachments;
  final List<SnapshotAttachment> remoteAttachments;
  final List<SnapshotAttachment> enabledAttachments;

  _MergeAttempt copyWith({
    MergeResult? mergeResult,
    List<SnapshotAttachment>? localAttachments,
    List<SnapshotAttachment>? remoteAttachments,
    List<SnapshotAttachment>? enabledAttachments,
  }) => _MergeAttempt(
    scope: scope,
    remoteHead: remoteHead,
    remoteSnapshot: remoteSnapshot,
    baseline: baseline,
    localCaptured: localCaptured,
    localDataset: localDataset,
    remoteDataset: remoteDataset,
    mergeResult: mergeResult ?? this.mergeResult,
    localAttachments: localAttachments ?? this.localAttachments,
    remoteAttachments: remoteAttachments ?? this.remoteAttachments,
    enabledAttachments: enabledAttachments ?? this.enabledAttachments,
  );
}

/// 整库快照同步编排：触发、拉取、三方合并、隔离校验、应用、上传、409 重试与冲突会话。
class SnapshotSyncService extends ChangeNotifier {
  SnapshotSyncService({
    required this.remote,
    required this.store,
    required this.catalog,
    required this.serverUrl,
    required this.currentAccountId,
    this.modelConfig,
    CloudAuthorizedRunner? runAuthorized,
    SnapshotApplyGuard? applyGuard,
    void Function(String notice)? onReloadRequested,
    DateTime Function()? clock,
    Duration quietDelay = AppRuntimeConfig.syncQuietDelay,
    Duration retryDelay = AppRuntimeConfig.syncRetryDelay,
    Duration pollInterval = AppRuntimeConfig.syncPollInterval,
    int maxUploadAttempts = 3,
  }) : _runAuthorized = runAuthorized,
       _applyGuard = applyGuard,
       _onReloadRequested = onReloadRequested,
       _clock = clock ?? (() => DateTime.now().toUtc()),
       _quietDelay = quietDelay,
       _retryDelay = retryDelay,
       _pollInterval = pollInterval,
       _maxUploadAttempts = maxUploadAttempts;

  final SnapshotSyncRemote remote;
  final SnapshotSyncStore store;
  final SyncCatalog catalog;
  final String serverUrl;
  final String? Function() currentAccountId;
  final ModelConfigSyncService? modelConfig;
  final CloudAuthorizedRunner? _runAuthorized;
  final SnapshotApplyGuard? _applyGuard;
  final void Function(String notice)? _onReloadRequested;
  final DateTime Function() _clock;
  final Duration _quietDelay;
  final Duration _retryDelay;
  final Duration _pollInterval;
  final int _maxUploadAttempts;

  Future<SyncRunResult>? _active;
  StreamSubscription<void>? _changeSubscription;
  Timer? _quietTimer;
  Timer? _retryTimer;
  Timer? _pollTimer;
  String? _lastLocalDigest;
  _MergeAttempt? _pendingConflictAttempt;
  bool _initialized = false;
  SyncPreferences _preferences = const SyncPreferences();
  bool _updatingPreferences = false;
  Future<void>? _initialization;
  bool _busy = false;
  bool _closed = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _quietUploadPending = false;
  bool _localChangeRecheckPending = false;
  int _conflictCount = 0;
  DateTime? _lastSuccessAt;
  String? _lastError;

  bool get busy => _busy;
  bool get initialized => _initialized;
  int get conflictCount => _conflictCount;
  bool get hasPendingConflicts => _conflictCount > 0;
  DateTime? get lastSuccessAt => _lastSuccessAt;
  String? get lastError => _lastError;
  bool get signedIn => _accountId != null;
  SyncPreferences get preferences => _preferences;

  Future<void> updatePreferences(SyncPreferences value) async {
    await initialize();
    if (_busy || _active != null || _updatingPreferences) {
      throw const SnapshotSyncException('正在同步中，请稍候再更改设置');
    }
    _updatingPreferences = true;
    try {
      final previous = _preferences;
      final preferenceStore = store;
      if (preferenceStore is SyncPreferencesStore) {
        await (preferenceStore as SyncPreferencesStore).writeSyncPreferences(
          value,
        );
      } else {
        throw const SnapshotSyncException('当前设备不支持保存同步设置');
      }
      _preferences = value;
      final scopeChanged = previous.scope != value.scope;
      if (scopeChanged) {
        // 取消勾选某类数据时立刻缩减基线跟踪范围：后续重新勾选将走无基线安全并集合并，
        // 避免把未跟踪期间的本地删除误同步到云端。
        final baseline = await store.readBaseline();
        if (baseline != null) {
          final narrowed = baseline.syncedScopes.intersection(
            value.scope.categories,
          );
          if (narrowed.length != baseline.syncedScopes.length) {
            await store.saveBaseline(
              baseline.copyWith(syncedScopes: narrowed),
            );
          }
        }
        _pendingConflictAttempt = null;
        if (_conflictCount > 0 && value.scope.isEmpty) {
          await store.writePendingConflictCount(0);
          _conflictCount = 0;
        }
        try {
          _lastLocalDigest = await store.localContentDigest(scope: value.scope);
        } catch (_) {
          _lastLocalDigest = null;
        }
      }
      if (!value.automatic || value.scope.isEmpty) {
        _quietUploadPending = false;
        _localChangeRecheckPending = false;
        _stopPolling();
        _quietTimer?.cancel();
        _quietTimer = null;
        _retryTimer?.cancel();
        _retryTimer = null;
      } else if (_foreground) {
        _startPolling();
        unawaited(_pull());
      }
      _notify();
    } finally {
      _updatingPreferences = false;
    }
  }

  String? get _accountId {
    final id = currentAccountId()?.trim();
    return id == null || id.isEmpty ? null : id;
  }

  /// 冲突页当前选择校验失败后可用于刷新展示的最新视图。
  SyncConflictView? get currentConflictView {
    final attempt = _pendingConflictAttempt;
    if (attempt == null || !attempt.mergeResult.hasConflicts) return null;
    return buildSyncConflictView(attempt.mergeResult);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(close());
    super.dispose();
  }

  Future<void> initialize() {
    if (_initialized || _closed) return Future.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      await store.initialize();
      final preferenceStore = store;
      if (preferenceStore is SyncPreferencesStore) {
        _preferences = await (preferenceStore as SyncPreferencesStore)
            .readSyncPreferences();
      }
      if (_closed) return;
      final lastSuccess = await store.readLastSuccessAt();
      final conflicts = await store.readPendingConflictCount();
      if (_closed) return;
      _lastSuccessAt = _fromMillis(lastSuccess);
      _conflictCount = conflicts;
      _lastLocalDigest ??= await store.localContentDigest(
        scope: _preferences.scope,
      );
      if (_closed) return;
      _changeSubscription ??= store.localChanges.listen(
        (_) => _onLocalChange(),
      );
      if (_foreground &&
          _preferences.automatic &&
          _preferences.scope.isNotEmpty) {
        _startPolling();
      }
      _initialized = true;
      _notify();
    } finally {
      _initialization = null;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  DateTime? _fromMillis(int? millis) => millis == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  Future<void> _ensureReady() async {
    if (_closed) throw const SnapshotSyncException('工作区已关闭');
    await initialize();
    if (_runAuthorized == null) {
      throw const SnapshotSyncException('尚未配置账号认证会话，无法发起同步');
    }
    final accountId = _accountId;
    if (accountId == null) {
      throw const SnapshotSyncException('请先登录 MissionBook 账号');
    }
    final binding = await store.readBinding();
    if (binding != null &&
        (binding.server != serverUrl || binding.account != accountId)) {
      throw const SnapshotSyncBindingConflictException(
        '此工作区已关联其他同步账号，请在同步中心解除绑定后再同步',
      );
    }
  }

  Future<T> storageCall<T>(String account, Future<T> Function(String) action) async {
    void checkAccount() {
      if (_closed || _accountId != account) {
        throw const SnapshotSyncException('当前账号已切换，请重新查看云端数据。');
      }
    }
    checkAccount();
    final result = await _remoteCall((token) {
      checkAccount();
      return action(token);
    });
    checkAccount();
    return result;
  }

  /// 单端清理期间不允许同步。保持本机自动同步关闭，保留用户的同步范围选择，避免下一次前台恢复立刻反向覆盖。
  Future<void> runStorageCleanup(Future<void> Function() action) async {
    await updatePreferences(_preferences.copyWith(automatic: false));
    if (_closed || _busy || _active != null || _updatingPreferences || _preferences.automatic) {
      throw const SnapshotSyncException('正在同步，请稍后重新检查数据。');
    }
    _busy = true;
    _notify();
    try {
      await action();
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<T> _remoteCall<T>(
    Future<T> Function(String accessToken) action,
  ) async {
    final runner = _runAuthorized;
    if (runner == null) {
      throw const SnapshotSyncException('尚未配置账号认证会话，无法发起同步');
    }
    try {
      return await runner(action);
    } on CloudApiException catch (error) {
      throw _translateCloudError(error);
    }
  }

  static SnapshotSyncException _translateCloudError(CloudApiException error) {
    if (error.isUnauthenticated) {
      return const SnapshotSyncException('请先登录，或重新登录后再同步');
    }
    if (error.code == 'ACCOUNT_DISABLED') {
      return const SnapshotSyncException('当前账号已被停用，无法同步');
    }
    if (error.code == 'SYNC_NOT_AUTHORIZED' || error.isForbidden) {
      return const SnapshotSyncException('当前设备尚未开启云端同步，请先开启本机同步授权');
    }
    return SnapshotSyncException(error.displayMessage);
  }

  Future<_MergeAttempt> _computeMerge() async {
    final accountId = _accountId!;
    final scope = _preferences.scope;
    final remoteHead = await _remoteCall(remote.headSnapshot);
    if (await store.readBinding() == null) {
      await store.bind(serverUrl, accountId);
    }
    final localCaptured = await store.captureLocalSnapshot();
    final localSnapshot = localCaptured.snapshot;
    if (remoteHead != null &&
        (remoteHead.schemaVersion != localSnapshot.schemaVersion ||
            remoteHead.schemaFingerprint != localSnapshot.schemaFingerprint)) {
      throw const SnapshotSyncSchemaMismatchException(
        '两台设备应用版本不一致，请先把两台设备升级到同一版本',
      );
    }
    final storedBaseline = await store.readBaseline();
    final baselineSchemaMatches =
        storedBaseline != null &&
        storedBaseline.snapshot.schemaVersion == localSnapshot.schemaVersion &&
        storedBaseline.snapshot.schemaFingerprint ==
            localSnapshot.schemaFingerprint;
    final fullBaselineDataset = baselineSchemaMatches
        ? SyncDataset.fromSnapshot(
            catalog,
            storedBaseline.snapshot,
          ).retainCatalog(catalog)
        : SyncDataset.empty();
    final trackedBaseScope = baselineSchemaMatches
        ? SyncScope(storedBaseline.syncedScopes.intersection(scope.categories))
        : SyncScope.none;
    final baseDataset = baselineSchemaMatches && trackedBaseScope.isNotEmpty
        ? filterDatasetByScope(catalog, fullBaselineDataset, trackedBaseScope)
        : SyncDataset.empty();
    final localDataset = SyncDataset.fromSnapshot(
      catalog,
      localSnapshot,
    ).retainCatalog(catalog);
    SyncSnapshot? remoteSnapshot;
    SyncDataset remoteDataset;
    if (remoteHead == null) {
      remoteDataset = SyncDataset.empty();
    } else if (baselineSchemaMatches &&
        storedBaseline.version == remoteHead.version) {
      // 版本没变：跳过下载，云端完整快照可直接复用基线中的远端副本（含未勾选类别的云端原样）。
      remoteSnapshot = storedBaseline.snapshot;
      remoteDataset = fullBaselineDataset;
    } else {
      final bytes = await _remoteCall(
        (token) => remote.downloadSnapshot(token, remoteHead.version),
      );
      if (bytes.length != remoteHead.size ||
          sha256Hex(bytes) != remoteHead.sha256) {
        throw const SnapshotSyncException('下载的云端快照校验不一致');
      }
      try {
        remoteSnapshot = SyncSnapshot.decodeGzip(bytes);
      } on FormatException {
        throw const SnapshotSyncException('云端快照格式无效');
      }
      if (remoteSnapshot.schemaVersion != localSnapshot.schemaVersion ||
          remoteSnapshot.schemaFingerprint != localSnapshot.schemaFingerprint) {
        throw const SnapshotSyncSchemaMismatchException(
          '两台设备应用版本不一致，请先把两台设备升级到同一版本',
        );
      }
      remoteDataset = SyncDataset.fromSnapshot(
        catalog,
        remoteSnapshot,
      ).retainCatalog(catalog);
    }
    final baseForMerge = remoteHead == null ? SyncDataset.empty() : baseDataset;
    final merged = threeWayMerge(
      catalog: catalog,
      base: baseForMerge,
      local: localDataset,
      remote: remoteDataset,
      scope: scope,
    );
    final manifests = [
      localSnapshot.attachments,
      if (remoteSnapshot != null) remoteSnapshot.attachments,
    ];
    final localAttachments = _attachmentsForDataset(merged.merged, manifests);
    final remoteAttachments = _attachmentsForDataset(
      merged.remoteMerged,
      manifests,
    );
    final enabledAttachments = _attachmentsForDataset(
      merged.enabledMerged,
      manifests,
    );
    final validated = await store.validateMerge(
      merged,
      attachments: localAttachments,
      remoteAttachments: remoteAttachments,
    );
    return _MergeAttempt(
      scope: scope,
      remoteHead: remoteHead,
      remoteSnapshot: remoteSnapshot,
      baseline: baselineSchemaMatches ? storedBaseline : null,
      localCaptured: localCaptured,
      localDataset: localDataset,
      remoteDataset: remoteDataset,
      mergeResult: validated,
      localAttachments: localAttachments,
      remoteAttachments: remoteAttachments,
      enabledAttachments: enabledAttachments,
    );
  }

  List<SnapshotAttachment> _attachmentsForDataset(
    SyncDataset dataset,
    List<List<SnapshotAttachment>> manifests,
  ) {
    final byKey = <String, SnapshotAttachment>{};
    for (final manifest in manifests) {
      for (final attachment in manifest) {
        final existing = byKey[attachment.key];
        if (existing == null) {
          byKey[attachment.key] = attachment;
        } else if (existing.sha256 != attachment.sha256 ||
            existing.bytes != attachment.bytes) {
          throw SnapshotSyncException('附件 ${attachment.key} 在两台设备内容不一致');
        }
      }
    }
    final keys = referencedAttachmentKeys(dataset);
    final attachments = <SnapshotAttachment>[];
    for (final key in keys.toList()..sort()) {
      final entry = byKey[key];
      if (entry == null) {
        throw SnapshotSyncException('合并结果引用的附件缺少校验信息：$key');
      }
      attachments.add(entry);
    }
    return attachments;
  }

  bool _datasetsEqual(SyncDataset a, SyncDataset b) =>
      canonicalJson(a.toRows()) == canonicalJson(b.toRows());

  Future<void> _ensureAttachments({
    required List<SnapshotAttachment> localAttachments,
    required List<SnapshotAttachment> uploadAttachments,
    required bool download,
    required bool upload,
  }) async {
    if (download) {
      for (final attachment in localAttachments) {
        if (await store.hasAttachment(attachment.key)) continue;
        final bytes = await _remoteCall(
          (token) => remote.downloadFile(token, attachment.sha256),
        );
        await store.writeAttachment(attachment, bytes);
      }
    }
    if (!upload) return;
    final serverHas = <String, bool>{};
    for (final attachment in uploadAttachments) {
      var local = await store.hasAttachment(attachment.key);
      if (!local) {
        throw SnapshotSyncException('本机缺少待上传附件：${attachment.key}');
      }
      var exists = serverHas[attachment.sha256];
      if (exists == null) {
        final remoteExists = await _remoteCall<bool>(
          (token) => remote.hasFile(token, attachment.sha256),
        );
        exists = remoteExists;
        serverHas[attachment.sha256] = remoteExists;
      }
      if (!exists) {
        final bytes = await store.readAttachment(attachment.key);
        if (bytes.length != attachment.bytes ||
            sha256Hex(bytes) != attachment.sha256) {
          throw const SnapshotSyncLocalChangedException('本机附件已变化，请重新同步');
        }
        await _remoteCall(
          (token) => remote.uploadFile(token, attachment.sha256, bytes),
        );
        serverHas[attachment.sha256] = true;
      }
    }
  }

  Future<T> _runApply<T>(Future<T> Function() action) {
    final guard = _applyGuard;
    return guard == null ? action() : guard(action);
  }

  Future<void> _markSuccess() async {
    final now = _clock().toUtc();
    await store.writeLastSuccessAt(now);
    await store.writePendingConflictCount(0);
    _lastSuccessAt = now;
    _conflictCount = 0;
    _lastError = null;
    _pendingConflictAttempt = null;
    try {
      // 先记录观察摘要，再比较基线。若两次读取之间有本机修改，
      // 基线比较会安排上传；若修改更晚发生，后续摘要检查会发现它。
      final scope = _preferences.scope;
      _lastLocalDigest = await store.localContentDigest(scope: scope);
      final baseline = await store.readBaseline();
      final hasChangesAfterCapture =
          baseline != null &&
          scope.isNotEmpty &&
          await store.hasLocalChanges(baseline.snapshot, scope: scope);
      if (hasChangesAfterCapture) _scheduleQuietUpload();
    } catch (_) {
      _lastLocalDigest = null;
    }
    _notify();
  }

  void _scheduleQuietUpload() {
    if (!_preferences.automatic ||
        _preferences.scope.isEmpty ||
        _closed ||
        !_foreground ||
        _conflictCount > 0 ||
        _accountId == null) {
      return;
    }
    _quietTimer?.cancel();
    _quietTimer = Timer(_quietDelay, () {
      _quietTimer = null;
      unawaited(_uploadAfterQuiet());
    });
  }

  void _endBusy() {
    _busy = false;
    _notify();
    if (_quietUploadPending) {
      _quietUploadPending = false;
      unawaited(_uploadAfterQuiet());
    } else if (_localChangeRecheckPending) {
      _localChangeRecheckPending = false;
      unawaited(_checkLocalChanges());
    }
  }

  Future<void> _setConflictCount(int count) async {
    await store.writePendingConflictCount(count);
    _conflictCount = count;
    _lastError = null;
    _notify();
  }

  String _notice(int added, int updated) => '已同步（新增 $added / 更新 $updated）';

  void _scheduleReload(String notice) {
    _onReloadRequested?.call(notice);
  }

  Future<SyncRunResult> syncNow({bool manual = false}) {
    if (_closed) {
      return Future.error(const SnapshotSyncException('工作区已关闭'));
    }
    if (_updatingPreferences) {
      return Future.error(const SnapshotSyncException('正在保存同步设置，请稍候'));
    }
    final active = _active;
    if (active != null) return active;
    final future = _runSync(() => _performSync(manual: manual), manual: manual);
    _active = future;
    future.whenComplete(() {
      if (identical(_active, future)) _active = null;
    }).ignore();
    return future;
  }

  Future<SyncRunResult> _runSync(
    Future<SyncRunResult> Function() action, {
    required bool manual,
  }) async {
    if (_busy) throw const SnapshotSyncException('正在同步中，请稍候');
    _busy = true;
    _notify();
    try {
      final result = await action();
      _lastError = null;
      return result;
    } on SnapshotSyncException catch (error) {
      _lastError = error.message;
      if (_shouldRetry(error.message)) _scheduleRetry();
      rethrow;
    } on CloudApiException catch (error) {
      final translated = _translateCloudError(error);
      _lastError = translated.message;
      if (_shouldRetry(translated.message)) _scheduleRetry();
      throw translated;
    } catch (error) {
      _lastError = '同步失败，请稍后重试';
      rethrow;
    } finally {
      _endBusy();
    }
  }

  bool _shouldRetry(String message) =>
      message.contains('无法连接') ||
      message.contains('超时') ||
      message.contains('暂不可用') ||
      message.contains('稍后重试');

  Future<SyncRunResult> _performSync({required bool manual}) async {
    await _ensureReady();
    if (_preferences.scope.isEmpty) {
      return const SyncRunResult(
        added: 0,
        updated: 0,
        conflicts: 0,
        applied: false,
        uploaded: false,
        changed: false,
      );
    }
    var attempt = 0;
    var applyAttempted = false;
    var appliedLocal = false;
    String? reloadNotice;
    try {
      while (attempt < _maxUploadAttempts) {
        attempt++;
        final mergeAttempt = await _computeMerge();
        final mergeResult = mergeAttempt.mergeResult;
        if (mergeResult.hasConflicts) {
          await _setConflictCount(mergeResult.conflicts.length);
          _pendingConflictAttempt = null;
          if (appliedLocal) {
            reloadNotice = '已应用同步结果，仍有待处理冲突';
          }
          return SyncRunResult(
            added: 0,
            updated: 0,
            conflicts: mergeResult.conflicts.length,
            applied: appliedLocal,
            uploaded: false,
            changed: appliedLocal,
          );
        }
        final needsApply = !_datasetsEqual(
          mergeResult.merged,
          mergeAttempt.localDataset,
        );
        final needsUpload =
            mergeAttempt.remoteHead == null ||
            !_datasetsEqual(mergeResult.remoteMerged, mergeAttempt.remoteDataset);
        final remoteSnapshotTarget = SyncSnapshot(
          schemaVersion: mergeAttempt.localCaptured.snapshot.schemaVersion,
          schemaFingerprint:
              mergeAttempt.localCaptured.snapshot.schemaFingerprint,
          deviceId: mergeAttempt.localCaptured.snapshot.deviceId,
          createdAt: _clock().toUtc(),
          tables: mergeResult.remoteMerged.toRows(),
          attachments: mergeAttempt.remoteAttachments,
        );
        if (!needsApply && !needsUpload) {
          if (mergeAttempt.remoteHead != null) {
            await store.saveBaseline(
              StoredBaseline(
                version: mergeAttempt.remoteHead!.version,
                snapshot: mergeAttempt.remoteSnapshot ?? remoteSnapshotTarget,
                syncedScopes: mergeAttempt.scope.categories,
              ),
            );
            await store.savePendingUpload(null);
          }
          await _markSuccess();
          if (appliedLocal) {
            reloadNotice = _notice(
              mergeResult.addedCount,
              mergeResult.updatedCount,
            );
          }
          return SyncRunResult(
            added: mergeResult.addedCount,
            updated: mergeResult.updatedCount,
            conflicts: 0,
            applied: appliedLocal,
            uploaded: false,
            changed: appliedLocal,
          );
        }
        if (needsApply || needsUpload) {
          await _ensureAttachments(
            localAttachments: mergeAttempt.localAttachments,
            uploadAttachments: mergeAttempt.enabledAttachments,
            download: needsApply,
            upload: needsUpload,
          );
        }
        if (needsApply) {
          applyAttempted = true;
          try {
            await _runApply(
              () => store.applyMerged(
                mergeResult,
                expectedLocalFingerprint:
                    mergeAttempt.localCaptured.fingerprint,
                preSyncSnapshot: mergeAttempt.localCaptured.snapshot,
              ),
            );
          } on SnapshotSyncDeferredException {
            applyAttempted = false;
            rethrow;
          } on SnapshotSyncLocalChangedException {
            if (attempt >= _maxUploadAttempts) rethrow;
            continue;
          }
          appliedLocal = true;
        }
        int savedVersion;
        var uploaded = false;
        SyncSnapshot savedBaselineSnapshot;
        if (needsUpload) {
          final baseVersion = mergeAttempt.remoteHead?.version ?? 0;
          final payload = await _prepareUploadPayload(
            baseSnapshot: remoteSnapshotTarget,
            baseVersion: baseVersion,
          );
          final head = await _remoteCall(
            (token) => remote.uploadSnapshot(
              token,
              baseVersion: baseVersion,
              uploadId: payload.uploadId,
              deviceId: payload.snapshot.deviceId,
              bytes: payload.bytes,
              snapshot: payload.snapshot,
            ),
          );
          if (head == null) {
            await store.savePendingUpload(null);
            if (attempt >= _maxUploadAttempts) {
              throw const SnapshotSyncException('云端持续出现新版本，请稍后重试同步');
            }
            continue;
          }
          savedVersion = head.version;
          savedBaselineSnapshot = payload.snapshot;
          uploaded = true;
        } else {
          savedVersion = mergeAttempt.remoteHead!.version;
          savedBaselineSnapshot =
              mergeAttempt.remoteSnapshot ?? remoteSnapshotTarget;
        }
        await store.saveBaseline(
          StoredBaseline(
            version: savedVersion,
            snapshot: savedBaselineSnapshot,
            syncedScopes: mergeAttempt.scope.categories,
          ),
        );
        await store.savePendingUpload(null);
        await _markSuccess();
        reloadNotice = _notice(
          mergeResult.addedCount,
          mergeResult.updatedCount,
        );
        return SyncRunResult(
          added: mergeResult.addedCount,
          updated: mergeResult.updatedCount,
          conflicts: 0,
          applied: appliedLocal,
          uploaded: uploaded,
          changed: appliedLocal || uploaded,
        );
      }
      throw const SnapshotSyncException('同步冲突多次重试仍未完成，请稍后再试');
    } on SnapshotSyncException catch (error) {
      _lastError = error.message;
      rethrow;
    } finally {
      _pendingConflictAttempt = null;
      if (applyAttempted) {
        _scheduleReload(reloadNotice ?? (_lastError ?? '同步未完成，已恢复工作区'));
      }
    }
  }

  Future<SyncConflictView> prepareConflictView() async {
    if (_closed) throw const SnapshotSyncException('工作区已关闭');
    if (_busy) throw const SnapshotSyncException('正在同步中，请稍候');
    _busy = true;
    _notify();
    var needsFullSync = false;
    try {
      await _ensureReady();
      final attempt = await _computeMerge();
      final result = attempt.mergeResult;
      if (!result.hasConflicts) {
        // 冲突可能已被另一端或本机最新状态消解：清零计数并执行完整同步补上应用/上传。
        _pendingConflictAttempt = null;
        await store.writePendingConflictCount(0);
        _conflictCount = 0;
        _notify();
        needsFullSync = true;
      } else {
        _pendingConflictAttempt = attempt;
        await _setConflictCount(result.conflicts.length);
        return buildSyncConflictView(result);
      }
    } on SnapshotSyncException catch (error) {
      _lastError = error.message;
      if (_shouldRetry(error.message)) _scheduleRetry();
      rethrow;
    } finally {
      _endBusy();
    }
    if (needsFullSync) {
      final run = await syncNow();
      if (run.conflicts > 0) return prepareConflictView();
    }
    return const SyncConflictView(groups: [], autoMergedCount: 0);
  }

  Future<({String uploadId, Uint8List bytes, SyncSnapshot snapshot})>
  _prepareUploadPayload({
    required SyncSnapshot baseSnapshot,
    required int baseVersion,
  }) async {
    final pending = await store.readPendingUpload();
    if (pending != null &&
        pending.baseVersion == baseVersion &&
        pending.createdAtMillis != null) {
      final candidate = baseSnapshot.copyWith(
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          pending.createdAtMillis!,
          isUtc: true,
        ),
      );
      final candidateBytes = candidate.encodeGzip();
      if (sha256Hex(candidateBytes) == pending.sha256) {
        return (
          uploadId: pending.uploadId,
          bytes: candidateBytes,
          snapshot: candidate,
        );
      }
    }
    final bytes = baseSnapshot.encodeGzip();
    final digest = sha256Hex(bytes);
    final uploadId = const Uuid().v4();
    await store.savePendingUpload(
      PendingUpload(
        uploadId: uploadId,
        baseVersion: baseVersion,
        sha256: digest,
        createdAtMillis: baseSnapshot.createdAt.toUtc().millisecondsSinceEpoch,
      ),
    );
    return (uploadId: uploadId, bytes: bytes, snapshot: baseSnapshot);
  }

  Future<SyncRunResult> applyConflictChoices(
    Map<String, SyncChoiceSide> choices,
  ) async {
    if (_closed) throw const SnapshotSyncException('工作区已关闭');
    if (_busy) throw const SnapshotSyncException('正在同步中，请稍候');
    _busy = true;
    _notify();
    var applyAttempted = false;
    var appliedLocal = false;
    String? reloadNotice;
    try {
      await _ensureReady();
      final binding = await store.readBinding();
      if (binding == null ||
          binding.server != serverUrl ||
          binding.account != _accountId) {
        throw const SnapshotSyncBindingConflictException('同步绑定已变化，请返回同步中心重新同步');
      }
      final attempt = _pendingConflictAttempt;
      if (attempt == null) {
        throw const SnapshotSyncException('请先重新计算冲突');
      }
      final result = attempt.mergeResult;
      if (!result.hasConflicts) {
        throw const SnapshotSyncException('当前没有待处理冲突');
      }
      final view = buildSyncConflictView(result);
      final missing = view.allChoiceKeys
          .where((key) => !choices.containsKey(key))
          .toList();
      if (missing.isNotEmpty) {
        throw const SnapshotSyncException('请先完成全部冲突选择');
      }
      final resolved = result.resolve(choices);
      if (resolved.hasConflicts) {
        _pendingConflictAttempt = attempt.copyWith(mergeResult: resolved);
        throw const SnapshotSyncException('还有冲突未选择完成，请继续选择');
      }
      final manifests = [
        attempt.localCaptured.snapshot.attachments,
        if (attempt.remoteSnapshot != null) attempt.remoteSnapshot!.attachments,
      ];
      final localAttachments = _attachmentsForDataset(
        resolved.merged,
        manifests,
      );
      final remoteAttachments = _attachmentsForDataset(
        resolved.remoteMerged,
        manifests,
      );
      final enabledAttachments = _attachmentsForDataset(
        resolved.enabledMerged,
        manifests,
      );
      final validated = await store.validateMerge(
        resolved,
        attachments: localAttachments,
        remoteAttachments: remoteAttachments,
      );
      if (validated.hasConflicts) {
        _pendingConflictAttempt = attempt.copyWith(
          mergeResult: validated,
          localAttachments: localAttachments,
          remoteAttachments: remoteAttachments,
          enabledAttachments: enabledAttachments,
        );
        await _setConflictCount(validated.conflicts.length);
        throw const SnapshotSyncException('选择后校验不成立，请对该项改为整体保留本机或云端');
      }
      final fingerprint = await store.localFingerprint();
      if (fingerprint != attempt.localCaptured.fingerprint) {
        _pendingConflictAttempt = null;
        throw const SnapshotSyncLocalChangedException('本机数据已变化，请重新计算冲突');
      }
      final needsApply = !_datasetsEqual(
        validated.merged,
        attempt.localDataset,
      );
      final needsUpload =
          attempt.remoteHead == null ||
          !_datasetsEqual(validated.remoteMerged, attempt.remoteDataset);
      final remoteSnapshotTarget = SyncSnapshot(
        schemaVersion: attempt.localCaptured.snapshot.schemaVersion,
        schemaFingerprint: attempt.localCaptured.snapshot.schemaFingerprint,
        deviceId: attempt.localCaptured.snapshot.deviceId,
        createdAt: _clock().toUtc(),
        tables: validated.remoteMerged.toRows(),
        attachments: remoteAttachments,
      );
      if (needsApply || needsUpload) {
        await _ensureAttachments(
          localAttachments: localAttachments,
          uploadAttachments: enabledAttachments,
          download: needsApply,
          upload: needsUpload,
        );
      }
      if (needsApply) {
        applyAttempted = true;
        try {
          await _runApply(
            () => store.applyMerged(
              validated,
              expectedLocalFingerprint: attempt.localCaptured.fingerprint,
              preSyncSnapshot: attempt.localCaptured.snapshot,
            ),
          );
        } on SnapshotSyncDeferredException {
          applyAttempted = false;
          rethrow;
        }
        appliedLocal = true;
      }
      // 选择已确定并应用/即将上传：持久化冲突计数清零，上传失败后重载也不会被旧计数卡住。
      _pendingConflictAttempt = null;
      _conflictCount = 0;
      await store.writePendingConflictCount(0);
      _notify();
      int savedVersion;
      var uploaded = false;
      SyncSnapshot savedBaselineSnapshot;
      if (needsUpload) {
        final baseVersion = attempt.remoteHead?.version ?? 0;
        final payload = await _prepareUploadPayload(
          baseSnapshot: remoteSnapshotTarget,
          baseVersion: baseVersion,
        );
        final head = await _remoteCall(
          (token) => remote.uploadSnapshot(
            token,
            baseVersion: baseVersion,
            uploadId: payload.uploadId,
            deviceId: payload.snapshot.deviceId,
            bytes: payload.bytes,
            snapshot: payload.snapshot,
          ),
        );
        if (head == null) {
          await store.savePendingUpload(null);
          throw const SnapshotSyncException('云端已有新版本，请重新同步');
        }
        savedVersion = head.version;
        savedBaselineSnapshot = payload.snapshot;
        uploaded = true;
      } else {
        savedVersion = attempt.remoteHead!.version;
        savedBaselineSnapshot = attempt.remoteSnapshot ?? remoteSnapshotTarget;
      }
      await store.saveBaseline(
        StoredBaseline(
          version: savedVersion,
          snapshot: savedBaselineSnapshot,
          syncedScopes: attempt.scope.categories,
        ),
      );
      await store.savePendingUpload(null);
      await _markSuccess();
      reloadNotice = _notice(validated.addedCount, validated.updatedCount);
      return SyncRunResult(
        added: validated.addedCount,
        updated: validated.updatedCount,
        conflicts: 0,
        applied: appliedLocal,
        uploaded: uploaded,
        changed: appliedLocal || uploaded,
      );
    } on SnapshotSyncException catch (error) {
      _lastError = error.message;
      if (_shouldRetry(error.message)) _scheduleRetry();
      rethrow;
    } catch (_) {
      _lastError = '应用冲突选择失败，请稍后重试';
      rethrow;
    } finally {
      if (applyAttempted) {
        _pendingConflictAttempt = null;
        _scheduleReload(reloadNotice ?? (_lastError ?? '同步未完成，已恢复工作区'));
      }
      _endBusy();
    }
  }

  Future<void> restorePreSyncSnapshot(String name) async {
    if (_closed) throw const SnapshotSyncException('工作区已关闭');
    if (_busy) throw const SnapshotSyncException('正在同步中，请稍候');
    _busy = true;
    _notify();
    var applyAttempted = false;
    try {
      final snapshot = await store.readPreSyncSnapshot(name);
      applyAttempted = true;
      try {
        await _runApply(() => store.restorePreSyncSnapshot(snapshot));
      } on SnapshotSyncDeferredException {
        applyAttempted = false;
        rethrow;
      }
      _pendingConflictAttempt = null;
      _conflictCount = 0;
      _lastError = null;
      await store.writePendingConflictCount(0);
      _scheduleReload('已还原同步前快照');
    } catch (error) {
      _lastError = error is SnapshotSyncException
          ? error.message
          : '还原未完成，已恢复工作区';
      if (applyAttempted) _scheduleReload('还原未完成，已恢复工作区');
      rethrow;
    } finally {
      _endBusy();
    }
  }

  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots() async {
    await initialize();
    return store.listPreSyncSnapshots();
  }

  Future<void> unbind() async {
    if (_closed) throw const SnapshotSyncException('工作区已关闭');
    if (_busy) throw const SnapshotSyncException('正在同步中，请稍候');
    await initialize();
    await store.unbind();
    _pendingConflictAttempt = null;
    _conflictCount = 0;
    _lastSuccessAt = null;
    _lastError = null;
    _lastLocalDigest = null;
    _notify();
  }

  /// 启动拉取（由应用装配在启动/登录态恢复后按当前前后台状态调用）。
  void onAppStarted({bool foreground = true}) {
    _foreground = foreground;
    if (!foreground) {
      _stopPolling();
      _quietTimer?.cancel();
      _quietTimer = null;
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    if (_initialized &&
        _preferences.automatic &&
        _preferences.scope.isNotEmpty) {
      _startPolling();
    }
    unawaited(_pull());
  }

  /// 回到前台触发拉取。
  void onAppResumed() {
    _foreground = true;
    if (_initialized &&
        _preferences.automatic &&
        _preferences.scope.isNotEmpty) {
      _startPolling();
    }
    unawaited(_pull());
  }

  /// 切到后台尽力上传一次，不阻塞退出。
  void onAppBackgrounded() {
    final wasForeground = _foreground;
    _foreground = false;
    _quietUploadPending = false;
    _stopPolling();
    _quietTimer?.cancel();
    _quietTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!wasForeground) return;
    if (!_initialized ||
        !_preferences.automatic ||
        _preferences.scope.isEmpty ||
        _closed ||
        _accountId == null ||
        _conflictCount > 0 ||
        _busy) {
      return;
    }
    unawaited(_bestEffortBackgroundUpload());
  }

  void _startPolling() {
    if (!_preferences.automatic || _preferences.scope.isEmpty) return;
    _pollTimer ??= Timer.periodic(
      _pollInterval,
      (_) => unawaited(_checkLocalChanges()),
    );
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _bestEffortBackgroundUpload() async {
    try {
      if (!_preferences.automatic || _preferences.scope.isEmpty) return;
      await syncNow();
    } catch (_) {
      // 后台尽力而为，失败不打扰用户。
    }
  }

  void _onLocalChange() {
    unawaited(_checkLocalChanges());
  }

  /// 不埋点：用当前聚合摘要与上次观察值比较，静默 90 秒后再上传。
  Future<void> _checkLocalChanges() async {
    final scope = _preferences.scope;
    if (!_initialized ||
        !_preferences.automatic ||
        scope.isEmpty ||
        _closed ||
        !_foreground ||
        _conflictCount > 0 ||
        _accountId == null) {
      return;
    }
    if (_busy) {
      _localChangeRecheckPending = true;
      return;
    }
    try {
      final digest = await store.localContentDigest(scope: scope);
      if (!_preferences.automatic ||
          _preferences.scope != scope ||
          _closed ||
          !_foreground) {
        return;
      }
      if (_busy) {
        // 摘要读取期间同步开始：等同步结束后再比较，避免并发事务竞争。
        _localChangeRecheckPending = true;
        return;
      }
      if (_lastLocalDigest == null) {
        _lastLocalDigest = digest;
        return;
      }
      if (digest == _lastLocalDigest) return;
      _lastLocalDigest = digest;
      _scheduleQuietUpload();
    } catch (_) {
      // 摘要读取失败不影响后续轮询。
    }
  }

  Future<void> _uploadAfterQuiet() async {
    if (!_preferences.automatic ||
        _preferences.scope.isEmpty ||
        _closed ||
        !_foreground ||
        _conflictCount > 0) {
      return;
    }
    if (_accountId == null) return;
    if (_busy) {
      _quietUploadPending = true;
      return;
    }
    try {
      await initialize();
      final scope = _preferences.scope;
      if (!_preferences.automatic || scope.isEmpty) return;
      if (_busy) {
        _quietUploadPending = true;
        return;
      }
      final baseline = await store.readBaseline();
      if (baseline != null &&
          !await store.hasLocalChanges(baseline.snapshot, scope: scope)) {
        return;
      }
      await _pull();
    } catch (_) {
      // 自动静默同步失败会在 _pull 内记录并安排重试。
    }
  }

  Future<void> _pull() async {
    if (_closed || !_foreground || _busy || _conflictCount > 0) return;
    await initialize();
    if (!_initialized ||
        !_preferences.automatic ||
        _preferences.scope.isEmpty ||
        _updatingPreferences) {
      return;
    }
    if (_accountId == null) return;
    try {
      await syncNow();
      _retryTimer?.cancel();
      _retryTimer = null;
    } on SnapshotSyncException catch (error) {
      _lastError = error.message;
      if (_shouldRetry(error.message)) _scheduleRetry();
      _notify();
    } catch (_) {
      _lastError = '同步失败，请稍后重试';
      _notify();
    }
  }

  void _scheduleRetry() {
    if (!_preferences.automatic ||
        _closed ||
        !_foreground ||
        _retryTimer != null) {
      return;
    }
    if (_accountId == null || _conflictCount > 0) return;
    _retryTimer = Timer(_retryDelay, () {
      _retryTimer = null;
      unawaited(_pull());
    });
  }

  Future<void> close() async {
    _closed = true;
    _quietUploadPending = false;
    _stopPolling();
    _quietTimer?.cancel();
    _quietTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _changeSubscription?.cancel();
    _changeSubscription = null;
    try {
      await _active;
    } catch (_) {
      // 进行中的操作异常由调用页面呈现。
    }
    await modelConfig?.close();
  }
}
