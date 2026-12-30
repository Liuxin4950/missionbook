import '../widgets/app_notice.dart';
import '../../application/notifications/pending_request_notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_media.dart';
import '../../application/assistant/pending_request_service.dart';
import '../../application/backup/backup_service.dart';
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/release_check.dart';
import '../../application/goals/goal_service.dart';
import '../../application/missions/mission_service.dart';
import '../../application/notifications/app_notification_service.dart';
import '../../application/settings/appearance_settings.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../application/usage/app_usage_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/interaction_entities.dart';
import '../../domain/entities/pending_request.dart';
import '../assistant/entry/assistant_launcher.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/shared/capability_request_action.dart';
import '../assistant/shared/pending_request_center.dart';
import '../assistant/settings/assistant_settings_page.dart';
import '../goals/list/goals_page.dart';
import '../me/app_usage_page.dart';
import '../me/me_page.dart';
import '../me/release_dialog.dart';
import '../missions/detail/mission_detail_page.dart';
import '../missions/execution/mission_execution_page.dart';
import '../missions/history/mission_history_page.dart';
import '../missions/shared/active_missions_bar.dart';
import '../records/list/records_page.dart';
import '../today/today_page.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/detail_pane.dart';
import '../motion/app_motion_widgets.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.missionService,
    required this.goalService,
    required this.backupService,
    required this.device,
    this.notifications,
    this.assistant,
    this.assistantWorkspace,
    this.usage,
    this.releaseChecker,
    this.cloudAccount,
    this.snapshotSync,
    this.dataManagement,
    this.proactiveOpenRequests = const Stream.empty(),
    this.pendingRequests,
    this.requestDelivery,
    this.pendingRequestOpenRequests = const Stream.empty(),
    this.clock = DateTime.now,
  });
  final MissionService missionService;
  final GoalService goalService; // 由 App 装配并转交给目标页面。
  final BackupExporter backupService;
  final AppDevice device;

  // 通知动作的 UI 部分由外壳承接：打开 END 确认、旧按钮提示刷新。
  final AppNotificationService? notifications;
  final AssistantController? assistant;
  final AssistantRecordHandoff? assistantWorkspace;
  final AppUsageService? usage;
  final ReleaseChecker? releaseChecker;
  final CloudAccountController? cloudAccount;
  final SnapshotSyncService? snapshotSync;
  final DataManagementService? dataManagement;

  final Stream<String> proactiveOpenRequests;

  /// 统一待处理请求服务；为空时外部入口保持旧行为。
  final PendingRequestService? pendingRequests;
  final PendingRequestNotifier? requestDelivery;

  /// 菜单/悬浮/通知提出的打开请求，外壳按请求 target 路由。
  final Stream<String> pendingRequestOpenRequests;

  final DateTime Function() clock;

  @override
  State<AppShell> createState() {
    return _AppShellState();
  }
}

class _AppShellState extends State<AppShell> {
  static const _overlayChannel = MethodChannel(
    'mission_book/assistant_overlay',
  );
  int _selectedIndex = 0;
  final _visitedPages = <int>{0};

  // 窗口缩放只换显示位置，不重建页面（草稿、返回链都留在栈里）。
  final _detailPane = DetailPaneController();
  final _pageStackKey = GlobalKey();
  final _assistantEntry = GlobalKey<AssistantLauncherState>();
  final _assistantAnchor = LayerLink();
  StreamSubscription<NotificationUiAction>? _uiActions;
  StreamSubscription<String>? _proactiveOpenRequests;
  StreamSubscription<String>? _pendingRequestOpenRequests;
  bool _selectingPage = false;
  int _todayWidgetEntry = 0;
  MotionSettings? _motionSettings;

  static const _voiceSettingsRoute = 'voiceSettings';

  bool get _openSubpagesInPane =>
      MotionSettingsScope.maybeOf(context)?.settings.openSubpagesInPane ?? true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = MotionSettingsScope.maybeOf(context)?.settings;
    if (!identical(settings, _motionSettings)) {
      _motionSettings?.removeListener(_syncPanePreference);
      _motionSettings = settings;
      settings?.addListener(_syncPanePreference);
    }
    final enabled = settings?.openSubpagesInPane ?? true;
    if (_detailPane.openSubpagesInPane != enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPanePreference();
      });
    }
  }

  void _syncPanePreference() {
    final settings = _motionSettings;
    if (!mounted || settings == null) return;
    _detailPane.setOpenSubpagesInPane(settings.openSubpagesInPane);
  }

  void _message(String text) => showAppNotice(context, text);

  /// 原生入口只在移动端存在：其它平台静默跳过，只有真正的读取失败才提示。
  Future<void> _platformRead(
    Future<void> Function() read,
    String failure,
  ) async {
    try {
      await read();
    } on MissingPluginException {
      // 当前平台没有对应的原生入口。
    } on PlatformException {
      if (mounted) _message(failure);
    } on StateError {
      if (mounted) _message(failure);
    }
  }

  Future<void> _checkStartupRelease() async {
    final manager = widget.releaseChecker;
    if (manager is! ReleaseManager) return;
    final update = await manager.startup(widget.device);
    if (mounted && update != null) {
      await showReleaseDialog(context, manager, update);
    }
  }

  @override
  void initState() {
    super.initState();
    _overlayChannel.setMethodCallHandler(_handleOverlayCall);
    _listenNotifications();
    _proactiveOpenRequests = widget.proactiveOpenRequests.listen((inboxId) {
      unawaited(_openProactiveInbox(inboxId));
    });
    _pendingRequestOpenRequests = widget.pendingRequestOpenRequests.listen((
      requestId,
    ) {
      unawaited(_openPendingRequest(requestId));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_checkStartupRelease());
        widget.requestDelivery?.setSurfaceReady(true);
        unawaited(_consumeNewAssistantRequest());
        unawaited(_consumePendingAssistantOpen());
        unawaited(_consumeAssistantMission());
        unawaited(_consumeAssistantRecord());
        unawaited(_consumeWidgetOpen());
        unawaited(_consumeAssistantRoute());
      }
    });
  }

  Future<void> _consumeNewAssistantRequest() => _platformRead(() async {
    final payload = await _overlayChannel.invokeMethod<String>(
      'consumeAssistantRequest',
    );
    if (!mounted || payload == null) return;
    final result = await widget.requestDelivery?.handleResponse(
      payload,
      openOnly: true,
    );
    if (mounted && result?.status != PendingRequestActionResultStatus.opened) {
      _message('这条提醒已更新，请从助手入口查看');
    }
  }, '无法打开助手提问');

  Future<void> _handleOverlayCall(MethodCall call) async {
    if (call.method == 'pendingAssistantRequest') {
      await _consumeNewAssistantRequest();
    }
    if (call.method == 'pendingOpen') await _consumePendingAssistantOpen();
    if (call.method == 'pendingMission') await _consumeAssistantMission();
    if (call.method == 'pendingRecord') await _consumeAssistantRecord();
    if (call.method == 'pendingWidgetOpen') await _consumeWidgetOpen();
    if (call.method == 'pendingAssistantRoute') await _consumeAssistantRoute();
  }

  /// 菜单/悬浮/通知提出的待处理请求：只按请求 target 打开既有界面，
  /// 不在此处执行审批，避免外部入口绕过请求版本校验。
  Future<void> _openPendingRequest(String requestId) async {
    final service = widget.pendingRequests;
    if (!mounted || service == null) return;
    await service.start();
    if (widget.assistant case final assistant?) await assistant.initialize();
    await service.refresh();
    if (!mounted) return;
    final request = service.find(requestId);
    if (request == null) {
      _message('该待处理请求已失效，请从助手页面重新查看');
      return;
    }
    final target = request.header.target;
    if (target?.inboxId case final id?) {
      await openProactiveInboxUi(context, id);
      return;
    }
    if (request.header.source == PendingRequestSource.supervision &&
        target?.missionId != null) {
      await widget.assistant?.openMissionReference(target!.missionId!);
      if (mounted) await showAssistantConversation(context);
      return;
    }
    switch (request.header.kind) {
      case PendingRequestKind.operationApproval:
      case PendingRequestKind.planReview:
        await _openPendingOperation(target?.sessionId, target?.operationId);
        return;
      case PendingRequestKind.question:
        await _openPendingConversation(target?.sessionId);
        return;
      case PendingRequestKind.proactive:
        final inboxId = target?.inboxId ?? '';
        if (inboxId.isEmpty) {
          _message('该主动建议已失效');
          return;
        }
        await openProactiveInboxUi(context, inboxId);
        return;
      case PendingRequestKind.dshApproval:
      case PendingRequestKind.dshQuestion:
        await _openPendingDevelopment(target);
        return;
      case PendingRequestKind.capability:
        final handled = await openCapabilityPendingRequest(
          context,
          request.header.toSummary(),
        );
        if (!handled) await _openPendingSettings();
        return;
      case PendingRequestKind.recovery:
        await _openPendingConversation(target?.sessionId);
        if (mounted) _message('该请求已失效，可重新提出');
        return;
    }
  }

  Future<void> _openPendingOperation(
    String? sessionId,
    String? operationId,
  ) async {
    final assistant = widget.assistant;
    if (assistant == null) {
      _message('当前未装配助手，无法打开审查');
      return;
    }
    try {
      await assistant.initialize();
      if (sessionId != null && sessionId.isNotEmpty) {
        await assistant.openConversation(sessionId);
      }
      if (!mounted) return;
      if (operationId == null || operationId.isEmpty) {
        _message('这份提案已失效，请重新提出');
        return;
      }
      await showAssistantOperationReview(context, assistant, operationId);
    } catch (error, stack) {
      debugPrint('打开待处理审查失败：$error\n$stack');
      if (mounted) _message('无法打开待处理审查，请刷新后重试');
    }
  }

  Future<void> _openPendingConversation(String? sessionId) async {
    final assistant = widget.assistant;
    if (assistant == null) {
      _message('当前未装配助手，无法打开会话');
      return;
    }
    try {
      await assistant.initialize();
      if (sessionId != null && sessionId.isNotEmpty) {
        await assistant.openConversation(sessionId);
      }
      if (!mounted) return;
      await showAssistantConversation(context);
    } catch (error, stack) {
      debugPrint('打开待处理会话失败：$error\n$stack');
      if (mounted) _message('无法打开待处理会话，请刷新后重试');
    }
  }

  Future<void> _openPendingDevelopment(PendingRequestTarget? target) async {
    final development = AssistantScope.maybeOf(context)?.development;
    final sessionId = target?.developmentSessionId;
    try {
      if (development != null && sessionId != null && sessionId.isNotEmpty) {
        await development.openSession(sessionId);
      }
    } catch (error) {
      debugPrint('切换开发会话失败：$error');
    }
    if (!mounted) return;
    await showAssistantConversation(context);
  }

  Future<void> _openPendingSettings() async {
    final assistant = widget.assistant;
    if (assistant == null) {
      _message('当前未装配助手，无法打开设置');
      return;
    }
    final development = AssistantScope.maybeOf(context)?.development;
    try {
      await _detailPane.openFromWorkspace<void>(
        DetailPaneEntry(
          '助手设置',
          (_) => AssistantSettingsPage(
            controller: assistant,
            development: development,
          ),
        ),
        replace: DetailPaneReplace.all,
        openInPane: _openSubpagesInPane,
      );
    } catch (error, stack) {
      debugPrint('打开助手设置失败：$error\n$stack');
      if (mounted) _message('无法打开助手设置，请从设置进入');
    }
  }

  Future<void> _openProactiveInbox(String raw) async {
    final assistant = widget.assistant;
    if (!mounted || assistant == null) return;
    var inboxId = raw;
    var actionId = '';
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          inboxId = decoded['inboxId'] as String? ?? raw;
          actionId = decoded['actionId'] as String? ?? '';
        }
      } catch (_) {
        // 非 JSON 载荷按纯 inboxId 处理。
      }
    }

    final answer = _proactiveAnswer(inboxId, actionId);
    if (answer != null) {
      final result = await assistant.submitInteraction(answer);
      if (!mounted) return;
      if (result.isSuccess) {
        if (result.message != null) _message(result.message!);
        return;
      }
      if (result.message != null) _message(result.message!);
    }
    await openProactiveInboxUi(context, inboxId);
  }

  InteractionAnswer? _proactiveAnswer(String inboxId, String rawAction) {
    if (rawAction.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawAction);
      if (decoded is! Map || decoded['type'] != 'answer') return null;
      final requestId = decoded['requestId'];
      final version = decoded['version'];
      final optionId = decoded['optionId'];
      if (requestId != 'proactive:$inboxId' ||
          version is! String ||
          version.isEmpty ||
          optionId is! String ||
          !RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$').hasMatch(optionId)) {
        return null;
      }
      return InteractionAnswer(
        requestId: 'proactive:$inboxId',
        version: version,
        optionIds: [optionId],
      );
    } on Object {
      // 旧版或损坏的通知动作只打开当前真实请求，不按旧下标执行。
      return null;
    }
  }

  Future<void> _consumePendingAssistantOpen() => _platformRead(() async {
    final pending = await _overlayChannel.invokeMethod<bool>(
      'consumePendingOpen',
    );
    if (pending != true || !mounted) return;
    final id = await _overlayChannel.invokeMethod<String>(
      'consumeAssistantSession',
    );
    if (!mounted) return;
    if (id != null && widget.assistant != null) {
      await widget.assistant!.initialize();
      if (!mounted) return;
      await widget.assistant!.openConversation(id);
    }
    if (!mounted) return;
    final entry = _assistantEntry.currentState;
    if (entry != null && ModalRoute.of(context)?.isCurrent == true) {
      await entry.openGlobalAssistant();
    } else {
      await widget.assistant?.prepareExternalEntry();
      if (mounted) await showAssistantConversation(context);
    }
  }, '当前会话正在运行，或提醒已删除');

  Future<void> _consumeAssistantMission() => _platformRead(() async {
    final id = await _overlayChannel.invokeMethod<String>(
      'consumePendingMission',
    );
    if (!mounted || id == null) return;
    await _openExternalMission(id);
  }, '无法打开任务，请从日程重新查看');

  Future<void> _consumeWidgetOpen() => _platformRead(() async {
    final entry = await _overlayChannel.invokeMapMethod<String, String?>(
      'consumeWidgetOpen',
    );
    if (!mounted || entry == null) return;
    if (entry['route'] == 'usage') {
      final usage = widget.usage;
      if (usage != null) {
        await _detailPane.openFromWorkspace<void>(
          DetailPaneEntry(
            '屏幕使用',
            (_) => AppUsagePage(service: usage, clock: widget.clock),
          ),
          openInPane: _openSubpagesInPane,
        );
      }
      return;
    }
    final id = entry['missionId'];
    if (id != null) {
      await _openExternalMission(id);
    } else if (await _detailPane.clear() && mounted) {
      _assistantEntry.currentState?.resetContext();
      setState(() {
        _selectedIndex = 0;
        _todayWidgetEntry++;
      });
    }
  }, '无法打开桌面任务，请从日程重新查看');

  Future<void> _consumeAssistantRecord() {
    final bridge = widget.assistantWorkspace;
    if (bridge == null) return Future<void>.value();
    return _platformRead(() async {
      final id = await _overlayChannel.invokeMethod<String>(
        'consumeAssistantRecord',
      );
      if (!mounted || id == null) return;
      final draft = bridge.takeRecord(id);
      if (draft == null) {
        _message('这张截图已失效');
        return;
      }
      await _detailPane.openFromWorkspace<void>(
        DetailPaneEntry(
          '新建记录',
          (_) => RecordEditor(
            initialImage: draft.bytes,
            missionId: draft.missionId,
          ),
        ),
        openInPane: _openSubpagesInPane,
      );
    }, '无法打开记录草稿');
  }

  Future<void> _consumeAssistantRoute() => _platformRead(() async {
    final entry = await _overlayChannel.invokeMapMethod<String, String?>(
      'consumeAssistantRoute',
    );
    final route = entry?['route'];
    if (!mounted || route == null) return;
    if (route != _voiceSettingsRoute) {
      _message('无法识别该助手入口，请从助手设置进入');
      return;
    }
    await _openAssistantVoiceSettings();
  }, '无法打开语音设置，请从助手设置进入');

  Future<void> _openAssistantVoiceSettings() async {
    final controller = widget.assistant;
    if (controller == null) {
      _message('当前未装配助手，无法打开语音设置');
      return;
    }
    try {
      await _detailPane.openFromWorkspace<void>(
        DetailPaneEntry(
          '助手设置',
          (_) => AssistantSettingsPage(
            controller: controller,
            development: AssistantScope.maybeOf(context)?.development,
            initialSection: AssistantSettingsSection.speech,
          ),
        ),
        replace: DetailPaneReplace.all,
        openInPane: _openSubpagesInPane,
      );
    } catch (error, stack) {
      debugPrint('打开语音设置失败：$error\n$stack');
      if (mounted) {
        _message('无法打开语音设置，请从助手设置进入');
      }
    }
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notifications != widget.notifications) {
      unawaited(_uiActions?.cancel());
      _listenNotifications();
    }
  }

  void _listenNotifications() {
    _uiActions = widget.notifications?.uiActions.listen((_) {
      _drainNotificationUi();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drainNotificationUi();
    });
  }

  void _drainNotificationUi() {
    final notifications = widget.notifications;
    final actions = notifications?.takePendingUiActions() ?? [];
    final overflowNotice = notifications?.consumeUiQueueOverflowNotice();
    if (overflowNotice != null && mounted) {
      _message(overflowNotice);
    }
    for (final action in actions) {
      unawaited(_handleNotificationUi(action));
    }
  }

  /// 通知动作的 UI 接手（§7.2）：停止后打开 END 确认；旧按钮只提示刷新。
  Future<void> _handleNotificationUi(NotificationUiAction action) async {
    if (!mounted) return;
    try {
      if (action.result == NotificationActionResult.openEndConfirm ||
          action.result == NotificationActionResult.openMission) {
        await _openExternalMission(
          action.missionId,
          openEndConfirm:
              action.result == NotificationActionResult.openEndConfirm,
        );
        return;
      }
      if (!mounted) return;
      _message(action.message ?? '任务已有新进展，请刷新后重试');
    } catch (error, stack) {
      debugPrint('通知动作处理失败：$error\n$stack');
      if (mounted) {
        _message('任务读取失败，请刷新后重试');
      }
    }
  }

  Future<void> _selectPage(int index) async {
    if (_selectingPage || index == _selectedIndex) return;
    _selectingPage = true;
    try {
      // 切主导航先处理右栏及草稿守卫，否则新页面只会在旧面板下面切换。
      if (!await _detailPane.clear() || !mounted) return;
      _assistantEntry.currentState?.resetContext();
      setState(() {
        _selectedIndex = index;
        _visitedPages.add(index);
      });
    } finally {
      _selectingPage = false;
    }
  }

  Future<void> _openExternalMission(
    String id, {
    bool openEndConfirm = false,
  }) async {
    final detail = await widget.missionService.findDetail(missionId: id);
    if (!mounted) return;
    if (detail == null) {
      _message('任务已不存在');
      return;
    }
    final executing = const {
      MissionPhase.running,
      MissionPhase.paused,
      MissionPhase.reportPending,
    }.contains(detail.phase);
    await _detailPane.openFromWorkspace<void>(
      DetailPaneEntry(
        executing ? '任务执行' : '任务详情',
        (_) => executing
            ? MissionExecutionPage(
                detail: detail,
                service: widget.missionService,
                clock: widget.clock,
                openEndConfirm: openEndConfirm,
              )
            : MissionDetailPage(
                missionId: id,
                missionService: widget.missionService,
              ),
        // 任务工作区与表单同宽；子页面（执行/报告/记录）继承这一宽度。
        maxWidth: AppLayout.formMaxWidth,
      ),
      replace: DetailPaneReplace.all,
      openInPane: _openSubpagesInPane,
    );
  }

  @override
  void dispose() {
    _motionSettings?.removeListener(_syncPanePreference);
    widget.requestDelivery?.setSurfaceReady(false);
    _overlayChannel.setMethodCallHandler(null);
    unawaited(_uiActions?.cancel());
    unawaited(_proactiveOpenRequests?.cancel());
    unawaited(_pendingRequestOpenRequests?.cancel());
    _detailPane.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      if (_visitedPages.contains(0))
        TodayPage(
          key: ValueKey(_todayWidgetEntry),
          missionService: widget.missionService,
          goalService: widget.goalService,
          usage: widget.usage,
          clock: widget.clock,
          active: _selectedIndex == 0,
        )
      else
        const SizedBox.shrink(key: ValueKey('unvisited-page-0')),
      if (_visitedPages.contains(1))
        GoalsPage(
          service: widget.goalService,
          missionService: widget.missionService,
          active: _selectedIndex == 1,
        )
      else
        const SizedBox.shrink(key: ValueKey('unvisited-page-1')),
      if (_visitedPages.contains(2))
        MissionHistoryPage(
          service: widget.missionService,
          active: _selectedIndex == 2,
        )
      else
        const SizedBox.shrink(key: ValueKey('unvisited-page-2')),
      if (_visitedPages.contains(3))
        MePage(
          missions: widget.missionService,
          goals: widget.goalService,
          device: widget.device,
          backup: widget.backupService,
          notifications: widget.notifications,
          usage: widget.usage,
          releaseChecker: widget.releaseChecker,
          cloudAccount: widget.cloudAccount,
          snapshotSync: widget.snapshotSync,
          dataManagement: widget.dataManagement,
          clock: widget.clock,
          active: _selectedIndex == 3,
        )
      else
        const SizedBox.shrink(key: ValueKey('unvisited-page-3')),
    ];
    final pageBody = KeyedSubtree(
      key: _pageStackKey,
      child: AppContentTransition(
        identity: _selectedIndex,
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            for (var index = 0; index < pages.length; index++)
              TickerMode(
                enabled: index == _selectedIndex,
                child: pages[index],
              ), // 只在选中时才启动动画
          ],
        ),
      ),
    );
    final body = AssistantEntryScope(
      openNode: (id) => _assistantEntry.currentState?.openNodeMenu(id),
      child: pageBody,
    );
    // 侧栏 vs 底部胶囊只按宽度分档：横屏矮窗口（宽 ≥600、高 <480）保留可滚动侧栏以让出纵向阅读空间。
    final compact =
        AppLayout.windowClassForWidth(MediaQuery.sizeOf(context).width) ==
        WindowClass.compact;
    return DetailPaneScope(
      controller: _detailPane,
      child: ListenableBuilder(
        listenable: _detailPane,
        builder: (context, _) {
          final paneFullScreen = _detailPane.isPaneFullScreen;
          final windowSize = MediaQuery.sizeOf(context);
          final windowWidth = windowSize.width;
          final shellSplit =
              _detailPane.hasContent &&
              !paneFullScreen &&
              !compact &&
              windowSize.height >= AppLayout.compactHeight &&
              AppLayout.canSplitPane(
                math.max(
                  0.0,
                  windowWidth - AppLayout.railWidthForWindow(windowWidth),
                ),
              );
          final shellPaused = _detailPane.hasContent && !shellSplit;
          final keepSideRail =
              !compact && shellPaused && _detailPane.keepsSideRail;
          final pageBodyPaused = TickerMode(enabled: !shellPaused, child: body);
          final shell = compact
              ? Scaffold(
                  key: const Key('nav-capsule'),
                  extendBody: true,
                  body: pageBodyPaused,
                  bottomNavigationBar: _detailPane.hasContent && paneFullScreen
                      ? null
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ActiveMissionsBar(
                              service: widget.missionService,
                              clock: widget.clock,
                            ),
                            _buildNavigationBar(),
                          ],
                        ),
                )
              : Scaffold(
                  key: const Key('nav-side-rail'),
                  extendBody: true,
                  body: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 悬浮栏只占内容区中央，侧栏沿用窗口自身的底部安全区。
                      MediaQuery(
                        data: MediaQuery.of(context),
                        child: _buildSideRail(),
                      ),
                      const VerticalDivider(
                        width: AppMetrics.strokeThin,
                        thickness: AppMetrics.strokeThin,
                      ),
                      Expanded(
                        child: Builder(
                          builder: (innerContext) {
                            final inner = MediaQuery.of(innerContext);
                            final bottom = math.max(
                              inner.padding.bottom,
                              MediaQuery.paddingOf(context).bottom,
                            );
                            return MediaQuery(
                              data: inner.copyWith(
                                padding: inner.padding.copyWith(bottom: bottom),
                              ),
                              child: Offstage(
                                offstage: keepSideRail,
                                child: ExcludeFocus(
                                  excluding: keepSideRail,
                                  child: pageBodyPaused,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  bottomNavigationBar:
                      keepSideRail || (_detailPane.hasContent && paneFullScreen)
                      ? null
                      : Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: AppLayout.railWidthForWindow(windowWidth),
                          ),
                          child: ActiveMissionsBar(
                            service: widget.missionService,
                            clock: widget.clock,
                          ),
                        ),
                );
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final railWidth = compact
                  ? 0.0
                  : AppLayout.railWidthForWindow(width);
              final contentWidth = math.max(0.0, width - railWidth);
              final canSplit =
                  !compact &&
                  MediaQuery.sizeOf(context).height >=
                      AppLayout.compactHeight &&
                  AppLayout.canSplitPane(contentWidth);
              final split =
                  _detailPane.hasContent && canSplit && !paneFullScreen
                  ? _detailPane.resolvePaneGeometry(
                      windowWidth: width,
                      railWidth: railWidth,
                    )
                  : null;
              double paneWidth;
              double workspaceWidth;
              if (split != null) {
                workspaceWidth = split.workspaceWidth;
                paneWidth = split.rightPaneWidth;
              } else if (_detailPane.hasContent) {
                paneWidth = keepSideRail
                    ? contentWidth - AppMetrics.strokeThin
                    : width;
                workspaceWidth = width;
              } else {
                paneWidth = 0;
                workspaceWidth = width;
              }
              final workspaceHidden =
                  _detailPane.hasContent && split == null && !keepSideRail;
              final paneHidden = false;
              final showDoor = split != null;
              final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
              return _PaneLayoutGuard(
                controller: _detailPane,
                availableWidth: split?.availableWidth ?? 0,
                canSplit: canSplit,
                hasContent: _detailPane.hasContent,
                child: MediaQuery.removeViewInsets(
                  context: context,
                  removeBottom: true,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    child: ColoredBox(
                      key: const Key('workspace-background'),
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          PositionedDirectional(
                            start: 0,
                            top: 0,
                            bottom: 0,
                            width: workspaceWidth,
                            child: Offstage(
                              offstage: workspaceHidden,
                              child: ExcludeFocus(
                                excluding: workspaceHidden,
                                child: shell,
                              ),
                            ),
                          ),
                          PositionedDirectional(
                            end: 0,
                            top: 0,
                            bottom: 0,
                            width: paneWidth,
                            child: Offstage(
                              offstage: paneHidden,
                              child: ExcludeFocus(
                                excluding: paneHidden,
                                child: TickerMode(
                                  enabled: !paneHidden,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      DetailPaneHost(
                                        controller: _detailPane,
                                        active: !paneHidden,
                                        restoreSplitOnBack:
                                            paneFullScreen && canSplit,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (showDoor)
                            PositionedDirectional(
                              end: split.doorOffset,
                              top: 0,
                              bottom: 0,
                              width: AppLayout.splitDoorWidth,
                              child: SafeArea(
                                left: false,
                                right: false,
                                child: PaneSplitDoor(
                                  controller: _detailPane,
                                  availableWidth: split.availableWidth,
                                  rightPaneWidth: split.dragStartWidth,
                                  textDirection: Directionality.of(context),
                                ),
                              ),
                            ),
                          if (widget.requestDelivery case final delivery?)
                            if (widget.assistant case final assistant?)
                              AssistantRequestOverlay(
                                link: _assistantAnchor,
                                delivery: delivery,
                                editing: bottomInset > 0,
                                assistantName: assistant.persona.name,
                                onOpen: _openPendingRequest,
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  static const _railDestinations =
      <({String label, IconData icon, IconData selected})>[
        (label: '今天', icon: Icons.home_outlined, selected: Icons.home_rounded),
        (
          label: '目标',
          icon: Icons.track_changes_outlined,
          selected: Icons.track_changes,
        ),
        (label: '历史', icon: Icons.schedule_outlined, selected: Icons.schedule),
        (label: '我的', icon: Icons.person_outline, selected: Icons.person),
      ];

  final _railItemKeys = List.generate(4, (_) => GlobalKey());

  ({double labelSlot, bool vertical}) _railLabelGeometry(
    BuildContext context,
    double itemWidth,
  ) {
    final available =
        itemWidth -
        AppMetrics.spaceMd * 2 -
        AppMetrics.iconLg -
        AppMetrics.spaceSm;
    final base = Theme.of(context).textTheme.labelMedium!;
    final style = base.copyWith(fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var widest = 0.0;
    for (final destination in _railDestinations) {
      final painter = TextPainter(
        text: TextSpan(text: destination.label, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    if (widest > available) return (labelSlot: 0, vertical: true);
    return (labelSlot: widest.ceilToDouble(), vertical: false);
  }

  Widget _buildSideRail() {
    final expanded = AppLayout.useExtendedRail(context);
    final itemWidth = expanded ? 160.0 : 72.0;
    final label = expanded
        ? _railLabelGeometry(context, itemWidth)
        : (labelSlot: 0.0, vertical: true);
    return SizedBox(
      key: const Key('navigation-rail-width'),
      width: expanded ? 176 : 88,
      child: SafeArea(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.appColors.card,
            border: Border(
              right: BorderSide(color: context.appColors.hairline),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AppMetrics.spaceLg,
              horizontal: AppMetrics.spaceSm,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppMetrics.spaceSm,
                            bottom: AppMetrics.spaceXxl,
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            child: Align(
                              alignment: Alignment.center,
                              child: expanded
                                  ? Text(
                                      'MissionBook',
                                      key: const Key('navigation-brand'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleLarge,
                                    )
                                  : const Icon(Icons.book_outlined, size: 28),
                            ),
                          ),
                        ),
                        _RailSelectionIndicator(
                          selectedIndex: _selectedIndex,
                          itemKeys: _railItemKeys,
                          child: Column(
                            children: [
                              for (
                                var index = 0;
                                index < _railDestinations.length;
                                index++
                              )
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: AppMetrics.spaceXs,
                                  ),
                                  child: SizedBox(
                                    key: _railItemKeys[index],
                                    width: itemWidth,
                                    child: _navigationItem(
                                      index,
                                      _railDestinations[index].label,
                                      _railDestinations[index].icon,
                                      _railDestinations[index].selected,
                                      extended: expanded,
                                      vertical: label.vertical,
                                      labelSlotWidth: label.labelSlot,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        if (widget.assistant != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppMetrics.spaceMd,
                              horizontal: AppMetrics.spaceLg,
                            ),
                            child: Align(
                              alignment: Alignment.center,
                              child: _anchoredLauncher(
                                AssistantLauncher(
                                  key: _assistantEntry,
                                  navigationRailWidth: expanded ? 176 : 88,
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
      ),
    );
  }

  Widget _anchoredLauncher(AssistantLauncher launcher) {
    if (widget.requestDelivery == null) return launcher;
    // 矮窗口的侧栏会滚动到屏幕外，此时提醒使用安全区内的默认位置。
    if (launcher.navigationRailWidth != null &&
        MediaQuery.sizeOf(context).height < AppLayout.compactHeight) {
      return launcher;
    }
    return CompositedTransformTarget(link: _assistantAnchor, child: launcher);
  }

  Widget _buildNavigationBar() {
    final margin = AppLayout.horizontalPadding(context);
    return SafeArea(
      top: false,
      minimum: EdgeInsets.fromLTRB(
        margin,
        AppMetrics.spaceSm,
        margin,
        AppMetrics.spaceMd,
      ),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppLayout.maxPageWidth),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              boxShadow: [
                BoxShadow(
                  color: context.appColors.primary.withValues(alpha: 0.07),
                  blurRadius: AppMetrics.shadowBlur,
                  offset: const Offset(0, AppMetrics.shadowOffsetY),
                ),
              ],
            ),
            child: Material(
              color: context.appColors.card,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceXs),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const launcherSize = 50.0;
                    final assistantSlotWidth = widget.assistant == null
                        ? 0.0
                        : launcherSize + AppMetrics.spaceSm * 2;
                    final itemWidth =
                        (constraints.maxWidth - assistantSlotWidth) / 4;
                    return Stack(
                      children: [
                        AnimatedPositionedDirectional(
                          key: ValueKey(
                            MediaQuery.disableAnimationsOf(context),
                          ),
                          duration: AppMotion.resolve(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.spatialCurveOf(context),
                          start:
                              itemWidth * _selectedIndex +
                              (_selectedIndex >= 2 ? assistantSlotWidth : 0),
                          top: 0,
                          bottom: 0,
                          width: itemWidth,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppMetrics.spaceXs,
                            ),
                            child: _navigationSelection(),
                          ),
                        ),
                        Row(
                          children: [
                            for (
                              var index = 0;
                              index < _railDestinations.length;
                              index++
                            ) ...[
                              if (index == 2 && widget.assistant != null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppMetrics.spaceSm,
                                  ),
                                  child: _anchoredLauncher(
                                    AssistantLauncher(
                                      key: _assistantEntry,
                                      size: launcherSize,
                                    ),
                                  ),
                                ),
                              _navigationItem(
                                index,
                                _railDestinations[index].label,
                                _railDestinations[index].icon,
                                _railDestinations[index].selected,
                                inCapsule: true,
                              ),
                            ],
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navigationSelection() => Center(
    child: AspectRatio(
      aspectRatio: 1,
      child: DecoratedBox(
        key: const Key('navigation-selection-surface'),
        decoration: ShapeDecoration(
          color: context.appColors.primarySoft,
          shape: const CircleBorder(),
        ),
        child: const SizedBox.expand(),
      ),
    ),
  );

  Widget _navigationItem(
    int index,
    String label,
    IconData icon,
    IconData selectedIcon, {
    bool inCapsule = false,
    bool extended = false,
    bool vertical = false,
    double labelSlotWidth = 0,
  }) {
    final selected = index == _selectedIndex;
    final foreground = selected
        ? context.appColors.primary
        : context.appColors.textSecondary;

    void selectPage() {
      _selectPage(index);
    }

    final duration = AppMotion.resolve(context, AppMotion.quick);
    final iconWidget = SizedBox(
      key: ValueKey('navigation-icon-$index'),
      width: AppMetrics.iconLg,
      height: AppMetrics.iconLg,
      child: AnimatedScale(
        key: ValueKey(duration),
        scale: selected ? 1.06 : 1,
        duration: duration,
        curve: AppMotion.spatialCurveOf(context),
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: foreground),
          duration: duration,
          curve: AppMotion.curveOf(context),
          builder: (_, color, _) => Icon(
            selected ? selectedIcon : icon,
            size: AppMetrics.iconLg,
            color: color,
          ),
        ),
      ),
    );
    final labelWidget = AnimatedDefaultTextStyle(
      key: ValueKey(duration),
      duration: duration,
      curve: AppMotion.curveOf(context),
      style:
          (extended
                  ? Theme.of(context).textTheme.labelMedium!
                  : Theme.of(context).textTheme.labelSmall!)
              .copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: foreground,
              ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 2,
        softWrap: true,
      ),
    );
    final content = inCapsule
        ? (extended
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    iconWidget,
                    const SizedBox(width: AppMetrics.spaceSm),
                    labelWidget,
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconWidget,
                    const SizedBox(height: 2),
                    labelWidget,
                  ],
                ))
        : Center(
            child: extended && !vertical
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconWidget,
                      const SizedBox(width: AppMetrics.spaceSm),
                      SizedBox(
                        width: labelSlotWidth,
                        child: Align(
                          alignment: Alignment.center,
                          child: labelWidget,
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconWidget,
                      const SizedBox(height: 2),
                      labelWidget,
                    ],
                  ),
          );
    if (!inCapsule) {
      return Semantics(
        key: ValueKey('navigation-item-$index'),
        label: label,
        selected: selected,
        button: true,
        onTap: selectPage,
        excludeSemantics: true,
        child: AppPillButton(
          onPressed: selectPage,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: AppMetrics.touchTargetMin,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd,
              vertical: AppMetrics.spaceSm,
            ),
            child: content,
          ),
        ),
      );
    }
    final button = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
      child: AppInteractiveSurface(
        key: ValueKey('navigation-item-$index'),
        selected: selected,
        selectedColor: Colors.transparent,
        baseColor: Colors.transparent,
        onTap: selectPage,
        shape: const CircleBorder(),
        showHoverWhenSelected: false,
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: AppMetrics.spaceXs,
        ),
        child: content,
      ),
    );
    return Expanded(child: button);
  }
}

class _RailSelectionIndicator extends StatefulWidget {
  const _RailSelectionIndicator({
    required this.selectedIndex,
    required this.itemKeys,
    required this.child,
  });

  final int selectedIndex;
  final List<GlobalKey> itemKeys;
  final Widget child;

  @override
  State<_RailSelectionIndicator> createState() =>
      _RailSelectionIndicatorState();
}

class _RailSelectionIndicatorState extends State<_RailSelectionIndicator> {
  Rect? _selectionRect;
  bool _measureScheduled = false;

  @override
  void didUpdateWidget(covariant _RailSelectionIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final rect = _measureNow();
    if (rect != null) _selectionRect = rect;
    if (oldWidget.selectedIndex != widget.selectedIndex) _scheduleMeasure();
  }

  Rect? _measureNow() {
    final box =
        widget.itemKeys[widget.selectedIndex].currentContext?.findRenderObject()
            as RenderBox?;
    final self = context.findRenderObject() as RenderBox?;
    if (box == null || self == null || !box.attached || !self.attached) {
      return null;
    }
    if (!box.hasSize || !self.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: self) & box.size;
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final rect = _measureNow();
      if (rect == null || rect == _selectionRect) return;
      setState(() => _selectionRect = rect);
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMeasure();
    final duration = AppMotion.resolve(context, AppMotion.standard);
    final rect = _selectionRect;
    return Stack(
      children: [
        if (rect != null)
          AnimatedPositioned(
            key: ValueKey(duration),
            duration: duration,
            curve: AppMotion.spatialCurveOf(context),
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: IgnorePointer(
              child: _railSelectionSurface(context, pill: true),
            ),
          ),
        widget.child,
      ],
    );
  }
}

Widget _railSelectionSurface(BuildContext context, {bool pill = false}) =>
    DecoratedBox(
      key: const Key('navigation-selection-surface'),
      decoration: ShapeDecoration(
        color: context.appColors.primarySoft,
        shape: pill
            ? const StadiumBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
      ),
      child: const SizedBox.expand(),
    );

class _PaneLayoutGuard extends StatefulWidget {
  const _PaneLayoutGuard({
    required this.controller,
    required this.availableWidth,
    required this.canSplit,
    required this.hasContent,
    required this.child,
  });

  final DetailPaneController controller;
  final double availableWidth;
  final bool canSplit;
  final bool hasContent;
  final Widget child;

  @override
  State<_PaneLayoutGuard> createState() => _PaneLayoutGuardState();
}

class _PaneLayoutGuardState extends State<_PaneLayoutGuard> {
  @override
  void didUpdateWidget(covariant _PaneLayoutGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.availableWidth == widget.availableWidth &&
        oldWidget.canSplit == widget.canSplit &&
        oldWidget.hasContent == widget.hasContent) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.cancelPaneResize();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
