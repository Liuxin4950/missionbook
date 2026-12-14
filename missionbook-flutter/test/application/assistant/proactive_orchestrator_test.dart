import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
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
import 'package:mission_book/domain/entities/record_entities.dart';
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
  final prompts = <String>[];
  var busy = false;
  var interrupted = false;
  var response = '{"question":"下一步继续吗？","quickReplies":["继续","稍后"]}';

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    prompts.clear();
    busy = false;
    interrupted = false;
    response = '{"question":"下一步继续吗？","quickReplies":["继续","稍后"]}';
  });

  tearDown(() async {
    await orchestrator.dispose();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  ProactiveOrchestrator build({
    ProactiveInboxStore? customStore,
    Duration maintenance = const Duration(hours: 1),
  }) {
    final actualStore = customStore ?? (store = DriftProactiveInboxStore(db));
    return orchestrator = ProactiveOrchestrator(
      store: actualStore,
      missions: missions,
      goals: goals,
      planner: ProactivePlanner(
        missions: missions,
        goals: goals,
        unifiedReader: DriftUnifiedReader(db),
        model: (prompt, {bool json = false}) async {
          prompts.add(prompt);
          if (interrupted) throw const AnalysisInterrupted();
          return response;
        },
        clock: () => now,
      ),
      mainBusy: () => busy,
      clock: () => now,
      consumeInterval: const Duration(hours: 1),
      maintenanceInterval: maintenance,
    );
  }

  Future<MissionDetail> finishMission(
    String title, {
    String? goalId,
    UserReportedResult report = UserReportedResult.completed,
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: goalId == null
          ? const MissionOwnership()
          : MissionOwnership(goalId: goalId),
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: report,
        userReasonText: report == UserReportedResult.notCompleted
            ? '时间不足'
            : null,
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  AnalysisWork work(String missionId, int version) =>
      AnalysisWork(AnalysisScope.mission, missionId, version, false);

  Future<void> waitFor(Future<bool> Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (await predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待主动编排超时');
  }

  test('评价发布入箱：无目标完成的任务路由为 review 并生成 ready', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 3));

    final item = (await store.findById('${detail.mission.id}:3:review'))!;
    expect(item.kind, ProactiveInboxKind.review);
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.question, '下一步继续吗？');
    expect(item.quickReplies, ['继续', '稍后']);
    expect(item.analysisVersion, 3);
    expect(prompts, hasLength(1));
  });

  test('有目标完成的任务路由为 plan 并保存草案', () async {
    final goal = goals.prepareCreation(title: '长期目标');
    await goals.create(goal);
    final detail = await finishMission('目标任务', goalId: goal.id);
    response =
        '{"question":"继续下一段吗？","quickReplies":["继续"],'
        '"draftPlan":{"title":"下一段计划","items":['
        '{"itemId":"i1","kind":"CREATE","scheduledDate":"2026-10-30"}]}}';
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 1));

    final item = (await store.findById('${detail.mission.id}:1:plan'))!;
    expect(item.kind, ProactiveInboxKind.plan);
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.draftPlanJson, isNotNull);
  });

  test('未完成的任务路由为 recover', () async {
    final detail = await finishMission(
      '未完成任务',
      report: UserReportedResult.notCompleted,
    );
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 2));

    final item = (await store.findById('${detail.mission.id}:2:recover'))!;
    expect(item.kind, ProactiveInboxKind.recover);
    expect(item.status, ProactiveInboxStatus.ready);
  });

  test('同一版本重复发布只保留一条待办', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 4));
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 4));

    expect(await store.list(), hasLength(1));
  });

  test('主会话忙时不 claim，空闲后 kick 继续', () async {
    final detail = await finishMission('完成目标');
    busy = true;
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 5));
    expect(
      (await store.findById('${detail.mission.id}:5:review'))!.status,
      ProactiveInboxStatus.pending,
    );
    expect(prompts, isEmpty);

    busy = false;
    await orchestrator.kick();
    expect(
      (await store.findById('${detail.mission.id}:5:review'))!.status,
      ProactiveInboxStatus.ready,
    );
  });

  test('start 恢复遗留 generating 并重新生成', () async {
    final detail = await finishMission('完成目标');
    final inbox = DriftProactiveInboxStore(db);
    await inbox.upsert(
      ProactiveInboxDraft(
        id: 'legacy',
        kind: ProactiveInboxKind.review,
        missionId: detail.mission.id,
        goalId: null,
        analysisVersion: 1,
        dedupeKey: 'legacy',
      ),
      now: now.millisecondsSinceEpoch,
    );
    await inbox.claimNext(now: now.millisecondsSinceEpoch);
    expect(
      (await inbox.findById('legacy'))!.status,
      ProactiveInboxStatus.generating,
    );

    await build(customStore: inbox).start();
    await waitFor(
      () async =>
          (await inbox.findById('legacy'))!.status ==
          ProactiveInboxStatus.ready,
    );
    final item = (await inbox.findById('legacy'))!;
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.attempts, 2);
  });

  test('生成失败写入 failed 与可读错误，尝试次数受上限约束', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    await orchestrator.onAnalysisPublished(work(detail.mission.id, 6));
    await waitFor(
      () async =>
          (await store.findById('${detail.mission.id}:6:review'))!.status ==
          ProactiveInboxStatus.ready,
    );

    response = 'not json';
    await store.upsert(
      ProactiveInboxDraft(
        id: 'fail',
        kind: ProactiveInboxKind.review,
        missionId: detail.mission.id,
        goalId: null,
        analysisVersion: 2,
        dedupeKey: 'fail',
      ),
      now: now.millisecondsSinceEpoch,
    );
    await orchestrator.kick();
    final failed = (await store.findById('fail'))!;
    expect(failed.status, ProactiveInboxStatus.failed);
    expect(failed.error, isNotNull);
    expect(failed.attempts, 1);
    expect(failed.availableAt, greaterThan(now.millisecondsSinceEpoch));
  });

  test('生成被主会话中断时释放回 pending，不增加尝试次数', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    interrupted = true;
    await store.upsert(
      ProactiveInboxDraft(
        id: 'paused',
        kind: ProactiveInboxKind.review,
        missionId: detail.mission.id,
        goalId: null,
        analysisVersion: 2,
        dedupeKey: 'paused',
      ),
      now: now.millisecondsSinceEpoch,
    );
    await orchestrator.kick();
    final item = (await store.findById('paused'))!;
    expect(item.status, ProactiveInboxStatus.pending);
    expect(item.attempts, 1);
    expect(item.error, isNull);
  });

  test('任务删除后维护把非终态待办置为 expired', () async {
    final detail = await finishMission('完成目标');
    final orchestratorUnderTest = build(
      maintenance: const Duration(milliseconds: 10),
    );
    await orchestratorUnderTest.start();
    await store.upsert(
      ProactiveInboxDraft(
        id: 'orphan',
        kind: ProactiveInboxKind.review,
        missionId: 'missing-mission',
        goalId: null,
        analysisVersion: 1,
        dedupeKey: 'orphan',
      ),
      now: now.millisecondsSinceEpoch,
    );
    await waitFor(
      () async =>
          (await store.findById('orphan'))!.status ==
          ProactiveInboxStatus.expired,
    );
    expect(
      (await store.findById('orphan'))!.status,
      ProactiveInboxStatus.expired,
    );
    expect(detail.mission.id, isNotEmpty);
  });
}
