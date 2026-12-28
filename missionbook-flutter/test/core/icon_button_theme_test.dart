import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_top_bar.dart';

void main() {
  testWidgets('有底色容器内的普通图标按钮悬停时只显示 32dp 圆形反馈', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          appBar: AppTopBar(
            title: 't',
            actions: [
              IconButton(
                key: const Key('bar'),
                icon: const Icon(Icons.settings),
                onPressed: () {},
              ),
            ],
          ),
          body: Center(
            child: Card(
              color: Colors.white,
              child: IconButton(
                key: const Key('card'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    for (final key in const [Key('card'), Key('bar')]) {
      await gesture.moveTo(tester.getCenter(find.byKey(key)));
      await tester.pumpAndSettle();

      final coloredBoxes = tester.widgetList<ColoredBox>(
        find.descendant(of: find.byKey(key), matching: find.byType(ColoredBox)),
      );
      expect(coloredBoxes.where((box) => box.color.a > 0), isEmpty);

      final feedback = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final decoration = feedback.decoration! as ShapeDecoration;
      expect(decoration.color!.a, greaterThan(0));
      expect(decoration.shape, isA<StadiumBorder>());

      // 不允许再叠加一层 48dp 悬停圆（双环）。
      final ink = tester.widget<InkWell>(
        find.descendant(of: find.byKey(key), matching: find.byType(InkWell)),
      );
      expect(ink.overlayColor?.resolve({WidgetState.hovered})?.a ?? 0, 0);
    }
  });
}
