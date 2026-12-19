import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_planning_scope.dart';
import 'package:mission_book/application/assistant/assistant_schedule.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late AssistantScheduleService plans;
  AssistantController? controller;
  final now = DateTime.utc(2026, 10, 29, 0);

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    plans = AssistantScheduleService(
      missions: missions,
      clock: () => now,
      timeZone: 'Asia/Shanghai',
    );
    controller = null;
  });

  tearDown(() async {
    await controller?.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Map<String, Object?> plan({
    required String itemId,
    required String date,
    Map<String, Object?>? basis,
  }) => {
    'title': '下一周计划',
    'intent': 'PLAN',
    'items': [
      {
        'itemId': itemId,
        'kind': 'CREATE',
        'title': '任务 $itemId',
        'plannedMinutes': 30,
        'scheduledDate': date,
      },
    ],
    'basis': ?basis,
  };

  Map<String, Object?> basis(String goalId) => {
    'goalId': goalId,
    'reviewMissionIds': <String>[],
    'analysisVersions': <String, int>{},
  };

  Map<String, Object?> createItem(String id, String date, {String? goalId}) => {
    'itemId': id,
    'kind': 'CREATE',
    'title': '任务 $id',
    'plannedMinutes': 30,
    'scheduledDate': date,
    'goalId': ?goalId,
  };

  Future<MissionDetail> seedMission({
    required String goalId,
    String title = '任务',
    String date = '2026-10-29',
    VerificationPolicy verificationPolicy = VerificationPolicy.selfReport,
    String? verificationCriteria,
    DateTime? evidenceDeadlineAt,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: date,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      verificationPolicy: verificationPolicy,
      verificationCriteria: verificationCriteria,
      evidenceDeadlineAt: evidenceDeadlineAt,
      ownership: MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(request);
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<MissionDetail> finishMission(
    MissionDetail detail, {
    UserReportedResult report = UserReportedResult.completed,
  }) async {
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    final started = (await missions.findDetail(missionId: detail.mission.id))!;
    await missions.execute(
      missions.prepareExecution(
        detail: started,
        type: ExecutionEventType.end,
        report: report,
      ),
    );
    return (await missions.findDetail(missionId: detail.mission.id))!;
  }

  Future<Map<String, Object?>> review(
    String goalId, {
    int offset = 0,
    int limit = 10,
  }) => DriftUnifiedReader(db).planningReview(
    goalId: goalId,
    windowStartDate: '2026-10-29',
    windowEndDate: '2026-11-04',
    offset: offset,
    limit: limit,
  );

  Future<void> writeAnalysis(String missionId, {required int version}) async {
    await db.customStatement(
      'INSERT OR REPLACE INTO analysis_jobs'
      '(scope,target_id,source_version,status,attempts,available_at,closing) '
      "VALUES('mission',?,?,'ready',0,0,0)",
      [missionId, version],
    );
    await db.customStatement(
      'INSERT OR REPLACE INTO analysis_versions'
      '(id,scope,target_id,source_version,content,sources_json,coverage,'
      'created_at,closing) '
      "VALUES(?, 'mission', ?, ?, '任务已完成。', '[]', 100, ?, 0)",
      ['analysis-$missionId-$version', missionId, version, version],
    );
  }

  Future<AssistantController> buildController(AgentModel model) async {
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      clock: () => now,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    return assistant;
  }

  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待操作状态超时');
  }

  test('forGoal 用排期时区生成含首尾 7 个日历日', () {
    final scope = AssistantPlanningScope.forGoal(
      goalId: 'g1',
      mode: AssistantPlanningMode.initial,
      now: now,
      timeZone: 'Asia/Shanghai',
    );
    expect(scope.windowStartDate, '2026-10-29');
    expect(scope.windowEndDate, '2026-11-04');
    expect(scope.containsDate('2026-10-29'), isTrue);
    expect(scope.containsDate('2026-11-04'), isTrue);
    expect(scope.containsDate('2026-11-05'), isFalse);
    expect(scope.toJson()['mode'], 'initial');
  });

  test('首轮窗口内第 7 天可排，第 8 天零写入被拒绝', () {
    final scope = AssistantPlanningScope.forGoal(
      goalId: 'g1',
      mode: AssistantPlanningMode.initial,
      now: now,
      timeZone: 'Asia/Shanghai',
    );
    expect(
      AssistantScheduleService.validate(
        plan(itemId: 'i1', date: '2026-11-04', basis: basis('g1')),
        scope: scope,
      ),
      isNull,
    );
    final error = AssistantScheduleService.validate(
      plan(itemId: 'i2', date: '2026-11-05', basis: basis('g1')),
      scope: scope,
    );
    expect(error, contains('超出规划窗口'));
  });

  test('普通助手入口没有窗口，可跨周安排', () {
    expect(
      AssistantScheduleService.validate(plan(itemId: 'i1', date: '2026-12-31')),
      isNull,
    );
  });

  test('规划范围下 basis 必填且 goalId 必须一致', () {
    final scope = AssistantPlanningScope.forGoal(
      goalId: 'g1',
      mode: AssistantPlanningMode.rolling,
      now: now,
      timeZone: 'Asia/Shanghai',
    );
    expect(
      AssistantScheduleService.validate(
        plan(itemId: 'i1', date: '2026-10-30'),
        scope: scope,
      ),
      contains('basis'),
    );
    expect(
      AssistantScheduleService.validate(
        plan(itemId: 'i1', date: '2026-10-30', basis: basis('g2')),
        scope: scope,
      ),
      contains('goalId'),
    );
  });

  test('同目标窗口内容评价得到稳定身份，内容或版本变化得到新身份', () {
    final first = AssistantScheduleService.planningOperationId(
      goalId: 'g1',
      windowStartDate: '2026-10-29',
      windowEndDate: '2026-11-04',
      input: plan(itemId: 'i1', date: '2026-10-30', basis: basis('g1')),
      analysisVersions: const {'m1': 3},
    );
    final retry = AssistantScheduleService.planningOperationId(
      goalId: 'g1',
      windowStartDate: '2026-10-29',
      windowEndDate: '2026-11-04',
      input: plan(itemId: 'i1', date: '2026-10-30', basis: basis('g1')),
      analysisVersions: const {'m1': 3},
    );
    expect(retry, first);
    final changedVersion = AssistantScheduleService.planningOperationId(
      goalId: 'g1',
      windowStartDate: '2026-10-29',
      windowEndDate: '2026-11-04',
      input: plan(itemId: 'i1', date: '2026-10-30', basis: basis('g1')),
      analysisVersions: const {'m1': 4},
    );
    expect(changedVersion, isNot(first));
  });

  test('getPlanningReview 只读返回按 END 时间倒序的已结束任务与窗口', () async {
    final goal = goals.prepareCreation(title: '2026 秋季学期课表');
    await goals.create(goal);
    await createMissionForTest(
      missions,
      title: '练习布局',
      scheduledDate: '2026-10-30',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: MissionOwnership(goalId: goal.id),
    );
    final created = (await missions.reader.findForGoal(goal.id)).single;
    await missions.execute(
      missions.prepareExecution(
        detail: created,
        type: ExecutionEventType.start,
      ),
    );
    final started = (await missions.reader.findForGoal(goal.id)).single;
    await missions.execute(
      missions.prepareExecution(
        detail: started,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );

    final reader = DriftUnifiedReader(db);
    final review = await reader.planningReview(
      goalId: goal.id,
      windowStartDate: '2026-10-29',
      windowEndDate: '2026-11-04',
    );
    final goalJson = review['goal'] as Map;
    final window = review['window'] as Map;
    expect(goalJson['id'], goal.id);
    expect(window['startDate'], '2026-10-29');
    expect(window['endDate'], '2026-11-04');
    final recent = review['recentEnded'] as Map;
    expect(recent['total'], 1);
    final item = (recent['items'] as List).single as Map;
    expect(item['missionId'], created.mission.id);
    expect(item['report'], 'completed');
    expect(item['basisUsable'], isFalse);
    expect(item['analysis']['state'], isNot('ready'));
    expect((review['counts'] as Map)['completed'], 1);
  });

  test('规划范围内 RESCHEDULE 经真实 prepare 读取原任务后成立，越窗与跨目标被拒', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final other = goals.prepareCreation(title: '其它目标');
    await goals.create(other);
    final original = await seedMission(goalId: goal.id, date: '2026-10-30');
    final foreign = await seedMission(goalId: other.id, date: '2026-10-30');
    final scope = AssistantPlanningScope.forGoal(
      goalId: goal.id,
      mode: AssistantPlanningMode.rolling,
      now: now,
      timeZone: 'Asia/Shanghai',
    );

    Map<String, Object?> move(String itemId, String missionId, String date) => {
      'title': '下一周计划',
      'items': [
        {
          'itemId': itemId,
          'kind': 'RESCHEDULE',
          'missionId': missionId,
          'scheduledDate': date,
        },
      ],
      'basis': basis(goal.id),
    };

    final draft = await plans.prepare(
      move('move', original.mission.id, '2026-11-01'),
      scope: scope,
    );
    expect(draft.originals['move']!.mission.id, original.mission.id);
    expect(draft.input['items'], hasLength(1));

    await expectLater(
      plans.prepare(
        move('late', original.mission.id, '2026-11-10'),
        scope: scope,
      ),
      throwsArgumentError,
    );
    await expectLater(
      plans.prepare(
        move('foreign', foreign.mission.id, '2026-11-01'),
        scope: scope,
      ),
      throwsArgumentError,
    );
    expect(
      (await missions.findDetail(
        missionId: original.mission.id,
      ))!.schedule.scheduledDate,
      '2026-10-30',
    );
  });

  test('planningReview 覆盖全部任务：完整 total、分页游标与计数不受 20 条截断', () async {
    final goal = goals.prepareCreation(title: '大目标');
    await goals.create(goal);
    for (var index = 0; index < 22; index++) {
      final detail = await seedMission(goalId: goal.id, title: '任务 $index');
      await finishMission(detail);
    }

    final first = await review(goal.id, limit: 10);
    final recent = first['recentEnded'] as Map;
    final counts = first['counts'] as Map;
    expect(await missions.reader.findForGoal(goal.id), hasLength(22));
    expect(recent['total'], 22);
    expect(recent['items'] as List, hasLength(10));
    expect(recent['nextOffset'], 10);
    expect(recent['truncated'], isTrue);
    expect(counts['completed'], 22);
    expect(counts['pendingEvidence'], 0);
    expect(counts['missingAnalysis'], 22);

    final second = await review(goal.id, offset: 10, limit: 10);
    expect((second['recentEnded'] as Map)['nextOffset'], 20);
    final third = await review(goal.id, offset: 20, limit: 10);
    final lastPage = third['recentEnded'] as Map;
    expect(lastPage['items'] as List, hasLength(2));
    expect(lastPage['nextOffset'], isNull);
    expect(lastPage['truncated'], isFalse);
    expect(lastPage['total'], 22);
  });

  test('待补材料计入 pendingEvidence，未来任务不计入评价缺失', () async {
    final goal = goals.prepareCreation(title: '材料目标');
    await goals.create(goal);
    await finishMission(await seedMission(goalId: goal.id, title: '自报完成'));
    final pending = await seedMission(
      goalId: goal.id,
      title: '需要材料',
      verificationPolicy: VerificationPolicy.requiredEvidence,
      verificationCriteria: '提交完成材料',
      evidenceDeadlineAt: now.add(const Duration(days: 1)),
    );
    await finishMission(pending);
    await seedMission(goalId: goal.id, title: '未来任务', date: '2026-11-02');

    final page = await review(goal.id);
    final counts = page['counts'] as Map;
    expect(counts['completed'], 2);
    expect(counts['pendingEvidence'], 1);
    // 只有两个已结束任务缺评价；未来任务尚未触发分析。
    expect(counts['missingAnalysis'], 2);
    expect((page['recentEnded'] as Map)['total'], 2);
    final future = page['future'] as Map;
    expect(future['total'], 1);
    expect(((future['items'] as List).single as Map)['title'], '未来任务');
  });

  test('范围被同目标普通引用清空后，编辑仍按快照窗口拒绝越界并在窗口内提交回读', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final model = ScriptedModel([
      (_) => toolResponse('plan', 'mission', { 'method': 'post', 'scope': 'plan',
        'title': '下一周安排',
        'items': [createItem('i1', '2026-10-31', goalId: goal.id)],
        'basis': basis(goal.id),
      }),
      (_) => textResponse('已保存。'),
    ]);
    final assistant = await buildController(model);
    await assistant.beginGoalPlanning(goal.id);
    final sending = assistant.send('安排下一周');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;

    await assistant.openGoalReference(goal.id);
    expect(assistant.planningScope, isNull);

    final outside = AssistantScheduleService.rows(operation.input);
    outside.first['scheduledDate'] = '2026-11-20';
    expect(
      assistant.updateProposal(operation.callId, {
        ...operation.input,
        'items': outside,
      }),
      contains('超出规划窗口'),
    );

    final inside = AssistantScheduleService.rows(operation.input);
    inside.first['scheduledDate'] = '2026-11-02';
    expect(
      assistant.updateProposal(operation.callId, {
        ...operation.input,
        'items': inside,
      }),
      isNull,
    );
    expect(await assistant.refreshPlanPreview(operation.callId), isNull);
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    expect(operation.status, AssistantOperationStatus.succeeded);
    final saved = (await missions.reader.findForGoal(goal.id)).single;
    expect(saved.schedule.scheduledDate, '2026-11-02');
    final basisJson = jsonDecode(operation.output!) as Map<String, Object?>;
    expect((basisJson['planningBasis'] as Map)['mode'], 'rolling');
  });

  test('确认前评价被重新分析时，提交路径拒绝过期依据且零写入', () async {
    final goal = goals.prepareCreation(title: '评价目标');
    await goals.create(goal);
    final done = await seedMission(goalId: goal.id, title: '已完成任务');
    final finished = await finishMission(done);
    await writeAnalysis(finished.mission.id, version: 1);

    final model = ScriptedModel([
      (_) => toolResponse('plan', 'mission', { 'method': 'post', 'scope': 'plan',
        'title': '依据评价的安排',
        'items': [createItem('i1', '2026-10-31', goalId: goal.id)],
        'basis': {
          'goalId': goal.id,
          'reviewMissionIds': [finished.mission.id],
          'analysisVersions': {finished.mission.id: 1},
        },
      }),
      (_) => textResponse('计划未保存。'),
    ]);
    final assistant = await buildController(model);
    await assistant.beginGoalPlanning(goal.id);
    final sending = assistant.send('根据评价安排下一周');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;
    expect(await db.select(db.missions).get(), hasLength(1));

    await writeAnalysis(finished.mission.id, version: 2);
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    expect(operation.error, 'planning_basis_stale');
    expect(operation.status, AssistantOperationStatus.failed);
    expect(await db.select(db.missions).get(), hasLength(1));
  });

  test('getPlanningReview 目标不存在按 not_found 拒绝而非返回空事实', () async {
    final model = ScriptedModel([
      (_) => toolResponse('review', 'goal', { 'method': 'get', 'scope': 'review',
        'goalId': 'missing-goal',
      }),
      (_) => textResponse('目标不存在。'),
    ]);
    final assistant = await buildController(model);
    await assistant.send('读取规划进展');
    final operation = assistant.operations.single;
    expect(operation.error, 'not_found');
    expect(operation.status, AssistantOperationStatus.failed);
  });
}
