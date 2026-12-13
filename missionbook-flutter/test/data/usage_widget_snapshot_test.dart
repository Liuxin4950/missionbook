import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/application/usage/usage_widget_snapshot.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/domain/repositories/repositories.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

class _SnapshotRepository implements AppUsageRepository {
  _SnapshotRepository({this.empty = false});

  final bool empty;
  bool cleared = false;

  @override
  bool get supported => true;

  @override
  Future<AppUsageResult> query(AppUsageQuery query) async {
    final start = DateTime(2026, 12, 3);
    final end = DateTime(2026, 12, 4);
    if (query.groupBy == 'hour') {
      return AppUsageResult(
        groupBy: 'hour',
        start: start,
        end: end,
        totalSeconds: 3600,
        screenOnSeconds: 5400,
        screenOffSeconds: 3000,
        elapsedSeconds: 8400,
        screenCoverage: AppUsageScreenCoverage.full,
        screenOnByHour: List<int>.generate(24, (hour) => hour == 9 ? 1800 : 0),
        items: [
          for (var hour = 0; hour < 24; hour++)
            AppUsageItem(
              key: '$hour',
              label: '${hour.toString().padLeft(2, '0')}:00',
              seconds: hour == 9 ? 3600 : 0,
              hour: hour,
            ),
        ],
        hasData: true,
      );
    }
    return AppUsageResult(
      groupBy: 'app',
      start: start,
      end: end,
      totalSeconds: empty ? 0 : 3600,
      screenOnSeconds: empty ? 0 : 5400,
      screenOffSeconds: empty ? null : 3000,
      elapsedSeconds: empty ? 0 : 8400,
      screenCoverage: empty
          ? AppUsageScreenCoverage.missing
          : AppUsageScreenCoverage.full,
      screenOnByHour: List<int>.generate(24, (hour) => empty ? 0 : 1800),
      items: empty
          ? const []
          : [
              const AppUsageItem(
                key: 'com.example.chat',
                label: '微信',
                seconds: 2100,
                share: 0.58,
              ),
              const AppUsageItem(
                key: 'com.example.reader',
                label: '浏览器',
                seconds: 1500,
                share: 0.42,
              ),
            ],
      hasData: !empty,
    );
  }

  @override
  Future<void> clear() async {
    cleared = true;
  }
}

Future<void> _mockDeviceStatus(
  WidgetTester tester, {
  bool enabled = true,
  bool granted = true,
  bool paused = false,
}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('mission_book/device'),
    (call) async => {
      'enabled': enabled,
      'granted': granted,
      'paused': paused,
      'running': true,
    },
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(
      const MethodChannel('mission_book/device'),
      null,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  testWidgets('生成当日总时长、亮屏、24 小时与 Top 应用快照', (tester) async {
    await _mockDeviceStatus(tester);
    final repo = _SnapshotRepository();
    final service = AppUsageService(repo);

    final snapshot = await buildUsageWidgetSnapshot(
      service: service,
      now: DateTime(2026, 12, 3, 18),
    );
    expect(snapshot, isNotNull);
    expect(snapshot!['schemaVersion'], 2);
    expect(snapshot['date'], '2026-12-03');
    expect(snapshot['appSeconds'], 3600);
    expect(snapshot['screenOnSeconds'], 5400);
    expect(snapshot['screenOffSeconds'], 3000);
    expect(snapshot['elapsedSeconds'], 8400);
    expect(snapshot['screenCoverage'], 'full');
    final hourly = snapshot['hourly'] as List<int>;
    expect(hourly.length, 24);
    expect(hourly[9], 3600);
    final screenHourly = snapshot['screenHourly'] as List<int>;
    expect(screenHourly.length, 24);
    expect(screenHourly[9], 1800);
    final apps = snapshot['apps'] as List<Map<String, Object?>>;
    expect(apps.map((item) => item['label']), ['微信', '浏览器']);
    expect(apps.first['share'], 0.58);
    // 发布前编码一次，确保不携带不可序列化类型。
    final encoded = encodeUsageWidgetSnapshot(snapshot);
    expect(jsonDecode(encoded)['apps'], hasLength(2));
  });

  testWidgets('未授权或感知关闭时不发布，避免把无权限当作零使用', (tester) async {
    await _mockDeviceStatus(tester, granted: false);
    expect(
      await buildUsageWidgetSnapshot(
        service: AppUsageService(_SnapshotRepository()),
        now: DateTime(2026, 12, 3),
      ),
      isNull,
    );

    await _mockDeviceStatus(tester, enabled: false);
    expect(
      await buildUsageWidgetSnapshot(
        service: AppUsageService(_SnapshotRepository()),
        now: DateTime(2026, 12, 3),
      ),
      isNull,
    );

    await _mockDeviceStatus(tester, paused: true);
    expect(
      await buildUsageWidgetSnapshot(
        service: AppUsageService(_SnapshotRepository()),
        now: DateTime(2026, 12, 3),
      ),
      isNull,
    );
  });

  testWidgets('空数据仍发布零快照，组件显示空态而不是等待', (tester) async {
    await _mockDeviceStatus(tester);
    final snapshot = await buildUsageWidgetSnapshot(
      service: AppUsageService(_SnapshotRepository(empty: true)),
      now: DateTime(2026, 12, 3),
    );
    expect(snapshot, isNotNull);
    expect(snapshot!['appSeconds'], 0);
    expect(snapshot['apps'], isEmpty);
  });
}
