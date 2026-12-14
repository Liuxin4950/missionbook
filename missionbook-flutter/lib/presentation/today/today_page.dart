import '../records/list/records_page.dart';
import '../records/shared/record_shared.dart';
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
import '../missions/all/mission_timetable.dart';
import '../missions/all/timetable_layout.dart';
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
  DateTime get _displayedDate =>
      _loadedDate == null ? _selectedDate : DateTime.parse(_loadedDate!);
  DateTime get _today => tz.TZDateTime.from(
    widget.clock(),
    tz.getLocation(defaultScheduleTimeZone),
  );
  late DateTime _selectedDate;
  double _daySwipe = 0;

  void _message(String text) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(text)));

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

  display.TodayMissionGroups _missions =
      const display.TodayMissionGroups.empty();
  bool _isLoading = false;
  bool _isChangingDate = false;
  String? _errorText;
  // 成功读到空列表也有有效快照；不能用任务数量判断是否需要整块加载。
  String? _loadedDate;

  int _loadRequest = 0;
  final _opening = <String>{};
  bool _dayTimeline = true;
  StreamSubscription<void>? _changes;
  bool _refreshWhenActive = false;
  int _lastHandledRevision = -1;
  List<MissionDetail> _pendingEvidence = const [];
  List<ScheduledMission> _scheduled = const [];
  var _sideSectionsKey = GlobalKey();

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
    // 双栏时列表与详情同时可见，子页提交后也要立即重读，不能等返回才刷新。
    _changes = widget.missionService.changes.listen(
      (_) => _handleServiceChange(),
    );
  }

  void _handleServiceChange() {
    final revision = widget.missionService.changeRevision;
    if (revision == _lastHandledRevision) return;
    _lastHandledRevision = revision;
    if (widget.active) {
      unawaited(_loadMissions());
    } else {
      _refreshWhenActive = true;
    }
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
      // 新服务的 revision 从 0 起算，可能不大于旧服务已处理值；不重置会吞掉第一次变更。
      _lastHandledRevision = -1;
      _loadedDate = null;
      unawaited(_changes?.cancel());
      _changes = widget.missionService.changes.listen(
        (_) => _handleServiceChange(),
      );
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
    // 回前台无条件重读事实：后台期间小组件/后台引擎可能直接写库而不发变更通知。
    if (state == AppLifecycleState.resumed && widget.active) {
      unawaited(_loadMissions());
    }
  }

  Future<void> _loadMissions() async {
    final request = ++_loadRequest;
    final date = display.scheduleDateKey(_selectedDate);
    _refreshWhenActive = false;
    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final revisionBeforeReconcile = widget.missionService.changeRevision;
      final reconciled = await widget.missionService.reconcileEvidenceDeadlines();
      // 补算自身会发一次变更通知；在下一次读取前认领这一次，避免它把刚完成的加载再触发一遍。
      // 若等待期间还有真正的外部变更（revision 增了不止一次），只吸收补算这一次，外部变更仍会重读。
      if (reconciled > 0) {
        final absorbed = revisionBeforeReconcile + 1;
        if (widget.missionService.changeRevision >= absorbed) {
          _lastHandledRevision = math.max(_lastHandledRevision, absorbed);
        }
      }
      final result = await widget.missionService.findScheduledOn(
        scheduledDate: date,
      );
      final pending = await widget.missionService.findPendingEvidence();
      if (!mounted || request != _loadRequest) return;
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
    await _loadMissions();
  }

  Future<void> _openCreate({TimePolicy? initialTimePolicy}) => _guard(
    'create',
    () async {
      await openDetailPane<void>(
        context,
        label: '新建任务',
        builder: (context) => MissionFormPage(
          missionService: widget.missionService,
          initialScheduledDate: display.scheduleDateKey(_selectedDate),
          initialTimePolicy: initialTimePolicy,
        ),
      );
      if (mounted) await _loadMissions();
    },
  );

  Future<void> _openDetail(String missionId) => _guard('detail', () async {
    try {
      final detail = await widget.missionService.findDetailAndReconcile(
        missionId: missionId,
      );
      if (!mounted) return;
      if (detail == null) {
        _message('任务已不存在，请刷新列表');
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
      unawaited(closed.then((_) => mounted ? _loadMissions() : null));
    } catch (error, stack) {
      debugPrint('任务打开失败：${error.runtimeType}\n$stack');
      if (mounted) _message('任务打开失败，请重试');
    }
  });

  Future<void> _openAllSchedules() => _guard('schedules', () async {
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
    if (mounted) await _loadMissions();
  });

  Future<void> _openProactiveHint(ProactiveInboxItem item) =>
      openProactiveInboxUi(context, item.id);

  Future<void> _quickReplyProactive(
    ProactiveInboxItem item,
    String reply,
  ) => openProactiveInboxUi(context, item.id, quickReply: reply);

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
    await openDetailPane<void>(
      context,
      label: '全部任务',
      builder: (_) => AllMissionsPage(
        missions: widget.missionService,
        goals: widget.goalService,
        clock: widget.clock,
      ),
    );
    if (mounted) await _loadMissions();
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
        await openDetailPane<void>(
          context,
          label: '执行记录',
          builder: (_) => MissionRecordWorkspace(
            detail: detail,
            service: widget.missionService,
          ),
        );
        if (mounted) await _loadMissions();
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

  Widget _buildContent({
    double? visibleHeight,
    display.TodayNextAction? nextAction,
  }) {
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
        final sideExtras = <Widget>[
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
    left.layout(BoxConstraints.tightFor(width: leftWidth), parentUsesSize: true);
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
