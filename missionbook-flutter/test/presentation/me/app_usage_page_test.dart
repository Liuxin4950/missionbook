import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/presentation/me/app_usage_page.dart';

import '../../support/usage_fakes.dart';

/// 今天（2026-12-02）的应用前台 1 小时、亮屏 1.5 小时，上一周期 30 分钟。
FakeUsageService fakeUsageService() => FakeUsageService(
  ranking: const [
    AppUsageItem(key: 'com.example.a', label: '应用A', seconds: 1800, share: 0.5),
    AppUsageItem(key: 'com.example.b', label: '应用B', seconds: 1800, share: 0.5),
  ],
  days: [
    AppUsageDay(
      date: DateTime(2026, 11, 27),
      appSeconds: 1200,
      screenSeconds: 2400,
    ),
    AppUsageDay(
      date: DateTime(2026, 11, 28),
      appSeconds: 2400,
      screenSeconds: 3000,
    ),
  ],
  sessions: [
    AppUsageItem(
      key: 'com.example.a',
      label: '应用A',
      seconds: 1800,
      start: DateTime(2026, 12, 2, 17),
      end: DateTime(2026, 12, 2, 17, 30),
    ),
  ],
);

void main() {
  testWidgets('应用使用页展示日/周/月、环比、排行与会话下钻', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = fakeUsageService();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AppUsagePage(
          service: service,
          clock: () => DateTime(2026, 12, 2, 18),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今天'), findsOneWidget);
    // 正常采集状态不展示横幅；暂停与清除收进顶栏动作。
    expect(find.text('正在采集本机使用记录'), findsNothing);
    expect(find.byTooltip('暂停采集'), findsOneWidget);
    expect(find.byTooltip('清除使用记录'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage-total'))).data,
      '1 小时 0 分钟',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage-screen'))).data,
      '1 小时 30 分钟',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage-screen-off'))).data,
      '30 分钟',
    );
    expect(find.text('应用前台较昨日多 30 分钟'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('usage-app-com.example.a')),
      findsOneWidget,
    );
    // 日视图：按小时分组的当日趋势 + 带排行的同区间查询，环比读上一日。
    expect(service.queries, hasLength(2));
    expect(service.queries.first.groupBy, 'hour');
    expect(service.queries.first.start, DateTime(2026, 12, 2));
    expect(service.queries.first.end, DateTime(2026, 12, 3));
    expect(service.queries.first.includeRanking, isTrue);
    expect(service.queries.last.groupBy, 'day');
    expect(service.queries.last.start, DateTime(2026, 12, 1));
    expect(service.queries.last.end, DateTime(2026, 12, 2));

    await tester.tap(find.byKey(const ValueKey('usage-app-com.example.a')));
    await tester.pumpAndSettle();
    expect(find.textContaining('应用A 的时段'), findsOneWidget);
    expect(find.textContaining('17:00–17:30'), findsOneWidget);
    final sessions = service.queries.last;
    expect(sessions.groupBy, 'session');
    expect(sessions.packageName, 'com.example.a');
    expect(sessions.start, DateTime(2026, 12, 2));
    expect(sessions.end, DateTime(2026, 12, 3));

    await tester.tap(find.byKey(const ValueKey('usage-range-week')));
    await tester.pumpAndSettle();
    expect(find.text('近 7 天'), findsOneWidget);
    final week = service.queries.lastWhere(
      (query) => query.groupBy == 'day' && query.includeRanking,
    );
    expect(week.groupBy, 'day');
    expect(week.start, DateTime(2026, 11, 26));
    expect(week.end, DateTime(2026, 12, 3));
    expect(week.includeRanking, isTrue);
    // 周视图按每日应用前台绘制，日期来自真实分组结果。
    expect(find.text('每日应用前台'), findsOneWidget);
    expect(find.text('11/27'), findsOneWidget);
    expect(find.text('11/28'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('清除记录需要确认并调用本机清理', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = fakeUsageService();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AppUsagePage(
          service: service,
          clock: () => DateTime(2026, 12, 2, 18),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除使用记录'));
    await tester.pumpAndSettle();
    expect(find.text('清除应用使用记录？'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '清除').last);
    await tester.pumpAndSettle();
    expect(service.clearCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('1440 宽下应用使用页使用统一设置页宽度并居中', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = fakeUsageService();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AppUsagePage(
          service: service,
          clock: () => DateTime(2026, 12, 2, 18),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = tester.getSize(find.byType(ListView).first);
    expect(list.width, 1160.0, reason: '宽屏下应用使用页应使用统一设置页宽度');
    expect(tester.takeException(), isNull);
  });

  testWidgets('320/390/600/840/1200 与 1.0/2.0 字号不溢出', (tester) async {
    for (final width in [320.0, 390.0, 600.0, 840.0, 1200.0]) {
      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = fakeUsageService();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 1000),
                textScaler: TextScaler.linear(scale),
              ),
              child: AppUsagePage(
                service: service,
                clock: () => DateTime(2026, 12, 2, 18),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '宽度 $width、字号 $scale 不应溢出',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });
}
