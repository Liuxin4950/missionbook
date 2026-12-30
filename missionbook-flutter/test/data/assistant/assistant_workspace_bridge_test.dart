import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_chat_read_aloud.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/assistant_voice_call.dart';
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

class _CallAudio implements AssistantCallAudio {
  // ignore: close_sinks
  final frames = StreamController<Uint8List>.broadcast();
  int started = 0;
  int stopped = 0;
  bool muted = false;
  bool speaker = true;
  double speechRate = 1.0;
  final spoken = <String>[];
  Completer<void>? stopSpeakingGate;
  Completer<void>? stopCaptureGate;
  int stopSpeakingCount = 0;
  bool failStopSpeaking = false;

  @override
  Stream<Uint8List> get audioFrames => frames.stream;
  @override
  Future<void> startCapture() async {
    started++;
  }

  @override
  Future<void> stopCapture() async {
    stopped++;
    await stopCaptureGate?.future;
  }

  @override
  Future<void> setMuted(bool value) async {
    muted = value;
  }

  @override
  Future<void> setSpeaker(bool on) async {
    speaker = on;
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    speechRate = rate;
  }

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
  }

  @override
  Future<void> stopSpeaking() async {
    stopSpeakingCount++;
    await stopSpeakingGate?.future;
    if (failStopSpeaking) throw StateError('stop failed');
  }
}

class _StreamingModel extends ScriptedModel implements StreamingAgentModel {
  _StreamingModel() : super([]);
  final finish = Completer<void>();

  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    yield ModelTextDelta(0, '第一句。');
    await cancellation.wait(finish.future);
    yield ModelTextDelta(0, '第二句。');
    yield ModelCompleted(textResponse('第一句。第二句。'));
  }
}

class _CallTranscriber implements AssistantCallTranscriber {
  @override
  Future<String> transcribe(Uint8List pcm) async => '';
  @override
  Future<void> cancel() async {}
}

class _BlockingModel implements AgentModel {
  _BlockingModel(this.response);

  final Completer<ModelResponse> response;

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) => response.future;
}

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

  Future<AssistantController> createController({AgentModel? model}) async {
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

  test('聊天朗读在生成中分句播放，通话接管后不重复朗读当前回答', () async {
    final model = _StreamingModel();
    final controller = await createController(model: model);
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final send = controller.sendMessage(
      UserMessage(text: '你好'),
      confirmWrites: false,
    );
    await waitFor(() => audio.spoken.isNotEmpty);
    expect(audio.spoken, ['第一句。']);
    await reader.suspend();
    model.finish.complete();
    await send;
    reader.resume();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(audio.spoken, ['第一句。']);
    await reader.close();
    reader.dispose();
    await audio.frames.close();
  });

  test('聊天切换会话停止旧朗读并保留开关，新回复仍可朗读', () async {
    final controller = await createController(
      model: ScriptedModel([
        (_) => textResponse('旧会话回答。'),
        (_) => textResponse('新会话回答。'),
      ]),
    );
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    await controller.sendMessage(
      UserMessage(text: '第一条'),
      confirmWrites: false,
    );
    await waitFor(() => audio.spoken.contains('旧会话回答。'));
    await controller.startNewSession();
    await waitFor(() => audio.stopSpeakingCount > 0);
    await Future<void>.delayed(Duration.zero);
    expect(reader.enabled, isTrue);
    await controller.sendMessage(
      UserMessage(text: '第二条'),
      confirmWrites: false,
    );
    await waitFor(() => audio.spoken.contains('新会话回答。'));
    expect(audio.spoken.where((text) => text == '旧会话回答。').length, 1);
    await reader.close();
    reader.dispose();
    await audio.frames.close();
  });

  test('通话桥按工作区代次控制开始、静音、状态投影和挂断', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    var ended = 0;
    final states = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          event,
        ) async {
          if (event.method == 'callState') {
            states.add(Map<Object?, Object?>.from(event.arguments! as Map));
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
      onCallEnded: () async {
        ended++;
      },
    )..install();

    await expectLater(
      dispatch('callStart', {'generation': bridge!.generation - 1}),
      throwsA(isA<PlatformException>()),
    );
    expect(audio.started, 0);
    final started = snapshot(await dispatch('callStart', {}));
    expect(started['status'], 'ok');
    expect(audio.started, 1);
    expect(reader.suspended, isTrue);
    final stopsBeforeToggle = audio.stopSpeakingCount;
    await reader.setEnabled(false);
    await reader.setEnabled(true);
    expect(audio.stopSpeakingCount, stopsBeforeToggle);
    await dispatch('callSetMuted', {'muted': true});
    final state = snapshot(await dispatch('getCallState', {}));
    expect(state['generation'], bridge!.generation);
    expect(state['phase'], 'listening');
    expect(state['muted'], isTrue);
    expect(audio.muted, isTrue);
    await dispatch('callSetSpeaker', {'speaker': false});
    final routed = snapshot(await dispatch('getCallState', {}));
    expect(routed['speaker'], isFalse);
    expect(routed['assistantName'], controller.persona.name);
    expect(audio.speaker, isFalse);
    await dispatch('callHangup', {});
    expect(reader.suspended, isFalse);
    expect(reader.enabled, isTrue);
    expect(audio.stopped, 1);
    expect(ended, 1);
    expect(snapshot(await dispatch('getCallState', {}))['phase'], 'idle');
    await waitFor(() => states.any((value) => value['muted'] == true));
    expect(
      states.every((value) => value['generation'] == bridge!.generation),
      isTrue,
    );
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('并发开始通话等待同一次朗读停止后才接管音频', () async {
    final controller = await createController();
    final audio = _CallAudio()..stopSpeakingGate = Completer<void>();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    final first = dispatch('callStart', {});
    await waitFor(() => audio.stopSpeakingCount == 1);
    final second = dispatch('callStart', {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(audio.started, 0);
    audio.stopSpeakingGate!.complete();
    expect(snapshot(await first)['status'], 'ok');
    expect(snapshot(await second)['status'], 'ok');
    expect(audio.started, 1);
    await dispatch('callHangup', {});
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('通话准备时挂断不会被迟到的朗读停止回调重新启动', () async {
    final controller = await createController();
    final audio = _CallAudio()..stopSpeakingGate = Completer<void>();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    final start = dispatch('callStart', {});
    await waitFor(() => audio.stopSpeakingCount == 1);
    await dispatch('callHangup', {});
    audio.stopSpeakingGate!.complete();
    expect(snapshot(await start)['status'], 'error');
    expect(audio.started, 0);
    expect(call.active, isFalse);
    expect(reader.suspended, isFalse);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('工作区桥释放后迟到的朗读停止回调不会启动通话', () async {
    final controller = await createController();
    final audio = _CallAudio()..stopSpeakingGate = Completer<void>();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    final start = dispatch('callStart', {});
    await waitFor(() => audio.stopSpeakingCount == 1);
    bridge!.detach();
    bridge = null;
    audio.stopSpeakingGate!.complete();
    expect(snapshot(await start)['status'], 'error');
    expect(audio.started, 0);
    expect(call.active, isFalse);
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('通话中切换会话会结束旧通话并恢复聊天朗读', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => textResponse('已准备')]),
    );
    await controller.sendMessage(UserMessage(text: '开始'), confirmWrites: false);
    expect(controller.currentSessionId, isNotNull);
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    await dispatch('callStart', {});
    await controller.startNewSession();
    await waitFor(() => !call.active && !reader.suspended);
    expect(call.phase, AssistantCallPhase.idle);
    expect(reader.enabled, isTrue);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('空白会话开始通话后打开旧会话会结束通话', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => textResponse('已准备')]),
    );
    await controller.sendMessage(
      UserMessage(text: '旧会话'),
      confirmWrites: false,
    );
    final previous = controller.currentSessionId!;
    await controller.startNewSession();
    expect(controller.currentSessionId, isNull);
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    await dispatch('callStart', {});
    await controller.openConversation(previous);
    await waitFor(() => !call.active && !reader.suspended);
    expect(call.phase, AssistantCallPhase.idle);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('空白会话通话中生成首条消息会绑定新会话并继续通话', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => textResponse('已收到。')]),
    );
    expect(controller.currentSessionId, isNull);
    final audio = _CallAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(controller, voiceCall: call)..install();
    await dispatch('callStart', {});
    await controller.sendMessage(
      UserMessage(text: '第一句话'),
      confirmWrites: false,
    );
    expect(controller.currentSessionId, isNotNull);
    expect(call.active, isTrue);
    await dispatch('callHangup', {});
    bridge!.detach();
    bridge = null;
    call.dispose();
    await audio.frames.close();
  });

  test('录音异常结束通话后恢复聊天朗读', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    await dispatch('callStart', {});
    expect(reader.suspended, isTrue);
    audio.frames.addError(StateError('microphone lost'));
    await waitFor(() => call.phase == AssistantCallPhase.error);
    expect(call.active, isFalse);
    expect(reader.suspended, isFalse);
    expect(reader.enabled, isTrue);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('挂断尚未释放音频时新通话等待完成，聊天朗读不抢占', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    await dispatch('callStart', {});
    audio.stopCaptureGate = Completer<void>();
    final hangup = dispatch('callHangup', {});
    await waitFor(() => audio.stopped == 1);
    final restart = dispatch('callStart', {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(audio.started, 1);
    expect(reader.suspended, isTrue);
    audio.stopCaptureGate!.complete();
    await hangup;
    expect(snapshot(await restart)['status'], 'ok');
    expect(audio.started, 2);
    expect(call.active, isTrue);
    expect(reader.suspended, isTrue);
    await dispatch('callHangup', {});
    expect(reader.suspended, isFalse);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('无法停止聊天朗读时不接管麦克风并提示错误', () async {
    final controller = await createController();
    final audio = _CallAudio()..failStopSpeaking = true;
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    final result = snapshot(await dispatch('callStart', {}));
    expect(result['status'], 'error');
    expect(result['message'], contains('无法停止'));
    expect(audio.started, 0);
    expect(call.active, isFalse);
    expect(reader.enabled, isFalse);
    expect(reader.suspended, isFalse);
    expect(reader.error, contains('无法停止'));
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('挂断时播放停止失败不恢复聊天朗读，成功停止后可重试', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final reader = AssistantChatReadAloud(controller, audio);
    await reader.setEnabled(true);
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      readAloud: reader,
    )..install();
    await dispatch('callStart', {});
    audio.failStopSpeaking = true;
    await dispatch('callHangup', {});
    expect(call.speechOutputReleased, isFalse);
    expect(reader.enabled, isFalse);
    expect(reader.suspended, isFalse);
    expect(reader.error, contains('无法停止'));
    await reader.setEnabled(true);
    expect(reader.enabled, isFalse);
    audio.failStopSpeaking = false;
    await reader.setEnabled(true);
    expect(reader.enabled, isTrue);
    expect(reader.error, isNull);
    bridge!.detach();
    bridge = null;
    await reader.close();
    reader.dispose();
    call.dispose();
    await audio.frames.close();
  });

  test('通知栏静音事件同步到通话状态', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    final muted = StreamController<bool>.broadcast(sync: true);
    final states = <Map<Object?, Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          event,
        ) async {
          if (event.method == 'callState') {
            states.add(Map<Object?, Object?>.from(event.arguments! as Map));
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      callMuted: muted.stream,
    )..install();
    await dispatch('callStart', {});
    muted.add(true);
    await waitFor(() => call.muted);
    expect(audio.muted, isTrue);
    await waitFor(() => states.any((value) => value['muted'] == true));
    bridge!.detach();
    bridge = null;
    call.dispose();
    await muted.close();
    await audio.frames.close();
  });

  test('通知结束通话事件释放音频并回传结束回调', () async {
    final controller = await createController();
    final audio = _CallAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    final notification = StreamController<void>.broadcast(sync: true);
    var ended = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          AssistantWorkspaceBridge.channel,
          (_) async => null,
        );
    bridge = AssistantWorkspaceBridge(
      controller,
      voiceCall: call,
      callEnded: notification.stream,
      onCallEnded: () async {
        ended++;
      },
    )..install();
    await dispatch('callStart', {});
    expect(call.active, isTrue);
    notification.add(null);
    await waitFor(() => ended == 1);
    expect(call.active, isFalse);
    expect(audio.stopped, 1);
    bridge!.detach();
    bridge = null;
    call.dispose();
    await notification.close();
    await audio.frames.close();
  });

  test('助手运行时通话仍单独显示麦克风聆听阶段', () async {
    final response = Completer<ModelResponse>();
    final controller = await createController(model: _BlockingModel(response));
    final audio = _CallAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: _CallTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    bridge = AssistantWorkspaceBridge(controller, voiceCall: call)..install();

    await dispatch('callStart', {});
    final responsePending = controller.sendVoiceMessage('继续规划');
    await waitFor(() => controller.isRunning);
    final state = snapshot(await dispatch('getCallState', {}));
    expect(state['phase'], 'listening');
    expect(state['assistantRunning'], isTrue);
    expect(state['messages'], isEmpty);

    response.complete(textResponse('已收到，继续规划。'));
    await responsePending;
    bridge!.detach();
    bridge = null;
    call.dispose();
    await audio.frames.close();
  });

  test('空闲会话的快照 phase 为 idle 且 thinking 为空', () async {
    final controller = await createController();
    bridge = AssistantWorkspaceBridge(controller)..install();

    final state = await watch();

    expect(state['phase'], 'idle');
    expect(state['thinking'], '');
    expect(state['pendingCount'], 0);
    expect(state['pendingRequests'], isEmpty);
  });

  test('旧问候菜单不改变悬浮层阶段，不泄漏协议或触发待回答', () async {
    final controller = await createController(
      model: ScriptedModel([(_) => textResponse('你好呀！\n$_interaction')]),
    );
    await controller.send('你好啊');
    bridge = AssistantWorkspaceBridge(controller)..install();
    final state = await watch();
    expect(state['phase'], 'idle');
    expect(state['pendingCount'], 0);
    expect(state['pendingRequests'], isEmpty);
    expect((state['messages'] as List).last['text'], '你好呀！');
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

  test('非聊天页的前后台切换也会单独通知悬浮宿主', () async {
    final controller = await createController();
    final updates = <bool>[];
    final ready = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
          call,
        ) async {
          if (call.method == 'pendingSummary') {
            final payload = call.arguments! as Map;
            expect(payload['assistantChatVisible'], isFalse);
            updates.add(payload['appForeground'] as bool);
            if (!ready.isCompleted) ready.complete();
          }
          return null;
        });
    bridge = AssistantWorkspaceBridge(controller)..install();
    await ready.future.timeout(const Duration(seconds: 2));
    bridge!.setAppForeground(false);
    bridge!.setAppForeground(true);
    await Future<void>.delayed(Duration.zero);
    expect(updates, containsAllInOrder([true, false, true]));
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
