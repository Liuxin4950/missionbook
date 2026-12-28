import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/presentation/assistant/chat/chat_composer_tools.dart';
import 'package:mission_book/presentation/assistant/desktop/windows_assistant_overlay.dart';

void main() {
  test('悬浮语音文案与可见性沿用统一阶段语义', () {
    expect(
      windowsOverlayVoiceLabel({'phase': 'starting', 'seconds': 0}),
      '正在准备麦克风',
    );
    expect(
      windowsOverlayVoiceLabel({'phase': 'listening', 'seconds': 65}),
      '正在录音 1:05',
    );
    expect(
      windowsOverlayVoiceLabel({'phase': 'transcribing', 'seconds': 65}),
      '正在识别语音',
    );
    expect(windowsOverlayVoiceLabel({'phase': 'cancelling', 'seconds': 0}), '');
    expect(windowsOverlayVoiceLabel({'phase': 'idle', 'seconds': 0}), '');
    expect(windowsOverlayVoiceLabel(null), '');
    expect(windowsOverlayVoiceActive({'phase': 'listening'}), isTrue);
    expect(
      windowsOverlayVoiceVisible({
        'phase': 'idle',
        'managed': true,
        'error': '缺少语音模型',
      }),
      isTrue,
    );
    expect(
      windowsOverlayVoiceVisible({
        'phase': 'idle',
        'managed': false,
        'error': '缺少语音模型',
      }),
      isFalse,
    );
  });

  testWidgets('悬浮球旁展示语音阶段并在结束后隐藏', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(
      String method,
      Object? arguments, {
      bool settle = true,
    }) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      if (settle) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump();
      }
    }

    tester.view.physicalSize = const Size(230, 130);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 230,
      'h': 130,
      'dock': 0,
      'parts': [
        {'id': 'ball', 'x': 12, 'y': 62, 'w': 56, 'h': 56},
        {'id': 'voiceHint', 'x': 70, 'y': 12, 'w': 148, 'h': 34},
      ],
    });
    await publish('voiceState', {
      'phase': 'listening',
      'seconds': 7,
      'managed': false,
    });
    expect(find.text('正在录音 0:07'), findsOneWidget);

    await publish('voiceState', {
      'phase': 'transcribing',
      'seconds': 7,
      'managed': false,
    }, settle: false);
    expect(find.text('正在识别语音'), findsOneWidget);

    await publish('voiceState', {
      'phase': 'idle',
      'seconds': 0,
      'managed': false,
    });
    expect(find.text('正在识别语音'), findsNothing);
    expect(find.text('正在录音 0:07'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('已有语音进行中时语音入口只打开会话不重复起麦', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 200,
      'h': 200,
      'dock': 0,
      'parts': [
        {'id': 'voice', 'x': 20, 'y': 20, 'w': 50, 'h': 50},
      ],
    });
    await publish('voiceState', {
      'phase': 'listening',
      'seconds': 3,
      'managed': false,
    });
    calls.clear();
    await tester.tap(find.text('语音'));
    await tester.pumpAndSettle();
    expect(
      calls.any(
        (call) =>
            call.method == 'workspace' &&
            (call.arguments as Map)['method'] == 'voiceStart',
      ),
      isFalse,
    );
    expect(
      calls.any(
        (call) =>
            call.method == 'mode' && (call.arguments as Map)['value'] == 'chat',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮聊天对应用内语音只读展示，不提供完成取消操作', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(420, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 420,
      'h': 420,
      'dock': 0,
      'parts': [
        {'id': 'chat', 'x': 0, 'y': 0, 'w': 340, 'h': 380},
        {'id': 'ball', 'x': 350, 'y': 190, 'w': 56, 'h': 56},
      ],
    });
    await publish('state', {
      'generation': 7,
      'revision': 1,
      'key': 'draft:1',
      'draft': '',
    });
    await publish('voiceState', {
      'phase': 'listening',
      'seconds': 12,
      'managed': false,
    });
    expect(find.text('正在录音'), findsOneWidget);
    expect(find.text('0:12'), findsOneWidget);
    expect(find.byKey(const Key('windows-overlay-voice-finish')), findsNothing);
    expect(find.byKey(const Key('windows-overlay-voice-cancel')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮语音完成后回填文字，取消提交 voiceCancel', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'workspace' &&
          (call.arguments as Map)['method'] == 'voiceFinish') {
        return {
          'key': 'draft:1',
          'generation': 7,
          'revision': 2,
          'draft': '你好',
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(420, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 420,
      'h': 420,
      'dock': 0,
      'parts': [
        {'id': 'chat', 'x': 0, 'y': 0, 'w': 340, 'h': 380},
        {'id': 'ball', 'x': 350, 'y': 190, 'w': 56, 'h': 56},
      ],
    });
    await publish('state', {
      'generation': 7,
      'revision': 1,
      'key': 'draft:1',
      'draft': '',
    });
    await publish('voiceState', {
      'phase': 'listening',
      'seconds': 5,
      'managed': true,
    });
    await tester.tap(find.byKey(const Key('windows-overlay-voice-finish')));
    await tester.pumpAndSettle();
    expect(
      calls.where(
        (call) =>
            call.method == 'workspace' &&
            (call.arguments as Map)['method'] == 'voiceFinish',
      ),
      hasLength(1),
    );
    final draftCalls = calls
        .where(
          (call) =>
              call.method == 'workspace' &&
              (call.arguments as Map)['method'] == 'draft',
        )
        .toList();
    expect(draftCalls, isEmpty);
    await publish('voiceState', {'phase': 'idle', 'managed': false});
    expect(find.text('你好'), findsOneWidget);

    calls.clear();
    await publish('voiceState', {
      'phase': 'listening',
      'seconds': 3,
      'managed': true,
    });
    await tester.tap(find.byKey(const Key('windows-overlay-voice-cancel')));
    await tester.pumpAndSettle();
    expect(
      calls.where(
        (call) =>
            call.method == 'workspace' &&
            (call.arguments as Map)['method'] == 'voiceCancel',
      ),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮徽标悬停不会把提示裁到头像和菜单上', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    Future<void> publish(String method, Object arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await publish('layout', {
      'w': 240,
      'h': 130,
      'dock': 0,
      'parts': [
        {'id': 'pendingBadge', 'x': 10, 'y': 10, 'w': 140, 'h': 35},
        {'id': 'ball', 'x': 170, 'y': 60, 'w': 56, 'h': 56},
      ],
    });
    await publish('pendingSummary', {
      'generation': 1,
      'pendingCount': 1,
      'pendingRequests': [
        {
          'id': 'question',
          'version': '1',
          'kind': 'question',
          'source': 'chat',
          'status': 'pending',
          'summary': '你是班委吗？',
          'createdAt': 1,
          'actions': <String>[],
        },
      ],
    });
    final badge = find.text('待处理 1');
    expect(badge, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(badge));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(Tooltip), findsNothing);
    expect(find.textContaining('点击查看'), findsNothing);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 悬浮待处理气泡直接提交带版本的快捷动作', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'workspace' &&
          (call.arguments as Map)['method'] == 'actPendingRequest') {
        return {'status': 'submitted'};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 360,
      'h': 270,
      'dock': 0,
      'presentedId': 'operation:s1:call-1',
      'presentedVersion': 'v3',
      'parts': [
        {'id': 'pending', 'x': 0, 'y': 0, 'w': 300, 'h': 250},
        {'id': 'ball', 'x': 304, 'y': 214, 'w': 56, 'h': 56},
      ],
    });
    await publish('state', {
      'generation': 7,
      'revision': 1,
      'key': 'draft:1',
      'draft': '',
      'pendingCount': 1,
      'pendingRequests': const <Object?>[],
    });
    await publish('pendingSummary', {
      'generation': 7,
      'pendingCount': 1,
      'pendingRequests': [
        {
          'id': 'operation:s1:call-1',
          'version': 'v3',
          'kind': 'operationApproval',
          'source': 'chat',
          'status': 'pending',
          'summary': '创建「复盘计划」',
          'createdAt': 1,
          'actions': [
            {
              'action': 'approve',
              'actionId': 'approve:create',
              'label': '允许创建',
              'enabled': true,
            },
            {
              'action': 'answer',
              'actionId': 'answer:today',
              'optionId': 'today',
              'label': '今天继续',
              'enabled': true,
            },
          ],
        },
      ],
    });

    expect(find.byKey(const Key('assistant-request-bubble')), findsOneWidget);
    expect(find.text('创建「复盘计划」'), findsOneWidget);
    await tester.tap(find.text('允许创建'));
    await tester.pumpAndSettle();

    final actionCalls = calls
        .where(
          (call) =>
              call.method == 'workspace' &&
              (call.arguments as Map)['method'] == 'actPendingRequest',
        )
        .toList();
    expect(actionCalls, hasLength(1));
    final args = (actionCalls.single.arguments as Map)['args'] as Map;
    expect(args['requestId'], 'operation:s1:call-1');
    expect(args['requestVersion'], 'v3');
    expect(args['action'], 'approve');
    expect(args['actionId'], 'approve:create');

    await tester.tap(find.text('今天继续'));
    await tester.pumpAndSettle();
    final allActionCalls = calls
        .where(
          (call) =>
              call.method == 'workspace' &&
              (call.arguments as Map)['method'] == 'actPendingRequest',
        )
        .toList();
    expect(allActionCalls, hasLength(2));
    final answerArgs = (allActionCalls[1].arguments as Map)['args'] as Map;
    expect(answerArgs['action'], 'answer');
    expect(answerArgs['actionId'], 'answer:today');
    expect(answerArgs['input'], {'optionId': 'today'});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Windows 悬浮选项提交请求身份、版本和 option ID', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 360,
      'h': 420,
      'dock': 0,
      'parts': [
        {'id': 'notice', 'x': 0, 'y': 0, 'w': 340, 'h': 400},
      ],
    });
    await publish('notice', {
      'sessionId': 'proactive:inbox-1',
      'inboxId': 'inbox-1',
      'requestId': 'proactive:inbox-1',
      'requestVersion': 'request-version-1',
      'message': '这项任务还要继续吗？',
      'options': [
        {'id': 'opt-1', 'label': '今天继续'},
        {'id': 'opt-2', 'label': '改到明天'},
      ],
    });

    await tester.tap(find.text('改到明天'));
    await tester.pumpAndSettle();

    final answerCall = calls.singleWhere(
      (call) =>
          call.method == 'workspace' &&
          (call.arguments as Map)['method'] == 'answerProactive',
    );
    final args = (answerCall.arguments as Map)['args'] as Map;
    expect(args['requestId'], 'proactive:inbox-1');
    expect(args['requestVersion'], 'request-version-1');
    expect(args['optionId'], 'opt-2');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮菜单按顺序展开，完整收起后才关闭，减少动效时直接出现', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final settings = ThemeSettings(read: () async => null, write: (_) async {});
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: settings),
    );
    Future<void> publish(String method, Object data) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, data)),
        (_) {},
      );
      await tester.pump();
    }

    const layout = {
      'w': 400,
      'h': 300,
      'dock': 0,
      'revision': 7,
      'parts': [
        {'id': 'text', 'x': 120, 'y': 20, 'w': 50, 'h': 50},
        {'id': 'more', 'x': 120, 'y': 230, 'w': 50, 'h': 50},
        {'id': 'ball', 'x': 220, 'y': 122, 'w': 56, 'h': 56},
      ],
    };
    List<int> region() =>
        calls.lastWhere((call) => call.method == 'motionRegion').arguments
            as List<int>;
    await publish('layout', layout);
    await tester.pump(const Duration(milliseconds: 40));
    expect(region().first, 7);
    expect(region()[1], greaterThan(120));
    expect(region()[5], 0);
    await tester.pumpAndSettle();
    expect(region().sublist(1, 9), [120, 20, 170, 70, 120, 230, 170, 280]);
    await tester.tap(find.byKey(const ValueKey('ball')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(calls.where((call) => call.method == 'mode'), isEmpty);
    await tester.pumpAndSettle();
    expect(calls.where((call) => call.method == 'mode'), hasLength(1));
    await publish('layout', {
      ...layout,
      'parts': [
        {'id': 'ball', 'x': 220, 'y': 122, 'w': 56, 'h': 56},
      ],
    });
    await publish('motion', 'reduced');
    await publish('layout', layout);
    expect(region().sublist(1, 9), [120, 20, 170, 70, 120, 230, 170, 280]);
  });

  testWidgets('更多中的关闭悬浮球请求原生关闭开关', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final semantics = tester.ensureSemantics();

    Future<void> publishParts(List<String> ids) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('layout', {
            'w': 320,
            'h': 360,
            'dock': 0,
            'parts': [
              for (var i = 0; i < ids.length; i++)
                {'id': ids[i], 'x': 20, 'y': i * 64, 'w': 50, 'h': 50},
            ],
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publishParts(['text', 'voice', 'capture', 'more']);
    expect(find.text('关闭'), findsNothing);
    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'mode');
    expect((calls.last.arguments as Map)['value'], 'more');

    // 原生宿主发布第二层布局，Flutter 渲染动作并把关闭请求交回宿主保存。
    await publishParts(['main', 'usage', 'close', 'back']);
    expect(find.text('截图'), findsNothing);
    expect(find.text('关闭'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('关闭悬浮球')), findsOneWidget);
    calls.clear();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), ['closeOverlay']);
    expect(tester.takeException(), isNull);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮聊天使用统一卡片输入区并可发送消息', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'workspace' &&
          (call.arguments as Map)['method'] == 'send') {
        return {'key': 'draft:1', 'generation': 7, 'revision': 2, 'draft': ''};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    tester.view.physicalSize = const Size(368, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 368,
      'h': 420,
      'dock': 0,
      'parts': [
        {'id': 'chat', 'x': 0, 'y': 0, 'w': 340, 'h': 380},
      ],
    });
    await publish('state', {
      'generation': 7,
      'revision': 1,
      'key': 'draft:1',
      'draft': '',
    });

    expect(find.byKey(const Key('windows-overlay-composer')), findsOneWidget);
    expect(find.byType(ChatComposerSurface), findsOneWidget);
    expect(find.byType(ChatSendButton), findsOneWidget);

    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.decoration?.filled, isFalse);
    expect(textField.decoration?.border, InputBorder.none);
    expect(textField.decoration?.enabledBorder, InputBorder.none);
    expect(textField.decoration?.focusedBorder, InputBorder.none);

    await tester.enterText(find.byType(TextField), '你好');
    await tester.pumpAndSettle();
    calls.clear();
    await tester.tap(find.byKey(const Key('windows-overlay-send')));
    await tester.pumpAndSettle();

    expect(
      calls.any(
        (call) =>
            call.method == 'workspace' &&
            (call.arguments as Map)['method'] == 'send' &&
            ((call.arguments as Map)['args'] as Map)['text'] == '你好',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('小窗无重复转圈、展示过程与文件交付卡片、且菜单不溢出到悬浮球', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    tester.view.physicalSize = const Size(440, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);

    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    await publish('layout', {
      'w': 440,
      'h': 480,
      'dock': 0,
      'parts': [
        {'id': 'chat', 'x': 0, 'y': 0, 'w': 340, 'h': 440},
        {'id': 'ball', 'x': 360, 'y': 200, 'w': 56, 'h': 56},
      ],
    });

    // 运行中只允许状态栏 1 个转圈，列表底部不再重复转圈。
    await publish('state', {
      'generation': 9,
      'revision': 1,
      'key': 'draft:9',
      'draft': '',
      'running': true,
      'phase': 'requestingModel',
      'processOperations': [
        {'id': 'op1', 'label': '新建资料文件 · 潮汐档案.txt', 'status': 'succeeded'},
      ],
      'deliveries': [
        {
          'fileId': 'f-novel',
          'name': '潮汐档案.txt',
          'kind': 'text',
          'characters': 10200,
          'lines': 380,
        },
      ],
    });
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.byKey(const Key('windows-overlay-process-summary')),
      findsOneWidget,
    );
    expect(find.text('正在处理 · 1 项操作'), findsOneWidget);
    expect(
      find.byKey(const Key('windows-overlay-delivery-f-novel')),
      findsOneWidget,
    );

    // 点击文件交付卡片直接打开完整会话。
    calls.clear();
    await tester.tap(find.byKey(const Key('windows-overlay-delivery-f-novel')));
    await tester.pump();
    expect(calls.any((call) => call.method == 'openMain'), isTrue);

    // 失败态不显示转圈。
    await publish('state', {
      'generation': 9,
      'revision': 2,
      'key': 'draft:9',
      'draft': '',
      'running': false,
      'phase': 'failed',
    });
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // 右上角「会话选项」菜单右对齐于按钮，不得溢出小窗（x <= 340）蔓延到悬浮球。
    await tester.tap(find.byTooltip('会话选项'));
    await tester.pumpAndSettle();
    final menuItem = find.text('打开完整会话');
    expect(menuItem, findsOneWidget);
    final itemRect = tester.getRect(menuItem);
    expect(itemRect.right, lessThanOrEqualTo(340));

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('悬浮球支持运行期同步主题、界面比例与动效曲线', (tester) async {
    const channel = MethodChannel('mission_book/windows_overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> publish(String method, Object? arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final themeSettings = ThemeSettings(
      read: () async => 'light',
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    await themeSettings.load();
    await tester.pumpWidget(
      WindowsAssistantOverlayApp(themeSettings: themeSettings),
    );
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(Scaffold))).brightness,
      Brightness.light,
    );

    await publish('theme', 'dark');
    expect(
      Theme.of(tester.element(find.byType(Scaffold))).brightness,
      Brightness.dark,
    );

    await publish('uiScale', 'high');
    final scaledContext = tester.element(find.byType(Scaffold));
    expect(MediaQuery.textScalerOf(scaledContext).scale(10), closeTo(11, 0.01));

    await publish('motion', {
      'preference': 'reduced',
      'curveStyle': 'snappy',
    });
    expect(
      MediaQuery.disableAnimationsOf(tester.element(find.byType(Scaffold))),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
