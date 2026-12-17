import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/presentation/assistant/desktop/windows_assistant_overlay.dart';

void main() {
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
      'h': 400,
      'dock': 0,
      'parts': [
        {'id': 'pending', 'x': 0, 'y': 0, 'w': 340, 'h': 380},
        {'id': 'ball', 'x': 304, 'y': 344, 'w': 56, 'h': 56},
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
}
