import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late ProactiveInboxStore inbox;
  AssistantController? controller;
  final now = DateTime.utc(2026, 10, 29, 0);
  final nowMs = now.millisecondsSinceEpoch;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    inbox = DriftProactiveInboxStore(db);
    controller = null;
  });

  tearDown(() async {
    await controller?.close();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<AssistantController> buildController() async {
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      proactiveInboxStore: inbox,
      clock: () => now,
      planningTimeZone: 'Asia/Shanghai',
    );
    controller = assistant;
    await assistant.initialize();
    return assistant;
  }

  Future<MissionDetail> finishMission(String goalId) async {
    final request = missions.prepareCreation(
      title: '已完成任务',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: MissionOwnership(goalId: goalId),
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
        report: UserReportedResult.completed,
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<ProactiveInboxItem> readyPlan(
    String missionId,
    String goalId,
    String draftPlanJson,
  ) async {
    final analysisStore = DriftAnalysisStore(db, clock: () => now);
    final work = await analysisStore.claim();
    expect(work, isNotNull);
    await analysisStore.publish(work!, '已完成任务复盘', const [], 100);
    final draft = ProactiveInboxDraft(
      id: '$missionId:1:plan',
      kind: ProactiveInboxKind.plan,
      missionId: missionId,
      goalId: goalId,
      analysisVersion: work.version,
      dedupeKey: '$missionId:1',
      question: '这次执行已完成，是否按复盘规划下一段 7 天安排？',
      quickRepliesJson: jsonEncode(['先看复盘']),
      draftPlanJson: draftPlanJson,
      contextJson: jsonEncode({
        'reviewType': 'goal_review',
        'goalId': goalId,
        'latestMissionId': missionId,
        'boundAnalysisVersions': {missionId: work.version},
      }),
    );
    await inbox.upsert(draft, now: nowMs);
    final claimed = await inbox.claimNext(now: nowMs);
    await inbox.completeGeneration(
      claimed!.id,
      question: draft.question!,
      quickRepliesJson: draft.quickRepliesJson!,
      draftPlanJson: draftPlanJson,
      now: nowMs,
    );
    return (await inbox.findById(claimed.id))!;
  }

  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待操作状态超时');
  }

  test('plan 草案经 prepare 还原为可编辑确认卡并可确认执行', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final finished = await finishMission(goal.id);
    final item = await readyPlan(
      finished.mission.id,
      goal.id,
      jsonEncode({
        'title': '下一周计划',
        'items': [
          {
            'itemId': 'i1',
            'kind': 'CREATE',
            'title': '下一周任务',
            'plannedMinutes': 30,
            'scheduledDate': '2026-10-31',
          },
        ],
      }),
    );
    final assistant = await buildController();

    final result = await assistant.openProactiveInbox(item.id);

    expect(result.status, ProactiveOpenStatus.opened);
    expect(
      (await inbox.findById(item.id))!.status,
      ProactiveInboxStatus.consumed,
    );
    final operation = assistant.operations.single;
    expect(operation.toolName, 'mission');
    expect(operation.input['method'], 'post');
    expect(operation.input['scope'], 'plan');
    expect(operation.status, AssistantOperationStatus.waitingConfirmation);
    expect(operation.planPreviewReady, isTrue);
    expect(
      assistant.transcript.whereType<AssistantMessage>().any(
        (message) =>
            message.toolCalls.any(
              (call) =>
                  call.name == 'mission' &&
                  call.input['method'] == 'post' &&
                  call.input['scope'] == 'plan',
            ),
      ),
      isTrue,
    );

    expect(assistant.confirmProposal(operation.callId), isNull);
    await waitFor(() => operation.status == AssistantOperationStatus.succeeded);
    final saved = await missions.reader.findForGoal(goal.id);
    expect(saved, hasLength(2));
    expect(
      assistant.transcript.whereType<ToolResultMessage>().any(
        (message) => message.toolCallId == operation.callId,
      ),
      isTrue,
    );
  });

  test('草案超出当前窗口时保留问句并按失效处理', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final finished = await finishMission(goal.id);
    final item = await readyPlan(
      finished.mission.id,
      goal.id,
      jsonEncode({
        'title': '过期计划',
        'items': [
          {
            'itemId': 'i1',
            'kind': 'CREATE',
            'title': '窗口外任务',
            'plannedMinutes': 30,
            'scheduledDate': '2026-11-20',
          },
        ],
      }),
    );
    final assistant = await buildController();

    final result = await assistant.openProactiveInbox(item.id);

    expect(result.status, ProactiveOpenStatus.degraded);
    expect((await inbox.findById(item.id))!.status, ProactiveInboxStatus.seen);
    expect(assistant.operations, isEmpty);
  });

  test('取消主动计划补取消结果并闭合宿主管轮次', () async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    await finishMission(goal.id);
    final finished = (await missions.reader.findForGoal(goal.id)).single;
    final item = await readyPlan(
      finished.mission.id,
      goal.id,
      jsonEncode({
        'title': '下一周计划',
        'items': [
          {
            'itemId': 'i1',
            'kind': 'CREATE',
            'title': '下一周任务',
            'plannedMinutes': 30,
            'scheduledDate': '2026-10-31',
          },
        ],
      }),
    );
    final assistant = await buildController();
    await assistant.openProactiveInbox(item.id);
    final operation = assistant.operations.single;
    expect(operation.status, AssistantOperationStatus.waitingConfirmation);

    assistant.cancelProposal(operation.callId);
    await waitFor(
      () => assistant.transcript.whereType<ToolResultMessage>().any(
        (message) =>
            message.toolCallId == operation.callId &&
            message.errorCode == 'cancelled',
      ),
    );

    expect(operation.status, AssistantOperationStatus.cancelled);
    expect(await missions.reader.findForGoal(goal.id), hasLength(1));
  });
}
