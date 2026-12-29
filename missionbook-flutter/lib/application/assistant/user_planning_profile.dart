import '../../domain/calendar_date.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/rules/effective_execution_record.dart';
import '../memory/assistant_knowledge_service.dart';
import '../missions/mission_service.dart';

/// 纯读聚合用户近 14 天的客观执行容量画像、同目标估时样本与有效笔记/技能上下文，供主动规划使用。
///
/// 不写入任何业务事实；未知耗时绝不按 0 计入；禁止访问记忆时绝不发送私人笔记或个人技能。
class UserPlanningProfileBuilder {
  UserPlanningProfileBuilder({
    required MissionService missions,
    AssistantKnowledgeService? knowledge,
    DateTime Function()? clock,
  }) : _missions = missions,
       _knowledge = knowledge,
       _clock = clock ?? DateTime.now;

  final MissionService _missions;
  final AssistantKnowledgeService? _knowledge;
  final DateTime Function() _clock;

  Future<Map<String, Object?>> build({
    String? goalId,
    String? topic,
    int? targetPlannedMinutes,
    bool includeGoalTelemetry = true,
    bool includeSkillBodies = true,
    Set<String> requestedSkillNames = const {},
  }) async {
    final telemetry = await _buildTelemetry(
      targetPlannedMinutes: targetPlannedMinutes,
    );
    Map<String, Object?>? goalTelemetry;
    if (includeGoalTelemetry && goalId != null && goalId.trim().isNotEmpty) {
      try {
        final goalDetails = await _missions.reader.findForGoal(goalId);
        final goalRecords = effectiveExecutionRecordsOf(
          goalDetails,
          now: _clock().toUtc(),
        );
        goalTelemetry = summarizeDurationSamples(
          goalRecords,
          goalId: goalId,
          targetPlannedMinutes: targetPlannedMinutes,
        ).toJson();
      } catch (_) {
        // 同目标估时失败不影响全局统计与知识上下文返回。
      }
    }
    KnowledgeContextResult? knowledgeContext;
    if (_knowledge != null) {
      try {
        knowledgeContext = await _knowledge.assembleContext(
          goalId: goalId,
          topic: topic,
          tokenBudget: includeSkillBodies
              ? AssistantKnowledgeService.defaultProactiveTokenBudget
              : AssistantKnowledgeService.defaultTokenBudget,
          includeSkillCatalog: true,
          includeSkillBodies: includeSkillBodies,
          requestedSkillNames: requestedSkillNames,
        );
      } catch (_) {
        // 笔记与技能读取失败不影响客观执行统计返回。
      }
    }
    return {
      'telemetry': telemetry,
      'goalTelemetry': ?goalTelemetry,
      if (knowledgeContext != null && !knowledgeContext.isEmpty)
        'knowledge': knowledgeContext.blocks,
      if (knowledgeContext != null)
        'loadedSkills': {
          for (final entry in knowledgeContext.injected)
            if (entry['kind'] == 'skill') entry['name'] as String: entry['id'],
        },
      if (knowledgeContext?.revision != null)
        'knowledgeRevision': knowledgeContext!.revision,
      if (knowledgeContext != null && knowledgeContext.noteRevisions.isNotEmpty)
        'noteRevisions': knowledgeContext.noteRevisions,
      if (knowledgeContext != null &&
          knowledgeContext.skillRevisions.isNotEmpty)
        'skillRevisions': knowledgeContext.skillRevisions,
      if (knowledgeContext != null && knowledgeContext.unreadSkills.isNotEmpty)
        'unreadSkills': knowledgeContext.unreadSkills,
    };
  }

  Future<Map<String, Object?>> _buildTelemetry({
    int? targetPlannedMinutes,
  }) async {
    final now = _clock().toUtc();
    final localNow = now.toLocal();
    final cutoffDate = calendarDate(
      DateTime(localNow.year, localNow.month, localNow.day - 14),
    );
    final page = await _missions.reader.findFinishedPage(limit: 80, offset: 0);
    final detailsById = {
      for (final detail in page.items) detail.mission.id: detail,
    };
    final effectiveRecords = effectiveExecutionRecordsOf(page.items, now: now);
    final recentRecords = <EffectiveExecutionRecord>[];
    var completed = 0;
    var notCompleted = 0;
    var totalFocusMinutes = 0;
    var weekdayFocusMinutes = 0;
    var weekendFocusMinutes = 0;
    var knownDurationCount = 0;
    var unknownDurationCount = 0;
    final activeFocusDays = <String>{};
    final weekdays = <String>{};
    final weekends = <String>{};
    final failureCounts = <String, int>{};

    for (final record in effectiveRecords) {
      if (record.effectiveOccurrenceDate.compareTo(cutoffDate) < 0) continue;
      recentRecords.add(record);

      final report = record.report;
      if (report == UserReportedResult.completed) {
        completed++;
      } else if (report == UserReportedResult.notCompleted) {
        notCompleted++;
      }

      if (record.hasKnownDuration) {
        knownDurationCount++;
        final focusMinutes = record.effectiveFocusMinutes!;
        totalFocusMinutes += focusMinutes;
        final dayKey = record.effectiveOccurrenceDate;
        activeFocusDays.add(dayKey);
        final localDay = validateScheduledDate(dayKey);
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
      } else {
        unknownDurationCount++;
      }

      final detail = detailsById[record.missionId];
      if (detail != null) {
        for (final failure in detail.failures) {
          final category = (failure.userReasonCategory ?? failure.trigger)
              .trim();
          if (category.isEmpty) continue;
          failureCounts[category] = (failureCounts[category] ?? 0) + 1;
        }
      }
    }

    final durationSummary = summarizeDurationSamples(
      recentRecords,
      targetPlannedMinutes: targetPlannedMinutes,
    );
    final totalEnded = completed + notCompleted;
    final topFailures = failureCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return {
      'windowDays': 14,
      'recentEndedCount': totalEnded,
      'completedCount': completed,
      'notCompletedCount': notCompleted,
      'knownDurationCount': knownDurationCount,
      'unknownDurationCount': unknownDurationCount,
      'durationSampleStatus': durationSummary.sampleStatus.code,
      if (totalEnded > 0)
        'completionRate': double.parse(
          (completed / totalEnded).toStringAsFixed(2),
        ),
      if (activeFocusDays.isNotEmpty)
        'avgDailyFocusMinutes': (totalFocusMinutes / activeFocusDays.length)
            .round(),
      if (weekdays.isNotEmpty)
        'weekdayAvgFocusMinutes': (weekdayFocusMinutes / weekdays.length)
            .round(),
      if (weekends.isNotEmpty)
        'weekendAvgFocusMinutes': (weekendFocusMinutes / weekends.length)
            .round(),
      if (durationSummary.durationBiasRatio != null)
        'durationBiasRatio': durationSummary.durationBiasRatio,
      if (topFailures.isNotEmpty)
        'topFailureCategories': [
          for (final entry in topFailures.take(3))
            {'category': entry.key, 'count': entry.value},
        ],
    };
  }
}
