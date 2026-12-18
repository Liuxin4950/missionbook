import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/assistant_voice_ticket.dart';
import 'package:mission_book/data/assistant/assistant_workspace_bridge.dart';
import 'package:mission_book/data/assistant/configured_assistant_speech.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/speech/speech_model_store.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class FakeLocalSpeechBackend implements LocalSpeechBackend {
  bool hasModelResult = true;
  Completer<bool>? preflightGate;
  bool prepareResult = true;
  int transcribeCalls = 0;
  String text = '明天复习布局';
  Completer<String>? gate;
  String? failureMessage;

  @override
  bool get supported => true;
  @override
  String? get lastError => failureMessage;
  @override
  Future<bool> hasModel() async => preflightGate?.future ?? hasModelResult;
  @override
  Future<bool> prepare() async => prepareResult;
  @override
  Future<String> transcribe(Uint8List pcm16) async {
    transcribeCalls++;
    final waiting = gate;
    if (waiting != null) return waiting.future;
    return text;
  }

  @override
  Future<void> dispose() async {}
}

class FakeDesktopSpeech implements AssistantSpeech {
  int starts = 0;
  int stops = 0;
  int cancels = 0;
  String text = '桌面语音';
  late VoidCallback done;
  late void Function(String) fail;
  late void Function(String) emit;
  late VoidCallback processing;

  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async {
    starts++;
    done = onDone;
    fail = onError;
    emit = onText;
    processing = onProcessing!;
    onText(text);
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore settings;
  late AssistantController assistant;
  late FakeLocalSpeechBackend backend;
  late ConfiguredAssistantSpeech speech;
  var clientCreations = 0;
  AssistantWorkspaceBridge? bridge;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => DateTime.utc(2026, 11, 23, 1),
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    settings = MemoryAssistantSettingsStore();
    assistant = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
    );
    backend = FakeLocalSpeechBackend();
    clientCreations = 0;
    speech = ConfiguredAssistantSpeech(
      settings,
      localBackend: backend,
      clientFactory: () {
        clientCreations++;
        throw StateError('测试中不应创建真实 HTTP 客户端');
      },
    );
  });

  tearDown(() async {
    bridge?.detach();
    bridge = null;
    await assistant.close();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<Object?> dispatch(
    String method,
    Map<String, Object?> args, {
    int? generation,
  }) async {
    final message = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, {
        'generation': generation ?? bridge!.generation,
        ...args,
      }),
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

  Future<Map<String, Object?>> dispatchMap(
    String method,
    Map<String, Object?> args, {
    int? generation,
  }) async {
    final result = await dispatch(method, args, generation: generation);
    return (result as Map).cast<String, Object?>();
  }

  final pcm = Uint8List(3200);

  test('beginVoice/voice 通过通道写入绑定草稿，重复提交与取消幂等', () async {
    bridge = AssistantWorkspaceBridge(assistant, speech: speech)..install();
    final draftKey = assistant.draftKey;

    final ready = await dispatchMap('beginVoice', {'ticket': 'voice-1'});
    expect(ready, {
      'ready': true,
      'mode': 'offline',
      'draftKey': draftKey,
      'label': '离线语音',
    });

    final busy = await dispatchMap('beginVoice', {'ticket': 'voice-2'});
    expect(busy['errorCode'], 'busy');

    assistant.saveDraft(null, '已有草稿');
    final accepted = await dispatch('voice', {'ticket': 'voice-1', 'pcm': pcm});
    expect(accepted, {'accepted': true, 'draftKey': draftKey});
    expect(assistant.draft, '已有草稿\n明天复习布局');
    expect(backend.transcribeCalls, 1);

    final duplicate = await dispatchMap('voice', {
      'ticket': 'voice-1',
      'pcm': pcm,
    });
    expect(duplicate['errorCode'], 'ticketInvalid');
    expect(assistant.draft, '已有草稿\n明天复习布局');

    expect(await dispatch('cancelVoice', {'ticket': 'voice-1'}), isNull);
    expect(await dispatch('cancelVoice', {'ticket': 'voice-1'}), isNull);
  });

  test('远程模式 beginVoice 只预检配置，不创建客户端也不上传音频', () async {
    settings.speech = const AssistantSpeechSettings(
      useTranscription: true,
      endpoint: 'https://speech.example.invalid/v1/audio/transcriptions',
      model: 'speech-test',
    );
    settings.transcriptionCredential = 'remote-key';
    bridge = AssistantWorkspaceBridge(assistant, speech: speech)..install();

    final ready = await dispatchMap('beginVoice', {'ticket': 'remote-1'});
    expect(ready['ready'], true);
    expect(ready['mode'], 'remote');
    expect(ready['label'], '录音转写服务');
    expect(clientCreations, 0);
    expect(backend.transcribeCalls, 0);

    await dispatch('cancelVoice', {'ticket': 'remote-1'});
  });

  test('工作区 detach 后的迟到转写不写入任何草稿', () async {
    bridge = AssistantWorkspaceBridge(assistant, speech: speech)..install();
    backend.gate = Completer<String>();
    final ready = await dispatchMap('beginVoice', {'ticket': 'voice-late'});
    expect(ready['ready'], true);

    final pending = dispatchMap('voice', {'ticket': 'voice-late', 'pcm': pcm});
    await pumpEventQueue();
    bridge!.detach();
    backend.gate!.complete('迟到文字');

    final late = await pending;
    expect(late['accepted'], false);
    expect(late['errorCode'], 'cancelled');
    expect(assistant.draft, isEmpty);
  });

  test('缺模型时 beginVoice 返回 offlineModelMissing，原生无需异常处理', () async {
    backend.hasModelResult = false;
    bridge = AssistantWorkspaceBridge(assistant, speech: speech)..install();
    final ready = await dispatchMap('beginVoice', {'ticket': 'voice-missing'});
    expect(ready['ready'], false);
    expect(ready['errorCode'], 'offlineModelMissing');
    expect(ready['message'], AssistantVoiceMessages.offlineModelMissing);
    expect(backend.transcribeCalls, 0);
    expect(clientCreations, 0);
  });

  test('工作区代次不符时语音方法返回结构化失败而不是 PlatformException', () async {
    bridge = AssistantWorkspaceBridge(assistant, speech: speech)..install();
    final stale = bridge!.generation - 1;

    final begin = await dispatch('beginVoice', {
      'ticket': 'stale',
    }, generation: stale);
    expect((begin! as Map)['ready'], false);
    expect((begin as Map)['errorCode'], 'workspaceUnavailable');

    final voiceResult = await dispatch('voice', {
      'ticket': 'stale',
      'pcm': pcm,
    }, generation: stale);
    expect((voiceResult! as Map)['accepted'], false);
    expect((voiceResult as Map)['errorCode'], 'workspaceUnavailable');

    final cancel = await dispatch('cancelVoice', {
      'ticket': 'stale',
    }, generation: stale);
    expect(cancel, isNull);
  });

  test('桌面桥接的 voiceStart/voiceFinish 不受新语音票据影响', () async {
    final desktop = FakeDesktopSpeech();
    final desktopVoice = AssistantVoiceController(desktop);
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: desktopVoice)
      ..install();

    final unavailable = await dispatchMap('beginVoice', {'ticket': 'desktop'});
    expect(unavailable['ready'], false);
    expect(unavailable['errorCode'], 'workspaceUnavailable');

    final started = await dispatchMap('voiceStart', {
      'key': assistant.draftKey,
    });
    expect(started['generation'], bridge!.generation);
    expect(desktop.starts, 1);

    final finished = await dispatch('voiceFinish', {'key': assistant.draftKey});
    expect(finished, isA<Map<Object?, Object?>>());
    expect((finished! as Map)['draft'], '桌面语音');
    expect(desktop.stops, 1);
    expect(assistant.draft, '桌面语音');
    desktopVoice.dispose();
  });

  test('Android 悬浮发送不再注入当前应用信息', () async {
    final model = ScriptedModel([
      (_) => textResponse('已收到'),
      (_) => textResponse('继续'),
    ]);
    await assistant.close();
    assistant = AssistantController(
      sessionStore: DriftSessionStore(database),
      settingsStore: settings,
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(database),
      configuration: AgentConfiguration.deepSeek(),
      modelOverrides: {'deepseek-chat': model, 'deepseek': model},
    );
    await assistant.initialize();

    var currentUseReads = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
      call,
    ) async {
      if (call.method == 'currentUse') currentUseReads++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AssistantWorkspaceBridge.channel,
        null,
      ),
    );
    bridge = AssistantWorkspaceBridge(assistant)..install();

    Future<void> send(String text, int expectedRequests) async {
      final key = assistant.draftKey;
      final previous = assistant.draft;
      await dispatch('draft', {'key': key, 'previous': previous, 'text': text});
      await dispatch('send', {'key': key});
      for (var attempt = 0; attempt < 200; attempt++) {
        if (model.requests.length == expectedRequests && !assistant.isBusy) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      fail('悬浮消息没有完成模型请求');
    }

    await send('这个应用里应该怎么做？', 1);
    await send('继续回答', 2);
    expect(currentUseReads, 0);
    for (final request in model.requests) {
      expect(
        request.messages.whereType<ContextMessage>().where(
          (message) => message.source == 'mission_book_foreground_app',
        ),
        isEmpty,
      );
    }
  });

  test('截图附件在未打开聊天时仍同步到悬浮球，移除后资源点归零', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AssistantWorkspaceBridge.channel,
        null,
      ),
    );
    bridge = AssistantWorkspaceBridge(assistant)..install();
    await pumpEventQueue();

    final started = await dispatchMap('beginCapture', {});
    final ticket = started['ticket'] as String;
    expect(started['draftKey'], assistant.draftKey);
    expect(started['remaining'], 12);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
    );
    expect(
      await dispatch('deliverCapture', {
        'ticket': ticket,
        'images': [Uint8List.fromList(png)],
      }),
      {'ok': true, 'added': 1},
    );
    await pumpEventQueue();
    // 悬浮球附件状态按 140ms 去抖推送，截图完成后需等这次推送落地。
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final published = calls.where((call) => call.method == 'attachmentState');
    expect(published, isNotEmpty);
    expect((published.last.arguments as Map)['count'], 1);

    final snapshot = await dispatchMap('watch', {'compact': false});
    final image = (snapshot['images'] as List).single as Map;
    expect(snapshot['attachmentCount'], 1);
    expect((snapshot['attachments'] as List).single['image'], isTrue);
    await dispatch('removeImage', {
      'key': assistant.draftKey,
      'image': image['id'],
    });
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final removed = calls.where((call) => call.method == 'attachmentState');
    expect((removed.last.arguments as Map)['count'], 0);
  });

  test('语音阶段变化去重推送，宿主查询返回当前阶段', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AssistantWorkspaceBridge.channel,
        null,
      ),
    );
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(
      assistant,
      speech: speech,
      appVoice: voice,
    )..install();
    await pumpEventQueue();
    calls.clear();
    await voice.start();
    source.emit('更新文字不会重复推送同一阶段');
    await pumpEventQueue();
    final phases = calls
        .where((call) => call.method == 'voiceState')
        .map((call) => (call.arguments as Map)['phase']);
    expect(phases, ['starting', 'listening']);
    final current = await dispatchMap('getVoiceState', {});
    expect(current, {'phase': 'listening', 'seconds': 0, 'managed': false});
    await voice.cancel();
  });

  test('应用内录音与 Android 票据在预检、录音、转写时双向互斥，取消和失败释放占用', () async {
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(
      assistant,
      speech: speech,
      appVoice: voice,
    )..install();
    await voice.start();
    expect(
      (await dispatchMap('beginVoice', {'ticket': 'busy'}))['errorCode'],
      'busy',
    );
    expect(voice.listening, isTrue);
    await voice.cancel();
    backend.hasModelResult = false;
    expect(
      (await dispatchMap('beginVoice', {'ticket': 'failed'}))['ready'],
      false,
    );
    expect(voice.canStart, isTrue);
    backend.hasModelResult = true;
    backend.preflightGate = Completer<bool>();
    final first = dispatchMap('beginVoice', {'ticket': 'first'});
    await pumpEventQueue();
    expect(voice.canStart, isFalse);
    backend.preflightGate!.complete(true);
    expect((await first)['ready'], true);
    await voice.start();
    expect(source.starts, 1);
    await dispatch('cancelVoice', {'ticket': 'first'});
    expect(voice.canStart, isTrue);
    await dispatchMap('beginVoice', {'ticket': 'next'});
    backend.gate = Completer<String>();
    final pending = dispatch('voice', {'ticket': 'next', 'pcm': pcm});
    await pumpEventQueue();
    await dispatch('cancelVoice', {'ticket': 'first'});
    expect(voice.canStart, isFalse);
    backend.gate!.complete('完成');
    await pending;
    expect(assistant.draft, '完成');
    expect(voice.canStart, isTrue);
  });

  test('后台只在有可见入口时保留录音，服务退出取消一次，前台和旧代次不误取消', () async {
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(
      assistant,
      speech: speech,
      appVoice: voice,
    )..install();
    await voice.start();
    await dispatch('voiceFeedback', {'visible': false});
    expect(voice.listening, isTrue);
    await dispatch('voiceFeedback', {'visible': true});
    bridge!.setAppForeground(false);
    expect(voice.listening, isTrue);
    await expectLater(
      dispatch('voiceFeedback', {
        'visible': false,
      }, generation: bridge!.generation - 1),
      throwsA(isA<PlatformException>()),
    );
    expect(voice.listening, isTrue);
    await dispatch('voiceFeedback', {'visible': false});
    await dispatch('voiceFeedback', {'visible': false});
    await pumpEventQueue();
    expect(source.cancels, 1);
    expect(voice.canStart, isTrue);
    bridge!.setAppForeground(true);
    await voice.start();
    bridge!.setAppForeground(false);
    await pumpEventQueue();
    expect(source.cancels, 2);
  });

  test('Windows 达到录音时限自动写入选区，后到的完成和取消不影响下一轮', () async {
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(
      source,
      listeningLimit: Duration.zero,
    );
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: voice)
      ..install();
    assistant.draft = '前旧后';
    final key = assistant.draftKey;
    await dispatch('voiceStart', {
      'key': key,
      'selectionStart': 1,
      'selectionEnd': 2,
    });
    await pumpEventQueue();
    expect(source.stops, 1);
    expect(assistant.draft, '前桌面语音后');
    expect((await dispatchMap('getVoiceState', {}))['managed'], false);
    source.done();
    await dispatch('voiceFinish', {'key': key});
    expect(assistant.draft, '前桌面语音后');
    await dispatch('voiceStart', {'key': key});
    await dispatch('voiceCancel', {'key': key, 'session': 1});
    await pumpEventQueue();
    expect(assistant.draft, '前桌面语音后桌面语音');
    expect(source.cancels, 0);
  });

  test('Windows 后端自行完成保留并发编辑，取消后迟到的识别回调失效', () async {
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: voice)
      ..install();
    final args = {'key': assistant.draftKey};
    await dispatch('voiceStart', args);
    source.processing();
    assistant.draft = '用户编辑';
    source.done();
    source.done();
    expect(assistant.draft, '用户编辑\n桌面语音');
    await dispatch('voiceStart', args);
    source.processing();
    await dispatch('voiceCancel', args);
    source.emit('迟到');
    source.done();
    expect(assistant.draft, '用户编辑\n桌面语音');
    expect(voice.canStart, isTrue);
  });

  test('Windows 转写失败后可关闭错误，新一轮忽略旧的完成和取消', () async {
    final source = FakeDesktopSpeech()..text = '';
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: voice)
      ..install();
    final args = {'key': assistant.draftKey};
    await dispatch('voiceStart', args);
    source.fail('无法识别');
    source.done();
    final failed = await dispatchMap('getVoiceState', {});
    expect(failed['managed'], true);
    expect(failed['error'], '无法识别');
    expect(voice.canStart, isTrue);
    final previous = {...args, 'session': failed['session']};
    await dispatch('voiceCancel', previous);
    expect((await dispatchMap('getVoiceState', {}))['managed'], false);
    await dispatch('voiceStart', args);
    await dispatch('voiceFinish', previous);
    await dispatch('voiceCancel', previous);
    expect(voice.listening, isTrue);
    source.emit('重试成功');
    source.done();
    expect(assistant.draft, '重试成功');
  });

  test('Windows 切换草稿撤销旧录音，旧回调无法覆盖新会话', () async {
    final source = FakeDesktopSpeech();
    final voice = AssistantVoiceController(source);
    addTearDown(voice.dispose);
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: voice)
      ..install();
    await assistant.initialize();
    final oldKey = assistant.draftKey;
    await dispatch('voiceStart', {'key': oldKey});
    final lateText = source.emit;
    final lateDone = source.done;
    await assistant.startNewSession(folderName: '另一份草稿');
    await pumpEventQueue();
    expect(assistant.draftKey, isNot(oldKey));
    expect(source.cancels, 1);
    await dispatch('voiceStart', {'key': assistant.draftKey});
    lateText('旧录音');
    lateDone();
    expect(voice.listening, isTrue);
    source.done();
    expect(assistant.draft, '桌面语音');
    expect(assistant.draftFor(oldKey), isEmpty);
  });

  test('Windows 桌面语音按统一协议区分悬浮发起与只读应用语音', () async {
    final desktop = FakeDesktopSpeech();
    final desktopVoice = AssistantVoiceController(desktop);
    addTearDown(desktopVoice.dispose);
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AssistantWorkspaceBridge.channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AssistantWorkspaceBridge.channel,
        null,
      ),
    );
    bridge = AssistantWorkspaceBridge(assistant, desktopVoice: desktopVoice)
      ..install();
    await pumpEventQueue();
    calls.clear();

    await dispatchMap('voiceStart', {'key': assistant.draftKey});
    await pumpEventQueue();
    var current = await dispatchMap('getVoiceState', {});
    expect(current['phase'], 'listening');
    expect(current['managed'], true);
    expect(current['seconds'], 0);
    final managedStates = calls
        .where((call) => call.method == 'voiceState')
        .toList();
    expect(managedStates, isNotEmpty);
    expect((managedStates.last.arguments as Map)['managed'], true);

    await dispatch('voiceFinish', {'key': assistant.draftKey});
    await pumpEventQueue();
    expect(desktop.cancels, 0);
    calls.clear();

    // 主窗口应用内语音与悬浮语音共用控制器，但悬浮入口只读展示。
    await desktopVoice.start();
    await pumpEventQueue();
    current = await dispatchMap('getVoiceState', {});
    expect(current['phase'], 'listening');
    expect(current['managed'], false);
    final readOnlyStates = calls
        .where((call) => call.method == 'voiceState')
        .toList();
    expect(readOnlyStates, isNotEmpty);
    expect((readOnlyStates.last.arguments as Map)['managed'], false);

    await dispatch('voiceCancel', {'key': assistant.draftKey});
    await pumpEventQueue();
    expect(desktop.cancels, 0);
    expect(desktopVoice.phase, AssistantVoicePhase.listening);

    await desktopVoice.cancel();
    await pumpEventQueue();
    current = await dispatchMap('getVoiceState', {});
    expect(current['phase'], 'idle');
    expect(current['managed'], false);

    final snapshot = await dispatchMap('watch', {'compact': false});
    expect(snapshot.containsKey('voice'), isFalse);
  });
}
