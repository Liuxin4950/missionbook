import '../records/list/records_page.dart';
import '../records/shared/record_scope.dart';
import '../widgets/app_date_picker.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../application/missions/mission_service.dart';
import '../../application/goals/goal_service.dart';
import '../../application/usage/app_usage_service.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_metrics.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/colors.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/shared/assistant_proactive_hint_card.dart';
import '../widgets/app_page_header.dart';

import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';
import '../missions/form/mission_form_page.dart';
import '../missions/detail/mission_detail_page.dart';
import '../missions/execution/mission_execution_page.dart';
import '../missions/all/all_missions_page.dart';
import '../missions/record/mission_record_workspace.dart';
import '../me/app_usage_page.dart';
import 'today_display.dart' as display;
import 'today_usage_card.dart';
import 'schedule_section.dart';
import 'empty_schedule.dart';
import '../missions/all/mission_timetable.dart';
import '../missions/all/timetable_layout.dart';
import '../widgets/app_section_card.dart';
import '../widgets/app_empty_state.dart';
import '../widgets/app_segmented_control.dart';
import '../widgets/app_animated_size.dart';
import '../../domain/entities/mission_schedule_revision.dart';
import '../../domain/entities/scheduled_mission.dart';
import '../missions/shared/mission_phase_display.dart';
import '../missions/shared/mission_phase_icon.dart';
import '../../domain/entities/mission_detail.dart';
import '../../domain/entities/mission_phase.dart';
import '../../domain/entities/proactive_inbox.dart';

part 'today_header.dart';
part 'today_sections.dart';

// 本页负责加载和导航；日程布局由 ScheduleSection 复用，日期和窗口选择由 display 处理。
// App 创建一个 MissionService，AppShell 将同一份引用传到这里。
// 本页用 findScheduledOn 读列表，也把同一个服务传给创建页和详情页。
/// 展示所选计划日期的任务，并处理刷新、日期选择和打开创建/详情页。
class TodayPage extends StatefulWidget {
  const TodayPage({
    super.key,
    required this.missionService,
    this.goalService,
    this.usage,
    this.clock = DateTime.now,
    this.active = true,
    this.initialDate,
    this.fullSchedule = false,
  });

  final MissionService missionService;
  final GoalService? goalService;

  /// 平板右栏的屏幕使用卡片使用；不支持本机使用记录的平台不显示。
  final AppUsageService? usage;
  final DateTime? initialDate;
  final bool fullSchedule;

  /// 默认读取真实时钟；测试可提供可控时刻，不改系统时间或数据库。
  final DateTime Function() clock;
  final bool active;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> with WidgetsBindingObserver {
  // 加载期间保留旧快照；成功后按日期交叉淡化，避免整块内容平移。
  DateTime get _displayedDate =>
      _loadedDate == null ? _selectedDate : DateTime.parse(_loadedDate!);
  DateTime get _today => tz.TZDateTime.from(
    widget.clock(),
    tz.getLocation(defaultScheduleTimeZone),
  );
  // 页面只保存四类信息：选了哪天、查到了什么、是否在等、有没有错误。
  late DateTime _selectedDate;
  double _daySwipe = 0;

  void _endDaySwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_daySwipe.abs() < 56 && velocity.abs() < 450) {
      return;
    }
    final next = _daySwipe.abs() >= 56 ? _daySwipe < 0 : velocity < 0;
    final date = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day + (next ? 1 : -1),
    );
    if (date.year < 1 || date.year > 9999) {
      return;
    }
    unawaited(_changeDate(date));
  }

  display.TodayMissionGroups _missions =
      const display.TodayMissionGroups.empty();
  bool _isLoading = false;
  bool _isChangingDate = false;
  String? _errorText;
  // 成功读到空列表也有有效快照；不能用任务数量判断是否需要整块加载。
  String? _loadedDate;

  // 快速切换日期时，请求可能乱序返回；只接收最后一次请求的结果。
  int _loadRequest = 0;
  bool _isOpeningCreate = false;
  bool _isOpeningDetail = false;
  bool _isPickingDate = false;
  bool _isOpeningSchedules = false;
  bool _isOpeningAllMissions = false;
  bool _isOpeningUsage = false;
  bool _isOpeningRecord = false;
  bool _dayTimeline = true;
  StreamSubscription<void>? _changes;
  bool _refreshWhenActive = false;
  // 跨日待补与所选排期日期分开；不让昨天结束的任务在今天失去材料入口。
  List<MissionDetail> _pendingEvidence = const [];
  List<ScheduledMission> _scheduled = const [];
  var _sideSectionsKey = GlobalKey();

  // 入口一：Flutter 创建 State 后调用一次，默认选择上海日历的今天并读取。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedDate = DateUtils.dateOnly(
      widget.initialDate ??
          tz.TZDateTime.from(
            widget.clock(),
            tz.getLocation(defaultScheduleTimeZone),
          ),
    );
    if (widget.active) _loadMissions();
    // listen 在这里“登记回调”，不是立即查询；服务以后 add 一次才调用一次回调。
    // (_) 中的 _ 表示忽略无内容的通知；_changes 保存订阅，以便 dispose 时取消。
    // 与服务共用同一个对象引用，才能收到它发出的通知。
    // 双栏时列表与详情同时可见，子页提交后也要立即重读，不能等返回才刷新。
    _changes = widget.missionService.changes.listen((_) {
      if (widget.active) {
        unawaited(_loadMissions());
      } else {
        _refreshWhenActive = true;
      }
    });
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TodayPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final serviceChanged = oldWidget.missionService != widget.missionService;
    if (serviceChanged) {
      _loadedDate = null;
      unawaited(_changes?.cancel());
      _changes = widget.missionService.changes.listen((_) {
        if (widget.active) {
          unawaited(_loadMissions());
        } else {
          _refreshWhenActive = true;
        }
      });
    }
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        if (_refreshWhenActive || serviceChanged || _loadedDate == null) {
          _refreshWhenActive = false;
          unawaited(_loadMissions());
        }
      } else {
        _refreshWhenActive = true;
      }
    } else if (serviceChanged && widget.active) {
      unawaited(_loadMissions());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台回来重读事实；时钟恢复与任务是否暂停是两件不同的事。
    if (state == AppLifecycleState.resumed && widget.active) {
      unawaited(_loadMissions());
    }
  }

  // 统一加载过程。调用者：initState、下拉刷新、切日期、错误重试、新建/详情页返回。
  // 本方法只通过业务入口拿结果，不接触表对象、SQL 或数据库行类型。
  Future<void> _loadMissions() async {
    final request = ++_loadRequest;
    final date = display.scheduleDateKey(_selectedDate);
    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      // 先按最新排期的日期找属于这一天的任务，再为每个任务读取执行事实与阶段。
      // 所以排期解决“这一天显示谁”，事件解决“这个任务现在是什么阶段”。
      // date 来自本页选择；await 等待 MissionService.findScheduledOn → 仓储 → SQLite。
      // 同一次加载只维护一次，后续两个查询都只读取事实。
      await widget.missionService.reconcileEvidenceDeadlines();
      final result = await widget.missionService.findScheduledOn(
        scheduledDate: date,
      );
      final pending = await widget.missionService.findPendingEvidence();
      if (!mounted || request != _loadRequest) return;
      // 一次查询只整理一次：分组、换算时区、准备显示文字，再交给三个区域。
      final missions = display.groupMissionsForDisplay(
        result,
        now: widget.clock(),
      );
      setState(() {
        if (_loadedDate != date) _sideSectionsKey = GlobalKey();
        _missions = missions;
        _scheduled = result;
        _pendingEvidence = pending;
        _loadedDate = date;
        _isLoading = false;
        _isChangingDate = false;
      });
    } catch (error, stackTrace) {
      if (!mounted || request != _loadRequest) return;
      debugPrint('读取任务失败：$error\n$stackTrace');
      setState(() {
        if (_loadedDate != date) {
          _loadedDate = null;
          _missions = const display.TodayMissionGroups.empty();
          _scheduled = const [];
        }
        _errorText = '任务加载失败，请重试';
        _isLoading = false;
        _isChangingDate = false;
      });
    }
  }

  // 入口二：日期按钮打开选择器。用户选择日期后交给 _changeDate。
  Future<void> _pickDate() async {
    if (_isPickingDate) return;
    _isPickingDate = true;
    DateTime? date;
    try {
      date = await showAppDatePicker(
        context: context,
        initialDate: _selectedDate,
        currentDate: _today,
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
        title: '选择计划日期',
      );
    } finally {
      _isPickingDate = false;
    }
    if (!mounted || date == null) return;
    await _changeDate(date);
  }

  // 日历、周日期栏和今天快捷入口共用同一次加载过程。
  Future<void> _changeDate(DateTime date) async {
    if (DateUtils.isSameDay(date, _selectedDate)) return;

    _isChangingDate = true;
    _selectedDate = DateUtils.dateOnly(date);
    await _loadMissions();
  }

  // 入口三：加号/空状态按钮打开表单。这里的 await 等待页面关闭，不是等待查库。
  // 关闭表单后再读取一次，所以新增任务可以出现在列表中。
  Future<void> _openCreate({TimePolicy? initialTimePolicy}) async {
    if (_isOpeningCreate) return;
    _isOpeningCreate = true;
    try {
      await openDetailPane<void>(
        context,
        label: '新建任务',
        builder: (context) => MissionFormPage(
          missionService: widget.missionService,
          initialScheduledDate: display.scheduleDateKey(_selectedDate),
          initialTimePolicy: initialTimePolicy,
        ),
      );
    } finally {
      _isOpeningCreate = false;
    }
    if (!mounted) return;
    await _loadMissions();
  }

  // 任务行传来自己的 id；这里只负责导航，不把列表的显示投影冒充完整详情。
  Future<void> _openDetail(String missionId) async {
    // push 在动画期间也可能收到第二次点击；一个详情未关闭前不再叠加同类路由。
    if (_isOpeningDetail) return;
    _isOpeningDetail = true;
    try {
      final detail = await widget.missionService.findDetailAndReconcile(
        missionId: missionId,
      );
      if (!mounted) return;
      if (detail == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('任务已不存在，请刷新列表')));
        return;
      }
      final executing =
          detail.phase == MissionPhase.running ||
          (detail.phase == MissionPhase.paused ||
              detail.phase == MissionPhase.reportPending);
      final closed = openDetailPane<void>(
        context,
        label: executing ? '任务执行' : '任务详情',
        builder: (context) => executing
            ? MissionExecutionPage(
                detail: detail,
                service: widget.missionService,
                clock: widget.clock,
              )
            : MissionDetailPage(
                missionId: missionId,
                missionService: widget.missionService,
              ),
      );
      // 只在读取与派发导航期间防连点；宽屏右栏打开后，左栏仍可选择另一任务。
      unawaited(
        closed.then((_) {
          if (mounted) return _loadMissions();
        }),
      );
    } catch (error, stack) {
      debugPrint('任务打开失败：${error.runtimeType}\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('任务打开失败，请重试')));
      }
    } finally {
      _isOpeningDetail = false;
    }
  }

  Future<void> _openAllSchedules() async {
    if (_isOpeningSchedules) return;
    _isOpeningSchedules = true;
    try {
      await openDetailPane<void>(
        context,
        label: '当日日程',
        builder: (context) => TodayPage(
          missionService: widget.missionService,
          goalService: widget.goalService,
          clock: widget.clock,
          initialDate: _selectedDate,
          fullSchedule: true,
        ),
      );
    } finally {
      _isOpeningSchedules = false;
    }
    if (mounted) await _loadMissions();
  }

  Future<void> _openProactiveHint(ProactiveInboxItem item) async {
    final controller = AssistantScope.of(context).controller;
    final result = await controller.openProactiveInbox(item.id);
    if (!mounted) return;
    final message = result.message;
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _quickReplyProactive(
    ProactiveInboxItem item,
    String reply,
  ) async {
    final controller = AssistantScope.of(context).controller;
    final result = await controller.openProactiveInbox(
      item.id,
      quickReply: reply,
    );
    if (!mounted) return;
    final message = result.message;
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _openAllMissions() async {
    if (_isOpeningAllMissions) return;
    _isOpeningAllMissions = true;
    try {
      await openDetailPane<void>(
        context,
        label: '全部任务',
        builder: (_) => AllMissionsPage(
          missions: widget.missionService,
          goals: widget.goalService,
          clock: widget.clock,
        ),
      );
    } finally {
      _isOpeningAllMissions = false;
    }
    if (mounted) await _loadMissions();
  }

  Future<void> _openUsage() async {
    final usage = widget.usage;
    if (usage == null || _isOpeningUsage) return;
    _isOpeningUsage = true;
    try {
      await openDetailPane<void>(
        context,
        label: '应用使用',
        builder: (_) => AppUsagePage(service: usage, clock: widget.clock),
      );
    } finally {
      _isOpeningUsage = false;
    }
  }

  Future<void> _openPendingRecord(MissionDetail detail) async {
    if (_isOpeningRecord) return;
    _isOpeningRecord = true;
    try {
      await openDetailPane<void>(
        context,
        label: '执行记录',
        builder: (_) => MissionRecordWorkspace(
          detail: detail,
          service: widget.missionService,
        ),
      );
    } finally {
      _isOpeningRecord = false;
      if (mounted) await _loadMissions();
    }
  }

  // build 只描述布局：可下拉的列表 = 页头 + 日期返回入口 + 当前列表内容。
  // build 不查询数据库；它只读取上面的状态，由 _buildContent 决定显示哪一种状态。
  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(_today);
    final selectedWeek = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day - _selectedDate.weekday + 1,
    );
    final currentWeek = DateTime(
      today.year,
      today.month,
      today.day - today.weekday + 1,
    );
    final selectedDayMissionIds = {
      for (final item in _missions.fixed) item.id,
      for (final item in _missions.flexible) item.id,
    };
    final pendingFromOtherDays = widget.fullSchedule
        ? const <MissionDetail>[]
        : _pendingEvidence
              .where(
                (detail) => !selectedDayMissionIds.contains(detail.mission.id),
              )
              .toList();
    final nextAction = display.selectTodayNextAction(
      _missions,
      pendingFromOtherDays,
    );
    final remainingPendingEvidence = pendingFromOtherDays
        .where((detail) => detail.mission.id != nextAction?.missionId)
        .toList();
    final content = GestureDetector(
      key: const Key('today-day-swipe'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _daySwipe = 0,
      onHorizontalDragUpdate: (details) {
        _daySwipe += details.delta.dx;
      },
      onHorizontalDragCancel: () => _daySwipe = 0,
      onHorizontalDragEnd: _endDaySwipe,
      child: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.dashboardMaxWidth,
            ),
            child: LayoutBuilder(
              builder: (context, box) => RefreshIndicator(
                onRefresh: _loadMissions,
                child: ListView(
                  key: const Key('today-list'),
                  // 即使列表为空或很短，也允许向下拖动，触发上面的 onRefresh。
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: AppLayout.scrollablePagePadding(context),
                  children: [
                    // 页面顶部：日期文字已经准备好，区域内部只绑定回调、排版。
                    if (!widget.fullSchedule)
                      _TodayHeader(
                        dateLabel: display.scheduleDateLabel(_selectedDate),
                        compactDateLabel: display.scheduleDateLabelCompact(
                          _selectedDate,
                        ),
                        showTodayShortcut: !DateUtils.isSameDay(
                          selectedWeek,
                          currentWeek,
                        ),
                        onPickDate: _pickDate,
                        onCreate: () => _openCreate(),
                        onOpenAllMissions: _openAllMissions,
                        onReturnToday: () => _changeDate(_today),
                      ),
                    if (!widget.fullSchedule &&
                        AssistantScope.maybeOf(context) != null)
                      _TodayProactiveHints(
                        onOpen: (item) => unawaited(_openProactiveHint(item)),
                        onQuickReply: (item, reply) =>
                            unawaited(_quickReplyProactive(item, reply)),
                      ),
                    SizedBox(
                      height: 2,
                      child: _isChangingDate
                          ? const LinearProgressIndicator(
                              semanticsLabel: '正在切换日期',
                            )
                          : null,
                    ),
                    if (widget.fullSchedule)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceLg,
                        ),
                        child: Text(
                          display.scheduleDateLabel(_selectedDate),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      )
                    else ...[
                      const SizedBox(height: AppMetrics.spaceMd),
                      _WeekStrip(
                        selectedDate: _selectedDate,
                        today: _today,
                        onSelect: _changeDate,
                      ),
                      const SizedBox(height: AppMetrics.spaceMd),
                    ],
                    IgnorePointer(
                      ignoring: _isChangingDate,
                      child: ExcludeSemantics(
                        excluding: _isChangingDate,
                        child: AnimatedSwitcher(
                          key: const Key('today-content-switcher'),
                          duration: AppMotion.resolve(
                            context,
                            AppMotion.standard,
                          ),
                          switchInCurve: AppMotion.curve,
                          switchOutCurve: AppMotion.curve,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.topCenter,
                            children: [
                              for (final child in previous)
                                IgnorePointer(
                                  child: ExcludeSemantics(child: child),
                                ),
                              ?current,
                            ],
                          ),
                          child: KeyedSubtree(
                            key: ValueKey(
                              'today-content-${_loadedDate ?? 'unloaded-${display.scheduleDateKey(_selectedDate)}'}',
                            ),
                            child: _buildContent(
                              visibleHeight: box.maxHeight,
                              nextAction: nextAction,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (!widget.fullSchedule &&
                        remainingPendingEvidence.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.sectionGap),
                      Text(
                        '另有 ${remainingPendingEvidence.length} 项',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      for (final detail in remainingPendingEvidence)
                        Padding(
                          key: ValueKey('today-pending-${detail.mission.id}'),
                          padding: const EdgeInsets.only(
                            top: AppMetrics.spaceSm,
                          ),
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(detail.mission.title),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openPendingRecord(detail),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return widget.fullSchedule
        ? Scaffold(
            appBar: const AppTopBar(title: '当日日程'),
            body: content,
          )
        : content;
  }

  // build 调用此方法，按状态选择加载/失败/内容；这里不发起任何异步工作。
  Widget _buildContent({
    double? visibleHeight,
    display.TodayNextAction? nextAction,
  }) {
    // 仅首次读取当前日期时替换整块内容；同日刷新保留卡片、空态和组件状态。
    final hasSnapshot = _loadedDate != null;
    if (_isLoading && !hasSnapshot) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppMetrics.touchTargetMin),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_errorText != null && !hasSnapshot) {
      return Column(
        children: [
          Text(_errorText!),
          const SizedBox(height: AppMetrics.spaceSm),
          OutlinedButton(onPressed: _loadMissions, child: const Text('重新加载')),
        ],
      );
    }
    final missions = _missions;
    final scheduled = _scheduled;
    final selectedDate = _displayedDate;
    final sideKey = _sideSectionsKey;
    final errorText = _errorText;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide =
            !widget.fullSchedule &&
            box.maxWidth >= AppLayout.dashboardSplitWidth * scale;
        final flexibleSection = _FlexibleMissionSection(
          items: missions.flexible,
          onOpenMission: _openDetail,
          onCreate: () => _openCreate(initialTimePolicy: TimePolicy.flexible),
        );
        // 汇总与使用图表排在自选卡片下方；宽屏空态需要单独摆放卡片与它们。
        final sideExtras = <Widget>[
          const SizedBox(height: AppMetrics.sectionGap),
          _ScheduleOverview(missions: missions),
          // 平板宽屏右栏在汇总下方补当日使用图表；手机保持原单列密度。
          if (wide && widget.usage?.supported == true) ...[
            const SizedBox(height: AppMetrics.sectionGap),
            TodayUsageCard(
              key: ValueKey(
                'today-usage-${display.scheduleDateKey(selectedDate)}',
              ),
              service: widget.usage!,
              date: selectedDate,
              onOpen: _openUsage,
            ),
          ],
        ];
        final side = Column(
          key: sideKey,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [flexibleSection, ...sideExtras],
        );
        Widget schedule = ScheduleSection(
          items: missions.fixed,
          selectedDate: selectedDate,
          clock: widget.clock,
          onOpenMission: _openDetail,
          onOpenAll: _openAllSchedules,
          onCreate: () => _openCreate(initialTimePolicy: TimePolicy.fixed),
          fullList: widget.fullSchedule,
          illustrateEmpty: missions.isEmpty,
          showCountInHeader: widget.fullSchedule,
          visibleHeight: visibleHeight,
        );
        if (widget.fullSchedule && _dayTimeline && missions.fixed.isNotEmpty) {
          schedule = MissionTimetable(
            key: const Key('day-schedule-timeline'),
            day: selectedDate,
            clock: widget.clock,
            onOpen: _openDetail,
            showViewToggle: false,
            additionalHeaderExtent:
                AppMetrics.touchTargetMin +
                AppMetrics.spaceXs * 2 +
                AppMetrics.spaceMd,
            onShowList: () => setState(() => _dayTimeline = false),
            layoutBuilder: (now) => TimetableDay.fromScheduled(
              scheduled
                  .where((item) => item.schedule.fixedStartAt != null)
                  .toList(),
              selectedDate,
              now: now,
              minimumDisplayMinutes: 13,
            ),
          );
        }
        if (wide) {
          // 宽仪表盘保留 MissionTimetable；外沿与页头共用页面边距，
          // 分区内部再按自身宽度取同一级内边距。
          schedule = LayoutBuilder(
            builder: (context, panel) {
              final inset = todaySectionInset(panel.maxWidth);
              final card = AppSectionCard(
                key: const Key('today-timetable-panel'),
                paperBackground: missions.isEmpty,
                padding: EdgeInsets.fromLTRB(
                  inset,
                  AppMetrics.spaceMd,
                  inset,
                  AppMetrics.spaceMd,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              '固定时间',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        // 宽、窄两处卡头「查看全部」都进入所选日期的当日日程；
                        // 顶栏「全部任务」继续进入整周页。
                        TextButton.icon(
                          key: const Key('today-all-missions'),
                          onPressed: _openAllSchedules,
                          style: TextButton.styleFrom(
                            textStyle: Theme.of(context).textTheme.labelSmall,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(
                              0,
                              AppMetrics.touchTargetMin,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          label: const Text('查看全部'),
                          icon: const Icon(
                            Icons.chevron_right_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          iconAlignment: IconAlignment.end,
                        ),
                      ],
                    ),
                    if (missions.fixed.isEmpty)
                      EmptySchedule(
                        illustrate: true,
                        onCreate: () =>
                            _openCreate(initialTimePolicy: TimePolicy.fixed),
                      )
                    else
                      MissionTimetable(
                        pixelsPerMinute: 1.2,
                        day: selectedDate,
                        clock: widget.clock,
                        onOpen: _openDetail,
                        layoutBuilder: (now) => TimetableDay.fromScheduled(
                          scheduled
                              .where(
                                (item) => item.schedule.fixedStartAt != null,
                              )
                              .toList(),
                          selectedDate,
                          now: now,
                          minimumDisplayMinutes: 26 / 1.2,
                        ),
                      ),
                  ],
                ),
              );
              // 空日程只由标题、插画、提示和按钮决定高度；有任务时保留课表最小高度。
              if (missions.fixed.isEmpty) return card;
              return ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: AppMetrics.dashboardScheduleMinHeight,
                ),
                child: card,
              );
            },
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.fullSchedule)
              AppAnimatedSize(
                duration: AppMotion.standard,
                alignment: Alignment.topCenter,
                child: nextAction == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.sectionGap,
                        ),
                        child: AnimatedSwitcher(
                          duration: AppMotion.resolve(context, AppMotion.quick),
                          switchInCurve: AppMotion.curve,
                          switchOutCurve: AppMotion.exitCurve,
                          child: _TodayNextAction(
                            key: ValueKey('pending-${nextAction.missionId}'),
                            action: nextAction,
                            onTap: () {
                              unawaited(_openPendingRecord(nextAction.detail));
                            },
                          ),
                        ),
                      ),
              ),
            if (widget.fullSchedule) ...[
              AppSegmentedControl<bool>(
                options: const {false: '日程列表', true: '时间轴'},
                selected: _dayTimeline,
                onSelected: (value) => setState(() => _dayTimeline = value),
                optionKey: (value) => Key(
                  value
                      ? 'day-schedule-timeline-mode'
                      : 'day-schedule-list-mode',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
            ],
            if (errorText != null)
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text('刷新失败，当前显示上次加载的任务'),
                    ),
                  ),
                  TextButton(onPressed: _loadMissions, child: const Text('重试')),
                ],
              ),
            if (wide)
              // 两区都为空时固定区多一个创建按钮，插画空态天然比自选区高；
              // 这里改用按左栏实测高度排右栏卡片的布局，让并排两张卡片等高。
              missions.isEmpty
                  ? KeyedSubtree(
                      key: const Key('today-dashboard-columns'),
                      child: _EqualHeightColumns(
                        key: sideKey,
                        gap: AppMetrics.sectionGap,
                        children: [
                          schedule,
                          flexibleSection,
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: sideExtras,
                          ),
                        ],
                      ),
                    )
                  : Row(
                      key: const Key('today-dashboard-columns'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [schedule],
                          ),
                        ),
                        const SizedBox(width: AppMetrics.sectionGap),
                        Expanded(flex: 2, child: side),
                      ],
                    )
            else ...[
              schedule,
              if (!widget.fullSchedule) ...[
                const SizedBox(height: AppMetrics.sectionGap),
                side,
              ],
            ],
          ],
        );
      },
    );
  }
}

/// 宽屏两区都为空时的并排布局：左栏卡片按内容取高，右栏卡片至少与它等高，
/// 汇总与图表仍排在右栏卡片下方。
///
/// 不用 IntrinsicHeight：两张卡片内部都有 LayoutBuilder，它不支持固有尺寸，
/// IntrinsicHeight 会把整行算成 0 高度。这里直接先排左栏、再按实测高度排右栏。
class _EqualHeightColumns extends MultiChildRenderObjectWidget {
  const _EqualHeightColumns({
    super.key,
    required this.gap,
    required super.children,
  });

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderEqualHeightColumns(gap: gap);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderEqualHeightColumns renderObject,
  ) {
    renderObject.gap = gap;
  }
}

class _ColumnsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderEqualHeightColumns extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ColumnsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ColumnsParentData> {
  _RenderEqualHeightColumns({required double gap}) : _gap = gap;

  static const _leftFlex = 3;
  static const _rightFlex = 2;

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ColumnsParentData) {
      child.parentData = _ColumnsParentData();
    }
  }

  @override
  void performLayout() {
    final left = firstChild!;
    final right = childAfter(left)!;
    final extras = childAfter(right)!;
    // 与原 Row 的 3:2 分栏保持一致，两栏之间的间距不参与分配。
    final available = math.max(0.0, constraints.maxWidth - _gap);
    final leftWidth = available * _leftFlex / (_leftFlex + _rightFlex);
    final rightWidth = available - leftWidth;
    left.layout(BoxConstraints.tightFor(width: leftWidth), parentUsesSize: true);
    // 右栏卡片至少与左栏等高；内容更高时按内容展开，不会被压出溢出。
    right.layout(
      BoxConstraints(
        minWidth: rightWidth,
        maxWidth: rightWidth,
        minHeight: left.size.height,
      ),
      parentUsesSize: true,
    );
    extras.layout(
      BoxConstraints.tightFor(width: rightWidth),
      parentUsesSize: true,
    );
    final rightLeft = leftWidth + _gap;
    (left.parentData! as _ColumnsParentData).offset = Offset.zero;
    (right.parentData! as _ColumnsParentData).offset = Offset(rightLeft, 0);
    (extras.parentData! as _ColumnsParentData).offset = Offset(
      rightLeft,
      right.size.height,
    );
    size = constraints.constrain(
      Size(
        constraints.maxWidth,
        math.max(left.size.height, right.size.height + extras.size.height),
      ),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _TodayProactiveHints extends StatelessWidget {
  const _TodayProactiveHints({
    required this.onOpen,
    required this.onQuickReply,
  });

  final void Function(ProactiveInboxItem item) onOpen;
  final void Function(ProactiveInboxItem item, String reply) onQuickReply;

  @override
  Widget build(BuildContext context) {
    final controller = AssistantScope.of(context).controller;
    return ValueListenableBuilder<List<ProactiveInboxItem>>(
      valueListenable: controller.proactiveInboxListenable,
      builder: (context, items, _) {
        final visible = [
          for (final item in items)
            if (item.status == ProactiveInboxStatus.ready ||
                item.status == ProactiveInboxStatus.seen)
              item,
        ];
        if (visible.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.sectionGap),
          child: AssistantProactiveHintPanel(
            items: visible,
            onOpen: onOpen,
            onQuickReply: onQuickReply,
            onDismiss: (id) => unawaited(controller.dismissProactiveInbox(id)),
          ),
        );
      },
    );
  }
}
