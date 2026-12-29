import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_menu.dart';

void main() {
  testWidgets('弹出菜单的状态底色只在圆角行内，正文留白，禁用项不可选且键盘可退出', (tester) async {
    final selections = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: AppMenuButton<int>(
            tooltip: '切换模式',
            onSelected: selections.add,
            itemBuilder: (_) => const [
              AppMenuItem(value: 1, label: '规划', selected: true),
              AppMenuItem(value: 2, label: '开发', selected: false),
              AppMenuItem(value: 3, label: '不可用', enabled: false),
            ],
          ),
        ),
      ),
    );
    final button = find.byTooltip('切换模式');
    await tester.tap(button);
    await tester.pumpAndSettle();
    final selected = find.widgetWithText(AppMenuItem<int>, '规划');
    final normal = find.widgetWithText(AppMenuItem<int>, '开发');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(normal));
    await tester.pumpAndSettle();
    for (final item in [selected, normal]) {
      final shape = tester.widget<Material>(
        find.descendant(of: item, matching: find.byType(Material)).first,
      );
      expect(shape.clipBehavior, Clip.antiAlias);
      expect(shape.borderRadius, BorderRadius.circular(12));
      expect(shape.color!.a, item == selected ? 1 : 0);
      final rect = tester.getRect(item);
      final label = tester.getRect(
        find.descendant(of: item, matching: find.byType(Text)),
      );
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(label.left - rect.left, greaterThanOrEqualTo(12));
      expect(label.top - rect.top, greaterThanOrEqualTo(8));
    }
    Rect row(Finder item) => tester.getRect(
      find.descendant(of: item, matching: find.byType(Material)).first,
    );
    expect(row(normal).top - row(selected).bottom, 4);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('不可用'));
    await tester.pumpAndSettle();
    expect(selections, isEmpty);
    expect(normal, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(normal, findsNothing);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开发'));
    await tester.pumpAndSettle();
    expect(selections, [2]);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('窄屏操作菜单按平台定位、取消及返回唯一选择 $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        tester.view.physicalSize = const Size(320, 620);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final values = <int?>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: Builder(
                  builder: (anchor) => IconButton(
                    tooltip: '更多',
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () async {
                      values.add(
                        await showAppActions(anchor, const [
                          AppMenuAction(
                            1,
                            '下载为 Markdown (.md)',
                            Icons.download_outlined,
                          ),
                          AppMenuAction(
                            2,
                            '从这里分支',
                            Icons.call_split,
                            subtitle: '保留原会话',
                          ),
                        ]),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        final trigger = find.byTooltip('更多');
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        if (platform == TargetPlatform.windows) {
          expect(find.byType(BottomSheet), findsNothing);
          expect(tester.getTopLeft(find.text('从这里分支')).dy, lessThan(200));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          expect(find.byType(BottomSheet), findsOneWidget);
          final first = tester.getRect(
            find.widgetWithText(ListTile, '下载为 Markdown (.md)'),
          );
          final second = tester.getRect(find.widgetWithText(ListTile, '从这里分支'));
          expect(first.height, greaterThanOrEqualTo(48));
          expect(second.top - first.bottom, 4);
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(values, [null]);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.tap(find.text('从这里分支'));
        await tester.pumpAndSettle();
        expect(values, [null, 2]);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
