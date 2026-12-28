import '../widgets/app_notice.dart';
import '../../domain/calendar_date.dart';
import '../records/list/records_page.dart';
import '../records/shared/record_shared.dart';
import '../widgets/app_date_picker.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../application/missions/mission_service.dart';
import '../../application/goals/goal_service.dart';
import '../../application/usage/app_usage_service.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/shared/assistant_display_widgets.dart';
import '../widgets/app_chrome.dart';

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
import 'overdue_section.dart';
import '../missions/all/mission_timetable.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/app_inputs.dart';
import '../../domain/entities/mission_entities.dart';
import '../missions/shared/mission_display_widgets.dart';
import '../../domain/entities/proactive_inbox.dart';

part 'today_header.dart';
part 'today_sections.dart';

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

  final AppUsageService? usage;
  final DateTime? initialDate;
  final bool fullSchedule;

  final DateTime Function() clock;
  final bool active;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> with WidgetsBindingObserver {
  DateTime get _today => tz.TZDateTime.from(
    widget.clock(),
    tz.getLocation(defaultScheduleTimeZone),
  );
  late DateTime _selectedDate;
  double _daySwipe = 0;

  void _message(String text) => showAppNotice(context, text);

  /// 同一入口的 await 期间不重复打开；key 在页面关闭后释放，不影响其它入口。
  Future<void> _guard(String key, Future<void> Function() action) async {
    if (!_opening.add(key)) return;
    try {
      await action();
    } finally {
      _opening.remove(key);
    }
  }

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

  // 空列表也代表成功读取。日期、日程和待补材料来自同一次有效请求。
  ({
    DateTime date,
    display.TodayMissionGroups groups,
    List<MissionDetail> pending,
  })?
  _day;
  bool _isLoading = false;
  bool _isChangingDate = false;
  String? _errorText;
  int _loadRequest = 0;
  final _opening = <String>{};
  bool _dayTimeline = true;
  StreamSubscription<void>? _changes;
  int _lastHandledRevision = -1;
  var _sideSectionsKey = GlobalKey();

  // 逾期待重新安排入口：摘要随后台读取，展开才加载条目；与待补材料分开。
  OverdueMissionSummary _overdue = const OverdueMissionSummary(total: 0);
  bool _overdueExpanded = false;
  OverdueMissionPage? _overduePage;
  bool _overdueLoading = false;
  String? _overdueError;
  int _overdueRequest = 0;
  Timer? _midnightTimer;
  late DateTime _lastTodayDate;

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
    _lastTodayDate = DateUtils.dateOnly(_today);
    _scheduleMidnight();
    _listen();
    if (widget.active) unawaited(_loadMissions());
  }

  void _scheduleMidnight() {
    _midnightTimer?.cancel();
    final now = widget.clock();
    final location = tz.getLocation(defaultScheduleTimeZone);
    final local = tz.TZDateTime.from(now, location);
    final next = tz.TZDateTime(
      location,
      local.year,
      local.month,
      local.day + 1,
    );
    var delay = next.difference(now);
    if (delay <= Duration.zero) delay = const Duration(seconds: 1);
    _midnightTimer = Timer(delay, () {
      if (!mounted) return;
      _rollOverMidnight();
      setState(() {});
      if (widget.active) unawaited(_loadMissions());
      _scheduleMidnight();
    });
  }

  void _rollOverMidnight() {
    final today = DateUtils.dateOnly(_today);
    if (DateUtils.isSameDay(today, _lastTodayDate)) return;
    final wasViewingToday = DateUtils.isSameDay(_selectedDate, _lastTodayDate);
    _lastTodayDate = today;
    if (wasViewingToday) _selectedDate = today;
    _resetOverdue();
  }

  void _resetOverdue() {
    _overdueRequest++;
    _overdue = const OverdueMissionSummary(total: 0);
    _overdueExpanded = false;
    _overduePage = null;
    _overdueLoading = false;
    _overdueError = null;
  }

  void _listen() {
    unawaited(_changes?.cancel());
    final service = widget.missionService;
    _changes = service.changes.listen((_) {
      if (widget.active && service.changeRevision != _lastHandledRevision) {
        unawaited(_loadMissions());
      }
    });
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    unawaited(_changes?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TodayPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final serviceChanged = oldWidget.missionService != widget.missionService;
    if (serviceChanged) {
      _loadRequest++;
      _day = null;
      _errorText = null;
      _resetOverdue();
      _listen();
    }
    if (widget.active &&
        (serviceChanged ||
            !oldWidget.active ||
            oldWidget.fullSchedule != widget.fullSchedule)) {
      unawaited(_loadMissions());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回前台无条件重读事实：后台期间小组件/后台引擎可能直接写库而不发变更通知。
    if (state == AppLifecycleState.resumed && widget.active) {
      _rollOverMidnight();
      unawaited(_loadMissions());
    }
  }

  bool _isTodayViewFor(DateTime date) =>
      !widget.fullSchedule && calendarDate(date) == calendarDate(_today);

  Future<void> _loadMissions() async {
    final request = ++_loadRequest;
    final service = widget.missionService;
    final date = _selectedDate;
    final todayView = _isTodayViewFor(date);
    bool current() => mounted && request == _loadRequest;
    _lastHandledRevision = service.changeRevision;
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    try {
      await service.reconcileEvidenceDeadlines();
      if (!current()) return;
      // 此前的所有提交都会进入下面的读取。读取期间的新通知另起请求。
      _lastHandledRevision = service.changeRevision;
      final scheduled = await service.findScheduledOn(
        scheduledDate: calendarDate(date),
      );
      if (!current()) return;
      final groups = display.groupMissionsForDisplay(
        scheduled,
        now: widget.clock(),
      );
      final pending = widget.fullSchedule
          ? const <MissionDetail>[]
          : groups.otherDays(await service.reader.findPendingEvidence());
      if (!current()) return;
      final overdue = todayView
          ? await service.findOverdueSummary()
          : const OverdueMissionSummary(total: 0);
      if (!current()) return;
      final refreshOverdue = todayView && _overdueExpanded;
      setState(() {
        if (!DateUtils.isSameDay(_day?.date, date)) {
          _sideSectionsKey = GlobalKey();
        }
        _day = (date: date, groups: groups, pending: pending);
        if (!todayView) _resetOverdue();
        _overdue = overdue;
        _isLoading = false;
        _isChangingDate = false;
      });
      if (refreshOverdue) unawaited(_loadOverdue());
    } catch (error, stackTrace) {
      if (!current()) return;
      debugPrint('读取任务失败：$error\n$stackTrace');
      setState(() {
        if (!DateUtils.isSameDay(_day?.date, date)) _day = null;
        _errorText = '任务加载失败，请重试';
        _isLoading = false;
        _isChangingDate = false;
      });
    }
  }

  Future<void> _loadOverdue({bool more = false}) async {
    if (!_overdueExpanded) return;
    final request = ++_overdueRequest;
    final service = widget.missionService;
    final date = _selectedDate;
    final existing = more ? _overduePage : null;
    bool current() =>
        mounted &&
        request == _overdueRequest &&
        DateUtils.isSameDay(date, _selectedDate) &&
        _isTodayViewFor(date);
    setState(() {
      _overdueLoading = true;
      _overdueError = null;
    });
    try {
      final page = await service.findOverdueFlexible(
        limit: 20,
        offset: existing?.items.length ?? 0,
      );
      if (!current()) return;
      setState(() {
        _overduePage = existing == null
            ? page
            : OverdueMissionPage(
                items: List.unmodifiable([...existing.items, ...page.items]),
                total: page.total,
                offset: existing.offset,
              );
        _overdueLoading = false;
      });
    } catch (error) {
      if (!current()) return;
      debugPrint('读取待重新安排任务失败：$error');
      setState(() {
        _overdueError = '待重新安排加载失败，请重试';
        _overdueLoading = false;
      });
    }
  }

  void _toggleOverdue() {
    setState(() => _overdueExpanded = !_overdueExpanded);
    if (_overdueExpanded && _overduePage == null) {
      unawaited(_loadOverdue());
    }
  }

  Future<void> _openReplanWithAssistant(MissionDetail detail) => openAssistant(
    context,
    missionId: detail.mission.id,
    prompt: '请帮我重新安排这个逾期的自选任务，保留原计划时长、材料要求和归属；先用 planMissions 给出可编辑提案，确认前不要写入。',
  );

  Future<void> _pickDate() => _guard('date', () async {
    final date = await showAppDatePicker(
      context: context,
      initialDate: _selectedDate,
      currentDate: _today,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      title: '选择计划日期',
    );
    if (!mounted || date == null) return;
    await _changeDate(date);
  });

  Future<void> _changeDate(DateTime date) async {
    if (DateUtils.isSameDay(date, _selectedDate)) return;

    _isChangingDate = true;
    _selectedDate = DateUtils.dateOnly(date);
    _resetOverdue();
    await _loadMissions();
  }

  // 没有变更通知时返回仍需核对后台写入，已由服务刷新过的页面避免再读一次。
  Future<void> _openPane(
    String label,
    WidgetBuilder builder, {
    double? maxWidth,
  }) async {
    final request = _loadRequest;
    await openDetailPane<void>(
      context,
      label: label,
      builder: builder,
      maxWidth: maxWidth,
    );
    if (mounted && widget.active && request == _loadRequest) {
      await _loadMissions();
    }
  }

  Future<void> _openCreate({TimePolicy? initialTimePolicy}) =>
      _guard('create', () async {
        await _openPane(
          '新建任务',
          (context) => MissionFormPage(
            missionService: widget.missionService,
            initialScheduledDate: calendarDate(_selectedDate),
            initialTimePolicy: initialTimePolicy,
          ),
        );
      });

  Future<void> _openDetail(String missionId) =>
      _guard('detail:$missionId', () async {
        try {
          final detail = await widget.missionService.findDetailAndReconcile(
            missionId: missionId,
          );
          if (!mounted) return;
          if (detail == null) {
            _message('任务已不存在，请刷新列表');
            return;
          }
          final executing = detail.phase.opensExecution;
          await _openPane(
            executing ? '任务执行' : '任务详情',
            (context) => executing
                ? MissionExecutionPage(
                    detail: detail,
                    service: widget.missionService,
                    clock: widget.clock,
                  )
                : MissionDetailPage(
                    missionId: missionId,
                    missionService: widget.missionService,
                  ),
            maxWidth: AppLayout.formMaxWidth,
          );
        } catch (error, stack) {
          debugPrint('任务打开失败：${error.runtimeType}\n$stack');
          if (mounted) _message('任务打开失败，请重试');
        }
      });

  Future<void> _openAllSchedules() => _guard('schedules', () async {
    await _openPane(
      '当日日程',
      (context) => TodayPage(
        missionService: widget.missionService,
        goalService: widget.goalService,
        clock: widget.clock,
        initialDate: _selectedDate,
        fullSchedule: true,
      ),
    );
  });

  Future<void> _openProactiveHint(ProactiveInboxItem item) =>
      openProactiveInboxUi(context, item.id);

  Future<void> _quickReplyProactive(ProactiveInboxItem item, String reply) =>
      openProactiveInboxUi(context, item.id, quickReply: reply);

  Future<void> _applyProactiveHint(ProactiveInboxItem item) async {
    final controller = AssistantScope.of(context).controller;
    final result = await controller.applyProactivePlanInPlace(item.id);
    if (!mounted) return;
    final message = result.message;
    if (message != null) {
      _message(message);
    }
  }

  Future<void> _openAllMissions() => _guard('allMissions', () async {
    await _openPane(
      '全部任务',
      (_) => AllMissionsPage(
        missions: widget.missionService,
        goals: widget.goalService,
        clock: widget.clock,
      ),
    );
  });

  Future<void> _openUsage() {
    final usage = widget.usage;
    if (usage == null) return Future<void>.value();
    return _guard(
      'usage',
      () => openDetailPane<void>(
        context,
        label: '应用使用',
        builder: (_) => AppUsagePage(service: usage, clock: widget.clock),
      ),
    );
  }

  Future<void> _openPendingRecord(MissionDetail detail) =>
      _guard('record', () async {
        await _openPane(
          '执行记录',
          (_) => MissionRecordWorkspace(
            detail: detail,
            service: widget.missionService,
          ),
          maxWidth: AppLayout.formMaxWidth,
        );
      });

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
    final pending = _day?.pending ?? const <MissionDetail>[];
    final nextAction = pending.firstOrNull;
    final remainingPendingEvidence = pending.skip(1);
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
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: AppLayout.scrollablePagePadding(context),
                  children: [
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
                        onApply: (item) => unawaited(_applyProactiveHint(item)),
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
                      if (_isTodayViewFor(_selectedDate) &&
                          _overdue.total > 0) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        OverdueMissionsSection(
                          summary: _overdue,
                          expanded: _overdueExpanded,
                          page: _overduePage,
                          loading: _overdueLoading,
                          error: _overdueError,
                          onToggle: _toggleOverdue,
                          onOpenMission: (id) => unawaited(_openDetail(id)),
                          onRetry: () => unawaited(_loadOverdue()),
                          onLoadMore: _overduePage?.hasMore == true
                              ? () => unawaited(_loadOverdue(more: true))
                              : null,
                          onOpenAssistant:
                              AssistantScope.maybeOf(context) == null
                              ? null
                              : (detail) =>
                                    unawaited(_openReplanWithAssistant(detail)),
                        ),
                      ],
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
                          switchInCurve: AppMotion.curveOf(context),
                          switchOutCurve: AppMotion.exitCurveOf(context),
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
                              'today-content-${_day == null ? 'unloaded-' : ''}${calendarDate(_day?.date ?? _selectedDate)}',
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

  Widget _buildContent({double? visibleHeight, MissionDetail? nextAction}) {
    final day = _day;
    final hasSnapshot = day != null;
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
    final missions = day?.groups ?? const display.TodayMissionGroups.empty();
    final selectedDate = day?.date ?? _selectedDate;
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
        final sideExtras = <Widget>[
          if (wide && widget.usage?.supported == true) ...[
            const SizedBox(height: AppMetrics.sectionGap),
            TodayUsageCard(
              key: ValueKey('today-usage-${calendarDate(selectedDate)}'),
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
          illustrateEmpty: missions.fixed.isEmpty,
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
            records: missions.fixed.map((item) => item.source),
          );
        }
        if (wide) {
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
                        AppInteractiveSurface(
                          key: const Key('today-all-missions'),
                          onTap: _openAllSchedules,
                          // 卡头文字行高度的紧凑底板，不按触控最小高度撑高。
                          minHeight: 32,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '查看全部',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: context.appColors.primary,
                                    ),
                              ),
                              const SizedBox(width: AppMetrics.spaceSm),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: AppMetrics.iconSm,
                                color: context.appColors.primary,
                              ),
                            ],
                          ),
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
                        embedded: true,
                        records: missions.fixed.map((item) => item.source),
                      ),
                  ],
                ),
              );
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
                          switchInCurve: AppMotion.curveOf(context),
                          switchOutCurve: AppMotion.exitCurveOf(context),
                          child: _TodayNextAction(
                            key: ValueKey('pending-${nextAction.mission.id}'),
                            action: nextAction,
                            onTap: () {
                              unawaited(_openPendingRecord(nextAction));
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
    final available = math.max(0.0, constraints.maxWidth - _gap);
    final leftWidth = available * _leftFlex / (_leftFlex + _rightFlex);
    final rightWidth = available - leftWidth;
    left.layout(
      BoxConstraints.tightFor(width: leftWidth),
      parentUsesSize: true,
    );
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
    required this.onApply,
  });

  final void Function(ProactiveInboxItem item) onOpen;
  final void Function(ProactiveInboxItem item, String reply) onQuickReply;
  final void Function(ProactiveInboxItem item) onApply;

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
            onApply: onApply,
            onDismiss: (id) => unawaited(controller.dismissProactiveInbox(id)),
          ),
        );
      },
    );
  }
}
