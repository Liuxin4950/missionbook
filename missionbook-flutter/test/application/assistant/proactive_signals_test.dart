import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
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
  late ProactiveInboxStore store;
  late ProactiveOrchestrator orchestrator;
  final now = DateTime.utc(2026, 10, 29, 0);
  final nowMs = now.millisecondsSinceEpoch;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    store = DriftProactiveInboxStore(db);
    orchestrator = ProactiveOrchestrator(
      store: store,
      missions: missions,
      goals: goals,
      planner: ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async =>
            '{"question":"先处理哪一步？","quickReplies":["继续","稍后"]}',
        clock: () => now,
      ),
      mainBusy: () => false,
      clock: () => now,
      consumeInterval: const Duration(hours: 1),
      maintenanceInterval: const Duration(hours: 1),
    );
  });

  tearDown(() async {
    await orchestrator.dispose();
    await store.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<MissionDetail> createMission(String title) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<MissionDetail> execute(
    MissionDetail detail,
    ExecutionEventType type,
  ) async {
    await missions.execute(
      missions.prepareExecution(detail: detail, type: type),
    );
    return (await missions.findDetail(missionId: detail.mission.id))!;
  }

  test('同一执行周期 PAUSE>=2 生成一次 recover 并去重', () async {
    var detail = await createMission('卡住的任务');
    detail = await execute(detail, ExecutionEventType.start);
    detail = await execute(detail, ExecutionEventType.pause);
    detail = await execute(detail, ExecutionEventType.resume);
    detail = await execute(detail, ExecutionEventType.pause);
    final startId = detail.events
        .firstWhere((event) => event.type == ExecutionEventType.start)
        .id;

    await orchestrator.onExecutionChanged(detail.mission.id);
    await orchestrator.onExecutionChanged(detail.mission.id);

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    final item = items.single;
    expect(item.id, '${detail.mission.id}:stuck:$startId');
    expect(item.kind, ProactiveInboxKind.recover);
    expect(item.question, contains('暂停/延长多次'));
    expect(item.quickReplies, hasLength(3));
    expect(item.expiresAt, nowMs + 2 * 60 * 60 * 1000);
  });

  test('材料临近截止按任务+截止时刻只入箱一次', () async {
    final detail = await createMission('需要材料');
    final deadline = now.add(const Duration(minutes: 20));

    await orchestrator.onEvidenceNearDeadline(detail.mission.id, deadline);
    await orchestrator.onEvidenceNearDeadline(detail.mission.id, deadline);

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    expect(
      items.single.id,
      '${detail.mission.id}:evidence:${deadline.millisecondsSinceEpoch}',
    );
    expect(items.single.question, contains('不到 30 分钟'));
    expect(items.single.quickReplies, ['去补交材料', '让 AI 整理记录']);
  });

  test('失败事实生成一次材料超时 recover', () async {
    var detail = await createMission('材料超时');
    detail = await execute(detail, ExecutionEventType.start);
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: UserReportedResult.notCompleted,
        userReasonText: '时间不足',
      ),
    );
    detail = (await missions.findDetail(missionId: detail.mission.id))!;

    await orchestrator.onEvidenceFailed(detail.mission.id);
    await orchestrator.onEvidenceFailed(detail.mission.id);

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    expect(
      items.single.id,
      '${detail.mission.id}:evidence-failed:${detail.lastSequence}',
    );
    expect(items.single.question, contains('材料举证超时'));
  });
}
