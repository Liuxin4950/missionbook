import 'dart:async';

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

class _StagedModel implements AgentModel {
  _StagedModel(this._respond);
  final Future<ModelResponse> Function(int call, CancellationToken cancellation)
  _respond;
  final requests = <ModelRequest>[];
  int _calls = 0;
  int get calls => _calls;

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) {
    requests.add(request);
    return _respond(_calls++, cancellation);
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  AssistantController? controller;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
  });

  tearDown(() async {
    await controller?.close();
    controller = null;
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  AssistantController makeController(AgentModel model) {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      resumeGrace: const Duration(milliseconds: 20),
      clock: () => DateTime.utc(2026, 12, 21),
    );
    controller = result;
    return result;
  }

  Future<void> waitFor(bool Function() condition) async {
    for (var attempt = 0; attempt < 400; attempt++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待持续目标状态超时');
  }

  test('回前台连接无进展时活跃持续目标不被暂停并自动续跑', () async {
    final first = Completer<ModelResponse>();
    final second = Completer<ModelResponse>();
    final model = _StagedModel((call, cancellation) {
      if (call == 0) return cancellation.wait(first.future);
      if (call == 1) return cancellation.wait(second.future);
      return Future.value(textResponse('不应继续'));
    });
    final assistant = makeController(model);
    await assistant.initialize();
    assistant.saveDraft(assistant.draftKey, '写完一本小说');

    final sending = assistant.sendDraftAsPlanningGoal();
    await waitFor(() => model.calls == 1);
    assistant.setForeground(false);
    assistant.setForeground(true);
    await sending.timeout(const Duration(seconds: 2));
    await waitFor(() => model.calls >= 2);

    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.active);
    expect(assistant.activePlanningGoalArmed, isTrue);
    expect(assistant.isRunning, isTrue);
    expect(assistant.errorMessage, isNull);

    await assistant.pausePlanningGoal();
    second.complete(textResponse('不应发送'));
    await waitFor(() => !assistant.isRunning);
    expect(assistant.activePlanningGoal?.phase, PlanningGoalPhase.paused);
  });

  test('连接看门狗中断后自动续跑并继续推进目标直至预算封顶', () async {
    final first = Completer<ModelResponse>();
    final model = _StagedModel((call, cancellation) {
      if (call == 0) return cancellation.wait(first.future);
      return Future.value(textResponse('续跑完成'));
    });
    final assistant = makeController(model);
    await assistant.initialize();
    await assistant.createPlanningGoal(
      objective: '写完一本小说',
      maxGoalRounds: 1,
      startImmediately: false,
    );

    final sending = assistant.send('开始');
    await waitFor(() => model.calls == 1);
    assistant.setForeground(false);
    assistant.setForeground(true);
    await sending.timeout(const Duration(seconds: 2));
    await waitFor(
      () => assistant.activePlanningGoal?.phase == PlanningGoalPhase.blocked,
    );

    expect(model.calls, 3);
    expect(
      assistant.transcript.whereType<UserMessage>().last.text,
      contains('持续目标自动续轮'),
    );
    expect(assistant.errorMessage, isNull);
  });
}
