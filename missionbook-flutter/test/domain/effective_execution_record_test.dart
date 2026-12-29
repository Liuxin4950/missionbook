import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/mission_evaluation.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/domain/rules/effective_execution_record.dart';
import 'package:timezone/data/latest.dart' as tzdata;

void main() {
  setUpAll(tzdata.initializeTimeZones);

  group('MissionEvaluation', () {
    test('校验通过并保留用户报告，支持四类标准状态', () {
      final evaluation = MissionEvaluation.parseAndValidate(
        '''
{
  "summary": "- **进展** 你已标记完成观看。\\n- **下一步** 独立做一道同类列式题。",
  "evidenceStatus": "self_report_accepted",
  "criteriaChecks": [
    {
      "criterion": "看完讲解",
      "status": "supported",
      "basis": "用户报告已完成观看",
      "refIds": ["report"]
    },
    {
      "criterion": "独立列式",
      "status": "insufficient_evidence",
      "basis": "尚未提交独立作答",
      "missingInfo": "缺少独立列式过程",
      "nextVerification": "安排一道无提示同类题",
      "refIds": ["criteria"]
    },
    {
      "criterion": "边界检查",
      "status": "conflicting_evidence",
      "basis": "自报与材料不一致",
      "refIds": ["report", "ev-1"]
    },
    {
      "criterion": "步骤完整",
      "status": "not_met",
      "basis": "缺少关键推导步骤",
      "refIds": ["ev-1"]
    }
  ],
  "missingInfo": ["是否看过提示"],
  "verificationSuggestion": "下一次直接做一道独立列式题",
  "refIds": ["report", "ev-1"]
}
''',
        allowedRefIds: {'report', 'criteria', 'ev-1'},
        readableEvidenceRefIds: {'ev-1'},
        unreadableRefIds: const {},
        requiresEvidence: false,
      );

      expect(evaluation.evidenceStatus, MissionEvidenceStatus.selfReportAccepted);
      expect(evaluation.userReportPreserved, isTrue);
      expect(evaluation.criteriaChecks.map((c) => c.status), [
        CriterionSupportStatus.supported,
        CriterionSupportStatus.insufficientEvidence,
        CriterionSupportStatus.conflictingEvidence,
        CriterionSupportStatus.notMet,
      ]);
      expect(MissionEvaluation.tryParse(evaluation.toJson())?.summary, evaluation.summary);
    });

    test('拒绝未提供的来源引用、空核对条目与空引用', () {
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"evidence_backed","criteriaChecks":[{"criterion":"c","status":"supported","basis":"b","refIds":["forged-id"]}],"missingInfo":[],"refIds":["forged-id"]}',
          allowedRefIds: {'report'},
          readableEvidenceRefIds: const {},
          unreadableRefIds: const {},
          requiresEvidence: true,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"self_report_accepted","criteriaChecks":[],"missingInfo":[],"refIds":["report"]}',
          allowedRefIds: {'report'},
          readableEvidenceRefIds: const {},
          unreadableRefIds: const {},
          requiresEvidence: false,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"self_report_accepted","criteriaChecks":[{"criterion":"c","status":"supported","basis":"b","refIds":[]}],"missingInfo":[],"refIds":["report"]}',
          allowedRefIds: {'report'},
          readableEvidenceRefIds: const {},
          unreadableRefIds: const {},
          requiresEvidence: false,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('无材料自报与识别失败材料均拒绝 evidence_backed 或 supported 伪造依据', () {
      // 自报任务无材料也绝不能判定为 evidence_backed。
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"evidence_backed","criteriaChecks":[{"criterion":"c","status":"supported","basis":"b","refIds":["report"]}],"missingInfo":[],"refIds":["report"]}',
          allowedRefIds: {'report'},
          readableEvidenceRefIds: const {},
          unreadableRefIds: const {},
          requiresEvidence: false,
        ),
        throwsA(isA<FormatException>()),
      );
      // 部分图片识别失败时，即使另有可读材料，也不能用识别失败的图片证明某条标准 supported。
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"evidence_backed","criteriaChecks":[{"criterion":"c","status":"supported","basis":"b","refIds":["ev-bad"]}],"missingInfo":[],"refIds":["ev-good"]}',
          allowedRefIds: {'report', 'ev-good', 'ev-bad'},
          readableEvidenceRefIds: {'ev-good'},
          unreadableRefIds: {'ev-bad'},
          requiresEvidence: true,
        ),
        throwsA(isA<FormatException>()),
      );
      // 全部识别失败时拒绝 evidence_backed。
      expect(
        () => MissionEvaluation.parseAndValidate(
          '{"summary":"ok","evidenceStatus":"evidence_backed","criteriaChecks":[{"criterion":"c","status":"insufficient_evidence","basis":"b","refIds":["ev-bad"]}],"missingInfo":[],"refIds":["ev-bad"]}',
          allowedRefIds: {'report', 'ev-bad'},
          readableEvidenceRefIds: const {},
          unreadableRefIds: {'ev-bad'},
          requiresEvidence: true,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('EffectiveExecutionRecord 与估时汇总', () {
    MissionDetail makeDetail({
      required String id,
      String? goalId = 'goal-1',
      required String scheduledDate,
      required int plannedMinutes,
      int? focusMinutes,
      int pauseMinutes = 0,
      int extendMinutes = 0,
      bool retrospective = false,
      DateTime? endedAt,
      UserExecutionReport? userReport,
      UserReportedResult report = UserReportedResult.completed,
      bool cancelled = false,
    }) {
      final createdAt = DateTime.utc(2026, 10, 1, 1);
      final endInstant = endedAt ?? DateTime.utc(2026, 10, 20, 4);
      final mission = Mission(
        id: id,
        title: '高数练习-$id',
        createdAt: createdAt,
        updatedAt: createdAt,
        goalId: goalId,
        cancelledAt: cancelled ? createdAt : null,
      );
      final schedule = MissionScheduleRevision(
        id: 'sch-$id',
        missionId: id,
        revisionNumber: 1,
        scheduledDate: scheduledDate,
        timeZone: defaultScheduleTimeZone,
        plannedDurationMinutes: plannedMinutes,
        changedAt: createdAt,
      );
      final plan = ExecutionPlan(
        id: 'plan-$id',
        missionId: id,
        objective: '练习',
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final events = <ExecutionEvent>[];
      if (!cancelled) {
        if (retrospective) {
          events.add(
            ExecutionEvent(
              id: 'ev-$id-end',
              missionId: id,
              sequence: 1,
              type: ExecutionEventType.end,
              occurredAt: endInstant,
              scheduleRevisionId: schedule.id,
              reason: '补记完成',
              userReportedResult: report,
              isRetrospective: true,
            ),
          );
        } else {
          final totalMinutes = (focusMinutes ?? plannedMinutes) + pauseMinutes;
          final startInstant = endInstant.subtract(
            Duration(minutes: totalMinutes),
          );
          var seq = 1;
          events.add(
            ExecutionEvent(
              id: 'ev-$id-start',
              missionId: id,
              sequence: seq++,
              type: ExecutionEventType.start,
              occurredAt: startInstant,
              scheduleRevisionId: schedule.id,
            ),
          );
          if (extendMinutes > 0) {
            events.add(
              ExecutionEvent(
                id: 'ev-$id-ext',
                missionId: id,
                sequence: seq++,
                type: ExecutionEventType.extend,
                occurredAt: startInstant.add(const Duration(minutes: 5)),
                grantedDurationMinutes: extendMinutes,
              ),
            );
          }
          if (pauseMinutes > 0) {
            events.add(
              ExecutionEvent(
                id: 'ev-$id-pause',
                missionId: id,
                sequence: seq++,
                type: ExecutionEventType.pause,
                occurredAt: startInstant.add(const Duration(minutes: 10)),
              ),
            );
            events.add(
              ExecutionEvent(
                id: 'ev-$id-resume',
                missionId: id,
                sequence: seq++,
                type: ExecutionEventType.resume,
                occurredAt: startInstant.add(
                  Duration(minutes: 10 + pauseMinutes),
                ),
              ),
            );
          }
          events.add(
            ExecutionEvent(
              id: 'ev-$id-end',
              missionId: id,
              sequence: seq++,
              type: ExecutionEventType.end,
              occurredAt: endInstant,
              userReportedResult: report,
            ),
          );
        }
      }
      return MissionDetail(
        mission: mission,
        schedule: schedule,
        executionPlan: plan,
        events: events,
        failures: !cancelled && report == UserReportedResult.notCompleted
            ? [
                FailureRecord(
                  id: userMarkedFailureId('ev-$id-end'),
                  missionId: id,
                  trigger: userMarkedNotCompletedTrigger,
                  occurredAt: endInstant,
                  createdAt: endInstant,
                ),
              ]
            : const [],
        userReports: userReport == null ? const [] : [userReport],
      );
    }

    test('三次 30m 实耗 45/50/55m 得 empirical 估时，未知耗时不按 0 计', () {
      final now = DateTime.utc(2026, 10, 29, 8);
      final m1 = makeDetail(
        id: 'm1',
        scheduledDate: '2026-10-20',
        plannedMinutes: 30,
        focusMinutes: 45,
        extendMinutes: 15,
        endedAt: DateTime.utc(2026, 10, 20, 6),
      );
      final m2 = makeDetail(
        id: 'm2',
        scheduledDate: '2026-10-22',
        plannedMinutes: 30,
        focusMinutes: 50,
        pauseMinutes: 10,
        extendMinutes: 20,
        endedAt: DateTime.utc(2026, 10, 22, 6),
      );
      final m3 = makeDetail(
        id: 'm3',
        scheduledDate: '2026-10-24',
        plannedMinutes: 30,
        focusMinutes: 55,
        extendMinutes: 25,
        endedAt: DateTime.utc(2026, 10, 24, 6),
      );
      final retro = makeDetail(
        id: 'm-retro',
        scheduledDate: '2026-10-05',
        plannedMinutes: 30,
        retrospective: true,
        endedAt: DateTime.utc(2026, 10, 28, 6),
      );
      final cancelled = makeDetail(
        id: 'm-cancel',
        scheduledDate: '2026-10-25',
        plannedMinutes: 30,
        cancelled: true,
      );

      final records = effectiveExecutionRecordsOf(
        [m1, m1, m2, m3, retro, cancelled],
        now: now,
      );
      expect(records, hasLength(4));

      final retroRecord = records.firstWhere((r) => r.missionId == 'm-retro');
      expect(retroRecord.effectiveFocusMinutes, isNull);
      expect(retroRecord.durationSource, ExecutionDurationSource.unknown);
      expect(retroRecord.effectiveOccurrenceDate, '2026-10-05');

      final summary = summarizeDurationSamples(
        records,
        goalId: 'goal-1',
        targetPlannedMinutes: 30,
      );
      expect(summary.sampleStatus, DurationSampleStatus.empirical);
      expect(summary.sampleCount, 3);
      expect(summary.unknownDurationCount, 1);
      expect(summary.matchedSimilarWorkload, isTrue);
      expect(summary.avgEffectiveFocusMinutes, 50);
      expect(summary.medianEffectiveFocusMinutes, 50);
      expect(summary.durationBiasRatio, 1.67);

      final lowConfidence = summarizeDurationSamples(
        [effectiveExecutionRecordOf(m1, now: now)!],
        goalId: 'goal-1',
      );
      expect(
        lowConfidence.sampleStatus,
        DurationSampleStatus.lowConfidenceEstimate,
      );
    });

    test('用户更正时间优先于应用计时并保留发生日期', () {
      final now = DateTime.utc(2026, 10, 29, 8);
      final corrected = makeDetail(
        id: 'm-corr',
        scheduledDate: '2026-10-20',
        plannedMinutes: 30,
        focusMinutes: 10,
        endedAt: DateTime.utc(2026, 10, 28, 6),
        userReport: UserExecutionReport(
          id: 'ur-1',
          missionId: 'm-corr',
          occurrenceDate: '2026-10-18',
          timeZoneId: defaultScheduleTimeZone,
          basis: '实际做了 40 分钟',
          actualStart: DateTime.utc(2026, 10, 18, 1),
          actualEnd: DateTime.utc(2026, 10, 18, 1, 40),
        ),
      );
      final record = effectiveExecutionRecordOf(corrected, now: now)!;
      expect(record.durationSource, ExecutionDurationSource.userCorrectedTime);
      expect(record.effectiveFocusMinutes, 40);
      expect(record.effectiveOccurrenceDate, '2026-10-18');
      expect(record.hasUserTimeCorrection, isTrue);
    });
  });
}
