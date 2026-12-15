import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/chat/development_web_surface_linux.dart';

void main() {
  const channel = MethodChannel('mission_book/linux_web_view');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'goBack' ? true : null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('逻辑坐标不乘 DPR，隐藏后保留页面，URL 变化才重新加载', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey<LinuxDevelopmentWebSurfaceState>();
    Future<void> pump({
      bool active = true,
      String url = 'http://127.0.0.1:1234/',
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.only(left: 120, top: 64),
              child: LinuxDevelopmentWebSurface(
                key: key,
                launchUrl: url,
                active: active,
                onOpenExternal: () {},
                onSwitchToNative: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pump();
    final first =
        calls.singleWhere((call) => call.method == 'open').arguments as Map;
    expect(first['x'], 120);
    expect(first['y'], 64);
    expect(first['width'], 680);
    expect(first['height'], 536);
    expect(first['visible'], isTrue);
    await pump(active: false);
    expect((calls.last.arguments as Map)['visible'], isFalse);
    await pump();
    expect(calls.where((call) => call.method == 'open'), hasLength(1));
    expect((calls.last.arguments as Map)['visible'], isTrue);
    expect(await key.currentState!.goBack(), isTrue);
    key.currentState!.reload();
    await tester.pump();
    expect(calls.any((call) => call.method == 'reload'), isTrue);
    await pump(url: 'http://127.0.0.1:5678/');
    expect(calls.where((call) => call.method == 'open'), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(calls.last.method, 'close');
  });

  testWidgets('原生窗口关闭后可重试重建，加载失败后可以刷新', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinuxDevelopmentWebSurface(
            launchUrl: 'http://127.0.0.1:1234/',
            active: true,
            onOpenExternal: () {},
            onSwitchToNative: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    Future<void> event(String type) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('event', {'type': type}),
            ),
            (_) {},
          );
      await tester.pump();
    }

    await event('closed');
    expect(find.text('内嵌浏览器已关闭，请重试加载。'), findsOneWidget);
    await tester.tap(find.text('重试加载'));
    await tester.pump();
    expect(calls.where((call) => call.method == 'open'), hasLength(2));
    await event('loadFailed');
    expect((calls.last.arguments as Map)['visible'], isFalse);
    await tester.tap(find.text('重试加载'));
    await tester.pump();
    expect(calls.any((call) => call.method == 'reload'), isTrue);
    expect((calls.last.arguments as Map)['visible'], isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('同帧替换网页实例后新组件仍能收到原生事件', (tester) async {
    for (final port in [1234, 5678]) {
      await tester.pumpWidget(
        MaterialApp(
          home: LinuxDevelopmentWebSurface(
            key: ValueKey(port),
            launchUrl: 'http://127.0.0.1:$port/',
            active: true,
            onOpenExternal: () {},
            onSwitchToNative: () {},
          ),
        ),
      );
      await tester.pump();
    }
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('event', {'type': 'closed'}),
          ),
          (_) {},
        );
    await tester.pump();
    expect(find.text('重试加载'), findsOneWidget);
  });

  testWidgets('弹出路由时隐藏子窗口，返回后恢复同一个网页', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: LinuxDevelopmentWebSurface(
            launchUrl: 'http://127.0.0.1:1234/',
            active: true,
            onOpenExternal: () {},
            onSwitchToNative: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('设置页')),
      ),
    );
    await tester.pumpAndSettle();
    expect((calls.last.arguments as Map)['visible'], isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect((calls.last.arguments as Map)['visible'], isTrue);
    expect(calls.where((call) => call.method == 'open'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
