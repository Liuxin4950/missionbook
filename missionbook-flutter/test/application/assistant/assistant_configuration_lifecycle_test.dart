import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

/// 在运行时已经构建、会话列表尚未读取成功时失败，并记录当时的运行时实例。
class _FailingListStore extends DriftSessionStore {
  _FailingListStore(super.database);
  AssistantController? controller;
  AgentRuntime? captured;
  bool fail = true;

  @override
  Future<List<AssistantConversationSummary>> listConversations() async {
    if (fail) {
      fail = false;
      captured = assistantRuntimeForTesting(controller!);
      throw StateError('模拟会话列表读取失败');
    }
    return super.listConversations();
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  late _FailingListStore sessionStore;
  AssistantController? controller;
  final now = DateTime.utc(2026, 12, 7, 4);

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
    sessionStore = _FailingListStore(database);
  });

  tearDown(() async {
    await controller?.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  test('首次初始化失败后关闭旧运行时，重试不会沿用旧实例', () async {
    final model = ScriptedModel([(_) => textResponse('回答')]);
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: sessionStore,
      settingsStore: settings,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
      clock: () => now,
    );
    controller = result;
    sessionStore.controller = result;

    await result.initialize();
    expect(result.errorMessage, isNotNull);

    final oldRuntime = sessionStore.captured;
    expect(oldRuntime, isNotNull);
    // 失败后旧运行时已释放，不留给下次初始化覆盖。
    expect(assistantRuntimeForTesting(result), isNull);
    // 旧运行时已经关闭：再创建会话会直接报“已关闭”而不是继续占用资源。
    await expectLater(oldRuntime!.createSession(), throwsStateError);

    await result.initialize();
    expect(result.initialized, isTrue);
    expect(result.errorMessage, isNull);
    expect(assistantRuntimeForTesting(result), isNotNull);
  });
}
