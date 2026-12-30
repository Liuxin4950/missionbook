import '../../../domain/calendar_date.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/rules/mission_misc_rules.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/rules/execution_event_rules.dart';
import '../../widgets/app_sheets.dart';
import '../shared/mission_display_widgets.dart';

Future<void> showTimetableConflicts(
  BuildContext context, {
  required List<({DateTime day, TimetableDay layout})> days,
  required ValueChanged<String> onOpen,
  TimetableSlot? selected,
}) async {
  final target = await showAdaptiveSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppDialogHeader(
              title: Text('计划时间冲突'),
              bottomGap: AppMetrics.spaceSm,
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.dialogHorizontalPadding,
                  0,
                  AppMetrics.dialogHorizontalPadding,
                  AppMetrics.dialogBottomPadding,
                ),
                children: [
                  const Text('以下计划时段重叠，点击任务查看或调整。'),
                  for (final entry in days)
                    if (entry.layout.conflicts.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.dialogSectionGap),
                      Text(
                        calendarDate(entry.day),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final conflict
                          in selected?.conflicts ?? entry.layout.conflicts) ...[
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text(
                          '${timetableClock(conflict.start)}–${timetableClock(conflict.end)}'
                          ' · 重叠 ${(conflict.end - conflict.start).ceil()} 分钟',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: context.appColors.error),
                        ),
                        for (final slot in [conflict.first, conflict.second])
                          ListTile(
                            title: Text(slot.detail.mission.title),
                            subtitle: Text(
                              '${slot.timeLabel} · ${phaseLabel(slot.detail.phase)}'
                              '${slot.visible ? '' : ' · 已被筛选隐藏'}',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => Navigator.pop(context, slot.id),
                          ),
                        const Divider(),
                      ],
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (target != null && context.mounted) onOpen(target);
}

// 同一时间轴不能混用各任务的钟面时间；默认时区由领域统一定义。

DateTime timetableNow(DateTime instant) =>
    tz.TZDateTime.from(instant, tz.getLocation(defaultScheduleTimeZone));

String timetableClock(double minute) {
  final value = minute.floor();
  return '${(value ~/ 60).toString().padLeft(2, '0')}:'
      '${(value % 60).toString().padLeft(2, '0')}';
}

class TimetableSlot {
  TimetableSlot(
    this.detail,
    this.start,
    this.end, {
    this.continuesBefore = false,
    this.continuesAfter = false,
    this.actual = false,
    this.visible = true,
  });

  final ScheduledMission detail;
  final double start; // 相对所选日期零点的分钟数，跨日任务已裁切。
  final double end;
  final bool continuesBefore; // 真实起点在前一天，当前只显示续入部分。
  final bool continuesAfter; // 真实终点在后一天。
  final bool actual;
  final bool visible;
  int column = 0;
  int columns = 1;
  final conflicts = <TimetableConflict>[];

  double displayEnd(double minimum) => math.max(end, start + minimum);
  String get id => detail.mission.id;
  String get timeLabel =>
      '${actual ? '实际 ' : ''}'
      '${timetableClock(start)}–${timetableClock(end)}'
      '${continuesBefore ? ' · 接前日' : ''}${continuesAfter ? ' · 续次日' : ''}';

  late final double conflictMinutes = _conflictMinutes();

  double _conflictMinutes() {
    if (conflicts.isEmpty) return 0;
    // 冲突按较晚的起点依次加入，同一时段只计一次。
    var start = conflicts.first.start;
    var end = conflicts.first.end;
    var total = 0.0;
    for (final conflict in conflicts.skip(1)) {
      if (conflict.start <= end) {
        end = math.max(end, conflict.end);
      } else {
        total += end - start;
        start = conflict.start;
        end = conflict.end;
      }
    }
    return total + end - start;
  }
}

class TimetableConflict {
  const TimetableConflict(this.first, this.second, this.start, this.end);
  final TimetableSlot first;
  final TimetableSlot second;
  final double start;
  final double end;
}

({double start, double end}) timetableWindow(
  Iterable<TimetableSlot> slots, {
  double? nowMinute,
  double minWindow = 120,
}) {
  double? lowest = nowMinute;
  double? highest = nowMinute;
  for (final slot in slots) {
    lowest = lowest == null ? slot.start : math.min(lowest, slot.start);
    highest = highest == null ? slot.end : math.max(highest, slot.end);
  }
  if (lowest == null || highest == null) {
    return (start: 8 * 60, end: 18 * 60);
  }
  var start = math.max(0.0, ((lowest - 15) / 30).floor() * 30.0);
  var end = math.min(1440.0, ((highest + 15) / 30).ceil() * 30.0);
  while (end - start < minWindow && (start > 0 || end < 1440)) {
    if (start > 0) start -= 30;
    if (end - start < minWindow && end < 1440) end += 30;
  }
  return (start: start, end: end);
}

_Span? _displaySpan(ScheduledMission detail, DateTime now) {
  if (detail.phase == MissionPhase.cancelled) return null;
  final fixed = detail.schedule.fixedStartAt;
  if (fixed != null) return (from: fixed, until: detail.fixedEnd!);
  final events = detail.events;
  if (events.isEmpty || events.first.isRetrospective) return null;
  final from = events.first.occurredAt;
  final times = calculateExecutionTimes(events, now, schedule: detail.schedule);
  return (from: from, until: from.add(times.elapsed));
}

bool timetableOverlapsRange(
  MissionDetail detail,
  DateTime from,
  DateTime until,
  DateTime now,
) {
  final span = _displaySpan(detail, now);
  if (detail.schedule.fixedStartAt == null || span == null) {
    final date = detail.schedule.scheduledDate;
    final firstKey = calendarDate(from);
    final lastKey = calendarDate(
      DateTime.utc(until.year, until.month, until.day - 1),
    );
    if (date.compareTo(firstKey) >= 0 && date.compareTo(lastKey) <= 0) {
      return true;
    }
  }
  if (span == null) return false;
  return span.overlaps(_midnight(from), _midnight(until));
}

Iterable<String> timetableDateKeys(MissionDetail detail, DateTime now) sync* {
  final span = _displaySpan(detail, now);
  final scheduled = detail.schedule.fixedStartAt == null || span == null
      ? detail.schedule.scheduledDate
      : null;
  if (scheduled != null) yield scheduled;
  if (span == null) return;
  final from = timetableNow(span.from);
  final until = timetableNow(
    span.until.isAfter(span.from)
        ? span.until.subtract(const Duration(microseconds: 1))
        : span.from,
  );
  var day = DateTime.utc(from.year, from.month, from.day);
  final last = DateTime.utc(until.year, until.month, until.day);
  while (!day.isAfter(last)) {
    final key = calendarDate(day);
    if (key != scheduled) yield key;
    day = DateTime.utc(day.year, day.month, day.day + 1);
  }
}

typedef _Span = ({DateTime from, DateTime until});

DateTime _midnight(DateTime date, [int offset = 0]) => tz.TZDateTime(
  tz.getLocation(defaultScheduleTimeZone),
  date.year,
  date.month,
  date.day + offset,
);

extension on _Span {
  bool overlaps(DateTime start, DateTime end) =>
      from.isBefore(end) &&
      (until == from ? !from.isBefore(start) : until.isAfter(start));

  TimetableSlot clip(
    ScheduledMission detail,
    DateTime start,
    DateTime end, {
    bool visible = true,
  }) => TimetableSlot(
    detail,
    math.max(0, from.difference(start).inMilliseconds / 60000),
    math.min(1440, until.difference(start).inMilliseconds / 60000),
    continuesBefore: from.isBefore(start),
    continuesAfter: until.isAfter(end),
    actual: detail.schedule.fixedStartAt == null,
    visible: visible,
  );
}

class TimetableDay {
  const TimetableDay(this.slots, this.conflicts);
  final List<TimetableSlot> slots;
  final List<TimetableConflict> conflicts;

  factory TimetableDay.fromScheduled(
    Iterable<ScheduledMission> records,
    DateTime day, {
    required DateTime now,
    required double minimumDisplayMinutes,
  }) {
    final start = _midnight(day);
    final end = _midnight(day, 1);
    return TimetableDay._layout([
      for (final detail in records)
        if (_displaySpan(detail, now) case final span?
            when span.overlaps(start, end))
          span.clip(detail, start, end),
    ], minimumDisplayMinutes: minimumDisplayMinutes);
  }

  factory TimetableDay._layout(
    List<TimetableSlot> slots, {
    double? minimumDisplayMinutes,
  }) {
    slots.sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    // 筛选隐藏的固定任务仍可导致冲突，自选任务实际用时只参与排布。
    final all = slots.where((slot) => !slot.actual).toList();
    final conflicts = <TimetableConflict>[];
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        if (all[j].start >= all[i].end) break;
        if (!all[i].visible && !all[j].visible) continue;
        final conflict = TimetableConflict(
          all[i],
          all[j],
          all[j].start,
          math.min(all[i].end, all[j].end),
        );
        all[i].conflicts.add(conflict);
        all[j].conflicts.add(conflict);
        conflicts.add(conflict);
      }
    }
    if (minimumDisplayMinutes == null) {
      slots.removeWhere((slot) => !slot.visible);
    } else {
      for (final group in _overlapping(slots, minimumDisplayMinutes)) {
        final ends = <double>[];
        for (final slot in group) {
          final free = ends.indexWhere((end) => end <= slot.start);
          slot.column = free < 0 ? ends.length : free;
          final end = slot.displayEnd(minimumDisplayMinutes);
          if (free < 0) {
            ends.add(end);
          } else {
            ends[free] = end;
          }
        }
        for (final slot in group) {
          slot.columns = ends.length;
        }
      }
    }
    return TimetableDay(slots, conflicts);
  }
}

/// 按起点有序，日视图预留最小点击高度，周视图按真实时段合并。
Iterable<List<TimetableSlot>> _overlapping(
  List<TimetableSlot> slots,
  double minimum,
) sync* {
  var first = 0;
  var end = 0.0;
  for (var i = 0; i < slots.length; i++) {
    final slot = slots[i];
    if (i > first && slot.start >= end) {
      yield slots.sublist(first, i);
      first = i;
    }
    end = math.max(end, slot.displayEnd(minimum));
  }
  if (first < slots.length) yield slots.sublist(first);
}

/// 只取日历字段，使用 UTC 做日历加减，避免设备时区和夏令时改变周界。
DateTime timetableWeekStart(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day - day.weekday + 1);

const timetableWeekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

class WeekTimetableDay {
  const WeekTimetableDay(this.date, this.layout, this.other);
  final DateTime date;
  final TimetableDay layout;
  final List<MissionDetail> other;
  bool get supported => date.year >= 1 && date.year <= 9999;
}

class TimetableWeek {
  TimetableWeek.build(
    List<MissionDetail> records,
    DateTime anchor, {
    required DateTime now,
    required bool Function(MissionDetail) visible,
  }) : start = timetableWeekStart(anchor) {
    final dates = List.generate(
      7,
      (i) => DateTime.utc(start.year, start.month, start.day + i),
    );
    final boundaries = List.generate(8, (i) => _midnight(start, i));
    final byDate = {
      for (final date in dates) calendarDate(date): <MissionDetail>[],
    };
    final slots = List.generate(7, (_) => <TimetableSlot>[]);
    for (final detail in records) {
      final span = _displaySpan(detail, now);
      final other = detail.schedule.fixedStartAt == null || span == null
          ? byDate[detail.schedule.scheduledDate]
          : null;
      final inWeek =
          span != null && span.overlaps(boundaries.first, boundaries.last);
      if (!inWeek && other == null) continue;
      final show = visible(detail);
      if (show) other?.add(detail);
      if (!inWeek || (!show && detail.schedule.fixedStartAt == null)) continue;
      for (var i = 0; i < 7; i++) {
        if (span.overlaps(boundaries[i], boundaries[i + 1])) {
          slots[i].add(
            span.clip(detail, boundaries[i], boundaries[i + 1], visible: show),
          );
        }
      }
    }
    days = [
      for (var i = 0; i < 7; i++)
        WeekTimetableDay(
          dates[i],
          TimetableDay._layout(slots[i]),
          byDate[calendarDate(dates[i])]!,
        ),
    ];
  }

  final DateTime start;
  late final List<WeekTimetableDay> days;
}

class WeekTimetableBlock {
  WeekTimetableBlock(this.slots);
  final List<TimetableSlot> slots;
  double get start => slots.first.start;
  double get end => slots.fold(start, (end, slot) => math.max(end, slot.end));
  bool get hasConflict => slots.any((slot) => slot.conflicts.isNotEmpty);
}

Iterable<WeekTimetableBlock> weekTimetableBlocks(List<TimetableSlot> slots) =>
    _overlapping(slots, 0).map(WeekTimetableBlock.new);
