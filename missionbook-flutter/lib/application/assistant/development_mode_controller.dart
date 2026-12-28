import 'dart:async';
import 'dart:convert';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'assistant_provider_catalog.dart'
    show ProviderCatalog, ProviderConfig, ProviderModel;
import 'development_compatibility.dart';
import 'development_model_sync.dart';
import 'development_runtime.dart';
import 'development_interop.dart';
import 'missionbook_bridge.dart';
import 'development_session_features.dart';
import 'development_workbench.dart';
part 'development_mode_controller_model_sync.dart';

typedef DevelopmentCredentialResolver =
    Future<String?> Function(ProviderConfig provider);
typedef DevelopmentClientConnector =
    Future<DshClient> Function(String launchUrl);
String developmentPermissionLabel(String value, [String? fallback]) =>
    switch (value) {
      'read-only' => '只读',
      'workspace-write' => '工作区写入',
      'danger-full-access' => '完全访问',
      'auto' => '自动',
      'custom' => '自定义',
      _ => (fallback == null || fallback.trim().isEmpty) ? value : fallback,
    };

/// 这里绝不自动选择 `danger-full-access`；完全访问只能由用户在设置中显式选择。
String chooseInitialPermissionPreset({
  required String dshDefault,
  required List<String> values,
}) {
  if (dshDefault.isNotEmpty &&
      dshDefault != 'danger-full-access' &&
      values.contains(dshDefault)) {
    return dshDefault;
  }
  for (final candidate in const ['workspace-write', 'read-only']) {
    if (values.contains(candidate)) return candidate;
  }
  return values.where((value) => value != 'danger-full-access').firstOrNull ??
      '';
}

/// DSH 审批/提问提交结果，用于把失败、重复、无会话与成功区分开。
enum DshRespondStatus { submitted, duplicate, noSession, failed }

final class DshRespondResult {
  const DshRespondResult(this.status, {this.message});
  final DshRespondStatus status;
  final String? message;
  bool get isSuccess => status == DshRespondStatus.submitted;
}

class DevelopmentModeController extends ChangeNotifier {
  DevelopmentModeController({
    LocalDevelopmentRuntime? runtime,
    this.bridge,
    DevelopmentModeSettingsStore? settingsStore,
    DevelopmentCredentialResolver? resolveCredential,
    DevelopmentClientConnector? connectClient,
    DevelopmentWorkbenchLoaderFactory? workbenchLoaderFactory,
    List<Duration>? reconnectBackoff,
    bool? supported,
  }) : _runtime = runtime ?? LocalDevelopmentRuntime(),
       _settingsStore = settingsStore ?? DevelopmentModeSettingsStore(),
       _resolveCredential = resolveCredential ?? ((_) async => null),
       _connectClient =
           connectClient ??
           ((launchUrl) => DshClient.connect(launchUrl: launchUrl)),
       _workbenchLoaderFactory =
           workbenchLoaderFactory ?? DshDevelopmentWorkbenchLoader.new,
       _reconnectBackoff = reconnectBackoff ?? _defaultReconnectBackoff,
       _supportedOverride = supported;
  static const _newDraftKey = '__development_new__';
  static const List<Duration> _defaultReconnectBackoff = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];
  final MissionBookBridge? bridge;
  final LocalDevelopmentRuntime _runtime;

  late final _interop = DevelopmentInterop(
    _runtime,
    bridge,
    onChanged: _notify,
  );
  bool get bridgeEnabled => _interop.enabled;
  bool get fullBridgeAccess => _interop.fullAccess;
  void setFullBridgeAccess(bool value) {
    if (!bridgeEnabled ||
        environmentBusy ||
        runtimeStatus.running ||
        bridge?.active == true) {
      return;
    }
    _interop.fullAccess = value;
    _notify();
  }

  Future<void> setBridgeEnabled(bool enabled) async {
    if (_conn.disposed ||
        (enabled && (runtimeStatus.running || environmentBusy))) {
      return;
    }
    await _interop.setEnabled(enabled);
  }

  /// 仅供用户确认重启后调用。旧进程停止前不注入授权，保留原来的连接方式。
  Future<void> restartWithScheduleBridge() async {
    if (_conn.disposed ||
        bridge == null ||
        bridgeEnabled ||
        environmentBusy ||
        activating ||
        sending ||
        isRunning ||
        !runtimeStatus.running) {
      return;
    }
    final reconnect = connected;
    _conn.configuringBridge = true;
    _conn.error = null;
    _notify();
    try {
      await disconnect();
      if (_conn.disposed) return;
      if (runtimeStatus.running || !runtimeStatus.installed) {
        _conn.error = '未能确认旧环境已停止，日程互通未开启。请检查环境状态后重试。';
        return;
      }
      await _interop.setEnabled(true);
      if (_conn.disposed || !bridgeEnabled) return;
      if (reconnect) {
        await activate(config: _models.modelConfig);
      } else {
        await startRuntimeOnly();
      }
    } catch (error) {
      _conn.error = describeError(error);
      await setBridgeEnabled(false);
    } finally {
      _conn.configuringBridge = false;
      _notify();
    }
  }

  final DevelopmentModeSettingsStore _settingsStore;
  final DevelopmentCredentialResolver _resolveCredential;
  final DevelopmentClientConnector _connectClient;
  final DevelopmentWorkbenchLoaderFactory _workbenchLoaderFactory;
  final List<Duration> _reconnectBackoff;
  final bool? _supportedOverride;
  final _DevConnection _conn = _DevConnection();
  var _ws = _DevWorkspace();
  final _DevSession _sess = _DevSession();
  final _DevModelSync _models = _DevModelSync();
  final _DevWorkbench _wb = _DevWorkbench();
  final _DevSettings _st = _DevSettings();
  @visibleForTesting
  Duration sessionSnapshotTimeout = const Duration(seconds: 12);
  bool get supported =>
      _supportedOverride ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.linux));
  bool get isWindowsNative =>
      _runtime.hostKind == DevelopmentRuntimeHostKind.windowsNative;
  bool get isLinuxNative =>
      _runtime.hostKind == DevelopmentRuntimeHostKind.linuxNative;
  bool get isNativeDesktop => isWindowsNative || isLinuxNative;
  bool get supportsBackendSelection => _runtime.supportsBackendSelection;
  bool get supportsEmbeddedWebView =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);
  bool get syncModelsToDsh => _st.settings.syncModelsToDsh;
  DevelopmentViewMode get viewMode => _st.settings.viewMode;
  String? get webLaunchUrl {
    final candidate = (_conn.launchUrl ?? _conn.runtimeStatus.launchUrl)
        ?.trim();
    if (candidate == null || candidate.isEmpty) return null;
    return candidate;
  }

  bool get webReady => runtimeStatus.running && webLaunchUrl != null;
  bool get loading => _conn.loading;
  bool get activating => _conn.activating;
  bool get installing => _conn.installing;
  bool get repairingNode => _conn.repairingNode;
  bool get refreshingTools => _conn.refreshingTools;
  bool get hasActiveTask => sending || isRunning || runningCommand || sessions.any((s) => s.running);
  bool get maintenanceBusy => environmentBusy || checkingUpdate || activating || loading ||
      refreshingTools || openingSession || syncingModels || _models.changingModel;
  Duration get installElapsed => _conn.installTimer.elapsed;
  String? get installTarget => _conn.installTarget;
  Duration get installQuietTime => installElapsed - _conn.lastProgressAt;
  bool get cancelling => _conn.cancelling;
  bool get checkingUpdate => _conn.checkingUpdate;
  bool get starting => _conn.starting;
  bool get connecting => _conn.connecting;
  bool get sending => _sess.sending;
  bool get probingRoot => _conn.probingRoot;
  DshClient? get client => _conn.client;
  bool get connected => _conn.client != null;
  bool get isRunning => _sess.transcript.running;
  bool get syncingModels => _models.syncingModels;
  bool get environmentBusy =>
      installing || starting || connecting || _conn.configuringBridge;
  DevelopmentRuntimeStatus get runtimeStatus => _conn.runtimeStatus;
  DevelopmentRuntimeProgress? get progress => _conn.progress;
  DevelopmentRuntimeUpdate? get update => _conn.update;
  String? get error => _conn.error;
  String? get modelWarning => _models.modelWarning;
  String? get settingsError => _conn.settingsError;
  bool get sandboxUnavailable {
    return _conn.sandboxUnavailable;
  }

  static bool _isSandboxFailure(String result) =>
      result.contains('SANDBOX_UNAVAILABLE') ||
      result.contains('sandbox unavailable') ||
      result.contains('no sandbox backend') ||
      (result.contains('sandbox mode') && result.contains('requested')) ||
      result.contains('沙箱不可用');
  List<DevelopmentSlashCommand> get slashCommands => _sess.slashCommands;
  List<SkillInfo> get sessionSkills => _sess.sessionSkills;
  bool get runningCommand => _sess.runningCommand;
  bool get planModeActive => _sess.planModeActive;
  bool get updatingGoal => _sess.updatingGoal;
  DevelopmentSessionUsage get sessionUsage => _sess.sessionUsage;
  bool get canExportSessionLog => _conn.client?.canExportSessionLog ?? false;
  bool get canListReferences => _conn.client?.canListReferences ?? false;
  bool get canManageGoal => _conn.client?.canChangeGoal ?? false;
  DevelopmentFeatureSupport get featureSupport => _conn.featureSupport;
  DevelopmentWorkbenchSnapshot? get workbench => _wb.workbench;
  bool get workbenchLoading => _wb.workbenchLoading;
  String? get workbenchError => _wb.workbenchError;
  bool get workbenchNeedsRestart => _wb.workbenchNeedsRestart;
  static String workbenchBundleKey(String name) => 'bundle:$name';
  static String workbenchPluginKey(String entryId) => 'plugin:$entryId';
  bool isWorkbenchBusy(String key) => _wb.workbenchBusy.contains(key);
  DevelopmentCompatibilityState get compatibility =>
      classifyDshVersion(_conn.runtimeStatus.dshVersion);
  String get diagnosticsText {
    final status = runtimeStatus;
    final toolchain = status.toolchain;
    final support = _conn.featureSupport;
    final root = _conn.rootStatus;
    final rootText = !root.checked
        ? 'unchecked'
        : root.available
        ? 'available · ${root.manager.isEmpty ? 'generic' : root.manager}'
              '${root.suPath == null || root.suPath!.isEmpty ? '' : ' · ${root.suPath}'}'
        : 'unavailable · ${root.reasonCode.isEmpty ? 'unknown' : root.reasonCode}';
    final lines = [
      'host: ${switch (_runtime.hostKind) {
        DevelopmentRuntimeHostKind.windowsNative => 'windows-native',
        DevelopmentRuntimeHostKind.linuxNative => 'linux-native',
        DevelopmentRuntimeHostKind.androidLinux => 'android-linux',
      }}',
      if (supportsBackendSelection) 'backend: ${backend.wireName}',
      if (supportsBackendSelection) 'root: $rootText',
      'runtimeVersion: ${_orUnknown(status.runtimeVersion)}',
      'dshVersion: ${_orUnknown(status.dshVersion)}',
      'nodeVersion: ${_orUnknown(status.nodeVersion)}',
      if (isNativeDesktop) 'nodeSource: ${status.isolatedNode ? 'isolated' : 'system'}',
      if (status.requiredNodeRange case final range?) 'nodeEngines: $range',
      if (sessionIssue case final issue?) 'sessionIssue: ${issue.name}',
      'ubuntuVersion: ${_orUnknown(status.ubuntuVersion)}',
      'bridgeVersion: ${_orUnknown(status.bridgeVersion)}',
      'platform: ${_orUnknown(_conn.runtimePlatform)}',
      'arch: ${_orUnknown(status.abi.isNotEmpty ? status.abi : _conn.runtimeArch)}',
      if (toolchain.isNotEmpty)
        'toolchain: ${toolchain.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
      if (status.runtimeWarning case final runtimeWarning?)
        'runtimeWarning: $runtimeWarning',
      'compatibility: ${compatibility.name}',
      'featureSupport: pluginBundles=${support.canReadPluginBundles}, '
          'pluginEntries=${support.canReadPluginEntries}, '
          'toggleBundles=${support.canTogglePluginBundles}, '
          'togglePlugins=${support.canTogglePluginEntries}, '
          'skills=${support.canReadSkills}, '
          'skillFiles=${support.canReadSkillFiles}, '
          'runtimeCapabilities=${support.canReadRuntimeCapabilities}, '
          'nativeUi=${support.canReachNativeUi}',
      if (_conn.error case final error?) 'error: $error',
    ];
    return redactDevelopmentDiagnostics(lines.join('\n'));
  }

  static String _orUnknown(String? value) =>
      value == null || value.isEmpty ? 'unknown' : value;
  DevelopmentBackend get backend => _st.settings.backend;
  DevelopmentRootStatus get rootStatus => _conn.rootStatus;
  List<Workspace> get workspaces => _ws.workspaces;
  List<SessionSummary> get sessions => _ws.sessions;
  String? get currentSessionId => _sess.currentSessionId;
  bool get openingSession => _sess.openingSession;
  bool get isCurrentSessionBlank => currentSession?.blank == true;
  bool get canReuseBlankSession => isCurrentSessionBlank && sessionIssue == null;
  ChatTranscript get transcript => _sess.transcript;
  List<ApprovalRequest> get pendingApprovals =>
      _sess.transcript.pendingApprovals.values.toList(growable: false);
  List<TodoItem> get todos => _sess.transcript.todos ?? const <TodoItem>[];
  List<UserQuestionRequest> get pendingQuestions =>
      _sess.transcript.pendingQuestions.values.toList(growable: false);
  List<QueuedPrompt> get queuedPrompts => _sess.transcript.inbox;
  DevelopmentSessionIssue? get sessionIssue => _sess.issue;

  void _recordSessionError(Object error) {
    _sess.issue = DevelopmentSessionIssue.fromError(error);
    _conn.error = _sess.issue == null ? describeError(error) : null;
  }

  bool get sessionReconnecting => _sess.sessionReconnecting;
  List<({String value, String name, String? description})>
  get permissionOptions => _sess.permissionOptions;
  String get permissionPreset =>
      _sess.livePermissionPreset ??
      _sess.transcript.projections.permissionPreset ??
      _st.settings.permissionPreset;
  bool isAnsweringApproval(String eventId) =>
      _sess.answeringApprovals.contains(eventId);
  bool isAnsweringQuestion(String eventId) =>
      _sess.answeringQuestions.contains(eventId);
  SessionSummary? get currentSession {
    final id = _sess.currentSessionId;
    if (id == null) return null;
    for (final session in _ws.sessions) {
      if (session.sessionId == id) return session;
    }
    return null;
  }

  String? get currentSessionTitle {
    final session = currentSession;
    if (session == null) return null;
    return sessionTitle(session);
  }

  String get workspacePath =>
      _sess.transcript.header?.cwd ??
      currentSession?.cwd ??
      preferredWorkspace?.path ??
      '';
  Workspace? get preferredWorkspace => _ws.preferred;

  Workspace? get currentWorkspace {
    final path = workspacePath;
    if (path.isEmpty) return preferredWorkspace;
    for (final workspace in _ws.workspaces) {
      if (workspace.path == path) return workspace;
    }
    for (final workspace in _ws.workspaces) {
      if (workspace.sessionIds.contains(_sess.currentSessionId)) {
        return workspace;
      }
    }
    return preferredWorkspace;
  }

  ProviderModel? _targetModel(ProviderCatalog config) =>
      missionBookModelForSelection(config, _models.activeModelSelection) ??
      config.selectableModel(_st.settings.modelProfileId) ??
      config.selectableModel(config.selection.defaultProfileId) ??
      config.choices.firstOrNull?.model;
  ProviderModel? get _selectedModel =>
      _models.modelConfig == null ? null : _targetModel(_models.modelConfig!);
  String get modelDisplayName {
    if (!_st.settings.syncModelsToDsh) {
      final hostModel = _models.activeModelSelection?.model.trim();
      if (hostModel != null && hostModel.isNotEmpty) return hostModel;
      return '由 DSH 管理';
    }
    return _selectedModel?.label ?? '未选择模型';
  }

  ProviderCatalog? get selectableModelCatalog =>
      syncModelsToDsh ? _models.modelConfig : null;
  String? get selectedProfileId => syncModelsToDsh ? _selectedModel?.profileId : null;
  bool get supportsImages {
    if (_st.settings.syncModelsToDsh) {
      return _selectedModel?.supportsImages ?? false;
    }
    final selection = _models.activeModelSelection;
    final settings = _models.hostProviderSettings;
    if (selection == null || settings == null) return true;
    final profile = settings.byRoute(selection.provider);
    if (profile == null) return true;
    final spec = profile.models
        .where((model) => model.id == selection.model)
        .firstOrNull;
    if (spec == null) return true;
    return spec.acceptsImages(
      routeDefault: profile.defaultInput ?? const ['text'],
    );
  }

  bool get canChangeModel =>
      connected &&
      !_conn.disposed &&
      !loading &&
      !isRunning &&
      !sending &&
      !syncingModels &&
      !_models.changingModel &&
      !_sess.openingSession &&
      !_sess.awaitingRestoredModel &&
      !activating &&
      !installing &&
      !starting &&
      !connecting;
  List<String> _offeredEfforts(ProviderModel target, ModelInfo? info) => [
    for (final effort in target.offeredEfforts)
      if (info?.efforts.any((option) => option.id == effort.name) ?? false)
        effort.name,
  ];
  List<String> get offeredReasoningEfforts {
    if (!syncModelsToDsh) return const [];
    final model = _selectedModel;
    final catalog = _models.hostModels;
    if (model == null || catalog == null) return const [];
    return _offeredEfforts(model, findDevelopmentModel(catalog, model));
  }

  String? get selectedReasoningEffort {
    final effort = _models.activeModelSelection?.reasoningEffort;
    return offeredReasoningEfforts.contains(effort) ? effort : null;
  }

  String get draft =>
      _sess.drafts[_sess.currentSessionId ?? _newDraftKey] ?? '';
  void saveDraft(String text) {
    final key = _sess.currentSessionId ?? _newDraftKey;
    if (text.isEmpty) {
      _sess.drafts.remove(key);
    } else {
      _sess.drafts[key] = text;
    }
  }

  String sessionTitle(SessionSummary session) {
    final title = session.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    return session.blank ? '新会话' : '开发会话';
  }

  String sessionPath(SessionSummary session) {
    final cwd = session.cwd;
    if (cwd != null && cwd.isNotEmpty) return cwd;
    for (final workspace in _ws.workspaces) {
      if (workspace.sessionIds.contains(session.sessionId)) {
        return workspace.path;
      }
    }
    return '';
  }

  Workspace? workspaceForSession(SessionSummary session) {
    final path = sessionPath(session);
    for (final workspace in _ws.workspaces) {
      if (workspace.path == path ||
          workspace.sessionIds.contains(session.sessionId)) {
        return workspace;
      }
    }
    return null;
  }

  List<SessionSummary> sessionsMatching(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _ws.sessions;
    return [
      for (final session in _ws.sessions)
        if (sessionTitle(session).toLowerCase().contains(normalized) ||
            sessionPath(session).toLowerCase().contains(normalized))
          session,
    ];
  }

  void updateModelConfig(ProviderCatalog config) {
    final serialized = jsonEncode(config.toJson());
    if (_models.lastModelConfigJson == serialized &&
        identical(_models.modelConfig, config)) {
      return;
    }
    if (_models.lastModelConfigJson == serialized) {
      _models.modelConfig = config;
      return;
    }
    _models.modelConfig = config;
    _models.lastModelConfigJson = serialized;
    _models.modelSyncGeneration++;
    _models.modelsDirty = true;
    _models.providersSynced = false;
    _notify();
    if (_conn.client != null &&
        !_conn.disposed &&
        _st.settings.syncModelsToDsh &&
        !isRunning &&
        !sending &&
        !_sess.openingSession &&
        !_sess.awaitingRestoredModel) {
      unawaited(_syncModels());
    }
  }

  Future<void> _loadSettings() => _st.settingsLoad ??= _settingsStore
      .load()
      .timeout(const Duration(seconds: 2))
      .then<void>((settings) {
        _st.settings = settings;
        _conn.settingsError = null;
      })
      .catchError((Object error) {
        _conn.settingsError = _describeSettingsLoadFailure(error);
        _st.settingsLoad = null;
        _notify();
      });
  String _describeSettingsLoadFailure(Object error) {
    if (error is FormatException || error is TypeError) {
      return '开发模式设置已损坏，已使用默认值；请重新选择模型与运行方式。';
    }
    if (error is TimeoutException) {
      return '读取开发模式设置超时，已使用默认值，请稍后重试。';
    }
    return '开发模式设置读取失败，已使用默认值：${_sanitize(describeError(error))}';
  }

  Future<void> initialize() async {
    await _loadSettings();
    if (!supported) {
      _conn.loading = false;
      _notify();
      return;
    }
    _conn.progressEvents ??= _runtime.progress.listen(
      _onProgress,
      onError: (Object _) {},
    );
    if (!_conn.statusLoaded) await refreshStatus();
  }

  void _onProgress(DevelopmentRuntimeProgress progress) {
    _conn.lastProgressAt = installElapsed;
    _conn.progress = progress;
    _notify();
  }

  Future<void> refreshStatus() async {
    if (!supported) {
      _conn.loading = false;
      _conn.statusLoaded = true;
      _notify();
      return;
    }
    try {
      _conn.runtimeStatus = await _runtime
          .status(backend: _st.settings.backend)
          .timeout(const Duration(seconds: 5));
      _conn.statusLoaded = true;
    } catch (error) {
      _conn.error = describeError(error);
    } finally {
      _conn.loading = false;
      _notify();
    }
  }

  Future<void> activate({ProviderCatalog? config}) async {
    if (config != null) updateModelConfig(config);
    if (!supported || _conn.disposed) {
      _conn.loading = false;
      _notify();
      return;
    }
    if (_conn.installing ||
        _conn.activating ||
        _conn.connecting ||
        _conn.starting ||
        _models.changingModel ||
        _sess.openingSession) {
      return;
    }
    final generation = ++_conn.activationGeneration;
    _conn.activating = true;
    _notify();
    try {
      await initialize();
      if (generation != _conn.activationGeneration || _conn.disposed) return;
      if (!_conn.runtimeStatus.installed) return;
      if (_conn.client != null) {
        if (_models.modelsDirty) await _syncModels();
        return;
      }
      await _connect();
    } catch (error) {
      if (generation != _conn.activationGeneration || _conn.disposed) return;
      _conn.error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      if (generation == _conn.activationGeneration) {
        _conn.activating = false;
        _notify();
      }
    }
  }

  Future<void> refreshTools() async {
    if (!supported || _conn.disposed || maintenanceBusy) return;
    _conn.refreshingTools = true;
    _conn.error = null;
    _notify();
    try {
      final generation = _conn.connectionGeneration;
      final status = await _runtime.status(backend: backend).timeout(const Duration(seconds: 15));
      if (_conn.disposed || generation != _conn.connectionGeneration) return;
      if (status.runtimeVersion != runtimeStatus.runtimeVersion) _conn.update = null;
      _applyRuntimeStatus(status);
    } catch (error) {
      _conn.error = describeError(error);
    } finally {
      _conn.refreshingTools = false;
      _notify();
    }
  }

  Future<void> install({bool connect = true}) =>
      _install(connect: connect, nodeOnly: false);

  Future<void> repairNode() async {
    if (!isWindowsNative || !runtimeStatus.installed || runtimeStatus.nodeCompatible != false) return;
    await _install(connect: connected, nodeOnly: true);
  }

  Future<void> _install({required bool connect, required bool nodeOnly}) async {
    if (_conn.disposed || _conn.installing || _conn.starting || !supported ||
        checkingUpdate || refreshingTools || (nodeOnly && maintenanceBusy)) {
      return;
    }
    if (hasActiveTask) {
      _conn.error = '请先等待开发任务结束，再更新环境。';
      _notify();
      return;
    }
    final restartOnly = nodeOnly && !connect && runtimeStatus.running;
    var success = false;
    _conn.repairingNode = nodeOnly;
    _conn.installing = true;
    _conn.installTimer
      ..reset()
      ..start();
    _conn.lastProgressAt = Duration.zero;
    _conn.installTarget = !nodeOnly && _conn.update?.updateAvailable == true
        ? _conn.update?.remoteVersion
        : null;
    _invalidateConnectionOperations();
    _conn.cancelling = false;
    _conn.error = null;
    _conn.progress = null;
    if (!nodeOnly) _conn.update = null;
    _notify();
    try {
      if (bridge?.active == true) await setBridgeEnabled(false);
      if (_conn.client != null) await _closeClientOnly();
      if (_conn.runtimeStatus.running) await _runtime.stop();
      _conn.wantsConnection = false;
      _conn.runtimeStartedByController = false;
      await _refreshStatusQuiet();
      if (_conn.cancelling || _conn.disposed) return;
      if (runtimeStatus.running) {
        throw StateError('未能确认环境已停止，未执行更新。请稍后重试。');
      }
      _conn.runtimeStatus = nodeOnly ? await _runtime.repairNode() : await _runtime.install();
      if (_conn.disposed) return;
      success = true;
      _conn.statusLoaded = true;
      _conn.progress = const DevelopmentRuntimeProgress(
        phase: 'installed',
        received: 1,
        total: 1,
      );
      _notify();
      if (connect) {
        await _connect(allowWhileInstalling: true);
      } else {
        await _refreshStatusQuiet();
      }
    } catch (error) {
      _conn.error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      _conn.installTimer.stop();
      _conn.repairingNode = false;
      _conn.installTarget = null;
      _conn.progress = null;
      _conn.installing = false;
      _conn.cancelling = false;
      _notify();
    }
    if (success && restartOnly) await startRuntimeOnly();
  }

  Future<void> cancelInstall() async {
    if (!_conn.installing || _conn.cancelling) return;
    _conn.cancelling = true;
    _notify();
    try {
      await _runtime.cancelInstall();
    } catch (error) {
      _conn.error = describeError(error);
      _conn.cancelling = false;
      _notify();
    }
  }

  Future<DevelopmentRuntimeUpdate?> checkUpdate() async {
    if (!supported || _conn.installing || _conn.checkingUpdate) {
      return _conn.update;
    }
    _conn.checkingUpdate = true;
    _conn.update = null;
    _conn.error = null;
    _notify();
    try {
      _conn.update = await _runtime.checkUpdate();
      return _conn.update;
    } catch (error) {
      _conn.error = describeError(error);
      return null;
    } finally {
      _conn.checkingUpdate = false;
      _notify();
    }
  }

  Future<void> upgrade() async {
    if (!runtimeStatus.installed) return;
    await install(connect: true);
  }

  static const _retryableRootReasons = {'root_timeout', 'root_exec_failed'};
  Future<void> probeRoot({bool force = false}) {
    final running = _conn.rootProbeOperation;
    if (running != null) return running;
    if (!supported || !supportsBackendSelection || _conn.disposed) {
      return Future<void>.value();
    }
    if (!force &&
        _conn.rootStatus.checked &&
        !_retryableRootReasons.contains(_conn.rootStatus.reasonCode)) {
      return Future<void>.value();
    }
    final operation = _runRootProbe(force: force);
    _conn.rootProbeOperation = operation;
    return operation;
  }

  Future<void> _runRootProbe({required bool force}) async {
    _conn.probingRoot = true;
    _conn.error = null;
    _notify();
    try {
      _conn.rootStatus = await _runtime.probeRoot(force: force);
      if (_conn.rootStatus.checked && !_conn.rootStatus.available) {
        _conn.error = _rootFailureText(_conn.rootStatus);
      }
    } catch (error) {
      _conn.rootStatus = const DevelopmentRootStatus(
        reasonCode: 'root_probe_failed',
      );
      _conn.error = describeError(error);
    } finally {
      _conn.probingRoot = false;
      _conn.rootProbeOperation = null;
      _notify();
    }
  }

  String _rootManagerLabel(DevelopmentRootStatus status) {
    final manager = status.manager.trim();
    return manager.isEmpty || manager.toLowerCase() == 'generic'
        ? 'Root 管理器'
        : manager;
  }

  String _rootFailureText(DevelopmentRootStatus status) {
    final manager = _rootManagerLabel(status);
    return switch (status.reasonCode) {
      'root_timeout' => '$manager 授权等待超时，请在 KernelSU / Magisk 弹窗中点“允许”后重试。',
      'root_unavailable' => '设备未安装 Root 管理器；继续用标准模式即可。',
      'root_probe_failed' => 'Root 检测失败，请稍后重试。',
      'root_denied' => '$manager 授权被拒绝，请在弹窗中允许后重试。',
      'chroot_unavailable' =>
        '当前系统缺少 chroot/mount/umount，无法使用 chroot；继续用标准模式即可。',
      _ => 'Root 授权被拒绝，chroot 运行方式不可用；继续用标准模式即可。',
    };
  }

  Future<bool> selectBackend(DevelopmentBackend backend) async {
    if (!supported || !supportsBackendSelection || _conn.disposed) return false;
    if (backend == _st.settings.backend) return true;
    if (backend == DevelopmentBackend.chroot) {
      if (!_conn.rootStatus.available) {
        await probeRoot(force: _conn.rootStatus.checked);
      }
      if (!_conn.rootStatus.available) {
        _conn.error = _rootFailureText(_conn.rootStatus);
        _notify();
        return false;
      }
    }
    if (_conn.installing ||
        _conn.activating ||
        _conn.starting ||
        _conn.connecting) {
      _conn.error = '开发环境正在忙，请等待当前操作结束后再切换运行方式。';
      _notify();
      return false;
    }
    final previous = _st.settings.backend;
    _conn.error = null;
    _notify();
    await disconnect(stopRuntime: true);
    try {
      _st.settings = _st.settings.copyWith(backend: backend);
      await _enqueueSettingsWrite(() => _settingsStore.save(_st.settings));
      _conn.runtimeStatus = await _runtime
          .status(backend: backend)
          .timeout(const Duration(seconds: 2));
      _conn.statusLoaded = true;
      _conn.loading = false;
      _notify();
      return true;
    } catch (error) {
      _st.settings = _st.settings.copyWith(backend: previous);
      await _saveSettingsQuiet();
      _conn.error = describeError(error);
      await _refreshStatusQuiet();
      _notify();
      return false;
    }
  }

  Future<void> startRuntimeOnly() async {
    if (_conn.disposed ||
        !supported ||
        _conn.installing ||
        _conn.activating ||
        _conn.starting ||
        _conn.connecting) {
      return;
    }
    final generation = _conn.connectionGeneration;
    bool current() =>
        !_conn.disposed && generation == _conn.connectionGeneration;
    _conn.starting = true;
    _conn.error = null;
    _notify();
    try {
      final launchUrl = await _interop.start(backend);
      if (!current()) return;
      _conn.runtimeStartedByController = true;
      _conn.launchUrl = launchUrl;
      await _refreshStatusQuiet();
    } catch (error) {
      if (!current()) return;
      _conn.error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      if (current()) {
        _conn.starting = false;
        _notify();
      }
    }
  }

  Future<void> stopEnvironment() => disconnect(stopRuntime: true);

  Future<void> _connect({bool allowWhileInstalling = false}) async {
    if (_conn.disposed) return;
    if (_conn.client != null) {
      if (_models.modelsDirty) await _syncModels();
      return;
    }
    if ((_conn.installing && !allowWhileInstalling) ||
        _conn.starting ||
        _conn.connecting) {
      return;
    }
    final generation = ++_conn.connectionGeneration;
    _conn.wantsConnection = true;
    _conn.error = null;
    _conn.starting = true;
    _notify();
    String launchUrl;
    try {
      launchUrl = await _interop.start(backend);
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      _conn.runtimeStartedByController = true;
      _conn.launchUrl = launchUrl;
      _conn.runtimeStatus = _conn.runtimeStatus.copyWith(
        backend: _st.settings.backend,
        installed: true,
        running: true,
        launchUrl: launchUrl,
      );
    } catch (error) {
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      _conn.error = describeError(error);
      await _refreshStatusQuiet();
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      _conn.starting = false;
      _notify();
      return;
    }
    _conn.starting = false;
    _conn.connecting = true;
    _notify();
    DshClient? client;
    try {
      client = await _connectClient(launchUrl);
      if (generation != _conn.connectionGeneration || _conn.disposed) {
        await client.close();
        return;
      }
      _conn.client = client;
      _wb.workbenchLoader = _workbenchLoaderFactory(client);
      _models.lastResolvedKeys.clear();
      unawaited(_loadConnectionCapabilities(client, generation));
      _subscribeToWorkspaces(client);
      _subscribeToSessionControl(client);
      try {
        await _ws.ready.future.timeout(const Duration(seconds: 4));
      } on TimeoutException {
        // 兼容不发送基线的开发环境，后续更新仍由订阅接收。
      }
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      await _loadSettings();
      if (!identical(client, _conn.client)) return;
      try {
        final presets = await client.permissionPresets();
        if (generation != _conn.connectionGeneration || _conn.disposed) return;
        _sess.permissionOptions = presets.options;
        if (_st.settings.permissionPreset.isEmpty) {
          final preset = chooseInitialPermissionPreset(
            dshDefault: presets.defaultPreset,
            values: [for (final option in presets.options) option.value],
          );
          if (preset.isNotEmpty) {
            _st.settings = _st.settings.copyWith(permissionPreset: preset);
          }
        }
      } catch (_) {
        if (!identical(client, _conn.client)) return;
        _sess.permissionOptions = const [];
      }
      await refreshSessions();
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      final sessionId = _chooseSessionToOpen();
      if (sessionId != null) {
        await openSession(sessionId);
      } else {
        await _createDefaultSession();
      }
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      _conn.error = null;
    } catch (error) {
      if (generation != _conn.connectionGeneration || _conn.disposed) return;
      _conn.error = describeError(error);
      await _closeClientOnly();
      await _refreshStatusQuiet();
    } finally {
      if (generation == _conn.connectionGeneration) {
        _conn.connecting = false;
        _notify();
      }
    }
  }

  /// 使用 `@protected` 暴露窄接口，测试可覆盖它来模拟迟到或失败响应。
  @protected
  Future<
    ({
      RuntimeCapabilities? runtimeCapabilities,
      DshGoBridgeCapabilities? bridgeCapabilities,
    })
  >
  readConnectionCapabilities(DshClient client) async {
    RuntimeCapabilities? runtimeCapabilities;
    DshGoBridgeCapabilities? bridgeCapabilities;
    try {
      runtimeCapabilities = await client.readRuntimeCapabilities();
    } catch (_) {
      runtimeCapabilities = null;
    }
    try {
      bridgeCapabilities = await client.readDshGoBridgeCapabilities();
    } catch (_) {
      bridgeCapabilities = null;
    }
    return (
      runtimeCapabilities: runtimeCapabilities,
      bridgeCapabilities: bridgeCapabilities,
    );
  }

  Future<void> _loadConnectionCapabilities(
    DshClient client,
    int generation,
  ) async {
    try {
      final result = await readConnectionCapabilities(client);
      // 连接已切换、关闭或控制器已释放时丢弃迟到结果。
      if (generation != _conn.connectionGeneration ||
          !identical(client, _conn.client) ||
          _conn.disposed) {
        return;
      }
      _conn.featureSupport = DevelopmentFeatureSupport.fromClient(
        client,
        runtimeCapabilities: result.runtimeCapabilities,
        bridgeCapabilities: result.bridgeCapabilities,
      );
      _conn.runtimePlatform = result.runtimeCapabilities?.platform ?? '';
      _conn.runtimeArch = result.runtimeCapabilities?.arch ?? '';
      if (_wb.workbench != null || _wb.workbenchLoading) {
        unawaited(loadWorkbench());
      }
      _notify();
    } catch (_) {}
  }

  Future<void> loadWorkbench() async {
    final client = _conn.client;
    final loader = _wb.workbenchLoader;
    final generation = ++_wb.workbenchGeneration;
    if (client == null || loader == null) {
      _wb.workbench = null;
      _wb.workbenchLoading = false;
      _wb.workbenchError = '开发环境尚未连接，请先连接并启动本机 DSH。';
      _notify();
      return;
    }
    final connectionGeneration = _conn.connectionGeneration;
    bool current() =>
        !_conn.disposed &&
        identical(client, _conn.client) &&
        generation == _wb.workbenchGeneration &&
        connectionGeneration == _conn.connectionGeneration;
    _wb.workbenchLoading = true;
    _wb.workbenchError = null;
    _notify();
    try {
      final snapshot = await loader.load(
        sessionId: _sess.currentSessionId ?? '',
        workspacePath: workspacePath,
        features: _conn.featureSupport,
      );
      if (current()) _wb.workbench = snapshot;
    } catch (error) {
      if (current()) _wb.workbenchError = _describeWorkbenchError(error);
    } finally {
      if (current()) {
        _wb.workbenchLoading = false;
        _notify();
      }
    }
  }

  Future<bool> setWorkbenchBundleEnabled(String name, bool enabled) =>
      _setWorkbenchEnabled(
        key: workbenchBundleKey(name),
        toggleSupported: _conn.featureSupport.canTogglePluginBundles,
        operation: (loader) => loader.setBundleEnabled(name, enabled),
      );
  Future<bool> setWorkbenchPluginEnabled(String entryId, bool enabled) =>
      _setWorkbenchEnabled(
        key: workbenchPluginKey(entryId),
        toggleSupported: _conn.featureSupport.canTogglePluginEntries,
        operation: (loader) => loader.setPluginEnabled(entryId, enabled),
      );
  Future<bool> _setWorkbenchEnabled({
    required String key,
    required bool toggleSupported,
    required Future<PluginOperationResult> Function(
      DevelopmentWorkbenchLoader loader,
    )
    operation,
  }) async {
    final client = _conn.client;
    final loader = _wb.workbenchLoader;
    if (client == null || loader == null) {
      _wb.workbenchError = '开发环境尚未连接，无法修改插件。';
      _notify();
      return false;
    }
    if (!toggleSupported) {
      _wb.workbenchError = '当前 DSH 不支持插件开关端点，无法修改这项设置。';
      _notify();
      return false;
    }
    if (!_wb.workbenchBusy.add(key)) return false;
    _notify();
    try {
      final result = await operation(loader);
      if (!identical(client, _conn.client) || _conn.disposed) return false;
      if (!result.succeeded) {
        _wb.workbenchError = _describePluginFailure(result);
        return false;
      }
      if (result.needsRestart) _wb.workbenchNeedsRestart = true;
      _wb.workbenchError = null;
      await loadWorkbench();
      return true;
    } catch (error) {
      if (!identical(client, _conn.client) || _conn.disposed) return false;
      _wb.workbenchError = _describeWorkbenchError(error);
      return false;
    } finally {
      _wb.workbenchBusy.remove(key);
      _notify();
    }
  }

  Future<String> loadSkillDocument(SkillInfo skill) async {
    final client = _conn.client;
    final loader = _wb.workbenchLoader;
    final sessionId = _sess.currentSessionId;
    if (client == null || loader == null) {
      throw StateError('开发环境尚未连接，无法读取技能文档。');
    }
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('当前没有开发会话，无法读取技能文档。');
    }
    final path = skill.path?.trim() ?? '';
    if (path.isEmpty) {
      throw StateError('该技能没有可读取的 SKILL.md 路径。');
    }
    if (!_conn.featureSupport.canReadSkillFiles) {
      throw const DshRemoteException(
        'workspace-file/unsupported',
        '当前 DSH 不支持读取技能文件。',
      );
    }
    final snapshot = _wb.workbench;
    if (snapshot == null ||
        snapshot.sessionId != sessionId ||
        !snapshot.skills.any(
          (record) =>
              record.info.name == skill.name && record.info.path == skill.path,
        )) {
      throw StateError('请从当前开发会话的技能列表重新选择技能。');
    }
    final sessionGeneration = _sess.sessionGeneration;
    final content = await loader.readSkillDocument(sessionId, path);
    if (!identical(client, _conn.client) ||
        sessionGeneration != _sess.sessionGeneration ||
        _wb.workbench?.sessionId != sessionId ||
        _conn.disposed) {
      throw StateError('开发会话已切换，请重新打开技能。');
    }
    return content;
  }

  String workbenchErrorText(Object error) => _describeWorkbenchError(error);
  String _describeWorkbenchError(Object error) {
    if (error is DshRemoteException) {
      final message = error.message.trim();
      final detail = message.isEmpty ? '' : ' · ${_sanitize(message)}';
      return '${error.code}$detail';
    }
    if (error is StateError) return error.message.toString();
    return describeError(error);
  }

  String _describePluginFailure(PluginOperationResult result) {
    final failure = result.error;
    if (failure != null) {
      final diagnostic = failure.diagnostic?.trim();
      return diagnostic == null || diagnostic.isEmpty
          ? '插件操作失败（${failure.code}）'
          : '插件操作失败（${failure.code}）：${_sanitize(diagnostic)}';
    }
    final application = result.application.wire.trim();
    return '插件操作未生效（${application.isEmpty ? 'unknown' : application}）';
  }

  void _resetSessionView() {
    _sess.issue = null;
    _models.modelWarning = null;
    _sess.answeringQuestions.clear();
    _sess.answeringApprovals.clear();
    _sess.runningCommand = false;
    _sess.updatingGoal = false;
    _sess.transcript = ChatTranscript();
    _sess.livePermissionPreset = null;
    _sess.permissionPresetSeq = -1;
    _models.activeModelSelection = null;
    _sess.planModeActive = false;
    _sess.sending = false;
    _sess.sessionUsage = DevelopmentSessionUsage.empty;
    _sess.usageProjectionValues.clear();
    _sess.usageKeySeq.clear();
    _sess.hostCommands = const [];
    _sess.sessionSkills = const [];
    _sess.slashCommands = appDevelopmentSlashCommands();
  }

  /// 清空工作台状态并递增代际；迟到响应据此丢弃。
  void _invalidateWorkbench() {
    _wb.workbenchGeneration++;
    _wb.workbench = null;
    _wb.workbenchLoading = false;
    _wb.workbenchError = null;
    _wb.workbenchNeedsRestart = false;
  }

  String? _chooseSessionToOpen() {
    final last = _st.settings.lastSessionId;
    if (last != null && last.isNotEmpty) {
      for (final session in _ws.sessions) {
        if (session.sessionId == last) return last;
      }
    }
    for (final session in _ws.sessions) {
      if (!session.blank) return session.sessionId;
    }
    return null;
  }

  Future<void> _createDefaultSession() async {
    final client = _conn.client;
    if (client == null) return;
    final workspace = await _ensurePreferredWorkspace(client);
    if (!identical(client, _conn.client)) return;
    if (workspace == null) {
      throw StateError('本机开发环境没有可用的工作目录');
    }
    final created = await client.createSession(
      workspaceId: workspace.workspaceId,
    );
    if (!identical(client, _conn.client) || _conn.disposed) return;
    final pendingDraft = _sess.drafts.remove(_newDraftKey);
    if (pendingDraft != null) _sess.drafts[created.sessionId] = pendingDraft;
    _upsertSessionSummary(
      SessionSummary(
        sessionId: created.sessionId,
        cwd: workspace.path,
        updatedAt: DateTime.now().toUtc(),
        running: false,
        blank: true,
        agentAvailable: true,
      ),
    );
    // 新会话的权限和模型都是写操作，按顺序提交给同一个 DSH 会话。
    await _applySavedPermission(client, created.sessionId);
    if (!identical(client, _conn.client) || _conn.disposed) return;
    await _subscribeToSession(created.sessionId, restoreSelection: false);
    if (!identical(client, _conn.client) || _conn.disposed) return;
    unawaited(refreshSessions());
  }

  void _upsertSessionSummary(SessionSummary session) {
    final next = [
      session,
      for (final item in _ws.sessions)
        if (item.sessionId != session.sessionId) item,
    ];
    _ws.sessions = List.unmodifiable(next);
  }

  Future<Workspace?> _ensurePreferredWorkspace(DshClient client) async {
    final available = preferredWorkspace;
    if (available != null) return available;
    var defaultPath = _runtime.defaultWorkspacePath?.trim() ?? '';
    try {
      final level = await client.browseDirectory(null);
      if (level.path.trim().isNotEmpty) {
        defaultPath = level.path.trim();
      }
    } catch (_) {}
    if (!identical(client, _conn.client)) return null;
    return preferredWorkspace ??
        await createWorkspace(defaultPath.isEmpty ? '/root' : defaultPath);
  }

  Future<void> _applySavedPermission(DshClient client, String sessionId) async {
    final preset = _st.settings.permissionPreset.trim();
    // 没有已保存或 DSH 给出的默认值时保留会话自身预设，绝不静默提升为完全访问。
    if (preset.isEmpty) return;
    try {
      await client.setPermissionPreset(sessionId, preset);
    } catch (_) {}
  }

  void _subscribeToWorkspaces(DshClient client) {
    final workspace = _ws;
    workspace.events = client.watchWorkspaces().listen((update) {
      if (!identical(workspace, _ws)) return;
      workspace.apply(update);
      if (update is WorkspaceArchivedUpdate) unawaited(refreshSessions());
      _notify();
    }, onError: (Object error) => workspace.finish());
  }

  Future<void> refreshSessions() async {
    final client = _conn.client;
    final workspace = _ws;
    if (client == null || workspace.refreshing) return;
    workspace.refreshing = true;
    try {
      final items = await client.listSessions();
      // 连接已切换或控制器已释放时丢弃迟到的列表，避免覆盖新状态。
      if (!identical(workspace, _ws)) return;
      final visible = [
        for (final session in items)
          if (!session.isSubagent &&
              !_ws.archivedSessionIds.contains(session.sessionId) &&
              (!session.blank ||
                  session.sessionId == _sess.currentSessionId ||
                  (_sess.currentSessionId == null &&
                      session.sessionId == _st.settings.lastSessionId)))
            session,
      ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _ws.sessions = List.unmodifiable(visible);
      _notify();
    } catch (_) {
    } finally {
      workspace.refreshing = false;
    }
  }

  void _scheduleRefreshSessions() {
    _sess.refreshDebounce?.cancel();
    _sess.refreshDebounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(refreshSessions()),
    );
  }

  Future<void> openSession(String sessionId, {bool resubscribe = false}) =>
      _openSession(sessionId, restoreSelection: true, resubscribe: resubscribe);
  Future<void> _openSession(
    String sessionId, {
    required bool restoreSelection,
    bool resubscribe = false,
  }) async {
    if (_sess.openingSession || _models.changingModel || _sess.sending) return;
    if (resubscribe) _sess.sessionNeedsResubscribe = true;
    _sess.openingSession = true;
    _notify();
    try {
      await _subscribeToSession(sessionId, restoreSelection: restoreSelection);
    } finally {
      _sess.openingSession = false;
      _notify();
    }
  }

  Future<void> _subscribeToSession(
    String sessionId, {
    required bool restoreSelection,
  }) async {
    final client = _conn.client;
    if (client == null || sessionId.isEmpty) return;
    final resubscribe =
        _sess.sessionNeedsResubscribe && _sess.currentSessionId == sessionId;
    if (_sess.currentSessionId == sessionId && !resubscribe) return;
    if (_sess.transcript.running && !resubscribe) {
      _conn.error = '当前会话仍在运行，请先停止后再切换会话。';
      _notify();
      return;
    }
    final reloadWorkbench = _wb.workbench != null;
    _invalidateWorkbench();
    await _sess.sessionEvents?.cancel();
    if (!identical(client, _conn.client)) return;
    _sess.sessionEvents = null;
    _sess.sessionNeedsResubscribe = false;
    if (_sess.currentSessionId != sessionId) {
      _sess.sessionReconnecting = false;
    }
    _sess.currentSessionId = sessionId;
    _conn.error = null;
    _models.modelSyncGeneration++;
    final generation = ++_sess.sessionGeneration;
    _resetSessionView();
    _conn.sandboxUnavailable = false;
    _sess.sessionSequence = -1;
    _sess.sandboxNoticeAfterSequence = -1;
    _sess.awaitingRestoredModel = restoreSelection;
    _sess.sessionReady = Completer<void>();
    _sess.sessionEvents = client
        .watch(sessionId)
        .listen(_onSessionEvent, onError: _onSessionError);
    _notify();
    final ready = _sess.sessionReady;
    var snapshotArrived = false;
    if (ready != null) {
      try {
        await ready.future.timeout(sessionSnapshotTimeout);
        snapshotArrived = true;
      } catch (_) {
        if (generation == _sess.sessionGeneration &&
            identical(client, _conn.client) &&
            !_conn.disposed) {
          _sess.awaitingRestoredModel = false;
          _models.modelsDirty = true;
        }
      }
    }
    if (generation != _sess.sessionGeneration ||
        !identical(client, _conn.client) ||
        _conn.disposed) {
      return;
    }
    if (_sess.sessionNeedsResubscribe) {
      _notify();
      return;
    }
    final session = currentSession;
    final workspace = session == null ? null : workspaceForSession(session);
    if (workspace != null) _ws.preferredId = workspace.workspaceId;
    _st.settings = _st.settings.copyWith(lastSessionId: sessionId);
    unawaited(_saveSettingsQuiet());
    if (resubscribe && snapshotArrived) _conn.error = null;
    // 浏览历史或重新订阅只读快照，直到主动发送或切换模型才需要写入权。
    await _syncModels(applyToSession: !restoreSelection);
    if (generation != _sess.sessionGeneration || _conn.disposed) return;
    unawaited(_refreshSessionCommandsAndSkills());
    unawaited(_seedSessionUsage(client, sessionId, generation));
    if (reloadWorkbench) unawaited(loadWorkbench());
    _notify();
  }

  void _onSessionEvent(DshEvent event) {
    switch (event) {
      case HostReadyEvent() ||
          UnknownEvent(type: 'commands/change' || 'agent-preset/selected'):
        unawaited(_refreshSessionCommandsAndSkills());
      case UnknownEvent(type: 'plan/mode', :final data):
        _sess.planModeActive = data['active'] == true;
      default:
        break;
    }
    if (event is PermissionPresetChangedEvent &&
        event.preset.isNotEmpty &&
        event.seq > _sess.permissionPresetSeq) {
      _sess.permissionPresetSeq = event.seq;
      _sess.livePermissionPreset = event.preset;
    }
    if (!_sess.transcript.apply(event)) return;
    if (event is ModelSelectedEvent && !_models.changingModel) {
      _models.activeModelSelection = event.selection;
    }
    if (event case ConnectionStateEvent(:final state)) {
      final wasReconnecting = _sess.sessionReconnecting;
      _sess.sessionReconnecting = state == DshConnectionState.reconnecting;
      if (wasReconnecting && state == DshConnectionState.connected) {
        _conn.error = null;
      }
    }
    _observeSandboxFailure(event);
    if (event is SessionSnapshotEvent) {
      _sess.sessionReconnecting = false;
      _sess.livePermissionPreset = null;
      _sess.permissionPresetSeq = _sess.sessionSequence;
      final planValue = _sess.transcript.projections.values['plan'];
      _sess.planModeActive = planValue is Map && planValue['active'] == true;
      if (!_sess.hasUsageControlCut && _sess.usageProjectionValues.isEmpty) {
        _sess.sessionUsage = DevelopmentSessionUsage.fromProjections(
          _sess.transcript.projections.values,
        );
      }
      if (_sess.awaitingRestoredModel) {
        _models.activeModelSelection = _sess.transcript.projections.nextModel;
        _sess.awaitingRestoredModel = false;
        if (!_sess.openingSession && !_conn.connecting) {
          unawaited(_syncModels());
        }
      }
      if (_sess.sessionReady case final ready? when !ready.isCompleted) {
        ready.complete();
      }
    }
    if (_sess.currentSessionId != null) {
      _st.settings = _st.settings.copyWith(
        lastSessionId: _sess.currentSessionId,
      );
    }
    _scheduleRefreshSessions();
    _notify();
  }

  void _observeSandboxFailure(DshEvent event) {
    if (event case SessionSnapshotEvent(:final cursor)) {
      _sess.sessionSequence = cursor;
      _sess.sandboxNoticeAfterSequence = cursor;
      _conn.sandboxUnavailable = false;
      return;
    }
    if (event is! SessionLogEvent) return;
    if (event.seq > _sess.sessionSequence) _sess.sessionSequence = event.seq;
    if (event is ToolResultEvent &&
        event.seq > _sess.sandboxNoticeAfterSequence &&
        _isSandboxFailure(event.message.text)) {
      _conn.sandboxUnavailable = true;
    }
  }

  void _onSessionError(Object error) {
    final detail = describeError(error);
    unawaited(_sess.sessionEvents?.cancel());
    _sess.sessionEvents = null;
    _sess.sessionNeedsResubscribe = _sess.currentSessionId != null;
    _sess.awaitingRestoredModel = false;
    if (_sess.sessionReady case final ready? when !ready.isCompleted) {
      ready.complete();
    }
    _sess.issue = DevelopmentSessionIssue.fromError(error);
    if (_sess.issue != null) {
      _sess.sessionReconnecting = false;
      _conn.error = null;
      _notify();
      return;
    }
    _conn.error = '开发会话连接已断开（$detail），请重新打开会话或重启开发环境。';
    _notify();
    if (_sess.sessionNeedsResubscribe && !_sess.sessionReconnecting) {
      unawaited(_autoReconnect());
    }
  }

  Future<void> _autoReconnect() async {
    final sessionId = _sess.currentSessionId;
    final connectionGeneration = _conn.connectionGeneration;
    if (_sess.sessionReconnecting ||
        _conn.disposed ||
        sessionId == null ||
        _conn.client == null ||
        !_conn.wantsConnection) {
      return;
    }
    _sess.sessionReconnecting = true;
    _notify();
    for (final delay in _reconnectBackoff) {
      await Future<void>.delayed(delay);
      if (_conn.disposed ||
          _conn.client == null ||
          !_conn.wantsConnection ||
          _conn.connectionGeneration != connectionGeneration ||
          _sess.currentSessionId != sessionId) {
        _sess.sessionReconnecting = false;
        _notify();
        return;
      }
      if (!_sess.sessionReconnecting) return;
      try {
        await openSession(sessionId, resubscribe: true);
      } catch (_) {}
      if (_conn.disposed ||
          _conn.connectionGeneration != connectionGeneration ||
          _sess.currentSessionId != sessionId) {
        _sess.sessionReconnecting = false;
        _notify();
        return;
      }
      if (!_sess.sessionReconnecting) return;
      if (!_sess.sessionNeedsResubscribe) {
        _sess.sessionReconnecting = false;
        _notify();
        return;
      }
    }
    _sess.sessionReconnecting = false;
    _notify();
  }

  Future<void> startNewSession() async {
    final client = _conn.client;
    if (client == null) {
      await activate(config: _models.modelConfig);
      return;
    }
    if (canReuseBlankSession) {
      _notify();
      return;
    }
    if (!canChangeModel) return;
    _sess.openingSession = true;
    _notify();
    try {
      await _createDefaultSession();
    } finally {
      _sess.openingSession = false;
      _notify();
    }
  }

  Future<void> renameSession(String sessionId, String title) async {
    final client = _conn.client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    final value = title.trim();
    if (value.isEmpty) return;
    await client.renameSession(sessionId, value);
    await refreshSessions();
    _notify();
  }

  /// 同一编号重新订阅后，旧请求也不能改写新会话。
  (DshClient, String, int)? get _activeSession {
    final client = _conn.client;
    final id = _sess.currentSessionId;
    if (_conn.disposed || client == null || id == null) return null;
    return (client, id, _sess.sessionGeneration);
  }

  (DshClient, String, int) get _requiredSession =>
      _activeSession ?? (throw StateError('本地开发环境尚未连接'));

  Future<void> send(
    String text, {
    List<DevelopmentPendingAttachment> attachments = const [],
    PromptMode? duringRun,
  }) async {
    final session = _requiredSession;
    final (client, sessionId, _) = session;
    final value = text.trim();
    if (value.isEmpty && attachments.isEmpty) return;
    if (_models.changingModel || _sess.openingSession) {
      throw StateError('开发会话正在切换，请稍后发送');
    }
    final normal = duringRun == null;
    if (normal && (sending || isRunning)) return;
    bool current() => session == _activeSession;
    void requireSession() {
      if (!current()) throw StateError('开发会话已切换，请重新发送这条消息');
    }

    var syncRejected = false;
    if (normal) _sess.sending = true;
    _conn.error = null;
    _notify();
    try {
      final ready = await _syncModels(applyToSession: normal);
      requireSession();
      if (!ready) {
        syncRejected = true;
        throw StateError(sessionIssue?.message ?? _models.modelWarning ?? '开发环境没有可用的模型');
      }
      if (attachments.any((attachment) => attachment.isImage) &&
          !supportsImages) {
        throw StateError('当前模型未开启图片输入，请在「AI 模型」中开启「图片」输入类型或切换支持图片的模型');
      }
      final images = <PromptImage>[];
      final receiptIds = <String>[];
      for (final attachment in attachments) {
        if (attachment.isImage) {
          images.add(attachment.toPromptImage());
        } else {
          final receipt = await client.uploadFile(
            sessionId,
            attachment.bytes,
            name: attachment.name,
          );
          requireSession();
          if (receipt.receiptId.isNotEmpty) {
            receiptIds.add(receipt.receiptId);
          }
        }
      }
      await client.prompt(
        sessionId,
        value,
        images: images,
        fileReceiptIds: receiptIds,
        mode: duringRun ?? PromptMode.queue,
      );
      if (current()) {
        _sess.issue = null;
        _scheduleRefreshSessions();
      }
    } catch (error) {
      if (current()) {
        if (!syncRejected) {
          _recordSessionError(error);
        }
        if (!normal) _notify();
      }
      rethrow;
    } finally {
      if (normal && current()) {
        _sess.sending = false;
        _notify();
      }
    }
  }

  static const _usageKeys = {
    'tokenUsage',
    'contextPressure',
    'contextBreakdown',
    'sessionStats',
  };
  void _subscribeToSessionControl(DshClient client) {
    _conn.sessionControlEvents?.cancel();
    _sess.hasUsageControlCut = false;
    try {
      _conn.sessionControlEvents = client.watchSessionControl().listen(
        (update) => _onSessionControlUpdate(update, client),
        onError: (Object _) {},
      );
    } catch (_) {}
  }

  Future<void> _seedSessionUsage(
    DshClient client,
    String sessionId,
    int generation,
  ) async {
    final ticket = ++_sess.usageSeedTicket;
    final readyGeneration = client.mux.lastReadyGenerationNumber;
    try {
      final projections = await client.projections(sessionId);
      if (_conn.disposed ||
          !identical(client, _conn.client) ||
          generation != _sess.sessionGeneration ||
          sessionId != _sess.currentSessionId ||
          ticket != _sess.usageSeedTicket ||
          client.mux.lastReadyGenerationNumber != readyGeneration ||
          projections == null) {
        return;
      }
      _mergeUsageProjections(projections);
    } catch (_) {}
  }

  void _onSessionControlUpdate(SessionControlUpdate update, DshClient client) {
    final sessionId = _sess.currentSessionId;
    if (_conn.disposed ||
        !identical(client, _conn.client) ||
        sessionId == null) {
      return;
    }
    switch (update) {
      case SessionControlBaseline(:final projections):
        if (_sess.hasUsageControlCut) ++_sess.usageSeedTicket;
        _sess.hasUsageControlCut = true;
        _sess.usageKeySeq.clear();
        final mine = projections[sessionId];
        if (mine != null) {
          _mergeUsageProjections(mine);
        } else {
          unawaited(
            _seedSessionUsage(client, sessionId, _sess.sessionGeneration),
          );
        }
      case SessionControlProjection(
            sessionId: final id,
            :final key,
            :final value,
            :final seq,
          )
          when id == sessionId && _usageKeys.contains(key):
        if (seq <= (_sess.usageKeySeq[key] ?? -1)) return;
        _sess.usageKeySeq[key] = seq;
        _sess.usageProjectionValues[key] = value;
        _publishUsage();
      case SessionControlProjection(
            sessionId: final id,
            :final key,
            :final value,
            :final seq,
          )
          when id == sessionId && key == 'permissions':
        final current = value is Map ? value['currentValue'] : null;
        if (current is! String || current.isEmpty) return;
        if (seq <= _sess.permissionPresetSeq) return;
        _sess.permissionPresetSeq = seq;
        _sess.livePermissionPreset = current;
        _notify();
      default:
        break;
    }
  }

  void _mergeUsageProjections(SessionProjections projections) {
    final next = _sess.usageProjectionValues;
    var changed = false;
    for (final key in _usageKeys) {
      final seen = _sess.usageKeySeq[key] ?? -1;
      if (projections.asOfSeq < seen) continue;
      _sess.usageKeySeq[key] = projections.asOfSeq;
      if (projections.values.containsKey(key)) {
        next[key] = projections.values[key];
      } else {
        next.remove(key);
      }
      changed = true;
    }
    if (changed) _publishUsage();
  }

  void _publishUsage() {
    _sess.sessionUsage = DevelopmentSessionUsage.fromProjections(
      _sess.usageProjectionValues,
    );
    _notify();
  }

  Future<void> _refreshSessionCommandsAndSkills() async {
    final session = _activeSession;
    if (session == null) return;
    final (client, sessionId, _) = session;
    final generation = ++_sess.commandsGeneration;
    List<DevelopmentSlashCommand> hostCommands = _sess.hostCommands;
    List<SkillInfo> skills = _sess.sessionSkills;
    await Future.wait([
      () async {
        try {
          final raw = await client.rpc.call('commands/list', {
            'agentId': sessionId,
          });
          hostCommands = parseDevelopmentCommandList(raw);
        } catch (_) {}
      }(),
      () async {
        try {
          if (client.supportsEndpoint('skills/list')) {
            skills = await client.listSkills(sessionId);
          }
        } catch (_) {}
      }(),
    ]);
    if (generation != _sess.commandsGeneration || session != _activeSession) {
      return;
    }
    _sess.hostCommands = hostCommands;
    _sess.sessionSkills = skills;
    _sess.slashCommands = mergeDevelopmentSlashCommands(
      hostCommands,
      skills: skills,
    );
    _notify();
  }

  Future<CommandResult> executeSlashCommand(String line) async {
    final session = _requiredSession;
    final (client, sessionId, _) = session;
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('指令不能为空');
    }
    if (_sess.runningCommand) {
      throw StateError('上一条指令仍在执行，请稍候');
    }
    _sess.runningCommand = true;
    _conn.error = null;
    _notify();
    try {
      final result = await client.executeCommand(sessionId, trimmed);
      if (session != _activeSession) return result;
      if (trimmed == '/plan' || trimmed.startsWith('/plan ')) {
        if (trimmed == '/plan off') {
          _sess.planModeActive = false;
        } else if (result.success) {
          _sess.planModeActive = true;
        }
      }
      _scheduleRefreshSessions();
      return result;
    } catch (error) {
      if (session == _activeSession) _recordSessionError(error);
      rethrow;
    } finally {
      if (session == _activeSession) {
        _sess.runningCommand = false;
        _notify();
      }
    }
  }

  Future<void> togglePlanMode() async {
    await executeSlashCommand(_sess.planModeActive ? '/plan off' : '/plan');
  }

  Future<List<FileReferenceCandidate>> searchFileReferences(
    String query,
  ) async {
    final client = _conn.client;
    final sessionId = _sess.currentSessionId;
    if (client == null ||
        sessionId == null ||
        !client.supportsEndpoint('fileReferences/list')) {
      return const [];
    }
    return client.fileReferences(sessionId, query);
  }

  Future<List<SessionReferenceCandidate>> searchSessionReferences(
    String query,
  ) async {
    final client = _conn.client;
    final sessionId = _sess.currentSessionId;
    if (client == null ||
        sessionId == null ||
        !client.supportsEndpoint('sessionReferenceResolver/candidates')) {
      return const [];
    }
    return client.sessionReferences(sessionId, query);
  }

  GoalRef get _goalRef =>
      _sess.transcript.goal?.goal.ref ?? (throw StateError('当前会话还没有设定目标'));

  Future<void> createGoal(String objective, {int? maxGoalRounds}) =>
      _runGoalAction(
        (client, id) =>
            client.createGoal(id, objective, maxGoalRounds: maxGoalRounds),
      );
  Future<void> editGoal(String objective, {int? maxGoalRounds}) =>
      _runGoalAction(
        (client, id) => client.editGoal(
          id,
          _goalRef,
          objective: objective,
          maxGoalRounds: maxGoalRounds,
        ),
      );
  Future<void> pauseGoal() =>
      _runGoalAction((client, id) => client.pauseGoal(id, _goalRef));
  Future<void> resumeGoal() =>
      _runGoalAction((client, id) => client.resumeGoal(id, _goalRef));
  Future<void> completeGoal() =>
      _runGoalAction((client, id) => client.completeGoal(id, _goalRef));
  Future<void> clearGoal() =>
      _runGoalAction((client, id) => client.clearGoal(id, _goalRef));
  Future<void> _runGoalAction(
    Future<void> Function(DshClient client, String sessionId) action,
  ) async {
    final session = _requiredSession;
    final (client, sessionId, _) = session;
    if (_sess.updatingGoal) return;
    _sess.updatingGoal = true;
    _conn.error = null;
    _notify();
    try {
      await action(client, sessionId);
    } catch (error) {
      if (session == _activeSession) _recordSessionError(error);
      rethrow;
    } finally {
      if (session == _activeSession) {
        _sess.updatingGoal = false;
        _notify();
      }
    }
  }

  Future<({Uint8List bytes, String fileName})> exportCurrentSessionLog() async {
    final session = _requiredSession;
    final (client, sessionId, _) = session;
    final bytes = await client.exportSessionLog(sessionId);
    return (bytes: bytes, fileName: sessionLogZipName(sessionId));
  }

  Future<void> stop() async {
    final session = _activeSession;
    if (session == null) return;
    final (client, sessionId, _) = session;
    try {
      await client.cancel(sessionId);
    } catch (error) {
      if (session != _activeSession) return;
      _recordSessionError(error);
      _notify();
    }
  }

  /// 提交审批决定；返回可区分的结果，失败时保留可读文案。
  Future<DshRespondResult> submitApproval(
    ApprovalRequest request,
    ApprovalDecision decision,
  ) => _submitRespond(
    _sess.answeringApprovals,
    request.eventId,
    (client) => client.respondApproval(request, decision),
  );

  Future<DshRespondResult> submitQuestionAnswer(
    UserQuestionRequest request,
    List<QuestionAnswer> answers,
  ) => _submitRespond(
    _sess.answeringQuestions,
    request.eventId,
    (client) => client.answerQuestion(request, answers),
  );

  Future<DshRespondResult> submitQuestionRejection(
    UserQuestionRequest request,
  ) => _submitRespond(
    _sess.answeringQuestions,
    request.eventId,
    (client) => client.rejectQuestion(request),
  );

  // 旧回调保留为兼容包装，忽略结构化结果。
  Future<void> answerApproval(
    ApprovalRequest request,
    ApprovalDecision decision,
  ) async {
    await submitApproval(request, decision);
  }

  Future<void> answerQuestion(
    UserQuestionRequest request,
    List<QuestionAnswer> answers,
  ) async {
    await submitQuestionAnswer(request, answers);
  }

  Future<void> rejectQuestion(UserQuestionRequest request) async {
    await submitQuestionRejection(request);
  }

  Future<DshRespondResult> _submitRespond(
    Set<String> pending,
    String eventId,
    Future<void> Function(DshClient) action,
  ) async {
    final session = _activeSession;
    if (session == null) {
      return const DshRespondResult(
        DshRespondStatus.noSession,
        message: '本地开发会话尚未连接。',
      );
    }
    // 同一 eventId 只允许单飞提交，避免重复回传。
    if (!pending.add(eventId)) {
      return const DshRespondResult(
        DshRespondStatus.duplicate,
        message: '该请求已提交，请等待处理结果。',
      );
    }
    _notify();
    try {
      await action(session.$1);
      return const DshRespondResult(DshRespondStatus.submitted);
    } catch (error) {
      final message = describeError(error);
      if (session == _activeSession) _recordSessionError(error);
      return DshRespondResult(DshRespondStatus.failed, message: message);
    } finally {
      if (session == _activeSession) {
        pending.remove(eventId);
        _notify();
      }
    }
  }

  Future<void> steerQueuedPrompt(QueuedPrompt prompt) =>
      _updateQueue(prompt, steer: true);
  Future<void> withdrawQueuedPrompt(QueuedPrompt prompt) =>
      _updateQueue(prompt, steer: false, remove: true);
  Future<void> _updateQueue(
    QueuedPrompt prompt, {
    required bool steer,
    bool remove = false,
  }) async {
    final session = _activeSession;
    if (session == null) return;
    final (client, sessionId, _) = session;
    try {
      await client.updateQueue(
        sessionId,
        prompt.id,
        steer: steer,
        remove: remove,
      );
    } catch (error) {
      if (session != _activeSession) return;
      _recordSessionError(error);
      _notify();
    }
  }

  Future<void> setPermissionPreset(String preset) async {
    final value = preset.trim();
    if (value.isEmpty) return;
    _st.settings = _st.settings.copyWith(permissionPreset: value);
    _sess.livePermissionPreset = value;
    _conn.sandboxUnavailable = false;
    _sess.sandboxNoticeAfterSequence = _sess.sessionSequence;
    unawaited(_saveSettingsQuiet());
    final session = _activeSession;
    _notify();
    if (session != null) {
      final (client, sessionId, _) = session;
      bool current() =>
          session == _activeSession && _sess.livePermissionPreset == value;
      try {
        await client.setPermissionPreset(sessionId, value);
      } catch (error) {
        if (!current()) return;
        _sess.livePermissionPreset = null;
        if (DevelopmentSessionIssue.fromError(error) != null) {
          _recordSessionError(error);
          _notify();
          return;
        }
        final detail = describeError(error).trim();
        _conn.error = detail.isEmpty
            ? 'DSH 未接受权限预设「$value」，当前仍使用原预设。'
            : 'DSH 未接受权限预设「$value」：$detail';
        _notify();
      }
    }
  }

  Future<void> setSyncModelsToDsh(bool enabled) async {
    if (_conn.disposed || _st.settings.syncModelsToDsh == enabled) return;
    _models.modelSyncGeneration++;
    _st.settings = _st.settings.copyWith(syncModelsToDsh: enabled);
    if (!enabled) {
      _models.modelWarning = null;
      _models.modelsDirty = false;
    } else {
      _models.modelsDirty = true;
      _models.providersSynced = false;
    }
    _notify();
    await _saveSettingsQuiet();
    if (enabled && _conn.client != null && !_conn.disposed) {
      await _syncModels();
    }
  }

  Future<void> setViewMode(DevelopmentViewMode mode) async {
    if (_conn.disposed || _st.settings.viewMode == mode) return;
    _st.settings = _st.settings.copyWith(viewMode: mode);
    _notify();
    await _saveSettingsQuiet();
  }

  Future<void> selectModel(String profileId) => _changeModel(profileId);
  Future<void> selectReasoningEffort(String effort) async {
    final profile = selectedProfileId;
    if (profile == null || !offeredReasoningEfforts.contains(effort)) {
      throw StateError('当前模型不提供该思考档位');
    }
    await _changeModel(profile, effort: effort);
  }

  Future<void> _changeModel(String profileId, {String? effort}) async {
    if (!_st.settings.syncModelsToDsh) {
      throw StateError('已关闭自动同步模型到 DSH，请在完整 DSH 界面中切换模型，或在开发模式设置中开启同步');
    }
    if (!canChangeModel) throw StateError('请等待开发会话空闲后再切换模型或思考档位');
    final model = _models.modelConfig?.selectableModel(profileId);
    if (model == null) throw StateError('模型不在当前共享配置中');
    _models.changingModel = true;
    _notify();
    try {
      final ready = await _performSyncModels(requested: model, effort: effort);
      if (!ready) throw StateError(sessionIssue?.message ?? _models.modelWarning ?? '开发会话模型切换失败');
      final selectedEffort = _models.activeModelSelection?.reasoningEffort;
      try {
        await _enqueueSettingsWrite(() async {
          await _settingsStore.save(
            _st.settings.withModel(profileId, selectedEffort),
          );
          _st.settings = _st.settings.withModel(profileId, selectedEffort);
        });
      } catch (_) {
        throw StateError('当前开发会话已切换，但新会话默认选择保存失败，请重试');
      }
    } finally {
      _models.changingModel = false;
      _notify();
    }
  }

  Future<void> selectPreferredWorkspace(Workspace workspace) async {
    if (!_ws.workspaces.any(
      (item) => item.workspaceId == workspace.workspaceId,
    )) {
      return;
    }
    _ws.preferredId = workspace.workspaceId;
    _notify();
  }

  Future<Workspace> createWorkspace(String path) async {
    final client = _conn.client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    final workspace = _ws;
    final created = await client.createWorkspace(path);
    if (!identical(workspace, _ws)) throw StateError('连接已切换，请在当前环境重新选择工作目录');
    workspace.upsert(created.workspace);
    workspace.preferredId = created.workspace.workspaceId;
    _notify();
    return created.workspace;
  }

  Future<DirectoryLevel> browseDirectory(String? path) async {
    final client = _conn.client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    return client.browseDirectory(path);
  }

  Future<String> createDirectory(String parent, String name) async {
    final client = _conn.client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    return client.createDirectory(parent, name);
  }

  Future<void> disconnect({bool stopRuntime = true}) async {
    _invalidateConnectionOperations();
    await setBridgeEnabled(false);
    await _closeClientOnly();
    if (stopRuntime) {
      var stopped = false;
      try {
        await _runtime.stop();
        stopped = true;
      } catch (_) {}
      await _refreshStatusQuiet();
      if (stopped || !_conn.runtimeStatus.running) {
        _conn.runtimeStartedByController = false;
        _conn.launchUrl = null;
      }
    } else {
      await _refreshStatusQuiet();
    }
    _notify();
  }

  void _invalidateConnectionOperations() {
    _conn.wantsConnection = false;
    _conn.activationGeneration++;
    _conn.connectionGeneration++;
    _sess.sessionGeneration++;
    _conn.activating = false;
    _conn.starting = false;
    _conn.connecting = false;
    _sess.sending = false;
  }

  void setForeground(bool foreground) {
    if (_conn.foreground == foreground) return;
    _conn.foreground = foreground;
    if (foreground) unawaited(_recoverAfterResume());
  }

  Future<void> _recoverAfterResume() async {
    if (!supported || _conn.disposed || !_conn.wantsConnection) return;
    if (_conn.starting ||
        _conn.connecting ||
        _conn.activating ||
        _models.changingModel ||
        _sess.openingSession) {
      return;
    }
    try {
      final status = await _runtime.status(backend: _st.settings.backend);
      if (_conn.disposed || !_conn.foreground) return;
      _applyRuntimeStatus(status);
      if (!status.installed) {
        _notify();
        return;
      }
      final hadClient = _conn.client != null;
      if (!status.running) {
        if (hadClient) await _closeClientOnly();
        await _connect();
      } else {
        if (!hadClient) {
          await _connect();
        } else if (_models.modelsDirty) {
          await _syncModels();
        }
      }
    } catch (error) {
      _conn.error = describeError(error);
      _notify();
    }
  }

  Future<void> restart() async {
    await disconnect(stopRuntime: true);
    await activate(config: _models.modelConfig);
  }

  /// 切断旧连接对页面的所有引用后才等待取消。迟到的订阅、目录和会话列表只属于旧连接。
  Future<void> _closeClientOnly() async {
    final client = _conn.client;
    _conn.client = null;
    final workspace = _ws;
    _ws = _DevWorkspace();
    workspace.finish();
    _sess.refreshDebounce?.cancel();
    _sess.refreshDebounce = null;
    final events = _sess.sessionEvents;
    _sess.sessionEvents = null;
    final control = _conn.sessionControlEvents;
    _conn.sessionControlEvents = null;
    _sess.sessionNeedsResubscribe = false;
    _sess.permissionOptions = const [];
    if (_sess.sessionReady case final ready? when !ready.isCompleted) {
      ready.complete();
    }
    _sess.sessionReady = null;
    _sess.sessionReconnecting = false;
    _sess.awaitingRestoredModel = false;
    _wb.workbenchLoader = null;
    _invalidateWorkbench();
    _models.lastResolvedKeys.clear();
    _conn.featureSupport = const DevelopmentFeatureSupport();
    _conn.runtimePlatform = '';
    _conn.runtimeArch = '';
    _sess.currentSessionId = null;
    _models.modelSyncGeneration++;
    _models.hostModels = null;
    _models.hostProviderSettings = null;
    _sess.hasUsageControlCut = false;
    _resetSessionView();
    _models.modelsDirty = true;
    _models.providersSynced = false;
    try {
      await Future.wait([
        if (events != null) events.cancel(),
        if (control != null) control.cancel(),
        if (workspace.events != null) workspace.events!.cancel(),
      ]);
    } finally {
      try {
        await client?.close();
      } catch (_) {}
    }
  }

  Future<void> _refreshStatusQuiet() async {
    if (!supported) return;
    try {
      final generation = _conn.connectionGeneration;
      final status = await _runtime.status(backend: _st.settings.backend);
      if (_conn.disposed || generation != _conn.connectionGeneration) return;
      _applyRuntimeStatus(status);
    } catch (_) {}
    _notify();
  }

  void _applyRuntimeStatus(DevelopmentRuntimeStatus status) {
    _conn.runtimeStatus = status;
    _conn.statusLoaded = true;
    if (!status.running) {
      if (bridge?.active == true) unawaited(setBridgeEnabled(false));
      _conn.launchUrl = null;
    } else if (status.launchUrl?.trim().isNotEmpty ?? false) {
      _conn.launchUrl = status.launchUrl;
    }
  }

  Future<void> _enqueueSettingsWrite(Future<void> Function() write) {
    final result = _st.settingsWrites.then((_) => write());
    _st.settingsWrites = result.catchError((Object _) {});
    return result;
  }

  Future<void> _saveSettingsQuiet() async {
    final generation = ++_st.settingsSaveGeneration;
    try {
      await _enqueueSettingsWrite(() async {
        if (_conn.disposed || generation != _st.settingsSaveGeneration) return;
        await _settingsStore.save(_st.settings);
      });
    } catch (_) {}
  }

  String describeError(Object error) {
    if (DevelopmentSessionIssue.fromError(error) case final issue?) return issue.message;
    if (error is StateError) return _sanitize(error.message);
    if (error is MissingPluginException) {
      return '当前构建没有接入本机开发环境，请使用 Android、Windows 或 Linux 安装包。';
    }
    if (error is PlatformException) {
      if (error.code == 'runtime_install_cancelled') return '安装已取消，可以重新开始。';
      switch (error.code) {
        case 'runtime_node_missing':
          return '未检测到 Node.js 或 npm，请先安装 Node.js（建议 24+）后重试。';
        case 'runtime_dsh_missing':
          return '本机尚未安装 @deepseek-ai/dsh，请先点击安装。';
        case 'runtime_install_failed':
          return _sanitize(error.message ?? '安装 @deepseek-ai/dsh 失败，请重试。');
        case 'runtime_start_failed':
          return _sanitize(error.message ?? '本机 DSH 启动失败，请重试。');
        case 'runtime_update_check_failed':
          return _sanitize(error.message ?? '检查 @deepseek-ai/dsh 更新失败，请重试。');
        case 'root_denied':
          return 'Root 授权被拒绝，chroot 运行方式不可用，可继续使用标准模式。';
        case 'root_timeout':
          return '等待 Root 授权超时，请重试并在授权弹窗中允许。';
        case 'root_unavailable':
          return '未检测到可用的 Root（su），请继续使用标准模式。';
        case 'chroot_unavailable':
          return '当前系统不支持 chroot 运行方式，请切回标准模式。';
        case 'mount_failed':
          return 'chroot 挂载系统目录失败，已清理本次挂载；请检查 Root 与 SELinux 设置后重试。';
        case 'unmount_failed':
          return 'chroot 挂载点未能卸载，已保留现场；请重试或重启设备后再试。';
        case 'start_failed':
          return 'chroot 环境启动失败，请检查 Root 授权后重试。';
      }
      final message = error.message ?? error.code;
      if (message.contains('unexpected end of stream') ||
          message.contains('Connection reset') ||
          message.contains('Failed to connect') ||
          message.contains('timed out') ||
          message.contains('timeout')) {
        return '运行环境下下载中断，请重试；已下载的部分会继续使用。';
      }
      return _sanitize(message);
    }
    if (error is DshTransportException) {
      return '本地 DSH 服务没有响应，请重试或重启开发环境。';
    }
    if (error is DshHttpException) {
      if (error.statusCode == 401) {
        return '本地 DSH 登录凭据已失效，请重启开发环境。';
      }
      if (error.statusCode == 403) {
        return '本地 DSH 拒绝了连接，请重启开发环境。';
      }
      return '本地 DSH 请求失败（HTTP ${error.statusCode}），请重试。';
    }
    if (error is DshRemoteException) {
      if (error.code == 'session/model-unavailable' ||
          error.code == 'session/provider-models-unavailable') {
        return '当前模型不可用，请切换模型或检查服务配置。';
      }
      if (error.message.contains('does not support image input') ||
          (error.code == 'session/attachment-invalid' &&
              error.message.contains('MODEL_DOES_NOT_SUPPORT_IMAGES'))) {
        return '当前模型不支持图片输入，请在「AI 模型」中开启「图片」输入类型或切换视觉模型';
      }
      return _sanitize(error.message);
    }
    if (error is TimeoutException) {
      return '等待本地开发环境超时，请重试。';
    }
    return _sanitize(error.toString());
  }

  String _sanitize(String text) {
    var value = redactDevelopmentDiagnostics(
      text,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.startsWith('Exception: ')) {
      value = value.substring('Exception: '.length);
    }
    if (value.length > 240) value = '${value.substring(0, 239)}…';
    return value;
  }

  void _notify() {
    if (!_conn.disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_conn.disposed) return;
    _conn.disposed = true;
    _interop.dispose();
    _invalidateConnectionOperations();
    unawaited(_conn.progressEvents?.cancel());
    _wb.workbenchBusy.clear();
    final cancelInstall = _conn.installing || _conn.cancelling;
    // 桌面运行时仅持有本实例启动的进程；仅断开客户端后也要回收尚在启动的进程。
    final stopRuntime =
        isNativeDesktop ||
        _conn.runtimeStartedByController ||
        _conn.client != null;
    unawaited(
      _releaseResources(
        closing: _closeClientOnly(),
        cancelInstall: cancelInstall,
        stopRuntime: stopRuntime,
      ),
    );
    super.dispose();
  }

  Future<void> _releaseResources({
    required Future<void> closing,
    required bool cancelInstall,
    required bool stopRuntime,
  }) async {
    if (cancelInstall) {
      try {
        await _runtime.cancelInstall().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    try {
      await closing;
    } finally {
      if (stopRuntime) await _stopRuntimeQuietly();
    }
  }

  Future<void> _stopRuntimeQuietly() async {
    try {
      await _runtime.stop().timeout(const Duration(seconds: 3));
      _conn.runtimeStartedByController = false;
    } catch (_) {}
  }
}

class _DevConnection {
  // ignore: cancel_subscriptions
  StreamSubscription<DevelopmentRuntimeProgress>? progressEvents;
  // ignore: cancel_subscriptions
  StreamSubscription<SessionControlUpdate>? sessionControlEvents;
  DshClient? client;
  DevelopmentRuntimeStatus runtimeStatus = const DevelopmentRuntimeStatus();
  DevelopmentRootStatus rootStatus = const DevelopmentRootStatus();
  DevelopmentFeatureSupport featureSupport = const DevelopmentFeatureSupport();
  String runtimePlatform = '', runtimeArch = '';
  String? launchUrl, error, settingsError;
  final installTimer = Stopwatch();
  Duration lastProgressAt = Duration.zero;
  String? installTarget;
  DevelopmentRuntimeProgress? progress;
  DevelopmentRuntimeUpdate? update;
  Future<void>? rootProbeOperation;
  bool sandboxUnavailable = false, statusLoaded = false, loading = true;
  bool configuringBridge = false, repairingNode = false, refreshingTools = false;
  bool activating = false, installing = false, cancelling = false;
  bool checkingUpdate = false, starting = false, connecting = false;
  bool probingRoot = false, runtimeStartedByController = false;
  bool foreground = true, wantsConnection = false, disposed = false;
  int activationGeneration = 0, connectionGeneration = 0;
}

/// 每次连接持有一份目录和会话索引。只存选择的编号，更新同名目录时始终得到最新路径。
class _DevWorkspace {
  // ignore: cancel_subscriptions
  StreamSubscription<WorkspaceUpdate>? events;
  final ready = Completer<void>();
  List<Workspace> workspaces = const [];
  List<SessionSummary> sessions = const [];
  Set<String> archivedSessionIds = const {};
  bool refreshing = false;
  String? preferredId;

  Workspace? get preferred =>
      workspaces.where((item) => item.workspaceId == preferredId).firstOrNull ??
      workspaces.firstOrNull;

  void finish() {
    if (!ready.isCompleted) ready.complete();
  }

  void upsert(Workspace workspace) {
    workspaces = List.unmodifiable([
      for (final item in workspaces)
        if (item.workspaceId != workspace.workspaceId) item,
      workspace,
    ]);
    preferredId = preferred?.workspaceId;
  }

  void apply(WorkspaceUpdate update) {
    switch (update) {
      case WorkspaceBaseline(:final workspaces, :final archivedSessionIds):
        this.workspaces = List.unmodifiable(workspaces);
        this.archivedSessionIds = archivedSessionIds.toSet();
      case WorkspaceUpsert(:final workspace):
        upsert(workspace);
      case WorkspaceRemoved(:final workspaceId):
        workspaces = List.unmodifiable(
          workspaces.where((item) => item.workspaceId != workspaceId),
        );
      case WorkspaceOrder(:final workspaceIds):
        final remaining = {
          for (final item in workspaces) item.workspaceId: item,
        };
        workspaces = List.unmodifiable([
          for (final id in workspaceIds) ?remaining.remove(id),
          ...remaining.values,
        ]);
      case WorkspaceArchivedUpdate(:final archivedSessionIds):
        this.archivedSessionIds = archivedSessionIds.toSet();
      case WorkspacePinnedUpdate():
      case UnknownWorkspaceUpdate():
        break;
    }
    preferredId = preferred?.workspaceId;
    finish();
  }
}

/// 会话、会话代次、会话事件订阅、指令/技能、用量与草稿的状态所有者。

class _DevSession {
  // ignore: cancel_subscriptions
  StreamSubscription<DshEvent>? sessionEvents;
  Completer<void>? sessionReady;
  Timer? refreshDebounce;
  String? currentSessionId, livePermissionPreset;
  ChatTranscript transcript = ChatTranscript();
  List<({String value, String name, String? description})> permissionOptions =
      const [];
  List<DevelopmentSlashCommand> hostCommands = const [];
  List<SkillInfo> sessionSkills = const [];
  List<DevelopmentSlashCommand> slashCommands = appDevelopmentSlashCommands();
  DevelopmentSessionUsage sessionUsage = DevelopmentSessionUsage.empty;
  final usageProjectionValues = <String, Object?>{};
  final Map<String, int> usageKeySeq = {};
  final Map<String, String> drafts = {};
  final answeringApprovals = <String>{};
  final answeringQuestions = <String>{};
  int permissionPresetSeq = -1, sessionGeneration = 0;
  int sessionSequence = -1, sandboxNoticeAfterSequence = -1;
  int usageSeedTicket = 0, commandsGeneration = 0;
  bool openingSession = false, awaitingRestoredModel = false;
  DevelopmentSessionIssue? issue;
  bool sessionNeedsResubscribe = false, sessionReconnecting = false;
  bool runningCommand = false;
  bool planModeActive = false, updatingGoal = false, hasUsageControlCut = false;
  bool sending = false;
}

class _DevModelSync {
  ProviderCatalog? modelConfig;
  String? lastModelConfigJson;
  ModelSelection? activeModelSelection;
  ModelCatalog? hostModels;
  ProviderSettings? hostProviderSettings;
  String? modelWarning;
  Future<bool>? syncOperation;
  final Map<String, String> lastResolvedKeys = {};
  bool applyingSelection = false;
  bool changingModel = false, syncingModels = false, modelsDirty = true;
  bool providersSynced = false;
  int modelSyncGeneration = 0;
}

class _DevWorkbench {
  DevelopmentWorkbenchLoader? workbenchLoader;
  DevelopmentWorkbenchSnapshot? workbench;
  String? workbenchError;
  final Set<String> workbenchBusy = {};
  bool workbenchLoading = false, workbenchNeedsRestart = false;
  int workbenchGeneration = 0;
}

class _DevSettings {
  DevelopmentModeSettings settings = const DevelopmentModeSettings();
  Future<void>? settingsLoad;
  Future<void> settingsWrites = Future.value();
  int settingsSaveGeneration = 0;
}
