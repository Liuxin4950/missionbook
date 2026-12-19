import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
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
  late List<String> prompts;
  late String modelResponse;
  late AssistantPersona persona;
  late bool busy;
  final now = DateTime.utc(2026, 10, 29, 0);
  final nowMs = now.millisecondsSinceEpoch;

  setUp(() {
    prompts = [];
    modelResponse = '{"question":"先处理哪一步？","quickReplies":["继续","稍后"]}';
    persona = const AssistantPersona();
    busy = false;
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
        loadPersona: () async => persona,
        model: (prompt, {bool json = false}) async {
          prompts.add(prompt);
          return modelResponse;
        },
        clock: () => now,
      ),
      mainBusy: () => busy,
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

  test('同一执行周期 PAUSE>=2 入箱去重并经规划器评估生成 recover', () async {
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

    final pending = await store.list(statuses: {ProactiveInboxStatus.pending});
    expect(pending, hasLength(1));
    expect(pending.single.id, '${detail.mission.id}:stuck:$startId');
    expect(pending.single.kind, ProactiveInboxKind.recover);
    expect(pending.single.expiresAt, nowMs + 2 * 60 * 60 * 1000);

    busy = true;
    await orchestrator.start();
    busy = false;
    await orchestrator.kick();
    expect(prompts, hasLength(1));
    expect(prompts.single, contains('execution_stuck'));

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    final item = items.single;
    expect(item.id, '${detail.mission.id}:stuck:$startId');
    expect(item.kind, ProactiveInboxKind.recover);
    expect(item.question, '先处理哪一步？');
    expect(item.quickReplies, ['继续', '稍后']);
    expect(item.expiresAt, nowMs + 2 * 60 * 60 * 1000);
  });

  test('材料临近截止按任务+截止时刻只入箱一次并经规划器评估', () async {
    final detail = await createMission('需要材料');
    final deadline = now.add(const Duration(minutes: 20));

    await orchestrator.onEvidenceNearDeadline(detail.mission.id, deadline);
    await orchestrator.onEvidenceNearDeadline(detail.mission.id, deadline);

    final pending = await store.list(statuses: {ProactiveInboxStatus.pending});
    expect(pending, hasLength(1));
    expect(
      pending.single.id,
      '${detail.mission.id}:evidence:${deadline.millisecondsSinceEpoch}',
    );
    expect(pending.single.kind, ProactiveInboxKind.recover);

    busy = true;
    await orchestrator.start();
    busy = false;
    await orchestrator.kick();
    expect(prompts, hasLength(1));
    expect(prompts.single, contains('evidence_near_deadline'));

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    expect(
      items.single.id,
      '${detail.mission.id}:evidence:${deadline.millisecondsSinceEpoch}',
    );
    expect(items.single.question, '先处理哪一步？');
    expect(items.single.quickReplies, ['继续', '稍后']);
  });

  test('失败事实只入箱一次并经规划器评估材料超时 recover', () async {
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

    final pending = await store.list(statuses: {ProactiveInboxStatus.pending});
    expect(pending, hasLength(1));
    expect(
      pending.single.id,
      '${detail.mission.id}:evidence-failed:${detail.lastSequence}',
    );
    expect(pending.single.kind, ProactiveInboxKind.recover);

    busy = true;
    await orchestrator.start();
    busy = false;
    await orchestrator.kick();
    expect(prompts, hasLength(1));
    expect(prompts.single, contains('evidence_failed'));

    final items = await store.list(statuses: {ProactiveInboxStatus.ready});
    expect(items, hasLength(1));
    expect(
      items.single.id,
      '${detail.mission.id}:evidence-failed:${detail.lastSequence}',
    );
    expect(items.single.question, '先处理哪一步？');
  });

  test('自定义静默角色下主动信号返回 none 后直接过期', () async {
    persona = const AssistantPersona(
      customMode: true,
      roleMarkdown: '# 倾听者\n除非用户主动提问，否则保持安静，不要主动打扰。',
    );
    modelResponse = '{"decision":"none","question":"","quickReplies":[]}';
    final detail = await createMission('静默测试');
    final deadline = now.add(const Duration(minutes: 20));

    await orchestrator.onEvidenceNearDeadline(detail.mission.id, deadline);
    busy = true;
    await orchestrator.start();
    busy = false;
    await orchestrator.kick();

    expect(prompts, hasLength(1));
    expect(prompts.single, contains('先检查角色正文是否明确承担此类主动跟进'));
    expect(await store.list(statuses: {ProactiveInboxStatus.ready}), isEmpty);
    expect(
      await store.list(statuses: {ProactiveInboxStatus.expired}),
      hasLength(1),
    );
  });
}
