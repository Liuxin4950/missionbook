import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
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

  Future<MissionDetail> finishMission({String? goalId}) async {
    final request = missions.prepareCreation(
      title: '完成任务',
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
        report: UserReportedResult.completed,
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  Future<ProactiveInboxItem> readyItem(
    String missionId, {
    String? goalId,
    ProactiveInboxKind kind = ProactiveInboxKind.review,
    String question = '这次执行已完成，要一起复盘并看下一步吗？',
  }) async {
    final draft = ProactiveInboxDraft(
      id: '$missionId:1:${kind.name}',
      kind: kind,
      missionId: missionId,
      goalId: goalId,
      analysisVersion: 1,
      dedupeKey: '$missionId:1',
      question: question,
      quickRepliesJson: jsonEncode(['先看复盘']),
    );
    await inbox.upsert(draft, now: nowMs);
    final claimed = await inbox.claimNext(now: nowMs);
    await inbox.completeGeneration(
      claimed!.id,
      question: question,
      quickRepliesJson: jsonEncode(['先看复盘']),
      now: nowMs,
    );
    return (await inbox.findById(claimed.id))!;
  }

  test('持久化读模型只暴露 ready/seen/failed', () async {
    final detail = await finishMission();
    final item = await readyItem(detail.mission.id);
    final assistant = await buildController();

    expect(assistant.proactiveInboxItems.map((entry) => entry.id), [item.id]);
    expect(
      assistant.proactiveInboxListenable.value.single.status,
      ProactiveInboxStatus.ready,
    );
  });

  test('未知待办返回 missing', () async {
    final assistant = await buildController();
    final result = await assistant.openProactiveInbox('missing');
    expect(result.status, ProactiveOpenStatus.missing);
  });

  test('打开 review 待办只标记已查看，不消费也不直接写入会话', () async {
    final detail = await finishMission();
    final item = await readyItem(detail.mission.id);
    final assistant = await buildController();

    final result = await assistant.openProactiveInbox(item.id);

    expect(result.status, ProactiveOpenStatus.opened, reason: result.message);
    expect(
      (await inbox.findById(item.id))!.status,
      ProactiveInboxStatus.seen,
    );
    expect(
      assistant.transcript.whereType<AssistantMessage>().any(
        (message) => message.text == item.question,
      ),
      isFalse,
    );
    expect(
      assistant.proactiveInboxItems.any((entry) => entry.id == item.id),
      isTrue,
    );
  });

  test('已消费条目再打开不重复追加通知', () async {
    final detail = await finishMission();
    final item = await readyItem(detail.mission.id);
    final assistant = await buildController();
    await assistant.openProactiveInbox(item.id);
    final count = assistant.transcript.whereType<AssistantMessage>().length;

    final again = await assistant.openProactiveInbox(item.id);

    expect(again.status, ProactiveOpenStatus.opened);
    expect(assistant.transcript.whereType<AssistantMessage>().length, count);
  });

  test('忽略 ready 待办后从读模型移除', () async {
    final detail = await finishMission();
    final item = await readyItem(detail.mission.id);
    final assistant = await buildController();

    await assistant.dismissProactiveInbox(item.id);

    expect(
      (await inbox.findById(item.id))!.status,
      ProactiveInboxStatus.dismissed,
    );
    expect(assistant.proactiveInboxItems, isEmpty);
  });

  test('重试失败待办回到 pending 并从读模型移除', () async {
    final detail = await finishMission();
    final draft = ProactiveInboxDraft(
      id: '${detail.mission.id}:1:review',
      kind: ProactiveInboxKind.review,
      missionId: detail.mission.id,
      goalId: null,
      analysisVersion: 1,
      dedupeKey: '${detail.mission.id}:1',
    );
    await inbox.upsert(draft, now: nowMs);
    final claimed = await inbox.claimNext(now: nowMs);
    await inbox.failGeneration(
      claimed!.id,
      error: '模拟生成失败',
      availableAt: nowMs,
      now: nowMs,
    );
    final assistant = await buildController();
    expect(
      assistant.proactiveInboxItems.single.status,
      ProactiveInboxStatus.failed,
    );

    await assistant.retryProactiveInbox(claimed.id);

    expect(
      (await inbox.findById(claimed.id))!.status,
      ProactiveInboxStatus.pending,
    );
    expect(assistant.proactiveInboxItems, isEmpty);
  });
}
