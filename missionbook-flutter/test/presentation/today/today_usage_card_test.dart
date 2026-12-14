import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/today/today_usage_card.dart';

import '../../support/usage_fakes.dart';

Widget _host(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(
    body: Center(child: SizedBox(width: 340, child: child)),
  ),
);

void main() {
  testWidgets('屏幕使用卡片按所选日期读取 24 小时分布并显示两个口径', (tester) async {
    final service = FakeUsageService();
    await tester.pumpWidget(
      _host(
        TodayUsageCard(
          service: service,
          date: DateTime(2026, 12, 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('屏幕使用 · 12月1日'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('today-usage-total'))).data,
      '亮屏 1 小时 30 分钟 · 应用前台 1 小时 0 分钟 · 关闭 30 分钟',
    );
    expect(find.byKey(const Key('today-usage-chart')), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    expect(service.queries, hasLength(1));
    expect(service.queries.single.groupBy, 'hour');
    expect(service.queries.single.start, DateTime(2026, 12, 1));
    expect(service.queries.single.end, DateTime(2026, 12, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('未开启应用感知时给出开启提示且不查询', (tester) async {
    final service = FakeUsageService(enabled: false);
    await tester.pumpWidget(
      _host(TodayUsageCard(service: service, date: DateTime(2026, 12, 2))),
    );
    await tester.pumpAndSettle();

    expect(find.text('开启应用感知后可查看亮屏与应用前台'), findsOneWidget);
    expect(find.byKey(const Key('today-usage-total')), findsNothing);
    expect(service.queries, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('读取失败保留提示并可重试到成功', (tester) async {
    final service = FakeUsageService(failing: true);
    await tester.pumpWidget(
      _host(TodayUsageCard(service: service, date: DateTime(2026, 12, 2))),
    );
    await tester.pumpAndSettle();

    expect(find.text('读取失败，请稍后重试'), findsOneWidget);
    expect(find.byKey(const Key('today-usage-total')), findsNothing);

    service.failing = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today-usage-total')), findsOneWidget);
    expect(service.queries, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有使用记录时提示为空，不显示零值图表', (tester) async {
    final service = FakeUsageService(empty: true);
    await tester.pumpWidget(
      _host(TodayUsageCard(service: service, date: DateTime(2026, 12, 2))),
    );
    await tester.pumpAndSettle();

    expect(find.text('这一天还没有使用记录'), findsOneWidget);
    expect(find.byKey(const Key('today-usage-chart')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情入口交回页面打开完整使用页', (tester) async {
    var opened = 0;
    final service = FakeUsageService();
    await tester.pumpWidget(
      _host(
        TodayUsageCard(
          service: service,
          date: DateTime(2026, 12, 2),
          onOpen: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('today-usage-open')));
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });
}
