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

  Future<AssistantController> buildController() async {
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      clock: () => now,
      modelOverrides: const {},
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    return assistant;
  }

  Future<AssistantController> buildControllerWithModel(AgentModel model) async {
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

  Future<void> seedMission(String goalId, String date) async {
    final request = missions.prepareCreation(
      title: '任务',
      scheduledDate: date,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(request);
  }

  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待操作状态超时');
  }

  test('forWindow 用显式起点生成 7 个日历日窗口', () {
    final scope = AssistantPlanningScope.forWindow(
      goalId: 'g1',
      mode: AssistantPlanningMode.rolling,
      startDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
    );
    expect(scope.windowStartDate, '2026-10-29');
    expect(scope.windowEndDate, '2026-11-04');
    expect(scope.containsDate('2026-11-04'), isTrue);
    expect(scope.containsDate('2026-11-05'), isFalse);
  });

  test('addDays 按日历跨月推进', () {
    expect(
      AssistantPlanningScope.addDays('2026-10-30', 1, 'Asia/Shanghai'),
      '2026-10-31',
    );
    expect(
      AssistantPlanningScope.addDays('2026-10-31', 1, 'Asia/Shanghai'),
      '2026-11-01',
    );
  });

  test('滚动模式从现存任务最大排期 +1 天接续', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    await seedMission(goal.id, '2026-10-30');
    await seedMission(goal.id, '2026-11-01');

    final assistant = await buildController();
    await assistant.beginGoalPlanning(
      goal.id,
      mode: AssistantPlanningMode.rolling,
    );
    expect(assistant.planningScope!.windowStartDate, '2026-11-02');
    expect(assistant.planningScope!.windowEndDate, '2026-11-08');
  });

  test('无任务时滚动模式从今天起算', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);

    final assistant = await buildController();
    await assistant.beginGoalPlanning(
      goal.id,
      mode: AssistantPlanningMode.rolling,
    );
    expect(assistant.planningScope!.windowStartDate, '2026-10-29');
    expect(assistant.planningScope!.windowEndDate, '2026-11-04');
  });

  test('R2 容错：缺失评价的 review 任务不阻断 prepare', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    await seedMission(goal.id, '2026-10-30');
    final mission = (await missions.reader.findForGoal(goal.id)).single;

    final scope = AssistantPlanningScope.forWindow(
      goalId: goal.id,
      mode: AssistantPlanningMode.rolling,
      startDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
    );
    final draft = await plans.prepare({
      'title': '下一周计划',
      'items': [
        {
          'itemId': 'i1',
          'kind': 'CREATE',
          'title': '任务',
          'plannedMinutes': 30,
          'scheduledDate': '2026-10-31',
        },
      ],
      'basis': {
        'goalId': goal.id,
        'reviewMissionIds': [mission.mission.id],
        'analysisVersions': <String, int>{},
      },
    }, scope: scope);
    expect(draft.input['items'], hasLength(1));
  });

  test('planMissions CREATE 在 scope 下填充空 goalId 并提交回读', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final scope = AssistantPlanningScope.forWindow(
      goalId: goal.id,
      mode: AssistantPlanningMode.rolling,
      startDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
    );
    final draft = await plans.prepare({
      'title': '下一周计划',
      'items': [
        {
          'itemId': 'i1',
          'kind': 'CREATE',
          'title': '任务',
          'plannedMinutes': 30,
          'scheduledDate': '2026-10-31',
        },
      ],
      'basis': {
        'goalId': goal.id,
        'reviewMissionIds': <String>[],
        'analysisVersions': <String, int>{},
      },
    }, scope: scope);
    final item = (draft.input['items'] as List).single as Map;
    expect(item['goalId'], goal.id);
  });

  test('createMission 规划范围内第 8 天被 planning_scope 拒绝且零写入', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final model = ScriptedModel([
      (_) => toolResponse('call', 'mission', { 'method': 'post',
        'title': '第8天任务',
        'scheduledDate': '2026-11-05',
        'plannedMinutes': 30,
      }),
      (_) => textResponse('窗口外不创建。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    await assistant.send('创建任务');
    final operation = assistant.operations.single;
    expect(operation.error, 'planning_scope');
    expect(operation.status, AssistantOperationStatus.failed);
    expect(await missions.reader.findForGoal(goal.id), isEmpty);
  });

  test('createMission 规划范围内第 7 天成功且回读 goalId', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final model = ScriptedModel([
      (_) => toolResponse('call', 'mission', { 'method': 'post',
        'title': '第7天任务',
        'scheduledDate': '2026-11-04',
        'plannedMinutes': 30,
      }),
      (_) => textResponse('已创建。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    final sending = assistant.send('创建任务');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    final saved = (await missions.reader.findForGoal(goal.id)).single;
    expect(saved.mission.goalId, goal.id);
    expect(saved.schedule.scheduledDate, '2026-11-04');
  });

  test('createMission 显式其他目标被拒绝且零写入', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final other = goals.prepareCreation(title: '其它目标');
    await goals.create(other);
    final model = ScriptedModel([
      (_) => toolResponse('call', 'mission', { 'method': 'post',
        'title': '越权任务',
        'scheduledDate': '2026-10-31',
        'plannedMinutes': 30,
        'goalId': other.id,
      }),
      (_) => textResponse('不接受越权。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    await assistant.send('创建任务');
    final operation = assistant.operations.single;
    expect(operation.error, 'planning_scope');
    expect(await missions.reader.findForGoal(goal.id), isEmpty);
    expect(await missions.reader.findForGoal(other.id), isEmpty);
  });

  test('rescheduleMission 越窗被 planning_scope 拒绝', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    await seedMission(goal.id, '2026-10-30');
    final original = (await missions.reader.findForGoal(goal.id)).single;
    final model = ScriptedModel([
      (_) => toolResponse('move', 'mission', { 'method': 'update', 'scope': 'schedule',
        'missionId': original.mission.id,
        'scheduledDate': '2026-11-15',
      }),
      (_) => textResponse('拒绝越窗。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    await assistant.send('改期');
    final operation = assistant.operations.single;
    expect(operation.error, 'planning_scope');
    final saved = (await missions.findDetail(missionId: original.mission.id))!;
    expect(saved.schedule.scheduledDate, '2026-10-30');
  });

  test('rescheduleMission 窗内成功且回读新日期', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    await seedMission(goal.id, '2026-10-30');
    final original = (await missions.reader.findForGoal(goal.id)).single;
    final model = ScriptedModel([
      (_) => toolResponse('move', 'mission', { 'method': 'update', 'scope': 'schedule',
        'missionId': original.mission.id,
        'scheduledDate': '2026-11-01',
      }),
      (_) => textResponse('已改期。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    final sending = assistant.send('改期');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    final saved = (await missions.findDetail(missionId: original.mission.id))!;
    expect(saved.schedule.scheduledDate, '2026-11-01');
  });

  test('rescheduleMission 跨目标被 planning_scope 拒绝', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final other = goals.prepareCreation(title: '其它目标');
    await goals.create(other);
    await seedMission(other.id, '2026-10-30');
    final foreign = (await missions.reader.findForGoal(other.id)).single;
    final model = ScriptedModel([
      (_) => toolResponse('move', 'mission', { 'method': 'update', 'scope': 'schedule',
        'missionId': foreign.mission.id,
        'scheduledDate': '2026-11-01',
      }),
      (_) => textResponse('拒绝跨目标。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    await assistant.send('改期');
    final operation = assistant.operations.single;
    expect(operation.error, 'planning_scope');
    final saved = (await missions.findDetail(missionId: foreign.mission.id))!;
    expect(saved.schedule.scheduledDate, '2026-10-30');
  });

  test('编辑清空 goalId/goalNodeId 后仍写回当前目标', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final model = ScriptedModel([
      (_) => toolResponse('call', 'mission', { 'method': 'post',
        'title': '任务',
        'scheduledDate': '2026-11-04',
        'plannedMinutes': 30,
        'goalId': goal.id,
      }),
      (_) => textResponse('已创建。'),
    ]);
    final assistant = await buildControllerWithModel(model);
    await assistant.beginGoalPlanning(goal.id, windowStartDate: '2026-10-29');

    final sending = assistant.send('创建任务');
    await waitFor(
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final operation = assistant.operations.single;
    final edited = Map<String, Object?>.from(operation.input)
      ..remove('goalId')
      ..remove('goalNodeId');
    expect(assistant.updateProposal(operation.callId, edited), isNull);
    expect(assistant.confirmProposal(operation.callId), isNull);
    await sending;

    final saved = (await missions.reader.findForGoal(goal.id)).single;
    expect(saved.mission.goalId, goal.id);
  });
}
