import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/missions/shared/mission_execution_display.dart';

void main() {
  testWidgets('任务分区按实际宽度分列并在缩放后保留输入', (tester) async {
    final controller = TextEditingController(text: '需要保留的材料草稿');
    addTearDown(controller.dispose);

    Future<void> pump(double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MissionPageBody(
              children: [
                MissionSectionGrid(
                  children: [
                    const SizedBox(key: Key('first-section'), height: 120),
                    TextField(
                      key: const Key('second-section'),
                      controller: controller,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.reset);
    await pump(1200);
    final wideFirst = tester.getRect(find.byKey(const Key('first-section')));
    final wideSecond = tester.getRect(find.byKey(const Key('second-section')));
    expect(wideSecond.left, greaterThan(wideFirst.left));
    expect(wideSecond.top, wideFirst.top);

    await tester.enterText(
      find.byKey(const Key('second-section')),
      '宽窄屏切换后仍保留这段文字',
    );
    await pump(390);
    final narrowFirst = tester.getRect(find.byKey(const Key('first-section')));
    final narrowSecond = tester.getRect(
      find.byKey(const Key('second-section')),
    );
    expect(narrowSecond.left, narrowFirst.left);
    expect(narrowSecond.top, greaterThanOrEqualTo(narrowFirst.bottom));
    expect(controller.text, '宽窄屏切换后仍保留这段文字');
    expect(tester.takeException(), isNull);
  });
}
