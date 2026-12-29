import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_chrome.dart';
import 'timetable_layout.dart';
import '../shared/mission_display_widgets.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';

class MissionTimetable extends StatefulWidget {
  const MissionTimetable({
    super.key,
    required this.day,
    required this.records,
    required this.onOpen,
    required this.clock,
    this.pixelsPerMinute = 2,
    this.showViewToggle = true,
    this.embedded = false,
    this.onShowList,
    this.additionalHeaderExtent = 0,
  });
  final DateTime day;
  final Iterable<ScheduledMission> records;
  final ValueChanged<String> onOpen;
  final DateTime Function() clock;
  final double pixelsPerMinute;

  final bool showViewToggle;
  final bool embedded;

  final VoidCallback? onShowList;
  final double additionalHeaderExtent;

  @override
  State<MissionTimetable> createState() => _MissionTimetableState();
}

class _MissionTimetableState extends VisibleClockState<MissionTimetable> {
  @override
  Duration get interval => const Duration(seconds: 30);
  bool _showTimeline = true;
  late TimetableDay _layout;

  /// 高度被压缩后仍要放得下一行「标题 · 时间」，短时段据此绘制。
  static const _minSlotHeight = 20.0;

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
    final sameDay = DateUtils.isSameDay(now, widget.day);
    final nowMinute = sameDay ? now.hour * 60.0 + now.minute : null;
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );

    // 窗口只依赖真实起止时刻，先按真实时段排一次即可确定可用高度。
    final probe = TimetableDay.fromScheduled(
      widget.records,
      widget.day,
      now: now,
      minimumDisplayMinutes: 0,
    );
    final window = timetableWindow(probe.slots, nowMinute: nowMinute);
    final start = window.start;
    final end = window.end;
    final chartBudget =
        (MediaQuery.sizeOf(context).height -
                MediaQuery.paddingOf(context).vertical -
                (360 + widget.additionalHeaderExtent) * scale)
            .clamp(180.0, 520.0);
    final pixelsPerMinute = math.min(
      widget.pixelsPerMinute * scale,
      chartBudget / (end - start),
    );
    // 压缩后的密度仍要保证一行文字：短时段按最小显示高度绘制，并参与并排分配。
    final minimumDisplayMinutes = _minSlotHeight * scale / pixelsPerMinute;
    _layout = TimetableDay.fromScheduled(
      widget.records,
      widget.day,
      now: now,
      minimumDisplayMinutes: minimumDisplayMinutes,
    );
    final slots = _layout.slots;
    final compact = !_showTimeline;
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
      showSurface: !widget.embedded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            children: [
              if (!widget.embedded)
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
                  style: AppTheme.textActionStyle(
                    foregroundColor: context.appColors.error,
                    textStyle: theme.textTheme.labelMedium,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          if (!widget.embedded)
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
                  _legend(
                    context,
                    '计划',
                    context.appColors.primary,
                    '按任务的固定计划时段绘制',
                  ),
                if (actualCount > 0)
                  _legend(
                    context,
                    '实际',
                    context.appColors.warning,
                    '按执行记录绘制，不占用计划时段',
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          if (slots.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
              child: Text('这一天没有固定日程。', style: theme.textTheme.bodyMedium),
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
                  // 末尾短时段的显示高度可能超出窗口，图表高度一并留出。
                  final displayEnd = slots.fold<double>(
                    end,
                    (value, slot) =>
                        math.max(value, slot.displayEnd(minimumDisplayMinutes)),
                  );
                  final height = (displayEnd - start) * pixelsPerMinute;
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
                                                  color: context
                                                      .appColors
                                                      .onPrimary,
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
                                  height: _slotHeight(
                                    slot,
                                    pixelsPerMinute,
                                    scale,
                                  ),
                                  child: _slot(
                                    context,
                                    slot,
                                    _slotHeight(slot, pixelsPerMinute, scale),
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
            minVerticalPadding: AppMetrics.spaceSm,
            horizontalTitleGap: AppMetrics.spaceSm,
            title: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '${slot.timeLabel}  ${slot.detail.mission.title}',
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
                Text(
                  [
                    '计划 ${slot.detail.schedule.plannedDurationMinutes} 分钟',
                    ?slot.detail.mission.location,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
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

  /// 短时段也按最小显示高度绘制，保证压缩后的图表仍能显示一行文字。
  double _slotHeight(
    TimetableSlot slot,
    double pixelsPerMinute,
    double scale,
  ) => math.max(
    _minSlotHeight * scale,
    (slot.end - slot.start) * pixelsPerMinute,
  );

  Widget _slot(
    BuildContext context,
    TimetableSlot slot,
    double height,
    double scale,
  ) {
    final theme = Theme.of(context);
    final phase = slot.detail.phase;
    final hasConflict = slot.conflicts.isNotEmpty;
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
                if (height >= 48 * scale)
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
                        if (height >= 68 * scale) ...[
                          const SizedBox(height: 2),
                          Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (hasConflict && height >= 100 * scale)
                          InkWell(
                            onTap: () => _showConflicts(slot),
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusSm,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceSm,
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
                else if (height >= 16 * scale)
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
      canvas.drawRect(rect, Paint()..color = errorSoft.withValues(alpha: .8));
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
