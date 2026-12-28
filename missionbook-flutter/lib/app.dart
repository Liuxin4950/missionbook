import 'application/assistant/fixed_schedule_import.dart';
import 'application/assistant/missionbook_bridge.dart';
import 'application/assistant/bridge_business.dart';
import 'data/assistant/device_state_planning_goal_store.dart';
import 'data/assistant/device_state_planning_schedule_store.dart';
import 'data/assistant/local_html_preview_server.dart';
import 'data/assistant/missionbook_endpoint.dart';
import 'application/attachments/attachment_coordinator.dart';
import 'application/missions/mission_schedulers.dart';
import 'application/lifecycle/close_resources.dart';
import 'application/errors/user_error_message.dart';
import 'data/repositories/drift_memory_repository.dart';
import 'domain/repositories/repositories.dart';
import 'application/usage/app_usage_service.dart';
import 'data/usage/app_usage_platform.dart';
import 'application/records/record_service.dart';
import 'application/analysis/analysis_service.dart';
import 'application/web/web_service.dart';
import 'data/repositories/drift_record_repository.dart';
import 'data/analysis/drift_analysis_store.dart';
import 'data/memory/drift_memory_settings_store.dart';
import 'data/analysis/analysis_preferences_store.dart';
import 'data/assistant/drift_unified_reader.dart';
import 'data/web/web_settings_store.dart';
import 'data/web/public_http_client.dart';
import 'presentation/records/shared/record_shared.dart';
import 'application/settings/appearance_settings.dart';
import 'application/settings/device_capability_service.dart';
import 'application/settings/device_settings_ports.dart';
import 'data/settings/local_settings_stores.dart';
import 'application/platform/platform_ports.dart';
import 'data/assistant/assistant_attachment_picker.dart';
import 'data/assistant/planning_library_stub.dart'
    if (dart.library.io) 'data/assistant/planning_library_native.dart';
import 'data/platform/desktop_input_channel.dart';
import 'data/platform/file_export.dart';
import 'data/platform/file_picker.dart';
import 'application/assistant/planning_development.dart';
import 'data/assistant/planning_workspace_platform.dart';
import 'data/backup/backup_file_picker.dart';
import 'data/speech/speech_model_store.dart';
import 'data/settings/today_widget_appearance.dart';
import 'data/settings/usage_widget_appearance.dart';
import 'presentation/motion/app_motion_widgets.dart';
import 'presentation/theme/app_settings_scopes.dart';
import 'core/layout/ui_scale_scope.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'data/notifications/android_widget_bridges.dart';
import 'data/notifications/today_widget_bridge.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'application/missions/mission_service.dart';
import 'application/assistant/proactive_orchestrator.dart';
import 'application/assistant/proactive_planner.dart';
import 'application/assistant/user_planning_profile.dart';
import 'application/memory/memory_context.dart';
import 'data/assistant/drift_proactive_inbox_store.dart';
import 'data/local/assistant_device_state.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_tokens.dart';
import 'core/theme/colors.dart';
import 'data/local/app_database.dart';
import 'data/repositories/drift_mission_repository.dart';
import 'presentation/shell/app_shell.dart';
import 'application/assistant/assistant_controller.dart';
import 'application/assistant/assistant_chat_read_aloud.dart';
import 'application/assistant/assistant_tts_engine.dart';
import 'application/assistant/assistant_pending_adapters.dart';
import 'application/assistant/development_mode_controller.dart';
import 'application/assistant/development_pending_adapters.dart';
import 'application/assistant/pending_request_service.dart';
import 'domain/entities/pending_request.dart';
import 'application/assistant/assistant_speech.dart';
import 'application/assistant/assistant_voice_call.dart';
import 'application/assistant/assistant_supervision.dart';
import 'data/assistant/assistant_settings_store.dart';
import 'data/assistant/drift_session_store.dart';
import 'data/assistant/assistant_workspace_bridge.dart';
import 'data/assistant/configured_assistant_speech.dart';
import 'data/assistant/android_voice_call_audio.dart';
import 'data/assistant/assistant_call_transcriber.dart';
import 'data/assistant/development_runtime_platform.dart';
import 'presentation/assistant/entry/assistant_scope.dart';
import 'application/attachments/attachment_file_service.dart';
import 'data/attachments/attachment_platform.dart' as attachment_platform;
import 'application/goals/goal_service.dart';
import 'application/goals/goal_package_import_service.dart';
import 'data/goal_import/goal_import_database.dart';
import 'data/repositories/drift_goal_package_repository.dart';
import 'data/repositories/drift_goal_repository.dart';
import 'data/goal_import/goal_file_picker.dart' as goal_file_platform;
import 'application/backup/backup_service.dart';
import 'application/backup/backup_models.dart' hide AssistantScope;
import 'application/cloud/cloud_account_controller.dart';
import 'application/cloud/data_management.dart';
import 'application/cloud/model_config_sync_service.dart';
import 'application/cloud/snapshot_sync_ports.dart';
import 'application/cloud/snapshot_sync_service.dart';
import 'application/cloud/sync_apply_queue.dart';
import 'data/backup/development_backup.dart';
import 'application/cloud/release_check.dart';
import 'data/cloud/drift_snapshot_sync_store.dart';
import 'data/cloud/missionbook_api.dart';
import 'data/cloud/sync_aggregate_catalog.dart';
import 'data/cloud/sync_snapshot_storage.dart';
import 'data/cloud/release_store_stub.dart'
    if (dart.library.io) 'data/cloud/release_store_native.dart';
import 'data/cloud/secure_cloud_session_store.dart';
import 'data/cloud/secure_model_config_sync_store.dart';
import 'data/backup/database_backup_service.dart';
import 'data/backup/database_backup_restorer.dart';
import 'data/backup/local_resources.dart';
import 'data/settings/app_device_platform.dart';
import 'application/notifications/app_notification_service.dart';
import 'application/notifications/notification_ports.dart';
import 'application/notifications/pending_request_notifications.dart';
import 'presentation/assistant/shared/pending_request_center.dart';
import 'application/notifications/proactive_notifications.dart';
import 'data/notifications/android_notification_dispatcher.dart';
import 'data/assistant/drift_pending_request_store.dart';
import 'data/notifications/proactive_preferences_store.dart';
import 'data/notifications/reminder_store.dart';
import 'domain/notifications/notification_models.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'presentation/launch/launch_page.dart';
import 'presentation/onboarding/onboarding_page.dart';
import 'presentation/onboarding/android_permission_setup_sheet.dart';
import 'presentation/onboarding/android_permission_gateway.dart';

part 'app_services.dart';

void runMissionBook() {
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux)) {
    runApp(const App());
    return;
  }
  unawaited(_startMobileWorkspace());
}

Future<void> _startMobileWorkspace() async {
  final runtime = _AppRuntime(
    proactivePreferences: await _loadProactivePreferences(),
  )..install();
  runApp(App._(runtime));
}

Future<ProactivePreferencesStore?> _loadProactivePreferences() async {
  if (kIsWeb) return null;
  try {
    final dir = await getApplicationSupportDirectory();
    final store = FileProactivePreferencesStore(
      File('${dir.path}/proactive_preferences.json'),
    );
    await store.load();
    return store;
  } catch (error) {
    debugPrint('主动提醒偏好加载失败：$error');
    return null;
  }
}

class App extends StatefulWidget {
  const App({super.key}) : _runtime = null;
  const App._(this._runtime);
  final _AppRuntime? _runtime;

  @visibleForTesting
  factory App.forTesting({
    required AppDatabase database,
    AppDatabase Function()? reopen,
  }) => App._(_AppRuntime.forTesting(database, reopen));

  @override
  State<App> createState() => _AppHostState();
}

@visibleForTesting
class LaunchNotice {
  String? _pending;

  bool get hasPending => _pending != null;

  void publish(String message) => _pending = message;

  bool show(ScaffoldMessengerState? messenger) {
    final message = _pending;
    if (message == null || messenger == null) return false;
    _pending = null;
    messenger.showSnackBar(SnackBar(content: Text(message)));
    return true;
  }
}

class _AppHostState extends State<App> {
  _AppRuntime? _runtime;
  Object? _startupError;
  final LaunchNotice _notice = LaunchNotice();
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    if (widget._runtime == null) {
      _lifecycle = AppLifecycleListener(onExitRequested: _handleExitRequested);
    }
    final desktopHost =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    if (widget._runtime != null || !desktopHost) {
      _runtime = widget._runtime ?? _AppRuntime();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_startDesktopWorkspace());
    });
  }

  /// 桌面端正常退出前等待工作区释放会话写租约与数据库，避免短时间重开触发租约冲突。
  /// 若 Windows 端开启了“活动任务最小化到托盘”且存在持续目标/开发委托/定时任务，
  /// 点击关闭按钮时隐藏到系统托盘并取消退出（托盘菜单“退出”仍会真正退出）。
  Future<AppExitResponse> _handleExitRequested() async {
    final runtime = _runtime;
    final services = runtime?.value;
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        services != null &&
        services._releases?.installing != true &&
        services._assistant.executionPolicy.minimizeToTrayWhenActive &&
        services._assistant.hasActiveBackgroundWork) {
      final hidden = await DeviceWindowBridge.hideToTray();
      if (hidden) {
        return AppExitResponse.cancel;
      }
    }
    if (runtime != null) {
      try {
        await runtime.closeWorkspace().timeout(const Duration(seconds: 3));
      } catch (_) {
        // 退出超时不阻塞进程关闭；单实例宿主重启时仍会回收遗留租约。
      }
    }
    return AppExitResponse.exit;
  }

  Future<void> _startDesktopWorkspace() async {
    try {
      final proactivePreferences = await _loadProactivePreferences();
      if (!mounted) return;
      final runtime = _AppRuntime(proactivePreferences: proactivePreferences)
        ..install();
      if (!mounted) {
        unawaited(runtime.closeWorkspace());
        runtime.dispose();
        return;
      }
      setState(() {
        _runtime = runtime;
        _startupError = null;
      });
    } catch (error, stack) {
      debugPrint('桌面工作区启动失败：$error\n$stack');
      if (!mounted) return;
      setState(() => _startupError = error);
    }
  }

  Widget _buildDesktopStartup() => MaterialApp(
    debugShowCheckedModeBanner: false,
    scrollBehavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: ThemeMode.system,
    home: Builder(
      builder: (context) {
        final colors = context.appColors;
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceXl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 40,
                      color: colors.primary,
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    Text(
                      '正在准备书祺',
                      style: AppTypography.pageTitle.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      _startupError == null
                          ? '正在打开本机工作区…'
                          : '工作区启动失败，请检查运行环境后重试。',
                      style: AppTypography.metadata.copyWith(
                        color: colors.textSecondary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (_startupError == null) ...[
                      const SizedBox(height: AppMetrics.spaceLg),
                      const CircularProgressIndicator(semanticsLabel: '正在启动'),
                    ] else ...[
                      const SizedBox(height: AppMetrics.spaceLg),
                      FilledButton.icon(
                        onPressed: _startDesktopWorkspace,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('重试'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    if (runtime == null) return _buildDesktopStartup();
    return ValueListenableBuilder(
      valueListenable: runtime,
      builder: (_, services, _) => services == null
          ? const SizedBox.shrink()
          : _AppWorkspace(
              key: ObjectKey(services),
              services: services,
              notice: _notice,
              onRestoreFinished: (notice) {
                if (!mounted) return;
                _notice.publish(notice);
                unawaited(runtime.reload(services));
              },
            ),
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    final runtime = _runtime;
    if (widget._runtime == null && runtime != null) {
      unawaited(runtime.closeWorkspace());
      runtime.dispose();
    }
    super.dispose();
  }
}

class _AppWorkspace extends StatefulWidget {
  const _AppWorkspace({
    super.key,
    required this.services,
    this.notice,
    required this.onRestoreFinished,
  });
  final LaunchNotice? notice;
  final _AppServices services;
  final void Function(String) onRestoreFinished;
  @override
  State<_AppWorkspace> createState() => _AppState();
}

class _AppState extends State<_AppWorkspace> with WidgetsBindingObserver {
  static const _launchChannel = MethodChannel('mission_book/assistant_overlay');
  static const _deviceEventChannel = MethodChannel('mission_book/device');
  static const _launchHold = Duration(milliseconds: 2600);

  bool get _restoring => _restore != null || _syncApply != null;
  String get _syncApplyOverlayText =>
      _syncApply != null ? '正在应用同步结果，请稍候…' : '正在恢复数据，请稍候…';
  Future<void>? _notificationInitialization;
  Future<BackupRestoreResult>? _restore;
  Future<void>? _syncApply;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();
  bool _launchComplete = false; // 应用启动完成标志
  bool _launchReady = false;
  bool _skipOnboardingForEntry = false;
  Timer? _launchTimer;
  late final OnboardingStore _onboarding;
  late final Future<void> _onboardingLoad;
  bool _onboardingLoaded = false;
  bool _onboardingCompleted = true;
  bool _onboardingSaving = false;
  bool _onboardingPermissionSetupPending = false;
  bool _onboardingPermissionSetupSaving = false;
  AssistantController get _assistant => widget.services._assistant;
  DevelopmentModeController get _development => widget.services._development;
  RecordService get _records => widget.services._records;
  MemoryRepository get _memory => widget.services._memory;
  AnalysisService get _analysis => widget.services._analysis;
  WebService get _web => widget.services._web;
  AssistantVoiceController get _assistantVoice =>
      widget.services._assistantVoice;
  AppDatabase get _database => widget.services._database;
  MissionService get _missionService => widget.services._missionService;
  GoalService get _goalService => widget.services._goalService;
  late final BackupExporter _backupService; // 备份服务，负责导出数据。
  late final MotionSettings _motionSettings;
  late final ThemeSettings _themeSettings;
  late final UiScaleSettings _uiScaleSettings;
  late final Listenable _appearanceSettings;
  late final AppDevice _device; // 设备服务，负责平台能力。
  AppNotificationService? _notifications;
  bool _notificationsReady = false; // 通知服务是否初始化完成。
  Future<void>? _notificationRetry;
  bool _frontendClosed = false; // 页面关闭后，迟到的平台回调不得再装配服务。
  bool _notificationQueueOverflowed = false;
  PlannedMissionScheduler? _plannedMissions; // 计划任务编排器，负责协调系统唤醒与任务执行。
  PlannedAlarmBridge? _plannedBridge; // 计划任务桥接，负责协调系统唤醒与任务执行。
  AndroidNotificationDispatcher? _androidDispatcher; // Android 通知分发器，负责发送通知。
  final _pendingNotificationResponses = <NotificationResponse>[]; // 待处理的通知响应队列。
  final _pendingProactiveInboxIds =
      <({String inboxId, String? actionId})>[]; // 启动未完成时暂存的主动待办点击。
  EvidenceDeadlineScheduler? _evidenceDeadlines; // 前台材料截止维护，独立拥有订阅与定时器。

  @override
  void initState() {
    super.initState();
    _deviceEventChannel.setMethodCallHandler(_handleDeviceEvent);
    widget.services.closeFrontend = _closeFrontend;
    widget.services.syncApplyRunner = _runSyncApply;
    widget.services.syncReloadRequester = _requestSyncReload;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    widget.services.setAppForeground(
      lifecycle == AppLifecycleState.resumed ||
          lifecycle == AppLifecycleState.inactive,
    );
    final attachments = widget.services._attachments;
    final attachmentStore = widget.services._attachmentStore;
    unawaited(_analysis.start());
    final localResources = createLocalResourceStore();
    _backupService = ManagedBackupService(
      exporter: DatabaseBackupService(
        database: _database,
        readAttachment: _missionService.attachments.read,
        attachments: attachments,
        localResources: localResources,
        development: DevelopmentBackupExporter(),
        developmentSource: DevelopmentSessionSourceAdapter(
          () => _development.client,
        ),
      ),
      restorer: DatabaseBackupRestorer(
        database: _database,
        files: attachmentStore,
        attachments: attachments,
        localResources: localResources,
      ),
      runRestore: _runRestore,
    );
    _device = createAppDevice();
    _onboarding = createOnboardingStore();
    _onboardingLoad = _loadOnboarding();
    unawaited(_onboardingLoad);
    _motionSettings = createMotionSettings();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      _motionSettings.addListener(_syncDesktopOverlayMotion);
    }
    final motionLoaded = _motionSettings.load();
    unawaited(motionLoaded);
    _themeSettings = createThemeSettings();
    final themeLoaded = _themeSettings.load();
    unawaited(themeLoaded);
    _uiScaleSettings = createUiScaleSettings();
    final uiScaleLoaded = _uiScaleSettings.load();
    unawaited(uiScaleLoaded);
    _appearanceSettings = Listenable.merge([_themeSettings, _uiScaleSettings]);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _plannedBridge = PlannedAlarmBridge()
        ..listenForCommits(_missionService.refreshAfterExternalCommit);
    }
    _plannedMissions = PlannedMissionScheduler(
      missions: _missionService,
      now: DateTime.now,
      beforeRefresh: () async {
        await _plannedBridge?.beginSync();
      },
      scheduleInSystem: (next) async {
        await _refreshNotifications();
        await _plannedBridge?.schedule(next);
      },
      onError: (error) {
        debugPrint('计划任务自动执行失败：$error');
        _notifications?.reportFailure(
          userErrorMessage(error, fallback: '计划任务自动执行失败，请刷新重试'),
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _notificationInitialization = boundNotificationRuntime(
        _initNotifications(),
        name: 'notification initialization',
        onError: _logCloseFailure,
      );
      unawaited(_notificationInitialization!);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_prepareLaunch(motionLoaded, themeLoaded, uiScaleLoaded));
      }
    });
    WidgetsBinding.instance.addObserver(this);
    _evidenceDeadlines = EvidenceDeadlineScheduler(
      missions: _missionService,
      now: DateTime.now,
      onError: (error) => debugPrint('材料截止补算失败：$error'),
    );
    unawaited(_evidenceDeadlines!.start());
  }

  void _syncDesktopOverlayMotion() {
    unawaited(() async {
      try {
        await const MethodChannel('mission_book/device').invokeMethod<void>(
          'syncAssistantOverlayMotion',
          _motionSettings.preference.name,
        );
      } on MissingPluginException {
        // 测试或非 Windows 宿主没有悬浮球通道。
      } on PlatformException catch (error) {
        debugPrint('桌面悬浮球动效同步失败：${error.code}');
      }
    }());
  }

  Future<void> _prepareLaunch(
    Future<void> motionLoaded,
    Future<void> themeLoaded,
    Future<void> uiScaleLoaded,
  ) async {
    final externalEntry = _readExternalLaunch();
    await Future.wait([
      motionLoaded,
      themeLoaded,
      uiScaleLoaded,
      _onboardingLoad,
    ]);
    if (!mounted) return;
    setState(() => _launchReady = true);
    final enteredFromOutside = await externalEntry;
    if (!mounted) return;
    final returningAndroidUser =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        _onboardingCompleted;
    if (enteredFromOutside || returningAndroidUser) {
      _completeLaunch(externalEntry: enteredFromOutside);
      return;
    }
    if (kIsWeb) {
      _completeLaunch();
      return;
    }
    final reduced = _motionSettings.reduceMotion(
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .disableAnimations,
    );
    _launchTimer = Timer(
      reduced ? Duration.zero : _launchHold,
      _completeLaunch,
    );
  }

  Future<bool> _readExternalLaunch() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _launchChannel
              .invokeMethod<bool>('consumeExternalLaunch')
              .timeout(const Duration(milliseconds: 700)) ??
          false;
    } on MissingPluginException {
      // 测试和非 Android 宿主没有启动来源通道。
    } on PlatformException catch (error) {
      debugPrint('读取 Android 启动来源失败：${error.code}');
    } on TimeoutException {
      debugPrint('读取 Android 启动来源超时，按普通启动继续');
    }
    return false;
  }

  void _completeLaunch({bool externalEntry = false}) {
    if (!mounted) return;
    if (_launchComplete) {
      if (externalEntry && !_skipOnboardingForEntry) {
        setState(() => _skipOnboardingForEntry = true);
      }
      return;
    }
    _launchTimer?.cancel();
    setState(() {
      _launchComplete = true;
      if (externalEntry) _skipOnboardingForEntry = true;
    });
    _flushPendingProactiveInbox();
    if (widget.notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.notice!.show(_messenger.currentState);
      });
    }
  }

  Future<Object?> _handleDeviceEvent(MethodCall call) async {
    if (call.method == 'externalEntryOpened') {
      _completeLaunch(externalEntry: true);
      return null;
    }
    if (call.method != 'launcherOpened') {
      throw MissingPluginException('设备事件不可用：${call.method}');
    }
    if (_skipOnboardingForEntry && !_onboardingCompleted && mounted) {
      setState(() => _skipOnboardingForEntry = false);
    }
    return null;
  }

  Future<void> _loadOnboarding() async {
    try {
      final values = await Future.wait<bool>([
        _onboarding.readCompleted(),
        _onboarding.readPermissionSetupPending(),
      ]);
      if (!mounted) return;
      setState(() {
        _onboardingCompleted = values[0];
        _onboardingPermissionSetupPending = !values[0] && values[1];
        _onboardingLoaded = true;
      });
    } catch (error, stack) {
      debugPrint('读取首次体验状态失败：$error\n$stack');
      if (!mounted) return;
      setState(() {
        _onboardingCompleted = true;
        _onboardingPermissionSetupPending = false;
        _onboardingLoaded = true;
      });
    }
  }

  Future<bool> _startOnboardingPermissionSetup() async {
    if (_onboardingPermissionSetupSaving || _onboardingCompleted) return false;
    _onboardingPermissionSetupSaving = true;
    try {
      await _onboarding.markPermissionSetupPending();
      if (!mounted) return false;
      setState(() => _onboardingPermissionSetupPending = true);
      return true;
    } catch (error, stack) {
      debugPrint('保存首次权限设置进度失败：$error\n$stack');
      return false;
    } finally {
      _onboardingPermissionSetupSaving = false;
    }
  }

  Future<void> _returnToOnboardingIntroduction() async {
    await _onboarding.clearPermissionSetupPending();
    if (!mounted) return;
    setState(() => _onboardingPermissionSetupPending = false);
  }

  Future<bool> _finishOnboarding() async {
    if (_onboardingSaving) return false;
    setState(() {
      _onboardingSaving = true;
    });
    try {
      await _onboarding.markCompleted();
      if (!mounted) return true;
      setState(() {
        _onboardingCompleted = true;
        _onboardingPermissionSetupPending = false;
        _onboardingSaving = false;
      });
      return true;
    } catch (error, stack) {
      debugPrint('保存首次体验状态失败：$error\n$stack');
      if (!mounted) return false;
      // 写盘失败不能把新用户困在引导页：本次先按已完成进入，
      setState(() {
        _onboardingCompleted = true;
        _onboardingPermissionSetupPending = false;
        _onboardingSaving = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _messenger.currentState?.showSnackBar(
          const SnackBar(content: Text('首次引导未能保存，本次已直接进入；下次启动会再次显示引导。')),
        );
      });
      return true;
    }
  }

  Future<void> _openPermissionSetup() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => AndroidPermissionSetupSheet(),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_restoring) return;
    // 后台保留模型请求；录音是否继续取决于是否有悬浮入口持续反馈进度。
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _assistant.setForeground(false);
    }
    if (state == AppLifecycleState.detached) {
      _assistant.setForeground(false);
      if (widget.services._overlay == null) _assistant.stop();
      widget.services._snapshotSync?.onAppBackgrounded();
    }
    if (state == AppLifecycleState.resumed) {
      _assistant.setForeground(true);
      _development.setForeground(true);
      widget.services._todayWidget?.refresh();
      unawaited(widget.services._proactiveOrchestrator.onForegroundResumed());
      unawaited(widget.services._planningSchedules.checkDueTasks());
      unawaited(widget.services._deviceCapabilities.refresh());
      widget.services._snapshotSync?.onAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _development.setForeground(false);
      widget.services._snapshotSync?.onAppBackgrounded();
    }
    final foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _evidenceDeadlines?.setForeground(foreground);
    widget.services.setAppForeground(foreground);
    if (foreground) {
      _analysis.wake();
      if (!_notificationsReady && !kIsWeb) unawaited(_retryNotifications());
      // 仅在真正回到前台时刷新提醒，避免拉下通知栏（inactive）导致运行中焦点通知闪烁。
      if (state == AppLifecycleState.resumed) {
        unawaited(_refreshNotifications());
        unawaited(_plannedMissions?.refreshSafely());
      }
    }
  }

  Future<void> _initNotifications() async {
    try {
      await _configureNotifications();
    } catch (error, stack) {
      debugPrint('通知初始化失败：$error\n$stack');
      _notifications?.reportFailure('提醒暂不可用，请稍后重试');
    } finally {
      if (mounted) {
        await _plannedMissions?.start().catchError((Object error) {
          debugPrint('计划任务调度初始化失败：$error');
          unawaited(_plannedMissions?.refreshSafely());
        });
      }
    }
  }

  Future<void> _refreshNotifications() async {
    if (_restoring || !_notificationsReady) return;
    try {
      if (_androidDispatcher != null) {
        _androidDispatcher!.updateExactAlarmPermission(
          (await _device.capabilities()).exactAlarms ?? false,
        );
      }
      await _notifications?.refresh();
    } catch (error) {
      _notifications?.reportFailure(
        userErrorMessage(error, fallback: '提醒更新失败，请稍后重试'),
      );
    }
  }

  Future<void> _retryNotifications() {
    final running = _notificationRetry;
    if (running != null) return running;
    final retry = boundNotificationRuntime(
      (() async {
        try {
          await _notificationInitialization;
          if (!mounted ||
              _frontendClosed ||
              _restoring ||
              _notificationsReady) {
            return;
          }
          await _notifications?.dispose();
          if (mounted && !_frontendClosed && !_restoring) {
            await _configureNotifications();
          }
        } catch (error, stack) {
          debugPrint('提醒恢复失败：${error.runtimeType}\n$stack');
          _notifications?.reportFailure('提醒恢复未完成，请稍后回到应用重试');
        }
      })(),
      name: 'notification retry',
      onError: _logCloseFailure,
    )!;
    _notificationRetry = retry;
    unawaited(
      retry.whenComplete(() {
        if (identical(_notificationRetry, retry)) _notificationRetry = null;
      }),
    );
    return retry;
  }

  Future<void> _handleNotificationResponse(
    NotificationResponse response,
  ) async {
    if (!mounted ||
        response.notificationResponseType ==
            NotificationResponseType.notificationDismissed) {
      return;
    }
    _completeLaunch(externalEntry: true);
    final selectedAction =
        response.notificationResponseType ==
            NotificationResponseType.selectedNotificationAction
        ? response.actionId
        : null;
    final pendingRequest = PendingRequestNotification.fromPayload(
      response.payload,
    );
    final pendingRequestId =
        pendingRequest?.requestId ??
        PendingRequestNotification.requestIdFromActionId(selectedAction);
    final actionPayload = (selectedAction != null && selectedAction.isNotEmpty)
        ? selectedAction
        : response.payload;
    if (pendingRequestId != null && actionPayload != null) {
      final result = await widget.services._requestDelivery.handleResponse(
        actionPayload,
        text: response.input,
      );
      if (result?.status != PendingRequestActionResultStatus.opened &&
          result?.status != PendingRequestActionResultStatus.handled &&
          result?.status != PendingRequestActionResultStatus.submitted) {
        widget.services.requestPendingRequestOpen(pendingRequestId);
      }
      return;
    }
    final proactive = ProactiveNotification.fromPayload(response.payload);
    if (proactive != null) {
      if (_pendingProactiveInboxIds.length >= 64) {
        _pendingProactiveInboxIds.removeAt(0);
      }
      final actionId =
          response.notificationResponseType ==
              NotificationResponseType.selectedNotificationAction
          ? response.actionId
          : null;
      final routeAction = _proactiveNotificationAction(proactive, actionId);
      _pendingProactiveInboxIds.add((
        inboxId: proactive.inboxId,
        actionId: routeAction,
      ));
      _flushPendingProactiveInbox();
      return;
    }
    if (_restoring) return;
    if (_notifications == null || !_notificationsReady) {
      if (_pendingNotificationResponses.length >= 64) {
        _pendingNotificationResponses.removeAt(0);
        _notificationQueueOverflowed = true;
      }
      _pendingNotificationResponses.add(response);
      return;
    }
    final request = ReminderRequest.fromPayload(response.payload);
    if (request == null) return;
    await _notifications!.handleAction(
      request,
      actionId:
          response.notificationResponseType ==
              NotificationResponseType.selectedNotificationAction
          ? response.actionId ?? ''
          : '',
    );
  }

  void _flushPendingProactiveInbox() {
    if (_pendingProactiveInboxIds.isEmpty) return;
    final pending = List.of(_pendingProactiveInboxIds);
    _pendingProactiveInboxIds.clear();
    for (final item in pending) {
      widget.services.requestProactiveInbox(
        item.inboxId,
        actionId: item.actionId,
      );
    }
  }

  String? _proactiveNotificationAction(
    ProactiveNotification notice,
    String? actionId,
  ) {
    final requestId = notice.requestId;
    final version = notice.requestVersion;
    if (requestId == null || version == null) return null;

    final optionId = actionId?.startsWith('proactive_answer_') == true
        ? actionId!.substring('proactive_answer_'.length)
        : null;
    if (optionId != null &&
        RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$').hasMatch(optionId)) {
      return jsonEncode({
        'type': 'answer',
        'requestId': requestId,
        'version': version,
        'optionId': optionId,
      });
    }
    return jsonEncode({
      'type': 'open',
      'requestId': requestId,
      'version': version,
    });
  }

  Future<void> _configureNotifications() async {
    if (kIsWeb) {
      // Web 没有系统提醒能力，也不能在运行期访问本机应用支持目录。
      debugPrint('当前浏览器不支持系统提醒');
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      debugPrint('[notifications] $windowsNotificationUnavailableStatus');
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.linux) {
      // Linux 端暂未实现系统提醒调度，避免初始化缺少 Linux 平台参数反复报错。
      debugPrint('[notifications] 当前 Linux 版本暂不支持系统提醒');
      return;
    }
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mission'),
        windows: WindowsInitializationSettings(
          appName: 'Mission Book',
          appUserModelId: 'chat.liuxin.mission_book',
          guid: '6f1b2c8e-4a5d-4f3a-9c0b-2e7d8a1b3c4d',
        ),
      ),
      onDidReceiveNotificationResponse: _handleNotificationResponse,
    );
    final NotificationDispatcher dispatcher;
    if (defaultTargetPlatform == TargetPlatform.android) {
      dispatcher = _androidDispatcher = AndroidNotificationDispatcher(
        plugin: plugin,
        exactAlarmsAllowed: (await _device.capabilities()).exactAlarms ?? false,
      );
    } else {
      dispatcher = const UnsupportedNotificationDispatcher();
    }
    final dir = await getApplicationSupportDirectory();
    final store = ReminderStore(File('${dir.path}/reminders.json'));
    await store.load();
    final recovered = store.needsNotificationReset;
    if (recovered) {
      await plugin.cancelAll();
      await store.completeNotificationReset();
    }
    final notifications = AppNotificationService(
      missions: _missionService,
      store: store,
      dispatcher: dispatcher,
      now: DateTime.now,
    );
    if (!mounted || _frontendClosed || _restoring) {
      await notifications.dispose();
      return;
    }
    setState(() => _notifications = notifications);
    await notifications.start();
    if (!mounted || _frontendClosed || _restoring) {
      await notifications.dispose();
      return;
    }
    _notificationsReady = true;
    if (recovered) notifications.reportFailure('提醒设置文件损坏，已保留原件并按当前任务重建提醒');
    if (_notificationQueueOverflowed) {
      _notificationQueueOverflowed = false;
      notifications.reportFailure('提醒初始化期间操作过多，部分旧操作已丢弃，请核对当前任务');
    }
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true &&
        launch?.notificationResponse != null) {
      _pendingNotificationResponses.add(launch!.notificationResponse!);
    }
    final pending = List<NotificationResponse>.of(
      _pendingNotificationResponses,
    );
    _pendingNotificationResponses.clear();
    for (final response in pending) {
      await _handleNotificationResponse(response);
    }
  }

  Future<BackupRestoreResult> _runRestore(
    Future<BackupRestoreResult> Function() restore,
  ) async {
    if (widget.services._snapshotSync?.busy == true) {
      throw StateError('请等待云端同步结束后恢复备份');
    }
    if (_restoring || _assistant.isBusy || _goalService.packages.busy) {
      throw StateError('请先结束助手或目标导入操作，再恢复备份');
    }
    // 关闭工作区须等待整次恢复，包括资源写回。发布结果后旧工作区不再接收写入。
    setState(() {
      _restore = _stopForRestore().then((_) => restore());
    });
    try {
      final result = await _restore!;
      if (mounted && !_frontendClosed) {
        final counts = result.counts;
        widget.onRestoreFinished(
          counts.containsKey('missions')
              ? '备份已恢复：${counts['missions']} 项任务，${counts['records'] ?? 0} 条记录'
              : '已恢复所选分区',
        );
      }
      return result;
    } catch (error) {
      if (mounted && !_frontendClosed) {
        // 已提交后只有本机资源失败，不能再提示“当前数据已保留”。
        widget.onRestoreFinished(
          error is BackupRestoreCommittedException
              ? backupRestoreCommittedMessage
              : '恢复未完成，当前数据已保留。请重新打开数据备份页重试。',
        );
      }
      rethrow;
    }
  }

  Future<void> _stopForRestore() async {
    // 先解绑旧工作区；重建后旧 State.dispose 不能清掉新工作区的通道监听。
    _plannedBridge?.dispose();
    await widget.services._overlay?.resetObservation();
    await widget.services.closeRequestDelivery();
    widget.services.stopExternalEntry();
    final stopped = await closeResources([
      (
        name: 'proactive orchestrator',
        close: widget.services._proactiveOrchestrator.dispose,
      ),
      (
        name: 'planning schedules',
        close: () async => widget.services._planningSchedules.dispose(),
      ),
      (
        name: 'snapshot sync',
        close: () async => widget.services._snapshotSync?.close(),
      ),
      (
        name: 'today widget',
        close: () async => widget.services._todayWidget?.close(),
      ),
      (name: 'voice', close: _assistantVoice.cancel),
      (name: 'assistant', close: _assistant.close),
      (name: 'analysis', close: _analysis.dispose),
      (
        name: 'notification initialization',
        close: () async => _notificationInitialization,
      ),
      (name: 'notification retry', close: () async => _notificationRetry),
      (name: 'deadlines', close: () async => _evidenceDeadlines?.dispose()),
      (
        name: 'planned missions',
        close: () async => _plannedMissions?.dispose(),
      ),
      (name: 'notifications', close: () async => _notifications?.dispose()),
      (
        name: 'system schedule',
        close: () async {
          await _plannedBridge?.beginSync();
          await _plannedBridge?.schedule(null);
        },
      ),
    ], onError: _logCloseFailure);
    if (!stopped) throw StateError('后台服务未全部停止，未替换当前数据，请重试恢复');
  }

  void _logCloseFailure(String name, Object error, StackTrace stack) =>
      debugPrint('资源释放失败 [$name]：${error.runtimeType}\n$stack');

  Future<T> _runSyncApply<T>(Future<T> Function() apply) async {
    // 本次同步已停止后台服务时，409/指纹重试的再次应用直接在当前停服状态下执行。
    if (_syncApply != null) {
      try {
        await _syncApply;
      } catch (_) {
        rethrow;
      }
      return apply();
    }
    if (_restoring || _assistant.isBusy || _goalService.packages.busy) {
      throw const SnapshotSyncDeferredException('当前有正在进行的操作，稍后重试同步');
    }
    final stopping = _stopForSyncApply();
    setState(() => _syncApply = stopping);
    try {
      await stopping;
    } catch (_) {
      if (mounted) setState(() => _syncApply = null);
      // 可能已有部分后台服务停止，必须重建工作区才能恢复其生命周期。
      _requestSyncReload('同步准备未完成，正在恢复工作区');
      rethrow;
    }
    return apply();
  }

  void _requestSyncReload(String notice) {
    if (!mounted) return;
    widget.onRestoreFinished(notice);
  }

  /// 应用同步结果前停止旧工作区（与恢复流程一致），但保留同步服务自身与数据库连接，
  /// 等整次同步结束后由 runtime.reload() 重建工作区。
  Future<void> _stopForSyncApply() async {
    _plannedBridge?.dispose();
    await widget.services._overlay?.resetObservation();
    await widget.services.closeRequestDelivery();
    widget.services.stopExternalEntry();
    final stopped = await closeResources([
      (
        name: 'proactive orchestrator',
        close: widget.services._proactiveOrchestrator.dispose,
      ),
      (
        name: 'planning schedules',
        close: () async => widget.services._planningSchedules.dispose(),
      ),
      (
        name: 'today widget',
        close: () async => widget.services._todayWidget?.close(),
      ),
      (name: 'voice', close: _assistantVoice.cancel),
      (name: 'assistant', close: _assistant.close),
      (name: 'analysis', close: _analysis.dispose),
      (
        name: 'notification initialization',
        close: () async => _notificationInitialization,
      ),
      (name: 'notification retry', close: () async => _notificationRetry),
      (name: 'deadlines', close: () async => _evidenceDeadlines?.dispose()),
      (
        name: 'planned missions',
        close: () async => _plannedMissions?.dispose(),
      ),
      (name: 'notifications', close: () async => _notifications?.dispose()),
      (
        name: 'system schedule',
        close: () async {
          await _plannedBridge?.beginSync();
          await _plannedBridge?.schedule(null);
        },
      ),
    ], onError: _logCloseFailure);
    if (!stopped) throw StateError('后台服务未全部停止，未应用同步结果，请重试');
  }

  Future<void> _closeFrontend() async {
    _frontendClosed = true;
    _deviceEventChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _launchTimer?.cancel();
    if (!_restoring) _plannedBridge?.dispose();
    unawaited(_notificationInitialization ?? Future<void>.value());
    unawaited(_notificationRetry ?? Future<void>.value());
    await closeResources([
      (
        name: 'restore',
        close: () async {
          await _restore;
        },
      ),
      (name: 'deadlines', close: () async => _evidenceDeadlines?.dispose()),
      (
        name: 'planned missions',
        close: () async => _plannedMissions?.dispose(),
      ),
      (name: 'notifications', close: () async => _notifications?.dispose()),
      (name: 'motion', close: _motionSettings.dispose),
      (name: 'theme', close: _themeSettings.dispose),
      (name: 'ui scale', close: _uiScaleSettings.dispose),
    ], onError: _logCloseFailure);
    _pendingNotificationResponses.clear();
    _pendingProactiveInboxIds.clear();
  }

  Widget _buildAssistantRequestBubble() {
    final delivery = widget.services._requestDelivery;
    final service = widget.services.pendingRequests;
    return ValueListenableBuilder(
      valueListenable: delivery.bubble,
      builder: (context, summary, _) {
        final editing = MediaQuery.viewInsetsOf(context).bottom > 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.services.setAssistantInputBlocked(editing);
        });
        if (summary == null || editing) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              12,
              12,
              MediaQuery.paddingOf(context).bottom + 76,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 380,
                maxHeight: MediaQuery.sizeOf(context).height * .62,
              ),
              child: SingleChildScrollView(
                child: AssistantRequestBubble(
                  summary: summary,
                  assistantName: _assistant.persona.name,
                  onDismiss: delivery.dismissBubble,
                  onOpen: () {
                    delivery.dismissBubble();
                    widget.services.requestPendingRequestOpen(summary.id);
                  },
                  onAct: (request, spec) async {
                    final navigationContext =
                        _navigator.currentState?.overlay?.context;
                    if (navigationContext == null) return;
                    await submitPendingRequest(
                      navigationContext,
                      service,
                      request,
                      spec,
                      () =>
                          widget.services.requestPendingRequestOpen(request.id),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _appearanceSettings,
      builder: (_, _) => MaterialApp(
        scaffoldMessengerKey: _messenger,
        navigatorKey: _navigator,
        title: 'MissionBook',
        builder: (context, child) {
          final factor = _uiScaleSettings.factor;
          final content = AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness:
                  Theme.of(context).brightness == Brightness.dark
                  ? Brightness.light
                  : Brightness.dark,
              statusBarBrightness:
                  Theme.of(context).brightness == Brightness.dark
                  ? Brightness.dark
                  : Brightness.light,
            ),
            child: UiScaleScope(
              factor: factor,
              child: UiScaleSettingsScope(
                settings: _uiScaleSettings,
                child: ThemeSettingsScope(
                  settings: _themeSettings,
                  child: MotionSettingsHost(
                    settings: _motionSettings,
                    child: AssistantScope(
                      createVoiceTest: () => AssistantVoiceController(
                        ConfiguredAssistantSpeech(
                          const SecureAssistantSettingsStore(),
                        ),
                        access: _assistantVoice.access,
                        operationTimeout: const Duration(seconds: 60),
                      ),
                      controller: _assistant,
                      development: _development,
                      voice: _assistantVoice,
                      readAloud: widget.services._readAloud,
                      voiceOutput: widget.services._voiceOutput,
                      missions: _missionService,
                      goals: _goalService,
                      backup: _backupService,
                      device: _device,
                      deviceCapabilities: widget.services._deviceCapabilities,
                      pendingRequests: widget.services.pendingRequests,
                      requestDelivery: widget.services._requestDelivery,
                      usage: widget.services._usage,
                      onRequestOpen: widget.services.requestPendingRequestOpen,
                      onAssistantConversationVisibilityChanged:
                          widget.services.setAssistantChatVisible,
                      child: RecordScope(
                        service: _records,
                        memory: _memory,
                        analysis: _analysis,
                        web: _web,
                        goals: _goalService,
                        child: Stack(
                          children: [
                            AbsorbPointer(absorbing: _restoring, child: child!),
                            if (!_restoring && _launchComplete)
                              Positioned.fill(
                                child: _buildAssistantRequestBubble(),
                              ),
                            if (_restoring)
                              Positioned.fill(
                                child: Material(
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const CircularProgressIndicator(),
                                        const SizedBox(
                                          height: AppMetrics.spaceLg,
                                        ),
                                        Text(_syncApplyOverlayText),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final scoped = PlatformPortsScope(
            ports: widget.services.platformPorts,
            child: content,
          );
          if (factor == 1.0) return scoped;
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                MediaQuery.textScalerOf(context).scale(1) * factor,
              ),
            ),
            child: scoped,
          );
        },
        debugShowCheckedModeBanner: false,
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          scrollbars: false,
        ),
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: _themeSettings.preference.themeMode,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => AnimatedSwitcher(
            duration: AppMotion.resolve(context, AppMotion.quick),
            child: !_launchReady
                ? ColoredBox(color: context.appColors.background)
                : !_launchComplete
                ? LaunchPage(
                    key: const ValueKey('launch-page'),
                    onContinue: _onboardingLoaded ? _completeLaunch : null,
                  )
                : !_onboardingCompleted && !_skipOnboardingForEntry
                ? OnboardingPage(
                    key: const ValueKey('onboarding-page'),
                    onFinish: _finishOnboarding,
                    permissionGateway:
                        !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android
                        ? createAndroidPermissionGateway()
                        : null,
                    permissionSetupPending: _onboardingPermissionSetupPending,
                    onStartPermissionSetup:
                        !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android
                        ? _startOnboardingPermissionSetup
                        : null,
                    onBackFromPermissionSetup: _returnToOnboardingIntroduction,
                    onOpenFullPermissionSettings:
                        !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android
                        ? _openPermissionSetup
                        : null,
                  )
                : AppShell(
                    key: const ValueKey('app-shell'),
                    assistant: _assistant,
                    assistantWorkspace: widget.services._overlay,
                    missionService: _missionService,
                    goalService: _goalService,
                    backupService: _backupService,
                    device: _device,
                    notifications: _notifications,
                    usage: widget.services._usage,
                    releaseChecker: widget.services._releases,
                    cloudAccount: widget.services._cloudAccount,
                    snapshotSync: widget.services._snapshotSync,
                    dataManagement: widget.services._dataManagement,
                    proactiveOpenRequests:
                        widget.services.proactiveOpenRequests,
                    pendingRequests: widget.services.pendingRequests,
                    requestDelivery: widget.services._requestDelivery,
                    pendingRequestOpenRequests:
                        widget.services.pendingRequestOpenRequests,
                  ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(widget.services.close());
    super.dispose();
  }
}
