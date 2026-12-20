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

class _GatedModel implements AgentModel {
  final started = Completer<void>();
  final release = Completer<void>();
  ModelRequest? request;

  @override
  Future<ModelResponse> complete(
    ModelRequest value,
    CancellationToken cancellation,
  ) async {
    request = value;
    if (!started.isCompleted) started.complete();
    await cancellation.wait(release.future);
    return textResponse('已开始推进');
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
    controller?.dispose();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  test('目标消息创建持续目标并以用户原文作为首轮消息', () async {
    final model = _GatedModel();
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => DateTime.utc(2026, 12, 21),
    );
    controller = assistant;
    await assistant.initialize();
    assistant.saveDraft(assistant.draftKey, '写完十章小说并制作阅读器');

    final sending = assistant.sendDraftAsPlanningGoal();
    await model.started.future.timeout(const Duration(seconds: 2));

    expect(assistant.activePlanningGoal?.objective, '写完十章小说并制作阅读器');
    expect(assistant.activePlanningGoalArmed, isTrue);
    final userMessages = assistant.transcript.whereType<UserMessage>().toList();
    expect(userMessages.last.text, '写完十章小说并制作阅读器');
    expect(model.request!.messages.last.text, contains('写完十章小说并制作阅读器'));
    expect(
      model.request!.messages.last.text,
      isNot(contains('持续目标自动续轮')),
    );

    await assistant.pausePlanningGoal();
    model.release.complete();
    await sending.timeout(const Duration(seconds: 2));
  });
}
