import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_top_bar.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';

const _windowSize = Size(2400, 900);

Future<void> _pumpPage(WidgetTester tester, {required bool? fullWidth}) async {
  tester.view.physicalSize = _windowSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final page = Scaffold(
    appBar: const AppTopBar(title: '页面'),
    body: Builder(
      builder: (context) => Center(
        child: ConstrainedBox(
          key: const Key('page-content-frame'),
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, AppLayout.maxPageWidth),
          ),
          child: const SizedBox(
            key: Key('page-content'),
            width: double.infinity,
            height: 40,
          ),
        ),
      ),
    ),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: fullWidth == null
          ? page
          : PageSurfaceScope(fullWidth: fullWidth, child: page),
    ),
  );
}

void main() {
  testWidgets('没有右栏外壳时保持页面自己的阅读限宽', (tester) async {
    await _pumpPage(tester, fullWidth: null);

    expect(
      tester.getSize(find.byKey(const Key('page-content-frame'))).width,
      AppLayout.maxPageWidth,
    );
  });

  testWidgets('并排右栏保留阅读限宽', (tester) async {
    await _pumpPage(tester, fullWidth: false);

    expect(
      tester.getSize(find.byKey(const Key('page-content-frame'))).width,
      AppLayout.maxPageWidth,
    );
  });

  testWidgets('全屏子页与主工作区共用宽限宽，顶栏同步对齐', (tester) async {
    await _pumpPage(tester, fullWidth: true);

    expect(
      tester.getSize(find.byKey(const Key('page-content-frame'))).width,
      AppLayout.dashboardMaxWidth,
    );
    // 顶栏返回按钮与正文共用同一限宽：左内距 + 半触控宽。
    final inset = 24 + (_windowSize.width - AppLayout.dashboardMaxWidth) / 2;
    expect(
      tester.getCenter(find.byTooltip('返回')).dx,
      closeTo(inset + 24, 0.01),
    );
  });
}
