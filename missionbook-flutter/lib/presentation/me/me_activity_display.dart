import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/execution_time_rules.dart';

/// 活跃周的界面标签；日期本身由领域汇总提供。
extension MissionActivityDayLabels on MissionActivityDay {
  String get weekdayLabel => switch (date.weekday) {
    DateTime.monday => '一',
    DateTime.tuesday => '二',
    DateTime.wednesday => '三',
    DateTime.thursday => '四',
    DateTime.friday => '五',
    DateTime.saturday => '六',
    DateTime.sunday => '日',
    _ => '',
  };

  String get accessibleDateLabel => '${date.month}月${date.day}日';
}

String activityDurationLabel(int minutes) {
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  if (hours == 0) return '$remainder 分钟';
  if (remainder == 0) return '$hours 小时';
  return '$hours 小时 $remainder 分钟';
}

String activityRecordDateLabel(MissionDetail mission) {
  final value =
      mission.effectiveOccurrenceDate ?? mission.schedule.scheduledDate;
  final fields = value.split('-');
  if (fields.length != 3) return value;
  return '${int.parse(fields[1])}/${int.parse(fields[2])}';
}

int activityFocusMinutes(MissionDetail mission) {
  final end = mission.events
      .where((event) => event.type == ExecutionEventType.end)
      .lastOrNull;
  if (end == null) return 0;
  return calculateExecutionTimes(
    mission.events,
    end.occurredAt,
    schedule: mission.schedule,
  ).focus.inMinutes;
}
