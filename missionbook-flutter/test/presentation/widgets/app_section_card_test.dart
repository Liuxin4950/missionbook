import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/layout/ui_scale_scope.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';
import 'package:mission_book/presentation/widgets/app_common_widgets.dart';

const _boundaryKey = Key('card-boundary');

Widget _host(ThemeData theme, Widget card) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: Center(
      child: UiScaleScope(
        factor: 1.2,
        child: RepaintBoundary(
          key: _boundaryKey,
          child: SizedBox(width: 240, child: card),
        ),
      ),
    ),
  ),
);

Future<List<int>> _sampleCard(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundaryKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final pixels = (await image.toByteData())!;
      final middleRow = image.height ~/ 2;
      return [
        // Sample inside the left padding and outside the rounded corner.
        pixels.getUint32((middleRow * image.width + 6) * 4),
        pixels.getUint32(0),
      ];
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets('${theme.brightness} 卡片留白可悬停、点击及用键盘打开', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        _host(
          theme,
          AppSectionCard.action(
            onTap: () => opened++,
            child: const Text('应用使用'),
          ),
        ),
      );
      final card = tester.getRect(find.byType(AppSectionCard));
      final edge = Offset(card.left + 6, card.center.dy);
      final resting = await _sampleCard(tester);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(edge);
      await tester.pumpAndSettle();
      final hovered = await _sampleCard(tester);
      expect(hovered.first, isNot(resting.first));
      expect(hovered.last, resting.last);
      await tester.tapAt(edge);
      expect(opened, 1);

      await mouse.removePointer();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect((await _sampleCard(tester)).first, isNot(resting.first));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, 2);
    });
  }

  testWidgets('卡片主操作与卡内按钮各自响应', (tester) async {
    var opened = 0;
    var edited = 0;
    await tester.pumpWidget(
      _host(
        AppTheme.light,
        AppSectionCard.action(
          onTap: () => opened++,
          child: Row(
            children: [
              const Expanded(child: Text('记录')),
              IconButton(
                tooltip: '编辑',
                onPressed: () => edited++,
                icon: const Icon(Icons.edit),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('编辑'));
    expect(edited, 1);
    expect(opened, 0);
    await tester.tap(find.text('记录'));
    expect(opened, 1);
  });

  testWidgets('无主操作时，卡片留白不出现悬停底色', (tester) async {
    await tester.pumpWidget(
      _host(
        AppTheme.light,
        const AppSectionCard.action(onTap: null, child: Text('应用使用')),
      ),
    );
    final resting = await _sampleCard(tester);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final card = tester.getRect(find.byType(AppSectionCard));
    await mouse.moveTo(Offset(card.left + 6, card.center.dy));
    await tester.pumpAndSettle();
    expect(await _sampleCard(tester), resting);
    await mouse.removePointer();
  });

  testWidgets('交互行继承主题悬停反馈，选中时可关闭悬停叠色', (tester) async {
    Future<void> showRow({required bool selected}) => tester.pumpWidget(
      _host(
        AppTheme.light,
        AppInteractiveSurface(
          selected: selected,
          showHoverWhenSelected: false,
          onTap: () {},
          child: const Text('导航'),
        ),
      ),
    );

    await showRow(selected: false);
    final row = tester.getRect(find.byType(AppInteractiveSurface));
    final edge = Offset(row.left + 6, row.center.dy);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final resting = await _sampleCard(tester);
    await mouse.moveTo(edge);
    await tester.pumpAndSettle();
    expect((await _sampleCard(tester)).first, isNot(resting.first));

    await mouse.moveTo(Offset.zero);
    await showRow(selected: true);
    await tester.pumpAndSettle();
    final selected = await _sampleCard(tester);
    await mouse.moveTo(edge);
    await tester.pumpAndSettle();
    expect(await _sampleCard(tester), selected);
    await mouse.removePointer();
  });
}
