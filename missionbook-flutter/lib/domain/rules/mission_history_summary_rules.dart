import '../calendar_date.dart';
import 'package:timezone/timezone.dart' as tz;

import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import 'execution_event_rules.dart';

/// 未被后续报告替代的用户报告；读取顺序与仓储查询顺序一致。
UserExecutionReport? effectiveUserReportOf(List<UserExecutionReport> reports) {
  if (reports.isEmpty) return null;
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

/// 历史展示按报告日期、补记计划日、设备本地执行日依次取值。
String? effectiveOccurrenceDateOf({
  required MissionScheduleRevision schedule,
  required List<ExecutionEvent> events,
  required UserExecutionReport? report,
}) {
  if (report != null) return report.occurrenceDate;
  final end = events.lastOrNull;
  if (end == null || end.type != ExecutionEventType.end) return null;
  if (end.isRetrospective) return schedule.scheduledDate;
  return calendarDate(_executionInstant(events).toLocal());
}

DateTime _executionInstant(List<ExecutionEvent> events) =>
    events
        .where((e) => e.type == ExecutionEventType.stop)
        .firstOrNull
        ?.occurredAt ??
    events.last.occurredAt;

/// 分批消费同一历史快照，只保留七天的计数和最近三条记录。
class MissionActivitySummary {
  MissionActivitySummary(DateTime now) {
    _firstDay = _day(now).subtract(const Duration(days: 6));
  }

  final _zone = tz.getLocation(defaultScheduleTimeZone);
  late final DateTime _firstDay;
  final _seconds = List.filled(7, 0);
  final _counts = List.filled(7, 0);
  final _recent = <RecentMission>[];
  var _ended = 0;
  var _focus = Duration.zero;
  var _reported = Duration.zero;

  DateTime _day(DateTime instant) {
    final local = tz.TZDateTime.from(instant, _zone);
    return DateTime.utc(local.year, local.month, local.day);
  }

  void add(
    String id,
    String title,
    MissionScheduleRevision schedule,
    List<ExecutionEvent> events,
    List<UserExecutionReport> reports,
  ) {
    final end = events.last;
    if (end.type != ExecutionEventType.end) return;
    final report = effectiveUserReportOf(reports);
    final focus = calculateExecutionTimes(
      events,
      end.occurredAt,
      schedule: schedule,
    ).focus;
    _ended++;
    _focus += focus;
    _reported += report?.duration ?? Duration.zero;

    // 周活跃按上海日历日计，用户只报日期时沿用原执行事实。
    final start = report?.actualStart;
    final day = start != null
        ? _day(start)
        : end.isRetrospective
        ? validateScheduledDate(schedule.scheduledDate)
        : _day(_executionInstant(events));
    final index = day.difference(_firstDay).inDays;
    if (index >= 0 && index < 7) {
      _seconds[index] += focus.inSeconds;
      _counts[index]++;
    }

    // 与历史分页的日期降序、结束时间降序、编号升序一致。
    final date = effectiveOccurrenceDateOf(
      schedule: schedule,
      events: events,
      report: report,
    )!;
    final position = _recent.indexWhere((item) {
      if (date != item.date) return date.compareTo(item.date) > 0;
      final order = end.occurredAt.compareTo(item.endedAt);
      return order != 0 ? order > 0 : id.compareTo(item.id) < 0;
    });
    if (position < 0 && _recent.length == 3) return;
    _recent.insert(position < 0 ? _recent.length : position, (
      id: id,
      title: title,
      date: date,
      endedAt: end.occurredAt,
      focusMinutes: focus.inMinutes,
    ));
    if (_recent.length > 3) _recent.removeLast();
  }

  MissionStatistics finish() => (
    endedCount: _ended,
    focusMinutes: _focus.inMinutes,
    reportedMinutes: _reported.inMinutes,
    recent: List.unmodifiable(_recent),
    week: MissionActivityWeek(
      days: List.generate(
        7,
        (i) => MissionActivityDay(
          date: _firstDay.add(Duration(days: i)),
          focusMinutes: _seconds[i] ~/ 60,
          endedCount: _counts[i],
        ),
        growable: false,
      ),
      totalFocusMinutes: _seconds.reduce((a, b) => a + b) ~/ 60,
      activeDays: _counts.where((count) => count > 0).length,
    ),
  );
}
