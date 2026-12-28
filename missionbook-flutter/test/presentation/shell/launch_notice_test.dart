import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/app.dart';
import 'package:mission_book/presentation/widgets/app_notice.dart';

void main() {
  testWidgets('嵌套路由共用提示，顶部避让系统安全区，操作只触发一次', (tester) async {
    var count = 0;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.padding = FakeViewPadding(top: 36);
    addTearDown(tester.view.resetPadding);
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('内容')),
          ),
        ),
      ),
    );
    final context = tester.element(find.text('内容'));
    showAppNotice(context, '旧提示');
    showAppNotice(
      context,
      '新提示',
      action: (
        label: '复制链接',
        onPressed: () {
          count++;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧提示'), findsNothing);
    expect(find.text('新提示'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('app-top-notice'))).dy,
      greaterThanOrEqualTo(36),
    );
    await tester.tap(find.text('复制链接'));
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('新提示'), findsNothing);
  });

  testWidgets('恢复提示展示后清空，工作区重建不重放', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    Future<void> buildWorkspace() => tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );

    await buildWorkspace();
    final notice = LaunchNotice()..publish('备份已恢复：1 项任务');

    expect(notice.show(navigatorKey.currentState?.overlay), isTrue);
    expect(notice.hasPending, isFalse);
    await tester.pump();
    expect(find.text('备份已恢复：1 项任务'), findsOneWidget);

    // 提示消费后清空：工作区重建（读取同一个 holder）不会再展示旧状态。
    AppNotice.forOverlay(navigatorKey.currentState?.overlay)!.dismiss();
    await tester.pumpAndSettle();
    expect(find.text('备份已恢复：1 项任务'), findsNothing);

    await buildWorkspace();
    expect(notice.show(navigatorKey.currentState?.overlay), isFalse);
    await tester.pump();
    expect(find.text('备份已恢复：1 项任务'), findsNothing);
  });
}
