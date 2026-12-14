import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../domain/entities/mission_entities.dart';
import '../missions/shared/mission_display_widgets.dart';
import '../widgets/app_chrome.dart';
import 'empty_schedule.dart';
import 'today_display.dart' as display;

double todaySectionInset(double availableWidth) =>
    availableWidth >= _widePanelMinWidth
    ? AppMetrics.spaceLg
    : AppMetrics.spaceMd;

const _widePanelMinWidth = 480.0;
const _trackWidth = AppMetrics.spaceLg;
const _nodeSize = AppMetrics.spaceSm;
const _terminalTrackInset = AppMetrics.spaceMd;
const _minProgressTrackWidth = AppMetrics.space3Xl * 2;

const _tabularFigures = [FontFeature.tabularFigures()];

class ScheduleSection extends StatefulWidget {
  const ScheduleSection({
    super.key,
    required this.items,
    required this.selectedDate,
    required this.clock,
    required this.onOpenMission,
    this.onOpenAll,
    this.onCreate,
    this.fullList = false,
    this.illustrateEmpty = true,
    this.showCountInHeader = true,
    this.visibleHeight,
  });

  final List<display.TodayMissionItem> items;
  final DateTime selectedDate;
  final DateTime Function() clock;
  final ValueChanged<String> onOpenMission;
  final VoidCallback? onOpenAll;
  final VoidCallback? onCreate;
  final bool fullList;
  final bool showCountInHeader;
  final bool illustrateEmpty;

  final double? visibleHeight;

  @override
  State<ScheduleSection> createState() => _ScheduleSectionState();
}

class _ScheduleSectionState extends State<ScheduleSection>
    with WidgetsBindingObserver {
  late DateTime _now;
  Timer? _timer;
  bool _visible = false;
  bool _appVisible = true;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _now = widget.clock();
    _appVisible = isAppVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _syncClock();
  }

  @override
  void didUpdateWidget(covariant ScheduleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final last = widget.items.isEmpty ? 0 : (widget.items.length - 1) ~/ 50;
    if (!DateUtils.isSameDay(oldWidget.selectedDate, widget.selectedDate)) {
      _page = 0;
    } else if (_page > last) {
      _page = last;
    }
    _syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = isAppVisible(state);
    _syncClock();
    if (mounted) setState(() {});
  }

  void _syncClock() {
    if (!_visible || !_appVisible || widget.items.isEmpty) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _now = widget.clock();
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      final next = widget.clock();
      final changed =
          next.millisecondsSinceEpoch ~/ 60000 !=
              _now.millisecondsSinceEpoch ~/ 60000 ||
          widget.items.any(
            (item) =>
                display.isInPlannedTimeSlot(item, next) !=
                display.isInPlannedTimeSlot(item, _now),
          );
      if (changed) setState(() => _now = next);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  int _previewLimit(ThemeData theme) {
    final scaler = MediaQuery.textScalerOf(context);
    final titleHeight = _lineHeight(theme.textTheme.titleSmall, scaler);
    final metaHeight = _lineHeight(theme.textTheme.bodySmall, scaler);
    final rowExtent =
        titleHeight +
        metaHeight +
        AppMetrics.spaceSm * 2 +
        AppMetrics.strokeThin;
    final visibleHeight =
        widget.visibleHeight ?? MediaQuery.sizeOf(context).height;
    return ((visibleHeight * .4 - 96) / rowExtent).floor().clamp(2, 4);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final inset = todaySectionInset(box.maxWidth);
        final preview = widget.fullList
            ? widget.items.skip(_page * 50).take(50).toList()
            : display.schedulePreview(
                widget.items,
                _now,
                limit: _previewLimit(theme),
              );
        final items = preview;
        final hidden = widget.fullList ? 0 : widget.items.length - items.length;
        return AppSectionCard(
          key: const Key('today-schedule-section'),
          padding: EdgeInsets.fromLTRB(
            inset,
            AppMetrics.spaceMd,
            inset,
            AppMetrics.spaceMd,
          ),
          paperBackground: widget.illustrateEmpty && items.isEmpty,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceXs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!widget.fullList)
                          Semantics(
                            header: true,
                            child: Text(
                              '固定时间',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        if (widget.showCountInHeader)
                          Text(
                            '共 ${widget.items.length} 项',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (!widget.fullList && widget.items.isNotEmpty)
                    TextButton(
                      key: const Key('today-all-missions'),
                      onPressed: widget.onOpenAll,
                      style: TextButton.styleFrom(
                        textStyle: theme.textTheme.labelSmall,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, AppMetrics.touchTargetMin),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('查看全部 ›'),
                    ),
                ],
              ),
              if (items.isEmpty)
                EmptySchedule(
                  illustrate: widget.illustrateEmpty,
                  onCreate: widget.onCreate,
                )
              else ...[
                const SizedBox(height: AppMetrics.spaceXs),
                AppAnimatedSize(
                  duration: _motionDuration(context),
                  curve: AppMotion.curve,
                  alignment: Alignment.topCenter,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < items.length; index++)
                        ScheduleMissionRow(
                          key: ValueKey('mission-${items[index].id}'),
                          item: items[index],
                          now: _now,
                          isFirst: index == 0,
                          isLast: index == items.length - 1,
                          showFullTitle: widget.fullList,
                          onTap: () => widget.onOpenMission(items[index].id),
                        ),
                    ],
                  ),
                ),
              ],
              if (widget.fullList && widget.items.length > 50)
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: _page == 0
                          ? null
                          : () => setState(() => _page--),
                      child: const Text('上一页日程'),
                    ),
                    Text('每页 50 项，共 ${widget.items.length} 项'),
                    TextButton(
                      onPressed: (_page + 1) * 50 >= widget.items.length
                          ? null
                          : () => setState(() => _page++),
                      child: const Text('下一页日程'),
                    ),
                  ],
                ),
              if (hidden > 0)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('schedule-more'),
                    onPressed: widget.onOpenAll,
                    style: TextButton.styleFrom(
                      textStyle: theme.textTheme.labelSmall,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceSm,
                      ),
                      minimumSize: const Size(0, AppMetrics.touchTargetMin),
                    ),
                    child: Text('另有 $hidden 项'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

Duration _motionDuration(BuildContext context) =>
    AppMotion.resolve(context, AppMotion.standard);

double _lineHeight(TextStyle? style, TextScaler scaler) {
  if (style == null) return 0;
  return scaler.scale(style.fontSize ?? 12) * (style.height ?? 1);
}

double _singleLineWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

class ScheduleMissionRow extends StatelessWidget {
  const ScheduleMissionRow({
    super.key,
    required this.item,
    required this.now,
    required this.onTap,
    this.isFirst = true,
    this.isLast = true,
    this.showFullTitle = false,
  });

  final display.TodayMissionItem item;
  final DateTime now;
  final VoidCallback onTap;
  final bool isFirst;
  final bool isLast;

  final bool showFullTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final titleStyle = theme.textTheme.titleSmall!.copyWith(
      fontWeight: FontWeight.w600,
    );
    final metaStyle = theme.textTheme.bodySmall!.copyWith(
      fontFeatures: _tabularFigures,
    );
    final statusStyle = theme.textTheme.labelSmall!.copyWith(
      color: colors.onSurface,
    );
    final current =
        display.isInPlannedTimeSlot(item, now) &&
        const [
          MissionPhase.notStarted,
          MissionPhase.running,
          MissionPhase.paused,
        ].contains(item.source.phase);
    final status = display.scheduleRowStatus(item, now);
    final remaining = display.plannedTimeSlotRemainingMinutes(item, now);
    final remainingLabel = '$remaining 分钟';
    final label = [
      item.source.mission.title,
      display.scheduleTimeRangeLabel(item),
      if (item.source.mission.location case final location?) '地点：$location',
      '计划 ${item.source.schedule.plannedDurationMinutes} 分钟',
      if (item.timeZoneLabel != null) item.timeZoneLabel!,
      status,
      if (current) '计划时段剩余 $remaining 分钟',
    ].join('，');
    final titleLineHeight = _lineHeight(
      titleStyle,
      MediaQuery.textScalerOf(context),
    );
    final headerLineHeight = math.max(titleLineHeight, AppMetrics.iconMd);
    final nodeCenterY = AppMetrics.spaceSm + headerLineHeight / 2;
    final radius = BorderRadius.circular(AppMetrics.radiusMd);
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: label,
      hint: missionOpenLabel(item.source.phase),
      onTap: onTap,
      child: AnimatedContainer(
        key: ValueKey('schedule-surface-${item.id}'),
        duration: _motionDuration(context),
        curve: AppMotion.curve,
        decoration: BoxDecoration(
          color: current ? colors.tertiaryContainer : Colors.transparent,
          borderRadius: radius,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            excludeFromSemantics: true,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppMetrics.touchTargetMin,
              ),
              child: Stack(
                alignment: AlignmentDirectional.topStart,
                children: [
                  if (!isFirst)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: SizedBox(
                        height: AppMetrics.strokeThin,
                        child: ColoredBox(color: colors.outlineVariant),
                      ),
                    ),
                  PositionedDirectional(
                    start: (_trackWidth - AppMetrics.strokeThin) / 2,
                    top: isFirst ? nodeCenterY : 0,
                    bottom: isLast ? _terminalTrackInset : 0,
                    child: SizedBox(
                      key: ValueKey('schedule-track-${item.id}'),
                      width: AppMetrics.strokeThin,
                      child: ColoredBox(color: colors.outlineVariant),
                    ),
                  ),
                  PositionedDirectional(
                    start: (_trackWidth - _nodeSize) / 2,
                    top: nodeCenterY - _nodeSize / 2,
                    child: Container(
                      key: ValueKey('schedule-node-${item.id}'),
                      width: _nodeSize,
                      height: _nodeSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: current
                            ? colors.primary
                            : colors.surfaceContainerLow,
                        border: Border.all(
                          color: current
                              ? colors.primary
                              : colors.onSurfaceVariant,
                          width: AppMetrics.strokeThin,
                        ),
                        boxShadow: current
                            ? [
                                BoxShadow(
                                  color: colors.tertiaryContainer,
                                  spreadRadius: AppMetrics.strokeFocus,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      _trackWidth,
                      AppMetrics.spaceSm,
                      AppMetrics.spaceSm,
                      AppMetrics.spaceSm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  top: (headerLineHeight - titleLineHeight) / 2,
                                ),
                                child: Text(
                                  item.source.mission.title,
                                  key: ValueKey('schedule-title-${item.id}'),
                                  maxLines: showFullTitle ? null : 2,
                                  overflow: showFullTitle
                                      ? TextOverflow.visible
                                      : TextOverflow.ellipsis,
                                  style: titleStyle,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            Padding(
                              padding: EdgeInsets.only(
                                top: (headerLineHeight - titleLineHeight) / 2,
                              ),
                              child: Text(
                                status,
                                key: ValueKey('schedule-status-${item.id}'),
                                style: statusStyle,
                                textAlign: TextAlign.end,
                              ),
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            Padding(
                              padding: EdgeInsets.only(
                                top: (headerLineHeight - AppMetrics.iconMd) / 2,
                              ),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                key: ValueKey('schedule-open-${item.id}'),
                                size: AppMetrics.iconMd,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppMetrics.spaceXs),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _ScheduleMetadata(
                              item: item,
                              metaStyle: metaStyle,
                              locationColor: colors.outline,
                            ),
                            if (current) ...[
                              const SizedBox(height: AppMetrics.spaceXs),
                              _PlanProgress(
                                id: item.id,
                                progress: display.plannedTimeSlotProgress(
                                  item,
                                  now,
                                ),
                                remainingLabel: remainingLabel,
                                style: metaStyle,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScheduleMetadata extends StatelessWidget {
  const _ScheduleMetadata({
    required this.item,
    required this.metaStyle,
    required this.locationColor,
  });

  final display.TodayMissionItem item;
  final TextStyle metaStyle;
  final Color locationColor;

  @override
  Widget build(BuildContext context) {
    final timeGroup = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          display.scheduleTimeRangeLabel(item),
          key: ValueKey('schedule-meta-${item.id}'),
          style: metaStyle,
        ),
        if (item.timeZoneLabel case final zone?) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            zone,
            key: ValueKey('schedule-timezone-${item.id}'),
            style: metaStyle,
          ),
        ],
      ],
    );
    final location = item.source.mission.location;
    if (location == null) return timeGroup;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        timeGroup,
        const SizedBox(width: AppMetrics.spaceSm),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: MissionLocationLabel(
              key: ValueKey('schedule-location-${item.id}'),
              location: location,
              style: metaStyle,
              iconSize: AppMetrics.iconXs,
              iconColor: locationColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _PlanProgress extends StatelessWidget {
  const _PlanProgress({
    required this.id,
    required this.progress,
    required this.remainingLabel,
    required this.style,
  });

  final String id;
  final double progress;
  final String remainingLabel;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = remainingLabel;
    final track = TweenAnimationBuilder<double>(
      tween: Tween(end: progress),
      duration: _motionDuration(context),
      curve: AppMotion.curve,
      builder: (context, value, _) => LinearProgressIndicator(
        key: ValueKey('schedule-plan-progress-$id'),
        value: value,
        minHeight: AppMetrics.spaceXs,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
        color: colors.primary,
        backgroundColor: colors.outlineVariant,
        trackGap: 0,
        stopIndicatorRadius: 0,
      ),
    );
    final remaining = Text(
      label,
      key: ValueKey('schedule-plan-remaining-$id'),
      style: style,
      textAlign: TextAlign.end,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final needed =
            _singleLineWidth(context, label, style) +
            AppMetrics.spaceSm +
            _minProgressTrackWidth;
        if (box.maxWidth >= needed) {
          return Row(
            children: [
              Expanded(child: track),
              const SizedBox(width: AppMetrics.spaceSm),
              remaining,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            track,
            const SizedBox(height: AppMetrics.spaceXs),
            remaining,
          ],
        );
      },
    );
  }
}
