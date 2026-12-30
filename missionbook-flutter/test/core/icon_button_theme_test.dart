import 'package:flutter/foundation.dart';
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
        expect(custom.overlayColor!.resolve(disabled), Colors.transparent);
        final icon = AppTheme.compactFeedbackDecoration(disabled, tint: danger);
        expect(icon.color, Colors.transparent);
        expect((icon.shape as StadiumBorder).side.color, Colors.transparent);
      }
    }
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets(
        '常规图标按钮与返回、底色、描边按钮共用 36dp 单层圆面与 48dp 热区 ($platform, ${theme.brightness})',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            var taps = 0;
            void tap() => taps++;
            Widget action(String name) => IconButton(
              key: Key(name),
              icon: const Icon(Icons.settings),
              onPressed: tap,
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: theme.copyWith(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                home: Scaffold(
                  appBar: AppTopBar(
                    title: '设置',
                    onBack: tap,
                    backButtonKey: const Key('back'),
                    actions: [
                      action('bar'),
                      AppMenuButton<int>(
                        key: const Key('menu'),
                        tooltip: '更多',
                        onSelected: (_) {},
                        itemBuilder: (_) => const [
                          AppMenuItem(value: 1, label: '操作'),
                        ],
                      ),
                    ],
                  ),
                  body: Builder(
                    builder: (context) {
                      final style = AppTheme.surfaceIconButtonStyle(context);
                      const icon = Icon(Icons.settings);
                      return Column(
                        children: [
                          AppPageHeader(title: '记录', action: action('header')),
                          Card(color: theme.colorScheme.surfaceContainerLow, child: action('card')),
                          Row(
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
                              AppMenuButton<int>(
                                key: const Key('compact-menu'),
                                tooltip: '行内操作',
                                compact: true,
                                onSelected: (_) {},
                                itemBuilder: (_) => const [
                                  AppMenuItem(value: 1, label: '重命名'),
                                ],
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            );

            final gesture = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await gesture.addPointer(location: Offset.zero);
            addTearDown(gesture.removePointer);

            final expectedHoverAlpha = theme.iconButtonTheme.style!
                .overlayColor!
                .resolve({WidgetState.hovered})!
                .a;
            for (final name in [
              'card',
              'header',
              'bar',
              'menu',
              'back',
              'filled',
              'tonal',
              'outline',
            ]) {
              final button = find.byKey(Key(name));
              await gesture.moveTo(tester.getCenter(button));
              await tester.pumpAndSettle();
              final surface = _inside(button, Material).first;
              expect(
                tester.getSize(button),
                const Size.square(AppMetrics.touchTargetMin),
                reason: name,
              );
              expect(
                tester.getSize(surface),
                const Size.square(AppMetrics.iconButtonSurface),
                reason: name,
              );
              expect(
                tester.getCenter(surface),
                tester.getCenter(button),
                reason: name,
              );
              expect(
                tester.getSize(_inside(button, Icon)),
                const Size.square(AppMetrics.iconMd),
                reason: name,
              );
              final material = tester.widget<Material>(surface);
              expect(material.shape, isA<CircleBorder>(), reason: name);
              expect(
                _inside(button, AnimatedContainer),
                findsNothing,
                reason: '$name 不应再叠加内嵌 AnimatedContainer 双重圆',
              );
              final ink = tester.widget<InkWell>(_inside(button, InkWell));
              expect(
                ink.overlayColor?.resolve({WidgetState.hovered})?.a,
                closeTo(expectedHoverAlpha, 0.001),
                reason: '$name hover alpha',
              );
              expect(
                ink.overlayColor?.resolve({
                  WidgetState.hovered,
                  WidgetState.disabled,
                }),
                Colors.transparent,
                reason: '$name disabled hover',
              );
              if (name != 'menu') {
                final before = taps;
                await tester.tapAt(
                  tester.getCenter(button) + const Offset(22, 0),
                );
                await tester.pumpAndSettle();
                expect(taps, before + 1, reason: '$name 边缘命中');
              }
            }

            for (final compact in [
              find.byKey(const ValueKey('help-说明')),
              find.byKey(const Key('compact-menu')),
            ]) {
              expect(
                tester.getSize(compact),
                const Size.square(AppMetrics.inlineHelpSize),
              );
              expect(
                tester.getSize(_inside(compact, Material).first),
                const Size.square(AppMetrics.inlineHelpSize),
              );
              expect(
                tester.getSize(_inside(compact, Icon)),
                const Size.square(AppMetrics.iconSm),
              );
              expect(_inside(compact, AnimatedContainer), findsNothing);
            }
            expect(tester.takeException(), isNull);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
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
