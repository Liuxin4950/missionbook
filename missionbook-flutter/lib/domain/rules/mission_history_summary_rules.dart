import 'package:timezone/timezone.dart' as tz;

import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import 'execution_event_rules.dart';

/// 未被后续报告替代的用户报告；读取顺序与仓储查询顺序一致。
UserExecutionReport? effectiveUserReportOf(List<UserExecutionReport> reports) {
  final replaced = reports
      .map((report) => report.supersedesId)
      .whereType<String>()
      .toSet();
  return reports.where((report) => !replaced.contains(report.id)).firstOrNull;
}

/// 用户报告“已完成”的 END 事件；每个任务最多一条 END。
ExecutionEvent? completionReportOf(List<ExecutionEvent> events) {
  for (final event in events) {
    if (event.type == ExecutionEventType.end &&
        event.userReportedResult == UserReportedResult.completed) {
      return event;
    }
  }
  return null;
}

bool endReportedCompletedOf(List<ExecutionEvent> events) =>
    completionReportOf(events) != null;

/// 历史展示日期：有效报告的发生日期；补记 END 取原计划日期；
/// 其余取 STOP 或最后事件在设备本地时区的日期。
String? effectiveOccurrenceDateOf({
  required MissionScheduleRevision schedule,
  required List<ExecutionEvent> events,
  required List<UserExecutionReport> userReports,
}) {
  final report = effectiveUserReportOf(userReports);
  if (report != null) return report.occurrenceDate;
  if (events.isEmpty ||
      !events.any((event) => event.type == ExecutionEventType.end)) {
    return null;
  }
  // 补记的 END 记录的是补报时刻，实际发生日期取原计划日期。
  if (events.any(
    (event) => event.type == ExecutionEventType.end && event.isRetrospective,
  )) {
    return schedule.scheduledDate;
  }
  final instant =
      events
          .where((event) => event.type == ExecutionEventType.stop)
          .firstOrNull
          ?.occurredAt ??
      events.last.occurredAt;
  final local = instant.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

/// 累计统计：与原先页面逐条累计的口径一致，只统计以 END 收尾的已结束任务。
MissionStatistics summarizeFinishedMissions(List<MissionHistoryFacts> facts) {
  var ended = 0;
  var focus = Duration.zero;
  var reported = Duration.zero;
  for (final item in facts) {
    if (!item.lastEventEnded) continue;
    ended++;
    reported +=
        effectiveUserReportOf(item.userReports)?.duration ?? Duration.zero;
    focus += calculateExecutionTimes(
      item.events,
      item.events.last.occurredAt,
      schedule: item.schedule,
    ).focus;
  }
  return MissionStatistics(
    endedCount: ended,
    focusMinutes: focus.inMinutes,
    reportedMinutes: reported.inMinutes,
  );
}

/// 近七个上海日历日的结束次数与应用 Focus；补记与自报日期口径保持不变。
MissionActivityWeek summarizeActivityWeek(
  List<MissionHistoryFacts> facts, {
  required DateTime now,
}) {
  final location = tz.getLocation(defaultScheduleTimeZone);
  final localNow = tz.TZDateTime.from(now, location);
  final today = DateTime.utc(localNow.year, localNow.month, localNow.day);
  final firstDay = today.subtract(const Duration(days: 6));
  final focusSeconds = <String, int>{};
  final endedCounts = <String, int>{};

  for (final item in facts) {
    final end = item.lastEnd;
    if (end == null) continue;

    final date = missionActivityDate(item, end, location);
    if (date.isBefore(firstDay) || date.isAfter(today)) continue;

    final dateKey = _dateKey(date);
    final focus = calculateExecutionTimes(
      item.events,
      end.occurredAt,
      schedule: item.schedule,
    ).focus;
    focusSeconds.update(
      dateKey,
      (value) => value + focus.inSeconds,
      ifAbsent: () => focus.inSeconds,
    );
    endedCounts.update(dateKey, (value) => value + 1, ifAbsent: () => 1);
  }

  final days = <MissionActivityDay>[];
  var totalFocusSeconds = 0;
  var activeDays = 0;
  for (var offset = 0; offset < 7; offset++) {
    final date = firstDay.add(Duration(days: offset));
    final dateKey = _dateKey(date);
    final seconds = focusSeconds[dateKey] ?? 0;
    final endedCount = endedCounts[dateKey] ?? 0;
    totalFocusSeconds += seconds;
    if (endedCount > 0) activeDays++;
    days.add(
      MissionActivityDay(
        date: date,
        focusMinutes: seconds ~/ 60,
        endedCount: endedCount,
      ),
    );
  }

  return MissionActivityWeek(
    days: List.unmodifiable(days),
    totalFocusMinutes: totalFocusSeconds ~/ 60,
    activeDays: activeDays,
  );
}

/// 一次结束事实在活跃周中的上海日历日；数据层筛选必须覆盖同一口径。
DateTime missionActivityDate(
  MissionHistoryFacts item,
  ExecutionEvent end,
  tz.Location location,
) {
  final report = effectiveUserReportOf(item.userReports);
  if (report != null && report.actualStart != null) {
    final local = tz.TZDateTime.from(report.actualStart!, location);
    return DateTime.utc(local.year, local.month, local.day);
  }
  if (end.isRetrospective) return _parseDate(item.schedule.scheduledDate);

  final stop = item.events
      .where((event) => event.type == ExecutionEventType.stop)
      .firstOrNull;
  final instant = stop?.occurredAt ?? end.occurredAt;
  final local = tz.TZDateTime.from(instant, location);
  return DateTime.utc(local.year, local.month, local.day);
}

DateTime _parseDate(String value) {
  final fields = value.split('-').map(int.parse).toList(growable: false);
  return DateTime.utc(fields[0], fields[1], fields[2]);
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
