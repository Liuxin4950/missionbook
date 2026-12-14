import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_supervision.dart';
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
  late DateTime now;
  AssistantController? controller;
  AssistantSupervision? supervision;

  setUp(() {
    now = DateTime.utc(2026, 10, 29, 1);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    controller = null;
    supervision = null;
  });

  tearDown(() async {
    supervision?.close();
    await controller?.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<AssistantController> buildAssistant() async {
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      clock: () => now,
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    supervision = AssistantSupervision(assistant, missions, now: () => now);
    return assistant;
  }

  Future<MissionDetail> runningMission({
    required String title,
    int plannedDurationMinutes = 30,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: plannedDurationMinutes,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    return detail;
  }

  test('正在执行的自选任务也进入监督，并把提醒写进引用会话', () async {
    final base = await runningMission(title: '写周报');
    final assistant = await buildAssistant();

    final notice = await supervision!.observe((
      id: 'video',
      label: '短视频',
      seconds: 300,
    ), isCurrent: () async => true);

    expect(notice, isNotNull);
    expect(notice!.missionId, base.mission.id);
    expect(notice.sessionId, isNotEmpty);
    expect(notice.message, contains('写周报'));
    final conversation = assistant.conversations
        .where((item) => item.id == notice.sessionId)
        .single;
    expect(conversation.missionId, base.mission.id);
    expect(
      assistant.conversations.any((item) => item.title == '主动提醒'),
      isFalse,
    );
  });

  test('回到任务后同一执行周期内不再重复提醒', () async {
    await runningMission(title: '写周报');
    await buildAssistant();

    final first = await supervision!.observe((
      id: 'video',
      label: '短视频',
      seconds: 300,
    ), isCurrent: () async => true);
    expect(first, isNotNull);

    supervision!.dismiss(onlyLater: false);
    now = now.add(const Duration(minutes: 5));
    final again = await supervision!.observe((
      id: 'game',
      label: '游戏',
      seconds: 300,
    ), isCurrent: () async => true);

    expect(again, isNull);
  });
}
