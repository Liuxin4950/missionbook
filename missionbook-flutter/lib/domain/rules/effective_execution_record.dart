import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';

/// 有效专注时长的来源；无计时且无用户时段声明时固定为 [unknown]，绝不按 0 计算。
enum ExecutionDurationSource {
  timed('timed'),
  userCorrectedTime('user_corrected_time'),
  unknown('unknown');

  const ExecutionDurationSource(this.code);
  final String code;
}

/// 估时样本充分度。
enum DurationSampleStatus {
  noSamples('no_samples'),
  lowConfidenceEstimate('low_confidence_estimate'),
  empirical('empirical');

  const DurationSampleStatus(this.code);
  final String code;
}

/// 供复盘、用户画像与主动规划共用的单次已结束任务有效执行记录。
final class EffectiveExecutionRecord {
  const EffectiveExecutionRecord({
    required this.missionId,
    required this.title,
    required this.goalId,
    required this.goalNodeId,
    required this.phase,
    required this.plannedMinutes,
    required this.effectiveFocusMinutes,
    required this.pausedMinutes,
    required this.pauseCount,
    required this.extensionMinutes,
    required this.durationSource,
    required this.effectiveOccurrenceDate,
    required this.actualOccurredAt,
    required this.endedAt,
    required this.isRetrospective,
    required this.hasUserTimeCorrection,
    required this.hasEvidenceCorrection,
    required this.report,
    required this.reportReason,
  });

  final String missionId;
  final String title;
  final String? goalId;
  final String? goalNodeId;
  final MissionPhase phase;
  final int plannedMinutes;
  final int? effectiveFocusMinutes;
  final int? pausedMinutes;
  final int pauseCount;
  final int extensionMinutes;
  final ExecutionDurationSource durationSource;
  final String effectiveOccurrenceDate;
  final DateTime? actualOccurredAt;
  final DateTime endedAt;
  final bool isRetrospective;
  final bool hasUserTimeCorrection;
  final bool hasEvidenceCorrection;
  final UserReportedResult? report;
  final String? reportReason;

  bool get hasKnownDuration => effectiveFocusMinutes != null;

  int? get durationDeltaMinutes => effectiveFocusMinutes == null
      ? null
      : effectiveFocusMinutes! - plannedMinutes;

  double? get durationBiasRatio =>
      (effectiveFocusMinutes != null &&
          effectiveFocusMinutes! > 0 &&
          plannedMinutes > 0)
      ? effectiveFocusMinutes! / plannedMinutes
      : null;

  Map<String, Object?> toSampleJson() => {
    'missionId': missionId,
    'title': title,
    'plannedMinutes': plannedMinutes,
    'effectiveFocusMinutes': effectiveFocusMinutes,
    'pausedMinutes': pausedMinutes,
    'extensionMinutes': extensionMinutes,
    'durationSource': durationSource.code,
    'effectiveOccurrenceDate': effectiveOccurrenceDate,
    'isRetrospective': isRetrospective,
    'hasUserTimeCorrection': hasUserTimeCorrection,
  };
}

/// 从完整 [MissionDetail] 派生有效执行记录；已取消或未结束的任务返回 null。
EffectiveExecutionRecord? effectiveExecutionRecordOf(
  MissionDetail detail, {
  required DateTime now,
}) {
  if (detail.phase == MissionPhase.cancelled) return null;
  final endEvent = detail.endEvent;
  if (endEvent == null) return null;

  final effectiveOccurrenceDate = detail.effectiveOccurrenceDate;
  if (effectiveOccurrenceDate == null) return null;

  final userReport = detail.effectiveUserReport;
  final stopEvent = detail.events
      .where((event) => event.type == ExecutionEventType.stop)
      .firstOrNull;
  final stopOrEndInstant = stopEvent?.occurredAt ?? endEvent.occurredAt;

  final DateTime? actualOccurredAt;
  if (userReport?.actualEnd case final reportedEnd?) {
    actualOccurredAt = reportedEnd;
  } else if (userReport?.actualStart case final reportedStart?) {
    actualOccurredAt = reportedStart;
  } else if (endEvent.isRetrospective) {
    actualOccurredAt = null;
  } else {
    actualOccurredAt = stopOrEndInstant;
  }

  final times = detail.hasStarted ? detail.timesAt(now) : null;
  final int? effectiveFocusMinutes;
  final int? pausedMinutes;
  final ExecutionDurationSource durationSource;
  if (userReport?.duration case final reportedDuration?) {
    effectiveFocusMinutes = reportedDuration.inMinutes;
    pausedMinutes = times?.paused.inMinutes;
    durationSource = ExecutionDurationSource.userCorrectedTime;
  } else if (times != null) {
    effectiveFocusMinutes = times.focus.inMinutes;
    pausedMinutes = times.paused.inMinutes;
    durationSource = ExecutionDurationSource.timed;
  } else {
    effectiveFocusMinutes = null;
    pausedMinutes = null;
    durationSource = ExecutionDurationSource.unknown;
  }

  final hasEvidenceCorrection = detail.evidence.any(
    (item) => item.supersedesEvidenceId != null,
  );

  return EffectiveExecutionRecord(
    missionId: detail.mission.id,
    title: detail.mission.title,
    goalId: detail.mission.goalId,
    goalNodeId: detail.mission.goalNodeId,
    phase: detail.phase,
    plannedMinutes: detail.schedule.plannedDurationMinutes,
    effectiveFocusMinutes: effectiveFocusMinutes,
    pausedMinutes: pausedMinutes,
    pauseCount: times?.pauseCount ?? 0,
    extensionMinutes: times?.extensionMinutes ?? 0,
    durationSource: durationSource,
    effectiveOccurrenceDate: effectiveOccurrenceDate,
    actualOccurredAt: actualOccurredAt,
    endedAt: endEvent.occurredAt,
    isRetrospective: endEvent.isRetrospective,
    hasUserTimeCorrection: userReport != null,
    hasEvidenceCorrection: hasEvidenceCorrection,
    report: endEvent.userReportedResult,
    reportReason: endEvent.reason,
  );
}

/// 批量派生有效执行记录：按任务编号去重，排除已取消与未结束任务。
List<EffectiveExecutionRecord> effectiveExecutionRecordsOf(
  Iterable<MissionDetail> details, {
  required DateTime now,
}) {
  final seen = <String>{};
  final result = <EffectiveExecutionRecord>[];
  for (final detail in details) {
    if (!seen.add(detail.mission.id)) continue;
    final record = effectiveExecutionRecordOf(detail, now: now);
    if (record != null) result.add(record);
  }
  return result;
}

/// 估时汇总：优先同目标、相近工作量的已完成且耗时已知样本，绝不把未知耗时当作 0。
final class DurationEstimateSummary {
  const DurationEstimateSummary({
    required this.sampleStatus,
    required this.sampleCount,
    required this.unknownDurationCount,
    required this.matchedSimilarWorkload,
    required this.avgPlannedMinutes,
    required this.avgEffectiveFocusMinutes,
    required this.medianEffectiveFocusMinutes,
    required this.durationBiasRatio,
    required this.recentSamples,
  });

  final DurationSampleStatus sampleStatus;
  final int sampleCount;
  final int unknownDurationCount;
  final bool matchedSimilarWorkload;
  final int? avgPlannedMinutes;
  final int? avgEffectiveFocusMinutes;
  final int? medianEffectiveFocusMinutes;
  final double? durationBiasRatio;
  final List<EffectiveExecutionRecord> recentSamples;

  Map<String, Object?> toJson() => {
    'sampleStatus': sampleStatus.code,
    'sampleCount': sampleCount,
    'unknownDurationCount': unknownDurationCount,
    'matchedSimilarWorkload': matchedSimilarWorkload,
    if (avgPlannedMinutes != null) 'avgPlannedMinutes': avgPlannedMinutes,
    if (avgEffectiveFocusMinutes != null)
      'avgEffectiveFocusMinutes': avgEffectiveFocusMinutes,
    if (medianEffectiveFocusMinutes != null)
      'medianEffectiveFocusMinutes': medianEffectiveFocusMinutes,
    if (durationBiasRatio != null) 'durationBiasRatio': durationBiasRatio,
    'recentSamples': [for (final item in recentSamples) item.toSampleJson()],
  };
}

DurationEstimateSummary summarizeDurationSamples(
  List<EffectiveExecutionRecord> records, {
  String? goalId,
  int? targetPlannedMinutes,
  int maxSamples = 8,
}) {
  final scoped = [
    for (final record in records)
      if (goalId == null || record.goalId == goalId) record,
  ];
  final unknownDurationCount = scoped
      .where((record) => !record.hasKnownDuration)
      .length;
  final knownCompleted = scoped
      .where(
        (record) =>
            record.report == UserReportedResult.completed &&
            record.effectiveFocusMinutes != null &&
            record.effectiveFocusMinutes! > 0 &&
            record.plannedMinutes > 0,
      )
      .toList()
    ..sort((a, b) {
      final byDate = b.effectiveOccurrenceDate.compareTo(
        a.effectiveOccurrenceDate,
      );
      if (byDate != 0) return byDate;
      return b.endedAt.compareTo(a.endedAt);
    });

  var chosen = knownCompleted;
  var matchedSimilarWorkload = false;
  if (targetPlannedMinutes != null && targetPlannedMinutes > 0) {
    final lower = targetPlannedMinutes * 0.5;
    final upper = targetPlannedMinutes * 2.0;
    final similar = [
      for (final record in knownCompleted)
        if (record.plannedMinutes >= lower && record.plannedMinutes <= upper)
          record,
    ];
    if (similar.isNotEmpty) {
      chosen = similar;
      matchedSimilarWorkload = true;
    }
  }

  final sampleLimit = maxSamples < 1 ? 1 : maxSamples;
  final recent = chosen.take(sampleLimit).toList();
  final count = chosen.length;
  final status = count == 0
      ? DurationSampleStatus.noSamples
      : count < 3
      ? DurationSampleStatus.lowConfidenceEstimate
      : DurationSampleStatus.empirical;

  if (count == 0) {
    return DurationEstimateSummary(
      sampleStatus: status,
      sampleCount: 0,
      unknownDurationCount: unknownDurationCount,
      matchedSimilarWorkload: matchedSimilarWorkload,
      avgPlannedMinutes: null,
      avgEffectiveFocusMinutes: null,
      medianEffectiveFocusMinutes: null,
      durationBiasRatio: null,
      recentSamples: const [],
    );
  }

  final totalPlanned = chosen.fold<int>(
    0,
    (sum, item) => sum + item.plannedMinutes,
  );
  final totalFocus = chosen.fold<int>(
    0,
    (sum, item) => sum + item.effectiveFocusMinutes!,
  );
  final sortedFocus = [for (final item in chosen) item.effectiveFocusMinutes!]
    ..sort();
  final mid = sortedFocus.length ~/ 2;
  final median = sortedFocus.length.isOdd
      ? sortedFocus[mid]
      : ((sortedFocus[mid - 1] + sortedFocus[mid]) / 2).round();

  return DurationEstimateSummary(
    sampleStatus: status,
    sampleCount: count,
    unknownDurationCount: unknownDurationCount,
    matchedSimilarWorkload: matchedSimilarWorkload,
    avgPlannedMinutes: (totalPlanned / count).round(),
    avgEffectiveFocusMinutes: (totalFocus / count).round(),
    medianEffectiveFocusMinutes: median,
    durationBiasRatio: double.parse((totalFocus / totalPlanned).toStringAsFixed(2)),
    recentSamples: List.unmodifiable(recent),
  );
}

/// 当同目标样本跨度超过 2 倍计划时长（例如 15 分钟小练习与 120 分钟模考并存）时，
/// 按自然工作量分档返回估时汇总，避免跨量级混算。
Map<String, DurationEstimateSummary> summarizeDurationByWorkload(
  List<EffectiveExecutionRecord> records, {
  String? goalId,
  int maxSamples = 6,
}) {
  final scoped = [
    for (final record in records)
      if ((goalId == null || record.goalId == goalId) &&
          record.report == UserReportedResult.completed &&
          record.effectiveFocusMinutes != null &&
          record.effectiveFocusMinutes! > 0 &&
          record.plannedMinutes > 0)
        record,
  ];
  if (scoped.length < 2) return const {};
  var minPlanned = scoped.first.plannedMinutes;
  var maxPlanned = scoped.first.plannedMinutes;
  for (final record in scoped.skip(1)) {
    if (record.plannedMinutes < minPlanned) minPlanned = record.plannedMinutes;
    if (record.plannedMinutes > maxPlanned) maxPlanned = record.plannedMinutes;
  }
  if (maxPlanned <= minPlanned * 2) return const {};
  final bands = <String, List<EffectiveExecutionRecord>>{
    'short_le_25m': [
      for (final r in scoped)
        if (r.plannedMinutes <= 25) r,
    ],
    'medium_26_to_60m': [
      for (final r in scoped)
        if (r.plannedMinutes > 25 && r.plannedMinutes <= 60) r,
    ],
    'long_gt_60m': [
      for (final r in scoped)
        if (r.plannedMinutes > 60) r,
    ],
  };
  return {
    for (final entry in bands.entries)
      if (entry.value.isNotEmpty)
        entry.key: summarizeDurationSamples(
          entry.value,
          goalId: goalId,
          maxSamples: maxSamples,
        ),
  };
}
