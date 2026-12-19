import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/assistant_workspace_bridge.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

const _interaction = '''```missionbook-interaction
{"kind":"single_choice","question":"先处理哪一项？","options":[{"label":"选项一"},{"label":"选项二"}]}
```''';

/// 只提供一条待处理请求，用来验证桥接对摘要的投影，不触发真实业务。
class _FakePendingAdapter implements PendingRequestAdapter {
  _FakePendingAdapter(this.requests);

  final List<PendingRequest> requests;
  final acted =
      <
        ({
          String id,
          String version,
          PendingRequestAction action,
          Map<String, Object?>? input,
        })
      >[];

  @override
  String get adapterId => 'fake';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => requests;

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    acted.add((
      id: request.header.id,
      version: request.header.version,
      action: action,
      input: input,
    ));
    return const PendingRequestActionResult(
      PendingRequestActionResultStatus.handled,
    );
  }
}

PendingRequest _quickApprovalRequest() => PendingRequest(
  header: const PendingRequestHeader(
    id: 'operation:s1:call-1',
    version: 'version-1',
    kind: PendingRequestKind.operationApproval,
    source: PendingRequestSource.chat,
    status: PendingRequestStatus.pending,
    summary: '允许创建一项任务',
    createdAt: 1,
    actions: [
      PendingRequestActionSpec(
        action: PendingRequestAction.approve,
        actionId: 'approve:create',
        label: '允许创建',
      ),
    ],
  ),
  content: const RecoveryPendingContent(failureCode: 'test', message: 'test'),
);

PendingRequest _recoveryRequest() => PendingRequest(
  header: const PendingRequestHeader(
    id: 'pending-1',
    version: 'v1',
    kind: PendingRequestKind.recovery,
    source: PendingRequestSource.recovery,
    status: PendingRequestStatus.pending,
    summary: '有一项需要恢复',
    createdAt: 0,
    actions: [
      PendingRequestActionSpec(
        action: PendingRequestAction.dismiss,
        label: '忽略',
      ),
    ],
  ),
  content: const RecoveryPendingContent(failureCode: 'r', message: '恢复'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  AssistantController? assistant;
  AssistantWorkspaceBridge? bridge;
  PendingRequestService? pendingRequests;
  final now = DateTime.utc(2026, 10, 29, 1);

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
    assistant = null;
    bridge = null;
    pendingRequests = null;
  });

  tearDown(() async {
    bridge?.detach();
    bridge = null;
    pendingRequests?.dispose();
    pendingRequests = null;
    await assistant?.close();
    assistant = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, null);
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<AssistantController> createController({ScriptedModel? model}) async {
    final controller = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
      clock: () => now,
      modelOverrides: model == null
          ? const {}
          : {'deepseek-chat': model, 'deepseek': model},
    );
    assistant = controller;
    await controller.initialize();
    await controller.startNewSession();
    return controller;
  }

  Map<Object?, Object?> snapshot(Object? raw) =>
      Map<Object?, Object?>.from(raw! as Map);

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

  Future<Map<Object?, Object?>> watch({bool compact = false}) async =>
      snapshot(await dispatch('watch', {'compact': compact}));

  Future<void> waitFor(bool Function() predicate) async {
    for (var i = 0; i < 400; i++) {
      if (predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('等待条件超时');
  }

  test('空闲会话的快照 phase 为 idle 且 thinking 为空', () async {
    final controller = await createController();
    bridge = AssistantWorkspaceBridge(controller)..install();

    final state = await watch();

    expect(state['phase'], 'idle');
    expect(state['thinking'], '');
    expect(state['pendingCount'], 0);
    expect(state['pendingRequests'], isEmpty);
  });

  test('存在开放提问时 phase 为 waitingAnswer', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => textResponse('先确认。\n$_interaction')]),
    );
    await controller.send('帮我安排相关计划');
    bridge = AssistantWorkspaceBridge(controller)..install();

    final state = await watch();

    expect(state['phase'], 'waitingAnswer');
    expect(state['thinking'], '');
  });

  test('规划提案等待确认时 phase 为 waitingConfirmation 且操作暴露审查动作', () async {
    final model = ScriptedModel([
      (_) => toolResponse('batch', 'mission', {
        'method': 'post',
        'scope': 'plan',
        'title': '今天的学习安排',
        'items': [
          {
            'itemId': 'one',
            'kind': 'CREATE',
            'title': '任务一',
            'scheduledDate': '2026-10-29',
            'plannedMinutes': 50,
          },
          {
            'itemId': 'two',
            'kind': 'CREATE',
            'title': '任务二',
            'scheduledDate': '2026-10-29',
            'plannedMinutes': 50,
          },
        ],
      }),
    ]);
    final controller = await createController(model: model);
    final sending = controller.send('安排今天');
    await waitFor(
      () => controller.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    bridge = AssistantWorkspaceBridge(controller)..install();

    final state = await watch();
    final operations = (state['operations']! as List)
        .cast<Map<Object?, Object?>>();
    final plan = operations.firstWhere((item) => item['id'] == 'batch');

    expect(state['phase'], 'waitingConfirmation');
    expect(
      plan['pendingRequestId'],
      'operation:${controller.currentSessionId}:batch',
    );
    expect(plan['reviewRequired'], isTrue);
    expect(plan['itemCount'], 2);
    expect(plan['hasConflicts'], isFalse);
    expect(plan['reviewReason'], isNotEmpty);
    final actions = (plan['actions']! as List)
        .map((action) => (action as Map)['action'])
        .toList();
    expect(actions, contains('approve'));
    expect(actions, contains('reject'));
    expect(actions, contains('openReview'));

    controller.cancelProposal('batch');
    await sending;
  });

  test('模型失败后 phase 为 failed', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => throw StateError('模型失败')]),
    );
    await controller.send('帮我看看安排');
    expect(controller.errorMessage, isNotNull);
    bridge = AssistantWorkspaceBridge(controller)..install();

    final state = await watch();

    expect(state['phase'], 'failed');
  });

  test('注入待处理服务后快照与 pendingSummary 推送汇总请求', () async {
    final controller = await createController();
    final service = PendingRequestService();
    pendingRequests = service;
    service.attach(_FakePendingAdapter([_recoveryRequest()]));
    await service.start();

    final pushed = Completer<Map<Object?, Object?>>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          call,
        ) async {
          if (call.method == 'pendingSummary' && call.arguments is Map) {
            final payload = Map<Object?, Object?>.from(call.arguments! as Map);
            if (!pushed.isCompleted) pushed.complete(payload);
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(controller, pendingRequests: service)
      ..install();

    final payload = await pushed.future.timeout(const Duration(seconds: 2));
    expect(payload['generation'], bridge!.generation);
    expect(payload['pendingCount'], 1);
    final summaries = (payload['pendingRequests']! as List)
        .cast<Map<Object?, Object?>>();
    expect(summaries, hasLength(1));
    expect(summaries.single['id'], 'pending-1');

    final state = await watch();
    expect(state['pendingCount'], 1);
    expect(
      (state['pendingRequests']! as List)
          .cast<Map<Object?, Object?>>()
          .single['id'],
      'pending-1',
    );
  });

  test('完整助手聊天页可通过待处理摘要通知悬浮层停止重复弹出', () async {
    final controller = await createController();
    final service = PendingRequestService();
    pendingRequests = service;
    service.attach(_FakePendingAdapter([_recoveryRequest()]));
    await service.start();

    final visibilityUpdates = <bool>[];
    final updated = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          call,
        ) async {
          if (call.method == 'pendingSummary' && call.arguments is Map) {
            final payload = Map<Object?, Object?>.from(call.arguments! as Map);
            final visible = payload['assistantChatVisible'] as bool? ?? false;
            visibilityUpdates.add(visible);
            if (visible && !updated.isCompleted) updated.complete();
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(controller, pendingRequests: service)
      ..install();

    bridge!.setAssistantChatVisible(true);
    await updated.future.timeout(const Duration(seconds: 2));

    expect(visibilityUpdates, contains(true));
    final state = await watch();
    expect(state['assistantChatVisible'], isTrue);
  });

  test('openPendingRequest 打开回调并返回成功', () async {
    final controller = await createController();
    final opened = <String>[];
    bridge = AssistantWorkspaceBridge(
      controller,
      onOpenPendingRequest: opened.add,
    )..install();

    final result = await dispatch('openPendingRequest', {
      'requestId': 'pending-1',
    });

    expect(result, isTrue);
    expect(opened, ['pending-1']);
  });

  test('悬浮动作把请求版本、动作身份与输入交给统一服务', () async {
    final controller = await createController();
    final adapter = _FakePendingAdapter([_quickApprovalRequest()]);
    final service = PendingRequestService()..attach(adapter);
    pendingRequests = service;
    await service.start();
    bridge = AssistantWorkspaceBridge(controller, pendingRequests: service)
      ..install();

    final result =
        await dispatch('actPendingRequest', {
              'requestId': 'operation:s1:call-1',
              'requestVersion': 'version-1',
              'action': 'approve',
              'actionId': 'approve:create',
              'input': {'optionId': 'create'},
            })
            as Map<Object?, Object?>;

    expect(result['status'], 'handled');
    expect(adapter.acted, hasLength(1));
    expect(adapter.acted.single.id, 'operation:s1:call-1');
    expect(adapter.acted.single.version, 'version-1');
    expect(adapter.acted.single.action, PendingRequestAction.approve);
    expect(adapter.acted.single.input, {'optionId': 'create'});
  });

  test('未装配入口时 openPendingRequest 抛出平台异常', () async {
    final controller = await createController();
    bridge = AssistantWorkspaceBridge(controller)..install();

    await expectLater(
      dispatch('openPendingRequest', {'requestId': 'pending-1'}),
      throwsA(isA<PlatformException>()),
    );
  });
}
