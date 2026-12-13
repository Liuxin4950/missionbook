import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'assistant_provider_catalog.dart' show ProviderConfig, ProviderModel;
import 'development_compatibility.dart';
import 'development_model_sync.dart';
import 'development_runtime.dart';
import 'development_session_features.dart';
import 'development_workbench.dart';

part 'development_mode_controller_model_sync.dart';

typedef DevelopmentCredentialResolver =
    Future<String?> Function(ProviderConfig provider);

/// 建立 DSH 客户端的方式；测试可注入一个不访问网络的实现。
typedef DevelopmentClientConnector =
    Future<DshClient> Function(String launchUrl);

/// DSH 权限预设的稳定中文名称；未知值保留 Host 名称。
String developmentPermissionLabel(String value, [String? fallback]) =>
    switch (value) {
      'read-only' => '只读',
      'workspace-write' => '工作区写入',
      'danger-full-access' => '完全访问',
      'auto' => '自动',
      'custom' => '自定义',
      _ => (fallback == null || fallback.trim().isEmpty) ? value : fallback,
    };

/// 首次连接的默认权限：优先 DSH 自己的默认值，其次更保守的受限预设。
///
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

/// 开发模式唯一的状态所有者：原生环境、DSH 客户端、工作区、会话订阅、
/// 模型同步和审批都从这里进出，页面只消费状态并调用动作。
class DevelopmentModeController extends ChangeNotifier {
  DevelopmentModeController({
    LocalDevelopmentRuntime? runtime,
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

  final LocalDevelopmentRuntime _runtime;
  final DevelopmentModeSettingsStore _settingsStore;
  final DevelopmentCredentialResolver _resolveCredential;
  final DevelopmentClientConnector _connectClient;
  final DevelopmentWorkbenchLoaderFactory _workbenchLoaderFactory;
  final List<Duration> _reconnectBackoff;
  final bool? _supportedOverride;

  StreamSubscription<DevelopmentRuntimeProgress>? _progressEvents;
  DshClient? _client;
  StreamSubscription<DshEvent>? _sessionEvents;
  StreamSubscription<WorkspaceUpdate>? _workspaceEvents;
  StreamSubscription<SessionControlUpdate>? _sessionControlEvents;
  Completer<void>? _workspaceReady;
  Completer<void>? _sessionReady;
  Timer? _refreshDebounce;

  DevelopmentRuntimeStatus _runtimeStatus = const DevelopmentRuntimeStatus();
  DevelopmentRootStatus _rootStatus = const DevelopmentRootStatus();
  DevelopmentFeatureSupport _featureSupport = const DevelopmentFeatureSupport();
  String _runtimePlatform = '';
  String _runtimeArch = '';
  String _runtimeNodeVersion = '';
  DevelopmentRuntimeProgress? _progress;
  DevelopmentModeSettings _settings = const DevelopmentModeSettings();
  ChatTranscript _transcript = ChatTranscript();
  List<Workspace> _workspaces = const [];
  Set<String> _archivedSessionIds = const {};
  List<SessionSummary> _sessions = const [];
  List<({String value, String name, String? description})> _permissionOptions =
      const [];
  final Map<String, String> _drafts = {};
  final Set<String> _answeringApprovals = {};
  final Set<String> _answeringQuestions = {};
  final Map<String, String> _lastResolvedKeys = {};
  DevelopmentWorkbenchLoader? _workbenchLoader;
  DevelopmentWorkbenchSnapshot? _workbench;
  final Set<String> _workbenchBusy = {};
  bool _workbenchLoading = false;
  String? _workbenchError;
  bool _workbenchNeedsRestart = false;
  int _workbenchGeneration = 0;

  List<DevelopmentSlashCommand> _hostCommands = const [];
  List<SkillInfo> _sessionSkills = const [];
  List<DevelopmentSlashCommand> _slashCommands = appDevelopmentSlashCommands();
  bool _runningCommand = false;
  bool _planModeActive = false;
  bool _updatingGoal = false;
  DevelopmentSessionUsage _sessionUsage = DevelopmentSessionUsage.empty;
  Map<String, Object?> _usageProjectionValues = const {};
  final Map<String, int> _usageKeySeq = {};
  int _usageSeedTicket = 0;
  bool _hasUsageControlCut = false;
  int _commandsGeneration = 0;

  String? _currentSessionId;
  String? _launchUrl;
  Workspace? _preferredWorkspace;
  DevelopmentModelConfig? _modelConfig;
  ModelSelection? _activeModelSelection;
  ModelCatalog? _hostModels;
  bool _changingModel = false;
  bool _openingSession = false;
  bool _awaitingRestoredModel = false;
  bool _sessionNeedsResubscribe = false;
  bool _sessionReconnecting = false;
  Future<void> _settingsWrites = Future.value();
  String? _error;
  String? _modelWarning;
  String? _settingsError;
  bool _sandboxUnavailable = false;
  /// 当前会话最新的权限预设，来自 `permission/preset` 事件或
  /// `session/control` 的 `permissions` 投影；快照到达时清空回退到投影值。
  String? _livePermissionPreset;
  int _permissionPresetSeq = -1;
  DevelopmentRuntimeUpdate? _update;

  bool _statusLoaded = false;
  bool _loading = true;
  bool _activating = false;
  bool _installing = false;
  bool _cancelling = false;
  bool _checkingUpdate = false;
  bool _starting = false;
  bool _connecting = false;
  bool _probingRoot = false;
  /// 正在进行的 Root 探测；授权弹窗期间重复点击 chroot 直接复用同一次请求，
  /// 避免对同一个 Root 管理器叠加弹窗。
  Future<void>? _rootProbeOperation;
  bool _syncingModels = false;
  bool _modelsDirty = true;
  bool _providersSynced = false;
  bool _refreshingSessions = false;
  bool _workspaceBaselineReady = false;
  bool _runtimeStartedByController = false;
  bool _foreground = true;
  bool _wantsConnection = false;
  bool _sending = false;
  bool _disposed = false;
  int _activationGeneration = 0;
  int _modelSyncGeneration = 0;
  int _sendGeneration = 0;
  int _connectionGeneration = 0;
  int _sessionGeneration = 0;
  int _sessionSequence = -1;
  int _sandboxNoticeAfterSequence = -1;
  Future<bool>? _syncOperation;

  /// 打开已有会话时等待首帧快照的时长；测试可缩短以验证超时回退。
  @visibleForTesting
  Duration sessionSnapshotTimeout = const Duration(seconds: 12);

  bool get supported =>
      _supportedOverride ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.windows));

  bool get isWindowsNative =>
      _runtime.hostKind == DevelopmentRuntimeHostKind.windowsNative;

  bool get supportsBackendSelection => _runtime.supportsBackendSelection;

  /// 当前平台是否支持应用内嵌完整 DSH WebView（支持 Windows WebView2 与 Android 原生 WebView）。
  bool get supportsEmbeddedWebView =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// 是否自动把 MissionBook 助手配置的模型与 Key 同步到 DSH。
  bool get syncModelsToDsh => _settings.syncModelsToDsh;

  /// 开发模式当前选择的视图形态（精简原生视图 / 完整 DSH 官方界面）。
  DevelopmentViewMode get viewMode => _settings.viewMode;

  /// 本机 `dsh web` 的已认证回环入口（仅内存持有，不落盘、不写入诊断日志）。
  String? get webLaunchUrl {
    final candidate = (_launchUrl ?? _runtimeStatus.launchUrl)?.trim();
    if (candidate == null || candidate.isEmpty) return null;
    return candidate;
  }

  /// 本机 DSH Web 界面已可打开：进程已运行且拿到了带令牌的回环地址。
  bool get webReady => runtimeRunning && webLaunchUrl != null;

  bool get loading => _loading;
  bool get activating => _activating;
  bool get installing => _installing;
  bool get cancelling => _cancelling;
  bool get checkingUpdate => _checkingUpdate;
  bool get starting => _starting;
  bool get connecting => _connecting;
  bool get sending => _sending;
  bool get probingRoot => _probingRoot;
  /// 当前 DSH 客户端；备份适配器据此读取会话列表与导出会话日志。
  DshClient? get client => _client;

  bool get connected => _client != null;
  bool get isRunning => _transcript.running;
  bool get syncingModels => _syncingModels;
  bool get isInstalled => _runtimeStatus.installed;
  bool get runtimeCorrupt => _runtimeStatus.corrupt;
  bool get runtimeRunning => _runtimeStatus.running;
  DevelopmentRuntimeStatus get runtimeStatus => _runtimeStatus;
  DevelopmentRuntimeProgress? get progress => _progress;
  DevelopmentRuntimeUpdate? get update => _update;
  String? get error => _error;
  String? get modelWarning => _modelWarning;

  /// 开发设置读取失败（尤其安全存储里的 JSON 损坏）时的可见告警；
  /// 只有“无值”时才为 null。
  String? get settingsError => _settingsError;

  /// DSH 报告沙箱后端不可用（PRoot 中常见）；聊天页据此给出权限操作入口。
  ///
  /// 直接检查当前 transcript，避免快照重放或工具结果后补时错过事件。
  bool get sandboxUnavailable {
    return _sandboxUnavailable;
  }

  static bool _isSandboxFailure(String result) =>
      result.contains('SANDBOX_UNAVAILABLE') ||
      result.contains('sandbox unavailable') ||
      result.contains('no sandbox backend') ||
      (result.contains('sandbox mode') && result.contains('requested')) ||
      result.contains('沙箱不可用');
  String get runtimeVersion => _runtimeStatus.runtimeVersion ?? '';
  String get dshVersion => _runtimeStatus.dshVersion ?? '';
  String get nodeVersion => _runtimeStatus.nodeVersion ?? '';
  String get ubuntuVersion => _runtimeStatus.ubuntuVersion ?? '';
  String get bridgeVersion => _runtimeStatus.bridgeVersion ?? '';
  String get deviceAbi => _runtimeStatus.abi;
  Map<String, String> get toolchain => _runtimeStatus.toolchain;
  String get gitVersion => _runtimeStatus.gitVersion ?? '';
  String get pythonVersion => _runtimeStatus.pythonVersion ?? '';
  String get pnpmVersion => _runtimeStatus.pnpmVersion ?? '';
  String? get runtimeWarning => _runtimeStatus.runtimeWarning;

  /// 当前开发会话可用的 `/` 指令与技能列表。
  List<DevelopmentSlashCommand> get slashCommands => _slashCommands;
  List<SkillInfo> get sessionSkills => _sessionSkills;
  bool get runningCommand => _runningCommand;
  bool get planModeActive => _planModeActive;
  bool get updatingGoal => _updatingGoal;
  DevelopmentSessionUsage get sessionUsage => _sessionUsage;
  bool get canExportSessionLog => _client?.canExportSessionLog ?? false;
  bool get canListReferences => _client?.canListReferences ?? false;
  bool get canManageGoal => _client?.canChangeGoal ?? false;

  /// 连接后读取的本机能力快照；断开时恢复为全部不可用。
  DevelopmentFeatureSupport get featureSupport => _featureSupport;

  /// 当前工作台快照；断开、重连或切换会话后为 null。
  DevelopmentWorkbenchSnapshot? get workbench => _workbench;
  bool get workbenchLoading => _workbenchLoading;
  String? get workbenchError => _workbenchError;
  bool get workbenchNeedsRestart => _workbenchNeedsRestart;

  /// 插件开关的去重键：同一项操作进行中时禁止重复点击。
  static String workbenchBundleKey(String name) => 'bundle:$name';
  static String workbenchPluginKey(String entryId) => 'plugin:$entryId';

  bool isWorkbenchBusy(String key) => _workbenchBusy.contains(key);
  DevelopmentCompatibilityState get compatibility =>
      classifyDshVersion(_runtimeStatus.dshVersion);
  String get runtimePlatform => _runtimePlatform;
  String get runtimeNodeVersion => _runtimeNodeVersion;

  /// 设置页可复制的脱敏诊断摘要；不包含 token、完整启动 URL 或 Key。
  String get diagnosticsText {
    final support = _featureSupport;
    final root = _rootStatus;
    final rootText = !root.checked
        ? 'unchecked'
        : root.available
        ? 'available · ${root.manager.isEmpty ? 'generic' : root.manager}'
              '${root.suPath == null || root.suPath!.isEmpty ? '' : ' · ${root.suPath}'}'
        : 'unavailable · ${root.reasonCode.isEmpty ? 'unknown' : root.reasonCode}';
    final lines = [
      'host: ${isWindowsNative ? 'windows-native' : 'android-linux'}',
      if (supportsBackendSelection) 'backend: ${backend.wireName}',
      if (supportsBackendSelection) 'root: $rootText',
      'runtimeVersion: ${_orUnknown(runtimeVersion)}',
      'dshVersion: ${_orUnknown(dshVersion)}',
      'nodeVersion: ${_orUnknown(nodeVersion)}',
      'ubuntuVersion: ${_orUnknown(ubuntuVersion)}',
      'bridgeVersion: ${_orUnknown(bridgeVersion)}',
      'platform: ${_orUnknown(_runtimePlatform)}',
      'arch: ${_orUnknown(deviceAbi.isNotEmpty ? deviceAbi : _runtimeArch)}',
      if (toolchain.isNotEmpty)
        'toolchain: ${toolchain.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
      if (runtimeWarning != null) 'runtimeWarning: $runtimeWarning',
      'compatibility: ${compatibility.name}',
      'featureSupport: pluginBundles=${support.canReadPluginBundles}, '
          'pluginEntries=${support.canReadPluginEntries}, '
          'toggleBundles=${support.canTogglePluginBundles}, '
          'togglePlugins=${support.canTogglePluginEntries}, '
          'skills=${support.canReadSkills}, '
          'skillFiles=${support.canReadSkillFiles}, '
          'runtimeCapabilities=${support.canReadRuntimeCapabilities}, '
          'nativeUi=${support.canReachNativeUi}',
      if (_error case final error?) 'error: $error',
    ];
    return redactDevelopmentDiagnostics(lines.join('\n'));
  }

  static String _orUnknown(String value) => value.isEmpty ? 'unknown' : value;

  /// 当前选择的运行方式；未选择过时为 PRoot。
  DevelopmentBackend get backend => _settings.backend;

  /// 最近一次显式 Root 探测结果；未检测时 `checked == false`。
  DevelopmentRootStatus get rootStatus => _rootStatus;
  List<Workspace> get workspaces => _workspaces;
  List<SessionSummary> get sessions => _sessions;
  String? get currentSessionId => _currentSessionId;
  bool get openingSession => _openingSession;
  bool get isCurrentSessionBlank => currentSession?.blank == true;
  ChatTranscript get transcript => _transcript;
  List<ApprovalRequest> get pendingApprovals =>
      _transcript.pendingApprovals.values.toList(growable: false);
  List<TodoItem> get todos => _transcript.todos ?? const <TodoItem>[];
  List<UserQuestionRequest> get pendingQuestions =>
      _transcript.pendingQuestions.values.toList(growable: false);
  List<QueuedPrompt> get queuedPrompts => _transcript.inbox;
  bool get sessionReconnecting => _sessionReconnecting;
  List<({String value, String name, String? description})>
  get permissionOptions => _permissionOptions;

  String get permissionPreset =>
      _livePermissionPreset ??
      _transcript.projections.permissionPreset ??
      _settings.permissionPreset;

  bool isAnsweringApproval(String eventId) =>
      _answeringApprovals.contains(eventId);

  bool isAnsweringQuestion(String eventId) =>
      _answeringQuestions.contains(eventId);

  SessionSummary? get currentSession {
    final id = _currentSessionId;
    if (id == null) return null;
    for (final session in _sessions) {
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
      _transcript.header?.cwd ??
      currentSession?.cwd ??
      preferredWorkspace?.path ??
      '';

  Workspace? get preferredWorkspace {
    final preferred = _preferredWorkspace;
    if (preferred != null &&
        _workspaces.any((item) => item.workspaceId == preferred.workspaceId)) {
      return preferred;
    }
    if (_workspaces.isNotEmpty) return _workspaces.first;
    return preferred;
  }

  Workspace? get currentWorkspace {
    final path = workspacePath;
    if (path.isEmpty) return preferredWorkspace;
    for (final workspace in _workspaces) {
      if (workspace.path == path) return workspace;
    }
    for (final workspace in _workspaces) {
      if (workspace.sessionIds.contains(_currentSessionId)) return workspace;
    }
    return preferredWorkspace;
  }

  ProviderModel? _targetModel(DevelopmentModelConfig config) =>
      missionBookModelForSelection(config, _activeModelSelection) ??
      config.modelOfProfile(_settings.modelProfileId) ??
      config.modelOfProfile(config.selectedProfileId) ??
      config.models.firstOrNull;

  ProviderModel? get _selectedModel =>
      _modelConfig == null ? null : _targetModel(_modelConfig!);

  String get modelDisplayName {
    if (!_settings.syncModelsToDsh) {
      final hostModel = _activeModelSelection?.model.trim();
      if (hostModel != null && hostModel.isNotEmpty) return hostModel;
      return '由 DSH 管理';
    }
    return _selectedModel?.label ?? '未选择模型';
  }
  String? get selectedProfileId => _selectedModel?.profileId;

  bool get canChangeModel =>
      connected &&
      !_disposed &&
      !loading &&
      !isRunning &&
      !sending &&
      !syncingModels &&
      !_changingModel &&
      !_openingSession &&
      !_awaitingRestoredModel &&
      !activating &&
      !installing &&
      !starting &&
      !connecting;

  List<String> _offeredEfforts(ProviderModel target, ModelInfo? info) => [
    for (final effort in target.offeredEfforts)
      if (info != null && developmentReasoningEffort(info, effort.name) != null)
        effort.name,
  ];

  List<String> get offeredReasoningEfforts {
    final model = _selectedModel;
    final catalog = _hostModels;
    if (model == null || catalog == null) return const [];
    return _offeredEfforts(model, findDevelopmentModel(catalog, model));
  }

  String? get selectedReasoningEffort {
    final effort = _activeModelSelection?.reasoningEffort;
    return offeredReasoningEfforts.contains(effort) ? effort : null;
  }

  String get draft => _drafts[_currentSessionId ?? _newDraftKey] ?? '';

  void saveDraft(String text) {
    final key = _currentSessionId ?? _newDraftKey;
    if (text.isEmpty) {
      _drafts.remove(key);
    } else {
      _drafts[key] = text;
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
    for (final workspace in _workspaces) {
      if (workspace.sessionIds.contains(session.sessionId)) {
        return workspace.path;
      }
    }
    return '';
  }

  Workspace? workspaceForSession(SessionSummary session) {
    final path = sessionPath(session);
    for (final workspace in _workspaces) {
      if (workspace.path == path ||
          workspace.sessionIds.contains(session.sessionId)) {
        return workspace;
      }
    }
    return null;
  }

  List<SessionSummary> sessionsMatching(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _sessions;
    return [
      for (final session in _sessions)
        if (sessionTitle(session).toLowerCase().contains(normalized) ||
            sessionPath(session).toLowerCase().contains(normalized))
          session,
    ];
  }

  void updateModelConfig(DevelopmentModelConfig config) {
    if (_modelConfig?.fingerprint == config.fingerprint) return;
    _modelConfig = config;
    _modelSyncGeneration++;
    _modelsDirty = true;
    _providersSynced = false;
    _notify();
  }

  Future<void>? _settingsLoad;

  Future<void> _loadSettings() => _settingsLoad ??= _settingsStore
      .load()
      .timeout(const Duration(seconds: 2))
      .then<void>((settings) {
        _settings = settings;
        _settingsError = null;
      })
      .catchError((Object error) {
        // 区分“无值”和“损坏/读取失败”：保留可见告警，避免用户原有开发偏好
        // 被静默替换为默认值；下一次连接仍可重试读取。
        _settingsError = _describeSettingsLoadFailure(error);
        _settingsLoad = null;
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
      _loading = false;
      _notify();
      return;
    }
    // 不支持开发模式的平台没有原生进度通道；先判断再订阅，
    // 避免在 Web 等不支持平台上反复触发被静默吞掉的 MissingPluginException。
    _progressEvents ??= _runtime.progress.listen(
      _onProgress,
      onError: (Object _) {},
    );
    if (!_statusLoaded) await refreshStatus();
  }

  void _onProgress(DevelopmentRuntimeProgress progress) {
    _progress = progress;
    _notify();
  }

  Future<void> refreshStatus() async {
    if (!supported) {
      _loading = false;
      _statusLoaded = true;
      _notify();
      return;
    }
    try {
      _runtimeStatus = await _runtime
          .status(backend: _settings.backend)
          .timeout(const Duration(seconds: 5));
      _statusLoaded = true;
    } catch (error) {
      _error = describeError(error);
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// 切入开发模式时调用：读取环境，已安装则启动并连接。
  Future<void> activate({DevelopmentModelConfig? config}) async {
    if (config != null) updateModelConfig(config);
    if (!supported || _disposed) {
      _loading = false;
      _notify();
      return;
    }
    if (_installing ||
        _activating ||
        _connecting ||
        _starting ||
        _changingModel ||
        _openingSession) {
      return;
    }
    final generation = ++_activationGeneration;
    _activating = true;
    _notify();
    try {
      await initialize();
      if (generation != _activationGeneration || _disposed) return;
      if (!_runtimeStatus.installed) return;
      if (_client != null) {
        if (_modelsDirty) await _syncModels();
        return;
      }
      await _connect();
    } catch (error) {
      if (generation != _activationGeneration || _disposed) return;
      _error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      if (generation == _activationGeneration) {
        _activating = false;
        _notify();
      }
    }
  }

  Future<void> install({bool connect = true}) async {
    if (_installing || !supported) return;
    _installing = true;
    _invalidateConnectionOperations();
    _cancelling = false;
    _error = null;
    _progress = null;
    _update = null;
    _notify();
    try {
      // 升级前先断开聊天客户端并停止旧环境，避免在运行中的 rootfs 上替换文件。
      if (_client != null) await _closeClientOnly();
      if (_runtimeStatus.running) {
        try {
          await _runtime.stop();
        } catch (_) {
          // 进程可能已退出；安装器会再次按 pid 文件清理。
        }
      }
      _wantsConnection = false;
      _runtimeStartedByController = false;
      await _refreshStatusQuiet();
      _runtimeStatus = await _runtime.install();
      _statusLoaded = true;
      _progress = null;
      if (connect) {
        // 安装流程自身持有 _installing 标记；这里必须显式放行连接，
        // 否则安装成功后不会启动环境，connect 参数形同虚设。
        await _connect(allowWhileInstalling: true);
      } else {
        await _refreshStatusQuiet();
      }
    } catch (error) {
      _error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      _installing = false;
      _cancelling = false;
      _notify();
    }
  }

  /// 取消正在进行的下载或解包；只清理临时文件，不破坏已安装环境。
  Future<void> cancelInstall() async {
    if (!_installing || _cancelling) return;
    _cancelling = true;
    _notify();
    try {
      await _runtime.cancelInstall();
    } catch (error) {
      _error = describeError(error);
      _cancelling = false;
      _notify();
    }
  }

  /// 读取远端清单并更新可用的升级提示；不下载 rootfs。
  Future<DevelopmentRuntimeUpdate?> checkUpdate() async {
    if (!supported || _installing || _checkingUpdate) return _update;
    _checkingUpdate = true;
    _error = null;
    _notify();
    try {
      _update = await _runtime.checkUpdate();
      return _update;
    } catch (error) {
      _error = describeError(error);
      return null;
    } finally {
      _checkingUpdate = false;
      _notify();
    }
  }

  Future<void> upgrade() async {
    if (!isInstalled) return;
    await install(connect: true);
  }

  /// 显式探测 Root；只在用户点击时执行。
  /// 只有“已确认可用”或确定性的拒绝结果才复用缓存。
  ///
  /// 超时、su 执行失败等情形界面会提示重试，必须允许再次探测，
  /// 否则按钮看起来可点但实际没有任何效果。
  static const _retryableRootReasons = {'root_timeout', 'root_exec_failed'};

  Future<void> probeRoot({bool force = false}) {
    final running = _rootProbeOperation;
    if (running != null) return running;
    if (!supported || !supportsBackendSelection || _disposed) {
      return Future<void>.value();
    }
    if (!force &&
        _rootStatus.checked &&
        !_retryableRootReasons.contains(_rootStatus.reasonCode)) {
      return Future<void>.value();
    }
    final operation = _runRootProbe(force: force);
    _rootProbeOperation = operation;
    return operation;
  }

  Future<void> _runRootProbe({required bool force}) async {
    _probingRoot = true;
    _error = null;
    _notify();
    try {
      _rootStatus = await _runtime.probeRoot(force: force);
      if (_rootStatus.checked && !_rootStatus.available) {
        _error = _rootFailureText(_rootStatus);
      }
    } catch (error) {
      // 平台调用失败不算“已检测”，保留重试入口；成功结果才在当前进程内复用。
      _rootStatus = const DevelopmentRootStatus(
        reasonCode: 'root_probe_failed',
      );
      _error = describeError(error);
    } finally {
      _probingRoot = false;
      _rootProbeOperation = null;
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
      'root_timeout' =>
        '$manager 授权等待超时，请在 KernelSU / Magisk 弹窗中点“允许”后重试。',
      'root_unavailable' => '设备未安装 Root 管理器；继续用标准模式即可。',
      'root_probe_failed' => 'Root 检测失败，请稍后重试。',
      'root_denied' => '$manager 授权被拒绝，请在弹窗中允许后重试。',
      'chroot_unavailable' => '当前系统缺少 chroot/mount/umount，无法使用 chroot；继续用标准模式即可。',
      _ => 'Root 授权被拒绝，chroot 运行方式不可用；继续用标准模式即可。',
    };
  }

  /// 切换运行方式：先关闭客户端并停止当前环境，失败时恢复旧方式。
  ///
  /// 返回值只表示选择是否生效；环境由用户后续显式启动或连接。
  Future<bool> selectBackend(DevelopmentBackend backend) async {
    if (!supported || !supportsBackendSelection || _disposed) return false;
    if (backend == _settings.backend) return true;
    if (backend == DevelopmentBackend.chroot) {
      // 选择 chroot 本身就是一次授权请求：未检测或上次失败时先自动 probe，
      // 由原生层触发 KernelSU/Magisk 弹窗；只有本进程内已确认可用才跳过。
      if (!_rootStatus.available) {
        await probeRoot(force: _rootStatus.checked);
      }
      if (!_rootStatus.available) {
        _error = _rootFailureText(_rootStatus);
        _notify();
        return false;
      }
    }
    if (_installing || _activating || _starting || _connecting) {
      _error = '开发环境正在忙，请等待当前操作结束后再切换运行方式。';
      _notify();
      return false;
    }
    final previous = _settings.backend;
    _error = null;
    _notify();
    // 两个后端共用同一 rootfs 与端口，切换前必须停掉客户端和进程，避免双进程。
    await disconnect(stopRuntime: true);
    try {
      _settings = _settings.copyWith(backend: backend);
      await _enqueueSettingsWrite(() => _settingsStore.save(_settings));
      _runtimeStatus = await _runtime
          .status(backend: backend)
          .timeout(const Duration(seconds: 2));
      _statusLoaded = true;
      _loading = false;
      _notify();
      return true;
    } catch (error) {
      _settings = _settings.copyWith(backend: previous);
      await _saveSettingsQuiet();
      _error = describeError(error);
      await _refreshStatusQuiet();
      _notify();
      return false;
    }
  }

  /// 设置页只管理环境时使用：启动原生 DSH，不建立聊天客户端和会话。
  Future<void> startRuntimeOnly() async {
    if (!supported || _installing || _activating || _starting || _connecting) {
      return;
    }
    _starting = true;
    _error = null;
    _notify();
    try {
      final launchUrl = await _runtime.start(backend: _settings.backend);
      _launchUrl = launchUrl;
      _runtimeStartedByController = true;
      await _refreshStatusQuiet();
    } catch (error) {
      _error = describeError(error);
      await _refreshStatusQuiet();
    } finally {
      _starting = false;
      _notify();
    }
  }

  Future<void> stopEnvironment() => disconnect(stopRuntime: true);

  Future<void> _connect({bool allowWhileInstalling = false}) async {
    if (_client != null) {
      if (_modelsDirty) await _syncModels();
      return;
    }
    if ((_installing && !allowWhileInstalling) || _starting || _connecting) {
      return;
    }
    final generation = ++_connectionGeneration;
    _wantsConnection = true;
    _error = null;
    _starting = true;
    _notify();
    String launchUrl;
    try {
      launchUrl = await _runtime.start(backend: _settings.backend);
      _runtimeStartedByController = true;
      if (generation != _connectionGeneration || _disposed) return;
      _launchUrl = launchUrl;
      _runtimeStatus = _runtimeStatus.copyWith(
        backend: _settings.backend,
        installed: true,
        running: true,
        launchUrl: launchUrl,
      );
    } catch (error) {
      if (generation != _connectionGeneration || _disposed) return;
      _error = describeError(error);
      await _refreshStatusQuiet();
      _starting = false;
      _notify();
      return;
    }
    _starting = false;
    _connecting = true;
    _notify();
    DshClient? client;
    try {
      client = await _connectClient(launchUrl);
      if (generation != _connectionGeneration || _disposed) {
        await client.close();
        return;
      }
      _client = client;
      _workbenchLoader = _workbenchLoaderFactory(client);
      _lastResolvedKeys.clear();
      // 能力探测独立进行：失败只降低功能可用性，不阻断聊天与会话建立。
      unawaited(_loadConnectionCapabilities(client, generation));
      _subscribeToWorkspaces(client);
      _subscribeToSessionControl(client);
      await _waitForWorkspaces();
      if (generation != _connectionGeneration || _disposed) return;
      await _loadSettings();
      try {
        final presets = await client.permissionPresets();
        if (generation != _connectionGeneration || _disposed) return;
        _permissionOptions = presets.options;
        if (_settings.permissionPreset.isEmpty) {
          // 首次连接只采用 DSH 自己的默认预设（通常是 workspace-write），
          // 不静默选择完全访问，也不把它写成用户默认值。
          final preset = chooseInitialPermissionPreset(
            dshDefault: presets.defaultPreset,
            values: [for (final option in presets.options) option.value],
          );
          if (preset.isNotEmpty) {
            _settings = _settings.copyWith(permissionPreset: preset);
          }
        }
      } catch (_) {
        _permissionOptions = const [];
      }
      await refreshSessions();
      if (generation != _connectionGeneration || _disposed) return;
      final sessionId = _chooseSessionToOpen();
      if (sessionId != null) {
        await openSession(sessionId);
      } else {
        await _createDefaultSession();
      }
      if (generation != _connectionGeneration || _disposed) return;
      _error = null;
    } catch (error) {
      if (generation != _connectionGeneration || _disposed) return;
      _error = describeError(error);
      await _closeClientOnly();
      await _refreshStatusQuiet();
    } finally {
      if (generation == _connectionGeneration) {
        _connecting = false;
        _notify();
      }
    }
  }

  /// 读取当前连接的能力快照；两个端点各自失败只返回 null，不抛出。
  ///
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
      if (generation != _connectionGeneration ||
          !identical(client, _client) ||
          _disposed) {
        return;
      }
      _featureSupport = DevelopmentFeatureSupport.fromClient(
        client,
        runtimeCapabilities: result.runtimeCapabilities,
        bridgeCapabilities: result.bridgeCapabilities,
      );
      _runtimePlatform = result.runtimeCapabilities?.platform ?? '';
      _runtimeArch = result.runtimeCapabilities?.arch ?? '';
      _runtimeNodeVersion = result.runtimeCapabilities?.nodeVersion ?? '';
      // 工作台已经打开过时，用真实能力重新读取，避免首次加载落在能力探测前。
      if (_workbench != null || _workbenchLoading) {
        unawaited(loadWorkbench());
      }
      _notify();
    } catch (_) {
      // 能力探测失败只意味着功能降级，不覆盖聊天状态。
    }
  }

  /// 读取工作台快照。
  ///
  /// 当前没有会话时仍读取插件；技能为空并由页面给出原因。未连接时只设置
  /// 可读错误，不发送任何请求。
  Future<void> loadWorkbench() async {
    final client = _client;
    final loader = _workbenchLoader;
    final generation = ++_workbenchGeneration;
    if (client == null || loader == null) {
      _workbench = null;
      _workbenchLoading = false;
      _workbenchError = '开发环境尚未连接，请先连接并启动本机 DSH。';
      _notify();
      return;
    }
    final connectionGeneration = _connectionGeneration;
    _workbenchLoading = true;
    _workbenchError = null;
    _notify();
    try {
      final snapshot = await loader.load(
        sessionId: _currentSessionId ?? '',
        workspacePath: workspacePath,
        features: _featureSupport,
      );
      if (generation != _workbenchGeneration ||
          connectionGeneration != _connectionGeneration ||
          !identical(client, _client) ||
          _disposed) {
        return;
      }
      _workbench = snapshot;
    } catch (error) {
      if (generation != _workbenchGeneration ||
          connectionGeneration != _connectionGeneration ||
          !identical(client, _client) ||
          _disposed) {
        return;
      }
      _workbenchError = _describeWorkbenchError(error);
    } finally {
      if (generation == _workbenchGeneration &&
          connectionGeneration == _connectionGeneration &&
          !_disposed) {
        _workbenchLoading = false;
        _notify();
      }
    }
  }

  /// 切换 bundle；成功后重新读取快照，`restart-required` 时保留重启提示。
  Future<bool> setWorkbenchBundleEnabled(String name, bool enabled) =>
      _setWorkbenchEnabled(
        key: workbenchBundleKey(name),
        toggleSupported: _featureSupport.canTogglePluginBundles,
        operation: (loader) => loader.setBundleEnabled(name, enabled),
      );

  /// 切换一个 Loader 条目；去重与刷新规则同 bundle。
  Future<bool> setWorkbenchPluginEnabled(String entryId, bool enabled) =>
      _setWorkbenchEnabled(
        key: workbenchPluginKey(entryId),
        toggleSupported: _featureSupport.canTogglePluginEntries,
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
    final client = _client;
    final loader = _workbenchLoader;
    if (client == null || loader == null) {
      _workbenchError = '开发环境尚未连接，无法修改插件。';
      _notify();
      return false;
    }
    if (!toggleSupported) {
      _workbenchError = '当前 DSH 不支持插件开关端点，无法修改这项设置。';
      _notify();
      return false;
    }
    if (!_workbenchBusy.add(key)) return false;
    _notify();
    try {
      final result = await operation(loader);
      if (!identical(client, _client) || _disposed) return false;
      if (!result.succeeded) {
        _workbenchError = _describePluginFailure(result);
        return false;
      }
      if (result.needsRestart) _workbenchNeedsRestart = true;
      _workbenchError = null;
      await loadWorkbench();
      return true;
    } catch (error) {
      if (!identical(client, _client) || _disposed) return false;
      _workbenchError = _describeWorkbenchError(error);
      return false;
    } finally {
      _workbenchBusy.remove(key);
      _notify();
    }
  }

  /// 读取技能 `SKILL.md`；失败抛出保留 Host code 的异常，由页面显示原因。
  Future<String> loadSkillDocument(SkillInfo skill) async {
    final client = _client;
    final loader = _workbenchLoader;
    final sessionId = _currentSessionId;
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
    if (!_featureSupport.canReadSkillFiles) {
      throw const DshRemoteException(
        'workspace-file/unsupported',
        '当前 DSH 不支持读取技能文件。',
      );
    }
    final snapshot = _workbench;
    if (snapshot == null ||
        snapshot.sessionId != sessionId ||
        !snapshot.skills.any(
          (record) =>
              record.info.name == skill.name && record.info.path == skill.path,
        )) {
      throw StateError('请从当前开发会话的技能列表重新选择技能。');
    }
    final sessionGeneration = _sessionGeneration;
    final content = await loader.readSkillDocument(sessionId, path);
    if (!identical(client, _client) ||
        sessionGeneration != _sessionGeneration ||
        _workbench?.sessionId != sessionId ||
        _disposed) {
      throw StateError('开发会话已切换，请重新打开技能。');
    }
    return content;
  }

  /// 工作台错误文案：DSH 错误保留 code，本地状态错误直接显示原因。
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

  /// 清空工作台状态并递增代际；迟到响应据此丢弃。
  void _invalidateWorkbench() {
    _workbenchGeneration++;
    _workbench = null;
    _workbenchLoading = false;
    _workbenchError = null;
    _workbenchNeedsRestart = false;
  }

  String? _chooseSessionToOpen() {
    final last = _settings.lastSessionId;
    if (last != null && last.isNotEmpty) {
      for (final session in _sessions) {
        if (session.sessionId == last) return last;
      }
    }
    for (final session in _sessions) {
      if (!session.blank) return session.sessionId;
    }
    return null;
  }

  Future<void> _createDefaultSession() async {
    final client = _client;
    if (client == null) return;
    final workspace = await _ensurePreferredWorkspace();
    if (workspace == null) {
      throw StateError('本机开发环境没有可用的工作目录');
    }
    final created = await client.createSession(
      workspaceId: workspace.workspaceId,
    );
    if (!identical(client, _client) || _disposed) return;
    final pendingDraft = _drafts.remove(_newDraftKey);
    if (pendingDraft != null) _drafts[created.sessionId] = pendingDraft;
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
    await Future.wait([
      _applySavedPermission(client, created.sessionId),
      _subscribeToSession(created.sessionId, restoreSelection: false),
    ]);
    if (!identical(client, _client) || _disposed) return;
    unawaited(refreshSessions());
  }

  void _upsertSessionSummary(SessionSummary session) {
    final next = [
      session,
      for (final item in _sessions)
        if (item.sessionId != session.sessionId) item,
    ];
    _sessions = List.unmodifiable(next);
  }

  Future<Workspace?> _ensurePreferredWorkspace() async {
    final available = preferredWorkspace;
    if (available != null) {
      _preferredWorkspace = available;
      return available;
    }
    final client = _client;
    if (client == null) return null;
    var defaultPath = _runtime.defaultWorkspacePath?.trim() ?? '';
    try {
      final level = await client.browseDirectory(null);
      if (level.path.trim().isNotEmpty) {
        defaultPath = level.path.trim();
      }
    } catch (_) {
      // 旧版 Host 或测试桩不支持 directoryPicker/list 时回退到运行时默认目录。
    }
    if (defaultPath.isEmpty) {
      defaultPath = '/root';
    }
    final created = await client.createWorkspace(defaultPath);
    _upsertWorkspace(created.workspace);
    _preferredWorkspace = created.workspace;
    _notify();
    return created.workspace;
  }

  Future<void> _applySavedPermission(DshClient client, String sessionId) async {
    final preset = _settings.permissionPreset.trim();
    // 没有已保存或 DSH 给出的默认值时保留会话自身预设，绝不静默提升为完全访问。
    if (preset.isEmpty) return;
    try {
      await client.setPermissionPreset(sessionId, preset);
    } catch (_) {
      // 权限预设过期时保留会话默认值，不阻断会话打开。
    }
  }

  void _subscribeToWorkspaces(DshClient client) {
    _workspaceBaselineReady = false;
    _workspaceReady = Completer<void>();
    _workspaceEvents?.cancel();
    _workspaceEvents = client.watchWorkspaces().listen(
      (update) {
        _applyWorkspaceUpdate(update);
        if (!_workspaceBaselineReady) {
          _workspaceBaselineReady = true;
          if (_workspaceReady case final ready? when !ready.isCompleted) {
            ready.complete();
          }
        }
        _notify();
      },
      onError: (Object error) {
        if (_workspaceReady case final ready? when !ready.isCompleted) {
          ready.completeError(error);
        }
      },
    );
  }

  void _applyWorkspaceUpdate(WorkspaceUpdate update) {
    switch (update) {
      case WorkspaceBaseline(:final workspaces, :final archivedSessionIds):
        _workspaces = List.unmodifiable(workspaces);
        _archivedSessionIds = archivedSessionIds.toSet();
        _reconcilePreferredWorkspace();
      case WorkspaceUpsert(:final workspace):
        _upsertWorkspace(workspace);
      case WorkspaceRemoved(:final workspaceId):
        _workspaces = [
          for (final workspace in _workspaces)
            if (workspace.workspaceId != workspaceId) workspace,
        ];
        _reconcilePreferredWorkspace();
      case WorkspaceOrder(:final workspaceIds):
        final byId = {
          for (final workspace in _workspaces) workspace.workspaceId: workspace,
        };
        _workspaces = [
          for (final id in workspaceIds) ?byId[id],
          for (final workspace in _workspaces)
            if (!workspaceIds.contains(workspace.workspaceId)) workspace,
        ];
      case WorkspaceArchivedUpdate(:final archivedSessionIds):
        _archivedSessionIds = archivedSessionIds.toSet();
        unawaited(refreshSessions());
      case WorkspacePinnedUpdate():
      case UnknownWorkspaceUpdate():
        break;
    }
  }

  void _upsertWorkspace(Workspace workspace) {
    final next = [
      for (final item in _workspaces)
        if (item.workspaceId != workspace.workspaceId) item,
      workspace,
    ];
    _workspaces = List.unmodifiable(next);
    _reconcilePreferredWorkspace();
  }

  void _reconcilePreferredWorkspace() {
    final preferred = _preferredWorkspace;
    if (preferred == null) {
      if (_workspaces.isNotEmpty) _preferredWorkspace = _workspaces.first;
      return;
    }
    final match = _workspaces
        .where((item) => item.workspaceId == preferred.workspaceId)
        .firstOrNull;
    _preferredWorkspace = match ?? _workspaces.firstOrNull;
  }

  Future<void> _waitForWorkspaces() async {
    final ready = _workspaceReady;
    if (ready == null || _workspaceBaselineReady) return;
    try {
      await ready.future.timeout(const Duration(seconds: 4));
    } catch (_) {
      // 工作区列表稍后仍可通过 follow 帧补齐，不阻塞会话打开。
    }
  }

  Future<void> refreshSessions() async {
    final client = _client;
    if (client == null || _refreshingSessions) return;
    _refreshingSessions = true;
    try {
      final items = await client.listSessions();
      // 连接已切换或控制器已释放时丢弃迟到的列表，避免覆盖新状态。
      if (!identical(client, _client) || _disposed) return;
      final visible = [
        for (final session in items)
          if (!session.isSubagent &&
              !_archivedSessionIds.contains(session.sessionId) &&
              (!session.blank ||
                  session.sessionId == _currentSessionId ||
                  (_currentSessionId == null &&
                      session.sessionId == _settings.lastSessionId)))
            session,
      ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _sessions = List.unmodifiable(visible);
      _notify();
    } catch (_) {
      // 会话列表刷新失败不覆盖当前会话的真实错误。
    } finally {
      _refreshingSessions = false;
    }
  }

  void _scheduleRefreshSessions() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(refreshSessions()),
    );
  }

  Future<void> openSession(String sessionId, {bool resubscribe = false}) =>
      _openSession(
        sessionId,
        restoreSelection: true,
        resubscribe: resubscribe,
      );

  Future<void> _openSession(
    String sessionId, {
    required bool restoreSelection,
    bool resubscribe = false,
  }) async {
    if (_openingSession || _changingModel || _sending) return;
    if (resubscribe) _sessionNeedsResubscribe = true;
    _openingSession = true;
    _notify();
    try {
      await _subscribeToSession(sessionId, restoreSelection: restoreSelection);
    } finally {
      _openingSession = false;
      _notify();
    }
  }

  Future<void> _subscribeToSession(
    String sessionId, {
    required bool restoreSelection,
  }) async {
    final client = _client;
    if (client == null || sessionId.isEmpty) return;
    // 事件流报错后保留当前会话用于展示，但必须允许再次打开并重建订阅。
    final resubscribe = _sessionNeedsResubscribe && _currentSessionId == sessionId;
    if (_currentSessionId == sessionId && !resubscribe) return;
    if (_transcript.running && !resubscribe) {
      // 事件订阅属于单个会话；运行中切走会丢失旧会话的停止与审批入口，
      // 但旧 Agent 仍可能继续执行，因此必须先由用户停止当前轮次。
      _error = '当前会话仍在运行，请先停止后再切换会话。';
      _notify();
      return;
    }
    // 先同步清空工作台，保证切换会话的调用方立刻看到旧快照已失效。
    final reloadWorkbench = _workbench != null;
    _invalidateWorkbench();
    await _sessionEvents?.cancel();
    _sessionEvents = null;
    _sessionNeedsResubscribe = false;
    if (_currentSessionId != sessionId) {
      _sessionReconnecting = false;
    }
    _answeringQuestions.clear();
    _currentSessionId = sessionId;
    _modelSyncGeneration++;
    final generation = ++_sessionGeneration;
    _transcript = ChatTranscript();
    _livePermissionPreset = null;
    _permissionPresetSeq = -1;
    _activeModelSelection = null;
    _sandboxUnavailable = false;
    _planModeActive = false;
    _sessionUsage = DevelopmentSessionUsage.empty;
    _usageProjectionValues = const {};
    _usageKeySeq.clear();
    _hostCommands = const [];
    _sessionSkills = const [];
    _slashCommands = appDevelopmentSlashCommands();
    _sessionSequence = -1;
    _sandboxNoticeAfterSequence = -1;
    _awaitingRestoredModel = restoreSelection;
    _sessionReady = Completer<void>();
    _sessionEvents = client
        .watch(sessionId)
        .listen(_onSessionEvent, onError: _onSessionError);
    _notify();
    final ready = _sessionReady;
    var snapshotArrived = false;
    if (ready != null) {
      try {
        await ready.future.timeout(sessionSnapshotTimeout);
        snapshotArrived = true;
      } catch (_) {
        // 快照迟迟不到时不能永久锁死模型同步：解除门闩，随后用
        // `_settings.modelProfileId` 作为回退目标同步；后续事件仍会补齐内容。
        if (generation == _sessionGeneration &&
            identical(client, _client) &&
            !_disposed) {
          _awaitingRestoredModel = false;
          _modelsDirty = true;
        }
      }
    }
    if (generation != _sessionGeneration ||
        !identical(client, _client) ||
        _disposed) {
      return;
    }
    if (_sessionNeedsResubscribe) {
      // 初始订阅在拿到快照前就报错：错误已由 `_onSessionError` 记录，
      // 这里不再同步模型，等待用户重新打开会话。
      _notify();
      return;
    }
    final workspace = workspaceForSession(currentSession ?? _emptySession);
    if (workspace != null) _preferredWorkspace = workspace;
    _settings = _settings.copyWith(lastSessionId: sessionId);
    unawaited(_saveSettingsQuiet());
    if (resubscribe && snapshotArrived) _error = null;
    await _syncModels();
    if (generation != _sessionGeneration || _disposed) return;
    unawaited(_refreshSessionCommandsAndSkills(client, sessionId, generation));
    unawaited(_seedSessionUsage(client, sessionId, generation));
    // 技能跟随会话目录；工作台已经打开过时按新会话重新读取。
    if (reloadWorkbench) unawaited(loadWorkbench());
    _notify();
  }

  static final _emptySession = SessionSummary(
    sessionId: '',
    updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
    running: false,
    blank: true,
    agentAvailable: false,
  );

  void _onSessionEvent(DshEvent event) {
    if (event is HostReadyEvent) {
      final client = _client;
      final sessionId = _currentSessionId;
      if (client != null && sessionId != null) {
        unawaited(
          _refreshSessionCommandsAndSkills(client, sessionId, _sessionGeneration),
        );
      }
    }
    if (event case UnknownEvent(:final type, :final data)) {
      if (type == 'plan/mode') {
        _planModeActive = data['active'] == true;
      } else if (type == 'commands/change' || type == 'agent-preset/selected') {
        final client = _client;
        final sessionId = _currentSessionId;
        if (client != null && sessionId != null) {
          unawaited(
            _refreshSessionCommandsAndSkills(
              client,
              sessionId,
              _sessionGeneration,
            ),
          );
        }
      }
    }
    if (event is PermissionPresetChangedEvent &&
        event.preset.isNotEmpty &&
        event.seq > _permissionPresetSeq) {
      _permissionPresetSeq = event.seq;
      _livePermissionPreset = event.preset;
    }
    if (!_transcript.apply(event)) return;
    if (event case ConnectionStateEvent(:final state)) {
      final wasReconnecting = _sessionReconnecting;
      _sessionReconnecting = state == DshConnectionState.reconnecting;
      if (wasReconnecting && state == DshConnectionState.connected) {
        _error = null;
      }
    }
    _observeSandboxFailure(event);
    if (event is SessionSnapshotEvent) {
      _sessionReconnecting = false;
      _livePermissionPreset = null;
      _permissionPresetSeq = _sessionSequence;
      final planValue = _transcript.projections.values['plan'];
      _planModeActive = planValue is Map && planValue['active'] == true;
      if (!_hasUsageControlCut && _usageProjectionValues.isEmpty) {
        _sessionUsage = DevelopmentSessionUsage.fromProjections(
          _transcript.projections.values,
        );
      }
      if (_awaitingRestoredModel) {
        _activeModelSelection = _transcript.projections.nextModel;
        _awaitingRestoredModel = false;
        if (!_openingSession && !_connecting) unawaited(_syncModels());
      }
      if (_sessionReady case final ready? when !ready.isCompleted) {
        ready.complete();
      }
    }
    if (_currentSessionId != null) {
      _settings = _settings.copyWith(lastSessionId: _currentSessionId);
    }
    _scheduleRefreshSessions();
    _notify();
  }

  /// DSH 在 PRoot 里可能报告沙箱后端不可用；标记后由聊天页给出权限操作入口。
  void _observeSandboxFailure(DshEvent event) {
    if (event case SessionSnapshotEvent(:final cursor)) {
      _sessionSequence = cursor;
      _sandboxNoticeAfterSequence = cursor;
      _sandboxUnavailable = false;
      return;
    }
    if (event is! SessionLogEvent) return;
    if (event.seq > _sessionSequence) _sessionSequence = event.seq;
    if (event is ToolResultEvent &&
        event.seq > _sandboxNoticeAfterSequence &&
        _isSandboxFailure(event.message.text)) {
      _sandboxUnavailable = true;
    }
  }

  void _onSessionError(Object error) {
    final detail = describeError(error);
    // 关闭失效订阅但保留 transcript 供界面展示；标记需要重订阅，
    // 让用户再次点击同一会话时可以重建事件流。
    unawaited(_sessionEvents?.cancel());
    _sessionEvents = null;
    _sessionNeedsResubscribe = _currentSessionId != null;
    _awaitingRestoredModel = false;
    // 正在等待首帧快照的 openSession 不再空等超时；是否恢复由重开流程决定。
    if (_sessionReady case final ready? when !ready.isCompleted) {
      ready.complete();
    }
    _error = '开发会话连接已断开（$detail），请重新打开会话或重启开发环境。';
    _notify();
    if (_sessionNeedsResubscribe && !_sessionReconnecting) {
      unawaited(_autoReconnect());
    }
  }

  /// 会话事件流断开后按退避重订阅当前会话，最多重试 `_reconnectBackoff.length` 次。
  ///
  /// 任一次重订阅拿到快照或连接恢复后立即退出；切换会话或断开连接时自动中止，
  /// 全部失败则清除重连状态并保留 `_error` 供用户手动重试。
  Future<void> _autoReconnect() async {
    final sessionId = _currentSessionId;
    final connectionGeneration = _connectionGeneration;
    if (_sessionReconnecting ||
        _disposed ||
        sessionId == null ||
        _client == null ||
        !_wantsConnection) {
      return;
    }
    _sessionReconnecting = true;
    _notify();
    for (final delay in _reconnectBackoff) {
      await Future<void>.delayed(delay);
      if (_disposed ||
          _client == null ||
          !_wantsConnection ||
          _connectionGeneration != connectionGeneration ||
          _currentSessionId != sessionId) {
        _sessionReconnecting = false;
        _notify();
        return;
      }
      if (!_sessionReconnecting) return;
      try {
        await openSession(sessionId, resubscribe: true);
      } catch (_) {
        // 单次失败交由下一轮退避继续；最终错误由订阅流程保留。
      }
      if (_disposed ||
          _connectionGeneration != connectionGeneration ||
          _currentSessionId != sessionId) {
        _sessionReconnecting = false;
        _notify();
        return;
      }
      if (!_sessionReconnecting) return;
      if (!_sessionNeedsResubscribe) {
        _sessionReconnecting = false;
        _notify();
        return;
      }
    }
    _sessionReconnecting = false;
    _notify();
  }

  Future<void> startNewSession() async {
    final client = _client;
    if (client == null) {
      await activate(config: _modelConfig);
      return;
    }
    final current = currentSession;
    if (current != null && current.blank) {
      _notify();
      return;
    }
    if (!canChangeModel) return;
    _openingSession = true;
    _notify();
    try {
      await _createDefaultSession();
    } finally {
      _openingSession = false;
      _notify();
    }
  }

  /// 通过 DSH `session/rename` 固定会话标题；自动标题不再覆盖。
  Future<void> renameSession(String sessionId, String title) async {
    final client = _client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    final value = title.trim();
    if (value.isEmpty) return;
    await client.renameSession(sessionId, value);
    await refreshSessions();
    _notify();
  }

  Future<void> send(
    String text, {
    List<DevelopmentPendingAttachment> attachments = const [],
  }) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) {
      throw StateError('本地开发环境尚未连接');
    }
    final value = text.trim();
    if (value.isEmpty && attachments.isEmpty) return;
    if (_changingModel || _openingSession) throw StateError('开发会话正在切换，请稍后发送');
    if (_sending || _transcript.running) return;
    final generation = ++_sendGeneration;
    _sending = true;
    _error = null;
    _notify();
    try {
      final ready = await _syncModels();
      if (!ready) {
        throw StateError(_modelWarning ?? '开发环境没有可用的模型');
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
          if (receipt.receiptId.isNotEmpty) {
            receiptIds.add(receipt.receiptId);
          }
        }
      }
      if (generation != _sendGeneration ||
          !identical(client, _client) ||
          sessionId != _currentSessionId) {
        throw StateError('开发会话已切换，请重新发送这条消息');
      }
      await client.prompt(
        sessionId,
        value,
        images: images,
        fileReceiptIds: receiptIds,
      );
      _scheduleRefreshSessions();
    } catch (error) {
      if (generation == _sendGeneration) {
        _error = describeError(error);
        _notify();
      }
      rethrow;
    } finally {
      if (generation == _sendGeneration) {
        _sending = false;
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
    _sessionControlEvents?.cancel();
    _hasUsageControlCut = false;
    try {
      _sessionControlEvents = client.watchSessionControl().listen(
        (update) => _onSessionControlUpdate(update, client),
        onError: (Object _) {},
      );
    } catch (_) {
      // 不支持多路复用订阅的测试桩通道忽略控制流。
    }
  }

  Future<void> _seedSessionUsage(
    DshClient client,
    String sessionId,
    int generation,
  ) async {
    final ticket = ++_usageSeedTicket;
    final readyGeneration = client.mux.lastReadyGenerationNumber;
    try {
      final projections = await client.projections(sessionId);
      if (_disposed ||
          !identical(client, _client) ||
          generation != _sessionGeneration ||
          sessionId != _currentSessionId ||
          ticket != _usageSeedTicket ||
          client.mux.lastReadyGenerationNumber != readyGeneration ||
          projections == null) {
        return;
      }
      _mergeUsageProjections(projections);
    } catch (_) {
      // 投影读取失败静默忽略，等待控制流补充。
    }
  }

  void _onSessionControlUpdate(SessionControlUpdate update, DshClient client) {
    final sessionId = _currentSessionId;
    if (_disposed || !identical(client, _client) || sessionId == null) return;
    switch (update) {
      case SessionControlBaseline(:final projections):
        if (_hasUsageControlCut) ++_usageSeedTicket;
        _hasUsageControlCut = true;
        final mine = projections[sessionId];
        if (mine != null) {
          _replaceUsageProjections(mine);
        } else {
          _usageKeySeq.clear();
          unawaited(_seedSessionUsage(client, sessionId, _sessionGeneration));
        }
      case SessionControlProjection(
        sessionId: final id,
        :final key,
        :final value,
        :final seq,
      ) when id == sessionId && _usageKeys.contains(key):
        if (seq <= (_usageKeySeq[key] ?? -1)) return;
        _usageKeySeq[key] = seq;
        _usageProjectionValues = {..._usageProjectionValues, key: value};
        _sessionUsage = DevelopmentSessionUsage.fromProjections(
          _usageProjectionValues,
        );
        _notify();
      case SessionControlProjection(
        sessionId: final id,
        :final key,
        :final value,
        :final seq,
      ) when id == sessionId && key == 'permissions':
        final current = value is Map ? value['currentValue'] : null;
        if (current is! String || current.isEmpty) return;
        if (seq <= _permissionPresetSeq) return;
        _permissionPresetSeq = seq;
        _livePermissionPreset = current;
        _notify();
      default:
        break;
    }
  }

  void _replaceUsageProjections(SessionProjections projections) {
    for (final key in _usageKeys) {
      _usageKeySeq[key] = projections.asOfSeq;
    }
    _usageProjectionValues = {
      for (final key in _usageKeys)
        if (projections.values.containsKey(key)) key: projections.values[key],
    };
    _sessionUsage = DevelopmentSessionUsage.fromProjections(
      _usageProjectionValues,
    );
    _notify();
  }

  void _mergeUsageProjections(SessionProjections projections) {
    var next = Map<String, Object?>.of(_usageProjectionValues);
    var changed = false;
    for (final key in _usageKeys) {
      final seen = _usageKeySeq[key] ?? -1;
      if (projections.asOfSeq < seen) continue;
      _usageKeySeq[key] = projections.asOfSeq;
      if (projections.values.containsKey(key)) {
        next[key] = projections.values[key];
      } else {
        next.remove(key);
      }
      changed = true;
    }
    if (!changed) return;
    _usageProjectionValues = next;
    _sessionUsage = DevelopmentSessionUsage.fromProjections(next);
    _notify();
  }

  Future<void> _refreshSessionCommandsAndSkills(
    DshClient client,
    String sessionId,
    int sessionGeneration,
  ) async {
    final generation = ++_commandsGeneration;
    List<DevelopmentSlashCommand> hostCommands = _hostCommands;
    List<SkillInfo> skills = _sessionSkills;
    await Future.wait([
      () async {
        try {
          final raw = await client.rpc.call('commands/list', {
            'agentId': sessionId,
          });
          hostCommands = parseDevelopmentCommandList(raw);
        } catch (_) {
          // 端点不可用时保留应用内置指令。
        }
      }(),
      () async {
        try {
          if (client.supportsEndpoint('skills/list')) {
            skills = await client.listSkills(sessionId);
          }
        } catch (_) {
          // 技能读取失败时不影响指令列表。
        }
      }(),
    ]);
    if (_disposed ||
        !identical(client, _client) ||
        generation != _commandsGeneration ||
        sessionGeneration != _sessionGeneration ||
        sessionId != _currentSessionId) {
      return;
    }
    _hostCommands = hostCommands;
    _sessionSkills = skills;
    _slashCommands = mergeDevelopmentSlashCommands(
      hostCommands,
      skills: skills,
    );
    _notify();
  }

  /// 执行 DSH `/` 指令（例如 `/compact`、`/plan`、`/goal ...`、`/feedback ...`）。
  Future<CommandResult> executeSlashCommand(String line) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) {
      throw StateError('本地开发环境尚未连接');
    }
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('指令不能为空');
    }
    if (_runningCommand) {
      throw StateError('上一条指令仍在执行，请稍候');
    }
    _runningCommand = true;
    _error = null;
    _notify();
    try {
      final result = await client.executeCommand(sessionId, trimmed);
      if (trimmed == '/plan' || trimmed.startsWith('/plan ')) {
        if (trimmed == '/plan off') {
          _planModeActive = false;
        } else if (result.success) {
          _planModeActive = true;
        }
      }
      _scheduleRefreshSessions();
      return result;
    } catch (error) {
      _error = describeError(error);
      rethrow;
    } finally {
      _runningCommand = false;
      _notify();
    }
  }

  Future<void> togglePlanMode() async {
    await executeSlashCommand(_planModeActive ? '/plan off' : '/plan');
  }

  /// `@` 引用：检索工作区文件与目录。
  Future<List<FileReferenceCandidate>> searchFileReferences(String query) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null ||
        sessionId == null ||
        !client.supportsEndpoint('fileReferences/list')) {
      return const [];
    }
    return client.fileReferences(sessionId, query);
  }

  /// `@` 引用：检索历史会话与子代理。
  Future<List<SessionReferenceCandidate>> searchSessionReferences(
    String query,
  ) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null ||
        sessionId == null ||
        !client.supportsEndpoint('sessionReferenceResolver/candidates')) {
      return const [];
    }
    return client.sessionReferences(sessionId, query);
  }

  /// 目标管理（创建/编辑/暂停/继续/完成/清除）。
  Future<void> createGoal(String objective, {int? maxGoalRounds}) =>
      _runGoalAction((client, sessionId) async {
        await client.createGoal(
          sessionId,
          objective,
          maxGoalRounds: maxGoalRounds,
        );
      });

  Future<void> editGoal(String objective, {int? maxGoalRounds}) =>
      _runGoalAction((client, sessionId) async {
        final goal = _transcript.goal?.goal;
        if (goal == null) throw StateError('当前会话还没有设定目标');
        await client.editGoal(
          sessionId,
          goal.ref,
          objective: objective,
          maxGoalRounds: maxGoalRounds,
        );
      });

  Future<void> pauseGoal() => _runGoalAction((client, sessionId) async {
    final goal = _transcript.goal?.goal;
    if (goal == null) throw StateError('当前会话还没有设定目标');
    await client.pauseGoal(sessionId, goal.ref);
  });

  Future<void> resumeGoal() => _runGoalAction((client, sessionId) async {
    final goal = _transcript.goal?.goal;
    if (goal == null) throw StateError('当前会话还没有设定目标');
    await client.resumeGoal(sessionId, goal.ref);
  });

  Future<void> completeGoal() => _runGoalAction((client, sessionId) async {
    final goal = _transcript.goal?.goal;
    if (goal == null) throw StateError('当前会话还没有设定目标');
    await client.completeGoal(sessionId, goal.ref);
  });

  Future<void> clearGoal() => _runGoalAction((client, sessionId) async {
    final goal = _transcript.goal?.goal;
    if (goal == null) throw StateError('当前会话还没有设定目标');
    await client.clearGoal(sessionId, goal.ref);
  });

  Future<void> _runGoalAction(
    Future<void> Function(DshClient client, String sessionId) action,
  ) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) {
      throw StateError('本地开发环境尚未连接');
    }
    if (_updatingGoal) return;
    _updatingGoal = true;
    _error = null;
    _notify();
    try {
      await action(client, sessionId);
    } catch (error) {
      _error = describeError(error);
      rethrow;
    } finally {
      _updatingGoal = false;
      _notify();
    }
  }

  /// 导出当前开发会话完整 ZIP 日志。
  Future<({Uint8List bytes, String fileName})> exportCurrentSessionLog() async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) {
      throw StateError('本地开发环境尚未连接');
    }
    final bytes = await client.exportSessionLog(sessionId);
    return (bytes: bytes, fileName: sessionLogZipName(sessionId));
  }

  Future<void> stop() async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) return;
    try {
      await client.cancel(sessionId);
    } catch (error) {
      _error = describeError(error);
      _notify();
    }
  }

  Future<void> answerApproval(
    ApprovalRequest request,
    ApprovalDecision decision,
  ) async {
    final client = _client;
    if (client == null || _answeringApprovals.contains(request.eventId)) {
      return;
    }
    _answeringApprovals.add(request.eventId);
    _notify();
    try {
      await client.respondApproval(request, decision);
    } catch (error) {
      _error = describeError(error);
      _notify();
    } finally {
      _answeringApprovals.remove(request.eventId);
      _notify();
    }
  }

  /// 回传用户对 `user-questions/request` 的应答，以 `eventId` 幂等去重。
  Future<void> answerQuestion(
    UserQuestionRequest request,
    List<QuestionAnswer> answers,
  ) => _respondQuestion(
    request,
    (client) => client.answerQuestion(request, answers),
  );

  /// 拒绝一次用户提问，去重与失败处理同 [answerQuestion]。
  Future<void> rejectQuestion(UserQuestionRequest request) =>
      _respondQuestion(request, (client) => client.rejectQuestion(request));

  Future<void> _respondQuestion(
    UserQuestionRequest request,
    Future<void> Function(DshClient client) action,
  ) async {
    final client = _client;
    if (client == null || _answeringQuestions.contains(request.eventId)) {
      return;
    }
    _answeringQuestions.add(request.eventId);
    _notify();
    try {
      await action(client);
    } catch (error) {
      _error = describeError(error);
      _notify();
    } finally {
      _answeringQuestions.remove(request.eventId);
      _notify();
    }
  }

  /// 以“插话”方式发送：并入运行中轮次的下一步。
  Future<void> sendSteer(String text) => _sendWithMode(text, PromptMode.steer);

  /// 以“排队”方式发送：进入下一轮发送队列。
  Future<void> sendQueued(String text) => _sendWithMode(text, PromptMode.queue);

  Future<void> _sendWithMode(String text, PromptMode mode) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) {
      throw StateError('本地开发环境尚未连接');
    }
    final value = text.trim();
    if (value.isEmpty) return;
    if (_changingModel || _openingSession) {
      throw StateError('开发会话正在切换，请稍后发送');
    }
    final connectionGeneration = _connectionGeneration;
    final sessionGeneration = _sessionGeneration;
    _error = null;
    _notify();
    try {
      final ready = await _syncModels();
      if (!ready) {
        throw StateError(_modelWarning ?? '开发环境没有可用的模型');
      }
      if (_disposed ||
          !identical(client, _client) ||
          connectionGeneration != _connectionGeneration ||
          sessionGeneration != _sessionGeneration ||
          sessionId != _currentSessionId) {
        throw StateError('开发会话已切换，请重新发送这条消息');
      }
      await client.prompt(sessionId, value, mode: mode);
      _scheduleRefreshSessions();
    } catch (error) {
      if (!_disposed &&
          connectionGeneration == _connectionGeneration &&
          sessionGeneration == _sessionGeneration) {
        _error = describeError(error);
        _notify();
      }
      rethrow;
    }
  }

  /// 把某个排队项立即插队（并入运行中轮次）。
  Future<void> steerQueuedPrompt(QueuedPrompt prompt) =>
      _updateQueue(prompt, steer: true);

  /// 撤回某个排队项。
  Future<void> withdrawQueuedPrompt(QueuedPrompt prompt) =>
      _updateQueue(prompt, steer: false, remove: true);

  Future<void> _updateQueue(
    QueuedPrompt prompt, {
    required bool steer,
    bool remove = false,
  }) async {
    final client = _client;
    final sessionId = _currentSessionId;
    if (client == null || sessionId == null) return;
    try {
      await client.updateQueue(
        sessionId,
        prompt.id,
        steer: steer,
        remove: remove,
      );
    } catch (error) {
      _error = describeError(error);
      _notify();
    }
  }

  Future<void> setPermissionPreset(String preset) async {
    final value = preset.trim();
    if (value.isEmpty) return;
    _settings = _settings.copyWith(permissionPreset: value);
    _livePermissionPreset = value;
    _sandboxUnavailable = false;
    _sandboxNoticeAfterSequence = _sessionSequence;
    unawaited(_saveSettingsQuiet());
    final client = _client;
    final sessionId = _currentSessionId;
    if (client != null && sessionId != null) {
      try {
        final result = await client.setPermissionPreset(sessionId, value);
        if (!result.success) {
          // DSH 拒绝时撤回乐观回显，避免界面显示一个并未生效的预设。
          _livePermissionPreset = null;
          final detail = result.text?.trim();
          _error = detail == null || detail.isEmpty
              ? 'DSH 未接受权限预设「$value」，当前仍使用原预设。'
              : 'DSH 未接受权限预设「$value」：$detail';
        }
      } catch (error) {
        _livePermissionPreset = null;
        _error = describeError(error);
      }
    }
    _notify();
  }

  /// 开关「自动同步助手模型到 DSH」。
  /// 关闭后停止写入 `mb-*` provider/凭据，由 DSH 自身独立管理模型与 Key；
  /// 重新开启且已连接时立即触发一次模型同步。
  Future<void> setSyncModelsToDsh(bool enabled) async {
    if (_disposed || _settings.syncModelsToDsh == enabled) return;
    _settings = _settings.copyWith(syncModelsToDsh: enabled);
    if (!enabled) {
      _modelWarning = null;
      _modelsDirty = false;
    } else {
      _modelsDirty = true;
      _providersSynced = false;
    }
    _notify();
    await _saveSettingsQuiet();
    if (enabled && _client != null && !_disposed) {
      await _syncModels();
    }
  }

  /// 切换开发模式展示视图（精简原生视图 / 完整 DSH 官方界面）并记住本机偏好。
  Future<void> setViewMode(DevelopmentViewMode mode) async {
    if (_disposed || _settings.viewMode == mode) return;
    _settings = _settings.copyWith(viewMode: mode);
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
    if (!_settings.syncModelsToDsh) {
      throw StateError('已关闭自动同步模型到 DSH，请在完整 DSH 界面中切换模型，或在开发模式设置中开启同步');
    }
    if (!canChangeModel) throw StateError('请等待开发会话空闲后再切换模型或思考档位');
    final model = _modelConfig?.modelOfProfile(profileId);
    if (model == null) throw StateError('模型不在当前共享配置中');
    _changingModel = true;
    _notify();
    try {
      final ready = await _performSyncModels(requested: model, effort: effort);
      if (!ready) throw StateError(_modelWarning ?? '开发会话模型切换失败');
      final selectedEffort = _activeModelSelection?.reasoningEffort;
      try {
        await _enqueueSettingsWrite(() async {
          await _settingsStore.save(
            _settings.withModel(profileId, selectedEffort),
          );
          _settings = _settings.withModel(profileId, selectedEffort);
        });
      } catch (_) {
        throw StateError('当前开发会话已切换，但新会话默认选择保存失败，请重试');
      }
    } finally {
      _changingModel = false;
      _notify();
    }
  }

  Future<void> selectPreferredWorkspace(Workspace workspace) async {
    _preferredWorkspace = workspace;
    _notify();
  }

  Future<Workspace> createWorkspace(String path) async {
    final client = _client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    final created = await client.createWorkspace(path);
    _upsertWorkspace(created.workspace);
    _preferredWorkspace = created.workspace;
    _notify();
    return created.workspace;
  }

  Future<DirectoryLevel> browseDirectory(String? path) async {
    final client = _client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    return client.browseDirectory(path);
  }

  Future<String> createDirectory(String parent, String name) async {
    final client = _client;
    if (client == null) throw StateError('本地开发环境尚未连接');
    return client.createDirectory(parent, name);
  }

  Future<void> disconnect({bool stopRuntime = true}) async {
    _invalidateConnectionOperations();
    await _closeClientOnly();
    if (stopRuntime) {
      var stopped = false;
      try {
        await _runtime.stop();
        stopped = true;
      } catch (_) {
        // 原生进程可能已经退出；下面用真实状态确认，不能凭异常推断。
      }
      await _refreshStatusQuiet();
      // 只有 stop 成功或状态确认未运行时才清标记，否则保留给 dispose
      // 再尝试一次，避免孤儿进程失去清理入口。
      if (stopped || !_runtimeStatus.running) {
        _runtimeStartedByController = false;
        _launchUrl = null;
      }
    } else {
      await _refreshStatusQuiet();
    }
    _notify();
  }

  void _invalidateConnectionOperations() {
    _wantsConnection = false;
    _activationGeneration++;
    _connectionGeneration++;
    _sessionGeneration++;
    _sendGeneration++;
    _activating = false;
    _starting = false;
    _connecting = false;
    _sending = false;
  }

  /// 应用前后台切换：后台保留本机进程，回到前台按需恢复连接。
  ///
  /// 这里不主动启动从未使用过的环境；只有用户此前激活过开发模式时才恢复。
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) unawaited(_recoverAfterResume());
  }

  Future<void> _recoverAfterResume() async {
    if (!supported || _disposed || !_wantsConnection) return;
    if (_starting ||
        _connecting ||
        _activating ||
        _changingModel ||
        _openingSession) {
      return;
    }
    try {
      final status = await _runtime.status(backend: _settings.backend);
      if (_disposed || !_foreground) return;
      _runtimeStatus = status;
      _statusLoaded = true;
      if (!status.installed) {
        _notify();
        return;
      }
      final hadClient = _client != null;
      if (!status.running) {
        _launchUrl = null;
        if (hadClient) await _closeClientOnly();
        await _connect();
      } else {
        if (status.launchUrl != null && status.launchUrl!.trim().isNotEmpty) {
          _launchUrl = status.launchUrl;
        }
        if (!hadClient) {
          await _connect();
        } else if (_modelsDirty) {
          await _syncModels();
        }
      }
    } catch (error) {
      _error = describeError(error);
      _notify();
    }
  }

  Future<void> restart() async {
    await disconnect(stopRuntime: true);
    await activate(config: _modelConfig);
  }

  Future<void> _closeClientOnly() async {
    _refreshDebounce?.cancel();
    _refreshDebounce = null;
    await _sessionEvents?.cancel();
    _sessionEvents = null;
    await _workspaceEvents?.cancel();
    _workspaceEvents = null;
    await _sessionControlEvents?.cancel();
    _sessionControlEvents = null;
    _workspaceReady = null;
    if (_sessionReady case final ready? when !ready.isCompleted) {
      ready.complete();
    }
    _sessionReady = null;
    _sessionReconnecting = false;
    _answeringQuestions.clear();
    _awaitingRestoredModel = false;
    _workspaceBaselineReady = false;
    final client = _client;
    _client = null;
    _workbenchLoader = null;
    _invalidateWorkbench();
    _lastResolvedKeys.clear();
    _featureSupport = const DevelopmentFeatureSupport();
    _runtimePlatform = '';
    _runtimeArch = '';
    _runtimeNodeVersion = '';
    _currentSessionId = null;
    _modelSyncGeneration++;
    _transcript = ChatTranscript();
    _livePermissionPreset = null;
    _permissionPresetSeq = -1;
    _activeModelSelection = null;
    _hostModels = null;
    _hostCommands = const [];
    _sessionSkills = const [];
    _slashCommands = appDevelopmentSlashCommands();
    _planModeActive = false;
    _runningCommand = false;
    _sessionUsage = DevelopmentSessionUsage.empty;
    _usageProjectionValues = const {};
    _usageKeySeq.clear();
    _hasUsageControlCut = false;
    _modelsDirty = true;
    _providersSynced = false;
    if (client != null) {
      try {
        await client.close();
      } catch (_) {
        // 关闭失败不掩盖原错误。
      }
    }
  }

  Future<void> _refreshStatusQuiet() async {
    if (!supported) return;
    try {
      _runtimeStatus = await _runtime.status(backend: _settings.backend);
      if (!_runtimeStatus.running) {
        _launchUrl = null;
      } else if (_runtimeStatus.launchUrl != null &&
          _runtimeStatus.launchUrl!.trim().isNotEmpty) {
        _launchUrl = _runtimeStatus.launchUrl;
      }
      _statusLoaded = true;
    } catch (_) {
      // 保留上次已知状态。
    }
    _notify();
  }

  int _settingsSaveGeneration = 0;

  Future<void> _enqueueSettingsWrite(Future<void> Function() write) {
    final result = _settingsWrites.then((_) => write());
    _settingsWrites = result.catchError((Object _) {});
    return result;
  }

  Future<void> _saveSettingsQuiet() async {
    final generation = ++_settingsSaveGeneration;
    try {
      await _enqueueSettingsWrite(() async {
        // 连续快速点击时跳过已经被后续操作覆盖的旧快照，只写入最新设置。
        if (_disposed || generation != _settingsSaveGeneration) return;
        await _settingsStore.save(_settings);
      });
    } catch (_) {
      // 偏好保存失败不影响当前会话，下一次保存会重试。
    }
  }

  String describeError(Object error) {
    if (error is MissingPluginException) {
      return '当前构建没有接入本机开发环境，请使用 Android 或 Windows 安装包。';
    }
    if (error is PlatformException) {
      if (error.code == 'runtime_install_cancelled') return '安装已取消，可以重新开始。';
      switch (error.code) {
        case 'windows_node_missing':
          return '未检测到 Node.js 或 npm，请先安装 Node.js 20+ 后重试。';
        case 'windows_dsh_missing':
          return '本机尚未安装 @deepseek-ai/dsh，请先点击安装。';
        case 'windows_install_failed':
          return _sanitize(error.message ?? '安装 @deepseek-ai/dsh 失败，请重试。');
        case 'windows_start_failed':
          return _sanitize(error.message ?? '本机 DSH 启动失败，请重试。');
        case 'windows_update_check_failed':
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
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _activationGeneration++;
    _sendGeneration++;
    ++_connectionGeneration;
    ++_sessionGeneration;
    _activating = false;
    _starting = false;
    _connecting = false;
    _sending = false;
    _refreshDebounce?.cancel();
    unawaited(_progressEvents?.cancel());
    unawaited(_sessionEvents?.cancel());
    unawaited(_workspaceEvents?.cancel());
    unawaited(_sessionControlEvents?.cancel());
    _workbenchLoader = null;
    _workbenchGeneration++;
    _workbench = null;
    _workbenchLoading = false;
    _workbenchBusy.clear();
    final client = _client;
    _client = null;
    final cancelInstall = _installing || _cancelling;
    final stopRuntime = _runtimeStartedByController || client != null;
    unawaited(
      _releaseResources(
        client: client,
        cancelInstall: cancelInstall,
        stopRuntime: stopRuntime,
      ),
    );
    super.dispose();
  }

  /// 释放原生资源：安装中先取消并等待（最多 5 秒），再关闭客户端与运行时。
  Future<void> _releaseResources({
    required DshClient? client,
    required bool cancelInstall,
    required bool stopRuntime,
  }) async {
    if (cancelInstall) {
      try {
        await _runtime.cancelInstall().timeout(const Duration(seconds: 5));
      } catch (_) {
        // 安装可能已完成或原生层不可用；继续释放其余资源。
      }
    }
    if (client != null) {
      try {
        await client.close();
      } catch (_) {
        // 关闭失败不应阻止停止运行时。
      }
    }
    if (stopRuntime) await _stopRuntimeQuietly();
  }

  /// 带超时停止运行时；只有确认停止成功才丢弃“由控制器启动”标记。
  Future<void> _stopRuntimeQuietly() async {
    try {
      await _runtime.stop().timeout(const Duration(seconds: 3));
      _runtimeStartedByController = false;
    } catch (_) {
      // 保留标记，等待系统回收或用户下一次显式停止。
    }
  }
}
