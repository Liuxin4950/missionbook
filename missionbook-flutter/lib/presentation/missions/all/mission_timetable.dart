import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_chrome.dart';
import 'timetable_conflicts.dart';
import '../shared/mission_display_widgets.dart';
import 'timetable_layout.dart';
import '../../../core/theme/app_metrics.dart';

/// 日课表负责比例布局、冲突阅读和当前时间线；任务操作仍交回页面。
class MissionTimetable extends StatefulWidget {
  const MissionTimetable({
    super.key,
    required this.day,
    required this.layoutBuilder,
    required this.onOpen,
    required this.clock,
    this.pixelsPerMinute = 2,
    this.filtered = false,
    this.showViewToggle = true,
    this.onShowList,
    this.additionalHeaderExtent = 0,
  });
  final DateTime day;
  // 每次重绘按当前时刻重建布局，运行中的实际区间才会延伸。
  final TimetableDay Function(DateTime now) layoutBuilder;
  final ValueChanged<String> onOpen;
  final DateTime Function() clock;
  final double pixelsPerMinute;
  final bool filtered;

  /// 页面已提供模式切换时，省略图内的重复切换按钮。
  final bool showViewToggle;

  /// 短时段的阅读入口交回页面现有日程列表。
  final VoidCallback? onShowList;
  final double additionalHeaderExtent;

  @override
  State<MissionTimetable> createState() => _MissionTimetableState();
}

class _MissionTimetableState extends State<MissionTimetable>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _showTimeline = true;
  bool _appVisible = true;
  bool _tickerEnabled = true;
  late TimetableDay _layout;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = isAppVisible(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _configureTimer();
  }

  @override
  void didUpdateWidget(covariant MissionTimetable oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configureTimer();
  }

  void _configureTimer() {
    if (!_appVisible || !_tickerEnabled) {
      _timer?.cancel();
      _timer = null;
    } else {
      // 重绘时间标记与实际区间，不查询数据库，也不触发 START/END。
      _timer ??= Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = isAppVisible(state);
    _configureTimer();
    if (mounted && _appVisible) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _showConflicts([TimetableSlot? selected]) =>
      showTimetableConflicts(
        context,
        days: [(day: widget.day, layout: _layout)],
        onOpen: widget.onOpen,
        selected: selected,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = timetableNow(widget.clock());
    _layout = widget.layoutBuilder(now);
    final slots = _layout.slots;
    final compact = !_showTimeline;
    final sameDay = DateUtils.isSameDay(now, widget.day);
    final nowMinute = sameDay ? now.hour * 60.0 + now.minute : null;
    // 时间轴统一比例；极短任务至少容纳一行标题，显示排布已预留同等高度。
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );

    // 窗口围绕占位和“现在”裁剪，不再固定 8:00–18:00 空跑大片空白。
    final window = timetableWindow(slots, nowMinute: nowMinute);
    final start = window.start;
    final end = window.end;
    // 一天的比例图限制在视口内；文字仍使用系统字号，不随图表缩放。
    final chartBudget =
        (MediaQuery.sizeOf(context).height -
                MediaQuery.paddingOf(context).vertical -
                (360 + widget.additionalHeaderExtent) * scale)
            .clamp(180.0, 520.0);
    final pixelsPerMinute = math.min(
      widget.pixelsPerMinute * scale,
      chartBudget / (end - start),
    );
    final tickStep = math.max(
      60,
      ((32 * scale / pixelsPerMinute) / 60).ceil() * 60,
    );
    final ticks = <double>{
      start,
      for (
        var minute = (start / 60).ceil() * 60.0;
        minute < end;
        minute += tickStep
      )
        minute,
      end,
    };
    final columns = slots.fold<int>(
      1,
      (count, slot) => math.max(count, slot.columns),
    );
    final shortSlots = slots
        .where((slot) => (slot.end - slot.start) * pixelsPerMinute < 48 * scale)
        .toList();
    final actualCount = slots.where((slot) => slot.actual).length;
    final plannedCount = slots.length - actualCount;
    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            children: [
              Text('时间安排', style: theme.textTheme.labelLarge),
              if (widget.showViewToggle)
                TextButton(
                  onPressed: () =>
                      setState(() => _showTimeline = !_showTimeline),
                  style: TextButton.styleFrom(
                    textStyle: theme.textTheme.labelSmall,
                  ),
                  child: Text(compact ? '查看时间轴' : '紧凑列表'),
                ),
              if (_layout.conflicts.isNotEmpty)
                TextButton.icon(
                  key: const Key('timetable-conflicts'),
                  onPressed: _showConflicts,
                  icon: const Icon(
                    Icons.warning_amber_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('查看时间冲突'),
                  style: TextButton.styleFrom(
                    foregroundColor: context.appColors.error,
                    textStyle: theme.textTheme.labelMedium,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '固定日程 $plannedCount 项${actualCount > 0 ? ' · 实际执行 $actualCount 项' : ''} · 北京时间',
            style: theme.textTheme.bodySmall,
          ),
          if (slots.isNotEmpty && !compact) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            Wrap(
              spacing: AppMetrics.spaceLg,
              runSpacing: AppMetrics.spaceXs,
              children: [
                if (plannedCount > 0)
                  _legend(context, '计划', context.appColors.primary, '按任务的固定计划时段绘制'),
                if (actualCount > 0)
                  _legend(context, '实际', context.appColors.warning, '按执行记录绘制，不占用计划时段'),
              ],
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          if (slots.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
              child: Text(
                widget.filtered ? '这一天没有符合筛选条件的固定日程。' : '这一天没有固定日程。',
                style: theme.textTheme.bodyMedium,
              ),
            )
          else if (compact)
            _compactList(context, slots)
          else
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final gutter = 58.0 * scale;
                  final width = math.max(
                    constraints.maxWidth,
                    gutter + columns * 112 * scale + 12,
                  );
                  final height = (end - start) * pixelsPerMinute;
                  final chartWidth = width - gutter - 12;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (width > constraints.maxWidth)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppMetrics.spaceLg,
                            0,
                            AppMetrics.spaceLg,
                            AppMetrics.spaceMd,
                          ),
                          child: Text(
                            '左右滑动查看并排任务',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: width,
                          height: height + 24 * scale,
                          child: Stack(
                            children: [
                              for (final minute in ticks)
                                Positioned(
                                  top: (minute - start) * pixelsPerMinute,
                                  left: 0,
                                  right: 12,
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: gutter,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            left: AppMetrics.spaceSm,
                                            right: AppMetrics.spaceSm,
                                          ),
                                          child: Text(
                                            timetableClock(minute),
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        ),
                                      ),
                                      const Expanded(child: Divider(height: 1)),
                                    ],
                                  ),
                                ),
                              if (nowMinute != null &&
                                  nowMinute >= start &&
                                  nowMinute < end)
                                Positioned(
                                  top:
                                      (nowMinute - start) * pixelsPerMinute - 2,
                                  left: 4,
                                  right: 12,
                                  child: IgnorePointer(
                                    child: Row(
                                      children: [
                                        Container(
                                          width: gutter - 4,
                                          color: context.appColors.primary,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            timetableClock(nowMinute),
                                            textAlign: TextAlign.center,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: context.appColors.onPrimary,
                                                ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Divider(
                                            color: context.appColors.primary,
                                            thickness: 1.5,
                                            height: 1,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              for (final slot in slots)
                                Positioned(
                                  key: Key('timetable-slot-${slot.id}'),
                                  top: (slot.start - start) * pixelsPerMinute,
                                  left:
                                      gutter +
                                      chartWidth * slot.column / slot.columns,
                                  width: chartWidth / slot.columns - 4,
                                  height: math.max(
                                    2,
                                    (slot.end - slot.start) * pixelsPerMinute,
                                  ),
                                  child: _slot(
                                    context,
                                    slot,
                                    pixelsPerMinute,
                                    scale,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          if (_layout.conflicts.isNotEmpty && !compact) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text('斜纹标记重叠时段，状态标签表示实际执行情况。', style: theme.textTheme.bodySmall),
          ],
          if (shortSlots.isNotEmpty && !compact)
            TextButton(
              onPressed:
                  widget.onShowList ??
                  () => setState(() => _showTimeline = false),
              style: TextButton.styleFrom(
                textStyle: theme.textTheme.labelSmall,
              ),
              child: Text('${shortSlots.length} 项较短时段 · 在列表中查看'),
            ),
        ],
      ),
    );
  }

  Widget _compactList(BuildContext context, List<TimetableSlot> slots) {
    final theme = Theme.of(context);
    final sorted = [...slots]..sort((a, b) => a.start.compareTo(b.start));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final slot in sorted)
          ListTile(
            key: Key('timetable-compact-${slot.id}'),
            contentPadding: EdgeInsets.zero,
            minVerticalPadding: AppMetrics.spaceSm,
            horizontalTitleGap: AppMetrics.spaceSm,
            leading: Icon(
              slot.conflicts.isNotEmpty
                  ? Icons.warning_amber_rounded
                  : slot.actual
                  ? Icons.history_rounded
                  : Icons.schedule_rounded,
              size: AppMetrics.iconSm,
              color: slot.conflicts.isNotEmpty
                  ? context.appColors.error
                  : slot.actual
                  ? context.appColors.warning
                  : theme.colorScheme.primary,
            ),
            title: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    slot.detail.mission.title,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Text(
                  phaseLabel(slot.detail.phase),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (slot.detail.mission.location case final location?)
                  MissionLocationLabel(
                    location: location,
                    leadingText: slot.timeLabel,
                    style: theme.textTheme.bodySmall,
                  )
                else
                  Text(slot.timeLabel, style: theme.textTheme.bodySmall),
                if (slot.conflicts.isNotEmpty)
                  Text(
                    '计划冲突 ${slot.conflictMinutes.ceil()} 分钟',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
              ],
            ),
            trailing: const Icon(
              Icons.chevron_right_rounded,
              size: AppMetrics.iconSm,
            ),
            onTap: () => widget.onOpen(slot.id),
          ),
      ],
    );
  }

  Widget _legend(
    BuildContext context,
    String label,
    Color color,
    String description,
  ) => Tooltip(
    message: description,
    child: Semantics(
      label: '$label，$description',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
            ),
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );

  Widget _slot(
    BuildContext context,
    TimetableSlot slot,
    double pixelsPerMinute,
    double scale,
  ) {
    final theme = Theme.of(context);
    final phase = slot.detail.phase;
    final hasConflict = slot.conflicts.isNotEmpty;
    final minutes = slot.end - slot.start;
    // 实际区间槽位没有固定开始时刻（自选任务），不能按计划时刻判断“时段已过”。
    final fixedStart = slot.detail.schedule.fixedStartAt;
    final endAt = fixedStart?.add(
      Duration(minutes: slot.detail.schedule.plannedDurationMinutes),
    );
    final status =
        phase == MissionPhase.notStarted &&
            endAt != null &&
            !widget.clock().isBefore(endAt)
        ? '待开始 · 时段已过'
        : phaseLabel(phase);
    // 实际区间用“提醒棕”浅底与计划时段区分；运行中的计划时段仍用强调面。
    final color = slot.actual
        ? context.appColors.warningSoft
        : phase == MissionPhase.running
        ? context.appColors.primarySoft
        : context.appColors.surfaceMuted;
    final location = slot.detail.mission.location;
    return Semantics(
      label:
          '${slot.detail.mission.title}，${slot.timeLabel}，$status'
          '${location == null ? '' : '，地点：$location'}'
          '${hasConflict ? '，冲突 ${slot.conflictMinutes.ceil()} 分钟' : ''}',
      button: true,
      child: Tooltip(
        message:
            '${slot.timeLabel} ${slot.detail.mission.title} · $status'
            '${location == null ? '' : '\n地点：$location'}',
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            // 与列表行的 all-mission- key 分开：自选任务会同时出现在图和列表里。
            key: Key('timetable-bar-${slot.id}'),
            onTap: () => widget.onOpen(slot.id),
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _ConflictPainter(
                      slot,
                      context.appColors.errorSoft,
                      context.appColors.error,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 3,
                    color: hasConflict
                        ? context.appColors.error
                        : slot.actual
                        ? context.appColors.warning
                        : context.appColors.primary,
                  ),
                ),
                if (minutes * pixelsPerMinute >= 48 * scale)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceSm,
                      vertical: AppMetrics.spaceSm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (location != null)
                          ExcludeSemantics(
                            child: MissionLocationLabel(
                              location: location,
                              leadingText: slot.timeLabel,
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        else
                          Text(
                            slot.timeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        Text(
                          slot.detail.mission.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                        if (minutes * pixelsPerMinute >= 68 * scale) ...[
                          const SizedBox(height: 2),
                          Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (hasConflict &&
                            minutes * pixelsPerMinute >= 100 * scale)
                          InkWell(
                            onTap: () => _showConflicts(slot),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: AppMetrics.spaceXs,
                              ),
                              child: Text(
                                '冲突 ${slot.conflictMinutes.ceil()} 分钟',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: context.appColors.error,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  )
                else if (minutes * pixelsPerMinute >= 16 * scale)
                  // 短任务条只有一两行文字的位置：放“标题 · 时段”一行，
                  // 认不出是谁时看这一行即可，完整信息在悬浮提示和下方列表。
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceSm,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${slot.detail.mission.title} · ${slot.timeLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 斜纹只覆盖实际重叠区间，不把整张任务卡涂成错误状态。
class _ConflictPainter extends CustomPainter {
  const _ConflictPainter(this.slot, this.errorSoft, this.error);
  final TimetableSlot slot;
  final Color errorSoft;
  final Color error;
  @override
  void paint(Canvas canvas, Size size) {
    for (final conflict in slot.conflicts) {
      final top =
          (conflict.start - slot.start) / (slot.end - slot.start) * size.height;
      final bottom =
          (conflict.end - slot.start) / (slot.end - slot.start) * size.height;
      final rect = Rect.fromLTRB(0, top, size.width, bottom);
      canvas.save();
      canvas.clipRect(rect);
      canvas.drawRect(
        rect,
        Paint()..color = errorSoft.withValues(alpha: .8),
      );
      final paint = Paint()
        ..color = error.withValues(alpha: .09)
        ..strokeWidth = 4;
      for (var x = -rect.height; x < size.width; x += 12) {
        canvas.drawLine(Offset(x, bottom), Offset(x + rect.height, top), paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConflictPainter oldDelegate) =>
      oldDelegate.slot != slot ||
      oldDelegate.errorSoft != errorSoft ||
      oldDelegate.error != error;
}
