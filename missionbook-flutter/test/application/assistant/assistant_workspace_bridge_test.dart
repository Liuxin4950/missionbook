
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_supervision.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/assistant_workspace_bridge.dart';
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  late AssistantController assistant;
  late AssistantSupervision supervision;
  AssistantWorkspaceBridge? bridge;
  final now = DateTime.utc(2026, 10, 29, 1);

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
    assistant = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
      clock: () => now,
    );
    await assistant.initialize();
    supervision = AssistantSupervision(assistant, missions, now: () => now);
  });

  tearDown(() async {
    bridge?.detach();
    bridge = null;
    supervision.close();
    await assistant.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<Object?> dispatch(String method, Map<String, Object?> args) async {
    final message = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, {'generation': bridge!.generation, ...args}),
    );
    ByteData? reply;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          AssistantWorkspaceBridge.channel.name,
          message,
          (data) => reply = data,
        );
    return reply == null
        ? null
        : const StandardMethodCodec().decodeEnvelope(reply!);
  }

  Future<MissionDetail> runningMission() async {
    final request = missions.prepareCreation(
      title: '整理材料',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.start,
      ),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    return detail;
  }

  test('我卡住了：打开任务引用会话并发出求助消息', () async {
    // 未配置模型凭据时发送会被拒绝，测试只验证会话切到任务引用并返回快照。
    settings.credentials.clear();
    final detail = await runningMission();
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    final snapshot = await dispatch('helpStuck', {
      'missionId': detail.mission.id,
    }) as Map;

    expect(assistant.reference?.type, AssistantReferenceType.mission);
    expect(assistant.reference?.id, detail.mission.id);
    expect(snapshot['key'], isNotNull);
  });

  test('回到任务与 5 分钟后再提醒只关闭提示，不改变会话', () async {
    await runningMission();
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();
    final sessionId = assistant.currentSessionId;

    expect(await dispatch('returnToTask', const {}), isNull);
    expect(await dispatch('dismissNotice', const {'later': true}), isNull);

    expect(assistant.currentSessionId, sessionId);
    expect(assistant.reference, isNull);
  });
}