import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_mode_view.dart';
import 'package:mission_book/presentation/assistant/settings/development_mode_settings_page.dart';

Future<double> readingPaddingAt(WidgetTester tester, Size size) async {
  var value = -1.0;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Builder(
        builder: (context) {
          value = AppLayout.assistantReadingPadding(context);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return value;
}

void main() {
  test('窗口分档同时看宽高，915×412 横屏归为 compact', () {
    expect(AppLayout.compactHeight, 480);
    expect(AppLayout.windowClassForSize(320, 568), WindowClass.compact);
    expect(AppLayout.windowClassForSize(390, 844), WindowClass.compact);
    expect(AppLayout.windowClassForSize(600, 960), WindowClass.medium);
    expect(AppLayout.windowClassForSize(840, 1280), WindowClass.expanded);
    expect(AppLayout.windowClassForSize(1024, 1366), WindowClass.expanded);
    expect(AppLayout.windowClassForSize(1440, 900), WindowClass.expanded);
    expect(AppLayout.windowClassForSize(915, 412), WindowClass.compact);
    // 原有只看宽度的入口保持不变，避免影响其他页面。
    expect(AppLayout.windowClassForWidth(915), WindowClass.expanded);
  });

  test('开发常驻侧栏门槛随字号提高并受高度约束', () {
    expect(AppLayout.workbenchSplitMinWidth, 1000);
    expect(AppLayout.assistantReadingMaxWidth, 820);
    expect(
      AppLayout.showsPersistentAssistantSidebar(
        width: 1024,
        height: 1366,
        textScale: 1,
      ),
      isTrue,
    );
    expect(
      AppLayout.showsPersistentAssistantSidebar(
        width: 840,
        height: 1280,
        textScale: 1,
      ),
      isFalse,
    );
    expect(
      AppLayout.showsPersistentAssistantSidebar(
        width: 1024,
        height: 412,
        textScale: 1,
      ),
      isFalse,
    );
    expect(
      AppLayout.showsPersistentAssistantSidebar(
        width: 1900,
        height: 1200,
        textScale: 2,
      ),
      isFalse,
    );
    expect(
      AppLayout.showsPersistentAssistantSidebar(
        width: 2000,
        height: 1200,
        textScale: 2,
      ),
      isTrue,
    );
  });

  testWidgets('开发阅读边距窄屏 16、其余 24', (tester) async {
    expect(await readingPaddingAt(tester, const Size(320, 568)), 16);
    expect(await readingPaddingAt(tester, const Size(600, 960)), 24);
    expect(await readingPaddingAt(tester, const Size(915, 412)), 16);
    expect(await readingPaddingAt(tester, const Size(840, 1280)), 24);
  });

  testWidgets('设置页宽屏两列、窄屏单列', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = DevelopmentModeController(supported: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: DevelopmentModeSettingsPage(controller: controller),
      ),
    );
    // initialize() 读取设置与刷新状态分别带 2 秒 / 5 秒超时，先后推进使计时器结束。
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('运行方式')).dy,
      tester.getTopLeft(find.text('本机环境')).dy,
    );
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('运行方式')).dy,
      lessThan(tester.getTopLeft(find.text('本机环境')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('软键盘弹出时输入区仍在布局内', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = DevelopmentModeController(supported: false);
    addTearDown(controller.dispose);
    final input = TextEditingController(text: '测试输入');
    addTearDown(input.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(viewInsets: const EdgeInsets.only(bottom: 300)),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            children: [
              const Expanded(child: SizedBox()),
              DevelopmentComposer(
                controller: controller,
                input: input,
                focusNode: focus,
                onSend: () async {},
                onStop: () {},
                onOpenSettings: () {},
                onPickWorkspace: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final composer = find.byKey(const Key('development-composer'));
    expect(composer, findsOneWidget);
    expect(tester.getRect(composer).bottom, lessThanOrEqualTo(844 - 300));
    expect(tester.takeException(), isNull);
  });
}
