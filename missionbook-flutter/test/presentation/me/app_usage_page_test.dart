import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/usage/unsupported_app_usage_repository.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/presentation/me/app_usage_page.dart';

class _FakeUsageService extends AppUsageService {
  _FakeUsageService()
    : super(
        const UnsupportedAppUsageRepository(),
        clock: () => DateTime(2026, 12, 2, 18),
      );

  final requests = <String>[];
  int clears = 0;

  @override
  bool get supported => true;

  @override
  Future<Map<String, Object?>> status() async => const {
    'enabled': true,
    'granted': true,
    'paused': false,
    'running': true,
    'selfPackage': 'chat.liuxin.mission_book',
  };

  @override
  Future<AppUsageResult> query({
    String range = 'today',
    String? start,
    String? end,
    String groupBy = 'app',
    String? packageName,
    int limit = 10,
  }) async {
    requests.add('$range/$groupBy/${packageName ?? ''}');
    final from = DateTime(2026, 12, 2);
    final to = DateTime(2026, 12, 3);
    if (groupBy == 'hour') {
      return AppUsageResult(
        groupBy: groupBy,
        start: from,
        end: to,
        totalSeconds: 3600,
        screenOnSeconds: 5400,
        screenOffSeconds: 1800,
        elapsedSeconds: 7200,
        screenCoverage: AppUsageScreenCoverage.full,
        screenOnByHour: List<int>.generate(24, (hour) => hour == 17 ? 1800 : 0),
        items: [
          for (var hour = 0; hour < 24; hour++)
            AppUsageItem(
              key: '$hour',
              label: '$hour:00',
              seconds: hour == 17 ? 3600 : 0,
              hour: hour,
            ),
        ],
        hasData: true,
      );
    }
    if (groupBy == 'day') {
      return AppUsageResult(
        groupBy: groupBy,
        start: from,
        end: to,
        totalSeconds: 3600,
        screenOnSeconds: 5400,
        screenOffSeconds: 1800,
        elapsedSeconds: 7200,
        screenCoverage: AppUsageScreenCoverage.full,
        screenOnByHour: List<int>.generate(24, (hour) => hour == 17 ? 1800 : 0),
        days: [
          AppUsageDay(
            date: DateTime(2026, 12, 1),
            appSeconds: 1200,
            screenSeconds: 2400,
          ),
          AppUsageDay(
            date: DateTime(2026, 12, 2),
            appSeconds: 2400,
            screenSeconds: 3000,
          ),
        ],
        hasData: true,
      );
    }
    if (groupBy == 'session') {
      return AppUsageResult(
        groupBy: groupBy,
        start: from,
        end: to,
        totalSeconds: 3600,
        screenOnSeconds: 0,
        screenOffSeconds: null,
        elapsedSeconds: 7200,
        screenCoverage: AppUsageScreenCoverage.missing,
        screenOnByHour: List<int>.filled(24, 0),
        items: [
          AppUsageItem(
            key: 'com.example.a',
            label: '应用A',
            seconds: 1800,
            start: DateTime(2026, 12, 2, 17),
            end: DateTime(2026, 12, 2, 17, 30),
          ),
        ],
        hasData: true,
      );
    }
    if (range == 'yesterday') {
      return AppUsageResult(
        groupBy: groupBy,
        start: from.subtract(const Duration(days: 1)),
        end: from,
        totalSeconds: 1800,
        screenOnSeconds: 1800,
        screenOffSeconds: 1800,
        elapsedSeconds: 7200,
        screenCoverage: AppUsageScreenCoverage.full,
        screenOnByHour: List<int>.filled(24, 0),
        items: const [],
      );
    }
    return AppUsageResult(
      groupBy: groupBy,
      start: from,
      end: to,
      totalSeconds: 3600,
      screenOnSeconds: 5400,
      screenOffSeconds: 1800,
      elapsedSeconds: 7200,
      screenCoverage: AppUsageScreenCoverage.full,
      screenOnByHour: List<int>.generate(24, (hour) => hour == 17 ? 1800 : 0),
      items: const [
        AppUsageItem(
          key: 'com.example.a',
          label: '应用A',
          seconds: 1800,
          share: 0.5,
        ),
        AppUsageItem(
          key: 'com.example.b',
          label: '应用B',
          seconds: 1800,
          share: 0.5,
        ),
      ],
      hasData: true,
    );
  }

  @override
  Future<void> clear() async => clears++;
}

void main() {
  testWidgets('应用使用页展示日/周/月、环比、排行与会话下钻', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeUsageService();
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
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage-total'))).data,
      '1 小时 0 分钟',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('usage-screen'))).data,
      '1 小时 30 分钟',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('usage-screen-off')))
          .data,
      '30 分钟',
    );
    expect(find.text('应用前台较昨日多 30 分钟'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('usage-app-com.example.a')),
      findsOneWidget,
    );
    expect(service.requests, contains('today/app/'));

    await tester.tap(find.byKey(const ValueKey('usage-app-com.example.a')));
    await tester.pumpAndSettle();
    expect(find.textContaining('应用A 的时段'), findsOneWidget);
    expect(find.textContaining('17:00–17:30'), findsOneWidget);
    expect(service.requests, contains('today/session/com.example.a'));

    await tester.tap(find.byKey(const ValueKey('usage-range-week')));
await tester.pumpAndSettle();
    expect(service.requests, contains('last7days/day/'));
    expect(find.text('近 7 天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('清除记录需要确认并调用本机清理', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeUsageService();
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
    expect(service.clears, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('1440 宽下应用使用页保持单栏阅读限宽 760 居中', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeUsageService();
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
    expect(
      list.width,
      760.0,
      reason: '1440 宽下应用使用页应收敛到单栏阅读宽度 760dp',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('320/390/600/840/1200 与 1.0/2.0 字号不溢出', (tester) async {

    for (final width in [320.0, 390.0, 600.0, 840.0, 1200.0]) {
      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = _FakeUsageService();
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
