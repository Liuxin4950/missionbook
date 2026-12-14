import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  final now = DateTime.utc(2026, 10, 29, 0);

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
  });

  tearDown(() async {
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  ProactivePlanner planner(
    String response, {
    List<String>? prompts,
    bool? receivedJson,
  }) => ProactivePlanner(
    missions: missions,
    goals: goals,
    unifiedReader: DriftUnifiedReader(db),
    model: (prompt, {bool json = false}) async {
      prompts?.add(prompt);
      if (receivedJson != null) {
        expect(json, receivedJson);
      }
      return response;
    },
    clock: () => now,
  );

  ProactiveInboxItem item(
    ProactiveInboxKind kind, {
    required String missionId,
    String? goalId,
  }) => ProactiveInboxItem(
    id: 'item',
    kind: kind,
    missionId: missionId,
    goalId: goalId,
    analysisVersion: 1,
    dedupeKey: 'dedupe',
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
  );

  Future<MissionDetail> finishMission(
    String title, {
    String? goalId,
    UserReportedResult report = UserReportedResult.completed,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: goalId == null
          ? const MissionOwnership()
          : MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: report,
        userReasonText: report == UserReportedResult.notCompleted
            ? '时间不足'
            : null,
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  test('review 解析严格 JSON 并只依赖只读事实', () async {
    final detail = await finishMission('完成目标');
    final prompts = <String>[];
    final result = await planner(
      '{"question":"本次完成得不错，下一步继续保持吗？","quickReplies":["继续","稍后"]}',
      prompts: prompts,
    ).generate(item(ProactiveInboxKind.review, missionId: detail.mission.id));

    expect(result.question, '本次完成得不错，下一步继续保持吗？');
    expect(result.quickReplies, ['继续', '稍后']);
    expect(result.draftPlanJson, isNull);
    expect(prompts.single, contains('完成目标'));
    expect(prompts.single, contains('2026-10-29'));
    expect(prompts.single, contains('review'));
  });

  test('recover 询问卡点且禁止草案', () async {
    final detail = await finishMission(
      '未完成目标',
      report: UserReportedResult.notCompleted,
    );
    final prompts = <String>[];
    final result = await planner(
      '{"question":"这次卡在哪一步？","quickReplies":["时间不足","任务太难","换个做法"]}',
      prompts: prompts,
    ).generate(item(ProactiveInboxKind.recover, missionId: detail.mission.id));

    expect(result.quickReplies, hasLength(3));
    expect(prompts.single, contains('时间不足'));
    expect(prompts.single, contains('禁止 draftPlan'));

    await expectLater(
      planner(
        '{"question":"x","quickReplies":["a"],"draftPlan":{"title":"t","items":[]}}',
      ).generate(
        item(ProactiveInboxKind.recover, missionId: detail.mission.id),
      ),
      throwsA(isA<ProactiveGenerationException>()),
    );
  });

  test('plan 携带目标事实并接受合法的 7 天草案', () async {
    final goal = goals.prepareCreation(title: '长期目标');
    await goals.create(goal);
    final detail = await finishMission('目标下的任务', goalId: goal.id);
    final prompts = <String>[];
    final result =
        await planner(
          '{"question":"这周节奏不错，要继续下一段吗？","quickReplies":["继续","稍后"],'
          '"draftPlan":{"title":"下一段计划","items":['
          '{"itemId":"i1","kind":"CREATE","scheduledDate":"2026-10-30"},'
          '{"itemId":"i2","kind":"RESCHEDULE","scheduledDate":"2026-10-31","missionId":"m1"}]}}',
          prompts: prompts,
        ).generate(
          item(
            ProactiveInboxKind.plan,
            missionId: detail.mission.id,
            goalId: goal.id,
          ),
        );

    expect(result.draftPlanJson, isNotNull);
    final draft = jsonDecode(result.draftPlanJson!) as Map<String, Object?>;
    expect(draft['title'], '下一段计划');
    expect((draft['items'] as List), hasLength(2));
    expect(prompts.single, contains('长期目标'));
    expect(prompts.single, contains('planningReview'));
  });

  test('schema 违规抛可读异常', () async {
    final detail = await finishMission('完成目标');
    final cases = <String>[
      'not json',
      '[]',
      '{"question":"","quickReplies":["a"]}',
      '{"question":"x","quickReplies":[]}',
      '{"question":"x","quickReplies":["a","b","c","d"]}',
      '{"question":"x","quickReplies":[1]}',
      '{"question":"x","quickReplies":["${'x' * 81}"]}',
      '{"question":"${'x' * 501}","quickReplies":["a"]}',
      '{"question":"x","quickReplies":["a"],"extra":1}',
      '{"question":"x","quickReplies":["a"],"draftPlan":{"title":"t","items":[]}}',
    ];
    for (final response in cases) {
      await expectLater(
        planner(response).generate(
          item(ProactiveInboxKind.review, missionId: detail.mission.id),
        ),
        throwsA(isA<ProactiveGenerationException>()),
        reason: response,
      );
    }
  });

  test('plan 草案缺少 RESCHEDULE 的 missionId 时拒绝', () async {
    final goal = goals.prepareCreation(title: '长期目标');
    await goals.create(goal);
    final detail = await finishMission('目标下的任务', goalId: goal.id);
    await expectLater(
      planner(
        '{"question":"继续吗？","quickReplies":["继续"],'
        '"draftPlan":{"title":"下一段计划","items":['
        '{"itemId":"i1","kind":"RESCHEDULE","scheduledDate":"2026-10-30"}]}}',
      ).generate(
        item(
          ProactiveInboxKind.plan,
          missionId: detail.mission.id,
          goalId: goal.id,
        ),
      ),
      throwsA(isA<ProactiveGenerationException>()),
    );
  });
}
