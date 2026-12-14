import '../../domain/rules/mission_misc_rules.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/execution_entities.dart';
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
      switch (item.phase) {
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
  return TodayMissionItem(
    schedule: schedule,
    phase: item.phase,
    events: item.events,
    id: item.mission.id,
    title: item.mission.title,
    location: item.mission.location,
    isFixed: isFixed,
    isCancelled: isCancelled,
    startTime: startTime,
    fixedStartAt: schedule.fixedStartAt,
    plannedDurationMinutes: schedule.plannedDurationMinutes,
    plannedDurationLabel: '${schedule.plannedDurationMinutes} 分钟',
    statusLabel: statusLabel,
    durationLabel: statusLabel == null
        ? '计划 ${schedule.plannedDurationMinutes} 分钟'
        : '$statusLabel · 计划 ${schedule.plannedDurationMinutes} 分钟',
    timeZoneLabel: schedule.timeZone == defaultScheduleTimeZone
        ? null
        : schedule.timeZone,
  );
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
}

class TodayNextAction {
  const TodayNextAction({
    required this.missionId,
    required this.title,
    required this.detail,
  });

  final String missionId;
  final String title;
  final MissionDetail detail;
}

TodayNextAction? selectTodayNextAction(
  TodayMissionGroups missions,
  List<MissionDetail> pendingEvidence,
) {
  final selectedDayIds = <String>{
    for (final item in missions.fixed) item.id,
    for (final item in missions.flexible) item.id,
  };
  final detail = pendingEvidence
      .where((item) => !selectedDayIds.contains(item.mission.id))
      .firstOrNull;
  if (detail == null) return null;
  return TodayNextAction(
    missionId: detail.mission.id,
    title: detail.mission.title,
    detail: detail,
  );
}

class TodayMissionItem {
  const TodayMissionItem({
    this.schedule,
    required this.id,
    required this.title,
    this.location,
    required this.isFixed,
    required this.isCancelled,
    required this.startTime,
    required this.fixedStartAt,
    required this.plannedDurationMinutes,
    required this.plannedDurationLabel,
    this.statusLabel,
    required this.durationLabel,
    required this.timeZoneLabel,
    this.phase = MissionPhase.notStarted,
    this.events = const [],
  });

  final String id;
  final MissionScheduleRevision? schedule;
  final String title;
  final String? location;
  final bool isFixed;
  final bool isCancelled;
  final String startTime;
  final DateTime? fixedStartAt;
  final int plannedDurationMinutes;
  final String plannedDurationLabel;

  final String? statusLabel;
  final String durationLabel;
  final String? timeZoneLabel;
  final MissionPhase phase;
  final List<ExecutionEvent> events;
}

DateTime? plannedTimeSlotEnd(TodayMissionItem item) {
  final start = item.fixedStartAt;
  return start == null
      ? null
      : fixedTimeSlotEnd(start, item.plannedDurationMinutes, item.events);
}

String scheduleTimeRangeLabel(TodayMissionItem item) {
  final start = item.fixedStartAt;
  final end = plannedTimeSlotEnd(item);
  final schedule = item.schedule;
  if (start == null || end == null || schedule == null) {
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
  if (item.phase != MissionPhase.notStarted) {
    return phaseLabel(item.phase);
  }
  if (item.isCancelled) return '已取消';
  if (isInPlannedTimeSlot(item, now)) return '当前时段';
  final end = plannedTimeSlotEnd(item);
  if (item.fixedStartAt != null && end != null && !now.isBefore(end)) {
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
  final start = item.fixedStartAt;
  if (!item.isFixed || item.isCancelled || start == null) return false;
  final end = plannedTimeSlotEnd(item)!;
  return !now.isBefore(start) && now.isBefore(end);
}

double plannedTimeSlotProgress(TodayMissionItem item, DateTime now) {
  final start = item.fixedStartAt;
  if (!item.isFixed ||
      item.isCancelled ||
      start == null ||
      item.plannedDurationMinutes <= 0) {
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
    focus = items.indexWhere((item) => item.fixedStartAt!.isAfter(now));
  }
  if (focus < 0) focus = items.length - 1;
  final start = (focus - 1).clamp(0, items.length - limit);
  return items.sublist(start, start + limit);
}
