import '../../domain/entities/execution_entities.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../memory/memory_context.dart';
import '../missions/mission_service.dart';

/// 纯读聚合用户近 14 天的客观执行容量画像与五层记忆上下文，供 AI 主动规划使用。
///
/// 不写入任何业务事实；失败时降级返回可用部分，不阻断规划流程。
class UserPlanningProfileBuilder {
  UserPlanningProfileBuilder({
    required MissionService missions,
    MemoryContextAssembler? memory,
    DateTime Function()? clock,
  }) : _missions = missions,
       _memory = memory,
       _clock = clock ?? DateTime.now;

  final MissionService _missions;
  final MemoryContextAssembler? _memory;
  final DateTime Function() _clock;

  Future<Map<String, Object?>> build({
    String? goalId,
    String? topic,
  }) async {
    final telemetry = await _buildTelemetry();
    String? memoryText;
    if (_memory != null) {
      try {
        final result = await _memory.assemble(goalId: goalId, topic: topic);
        if (!result.isEmpty) memoryText = result.text;
      } catch (_) {
        // 记忆读取失败不影响客观执行统计返回。
      }
    }
    return {
      'telemetry': telemetry,
      'memory': ?memoryText,
    };
  }

  Future<Map<String, Object?>> _buildTelemetry() async {
    final now = _clock().toUtc();
    final cutoff = now.subtract(const Duration(days: 14));
    final page = await _missions.findFinishedPage(limit: 80, offset: 0);
    var completed = 0;
    var notCompleted = 0;
    var totalFocusMinutes = 0;
    var weekdayFocusMinutes = 0;
    var weekendFocusMinutes = 0;
    final activeDays = <String>{};
    final weekdays = <String>{};
    final weekends = <String>{};
    var biasActual = 0;
    var biasPlanned = 0;
    final failureCounts = <String, int>{};

    for (final detail in page.items) {
      final endEvent = detail.events
          .where((event) => event.type == ExecutionEventType.end)
          .lastOrNull;
      if (endEvent == null || endEvent.occurredAt.isBefore(cutoff)) continue;

      final report = endEvent.userReportedResult;
      if (report == UserReportedResult.completed) {
        completed++;
      } else if (report == UserReportedResult.notCompleted) {
        notCompleted++;
      }

      final times = calculateExecutionTimes(
        detail.events,
        now,
        schedule: detail.schedule,
      );
      final focusMinutes = times.focus.inMinutes;
      totalFocusMinutes += focusMinutes;

      final localDay = endEvent.occurredAt.toLocal();
      final dayKey =
          '${localDay.year}-${localDay.month.toString().padLeft(2, '0')}-${localDay.day.toString().padLeft(2, '0')}';
      activeDays.add(dayKey);
      final isWeekend =
          localDay.weekday == DateTime.saturday ||
          localDay.weekday == DateTime.sunday;
      if (isWeekend) {
        weekends.add(dayKey);
        weekendFocusMinutes += focusMinutes;
      } else {
        weekdays.add(dayKey);
        weekdayFocusMinutes += focusMinutes;
      }

      if (report == UserReportedResult.completed &&
          focusMinutes > 0 &&
          detail.schedule.plannedDurationMinutes > 0) {
        biasActual += focusMinutes;
        biasPlanned += detail.schedule.plannedDurationMinutes;
      }

      for (final failure in detail.failures) {
        final category = (failure.userReasonCategory ?? failure.trigger).trim();
        if (category.isEmpty) continue;
        failureCounts[category] = (failureCounts[category] ?? 0) + 1;
      }
    }

    final totalEnded = completed + notCompleted;
    final topFailures = failureCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return {
      'windowDays': 14,
      'recentEndedCount': totalEnded,
      'completedCount': completed,
      'notCompletedCount': notCompleted,
      if (totalEnded > 0)
        'completionRate': double.parse(
          (completed / totalEnded).toStringAsFixed(2),
        ),
      if (activeDays.isNotEmpty)
        'avgDailyFocusMinutes': (totalFocusMinutes / activeDays.length).round(),
      if (weekdays.isNotEmpty)
        'weekdayAvgFocusMinutes':
            (weekdayFocusMinutes / weekdays.length).round(),
      if (weekends.isNotEmpty)
        'weekendAvgFocusMinutes':
            (weekendFocusMinutes / weekends.length).round(),
      if (biasPlanned > 0)
        'durationBiasRatio': double.parse(
          (biasActual / biasPlanned).toStringAsFixed(2),
        ),
      if (topFailures.isNotEmpty)
        'topFailureCategories': [
          for (final entry in topFailures.take(3))
            {'category': entry.key, 'count': entry.value},
        ],
    };
  }
}
