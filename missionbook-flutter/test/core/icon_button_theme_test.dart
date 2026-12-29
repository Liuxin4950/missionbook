import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';
import 'package:mission_book/presentation/widgets/app_help_label.dart';
import 'package:mission_book/presentation/widgets/app_menu.dart';
import 'package:mission_book/presentation/widgets/app_top_bar.dart';

Finder _inside(Finder root, Type type) =>
    find.descendant(of: root, matching: find.byType(type));

void main() {
  test('语义色文字操作继承全局反馈强度，禁用时清除已有的悬停和焦点', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final danger = theme.colorScheme.error;
      final custom = AppTheme.textActionStyle(foregroundColor: danger);
      final normal = theme.textButtonTheme.style!;
      for (final state in [
        WidgetState.hovered,
        WidgetState.pressed,
        WidgetState.focused,
      ]) {
        final color = custom.overlayColor!.resolve({state})!;
        expect(color.a, normal.overlayColor!.resolve({state})!.a);
        expect(color, danger.withValues(alpha: color.a));
        final disabled = {state, WidgetState.disabled};
        expect(custom.overlayColor!.resolve(disabled), isNull);
        final icon = AppTheme.compactFeedbackDecoration(disabled, tint: danger);
        expect(icon.color, Colors.transparent);
        expect((icon.shape as StadiumBorder).side.color, Colors.transparent);
      }
    }
  });

  testWidgets('顶栏、菜单、主标题与卡片内的普通操作只有一层 32dp 圆形悬停反馈', (tester) async {
    Widget action(String name) => IconButton(
      key: Key(name),
      icon: const Icon(Icons.settings),
      onPressed: () {},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          appBar: AppTopBar(
            title: '设置',
            actions: [
              action('bar'),
              AppMenuButton<int>(
                key: const Key('menu'),
                tooltip: '更多',
                onSelected: (_) {},
                itemBuilder: (_) => const [AppMenuItem(value: 1, label: '操作')],
              ),
            ],
          ),
          body: Column(
            children: [
              AppPageHeader(title: '记录', action: action('header')),
              Card(color: Colors.white, child: action('card')),
            ],
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    for (final name in ['card', 'header', 'bar', 'menu']) {
      final button = find.byKey(Key(name));
      await gesture.moveTo(tester.getCenter(button));
      await tester.pumpAndSettle();
      expect(tester.getSize(button), const Size.square(48), reason: name);
      expect(
        tester.getSize(_inside(button, Icon)),
        const Size.square(20),
        reason: name,
      );
      final layer = _inside(button, AnimatedContainer);
      expect(tester.getSize(layer), const Size.square(32), reason: name);
      final feedback = tester.widget<AnimatedContainer>(layer);
      final decoration = feedback.decoration! as ShapeDecoration;
      expect(decoration.color!.a, greaterThan(0));
      expect(decoration.shape, isA<StadiumBorder>());

      final boxes = tester.widgetList<ColoredBox>(_inside(button, ColoredBox));
      expect(boxes.where((box) => box.color.a > 0), isEmpty);
      final ink = tester.widget<InkWell>(_inside(button, InkWell));
      for (final state in [
        WidgetState.hovered,
        WidgetState.pressed,
        WidgetState.focused,
      ]) {
        expect(ink.overlayColor?.resolve({state})?.a ?? 0, 0, reason: name);
      }
    }
  });

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets('返回与有底色、描边操作共用 36dp 圆面，边缘仍可点，帮助不挤占父行 ${theme.brightness}', (
      tester,
    ) async {
      var taps = 0;
      void tap() => taps++;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.copyWith(
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          home: Scaffold(
            appBar: AppTopBar(
              title: '详情',
              onBack: tap,
              backButtonKey: const Key('back'),
            ),
            body: Builder(
              builder: (context) {
                final style = AppTheme.surfaceIconButtonStyle(context);
                const icon = Icon(Icons.settings);
                return Row(
                  children: [
                    IconButton.filled(
                      key: const Key('filled'),
                      style: style,
                      onPressed: tap,
                      icon: icon,
                    ),
                    IconButton.filledTonal(
                      key: const Key('tonal'),
                      style: style,
                      onPressed: tap,
                      icon: icon,
                    ),
                    IconButton.outlined(
                      key: const Key('outline'),
                      style: style,
                      onPressed: tap,
                      icon: icon,
                    ),
                    const AppHelpLabel(label: '说明', message: '帮助内容'),
                  ],
                );
              },
            ),
          ),
        ),
      );
      for (final name in ['back', 'filled', 'tonal', 'outline']) {
        final button = find.byKey(Key(name));
        final surface = _inside(button, Material);
        expect(tester.getSize(button), const Size.square(48), reason: name);
        expect(tester.getSize(surface), const Size.square(36), reason: name);
        expect(tester.getCenter(surface), tester.getCenter(button));
        expect(tester.getSize(_inside(button, Icon)), const Size.square(20));
        expect(_inside(button, AnimatedContainer), findsNothing);
        final before = taps;
        await tester.tapAt(tester.getCenter(button) + const Offset(22, 0));
        await tester.pumpAndSettle();
        expect(taps, before + 1, reason: name);
      }
      final help = find.byKey(const ValueKey('help-说明'));
      expect(tester.getSize(help), const Size.square(28));
      expect(tester.getSize(_inside(help, Icon)), const Size.square(18));
      expect(
        tester.getSize(_inside(help, AnimatedContainer)),
        const Size.square(28),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('文字操作内有留白，键盘可触发，禁用后不再响应', (tester) async {
    var taps = 0;
    Widget app(bool enabled) => MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: Center(
          child: TextButton(
            autofocus: true,
            onPressed: enabled ? () => taps++ : null,
            child: const Text('展开全文'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    final text = tester.getRect(find.text('展开全文'));
    final button = find.byType(TextButton);
    final surface = tester.getRect(_inside(button, Material));
    expect(text.left - surface.left, greaterThanOrEqualTo(AppMetrics.spaceMd));
    expect(
      surface.bottom - text.bottom,
      greaterThanOrEqualTo(AppMetrics.spaceSm),
    );
    expect(
      tester.getSize(button).height,
      greaterThanOrEqualTo(AppMetrics.touchTargetMin),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 1);
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 1);
  });
}
