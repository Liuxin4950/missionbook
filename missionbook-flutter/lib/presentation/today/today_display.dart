import '../../domain/rules/mission_misc_rules.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/mission_entities.dart';
import '../missions/shared/mission_display_widgets.dart';

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

DateTime todayInScheduleTimeZone() =>
    tz.TZDateTime.now(tz.getLocation(defaultScheduleTimeZone));

String scheduleDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String scheduleDateLabel(DateTime date) =>
    '${date.month}月${date.day}日 · ${_weekdays[date.weekday - 1]}';

String scheduleDateLabelCompact(DateTime date) => '${date.month}月${date.day}日';

TodayMissionGroups groupMissionsForDisplay(
  List<ScheduledMission> missions, {
  DateTime? now,
}) {
  final fixed = <TodayMissionItem>[];
  final flexible = <TodayMissionItem>[];
  final activeFlexible = <TodayMissionItem>[];
  final pendingFlexible = <TodayMissionItem>[];
  final closedFlexible = <TodayMissionItem>[];
  final cancelled = <TodayMissionItem>[];
  for (final mission in missions) {
    final item = _missionItem(mission, now);
    if (item.isCancelled) {
      cancelled.add(item);
    } else if (item.isFixed) {
      fixed.add(item);
    } else {
      switch (item.source.phase) {
        case MissionPhase.notStarted:
          flexible.add(item);
        case MissionPhase.running:
        case MissionPhase.paused:
          activeFlexible.add(item);
        case MissionPhase.evidencePending:
        case MissionPhase.reportPending:
          pendingFlexible.add(item);
        case MissionPhase.closed:
        case MissionPhase.cancelled:
          closedFlexible.add(item);
      }
    }
  }
  return TodayMissionGroups(
    fixed: List.unmodifiable(fixed),
    flexible: List.unmodifiable([
      ...flexible,
      ...activeFlexible,
      ...pendingFlexible,
      ...closedFlexible,
    ]),
    cancelled: List.unmodifiable(cancelled),
  );
}

TodayMissionItem _missionItem(ScheduledMission item, DateTime? now) {
  final schedule = item.schedule;
  final isFixed = schedule.timePolicy == TimePolicy.fixed;
  final isCancelled = item.mission.cancelledAt != null;
  final String? statusLabel = isCancelled
      ? '已取消'
      : missionAttention(item.phase, schedule, now ?? DateTime.now()) ==
            MissionAttention.overdue
      ? '待处理'
      : item.phase == MissionPhase.notStarted
      ? null
      : phaseLabel(item.phase);
  var startTime = '';
  if (isFixed) {
    final startAt = schedule.fixedStartAt;
    if (startAt == null) {
      throw const FormatException('固定任务缺少开始时刻');
    }
    final local = tz.TZDateTime.from(
      startAt,
      tz.getLocation(schedule.timeZone),
    );
    startTime =
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
  return TodayMissionItem(item, startTime, statusLabel);
}

class TodayMissionGroups {
  const TodayMissionGroups({
    required this.fixed,
    required this.flexible,
    required this.cancelled,
  });

  const TodayMissionGroups.empty()
    : fixed = const [],
      flexible = const [],
      cancelled = const [];

  final List<TodayMissionItem> fixed;
  final List<TodayMissionItem> flexible;
  final List<TodayMissionItem> cancelled;

  bool get isEmpty => fixed.isEmpty && flexible.isEmpty && cancelled.isEmpty;
  List<MissionDetail> otherDays(List<MissionDetail> pending) {
    if (pending.isEmpty) return const [];
    final today = {
      for (final item in fixed) item.id,
      for (final item in flexible) item.id,
    };
    return pending.where((item) => !today.contains(item.mission.id)).toList();
  }
}

/// 行只保存显示时生成的文字，任务、排期和事件沿用查询快照。
class TodayMissionItem {
  const TodayMissionItem(this.source, this.startTime, this.statusLabel);
  final ScheduledMission source;
  final String startTime;
  final String? statusLabel;

  String get id => source.mission.id;
  bool get isFixed => source.schedule.timePolicy == TimePolicy.fixed;
  bool get isCancelled => source.mission.cancelledAt != null;
  String get plannedDurationLabel =>
      '${source.schedule.plannedDurationMinutes} 分钟';
  String get durationLabel => statusLabel == null
      ? '计划 $plannedDurationLabel'
      : '$statusLabel · 计划 $plannedDurationLabel';
  String? get timeZoneLabel =>
      source.schedule.timeZone == defaultScheduleTimeZone
      ? null
      : source.schedule.timeZone;
}

DateTime? plannedTimeSlotEnd(TodayMissionItem item) {
  final start = item.source.schedule.fixedStartAt;
  return start == null
      ? null
      : fixedTimeSlotEnd(
          start,
          item.source.schedule.plannedDurationMinutes,
          item.source.events,
        );
}

String scheduleTimeRangeLabel(TodayMissionItem item) {
  final start = item.source.schedule.fixedStartAt;
  final end = plannedTimeSlotEnd(item);
  final schedule = item.source.schedule;
  if (start == null || end == null) {
    return item.plannedDurationLabel;
  }
  final location = tz.getLocation(schedule.timeZone);
  final localStart = tz.TZDateTime.from(start, location);
  final localEnd = tz.TZDateTime.from(end, location);
  String clock(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';

  final startDate = scheduleDateKey(localStart);
  final endDate = scheduleDateKey(localEnd);
  final nextDate = scheduleDateKey(
    DateTime.utc(localStart.year, localStart.month, localStart.day + 1),
  );
  final endLabel = endDate == startDate
      ? clock(localEnd)
      : endDate == nextDate
      ? '次日${clock(localEnd)}'
      : '${localEnd.month}/${localEnd.day} ${clock(localEnd)}';
  return '${clock(localStart)}–$endLabel';
}

/// 计划时段与执行阶段是两件事：STOP 后的待确认、已结束都不会显示成“执行中”。
String scheduleRowStatus(TodayMissionItem item, DateTime now) {
  if (item.source.phase != MissionPhase.notStarted) {
    return phaseLabel(item.source.phase);
  }
  if (item.isCancelled) return '已取消';
  if (isInPlannedTimeSlot(item, now)) return '当前时段';
  final end = plannedTimeSlotEnd(item);
  if (item.source.schedule.fixedStartAt != null &&
      end != null &&
      !now.isBefore(end)) {
    return '时段已过';
  }
  return '待到时';
}

int plannedTimeSlotRemainingMinutes(TodayMissionItem item, DateTime now) {
  final end = plannedTimeSlotEnd(item);
  if (end == null || !isInPlannedTimeSlot(item, now)) return 0;
  return (end.difference(now).inMilliseconds / 60000).ceil();
}

bool isInPlannedTimeSlot(TodayMissionItem item, DateTime now) {
  final start = item.source.schedule.fixedStartAt;
  if (!item.isFixed || item.isCancelled || start == null) return false;
  final end = plannedTimeSlotEnd(item)!;
  return !now.isBefore(start) && now.isBefore(end);
}

double plannedTimeSlotProgress(TodayMissionItem item, DateTime now) {
  final start = item.source.schedule.fixedStartAt;
  if (!item.isFixed ||
      item.isCancelled ||
      start == null ||
      item.source.schedule.plannedDurationMinutes <= 0) {
    return 0;
  }
  return timelineSegmentProgress(start, plannedTimeSlotEnd(item)!, now);
}

double timelineSegmentProgress(DateTime start, DateTime end, DateTime now) {
  if (now.isBefore(start)) return 0;
  if (!now.isBefore(end)) return 1;
  final interval = end.difference(start).inMicroseconds;
  if (interval <= 0) return 1;
  return now.difference(start).inMicroseconds / interval;
}

List<TodayMissionItem> schedulePreview(
  List<TodayMissionItem> items,
  DateTime now, {
  int limit = 4,
}) {
  assert(limit > 0);
  if (items.length <= limit) return items;
  var focus = items.indexWhere((item) => isInPlannedTimeSlot(item, now));
  if (focus < 0) {
    focus = items.indexWhere(
      (item) => item.source.schedule.fixedStartAt!.isAfter(now),
    );
  }
  if (focus < 0) focus = items.length - 1;
  final start = (focus - 1).clamp(0, items.length - limit);
  return items.sublist(start, start + limit);
}
