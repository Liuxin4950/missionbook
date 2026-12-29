import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/assistant/user_planning_profile.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/mission_evaluation.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../support/service_fixtures.dart';

void main() {
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late RecordService records;
  late DriftAnalysisStore analysisStore;
  late DriftProactiveInboxStore inboxStore;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 10, 29, 4);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    records = RecordService(
      DriftRecordRepository(db, clock: () => now),
      missions,
    );
    analysisStore = DriftAnalysisStore(db, clock: () => now);
    inboxStore = DriftProactiveInboxStore(db);
  });

  tearDown(() async {
    await inboxStore.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<String> createGoal(String title) async {
    final goal = goals.prepareCreation(title: title, why: '能独立列式解题');
    await goals.create(goal);
    return goal.id;
  }

  Future<MissionDetail> createAndEndMission({
    required String title,
    String? goalId,
    String scheduledDate = '2026-10-29',
    int plannedMinutes = 30,
    int focusMinutes = 30,
    int extendMinutes = 0,
    VerificationPolicy policy = VerificationPolicy.selfReport,
    String? criteria,
    bool retrospective = false,
  }) async {
    final creation = missions.prepareCreation(
      title: title,
      scheduledDate: scheduledDate,
      timeZone: defaultScheduleTimeZone,
      plannedDurationMinutes: plannedMinutes,
      verificationPolicy: policy,
      verificationCriteria: criteria,
      evidenceDeadlineAt: policy == VerificationPolicy.requiredEvidence
          ? now.add(const Duration(hours: 2))
          : null,
      ownership: goalId == null
          ? const MissionOwnership()
          : MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(creation);
    var detail = (await missions.findDetail(missionId: creation.mission.id))!;
    if (retrospective) {
      await missions.execute(
        ExecutionCommand(
          id: 'retro-${detail.mission.id}',
          missionId: detail.mission.id,
          expectedSequence: 0,
          type: ExecutionEventType.end,
          scheduleRevisionId: detail.schedule.id,
          userReportedResult: UserReportedResult.completed,
          reason: '离线补记完成',
          isRetrospective: true,
        ),
      );
    } else {
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      now = now.add(Duration(minutes: focusMinutes));
      if (extendMinutes > 0) {
        detail = (await missions.findDetail(missionId: creation.mission.id))!;
        await missions.execute(
          missions.prepareExecution(
            detail: detail,
            type: ExecutionEventType.extend,
            minutes: extendMinutes,
          ),
        );
      }
      detail = (await missions.findDetail(missionId: creation.mission.id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
    }
    return (await missions.findDetail(missionId: creation.mission.id))!;
  }

  test('看课自报任务离线保存不阻断，验收区分已完成与未验证能力并给出不同下一步', () async {
    final goalId = await createGoal('独立解题');
    final watch = await createAndEndMission(
      title: '观看导数讲解',
      goalId: goalId,
      policy: VerificationPolicy.selfReport,
      criteria: '看完讲解视频',
    );
    expect(watch.phase, MissionPhase.closed);

    final offline = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        throw StateError('offline');
      },
    );
    await offline.drain();
    await offline.dispose();
    // 报告仍然保留为已完成，模型失败不改写用户报告。
    expect((await missions.findDetail(missionId: watch.mission.id))!.endReportedCompleted, isTrue);

    await analysisStore.retry(AnalysisScope.mission, watch.mission.id);
    final analysis = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => jsonEncode({
        'summary': '- **进展** 你已标记完成观看讲解。\n- **下一步** 独立做一道同类列式题。',
        'evidenceStatus': 'self_report_accepted',
        'criteriaChecks': [
          {
            'criterion': '看完讲解视频',
            'status': 'supported',
            'basis': '用户自报已完成观看',
            'refIds': ['report'],
          },
          {
            'criterion': '能独立列式',
            'status': 'insufficient_evidence',
            'basis': '观看讲解无法证明独立解题能力',
            'missingInfo': '缺少独立作答',
            'nextVerification': '安排一道无提示同类题',
            'refIds': ['criteria'],
          },
        ],
        'missingInfo': ['独立列式能力尚未验证'],
        'verificationSuggestion': '安排一道无提示同类题验证独立列式',
        'refIds': ['report', 'criteria'],
      }),
    );
    await analysis.drain();
    await analysis.dispose();

    final saved = await records.reader.analysis(AnalysisScope.mission, watch.mission.id);
    expect(saved['state'], 'ready');
    final eval = MissionEvaluation.tryParse(saved['structured'])!;
    expect(eval.evidenceStatus, MissionEvidenceStatus.selfReportAccepted);
    expect(eval.missingInfo, contains('独立列式能力尚未验证'));

    final prompts = <String>[];
    final planner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async {
        prompts.add(prompt);
        return jsonEncode({
          'decision': 'direct_plan',
          'question': '观看已完成，下一步安排一道无提示的独立列式题来验证。',
          'quickReplies': [],
          'draftPlan': {
            'title': '验证独立列式',
            'items': [
              {
                'itemId': 'p1',
                'kind': 'CREATE',
                'title': '独立列式练习',
                'scheduledDate': '2026-10-30',
                'plannedMinutes': 30,
              },
            ],
          },
        });
      },
      clock: () => now,
    );
    final items = await inboxStore.list(statuses: {ProactiveInboxStatus.pending});
    expect(items, hasLength(1));
    final result = await planner.generate(items.single);
    expect(prompts.single, contains('独立列式能力尚未验证'));
    expect(result.decision, ProactiveDecision.directPlan);
    expect(result.draftPlanJson, contains('独立列式练习'));
  });

  test('同目标下 evidencePending 先等待材料；独立作答与看提示产生不同下一步', () async {
    final goalId = await createGoal('独立解微积分题');
    final independent = await createAndEndMission(
      title: '练习A（独立）',
      goalId: goalId,
      policy: VerificationPolicy.requiredEvidence,
      criteria: '提交解题过程并说明是否看提示',
    );
    expect(independent.phase, MissionPhase.evidencePending);

    var missionCalls = 0;
    final waiting = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        if (json) missionCalls++;
        return json ? '{}' : '目标阶段摘要';
      },
    );
    await waiting.drain();
    await waiting.dispose();
    expect(missionCalls, 0, reason: '等待材料阶段不得过早触发任务级自动验收');
    final pendingMissionJob = await db
        .customSelect(
          "SELECT status FROM analysis_jobs WHERE scope='mission' AND target_id=?",
          variables: [Variable.withString(independent.mission.id)],
        )
        .getSingle();
    expect(pendingMissionJob.read<String>('status'), 'pending');

    await records.save(
      const RecordDraft(
        id: 'ev-ind',
        type: ContentType.text,
        source: ContentSource.user,
        content: '独立完成完整推导，未看提示',
      ),
      missionId: independent.mission.id,
    );
    final evIndId = (await missions.findDetail(missionId: independent.mission.id))!
        .effectiveEvidence
        .single
        .id;

    final analysisA = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        if (!json) return '目标摘要';
        return jsonEncode({
          'summary': '已提交独立推导过程，可升级至变式题。',
          'evidenceStatus': 'evidence_backed',
          'criteriaChecks': [
            {
              'criterion': '独立解题',
              'status': 'supported',
              'basis': '材料写明独立完成且推导完整',
              'refIds': [evIndId],
            },
          ],
          'missingInfo': [],
          'verificationSuggestion': '尝试一道变式题',
          'refIds': [evIndId],
        });
      },
    );
    await analysisA.drain();
    await analysisA.dispose();

    final inboxA = (await inboxStore.list(statuses: {ProactiveInboxStatus.pending})).single;
    final plannerA = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async => prompt.contains('变式题')
          ? jsonEncode({
              'decision': 'direct_plan',
              'question': '你已独立完成本题，下一步安排一道变式题。',
              'quickReplies': [],
              'draftPlan': {
                'title': '进阶变式',
                'items': [
                  {
                    'itemId': 'v1',
                    'kind': 'CREATE',
                    'title': '微积分变式题',
                    'scheduledDate': '2026-10-30',
                    'plannedMinutes': 30,
                  },
                ],
              },
            })
          : jsonEncode({'decision': 'none', 'question': '', 'quickReplies': []}),
      clock: () => now,
    );
    final resultA = await plannerA.generate(inboxA);
    expect(resultA.draftPlanJson, contains('微积分变式题'));

    // 同一目标下的第二次练习：看了提示 -> 产生不同的下一步建议。
    final hinted = await createAndEndMission(
      title: '练习B（独立性未知）',
      goalId: goalId,
      policy: VerificationPolicy.requiredEvidence,
      criteria: '提交解题过程并说明是否看提示',
    );
    await records.save(
      const RecordDraft(
        id: 'ev-hint',
        type: ContentType.text,
        source: ContentSource.user,
        content: '有完整步骤，但未注明是否看过提示',
      ),
      missionId: hinted.mission.id,
    );
    final evHintId = (await missions.findDetail(missionId: hinted.mission.id))!
        .effectiveEvidence
        .single
        .id;

    final analysisB = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        if (!json) return '目标摘要';
        return jsonEncode({
          'summary': '已提交完整过程，但未说明是否看过提示。',
          'evidenceStatus': 'insufficient_evidence',
          'criteriaChecks': [
            {
              'criterion': '独立解题',
              'status': 'insufficient_evidence',
              'basis': '材料未注明独立程度',
              'missingInfo': '是否看过提示',
              'nextVerification': '先问清楚独立程度',
              'refIds': [evHintId],
            },
          ],
          'missingInfo': ['是否看过提示'],
          'verificationSuggestion': '询问这道题是独立完成还是看了提示',
          'refIds': [evHintId],
        });
      },
    );
    await analysisB.drain();
    await analysisB.dispose();

    final pendingAfterB = await inboxStore.list(statuses: {ProactiveInboxStatus.pending});
    final inboxB = pendingAfterB.firstWhere((item) => item.missionId == hinted.mission.id);
    final plannerB = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async => prompt.contains('是否看过提示')
          ? jsonEncode({
              'decision': 'micro_question',
              'question': '这道题是怎样做出来的？',
              'quickReplies': ['独立完成', '看了提示', '补充情况'],
            })
          : jsonEncode({'decision': 'none', 'question': '', 'quickReplies': []}),
      clock: () => now,
    );
    final resultB = await plannerB.generate(inboxB);
    expect(resultB.decision, ProactiveDecision.microQuestion);
    expect(resultB.question, '这道题是怎样做出来的？');
    expect(resultB.quickReplies, ['独立完成', '看了提示', '补充情况']);
  });

  test('图片识别失败不阻塞完成报告，并拒绝伪造 evidence_backed', () async {
    final mission = await createAndEndMission(
      title: '拍照提交笔记',
      policy: VerificationPolicy.requiredEvidence,
      criteria: '提交清晰照片',
    );
    await DriftRecordRepository(db, clock: () => now).saveRecord(
      const RecordDraft(
        id: 'img-ev',
        type: ContentType.image,
        source: ContentSource.camera,
        attachmentStorageKey: 'attachments/test/blur.png',
        attachmentFileName: 'blur.png',
        attachmentMimeType: 'image/png',
      ),
      missionId: mission.mission.id,
    );
    final evId = (await missions.findDetail(missionId: mission.mission.id))!
        .effectiveEvidence
        .single
        .id;

    final prompts = <String>[];
    final analysis = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        if (imageKey != null) {
          throw const FormatException('无法解析图片内容');
        }
        prompts.add(prompt);
        return jsonEncode({
          'summary': '照片识别失败，无法据此核实完成情况。',
          'evidenceStatus': 'unreadable_evidence',
          'criteriaChecks': [
            {
              'criterion': '提交清晰照片',
              'status': 'insufficient_evidence',
              'basis': '图片识别失败，无法判断内容',
              'refIds': [evId],
            },
          ],
          'missingInfo': ['无法识别照片内容，请重拍或补充文字说明'],
          'refIds': [evId],
        });
      },
    );
    await analysis.drain();
    await analysis.dispose();

    expect(prompts.single, contains('imageObservationFailed'));
    final saved = await records.reader.analysis(AnalysisScope.mission, mission.mission.id);
    expect(saved['state'], 'ready');
    expect(
      MissionEvaluation.tryParse(saved['structured'])!.evidenceStatus,
      MissionEvidenceStatus.unreadableEvidence,
    );
    expect(
      (await missions.findDetail(missionId: mission.mission.id))!.endReportedCompleted,
      isTrue,
    );
  });

  test('用户更正材料后，迟到的旧验收与旧主动规划响应均被丢弃', () async {
    final mission = await createAndEndMission(
      title: '更正材料测试',
      policy: VerificationPolicy.requiredEvidence,
      criteria: '提交练习记录',
    );
    await records.save(
      const RecordDraft(
        id: 'ev-v1',
        type: ContentType.text,
        source: ContentSource.user,
        content: '初稿',
      ),
      missionId: mission.mission.id,
    );
    final originalEv = (await missions.findDetail(missionId: mission.mission.id))!
        .effectiveEvidence
        .single;

    final gate = Completer<String>();
    final started = Completer<void>();
    final analysisV1 = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) {
        if (!started.isCompleted) {
          started.complete();
          return gate.future;
        }
        return Future.value('目标摘要');
      },
    );
    final draining = analysisV1.drain();
    await started.future;

    // 更正材料 -> source_version 递增。
    await missions.correctEvidence(
      EvidenceCorrection(
        missionId: mission.mission.id,
        item: EvidenceDraft(
          id: 'ev-v2',
          type: ContentType.text,
          source: ContentSource.user,
          content: '更正后的完整过程',
          supersedesEvidenceId: originalEv.id,
        ),
      ),
    );
    gate.complete(jsonEncode({
      'summary': '旧版评价',
      'evidenceStatus': 'evidence_backed',
      'criteriaChecks': [
        {
          'criterion': '提交练习记录',
          'status': 'supported',
          'basis': '初稿材料',
          'refIds': [originalEv.id],
        },
      ],
      'missingInfo': [],
      'refIds': [originalEv.id],
    }));
    final disposingV1 = analysisV1.dispose();
    await draining;
    await disposingV1;

    // 旧响应不得落库。
    final afterStale = await records.reader.analysis(
      AnalysisScope.mission,
      mission.mission.id,
    );
    expect(afterStale['content'], isNull);

    // 重新验收新版材料 -> 成功落库并生成待办。
    final evV2 = (await missions.findDetail(missionId: mission.mission.id))!
        .effectiveEvidence
        .single;
    final analysisV2 = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => jsonEncode({
        'summary': '新版评价',
        'evidenceStatus': 'evidence_backed',
        'criteriaChecks': [
          {
            'criterion': '提交练习记录',
            'status': 'supported',
            'basis': '更正后的完整过程',
            'refIds': [evV2.id],
          },
        ],
        'missingInfo': [],
        'refIds': [evV2.id],
      }),
    );
    await analysisV2.drain();
    await analysisV2.dispose();
    expect(
      (await records.reader.analysis(AnalysisScope.mission, mission.mission.id))['content'],
      '新版评价',
    );

    // 模拟主动规划生成期间再次更正材料 -> 迟到的主动建议被丢弃且待办过期。
    final plannerGate = Completer<String>();
    final plannerStarted = Completer<void>();
    final orchestrator = ProactiveOrchestrator(
      store: inboxStore,
      missions: missions,
      goals: goals,
      planner: ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) {
          plannerStarted.complete();
          return plannerGate.future;
        },
        clock: () => now,
      ),
      mainBusy: () => false,
      clock: () => now,
    );
    await orchestrator.start();
    await plannerStarted.future;

    await missions.correctEvidence(
      EvidenceCorrection(
        missionId: mission.mission.id,
        item: EvidenceDraft(
          id: 'ev-v3',
          type: ContentType.text,
          source: ContentSource.user,
          content: '再次更正',
          supersedesEvidenceId: evV2.id,
        ),
      ),
    );
    plannerGate.complete(jsonEncode({
      'question': '过时的建议',
      'quickReplies': ['继续'],
    }));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await orchestrator.dispose();

    final allItems = await inboxStore.list();
    expect(allItems, isNotEmpty);
    expect(allItems.first.status, ProactiveInboxStatus.expired);
    expect(allItems.first.question, isNull);
  });

  test('发布评价后模拟进程退出，重启后只处理一次', () async {
    final dir = await Directory.systemTemp.createTemp('mb-phase1-restart-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/phase1.sqlite');

    // 进程 1：发布评价但不触发 onPublished（模拟提交后立即退出）。
    final db1 = AppDatabase(executor: NativeDatabase(file));
    final m1 = MissionService(DriftMissionRepository(db1, clock: () => now), clock: () => now);
    final g1 = goalServiceForTest(DriftGoalRepository(db1));
    final goal = g1.prepareCreation(title: '重启验证目标');
    await g1.create(goal);
    final c = m1.prepareCreation(
      title: '已完成的任务',
      scheduledDate: '2026-10-29',
      timeZone: defaultScheduleTimeZone,
      plannedDurationMinutes: 30,
      ownership: MissionOwnership(goalId: goal.id),
    );
    await m1.createPrepared(c);
    var d = (await m1.findDetail(missionId: c.mission.id))!;
    await m1.execute(m1.prepareExecution(detail: d, type: ExecutionEventType.start));
    d = (await m1.findDetail(missionId: c.mission.id))!;
    await m1.execute(
      m1.prepareExecution(
        detail: d,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );
    final a1 = AnalysisService(
      store: DriftAnalysisStore(db1, clock: () => now),
      mainBusy: () => false,
      onPublished: null, // 模拟提交后进程直接退出
      model: (prompt, {imageKey, mime, json = false}) async => jsonEncode({
        'summary': '已发布评价',
        'evidenceStatus': 'self_report_accepted',
        'criteriaChecks': [
          {
            'criterion': '完成任务',
            'status': 'supported',
            'basis': '用户自报已完成',
            'refIds': ['report'],
          },
        ],
        'missingInfo': [],
        'refIds': ['report'],
      }),
    );
    await a1.drain();
    await a1.dispose();
    await g1.dispose();
    await m1.dispose();
    await db1.close();

    // 进程 2：重启后主动编排消费 1 次并置为 ready。
    var calls2 = 0;
    final db2 = AppDatabase(executor: NativeDatabase(file));
    final m2 = MissionService(DriftMissionRepository(db2, clock: () => now), clock: () => now);
    final g2 = goalServiceForTest(DriftGoalRepository(db2));
    final i2 = DriftProactiveInboxStore(db2);
    final o2 = ProactiveOrchestrator(
      store: i2,
      missions: m2,
      goals: g2,
      planner: ProactivePlanner(
        missions: m2,
        goals: g2,
        unifiedReader: DriftUnifiedReader(db2),
        model: (prompt, {bool json = false}) async {
          calls2++;
          return jsonEncode({
            'decision': 'micro_question',
            'question': '继续下一题吗？',
            'quickReplies': ['继续', '稍后'],
          });
        },
        clock: () => now,
      ),
      mainBusy: () => false,
      clock: () => now,
    );
    try {
      await o2.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await o2.dispose();
      expect(calls2, 1);
      expect((await i2.list()).single.status, ProactiveInboxStatus.ready);
    } finally {
      await o2.dispose();
      await i2.close();
      await g2.dispose();
      await m2.dispose();
      await db2.close();
    }

    // 进程 3：再次重启不得重复处理。
    var calls3 = 0;
    final db3 = AppDatabase(executor: NativeDatabase(file));
    final m3 = MissionService(DriftMissionRepository(db3, clock: () => now), clock: () => now);
    final g3 = goalServiceForTest(DriftGoalRepository(db3));
    final i3 = DriftProactiveInboxStore(db3);
    final o3 = ProactiveOrchestrator(
      store: i3,
      missions: m3,
      goals: g3,
      planner: ProactivePlanner(
        missions: m3,
        goals: g3,
        unifiedReader: DriftUnifiedReader(db3),
        model: (prompt, {bool json = false}) async {
          calls3++;
          return jsonEncode({'decision': 'none', 'question': '', 'quickReplies': []});
        },
        clock: () => now,
      ),
      mainBusy: () => false,
      clock: () => now,
    );
    try {
      await o3.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await o3.dispose();
      expect(calls3, 0);
    } finally {
      await o3.dispose();
      await i3.close();
      await g3.dispose();
      await m3.dispose();
      await db3.close();
    }
  });

  test('同目标合并复查：单个任务失效保留兄弟任务，目标修改使已生成决策失效，暂停目标停止推进', () async {
    final goalId = await createGoal('合并复查目标');
    final t1 = await createAndEndMission(
      title: '任务一',
      goalId: goalId,
      policy: VerificationPolicy.requiredEvidence,
      criteria: '提交作业',
    );
    await records.save(
      const RecordDraft(
        id: 'ev-t1',
        type: ContentType.text,
        source: ContentSource.user,
        content: '任务一初稿',
      ),
      missionId: t1.mission.id,
    );
    final evT1 = (await missions.findDetail(missionId: t1.mission.id))!
        .effectiveEvidence
        .single;
    final t2 = await createAndEndMission(title: '任务二', goalId: goalId);

    final analysis = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        if (!json) return '目标摘要';
        final isT1 = prompt.contains('任务一');
        return jsonEncode({
          'summary': '评价',
          'evidenceStatus': isT1 ? 'evidence_backed' : 'self_report_accepted',
          'criteriaChecks': [
            {
              'criterion': '完成任务',
              'status': 'supported',
              'basis': isT1 ? '已提交作业' : '用户自报完成',
              'refIds': isT1 ? [evT1.id] : ['report'],
            },
          ],
          'missingInfo': [],
          'refIds': isT1 ? [evT1.id] : ['report'],
        });
      },
    );
    await analysis.drain();
    await analysis.dispose();

    final pending = await inboxStore.list(statuses: {ProactiveInboxStatus.pending});
    expect(pending, hasLength(1), reason: '同一目标的两条未消费发布必须合并为一条待办');
    final bound = pending.single.context?['boundAnalysisVersions'] as Map;
    expect(bound.length, 2);

    // 任务一更正材料后失效，但任务二仍有效：pending 合并复查必须剔除任务一、保留任务二！
    await missions.correctEvidence(
      EvidenceCorrection(
        missionId: t1.mission.id,
        item: EvidenceDraft(
          id: 'ev-t1-v2',
          type: ContentType.text,
          source: ContentSource.user,
          content: '任务一更正版',
          supersedesEvidenceId: evT1.id,
        ),
      ),
    );
    await inboxStore.expireStaleContexts(now: now.millisecondsSinceEpoch);
    final surviving = await inboxStore.list(statuses: {ProactiveInboxStatus.pending});
    expect(surviving, hasLength(1), reason: '兄弟任务二的有效复查不能因任务一更正而一起丢失');
    final survivingBound = surviving.single.context?['boundAnalysisVersions'] as Map;
    expect(survivingBound.keys, [t2.mission.id]);

    // 目标内容被修改（updatedAt 变化）后，基于原目标生成的 ready 建议必须被判定为失效。
    final claimed = (await inboxStore.claimNext(now: now.millisecondsSinceEpoch))!;
    await inboxStore.completeGeneration(
      claimed.id,
      question: '基于旧目标的建议',
      quickRepliesJson: '["好的"]',
      now: now.millisecondsSinceEpoch,
    );
    expect(await inboxStore.isContextCurrent(claimed.id), isTrue);
    final goalBeforeEdit = (await goals.reader.findById(goalId))!;
    await goals.updateGoal(
      goalBeforeEdit,
      title: '合并复查目标（已改方向）',
      description: '改为侧重基础概念',
      why: goalBeforeEdit.why,
      desireLevel: goalBeforeEdit.desireLevel,
    );
    expect(await inboxStore.isContextCurrent(claimed.id), isFalse);
    expect(await inboxStore.expireStaleContexts(now: now.millisecondsSinceEpoch), 1);

    // 暂停目标后新发布评价不再入箱。
    final m3 = await createAndEndMission(title: '暂停前结束的任务', goalId: goalId);
    final goalAfterEdit = (await goals.reader.findById(goalId))!;
    await goals.setGoalStatus(goalAfterEdit, GoalStatus.paused);

    await analysisStore.retry(AnalysisScope.mission, m3.mission.id);
    final analysisPaused = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => json
          ? jsonEncode({
              'summary': '暂停目标下评价',
              'evidenceStatus': 'self_report_accepted',
              'criteriaChecks': [
                {
                  'criterion': '完成任务',
                  'status': 'supported',
                  'basis': '自报完成',
                  'refIds': ['report'],
                },
              ],
              'missingInfo': [],
              'refIds': ['report'],
            })
          : '目标摘要',
    );
    await analysisPaused.drain();
    await analysisPaused.dispose();

    expect(await inboxStore.list(statuses: {ProactiveInboxStatus.pending}), isEmpty);
  });

  test('planningReview 与 UserPlanningProfileBuilder 共用有效执行记录与估时口径', () async {
    final goalId = await createGoal('高数估时目标');
    await createAndEndMission(
      title: '练习1',
      goalId: goalId,
      scheduledDate: '2026-10-20',
      plannedMinutes: 30,
      focusMinutes: 45,
      extendMinutes: 15,
    );
    await createAndEndMission(
      title: '练习2',
      goalId: goalId,
      scheduledDate: '2026-10-22',
      plannedMinutes: 30,
      focusMinutes: 50,
      extendMinutes: 20,
    );
    await createAndEndMission(
      title: '练习3',
      goalId: goalId,
      scheduledDate: '2026-10-24',
      plannedMinutes: 30,
      focusMinutes: 55,
      extendMinutes: 25,
    );
    await createAndEndMission(
      title: '历史补记无计时',
      goalId: goalId,
      scheduledDate: '2026-10-01',
      plannedMinutes: 30,
      retrospective: true,
    );

    final review = await DriftUnifiedReader(db).planningReview(goalId: goalId);
    final reviewEstimate = review['goalDurationEstimate'] as Map<String, Object?>;
    expect(reviewEstimate['sampleStatus'], 'empirical');
    expect(reviewEstimate['sampleCount'], 3);
    expect(reviewEstimate['unknownDurationCount'], 1);
    expect(reviewEstimate['avgEffectiveFocusMinutes'], 50);

    final profile = await UserPlanningProfileBuilder(
      missions: missions,
      clock: () => now,
    ).build(goalId: goalId);
    final goalTelemetry = profile['goalTelemetry'] as Map<String, Object?>;
    expect(goalTelemetry['sampleStatus'], 'empirical');
    expect(goalTelemetry['sampleCount'], 3);
    expect(goalTelemetry['unknownDurationCount'], 1);
    expect(goalTelemetry['avgEffectiveFocusMinutes'], 50);
    // 2026-10-01 距 2026-10-29 超过 14 天，不计入近 14 天窗口（不按补录日算）。
    final telemetry = profile['telemetry'] as Map<String, Object?>;
    expect(telemetry['recentEndedCount'], 3);
  });

  test('独立任务无目标时仍完成验收并创建 review 待办，不虚构目标', () async {
    final standalone = await createAndEndMission(
      title: '散步半小时',
      goalId: null,
      policy: VerificationPolicy.selfReport,
      criteria: '出门散步',
    );
    final analysis = AnalysisService(
      store: analysisStore,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => jsonEncode({
        'summary': '你已标记完成散步。',
        'evidenceStatus': 'self_report_accepted',
        'criteriaChecks': [
          {
            'criterion': '出门散步',
            'status': 'supported',
            'basis': '用户自报已完成',
            'refIds': ['report'],
          },
        ],
        'missingInfo': [],
        'refIds': ['report'],
      }),
    );
    await analysis.drain();
    await analysis.dispose();

    final items = await inboxStore.list(statuses: {ProactiveInboxStatus.pending});
    expect(items, hasLength(1));
    expect(items.single.kind, ProactiveInboxKind.review);
    expect(items.single.missionId, standalone.mission.id);
    expect(items.single.goalId, isNull);
  });
}
