import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_pending_adapters.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

const _interaction = '''```missionbook-interaction
{"kind":"single_choice","question":"先处理哪一项？","options":[{"label":"只安排见面会"},{"label":"建立简历目标"}]}
```''';

void main() {
  late AppDatabase db;
  late DriftProactiveInboxStore inbox;
  late MissionService missions;
  late GoalService goals;
  AssistantController? assistant;
  final now = DateTime.utc(2026, 10, 29, 4);

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    inbox = DriftProactiveInboxStore(db);
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    assistant = null;
  });

  tearDown(() async {
    await assistant?.close();
    assistant = null;
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  Future<AssistantController> createController(
    ScriptedModel model, {
    AssistantPermissionMode permissionMode = AssistantPermissionMode.standard,
    bool initialize = true,
  }) async {
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore()
        ..permissionMode = permissionMode,
      missions: missions,
      goals: goals,
      proactiveInboxStore: inbox,
      modelOverrides: {'deepseek-chat': model},
      clock: () => now,
    );
    assistant = result;
    if (initialize) {
      await result.initialize();
      await result.startNewSession();
    }
    return result;
  }

  /// 工具审批会挂起 send() 的 future，测试只等到操作进入待确认状态。
  Future<AssistantOperation> waitForPendingOperation(
    AssistantController controller,
  ) async {
    for (var attempt = 0; attempt < 300; attempt++) {
      for (final operation in controller.operations) {
        if (operation.status == AssistantOperationStatus.waitingConfirmation) {
          return operation;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('等待工具审批超时');
  }

  void sendWithoutWaiting(AssistantController controller, String text) {
    unawaited(
      controller
          .send(text)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  test('会话提问映射为待处理请求并可提交类型化回答', () async {
    final model = ScriptedModel([
      (_) => textResponse('先确认一下。\n$_interaction'),
      (_) => textResponse('好的'),
    ]);
    final controller = await createController(model);
    await controller.send('帮我安排相关计划');
    final adapter = AssistantQuestionPendingAdapter(controller);

    final requests = adapter.read();
    expect(requests, hasLength(1));
    final request = requests.single;
    expect(request.header.id, startsWith('chat:'));
    expect(request.header.kind, PendingRequestKind.question);
    expect(request.header.source, PendingRequestSource.chat);
    expect(request.header.summary, '先处理哪一项？');
    final quickAnswers = request.header.actions
        .where((spec) => spec.optionId != null)
        .toList();
    expect(quickAnswers, hasLength(2));
    expect(quickAnswers.map((spec) => spec.label), ['只安排见面会', '建立简历目标']);
    expect(quickAnswers.every((spec) => !spec.requiresUi), isTrue);
    expect(request.header.actions.any((spec) => spec.requiresUi), isTrue);
    expect(request.header.target?.sessionId, controller.currentSessionId);
    final eventId = request.header.target?.eventId;
    expect(eventId, isNotNull);
    expect(request.header.version, isNotEmpty);

    final result = await adapter.act(
      request,
      PendingRequestAction.answer,
      input: {
        'optionIds': [quickAnswers.first.optionId!],
      },
    );
    expect(result.status, PendingRequestActionResultStatus.submitted);
    expect(adapter.read(), isEmpty);
  });

  test('会话提问读取在控制器未初始化时返回空', () async {
    final controller = await createController(
      ScriptedModel([]),
      initialize: false,
    );
    expect(AssistantQuestionPendingAdapter(controller).read(), isEmpty);
    expect(AssistantOperationPendingAdapter(controller).read(), isEmpty);
    expect(ProactivePendingAdapter(controller).read(), isEmpty);
  });

  test('等待确认的工具提案映射为操作请求并区分审查动作', () async {
    final model = ScriptedModel([
      (_) => toolResponse('action', 'mission', { 'method': 'post',
        'title': '整理材料',
        'scheduledDate': '2026-10-29',
        'plannedMinutes': 30,
      }),
      (_) => textResponse('已创建'),
    ]);
    final controller = await createController(model);
    sendWithoutWaiting(controller, '把整理材料安排在明天');
    final operation = await waitForPendingOperation(controller);
    expect(operation.status, AssistantOperationStatus.waitingConfirmation);

    final adapter = AssistantOperationPendingAdapter(controller);
    final request = adapter.read().single;
    expect(request.header.kind, PendingRequestKind.operationApproval);
    expect(
      request.header.id,
      'operation:${controller.currentSessionId}:${operation.callId}',
    );
    expect(request.header.dedupeKey, isNull);
    expect(request.header.target?.operationId, operation.callId);
    final actions = request.header.actions.map((spec) => spec.action).toList();
    expect(actions, contains(PendingRequestAction.approve));
    expect(actions, contains(PendingRequestAction.reject));
    expect(actions, isNot(contains(PendingRequestAction.openReview)));

    final opened = await adapter.act(request, PendingRequestAction.openReview);
    expect(opened.status, PendingRequestActionResultStatus.opened);
    expect(opened.target?.operationId, operation.callId);
  });

  test('操作请求提交后从待处理列表消失', () async {
    final model = ScriptedModel([
      (_) => toolResponse('action', 'mission', { 'method': 'post',
        'title': '整理材料',
        'scheduledDate': '2026-10-29',
        'plannedMinutes': 30,
      }),
      (_) => textResponse('已创建'),
    ]);
    final controller = await createController(model);
    sendWithoutWaiting(controller, '把整理材料安排在明天');
    await waitForPendingOperation(controller);
    final adapter = AssistantOperationPendingAdapter(controller);
    final request = adapter.read().single;
    final callId = request.header.target!.operationId!;

    final rejected = await adapter.act(request, PendingRequestAction.reject);
    expect(rejected.status, PendingRequestActionResultStatus.handled);
    expect(
      controller.operationFor(callId)?.status,
      AssistantOperationStatus.cancelled,
    );
    expect(adapter.read(), isEmpty);
  });

  test('带草案的主动待办映射为规划提案请求', () async {
    final draft = ProactiveInboxDraft(
      id: 'plan-1',
      kind: ProactiveInboxKind.plan,
      missionId: 'mission-1',
      goalId: 'goal-1',
      analysisVersion: 1,
      dedupeKey: 'plan-1',
      question: '有新的计划建议，查看并确认',
    );
    await inbox.upsert(draft, now: now.millisecondsSinceEpoch);
    final claimed = await inbox.claimNext(now: now.millisecondsSinceEpoch);
    expect(claimed?.status, ProactiveInboxStatus.generating);
    await inbox.completeGeneration(
      draft.id,
      question: draft.question!,
      quickRepliesJson: jsonEncode(['一键应用', '稍后再说']),
      draftPlanJson: jsonEncode({
        'items': [
          {'title': '准备材料'},
        ],
        'conflicts': <Object?>[],
        'autoApplied': false,
      }),
      now: now.millisecondsSinceEpoch,
    );
    final controller = await createController(ScriptedModel([]));
    await controller.initialize();

    final request = ProactivePendingAdapter(controller).read().single;
    expect(request.header.id, 'proactive:plan-1');
    expect(request.header.kind, PendingRequestKind.planReview);
    expect(request.header.source, PendingRequestSource.proactive);
    expect(
      request.header.dedupeKey,
      'proactive:plan-1:${request.header.version}',
    );
    expect(request.header.target?.inboxId, 'plan-1');
    expect(request.header.target?.goalId, 'goal-1');
    final labels = request.header.actions.map((spec) => spec.label).toList();
    expect(labels, containsAll(['一键应用', '稍后再说', '忽略本次']));
    final optionActions = request.header.actions
        .where((spec) => spec.action == PendingRequestAction.answer)
        .toList();
    expect(optionActions, hasLength(3));
    expect(
      optionActions.map((spec) => spec.optionId).whereType<String>().toSet(),
      hasLength(2),
    );
    expect(optionActions.any((spec) => spec.takesText), isTrue);
    expect(
      request.header.actions.where(
        (spec) => spec.action == PendingRequestAction.dismiss,
      ),
      hasLength(1),
    );
  });
}
