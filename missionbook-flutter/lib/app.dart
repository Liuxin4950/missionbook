import 'application/attachments/attachment_coordinator.dart';
import 'application/missions/evidence_deadline_scheduler.dart';
import 'application/lifecycle/close_resources.dart';
import 'application/errors/user_error_message.dart';
import 'data/repositories/drift_memory_repository.dart';
import 'application/memory/memory_service.dart';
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
import 'presentation/records/shared/record_scope.dart';
import 'application/settings/motion_settings.dart';
import 'application/settings/theme_settings.dart';
import 'application/settings/ui_scale_settings.dart';
import 'application/settings/onboarding_store.dart';
import 'data/settings/local_settings_stores.dart';
import 'presentation/motion/motion_settings_scope.dart';
import 'presentation/theme/theme_settings_scope.dart';
import 'presentation/theme/ui_scale_settings_scope.dart';
import 'core/layout/ui_scale_scope.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'application/missions/planned_mission_scheduler.dart';
import 'data/notifications/planned_alarm_bridge.dart';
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
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_typography.dart';
import 'core/theme/colors.dart';
import 'data/local/app_database.dart';
import 'data/repositories/drift_mission_repository.dart';
import 'presentation/shell/app_shell.dart';
import 'application/assistant/assistant_controller.dart';
import 'application/assistant/development_mode_controller.dart';
import 'application/assistant/assistant_speech.dart';
import 'application/assistant/assistant_supervision.dart';
import 'data/assistant/assistant_settings_store.dart';
import 'data/assistant/drift_session_store.dart';
import 'data/assistant/assistant_workspace_bridge.dart';
import 'data/assistant/configured_assistant_speech.dart';
import 'data/assistant/development_runtime_platform.dart';
import 'presentation/assistant/entry/assistant_scope.dart';
import 'application/attachments/attachment_file_service.dart';
import 'data/attachments/attachment_platform.dart' as attachment_platform;
import 'application/goals/goal_service.dart';
import 'application/goals/goal_package_import_service.dart';
import 'data/goal_import/goal_import_database.dart';
import 'data/repositories/drift_goal_package_repository.dart';
import 'data/repositories/drift_goal_repository.dart';
import 'data/goal_import/goal_file_picker_platform.dart' as goal_file_platform;
import 'application/backup/backup_service.dart';
import 'application/backup/development_session_source_adapter.dart';
import 'application/cloud/mission_sync_service.dart';
import 'data/backup/development_backup.dart';
import 'data/cloud/drift_mission_sync_replica.dart';
import 'data/cloud/missionbook_api.dart';
import 'data/backup/database_backup_service.dart';
import 'data/backup/database_backup_restorer.dart';
import 'data/backup/local_resources.dart';
import 'data/settings/app_device_platform.dart';
import 'application/settings/app_device.dart';
import 'application/notifications/app_notification_service.dart';
import 'application/notifications/notification_runtime.dart';
import 'application/notifications/proactive_delivery_policy.dart';
import 'application/notifications/proactive_notification_port.dart';
import 'application/notifications/proactive_notifier.dart';
import 'data/notifications/android_notification_dispatcher.dart';
import 'application/notifications/notification_dispatcher.dart';
import 'application/notifications/proactive_preferences.dart';
import 'data/notifications/proactive_preferences_store.dart';
import 'data/notifications/reminder_store.dart';
import 'data/notifications/windows_notification_dispatcher.dart';
import 'domain/notifications/proactive_notification.dart';
import 'domain/notifications/reminder_request.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'presentation/launch/launch_page.dart';
import 'presentation/onboarding/onboarding_page.dart';
import 'presentation/onboarding/android_permission_setup_sheet.dart';
import 'presentation/onboarding/android_permission_gateway.dart';
import 'core/theme/app_metrics.dart';
import 'core/theme/app_motion.dart';

part 'app_services.dart';

/// 确保后台入口共享一个工作区，并让 Windows 先呈现启动界面。
void runMissionBook() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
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

/// 主动提醒偏好先于工作区装配：投递策略要注入助手控制器。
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

/// 装配本地数据库、任务仓储和业务入口，并提供全局主题及中文界面。
class App extends StatefulWidget {
  const App({super.key}) : _runtime = null;
  const App._(this._runtime);
  final _AppRuntime? _runtime;

  /// 测试装配：只替换数据库，其余服务、页面与启动顺序保持真实。
  /// 注入的内存库仍由工作区关闭流程释放，不打开用户数据库。
  @visibleForTesting
  factory App.forTesting({required AppDatabase database}) =>
      App._(_AppRuntime.forTesting(database));

  @override
  State<App> createState() => _AppHostState();
}

/// 启动/恢复后只展示一次的提示；展示即清空，工作区重建不会重放旧提示。
@visibleForTesting
class LaunchNotice {
  String? _pending;

  bool get hasPending => _pending != null;

  void publish(String message) => _pending = message;

  /// 展示并消费提示；已消费或宿主尚未挂载时返回 false，不重复弹出。
  bool show(ScaffoldMessengerState? messenger) {
    final message = _pending;
    if (message == null || messenger == null) return false;
    _pending = null;
    messenger.showSnackBar(SnackBar(content: Text(message)));
    return true;
  }
}

/// 恢复后用新身份重新装配整个工作区，旧页面与会话缓存不会跨库沿用。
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
    if (widget._runtime != null ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.windows) {
      _runtime = widget._runtime ?? _AppRuntime();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_startDesktopWorkspace());
    });
  }

  /// 桌面端正常退出前等待工作区释放会话写租约与数据库，避免短时间重开触发租约冲突。
  Future<AppExitResponse> _handleExitRequested() async {
    final runtime = _runtime;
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
      // Release the first frame before synchronously assembling database and services.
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
    // Builder 让启动页读取到本 MaterialApp 提供的主题色板。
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

  bool _restoring = false;
  Future<void>? _notificationInitialization;
  Future<void>? _restoreShutdown;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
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
  // late 表示这些属性稍后初始化。
  // final 表示初始化后不再换成另一个对象。
  AssistantController get _assistant => widget.services._assistant;
  DevelopmentModeController get _development => widget.services._development;
  RecordService get _records => widget.services._records;
  MemoryService get _memory => widget.services._memory;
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
  // 系统提醒编排：装配层只负责创建与生命周期；业务规则在应用服务里。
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
      <({String inboxId, String? actionId, List<String> quickReplies})>[]; // 启动未完成时暂存的主动待办点击。
  ProactiveNotifier? _proactiveNotifier; // 主动助手系统通知；复用提醒插件的直发能力。
  EvidenceDeadlineScheduler? _evidenceDeadlines; // 前台材料截止维护，独立拥有订阅与定时器。

  @override
  void initState() {
    super.initState();
    _deviceEventChannel.setMethodCallHandler(_handleDeviceEvent);
    widget.services.closeFrontend = _closeFrontend;
    final attachments = widget.services._attachments;
    final attachmentStore = widget.services._attachmentStore;
    unawaited(_analysis.start());
    _backupService = ManagedBackupService(
      exporter: DatabaseBackupService(
        database: _database,
        readAttachment: _missionService.readEvidenceImage,
        attachments: attachments,
        localResources: createLocalResourceStore(),
        development: DevelopmentBackupExporter(),
        developmentSource: DevelopmentSessionSourceAdapter(() => _development.client),
      ),
      restorer: DatabaseBackupRestorer(
        database: _database,
        files: attachmentStore,
        attachments: attachments,
        localResources: createLocalResourceStore(),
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
    // 主题与比例共同决定整棵界面，合并成一个监听避免双重重建。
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
        // 后台复用的通知编号先持久化，再允许系统唤醒。
        // 通知失败单独提示，仍安排系统自动执行；编号缺失只影响通知呈现。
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
    // Windows 通知插件在初始化时会同步回调平台生命周期；放到首帧之后，
    // 避免在 build/persistentCallbacks 阶段触发调度器断言。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 插件初始化可能永不返回；限时后按失败记录，恢复与退出才不会被拖住。
      _notificationInitialization = boundNotificationRuntime(
        _initNotifications(),
        name: 'notification initialization',
        onError: _logCloseFailure,
      );
      unawaited(_notificationInitialization!);
    });
    // 首帧先呈现品牌页；短暂过渡后才装载四个主页面。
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
        // Widget 测试可只装配 Flutter 界面。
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
    // Web 预览在准备完成后直接进入，避免调试浏览器中的封面拦住首次交互。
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
      // Flutter 测试和非 Android 宿主没有 Android 启动来源通道。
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
      // 引导状态是 UI 偏好；读取失败时不阻断主工作区，避免用户被困在启动页。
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
      // 下次启动仍会重新展示引导并再尝试保存。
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
    // 后台保留模型请求；麦克风单独结束，不能把切应用等同于用户停止AI。
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _assistant.setForeground(false);
      if (widget.services._overlay?.desktopVoiceActive != true) {
        unawaited(_assistantVoice.cancel());
      }
    }
    if (state == AppLifecycleState.detached) {
      _assistant.setForeground(false);
      if (widget.services._overlay == null) _assistant.stop();
    }
    if (state == AppLifecycleState.resumed) {
      _assistant.setForeground(true);
      _development.setForeground(true);
      widget.services._todayWidget?.refresh();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _development.setForeground(false);
    }
    final foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _evidenceDeadlines?.setForeground(foreground);
    widget.services.setAppForeground(foreground);
    final proactiveNotifier = _proactiveNotifier;
    if (proactiveNotifier != null) {
      unawaited(proactiveNotifier.onForegroundChanged(foreground));
    }
    if (foreground) {
      _analysis.wake();
      if (!_notificationsReady && !kIsWeb) unawaited(_retryNotifications());
      // 回到前台对账一次提醒调度（§7.1：只整理提醒，不写业务事实）。
      unawaited(_refreshNotifications());
      unawaited(_plannedMissions?.refreshSafely());
    }
  }

  /// 装配系统提醒：按平台选分发端，提醒偏好存应用支持目录（不进备份）。
  Future<void> _initNotifications() async {
    try {
      await _configureNotifications();
    } catch (error, stack) {
      debugPrint('通知初始化失败：$error\n$stack');
      _notifications?.reportFailure('提醒暂不可用，请稍后重试');
    } finally {
      if (mounted) {
        await _startProactiveNotifications();
        await _plannedMissions?.start().catchError((Object error) {
          debugPrint('计划任务调度初始化失败：$error');
          unawaited(_plannedMissions?.refreshSafely());
        });
      }
    }
  }

  /// 主动通知是独立通道；无包标识的 Windows 应用暂不可用。
  Future<void> _startProactiveNotifications() async {
    if (kIsWeb || _proactiveNotifier != null) return;
    final policy = widget.services.proactivePolicy;
    if (policy == null) return;
    final ProactiveNotificationPort port;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final dispatcher = _androidDispatcher;
      if (dispatcher == null) return;
      port = dispatcher.proactivePort;
    } else {
      // 无包标识的 Windows 应用调用插件会在原生层抛未捕获异常并 abort()，
      // Dart 侧无法兜底，只能跳过。
      if (defaultTargetPlatform == TargetPlatform.windows) {
        debugPrint('[notifications] Windows 主动通知暂不可用：$windowsNotificationUnavailableStatus');
      }
      return;
    }
    if (!mounted || _frontendClosed || _restoring) return;
    final notifier = ProactiveNotifier(
      inbox: widget.services._proactiveInboxStore,
      policy: policy,
      port: port,
      appForeground: () => widget.services.appForeground,
    );
    _proactiveNotifier = notifier;
    await notifier.start();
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
    // 整套重试（含关闭旧服务）都限时；恢复与退出不会等待不可信平台通道。
    final retry = boundNotificationRuntime(
      (() async {
        try {
          // 首次初始化可能还在读取平台能力；它已限时，最多等到超时后继续。
          await _notificationInitialization;
          if (!mounted || _frontendClosed || _restoring || _notificationsReady) {
            return;
          }
          await _notifications?.dispose();
          if (mounted && !_frontendClosed && !_restoring) {
            await _configureNotifications();
            await _startProactiveNotifications();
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
    unawaited(retry.whenComplete(() {
      if (identical(_notificationRetry, retry)) _notificationRetry = null;
    }));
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
    // 主动通知先按独立 payload 分流，绝不进入任务提醒的 ID/动作链路。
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
      _pendingProactiveInboxIds.add((
        inboxId: proactive.inboxId,
        actionId: actionId,
        quickReplies: proactive.quickReplies,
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
        quickReplies: item.quickReplies,
      );
    }
  }

  Future<void> _configureNotifications() async {
    if (kIsWeb) {
      // Web 没有系统提醒能力，也不能在运行期访问本机应用支持目录。
      debugPrint('当前浏览器不支持系统提醒');
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      // Windows 当前版本未接入系统提醒：记录明确状态，设置页显示只读说明，
      // 不再保留“初始化被临时跳过”的静默空入口。
      debugPrint('[notifications] $windowsNotificationUnavailableStatus');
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
        // 精确提醒权限按 capabilities.exactAlarms 定档（N3.1 实测补全）。
        exactAlarmsAllowed: (await _device.capabilities()).exactAlarms ?? false,
      );
    } else if (defaultTargetPlatform == TargetPlatform.windows) {
      // 当前 exe 直发形态无法撤销调度项，实测/MSIX 定档后再调整。
      dispatcher = WindowsNotificationDispatcher(
        plugin: plugin,
        canCancelScheduled: false,
      );
    } else {
      dispatcher = const UnsupportedNotificationDispatcher();
    }
    final dir = await getApplicationSupportDirectory();
    final store = ReminderStore(File('${dir.path}/reminders.json'));
    await store.load();
    final recovered = store.needsNotificationReset;
    if (recovered) {
      // 编号表已损坏，先撤销旧通知再允许重新分配，避免旧编号误指向新任务。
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
    // 进程由通知启动时，初始化回调不会补发启动意图，必须显式读取。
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
    if (widget.services._missionSync?.busy == true) {
      throw StateError('请等待任务同步结束后恢复备份');
    }
    if (_restoring ||
        _assistant.isBusy ||
        _goalService.packages?.busy == true) {
      throw StateError('请先结束助手或目标导入操作，再恢复备份');
    }
    setState(() => _restoring = true);
    try {
      _restoreShutdown = _stopForRestore();
      await _restoreShutdown;
      final result = await restore();
      if (mounted) {
        widget.onRestoreFinished(
          '备份已恢复：${result.counts['missions'] ?? 0} 项任务，${result.counts['records'] ?? 0} 条记录；若备份包含助手设置与 Key，会覆盖本机模型配置',
        );
      }
      return result;
    } catch (error) {
      if (mounted) {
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
    widget.services.stopExternalEntry();
    final stopped = await closeResources([
      (
        name: 'mission sync',
        close: () async => widget.services._missionSync?.close(),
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
        name: 'proactive notifications',
        close: () async => _proactiveNotifier?.dispose(),
      ),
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

  Future<void> _closeFrontend() async {
    _frontendClosed = true;
    _deviceEventChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _launchTimer?.cancel();
    if (_restoreShutdown == null) _plannedBridge?.dispose();
    // 关闭路径不等待不可信的平台 Future：初始化与重试已限时且记录失败，
    // 这里脱离等待，避免插件通道无响应拖住退出。
    unawaited(_notificationInitialization ?? Future<void>.value());
    unawaited(_notificationRetry ?? Future<void>.value());
    await closeResources([
      (name: 'restore', close: () async => _restoreShutdown),
      (name: 'deadlines', close: () async => _evidenceDeadlines?.dispose()),
      (
        name: 'planned missions',
        close: () async => _plannedMissions?.dispose(),
      ),
      (name: 'notifications', close: () async => _notifications?.dispose()),
      (
        name: 'proactive notifications',
        close: () async => _proactiveNotifier?.dispose(),
      ),
      (name: 'motion', close: _motionSettings.dispose),
      (name: 'theme', close: _themeSettings.dispose),
      (name: 'ui scale', close: _uiScaleSettings.dispose),
    ], onError: _logCloseFailure);
    _pendingNotificationResponses.clear();
    _pendingProactiveInboxIds.clear();
  }

  @override
  Widget build(BuildContext context) {
    // 外观与界面比例变化时重建 MaterialApp，主题与整体尺寸一起切换。
    return ListenableBuilder(
      listenable: _appearanceSettings,
      builder: (_, _) => MaterialApp(
        scaffoldMessengerKey: _messenger,
        title: 'MissionBook',
        // 页面没有 AppBar 时也需要与底色相反的状态栏图标；页面内 AppBar 会覆盖此默认。
        // 只声明状态栏字段，不改变系统导航栏原有配色。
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
                        operationTimeout: const Duration(seconds: 60),
                      ),
                      controller: _assistant,
                      development: _development,
                      voice: _assistantVoice,
                      missions: _missionService,
                      goals: _goalService,
                      backup: _backupService,
                      device: _device,
                      child: RecordScope(
                        service: _records,
                        memory: _memory,
                        analysis: _analysis,
                        web: _web,
                        goals: _goalService,
                        child: Stack(
                          children: [
                            AbsorbPointer(absorbing: _restoring, child: child!),
                            if (_restoring)
                              const Positioned.fill(
                                child: Material(
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        CircularProgressIndicator(),
                                        SizedBox(height: AppMetrics.spaceLg),
                                        Text('正在恢复数据，请稍候…'),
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
          // 中档保持系统原生的非线性文字缩放；只有小/高档才线性改写。
          if (factor == 1.0) return content;
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                MediaQuery.textScalerOf(context).scale(1) * factor,
              ),
            ),
            child: content,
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
        // build 可以重复执行，但这里始终传入已创建的同一个业务对象。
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
                    releaseChecker: widget.services._cloudApi,
                    missionSync: widget.services._missionSync,
                    proactiveOpenRequests:
                        widget.services.proactiveOpenRequests,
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
