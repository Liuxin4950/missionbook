import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  AssistantController? controller;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
  });

  tearDown(() async {
    await controller?.close();
    controller = null;
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  AssistantController makeController(
    AgentModel model, {
    PlanningScheduleService? planningSchedules,
  }) {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      planningSchedules: planningSchedules,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    controller = result;
    return result;
  }

  Future<void> waitFor(bool Function() condition) async {
    for (var attempt = 0; attempt < 200; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待持续目标状态超时');
  }

  test('planningGoal update 经授权准备后保留 method 并成功写入步骤', () async {
    final model = ScriptedModel([
      (_) => toolResponse('goal-update', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '写大纲与设定', 'status': 'done'},
          {'id': 's2', 'title': '写第 1 章', 'status': 'inProgress'},
        ],
      }),
      (_) => textResponse('已同步步骤'),
      (_) => textResponse('继续推进'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
      steps: const [
        PlanningGoalStep(id: 's1', title: '写大纲与设定'),
        PlanningGoalStep(id: 's2', title: '写第 1 章'),
      ],
    );

    await assistant.send('开始执行');
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    final goal = assistant.activePlanningGoal!;
    expect(goal.steps.map((step) => step.status), [
      PlanningGoalStepStatus.done,
      PlanningGoalStepStatus.inProgress,
    ]);
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );
  });

  test('planningGoal update 在标准权限确认后保留 method 并成功写入', () async {
    settings.permissionMode = AssistantPermissionMode.standard;
    final model = ScriptedModel([
      (_) => toolResponse('goal-update-confirm', 'planningGoal', {
        'method': 'update',
        'steps': [
          {'id': 's1', 'title': '写大纲与设定', 'status': 'done'},
        ],
      }),
      (_) => textResponse('已同步步骤'),
      (_) => textResponse('继续推进'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
      steps: const [PlanningGoalStep(id: 's1', title: '写大纲与设定')],
    );

    final sending = assistant.send('开始执行');
    await waitFor(
      () => assistant.operations.any(
        (op) =>
            op.callId == 'goal-update-confirm' &&
            op.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(assistant.operations.single.isWrite, isTrue);
    expect(assistant.confirmProposal('goal-update-confirm'), isNull);
    await sending;
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    expect(
      assistant.activePlanningGoal!.steps.single.status,
      PlanningGoalStepStatus.done,
    );
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
  });

  test('planningGoal verify 经授权准备后保留 method 与 scope 并通过验收', () async {
    final model = ScriptedModel([
      (_) => toolResponse('goal-verify', 'planningGoal', {
        'method': 'post',
        'scope': 'verify',
        'evidenceSummary': '已读取《大纲与设定.md》并核对章节和字数，全部步骤完成。',
      }),
      (_) => textResponse('验收已提交'),
    ]);
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '完成交付',
      maxGoalRounds: 1,
      startImmediately: false,
    );

    await assistant.send('提交验收');

    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.complete);
    expect(assistant.activePlanningGoalArmed, isFalse);
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
    expect(result.text, contains('"verified":true'));
  });

  test('planningSchedule 写入经授权准备后保留 method 并创建定时任务', () async {
    settings.permissionMode = AssistantPermissionMode.full;
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    await schedules.start();
    addTearDown(schedules.dispose);
    final model = ScriptedModel([
      (_) => toolResponse('schedule-create', 'planningSchedule', {
        'method': 'post',
        'title': '每日写作提醒',
        'prompt': '继续写小说',
        'kind': 'daily',
        'hour': 20,
      }),
      (_) => textResponse('已创建定时任务'),
    ]);
    final assistant = makeController(model, planningSchedules: schedules);
    await assistant.initialize();

    await assistant.send('创建每日提醒');

    expect(schedules.tasks, hasLength(1));
    expect(schedules.tasks.single.title, '每日写作提醒');
    final result = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(result.errorCode, isNull);
  });
}
