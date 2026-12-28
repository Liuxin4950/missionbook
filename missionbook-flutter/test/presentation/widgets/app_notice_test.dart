import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_notice.dart';

const _bannerKey = Key('app-top-notice');

Future<BuildContext> _open(
  WidgetTester tester, {
  Size size = const Size(800, 600),
  double textScale = 1,
  bool accessibleNavigation = false,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  late BuildContext pageContext;
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          accessibleNavigation: accessibleNavigation,
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) {
          pageContext = context;
          return const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: TextField(key: Key('composer')),
            ),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return pageContext;
}

void main() {
  testWidgets('同帧多次提示只保留最新一条，空消息不替换现有提示', (tester) async {
    final context = await _open(tester);
    for (var i = 0; i < 30; i++) {
      showAppNotice(context, '提示 $i');
    }
    showAppNotice(context, '   ');
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsOneWidget);
    expect(find.text('提示 29'), findsOneWidget);
    expect(find.text('提示 0'), findsNothing);
    expect(tester.getCenter(find.byKey(_bannerKey)).dx, closeTo(400, 1));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('替换提示重新计时，旧计时器不会提前关闭新提示', (tester) async {
    final context = await _open(tester);
    showAppNotice(context, '旧提示');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    showAppNotice(context, '新提示');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('新提示'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsNothing);
  });

  testWidgets('操作只执行一次且立即关闭，关闭按钮可用并支持重复清理', (tester) async {
    final context = await _open(tester);
    var count = 0;
    showAppNotice(
      context,
      '链接已准备',
      action: (label: '复制链接', onPressed: () => count++),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制链接'));
    await tester.tap(find.text('复制链接'));
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.byKey(_bannerKey), findsNothing);
    showAppNotice(context, '手动关闭');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pumpAndSettle();
    AppNotice.maybeOf(context)!.dismiss();
    expect(find.byKey(_bannerKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有操作的提示保留八秒，普通提示三秒后关闭', (tester) async {
    final context = await _open(tester);
    showAppNotice(context, '操作提示', action: (label: '同步中心', onPressed: () {}));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('操作提示'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsNothing);
    showAppNotice(context, '普通提示');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsNothing);
  });

  testWidgets('读屏模式下带操作提示不自动消失，普通提示仍自动关闭', (tester) async {
    final context = await _open(tester, accessibleNavigation: true);
    showAppNotice(context, '需要操作', action: (label: '同步中心', onPressed: () {}));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('需要操作'), findsOneWidget);
    showAppNotice(context, '已完成');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byKey(_bannerKey), findsNothing);
  });

  testWidgets('键盘弹出时顶部安全区正确，底部输入框仍可点击输入且不失焦', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetViewInsets);
    final context = await _open(tester, size: const Size(390, 844));
    final composer = find.byKey(const Key('composer'));
    await tester.tap(composer);
    await tester.enterText(composer, '原草稿');
    showAppNotice(context, '通知状态已刷新');
    await tester.pumpAndSettle();
    final bannerRect = tester.getRect(find.byKey(_bannerKey));
    final composerRect = tester.getRect(composer);
    expect(bannerRect.top, greaterThanOrEqualTo(24));
    expect(bannerRect.bottom, lessThan(composerRect.top));
    expect(composerRect.bottom, lessThanOrEqualTo(844 - 280));
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await tester.tap(composer);
    await tester.enterText(composer, '继续输入');
    expect(find.text('继续输入'), findsOneWidget);
    AppNotice.maybeOf(context)!.dismiss();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('320宽双倍半字体长消息与操作可达，${dark ? '深色' : '浅色'}主题无溢出', (tester) async {
      final context = await _open(
        tester,
        size: const Size(320, 640),
        textScale: 2.5,
        theme: dark ? AppTheme.dark : AppTheme.light,
      );
      var count = 0;
      showAppNotice(
        context,
        List.filled(20, '同步尚未完成，请检查网络后重试。').join(),
        action: (label: '打开同步中心', onPressed: () => count++),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(find.byKey(_bannerKey));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(rect.height, lessThanOrEqualTo(640 * .35));
      await tester.tap(find.text('打开同步中心'));
      await tester.pumpAndSettle();
      expect(count, 1);
      expect(find.byKey(_bannerKey), findsNothing);
    });
  }

  testWidgets('来源页面销毁后操作不再回调，根层提示仍可关闭', (tester) async {
    final context = await _open(tester);
    late BuildContext routeContext;
    final navigator = Navigator.of(context);
    navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (context) {
          routeContext = context;
          return const Scaffold(body: Text('临时页面'));
        },
      ),
    );
    await tester.pumpAndSettle();
    var count = 0;
    showAppNotice(
      routeContext,
      '页面操作',
      action: (label: '同步中心', onPressed: () => count++),
    );
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(routeContext.mounted, isFalse);
    await tester.tap(find.text('同步中心'));
    await tester.pumpAndSettle();
    expect(count, 0);
    expect(find.byKey(_bannerKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('整个窗口销毁后取消计时器，不留定时回调或异常', (tester) async {
    final context = await _open(tester);
    showAppNotice(context, '窗口提示');
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });
}
