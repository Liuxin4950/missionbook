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
    required this.remoteDomainSnapshots,
    required this.remoteDomainDatasets,
    required this.localCaptured,
    required this.localDataset,
    required this.mergeResult,
    required this.localAttachments,
    required this.attachmentManifests,
  });

  final SyncScope scope;
  final RemoteSyncHead remoteHead;
  final Map<SyncScopeCategory, SyncSnapshot?> remoteDomainSnapshots;
  final Map<SyncScopeCategory, SyncDataset> remoteDomainDatasets;
  final CapturedLocalSnapshot localCaptured;
  final SyncDataset localDataset;
  final MergeResult mergeResult;
  final List<SnapshotAttachment> localAttachments;
  final List<List<SnapshotAttachment>> attachmentManifests;

  _MergeAttempt copyWith({
    MergeResult? mergeResult,
    List<SnapshotAttachment>? localAttachments,
  }) => _MergeAttempt(
    scope: scope,
    remoteHead: remoteHead,
    remoteDomainSnapshots: remoteDomainSnapshots,
    remoteDomainDatasets: remoteDomainDatasets,
    localCaptured: localCaptured,
    localDataset: localDataset,
    mergeResult: mergeResult ?? this.mergeResult,
    localAttachments: localAttachments ?? this.localAttachments,
    attachmentManifests: attachmentManifests,
  );
}

/// 分域快照同步编排（对应 `/api/v2/sync`）：
/// 仅拉取/合并/提交本机勾选且发生变化的业务域，正交域互不冲突，有依赖的域单事务原子提交。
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
  RemoteSyncHead? _lastRemoteHead;
  String? _lastRemoteHeadAccountId;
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
  RemoteSyncHead? get lastRemoteHead =>
      _lastRemoteHeadAccountId == _accountId ? _lastRemoteHead : null;

  /// 读取当前工作区的同步绑定信息（不触发网络请求），用于账号页与同步中心提前展示跨账号冲突引导。
  Future<SyncBinding?> readBinding() async {
    await initialize();
    return store.readBinding();
  }

  /// 更新缓存的云端头视图（供数据管理清理完成后即时同步展示）。
  void updateCachedRemoteHead(RemoteSyncHead? head) {
    _lastRemoteHead = head;
    _lastRemoteHeadAccountId = head == null ? null : _accountId;
    _confirmedSettings = null;
    _notify();
  }

  /// 主动外发等不可撤回的动作需要核对当前账号的已提交设置。
  /// 只缓存目标域设置和版本；每次授权都向服务端核实该版本仍是最新版本。
  ({String account, int version, Map<String, Object?> settings})?
  _confirmedSettings;

  void _rememberSettings(String account, StoredDomainBaseline? base) {
    _confirmedSettings = base == null
        ? null
        : (
            account: account,
            version: base.version,
            settings: {
              for (final row
                  in base.snapshot.tables['app_settings'] ?? const [])
                row['key'] as String: row['value'],
            },
          );
  }

  Future<bool> confirmsSetting(String key, String value) async {
    final account = _accountId;
    const domain = SyncScopeCategory.goals;
    bool ready() =>
        !_closed &&
        _initialized &&
        !_busy &&
        !_updatingPreferences &&
        _accountId == account &&
        _preferences.scope.contains(domain) &&
        !hasPendingConflicts &&
        _lastError == null;
    if (account == null || !ready()) return false;
    try {
      final binding = await store.readBinding();
      if (binding == null ||
          binding.account != account ||
          binding.server != serverUrl) {
        return false;
      }
      if (_confirmedSettings?.account != account) {
        _rememberSettings(account, (await store.readDomainBaselines())[domain]);
      }
      final base = _confirmedSettings;
      if (base == null || base.settings[key] != value || !ready()) return false;
      final head = await _remoteCall(remote.headDomains);
      return ready() &&
          base == _confirmedSettings &&
          head.domains[domain]?.version == base.version;
    } catch (_) {
      // 断网或基线不可读时只允许本地草案，不能回退到上次缓存的云端状态。
      return false;
    }
  }

  /// 轻量刷新云端各域版本与占用摘要，不下载任何分域快照字节。
  Future<RemoteSyncHead?> refreshHead() async {
    final accountId = _accountId;
    if (_closed || accountId == null || _runAuthorized == null) return null;
    try {
      await initialize();
      final head = await _remoteCall(remote.headDomains);
      if (!_closed && _accountId == accountId) {
        _lastRemoteHead = head;
        _lastRemoteHeadAccountId = accountId;
        _notify();
      }
      return lastRemoteHead;
    } catch (_) {
      return lastRemoteHead;
    }
  }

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
      _confirmedSettings = null;
      final scopeChanged = previous.scope != value.scope;
      if (scopeChanged) {
        // 取消勾选某类数据时立即清除该域本地基线：后续重新勾选将走无基线安全并集合并，
        // 避免把未跟踪期间的本地删除误传到云端，也不在本地留存不需要的域数据。
        for (final removed in previous.scope.categories.difference(
          value.scope.categories,
        )) {
          await store.clearDomainBaseline(removed);
        }
        _pendingConflictAttempt = null;
        if (_conflictCount > 0) {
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

  Future<T> storageCall<T>(
    String account,
    Future<T> Function(String) action,
  ) async {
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
    if (_closed ||
        _busy ||
        _active != null ||
        _updatingPreferences ||
        _preferences.automatic) {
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
    final remoteHead = await _remoteCall(remote.headDomains);
    _lastRemoteHead = remoteHead;
    _lastRemoteHeadAccountId = accountId;
    if (await store.readBinding() == null) {
      await store.bind(serverUrl, accountId);
    }
    final localCaptured = await store.captureLocalSnapshot();
    final localSnapshot = localCaptured.snapshot;
    // 全账号跨版本隔离：只要云端任意域存在不同结构版本或指纹，一律在写入/下载前明确拒绝，
    // 禁止空库或部分域勾选绕过版本门禁污染旧云端基线。
    for (final head in remoteHead.domains.values) {
      if (head.schemaVersion != localSnapshot.schemaVersion ||
          head.schemaFingerprint != localSnapshot.schemaFingerprint) {
        throw const SnapshotSyncSchemaMismatchException(
          '两台设备应用版本不一致，请先把两台设备升级到同一版本',
        );
      }
    }
    final storedBaselines = await store.readDomainBaselines();
    final baseDomainDatasets = <SyncScopeCategory, SyncDataset>{};
    final remoteDomainSnapshots = <SyncScopeCategory, SyncSnapshot?>{};
    final remoteDomainDatasets = <SyncScopeCategory, SyncDataset>{};

    for (final domain in SyncScopeCategory.values) {
      if (!scope.contains(domain)) continue;
      final rHead = remoteHead.domains[domain];
      final stored = storedBaselines[domain];
      final baseValid =
          stored != null &&
          stored.snapshot.schemaVersion == localSnapshot.schemaVersion &&
          stored.snapshot.schemaFingerprint == localSnapshot.schemaFingerprint;
      if (rHead == null) {
        remoteDomainSnapshots[domain] = null;
        remoteDomainDatasets[domain] = extractDomainDataset(
          catalog,
          const SyncDataset.empty(),
          domain,
        );
        baseDomainDatasets[domain] = extractDomainDataset(
          catalog,
          const SyncDataset.empty(),
          domain,
        );
      } else if (baseValid && stored.version == rHead.version) {
        // 本域云端版本未变：零下载直接复用本地分域基线。
        final baseDataset = extractDomainDataset(
          catalog,
          SyncDataset.fromSnapshot(catalog, stored.snapshot),
          domain,
        );
        remoteDomainSnapshots[domain] = stored.snapshot;
        remoteDomainDatasets[domain] = baseDataset;
        baseDomainDatasets[domain] = baseDataset;
      } else {
        final bytes = await _remoteCall(
          (token) =>
              remote.downloadDomainSnapshot(token, domain, rHead.version),
        );
        if (bytes.length != rHead.size || sha256Hex(bytes) != rHead.sha256) {
          throw SnapshotSyncException('下载的云端「${domain.label}」快照校验不一致');
        }
        SyncSnapshot downloaded;
        try {
          downloaded = SyncSnapshot.decodeGzip(bytes);
        } on FormatException {
          throw SnapshotSyncException('云端「${domain.label}」快照格式无效');
        }
        if (downloaded.domain != domain.name) {
          throw SnapshotSyncException('云端「${domain.label}」快照域标识不匹配');
        }
        if (downloaded.schemaVersion != localSnapshot.schemaVersion ||
            downloaded.schemaFingerprint != localSnapshot.schemaFingerprint) {
          throw const SnapshotSyncSchemaMismatchException(
            '两台设备应用版本不一致，请先把两台设备升级到同一版本',
          );
        }
        remoteDomainSnapshots[domain] = downloaded;
        remoteDomainDatasets[domain] = extractDomainDataset(
          catalog,
          SyncDataset.fromSnapshot(catalog, downloaded),
          domain,
        );
        baseDomainDatasets[domain] = baseValid
            ? extractDomainDataset(
                catalog,
                SyncDataset.fromSnapshot(catalog, stored.snapshot),
                domain,
              )
            : extractDomainDataset(catalog, const SyncDataset.empty(), domain);
      }
    }

    final baseDataset = SyncDataset.unionAll(
      catalog,
      baseDomainDatasets.values,
    );
    final remoteDataset = SyncDataset.unionAll(
      catalog,
      remoteDomainDatasets.values,
    );
    final localDataset = SyncDataset.fromSnapshot(
      catalog,
      localSnapshot,
    ).retainCatalog(catalog);

    final merged = threeWayMerge(
      catalog: catalog,
      base: baseDataset,
      local: localDataset,
      remote: remoteDataset,
      scope: scope,
    );
    final manifests = [
      localSnapshot.attachments,
      for (final snapshot in remoteDomainSnapshots.values)
        if (snapshot != null) snapshot.attachments,
    ];
    final localAttachments = _attachmentsForDataset(merged.merged, manifests);
    final validated = await store.validateMerge(
      merged,
      attachments: localAttachments,
    );
    return _MergeAttempt(
      scope: scope,
      remoteHead: remoteHead,
      remoteDomainSnapshots: remoteDomainSnapshots,
      remoteDomainDatasets: remoteDomainDatasets,
      localCaptured: localCaptured,
      localDataset: localDataset,
      mergeResult: validated,
      localAttachments: localAttachments,
      attachmentManifests: manifests,
    );
  }

  Map<SyncScopeCategory, SyncSnapshot> _buildDirtyDomainSnapshots(
    _MergeAttempt attempt,
    MergeResult validated,
  ) {
    final dirty = <SyncScopeCategory, SyncSnapshot>{};
    final now = _clock().toUtc();
    for (final domain in SyncScopeCategory.values) {
      if (!attempt.scope.contains(domain)) continue;
      final mergedDomain = validated.mergedForDomain(domain);
      final remoteDomain =
          attempt.remoteDomainDatasets[domain] ??
          extractDomainDataset(catalog, const SyncDataset.empty(), domain);
      if (_datasetsEqual(mergedDomain, remoteDomain)) continue;
      final attachments = _attachmentsForDataset(
        mergedDomain,
        attempt.attachmentManifests,
      );
      dirty[domain] = SyncSnapshot(
        domain: domain.name,
        schemaVersion: attempt.localCaptured.snapshot.schemaVersion,
        schemaFingerprint: attempt.localCaptured.snapshot.schemaFingerprint,
        deviceId: attempt.localCaptured.snapshot.deviceId,
        createdAt: now,
        tables: mergedDomain.toRows(),
        attachments: attachments,
      );
    }
    return dirty;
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
      final hasLocal = await store.hasAttachment(attachment.key);
      if (!hasLocal) {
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

  Future<void> _saveBaselinesAfterSync({
    required _MergeAttempt attempt,
    required Map<SyncScopeCategory, DomainCommitPayload> committedPayloads,
    required Map<SyncScopeCategory, RemoteDomainHead> committedHeads,
  }) async {
    for (final domain in attempt.scope.categories) {
      final committedHead = committedHeads[domain];
      final committedPayload = committedPayloads[domain];
      if (committedHead != null && committedPayload != null) {
        await store.saveDomainBaseline(
          StoredDomainBaseline(
            domain: domain,
            version: committedHead.version,
            snapshot: committedPayload.snapshot,
          ),
        );
        continue;
      }
      final existingHead = attempt.remoteHead.domains[domain];
      final existingSnapshot = attempt.remoteDomainSnapshots[domain];
      if (existingHead != null && existingSnapshot != null) {
        await store.saveDomainBaseline(
          StoredDomainBaseline(
            domain: domain,
            version: existingHead.version,
            snapshot: existingSnapshot,
          ),
        );
      }
    }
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
      final scope = _preferences.scope;
      _lastLocalDigest = await store.localContentDigest(scope: scope);
      final baselines = await store.readDomainBaselines();
      final account = _accountId;
      if (account != null) {
        _rememberSettings(account, baselines[SyncScopeCategory.goals]);
      } else {
        _confirmedSettings = null;
      }
      final hasChangesAfterCapture =
          scope.isNotEmpty &&
          await store.hasLocalDomainChanges(baselines, scope: scope);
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
    } catch (_) {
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
        final dirtySnapshots = _buildDirtyDomainSnapshots(
          mergeAttempt,
          mergeResult,
        );
        final needsUpload = dirtySnapshots.isNotEmpty;
        if (!needsApply && !needsUpload) {
          await _saveBaselinesAfterSync(
            attempt: mergeAttempt,
            committedPayloads: const {},
            committedHeads: const {},
          );
          await store.savePendingCommit(null);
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
        final uploadAttachments = _uniqueAttachments([
          for (final snapshot in dirtySnapshots.values) snapshot.attachments,
        ]);
        await _ensureAttachments(
          localAttachments: mergeAttempt.localAttachments,
          uploadAttachments: uploadAttachments,
          download: needsApply,
          upload: needsUpload,
        );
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
        var uploaded = false;
        var committedPayloads =
            const <SyncScopeCategory, DomainCommitPayload>{};
        var committedHeads = const <SyncScopeCategory, RemoteDomainHead>{};
        if (needsUpload) {
          final prepared = await _prepareCommitPayloads(
            dirtySnapshots: dirtySnapshots,
            remoteHead: mergeAttempt.remoteHead,
          );
          final result = await _remoteCall(
            (token) => remote.commitDomains(
              token,
              commitId: prepared.commitId,
              deviceId: mergeAttempt.localCaptured.snapshot.deviceId,
              schemaVersion: mergeAttempt.localCaptured.snapshot.schemaVersion,
              schemaFingerprint:
                  mergeAttempt.localCaptured.snapshot.schemaFingerprint,
              domains: prepared.payloads,
            ),
          );
          if (result == null) {
            await store.savePendingCommit(null);
            if (attempt >= _maxUploadAttempts) {
              throw const SnapshotSyncException('云端持续出现新版本，请稍后重试同步');
            }
            continue;
          }
          _lastRemoteHead = result.head;
          committedPayloads = prepared.payloads;
          committedHeads = result.committed;
          uploaded = true;
        }
        await _saveBaselinesAfterSync(
          attempt: mergeAttempt,
          committedPayloads: committedPayloads,
          committedHeads: committedHeads,
        );
        await store.savePendingCommit(null);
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

  List<SnapshotAttachment> _uniqueAttachments(
    List<List<SnapshotAttachment>> lists,
  ) {
    final byKey = <String, SnapshotAttachment>{};
    for (final list in lists) {
      for (final item in list) {
        byKey.putIfAbsent(item.key, () => item);
      }
    }
    final keys = byKey.keys.toList()..sort();
    return [for (final key in keys) byKey[key]!];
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

  Future<
    ({String commitId, Map<SyncScopeCategory, DomainCommitPayload> payloads})
  >
  _prepareCommitPayloads({
    required Map<SyncScopeCategory, SyncSnapshot> dirtySnapshots,
    required RemoteSyncHead remoteHead,
  }) async {
    final baseVersions = <SyncScopeCategory, int>{
      for (final domain in dirtySnapshots.keys)
        domain: remoteHead.domains[domain]?.version ?? 0,
    };
    final pending = await store.readPendingCommit();
    if (pending != null &&
        _sameDomainVersions(pending.domainBaseVersions, baseVersions)) {
      final createdAt = DateTime.fromMillisecondsSinceEpoch(
        pending.createdAtMillis,
        isUtc: true,
      );
      final candidatePayloads = <SyncScopeCategory, DomainCommitPayload>{};
      var allMatch = true;
      for (final entry in dirtySnapshots.entries) {
        final candidate = entry.value.copyWith(createdAt: createdAt);
        final bytes = candidate.encodeGzip();
        final digest = sha256Hex(bytes);
        if (pending.domainDigests[entry.key] != digest) {
          allMatch = false;
          break;
        }
        candidatePayloads[entry.key] = DomainCommitPayload(
          domain: entry.key,
          baseVersion: baseVersions[entry.key]!,
          sha256: digest,
          bytes: bytes,
          snapshot: candidate,
        );
      }
      if (allMatch) {
        return (commitId: pending.commitId, payloads: candidatePayloads);
      }
    }

    final createdAt = _clock().toUtc();
    final payloads = <SyncScopeCategory, DomainCommitPayload>{};
    final digests = <SyncScopeCategory, String>{};
    for (final entry in dirtySnapshots.entries) {
      final snapshot = entry.value.copyWith(createdAt: createdAt);
      final bytes = snapshot.encodeGzip();
      final digest = sha256Hex(bytes);
      digests[entry.key] = digest;
      payloads[entry.key] = DomainCommitPayload(
        domain: entry.key,
        baseVersion: baseVersions[entry.key]!,
        sha256: digest,
        bytes: bytes,
        snapshot: snapshot,
      );
    }
    final commitId = const Uuid().v4();
    await store.savePendingCommit(
      PendingDomainCommit(
        commitId: commitId,
        domainBaseVersions: baseVersions,
        domainDigests: digests,
        createdAtMillis: createdAt.millisecondsSinceEpoch,
      ),
    );
    return (commitId: commitId, payloads: payloads);
  }

  static bool _sameDomainVersions(
    Map<SyncScopeCategory, int> a,
    Map<SyncScopeCategory, int> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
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
      final localAttachments = _attachmentsForDataset(
        resolved.merged,
        attempt.attachmentManifests,
      );
      final validated = await store.validateMerge(
        resolved,
        attachments: localAttachments,
      );
      if (validated.hasConflicts) {
        _pendingConflictAttempt = attempt.copyWith(
          mergeResult: validated,
          localAttachments: localAttachments,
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
      final dirtySnapshots = _buildDirtyDomainSnapshots(attempt, validated);
      final needsUpload = dirtySnapshots.isNotEmpty;
      if (needsApply || needsUpload) {
        final uploadAttachments = _uniqueAttachments([
          for (final snapshot in dirtySnapshots.values) snapshot.attachments,
        ]);
        await _ensureAttachments(
          localAttachments: localAttachments,
          uploadAttachments: uploadAttachments,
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
      _pendingConflictAttempt = null;
      _conflictCount = 0;
      await store.writePendingConflictCount(0);
      _notify();
      var uploaded = false;
      var committedPayloads = const <SyncScopeCategory, DomainCommitPayload>{};
      var committedHeads = const <SyncScopeCategory, RemoteDomainHead>{};
      if (needsUpload) {
        final prepared = await _prepareCommitPayloads(
          dirtySnapshots: dirtySnapshots,
          remoteHead: attempt.remoteHead,
        );
        final commitResult = await _remoteCall(
          (token) => remote.commitDomains(
            token,
            commitId: prepared.commitId,
            deviceId: attempt.localCaptured.snapshot.deviceId,
            schemaVersion: attempt.localCaptured.snapshot.schemaVersion,
            schemaFingerprint: attempt.localCaptured.snapshot.schemaFingerprint,
            domains: prepared.payloads,
          ),
        );
        if (commitResult == null) {
          await store.savePendingCommit(null);
          throw const SnapshotSyncException('云端已有新版本，请重新同步');
        }
        _lastRemoteHead = commitResult.head;
        committedPayloads = prepared.payloads;
        committedHeads = commitResult.committed;
        uploaded = true;
      }
      await _saveBaselinesAfterSync(
        attempt: attempt,
        committedPayloads: committedPayloads,
        committedHeads: committedHeads,
      );
      await store.savePendingCommit(null);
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
      _confirmedSettings = null;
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
    _lastRemoteHead = null;
    _lastRemoteHeadAccountId = null;
    _conflictCount = 0;
    _lastSuccessAt = null;
    _confirmedSettings = null;
    _lastError = null;
    _lastLocalDigest = null;
    _notify();
  }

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

  void onAppResumed() {
    _foreground = true;
    if (_initialized &&
        _preferences.automatic &&
        _preferences.scope.isNotEmpty) {
      _startPolling();
    }
    unawaited(_pull());
  }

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

  /// 用当前同步范围的聚合摘要与上次观察值比较，静默 90 秒后再上传。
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
      final baselines = await store.readDomainBaselines();
      if (!await store.hasLocalDomainChanges(baselines, scope: scope)) {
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
    _confirmedSettings = null;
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
