import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/proactive_orchestrator.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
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
  var now = DateTime.utc(2026, 10, 29, 0);
  final prompts = <String>[];
  var busy = false;
  var interrupted = false;
  var waitingForModel = false;
  Completer<String>? modelGate;
  var response = '{"question":"下一步继续吗？","quickReplies":["继续","稍后"]}';

  setUp(() {
    now = DateTime.utc(2026, 10, 29, 0);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    prompts.clear();
    busy = false;
    interrupted = false;
    waitingForModel = false;
    modelGate = null;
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
          final gate = modelGate;
          if (gate != null) {
            waitingForModel = true;
            return gate.future;
          }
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

  Future<MissionDetail> createFlexibleMission(
    String title, {
    required String scheduledDate,
    String timeZone = 'Asia/Shanghai',
  }) async {
    final request = missions.prepareCreation(
      title: title,
      scheduledDate: scheduledDate,
      timeZone: timeZone,
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<void> waitFor(Future<bool> Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (await predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待主动编排超时');
  }

  // 与生产路径相同，发布评价的事务负责入箱，回调只负责唤醒。
  Future<AnalysisWork> publish(MissionDetail detail) async {
    final analysis = DriftAnalysisStore(db, clock: () => now);
    final work = (await analysis.claim())!;
    expect(work.id, detail.mission.id);
    expect(await analysis.publish(work, '已复盘', const [], 100), isTrue);
    await orchestrator.onAnalysisPublished(work);
    return work;
  }

  Future<ProactiveInboxItem> publishedItem(
    MissionDetail detail, {
    ProactiveInboxStatus status = ProactiveInboxStatus.ready,
  }) async {
    final work = await publish(detail);
    await waitFor(
      () async => (await store.list()).any(
        (item) => item.status == status && item.analysisVersion == work.version,
      ),
    );
    final item = (await store.list()).singleWhere((i) => i.status == status);
    expect(item.analysisVersion, work.version);
    expect(item.context?['boundAnalysisVersions'], {work.id: work.version});
    return item;
  }

  test('评价发布入箱：无目标完成的任务路由为 review 并生成 ready', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    final item = await publishedItem(detail);
    expect(item.kind, ProactiveInboxKind.review);
    expect(item.status, ProactiveInboxStatus.ready);
    expect(item.question, '下一步继续吗？');
    expect(item.quickReplies, ['继续', '稍后']);
    expect(prompts, hasLength(1));
  });

  test('启动对账发现没有 START 记录的跨日自选任务', () async {
    final request = missions.prepareCreation(
      title: '昨天计划但没有开始记录',
      scheduledDate: '2026-10-28',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    busy = true;

    await build().start();

    final items = await store.list();
    expect(items, hasLength(1));
    expect(items.single.kind, ProactiveInboxKind.recover);
    expect(items.single.missionId, request.mission.id);
    expect(items.single.status, ProactiveInboxStatus.pending);
    expect(items.single.attempts, 0);
    expect(prompts, isEmpty);
  });

  test('晚间待办跨日失效，次晨按新触发阶段只创建一条', () async {
    now = DateTime.utc(2026, 10, 28, 13, 30);
    final detail = await createFlexibleMission(
      '晚间后跨日的任务',
      scheduledDate: '2026-10-28',
    );
    busy = true;
    await build().start();
    final evening = FlexibleFollowUpIdentity(
      missionId: detail.mission.id,
      scheduleId: detail.schedule.id,
      stage: FlexibleFollowUpStage.evening,
    );
    final eveningItem = (await store.findById(evening.id))!;
    expect(eveningItem.status, ProactiveInboxStatus.pending);
    final originalExpiry = eveningItem.expiresAt;

    now = DateTime.utc(2026, 10, 29, 0);
    await orchestrator.onForegroundResumed();

    final morning = FlexibleFollowUpIdentity(
      missionId: detail.mission.id,
      scheduleId: detail.schedule.id,
      stage: FlexibleFollowUpStage.morning,
    );
    expect(
      (await store.findById(evening.id))!.status,
      ProactiveInboxStatus.expired,
    );
    final morningItem = (await store.findById(morning.id))!;
    expect(morningItem.status, ProactiveInboxStatus.pending);
    expect(await store.list(), hasLength(2));

    final createdAt = morningItem.createdAt;
    await orchestrator.onForegroundResumed();
    expect((await store.findById(morning.id))!.createdAt, createdAt);
    expect((await store.findById(evening.id))!.expiresAt, originalExpiry);
    expect(await store.list(), hasLength(2));
  });

  test('排期变更对账使旧版本跟进失效', () async {
    now = DateTime.utc(2026, 10, 28, 13, 30);
    final detail = await createFlexibleMission(
      '需要改期的任务',
      scheduledDate: '2026-10-28',
    );
    busy = true;
    await build().start();
    final identity = FlexibleFollowUpIdentity(
      missionId: detail.mission.id,
      scheduleId: detail.schedule.id,
      stage: FlexibleFollowUpStage.evening,
    );
    expect(
      (await store.findById(identity.id))!.status,
      ProactiveInboxStatus.pending,
    );

    await missions.edit(
      original: detail,
      input: MissionEditInput(
        title: detail.mission.title,
        objective: detail.executionPlan.objective,
        scheduledDate: '2026-10-30',
        plannedDurationMinutes: detail.schedule.plannedDurationMinutes,
        timePolicy: TimePolicy.flexible,
      ),
    );
    await waitFor(
      () async =>
          (await store.findById(identity.id))!.status ==
          ProactiveInboxStatus.expired,
    );

    expect(
      (await store.findById(identity.id))!.status,
      ProactiveInboxStatus.expired,
    );
    expect(await store.list(statuses: {ProactiveInboxStatus.pending}), isEmpty);
  });

  test('AI 生成迟到时不覆盖已失效的待办', () async {
    final detail = await finishMission('迟到结果校验');
    busy = true;
    await build().start();
    await store.upsert(
      ProactiveInboxDraft(
        id: 'late-result',
        kind: ProactiveInboxKind.review,
        missionId: detail.mission.id,
        goalId: null,
        analysisVersion: 1,
        dedupeKey: 'late-result',
      ),
      now: now.millisecondsSinceEpoch,
    );
    modelGate = Completer<String>();
    busy = false;
    final generation = orchestrator.kick();
    await waitFor(() async => waitingForModel);

    await store.expireById('late-result', now: now.millisecondsSinceEpoch + 1);
    modelGate!.complete('{"question":"迟到的回复","quickReplies":["继续","稍后"]}');
    await generation;

    final item = (await store.findById('late-result'))!;
    expect(item.status, ProactiveInboxStatus.expired);
    expect(item.question, isNull);
  });

  test('排期修改后迟到的AI回复不会留下旧版本卡片', () async {
    now = DateTime.utc(2026, 10, 28, 13, 30);
    final detail = await createFlexibleMission(
      '生成期间改期',
      scheduledDate: '2026-10-28',
    );
    busy = true;
    await build().start();
    final identity = FlexibleFollowUpIdentity(
      missionId: detail.mission.id,
      scheduleId: detail.schedule.id,
      stage: FlexibleFollowUpStage.evening,
    );
    modelGate = Completer<String>();
    busy = false;
    final generation = orchestrator.kick();
    await waitFor(() async => waitingForModel);

    await missions.edit(
      original: detail,
      input: MissionEditInput(
        title: detail.mission.title,
        objective: detail.executionPlan.objective,
        scheduledDate: '2026-10-30',
        plannedDurationMinutes: detail.schedule.plannedDurationMinutes,
        timePolicy: TimePolicy.flexible,
      ),
    );
    await orchestrator.onForegroundResumed();
    expect(
      (await store.findById(identity.id))!.status,
      ProactiveInboxStatus.expired,
    );

    modelGate!.complete(
      '{"question":"你没有完成任务，为什么？",'
      '"quickReplies":["继续做","稍后"]}',
    );
    await generation;

    final item = (await store.findById(identity.id))!;
    expect(item.status, ProactiveInboxStatus.expired);
    expect(item.question, isNull);
  });

  test('有目标完成的任务路由为 plan 并保存草案', () async {
    final goal = goals.prepareCreation(title: '长期目标');
    await goals.create(goal);
    final detail = await finishMission('目标任务', goalId: goal.id);
    response =
        '{"question":"继续下一段吗？","quickReplies":["继续"],'
        '"draftPlan":{"title":"下一段计划","items":['
        '{"itemId":"i1","kind":"CREATE","title":"下一步练习","plannedMinutes":30,"scheduledDate":"2026-10-30"}]}}';
    await build().start();
    final item = await publishedItem(detail);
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
    final item = await publishedItem(detail);
    expect(item.kind, ProactiveInboxKind.recover);
    expect(item.status, ProactiveInboxStatus.ready);
  });

  test('同一版本重复发布只保留一条待办', () async {
    final detail = await finishMission('完成目标');
    await build().start();
    final work = await publish(detail);
    await orchestrator.onAnalysisPublished(work);
    await waitFor(
      () async =>
          (await store.list()).single.status == ProactiveInboxStatus.ready,
    );
    expect(prompts, hasLength(1));

    expect(await store.list(), hasLength(1));
  });

  test('主会话忙时不 claim，空闲后 kick 继续', () async {
    final detail = await finishMission('完成目标');
    busy = true;
    await build().start();
    final item = await publishedItem(
      detail,
      status: ProactiveInboxStatus.pending,
    );
    expect(item.attempts, 0);
    expect(prompts, isEmpty);
    busy = false;
    await orchestrator.kick();
    expect((await store.findById(item.id))!.status, ProactiveInboxStatus.ready);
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
    await publishedItem(detail);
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

  test('模型失败按 1 分钟和 5 分钟退避，第三次后停止自动重试', () async {
    final detail = await finishMission('退避校验');
    busy = true;
    await build().start();
    response = 'not json';
    await store.upsert(
      ProactiveInboxDraft(
        id: 'backoff',
        kind: ProactiveInboxKind.review,
        missionId: detail.mission.id,
        goalId: null,
        analysisVersion: 1,
        dedupeKey: 'backoff',
      ),
      now: now.millisecondsSinceEpoch,
    );
    busy = false;
    await orchestrator.kick();

    var failed = (await store.findById('backoff'))!;
    expect(failed.status, ProactiveInboxStatus.failed);
    expect(failed.attempts, 1);
    expect(
      failed.availableAt,
      now.millisecondsSinceEpoch + const Duration(minutes: 1).inMilliseconds,
    );

    now = DateTime.fromMillisecondsSinceEpoch(
      failed.availableAt - 1,
      isUtc: true,
    );
    await orchestrator.onForegroundResumed();
    expect((await store.findById('backoff'))!.attempts, 1);

    now = DateTime.fromMillisecondsSinceEpoch(failed.availableAt, isUtc: true);
    await orchestrator.onForegroundResumed();
    await waitFor(() async {
      final item = await store.findById('backoff');
      return item?.status == ProactiveInboxStatus.failed && item!.attempts == 2;
    });
    failed = (await store.findById('backoff'))!;
    expect(
      failed.availableAt,
      now.millisecondsSinceEpoch + const Duration(minutes: 5).inMilliseconds,
    );

    now = DateTime.fromMillisecondsSinceEpoch(failed.availableAt, isUtc: true);
    await orchestrator.onForegroundResumed();
    await waitFor(() async {
      final item = await store.findById('backoff');
      return item?.status == ProactiveInboxStatus.failed && item!.attempts == 3;
    });
    failed = (await store.findById('backoff'))!;
    final thirdRetryAt = failed.availableAt;

    now = DateTime.fromMillisecondsSinceEpoch(thirdRetryAt, isUtc: true);
    await orchestrator.onForegroundResumed();
    expect((await store.findById('backoff'))!.attempts, 3);
    expect(
      (await store.findById('backoff'))!.status,
      ProactiveInboxStatus.failed,
    );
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
    await waitFor(
      () async =>
          prompts.isNotEmpty &&
          (await store.findById('paused'))?.status ==
              ProactiveInboxStatus.pending,
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(prompts, hasLength(1));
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
