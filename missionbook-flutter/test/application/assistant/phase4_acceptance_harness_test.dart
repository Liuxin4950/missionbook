import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/proactive_diagnostics.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/assistant/user_planning_profile.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/assistant_knowledge.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../support/service_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

  group('Phase 4 · 独立故障开关、匿名诊断计数与有/无经验决策对比', () {
    late AppDatabase db;
    late DriftAssistantKnowledgeRepository knowledgeRepo;
    late AssistantKnowledgeService knowledge;
    late GoalService goals;
    late MissionService missions;
    late DriftProactiveInboxStore inbox;
    late ProactiveDiagnostics diagnostics;
    late DateTime now;

    setUp(() {
      now = DateTime.utc(2026, 12, 29, 8, 0);
      db = AppDatabase(executor: NativeDatabase.memory());
      knowledgeRepo = DriftAssistantKnowledgeRepository(db, clock: () => now);
      knowledge = AssistantKnowledgeService(knowledgeRepo, clock: () => now);
      goals = goalServiceForTest(DriftGoalRepository(db));
      missions = MissionService(
        DriftMissionRepository(db, clock: () => now),
        clock: () => now,
      );
      inbox = DriftProactiveInboxStore(db);
      diagnostics = ProactiveDiagnostics();
    });

    tearDown(() async {
      await inbox.close();
      await knowledgeRepo.close();
      await goals.dispose();
      await missions.dispose();
      await db.close();
    });

    Future<Goal> createGoal(String title) async {
      final goal = goals.prepareCreation(
        title: title,
        description: '目标说明',
        why: '独立解题',
      );
      await goals.create(goal);
      return goal;
    }

    test('三大故障开关彼此独立，关闭主动联系与自动学习不影响完成报告与手工规划，恢复后不突发补发', () async {
      final goal = await createGoal('独立完成线代证明');
      var proactiveContact = false;
      await knowledge.saveAutoLearningEnabled(false);

      // 1. 即使主动联系和自动学习均关闭，用户依然可以正常创建任务、计时并提交完成报告
      final creation = missions.prepareCreation(
        title: '手工安排的行列式练习',
        scheduledDate: '2026-12-29',
        timeZone: defaultScheduleTimeZone,
        plannedDurationMinutes: 30,
        ownership: MissionOwnership(goalId: goal.id),
      );
      await missions.createPrepared(creation);
      var detail = (await missions.findDetail(
        missionId: creation.mission.id,
      ))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      detail = (await missions.findDetail(missionId: creation.mission.id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
      final closed = (await missions.findDetail(
        missionId: creation.mission.id,
      ))!;
      expect(closed.phase, MissionPhase.closed);

      // 2. 放入两条同一目标的到期 check_in，主动联系关闭时完全静默且记录匿名拦截计数
      for (final id in ['ci-1', 'ci-2']) {
        await inbox.upsert(
          ProactiveInboxDraft(
            id: id,
            kind: ProactiveInboxKind.checkIn,
            goalId: goal.id,
            analysisVersion: 0,
            dedupeKey: id,
            contextJson: jsonEncode({
              'reviewType': 'goal_check_in',
              'goalId': goal.id,
              'goalUpdatedAt': goal.updatedAt.millisecondsSinceEpoch,
              'purpose': '检查进度',
            }),
          ),
          now: now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        );
      }

      var modelCalls = 0;
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        diagnostics: diagnostics,
        model: (prompt, {bool json = false}) async {
          modelCalls++;
          return jsonEncode({
            'decision': 'none',
            'question': '',
            'quickReplies': const <String>[],
            'noteUpdates': [
              {
                'scope': 'goal',
                'title': '自动学习关闭时不应写入',
                'content': '此条必须被拦截',
              },
            ],
          });
        },
        loadPersona: () async => const AssistantPersona(),
        clock: () => now,
      );
      final orchestrator = ProactiveOrchestrator(
        store: inbox,
        missions: missions,
        goals: goals,
        knowledge: knowledge,
        diagnostics: diagnostics,
        proactiveContactEnabled: () => proactiveContact,
        planner: planner,
        mainBusy: () => false,
        clock: () => now,
      );
      addTearDown(orchestrator.dispose);

      await orchestrator.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(modelCalls, 0);
      expect(diagnostics.snapshot().suppressedContactDisabled, greaterThan(0));

      // 3. 重新打开主动联系 -> 合并两条过期检查，只消费 1 次，且自动学习关闭时笔记不落库
      proactiveContact = true;
      await orchestrator.onForegroundResumed();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(modelCalls, 1);
      expect(await knowledge.listNotes(goalId: goal.id), isEmpty);
      expect(diagnostics.snapshot().autoLearningBlocked, 1);

      // 4. 校验匿名计数快照只含整型值，不含任何私人文本
      final anon = diagnostics.snapshot().toAnonymousJson();
      expect(anon['proactiveModelCalls'], 1);
      expect(anon['totalProactivePromptChars'], greaterThan(0));
      expect(anon['decisionsNone'], 1);
      expect(anon.values.every((v) => v >= 0), isTrue);
    });

    test('同一目标无经验 vs 有笔记与试用技能时，上下文与下一步决策精准体现已学经验', () async {
      final goal = await createGoal('独立解微积分应用题');
      final profileBuilder = UserPlanningProfileBuilder(
        missions: missions,
        knowledge: knowledge,
        clock: () => now,
      );

      final prompts = <String>[];
      final planner = ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        diagnostics: diagnostics,
        model: (prompt, {bool json = false}) async {
          prompts.add(prompt);
          final hasLearnedSkill = prompt.contains('先列已知量再写首步');
          return jsonEncode({
            'decision': 'direct_plan',
            'question': hasLearnedSkill
                ? '按已沉淀方法，先列已知量再独立完成 1 道变式题。'
                : '安排一道基础微积分应用题了解起点。',
            'quickReplies': const <String>[],
            'draftPlan': {
              'title': hasLearnedSkill ? '按已知量法练变式题' : '基线摸底练习',
              'items': [
                {
                  'itemId': 's1',
                  'kind': 'CREATE',
                  'title': hasLearnedSkill ? '先列已知量·变式题' : '基础应用题 1 道',
                  'scheduledDate': '2026-12-30',
                  'plannedMinutes': 30,
                },
              ],
            },
            if (hasLearnedSkill)
              'appliedSkill': {
                'name': '先列已知量再写首步',
                'expectedOutcome': '无提示列出第一行方程',
              },
          });
        },
        loadPersona: () async => const AssistantPersona(),
        planningProfile: (
          goalId,
          topic, {
          int? targetPlannedMinutes,
          bool includeGoalTelemetry = true,
          Set<String> requestedSkillNames = const {},
        }) => profileBuilder.build(
          goalId: goalId,
          topic: topic,
          targetPlannedMinutes: targetPlannedMinutes,
          includeGoalTelemetry: includeGoalTelemetry,
          includeSkillBodies: true,
          requestedSkillNames: requestedSkillNames,
        ),
        clock: () => now,
      );

      // 无经验基线
      final itemBaseline = ProactiveInboxItem(
        id: 'ci-base',
        kind: ProactiveInboxKind.checkIn,
        goalId: goal.id,
        analysisVersion: 0,
        dedupeKey: 'ci-base',
        status: ProactiveInboxStatus.generating,
        question: null,
        quickRepliesJson: null,
        draftPlanJson: null,
        error: null,
        attempts: 1,
        availableAt: 0,
        createdAt: now.millisecondsSinceEpoch,
        updatedAt: now.millisecondsSinceEpoch,
        expiresAt: null,
        consumedAt: null,
      );
      final resBase = await planner.generate(itemBaseline);
      expect(resBase.question, contains('了解起点'));
      expect(resBase.appliedSkill, isNull);

      // 沉淀目标笔记 + 试用技能后，再做规划对比
      await knowledge.writeNote(
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        title: '核心障碍',
        contentMd: '容易漏掉题干隐含条件，直接设未知数会卡住。',
        origin: NoteOrigin.aiObserved,
        actor: KnowledgeActor.aiAuto,
      );
      await knowledge.saveSkill(
        name: '先列已知量再写首步',
        description: '应用题防漏条件法',
        contentMd: '1. 先逐句列出已知量 2. 独立写出首步方程 3. 核对单位。',
        scopeKind: KnowledgeScopeKind.goal,
        goalId: goal.id,
        actor: KnowledgeActor.aiAuto,
        expectedOutcome: '无提示列出第一行方程',
      );

      final resLearned = await planner.generate(itemBaseline);
      expect(resLearned.question, contains('先列已知量'));
      expect(resLearned.appliedSkill?.name, '先列已知量再写首步');
      expect(prompts[1], contains('漏掉题干隐含条件'));
      expect(diagnostics.snapshot().proactiveModelCalls, 2);
    });
  });
}
