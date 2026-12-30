import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_planning_scope.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/assistant/user_planning_profile.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/interaction_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _FailOnceConsumeInboxStore extends DriftProactiveInboxStore {
  _FailOnceConsumeInboxStore(super.db);

  bool failNextConsume = true;

  @override
  Future<void> consume(String id, {required int now}) async {
    if (failNextConsume) {
      failNextConsume = false;
      throw StateError('模拟会话回答已写入但待办确认失败');
    }
    await super.consume(id, now: now);
  }
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late ProactiveInboxStore inbox;
  AssistantController? controller;
  final now = DateTime.utc(2026, 10, 29, 0); // 2026-10-29 08:00 Asia/Shanghai
  final nowMs = now.millisecondsSinceEpoch;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    inbox = DriftProactiveInboxStore(db);
    controller = null;
  });

  tearDown(() async {
    await controller?.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<MissionDetail> createFutureMission({
    required String title,
    required String scheduledDate,
    String? goalId,
    int plannedMinutes = 30,
    TimePolicy timePolicy = TimePolicy.flexible,
    DateTime? fixedStartAt,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: scheduledDate,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: plannedMinutes,
      timePolicy: timePolicy,
      fixedStartAt: fixedStartAt,
      ownership: goalId == null
          ? const MissionOwnership()
          : MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(request);
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<MissionDetail> finishMission({
    required String title,
    String scheduledDate = '2026-10-29',
    String? goalId,
    int plannedMinutes = 30,
    int focusMinutes = 30,
    UserReportedResult report = UserReportedResult.completed,
    String? failureCategory,
    String? failureText,
  }) async {
    final base = DateTime.utc(2026, 10, 29, 1);
    final startClock = base.subtract(Duration(minutes: focusMinutes));
    var currentClock = startClock;
    final repo = DriftMissionRepository(db, clock: () => currentClock);
    final scopedService = MissionService(repo, clock: () => currentClock);
    try {
      final request = scopedService.prepareCreation(
        title: title,
        scheduledDate: scheduledDate,
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: plannedMinutes,
        ownership: goalId == null
            ? const MissionOwnership()
            : MissionOwnership(goalId: goalId),
      );
      await scopedService.createPrepared(request);
      var detail = (await scopedService.findDetail(
        missionId: request.mission.id,
      ))!;
      await scopedService.execute(
        scopedService.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      currentClock = base;
      detail = (await scopedService.findDetail(missionId: request.mission.id))!;
      await scopedService.execute(
        scopedService.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: report,
          userReasonCategory: failureCategory,
          userReasonText: failureText,
        ),
      );
      return (await missions.findDetail(missionId: request.mission.id))!;
    } finally {
      await scopedService.dispose();
    }
  }

  Future<AssistantController> buildController({
    AssistantPermissionMode mode = AssistantPermissionMode.relaxed,
    AssistantPlanningStrategy strategy = AssistantPlanningStrategy.collaborate,
    AssistantPlanningAuthorization? authorization,
    Map<String, AgentModel> modelOverrides = const {},
    MemoryAssistantSettingsStore? settingsStore,
  }) async {
    final settings = settingsStore ?? MemoryAssistantSettingsStore();
    settings.permissionMode = mode;
    settings.planningStrategy = strategy;
    settings.planningAuthorization = authorization;
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      proactiveInboxStore: inbox,
      modelOverrides: modelOverrides,
      clock: () => now,
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    return assistant;
  }

  Future<AnalysisWork> publishReview(MissionDetail detail) async {
    final analysis = DriftAnalysisStore(db, clock: () => now);
    final work = (await analysis.claim())!;
    expect(work.id, detail.mission.id);
    expect(await analysis.publish(work, '完成阶段复盘', const [], 100), isTrue);
    return work;
  }

  Future<ProactiveInboxItem> generateReview(
    ProactiveOrchestrator orchestrator,
    MissionDetail detail,
  ) async {
    await orchestrator.start();
    await orchestrator.onAnalysisPublished(await publishReview(detail));
    for (var attempt = 0; attempt < 200; attempt++) {
      final item = (await inbox.list()).singleWhere(
        (i) => i.kind == ProactiveInboxKind.plan,
      );
      if (item.status != ProactiveInboxStatus.pending &&
          item.status != ProactiveInboxStatus.generating) {
        return item;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('等待目标复盘生成超时');
  }

  Future<ProactiveInboxItem> enqueueReadyDraft({
    required String id,
    required String missionId,
    String? goalId,
    required String question,
    required List<String> quickReplies,
    String? draftPlanJson,
    ProactiveInboxKind kind = ProactiveInboxKind.plan,
  }) async {
    final draft = ProactiveInboxDraft(
      id: id,
      kind: kind,
      missionId: missionId,
      goalId: goalId,
      analysisVersion: 1,
      dedupeKey: '$id:key',
      question: question,
      quickRepliesJson: jsonEncode(quickReplies),
      draftPlanJson: draftPlanJson,
    );
    await inbox.upsert(draft, now: nowMs);
    final claimed = await inbox.claimNext(now: nowMs);
    await inbox.completeGeneration(
      claimed!.id,
      question: question,
      quickRepliesJson: jsonEncode(quickReplies),
      draftPlanJson: draftPlanJson,
      now: nowMs,
    );
    return (await inbox.findById(claimed.id))!;
  }

  test('planMissions 事务原子支持 SKIP 释放时段与 UPDATE 调整内容', () async {
    final goal = goals.prepareCreation(title: '算法冲刺');
    await goals.create(goal);

    // 2026-10-30 09:00-10:00 Shanghai = 01:00-02:00 UTC
    final slotStart = DateTime.utc(2026, 10, 30, 1);
    final coveredMission = await createFutureMission(
      title: '基础数组练习',
      scheduledDate: '2026-10-30',
      goalId: goal.id,
      plannedMinutes: 60,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: slotStart,
    );
    final adjustMission = await createFutureMission(
      title: '双指针入门',
      scheduledDate: '2026-10-30',
      goalId: goal.id,
      plannedMinutes: 30,
    );

    final replacement = missions.prepareCreation(
      title: '进阶滑动窗口',
      scheduledDate: '2026-10-30',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 60,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: slotStart,
      ownership: MissionOwnership(goalId: goal.id),
    );
    final proposal = ScheduleProposal(
      id: 'prop-skip-update',
      items: [
        ScheduleProposalItem.skip(
          id: 'skip1',
          before: coveredMission,
          skipReason: '前置提交已覆盖数组内容',
        ),
        ScheduleProposalItem.create(id: 'create1', value: replacement),
        ScheduleProposalItem.update(
          id: 'update1',
          before: adjustMission,
          schedule: MissionScheduleRevision(
            id: 'rev-update1',
            missionId: adjustMission.mission.id,
            revisionNumber: adjustMission.schedule.revisionNumber + 1,
            scheduledDate: '2026-10-31',
            timeZone: adjustMission.schedule.timeZone,
            plannedDurationMinutes: 45,
            changedAt: now,
          ),
          updatedTitle: '双指针与单调栈',
          updatedObjective: '掌握高阶技巧',
          updatedContent: ExecutionPlanContent(steps: ['复习模板', '限时两题']),
        ),
      ],
    );

    final conflicts = await missions.checkPlan(proposal);
    expect(conflicts, isEmpty);

    final receipt = await missions.applyPlan(proposal);
    final decoded = jsonDecode(receipt.resultJson) as Map<String, dynamic>;
    expect(decoded['ok'], isTrue);

    final skippedAfter = await missions.findDetail(
      missionId: coveredMission.mission.id,
    );
    expect(skippedAfter!.mission.cancelledAt, isNotNull);

    final createdAfter = await missions.findDetail(
      missionId: replacement.mission.id,
    );
    expect(createdAfter, isNotNull);
    expect(createdAfter!.schedule.fixedStartAt, slotStart);

    final updatedAfter = await missions.findDetail(
      missionId: adjustMission.mission.id,
    );
    expect(updatedAfter!.mission.title, '双指针与单调栈');
    expect(updatedAfter.executionPlan.objective, '掌握高阶技巧');
    expect(updatedAfter.executionPlan.steps, ['复习模板', '限时两题']);
    expect(updatedAfter.schedule.scheduledDate, '2026-10-31');
    expect(updatedAfter.schedule.plannedDurationMinutes, 45);
  });

  test('AssistantPlanningMode.adaptive 默认覆盖今起 14 个日历日', () async {
    final scope = AssistantPlanningScope.forGoal(
      goalId: 'g1',
      mode: AssistantPlanningMode.adaptive,
      now: now,
      timeZone: 'Asia/Shanghai',
      days: 14,
    );
    expect(scope.windowStartDate, '2026-10-29');
    expect(scope.windowEndDate, '2026-11-11');
    expect(scope.containsDate('2026-11-11'), isTrue);
    expect(scope.containsDate('2026-11-12'), isFalse);

    final goal = goals.prepareCreation(title: '英语六级');
    await goals.create(goal);
    final assistant = await buildController();
    await assistant.beginGoalPlanning(
      goal.id,
      mode: AssistantPlanningMode.adaptive,
    );

    expect(assistant.planningScope, isNotNull);
    expect(assistant.planningScope!.mode, AssistantPlanningMode.adaptive);
    expect(assistant.planningScope!.windowStartDate, '2026-10-29');
    expect(assistant.planningScope!.windowEndDate, '2026-11-11');
  });

  test('UserPlanningProfileBuilder 聚合近 14 天完成率、偏差比与高频卡点并附带记忆', () async {
    final goal = goals.prepareCreation(title: '系统设计');
    await goals.create(goal);

    // 完成任务：计划 30 分钟，实际专注 45 分钟 -> durationBiasRatio = 1.5
    await finishMission(
      title: '完成的一课',
      goalId: goal.id,
      plannedMinutes: 30,
      focusMinutes: 45,
      report: UserReportedResult.completed,
    );
    // 未完成任务：带失败分类 time_shortage
    await finishMission(
      title: '超时的一课',
      goalId: goal.id,
      plannedMinutes: 30,
      focusMinutes: 15,
      report: UserReportedResult.notCompleted,
      failureCategory: 'TIME_INSUFFICIENT',
      failureText: '临时有事打断',
    );

    final notes = DriftAssistantKnowledgeRepository(db, clock: () => now);
    addTearDown(notes.close);
    final knowledge = AssistantKnowledgeService(notes, clock: () => now);
    await knowledge.writeNote(
      scopeKind: KnowledgeScopeKind.personal,
      title: '时段偏好',
      contentMd: '偏好在晚上专注学习',
      origin: NoteOrigin.userStated,
      actor: KnowledgeActor.userStated,
    );
    final builder = UserPlanningProfileBuilder(
      missions: missions,
      knowledge: knowledge,
      clock: () => now,
    );

    final profile = await builder.build(goalId: goal.id, topic: '系统设计');
    expect(jsonEncode(profile['knowledge']), contains('偏好在晚上专注学习'));
    final telemetry = profile['telemetry'] as Map<String, Object?>;
    expect(telemetry['recentEndedCount'], 2);
    expect(telemetry['completedCount'], 1);
    expect(telemetry['notCompletedCount'], 1);
    expect(telemetry['completionRate'], 0.5);
    expect(telemetry['durationBiasRatio'], 1.5);
    expect(telemetry['avgDailyFocusMinutes'], 60);
    final topFailures = telemetry['topFailureCategories'] as List;
    expect(topFailures.first, {'category': 'TIME_INSUFFICIENT', 'count': 1});
  });

  test('ProactivePlanner 支持 decision=none、缺省时长归一与带目标 recover 直出草案', () async {
    final goal = goals.prepareCreation(title: '高数巩固');
    await goals.create(goal);
    final completed = await finishMission(title: '极限练习', goalId: goal.id);
    final failed = await finishMission(
      title: '微分推导',
      goalId: goal.id,
      report: UserReportedResult.notCompleted,
      failureCategory: 'TOO_DIFFICULT',
    );

    // 1. decision=none -> isNoAction
    final nonePlanner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async =>
          '{"decision":"none","question":"","quickReplies":[]}',
      clock: () => now,
    );
    final noneResult = await nonePlanner.generate(
      ProactiveInboxItem(
        id: 'item-none',
        kind: ProactiveInboxKind.plan,
        missionId: completed.mission.id,
        goalId: goal.id,
        analysisVersion: 1,
        dedupeKey: 'k-none',
        status: ProactiveInboxStatus.generating,
        question: null,
        quickRepliesJson: null,
        draftPlanJson: null,
        error: null,
        attempts: 1,
        availableAt: 0,
        createdAt: 0,
        updatedAt: 0,
        expiresAt: null,
        consumedAt: null,
      ),
    );
    expect(noneResult.isNoAction, isTrue);

    // 2. recover 带目标 direct_plan，且 CREATE 缺省 plannedMinutes 自动补为 30
    final capturedPrompts = <String>[];
    final recoverPlanner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      planningProfile:
          (
            goalId,
            topic, {
            targetPlannedMinutes,
            includeGoalTelemetry = true,
            requestedSkillNames = const <String>{},
          }) async => {
            'telemetry': {'completionRate': 0.5},
          },
      model: (prompt, {bool json = false}) async {
        capturedPrompts.add(prompt);
        return jsonEncode({
          'decision': 'direct_plan',
          'question': '已将难度拆分为两步并顺延至明天。',
          'quickReplies': <String>[],
          'draftPlan': {
            'title': '拆分难度重排',
            'items': [
              {
                'itemId': 'c1',
                'kind': 'CREATE',
                'title': '拆小：定义复习',
                'scheduledDate': '2026-10-30',
              },
              {
                'itemId': 'c2',
                'kind': 'CREATE',
                'title': '例题演练',
                'scheduledDate': '2026-10-31',
                'plannedMinutes': 45,
              },
            ],
          },
        });
      },
      clock: () => now,
    );
    final recoverResult = await recoverPlanner.generate(
      ProactiveInboxItem(
        id: 'item-recover',
        kind: ProactiveInboxKind.recover,
        missionId: failed.mission.id,
        goalId: goal.id,
        analysisVersion: 1,
        dedupeKey: 'k-recover',
        status: ProactiveInboxStatus.generating,
        question: null,
        quickRepliesJson: null,
        draftPlanJson: null,
        error: null,
        attempts: 1,
        availableAt: 0,
        createdAt: 0,
        updatedAt: 0,
        expiresAt: null,
        consumedAt: null,
      ),
    );

    expect(recoverResult.decision, ProactiveDecision.directPlan);
    expect(recoverResult.quickReplies, isEmpty);
    expect(recoverResult.draftPlanJson, isNotNull);
    final normalizedDraft =
        jsonDecode(recoverResult.draftPlanJson!) as Map<String, dynamic>;
    final items = normalizedDraft['items'] as List;
    expect((items[0] as Map)['plannedMinutes'], 30);
    expect((items[1] as Map)['plannedMinutes'], 45);
    expect(capturedPrompts.single, contains('userProfile'));
  });

  test(
    'ProactiveOrchestrator 在 decision=none 时静默 expireById 不写 dismissed',
    () async {
      final goal = goals.prepareCreation(title: '正常进度目标');
      await goals.create(goal);
      final completed = await finishMission(title: '今日任务', goalId: goal.id);

      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        planner: ProactivePlanner(
          missions: missions,
          goals: goals,
          unifiedReader: DriftUnifiedReader(db),
          model: (prompt, {bool json = false}) async =>
              '{"decision":"none","question":"","quickReplies":[]}',
          clock: () => now,
        ),
        mainBusy: () => false,
        clock: () => now,
        consumeInterval: const Duration(hours: 1),
        maintenanceInterval: const Duration(hours: 1),
      );
      addTearDown(orchestrator.dispose);

      final item = await generateReview(orchestrator, completed);
      expect(item.status, ProactiveInboxStatus.expired);
    },
  );

  test('完全权限本身不会自动执行主动计划，未授权时保留任务事实', () async {
    final goal = goals.prepareCreation(title: '全栈项目');
    await goals.create(goal);
    final completed = await finishMission(title: '阶段一完成', goalId: goal.id);
    final skipTarget = await createFutureMission(
      title: '已被覆盖的基础搭架',
      scheduledDate: '2026-10-30',
      goalId: goal.id,
      plannedMinutes: 30,
    );
    final editTarget = await createFutureMission(
      title: '接口联调',
      scheduledDate: '2026-10-31',
      goalId: goal.id,
      plannedMinutes: 30,
    );

    final assistant = await buildController(mode: AssistantPermissionMode.full);
    final orchestrator = ProactiveOrchestrator(
      store: inbox,
      missions: missions,
      goals: goals,
      planner: ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async => jsonEncode({
          'decision': 'direct_plan',
          'question': '检测到基础已掌握，已跳过冗余任务并前移联调任务。',
          'quickReplies': <String>[],
          'draftPlan': {
            'title': '超前覆盖自动重排',
            'items': [
              {
                'itemId': 's1',
                'kind': 'SKIP',
                'missionId': skipTarget.mission.id,
                'reason': '前置提交已覆盖',
              },
              {
                'itemId': 'u1',
                'kind': 'UPDATE',
                'missionId': editTarget.mission.id,
                'title': '核心联调与验收',
                'scheduledDate': '2026-11-01',
                'plannedMinutes': 45,
              },
              {
                'itemId': 'c1',
                'kind': 'CREATE',
                'title': '上线前压测',
                'scheduledDate': '2026-11-02',
                'plannedMinutes': 40,
              },
            ],
          },
        }),
        clock: () => now,
      ),
      tryAutoApply: assistant.tryAutoApplyProactivePlan,
      mainBusy: () => false,
      clock: () => now,
      consumeInterval: const Duration(hours: 1),
      maintenanceInterval: const Duration(hours: 1),
    );
    addTearDown(orchestrator.dispose);

    final item = await generateReview(orchestrator, completed);
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.question, '检测到基础已掌握，已跳过冗余任务并前移联调任务。');
    expect(item.quickReplies, isEmpty);
    expect(item.draftPlanJson, isNotEmpty);

    // 完全权限没有替代单独的规划策略与持久授权。
    expect(
      (await missions.findDetail(
        missionId: skipTarget.mission.id,
      ))!.mission.cancelledAt,
      isNull,
    );
    final edited = (await missions.findDetail(
      missionId: editTarget.mission.id,
    ))!;
    expect(edited.mission.title, '接口联调');
    expect(edited.schedule.scheduledDate, '2026-10-31');
    expect(edited.schedule.plannedDurationMinutes, 30);
    final allGoalMissions = await missions.reader.findForGoal(goal.id);
    expect(allGoalMissions.any((m) => m.mission.title == '上线前压测'), isFalse);
  });

  test('已确认授权只允许受范围和负荷限制的原任务改期', () async {
    final target = await createFutureMission(
      title: '跨日待安排',
      scheduledDate: '2026-10-28',
      plannedMinutes: 30,
    );
    final authorization = AssistantPlanningAuthorization(
      id: 'user-confirmed-auth',
      expiresAt: now.add(const Duration(days: 7)),
      dailyNewLoadLimitMinutes: 30,
      confirmed: true,
      updatedAt: now,
    );
    final assistant = await buildController(
      mode: AssistantPermissionMode.full,
      strategy: AssistantPlanningStrategy.autonomous,
      authorization: authorization,
    );
    final moveJson = jsonEncode({
      'title': '单任务改期',
      'items': [
        {
          'itemId': 'move-target',
          'kind': 'RESCHEDULE',
          'missionId': target.mission.id,
          'scheduledDate': '2026-10-30',
        },
      ],
    });
    final item = await enqueueReadyDraft(
      id: 'overdue-follow-up-auth-test',
      missionId: target.mission.id,
      question: '重新安排跨日任务',
      quickReplies: const ['稍后处理'],
      draftPlanJson: moveJson,
      kind: ProactiveInboxKind.recover,
    );

    final result = await assistant.tryAutoApplyProactivePlan(item, moveJson);
    expect(result?['autoApplied'], isTrue);
    expect(
      (await missions.findDetail(
        missionId: target.mission.id,
      ))!.schedule.scheduledDate,
      '2026-10-30',
    );
    expect(
      await missions.reader.findOperationReceipt(
        result!['operationId'] as String,
      ),
      isNotNull,
    );
    expect(await missions.reader.findAllDetails(), hasLength(1));

    final createJson = jsonEncode({
      'title': '超范围新建',
      'items': [
        {
          'itemId': 'create-new',
          'kind': 'CREATE',
          'title': '不应被创建',
          'scheduledDate': '2026-10-31',
          'plannedMinutes': 20,
        },
      ],
    });
    expect(await assistant.tryAutoApplyProactivePlan(item, createJson), isNull);
    expect(await missions.reader.findAllDetails(), hasLength(1));

    await assistant.savePlanningAuthorization(
      authorization.copyWith(revoked: true, updatedAt: now),
    );
    final revokedItem = await enqueueReadyDraft(
      id: 'overdue-follow-up-revoked',
      missionId: target.mission.id,
      question: '重新安排跨日任务',
      quickReplies: const ['稍后处理'],
      draftPlanJson: moveJson,
      kind: ProactiveInboxKind.recover,
    );
    expect(
      await assistant.tryAutoApplyProactivePlan(revokedItem, moveJson),
      isNull,
    );
    expect(
      (await missions.findDetail(
        missionId: target.mission.id,
      ))!.schedule.scheduledDate,
      '2026-10-30',
    );
  });

  test('主动快捷回答写入类型化会话日志，消费失败重试不会重复发送', () async {
    final mission = await createFutureMission(
      title: '等候处理的任务',
      scheduledDate: '2026-10-28',
    );
    final failOnceStore = _FailOnceConsumeInboxStore(db);
    inbox = failOnceStore;
    final model = ScriptedModel([(_) => textResponse('好的，我会重新安排。')]);
    final assistant = await buildController(
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
    );
    final item = await enqueueReadyDraft(
      id: 'typed-follow-up-response',
      missionId: mission.mission.id,
      question: '这项任务还要继续吗？',
      quickReplies: const ['尚未完成，重新安排'],
      draftPlanJson: null,
      kind: ProactiveInboxKind.recover,
    );
    final request = proactiveInteractionRequest(item);
    final answer = InteractionAnswer(
      requestId: request.id,
      version: request.version,
      optionIds: const ['opt-1'],
    );

    final first = await assistant.submitInteraction(answer);
    expect(first.status, InteractionResultStatus.retryable);
    expect(
      (await failOnceStore.findById(item.id))!.status,
      ProactiveInboxStatus.seen,
    );
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(1));
    expect(
      parseInteractionAnswer(
        assistant.transcript.whereType<UserMessage>().single.text,
      )?.requestId,
      request.id,
    );

    final retry = await assistant.submitInteraction(answer);
    expect(retry.status, InteractionResultStatus.answered);
    expect(
      (await failOnceStore.findById(item.id))!.status,
      ProactiveInboxStatus.consumed,
    );
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(1));
    expect(model.requests, hasLength(1));
  });

  test(
    'applyProactivePlanInPlace 原地一键应用，quickReply 携带 proactive_draft 上下文',
    () async {
      final goal = goals.prepareCreation(title: '备考冲刺');
      await goals.create(goal);
      final finished = await finishMission(title: '一轮复习', goalId: goal.id);

      // 1. 非完全权限下 applyProactivePlanInPlace 原地应用且零模型调用
      final settings = MemoryAssistantSettingsStore();
      final scripted = ScriptedModel([(_) => textResponse('好的，已按你的要求改到周六。')]);
      final assistant = await buildController(
        mode: AssistantPermissionMode.relaxed,
        settingsStore: settings,
        modelOverrides: {settings.profileId!: scripted},
      );

      final draftJson1 = jsonEncode({
        'title': '直应用草案',
        'items': [
          {
            'itemId': 'p1',
            'kind': 'CREATE',
            'title': '真题套卷',
            'scheduledDate': '2026-10-30',
            'plannedMinutes': 50,
          },
        ],
      });
      final work = await publishReview(finished);
      final item1 = (await inbox.claimNext(now: nowMs))!;
      expect(item1.context?['boundAnalysisVersions'], {work.id: work.version});
      await inbox.completeGeneration(
        item1.id,
        now: nowMs,
        question: '要直接加上明天的真题套卷吗？',
        quickRepliesJson: jsonEncode(['换到周六']),
        draftPlanJson: draftJson1,
      );

      final applyResult = await assistant.applyProactivePlanInPlace(item1.id);
      expect(
        applyResult.status,
        ProactiveOpenStatus.opened,
        reason: applyResult.message,
      );
      expect(applyResult.message, '已应用新排期');
      expect(
        (await inbox.findById(item1.id))!.status,
        ProactiveInboxStatus.consumed,
      );
      expect(scripted.requests, isEmpty);
      expect(
        (await missions.reader.findForGoal(
          goal.id,
        )).any((m) => m.mission.title == '真题套卷'),
        isTrue,
      );

      // 2. openProactiveInbox(quickReply: ...) 将原草案注入 proactive_draft 上下文传给模型
      final draftJson2 = jsonEncode({
        'title': '微调草案',
        'items': [
          {
            'itemId': 'p2',
            'kind': 'CREATE',
            'title': '错题精析',
            'scheduledDate': '2026-10-31',
            'plannedMinutes': 40,
          },
        ],
      });
      final item2 = await enqueueReadyDraft(
        id: '${finished.mission.id}:2:plan',
        missionId: finished.mission.id,
        goalId: goal.id,
        question: '周末安排错题精析可以吗？',
        quickReplies: const ['换到周六'],
        draftPlanJson: draftJson2,
      );

      final openResult = await assistant.openProactiveInbox(
        item2.id,
        quickReply: '换到周六',
      );
      expect(openResult.status, ProactiveOpenStatus.opened);
      expect(scripted.requests, hasLength(1));
      final sentContext = scripted.requests.single.messages
          .whereType<ContextMessage>()
          .map((m) => m.text)
          .join('\n');
      expect(sentContext, contains('错题精析'));
    },
  );
}
