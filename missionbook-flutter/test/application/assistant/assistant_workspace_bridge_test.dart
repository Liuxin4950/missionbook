import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_media.dart';
import 'package:mission_book/application/assistant/assistant_supervision.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/pending_request_notifications.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/data/assistant/assistant_workspace_bridge.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

final class _MemoryPreferences implements ProactivePreferencesStore {
  ProactivePreferences _value = const ProactivePreferences();
  final _changes = StreamController<void>.broadcast();

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> load() async {}

  @override
  Future<void> save(ProactivePreferences value) async {
    _value = value;
    _changes.add(null);
  }
}

class _FakeAdapter implements PendingRequestAdapter {
  _FakeAdapter(this.request);

  PendingRequest request;
  final List<({String actionId, PendingRequestAction action, Map<String, Object?>? input})>
      actions = [];

  @override
  String get adapterId => 'fake';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => [request];

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    actions.add((
      actionId: input?['optionId'] as String? ?? action.name,
      action: action,
      input: input,
    ));
    return const PendingRequestActionResult(
      PendingRequestActionResultStatus.handled,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  late AssistantController assistant;
  AssistantSupervision? supervision;
  late _MemoryPreferences preferences;
  late DriftProactiveInboxStore inbox;
  AssistantWorkspaceBridge? bridge;
  final now = DateTime.utc(2026, 10, 29, 1);

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    inbox = DriftProactiveInboxStore(database);
    settings = MemoryAssistantSettingsStore();
    preferences = _MemoryPreferences();
    assistant = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
      proactiveInboxStore: inbox,
      clock: () => now,
    );
    await assistant.initialize();
    supervision = AssistantSupervision(
      assistant,
      missions,
      preferences: preferences,
      loadState: () async => const {},
      saveState: (_) async {},
      executionStart: (_) async => null,
      now: () => now,
    );
  });

  tearDown(() async {
    bridge?.detach();
    bridge = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, null);
    supervision?.dispose();
    await assistant.close();
    await inbox.close();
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

  test('应用退后台时把待处理请求摘要交给悬浮层并接受展示回执', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (call) async {
      calls.add(call);
      if (call.method == 'presentPendingRequest') return 'shown';
      return null;
    });
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();
    bridge!.setAppForeground(false);
    const summary = PendingRequestSummary(
      id: 'supervision:1',
      version: 'v1',
      kind: PendingRequestKind.proactive,
      source: PendingRequestSource.supervision,
      status: PendingRequestStatus.pending,
      summary: '你正在使用哔哩哔哩，是在找离散数学课程吗？',
      createdAt: 0,
      actions: [
        PendingRequestActionSpec(
          action: PendingRequestAction.answer,
          optionId: 'related',
          label: '与任务有关',
          fromNotification: true,
        ),
      ],
    );

    final result = await bridge!.presentRequest(summary);
    expect(result, OverlayPresentation.shown);
    final call = calls.firstWhere((item) => item.method == 'presentPendingRequest');
    expect((call.arguments as Map)['request']['id'], 'supervision:1');
    expect((call.arguments as Map)['generation'], bridge!.generation);
  });

  test('应用在前台时不向原生悬浮层展示请求', () async {
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();
    bridge!.setAppForeground(true);
    const summary = PendingRequestSummary(
      id: 'q1',
      version: 'v1',
      kind: PendingRequestKind.question,
      source: PendingRequestSource.chat,
      status: PendingRequestStatus.pending,
      summary: '继续吗？',
      createdAt: 0,
      actions: [],
    );
    expect(await bridge!.presentRequest(summary), OverlayPresentation.unavailable);
  });

  test('notificationAction 交给统一投递协调器并返回状态', () async {
    final received = <({String payload, String? text})>[];
    bridge = AssistantWorkspaceBridge(
      assistant,
      supervision: supervision,
      onNotificationAction: (payload, text) async {
        received.add((payload: payload, text: text));
        return const PendingRequestActionResult(
          PendingRequestActionResultStatus.handled,
        );
      },
    )..install();

    final result = await dispatch('notificationAction', {
      'payload': 'supervision:1|v1|answer:later',
      'text': '补充说明',
    });
    expect(received.single.payload, 'supervision:1|v1|answer:later');
    expect(received.single.text, '补充说明');
    expect((result as Map)['status'], 'handled');
  });

  test('actPendingRequest 按版本与动作身份提交到统一服务', () async {
    final request = PendingRequest(
      header: const PendingRequestHeader(
        id: 'q1',
        version: 'v2',
        kind: PendingRequestKind.question,
        source: PendingRequestSource.chat,
        status: PendingRequestStatus.pending,
        summary: '选择方式',
        createdAt: 0,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-1',
            optionId: 'opt-1',
            label: '方式一',
            fromNotification: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:text',
            label: '补充情况',
            takesText: true,
            fromNotification: true,
          ),
        ],
      ),
      content: const RecoveryPendingContent(failureCode: 'x', message: 'x'),
    );
    final adapter = _FakeAdapter(request);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    bridge = AssistantWorkspaceBridge(
      assistant,
      supervision: supervision,
      pendingRequests: service,
    )..install();

    final result = await dispatch('actPendingRequest', {
      'requestId': 'q1',
      'requestVersion': 'v2',
      'action': 'answer',
      'actionId': 'answer:opt-1',
    });
    expect((result as Map)['status'], 'handled');
    expect(adapter.actions.single.input?['optionId'], 'opt-1');

    final stale = await dispatch('actPendingRequest', {
      'requestId': 'q1',
      'requestVersion': 'v1',
      'action': 'answer',
      'actionId': 'answer:opt-1',
    });
    expect((stale as Map)['status'], 'stale');

    service.dispose();
  });

  test('截图按批次一次性交付到发起时草稿，保留草稿文字与原有附件', () async {
    final image = Uint8List.fromList(
      img.encodePng(img.Image(width: 2, height: 2)),
    );
    final draftKey = assistant.draftKey;
    assistant.draft = '已写好的说明';
    assistant.addAttachments([
      AssistantAttachment.fromBytes('notes.txt', Uint8List.fromList(utf8.encode('已有附件'))),
    ], target: draftKey);
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();

    final began = await dispatch('beginCapture', const {}) as Map;
    expect(began['remaining'], AssistantAttachment.maxCount - 1);
    expect(began['draftKey'], draftKey);
    final ticket = began['ticket'] as String;

    final delivered = await dispatch('deliverCapture', {
      'ticket': ticket,
      'images': [image, image],
    }) as Map;
    expect(delivered['ok'], isTrue);
    expect(delivered['added'], 2);
    final files = assistant.attachmentsFor(draftKey);
    expect(files, hasLength(3));
    expect(files.first.name, 'notes.txt');
    expect(files[1].name, contains('-1.jpg'));
    expect(files[2].name, contains('-2.jpg'));
    expect(assistant.draft, '已写好的说明');

    final again = await dispatch('deliverCapture', {
      'ticket': ticket,
      'images': [image],
    }) as Map;
    expect(again['ok'], isFalse);
    expect(again['message'], contains('失效'));
  });

  test('超过附件数量上限时交付失败且保留截图票据，取消后才失效', () async {
    final image = Uint8List.fromList(
      img.encodePng(img.Image(width: 2, height: 2)),
    );
    final draftKey = assistant.draftKey;
    assistant.saveAttachments(draftKey, [
      for (var index = 0; index < AssistantAttachment.maxCount - 1; index++)
        AssistantAttachment.fromBytes(
          'note-$index.txt',
          Uint8List.fromList(utf8.encode('内容 $index')),
        ),
    ]);
    bridge = AssistantWorkspaceBridge(assistant, supervision: supervision)
      ..install();
    final began = await dispatch('beginCapture', const {}) as Map;
    expect(began['remaining'], 1);
    final ticket = began['ticket'] as String;

    final failed = await dispatch('deliverCapture', {
      'ticket': ticket,
      'images': [image, image],
    }) as Map;
    expect(failed['ok'], isFalse);
    expect(failed['message'], contains('12'));

    final tooBig = await dispatch('deliverCapture', {
      'ticket': ticket,
      'images': [Uint8List(AssistantAttachment.maxImageBytes + 1)],
    }) as Map;
    expect(tooBig['ok'], isFalse);
    expect(tooBig['message'], contains('4 MiB'));

    final cancelled = await dispatch('cancelCapture', {'ticket': ticket});
    expect(cancelled, isTrue);
    final afterCancel = await dispatch('deliverCapture', {
      'ticket': ticket,
      'images': [image],
    }) as Map;
    expect(afterCancel['ok'], isFalse);
    expect(assistant.attachmentsFor(draftKey), hasLength(AssistantAttachment.maxCount - 1));
  });

}
