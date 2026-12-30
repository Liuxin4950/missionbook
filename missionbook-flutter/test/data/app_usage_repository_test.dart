import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/usage/file_app_usage_repository.dart';
import 'package:mission_book/data/usage/unsupported_app_usage_repository.dart';
import 'package:mission_book/domain/entities/app_usage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late bool cleared;
  const channel = MethodChannel('mission_book/device');
  final now = DateTime(2026, 12, 2, 18);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('missionbook-usage-');
    cleared = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'usageLogDirectory':
              return directory.path;
            case 'clearUsageLogs':
              cleared = true;
              return null;
          }
          return null;
        });
    await File('${directory.path}/segments-2026-12-01.jsonl').writeAsString(
      [
        jsonEncode({
          'v': 1,
          'kind': 'app',
          'pkg': 'com.example.a',
          'label': '应用A',
          'start': DateTime(2026, 12, 1, 10).millisecondsSinceEpoch,
          'end': DateTime(2026, 12, 1, 10, 30).millisecondsSinceEpoch,
        }),
        '{损坏行',
        jsonEncode({
          'v': 1,
          'kind': 'app',
          'pkg': 'com.example.b',
          'label': '应用B',
          'start': DateTime(2026, 12, 1, 11).millisecondsSinceEpoch,
          'end': DateTime(2026, 12, 1, 11, 10).millisecondsSinceEpoch,
        }),
        jsonEncode({
          'v': 1,
          'kind': 'screen',
          'start': DateTime(2026, 12, 1, 10).millisecondsSinceEpoch,
          'end': DateTime(2026, 12, 1, 12).millisecondsSinceEpoch,
        }),
        jsonEncode({
          'v': 1,
          'kind': 'app',
          'pkg': 'com.android.systemui',
          'label': '系统界面',
          'start': DateTime(2026, 12, 1, 9).millisecondsSinceEpoch,
          'end': DateTime(2026, 12, 1, 9, 30).millisecondsSinceEpoch,
        }),
      ].join('\n'),
    );
    await File('${directory.path}/segments-2026-12-02.jsonl').writeAsString(
      jsonEncode({
        'v': 1,
        'kind': 'app',
        'pkg': 'chat.liuxin.mission_book',
        'label': 'MissionBook',
        'start': DateTime(2026, 12, 2, 9).millisecondsSinceEpoch,
        'end': DateTime(2026, 12, 2, 9, 15).millisecondsSinceEpoch,
      }),
    );
    await File('${directory.path}/state.json').writeAsString(
      jsonEncode({
        'v': 1,
        'appPackage': 'chat.liuxin.mission_book',
        'appLabel': 'MissionBook',
        'appStart': DateTime(2026, 12, 2, 17).millisecondsSinceEpoch,
        'screenStart': DateTime(2026, 12, 2, 17).millisecondsSinceEpoch,
        'heartbeat': now
            .subtract(const Duration(seconds: 20))
            .millisecondsSinceEpoch,
        'selfPackage': 'chat.liuxin.mission_book',
      }),
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  FileAppUsageRepository repository() => FileAppUsageRepository(
    channel: channel,
    clock: () => now,
    supported: true,
  );

  AppUsageQuery query({
    required DateTime start,
    required DateTime end,
    String groupBy = 'app',
    String? packageName,
    int limit = 10,
  }) => AppUsageQuery(
    start: start,
    end: end,
    groupBy: groupBy,
    packageName: packageName,
    limit: limit,
  );

  Future<void> writeDay(String date, List<Map<String, Object?>> lines) async {
    await File('${directory.path}/segments-$date.jsonl')
        .writeAsString(lines.map(jsonEncode).join('\n'));
  }

  Map<String, Object?> appLine(
    String pkg,
    DateTime start,
    DateTime end, {
    String? label,
  }) => {
    'v': 1,
    'kind': 'app',
    'pkg': pkg,
    'label': label ?? pkg,
    'start': start.millisecondsSinceEpoch,
    'end': end.millisecondsSinceEpoch,
  };

  Map<String, Object?> screenLine(DateTime start, DateTime end) => {
    'v': 1,
    'kind': 'screen',
    'start': start.millisecondsSinceEpoch,
    'end': end.millisecondsSinceEpoch,
  };

  test('应用段与亮屏段求交：亮屏间隙不计入应用前台', () async {
    final date = DateTime(2026, 11, 30);
    await writeDay('2026-11-30', [
      appLine('com.example.clip', DateTime(2026, 11, 30, 10), DateTime(2026, 11, 30, 12)),
      screenLine(DateTime(2026, 11, 30, 10), DateTime(2026, 11, 30, 10, 30)),
      screenLine(DateTime(2026, 11, 30, 11, 30), DateTime(2026, 11, 30, 12)),
    ]);
    final result = await repository().query(query(start: date, end: DateTime(2026, 12, 1)));
    expect(result.totalSeconds, 3600);
    expect(result.screenOnSeconds, 3600);
    expect(result.screenCoverage, AppUsageScreenCoverage.full);
    expect(result.partial, false);
    expect(result.screenOffSeconds, 23 * 3600);
    expect(result.screenOnByHour?[10], 1800);
    expect(result.screenOnByHour?[11], 1800);
    expect(result.elapsedSeconds, 24 * 3600);
  });

  test('没有亮屏段时保留应用原值并标 missing，不静默归零', () async {
    await writeDay('2026-11-29', [
      appLine('com.example.missing', DateTime(2026, 11, 29, 10), DateTime(2026, 11, 29, 12)),
    ]);
    final result = await repository().query(
      query(start: DateTime(2026, 11, 29), end: DateTime(2026, 11, 30)),
    );
    expect(result.totalSeconds, 7200);
    expect(result.screenOnSeconds, 0);
    expect(result.screenCoverage, AppUsageScreenCoverage.missing);
    expect(result.screenOffSeconds, isNull);
    expect(result.partial, true);
    expect(result.note, contains('没有亮屏记录'));
  });

  test('部分覆盖：已知亮屏窗口内求交，窗口外保留原值并标 partial', () async {
    await writeDay('2026-11-28', [
      appLine('com.example.partial', DateTime(2026, 11, 28, 9), DateTime(2026, 11, 28, 12)),
      screenLine(DateTime(2026, 11, 28, 10), DateTime(2026, 11, 28, 12)),
    ]);
    final result = await repository().query(
      query(start: DateTime(2026, 11, 28), end: DateTime(2026, 11, 29)),
    );
    expect(result.totalSeconds, 3 * 3600);
    expect(result.screenOnSeconds, 2 * 3600);
    expect(result.screenCoverage, AppUsageScreenCoverage.partial);
    expect(result.screenOffSeconds, 22 * 3600);
    expect(result.partial, true);
  });

  test('系统界面、桌面、权限控制器与文件选择器不计入应用前台', () async {
    final day = DateTime(2026, 11, 27);
    await writeDay('2026-11-27', [
      for (final pkg in [
        'com.android.intentresolver',
        'com.android.launcher3',
        'com.miui.home',
        'com.android.permissioncontroller',
        'com.android.settings',
        'com.miui.securitycenter',
      ])
        appLine(pkg, DateTime(2026, 11, 27, 10), DateTime(2026, 11, 27, 10, 10)),
      screenLine(DateTime(2026, 11, 27, 10), DateTime(2026, 11, 27, 11)),
    ]);
    final result = await repository().query(
      query(start: day, end: DateTime(2026, 11, 28)),
    );
    expect(result.items.map((item) => item.key), [
      'com.android.settings',
      'com.miui.securitycenter',
    ]);
    expect(result.totalSeconds, 20 * 60);
  });

  test('今日屏幕关闭按 now 截止，历史日按整日', () async {
    final result = await repository().query(
      query(start: DateTime(2026, 12, 2), end: DateTime(2026, 12, 3)),
    );
    // now=18:00，屏幕状态段 17:00–18:00；关闭=18h-1h=17h。
    expect(result.screenOffSeconds, 17 * 3600);
    expect(result.elapsedSeconds, 18 * 3600);
    expect(result.screenCoverage, AppUsageScreenCoverage.partial);
    final yesterday = await repository().query(
      query(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2)),
    );
    expect(yesterday.screenOffSeconds, 22 * 3600);
    expect(yesterday.elapsedSeconds, 24 * 3600);
  });

  test('今日应用合计包含未落盘的当前段，屏幕与自身标记正确', () async {
    final result = await repository().query(
      query(start: DateTime(2026, 12, 2), end: DateTime(2026, 12, 3)),
    );
    expect(result.totalSeconds, 75 * 60);
    expect(result.screenOnSeconds, 60 * 60);
    expect(result.items.first.key, 'chat.liuxin.mission_book');
    expect(result.items.first.seconds, 75 * 60);
    expect(result.current?.self, true);
    expect(result.hasData, true);
  });

  test('当前段与亮屏起点求交，不把屏幕关闭残留计入当前应用', () async {
    await File('${directory.path}/state.json').writeAsString(
      jsonEncode({
        'v': 1,
        'appPackage': 'chat.liuxin.mission_book',
        'appLabel': 'MissionBook',
        'appStart': DateTime(2026, 12, 2, 16, 30).millisecondsSinceEpoch,
        'screenStart': DateTime(2026, 12, 2, 17).millisecondsSinceEpoch,
        'heartbeat': now.subtract(const Duration(seconds: 20)).millisecondsSinceEpoch,
        'selfPackage': 'chat.liuxin.mission_book',
      }),
    );
    final result = await repository().query(
      query(start: DateTime(2026, 12, 2), end: DateTime(2026, 12, 3)),
    );
    expect(result.current?.seconds, 60 * 60);
    // 当前应用原始起点早于已知亮屏窗口：窗口外保留并标 partial，窗口内从 17:00 起算。
    expect(result.totalSeconds, 105 * 60);
    expect(result.screenCoverage, AppUsageScreenCoverage.partial);
  });

  test('昨日按应用、屏幕与占比聚合，系统界面被忽略', () async {
    final result = await repository().query(
      query(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2)),
    );
    expect(result.totalSeconds, 40 * 60);
    expect(result.screenOnSeconds, 120 * 60);
    expect(result.items.map((item) => item.key), [
      'com.example.a',
      'com.example.b',
    ]);
    expect(result.items.first.share, closeTo(0.75, 0.001));
    expect(result.current, isNull);
  });

  test('小时分组固定 24 项，跨午夜按本地小时归属', () async {
    final result = await repository().query(
      query(
        start: DateTime(2026, 12, 2),
        end: DateTime(2026, 12, 3),
        groupBy: 'hour',
      ),
    );
    expect(result.items, hasLength(24));
    expect(result.items[9].seconds, 15 * 60);
    expect(result.items[17].seconds, 60 * 60);
    expect(
      result.items.fold<int>(0, (sum, item) => sum + item.seconds),
      75 * 60,
    );
  });

  test('日分组同时给出应用与屏幕时长', () async {
    final result = await repository().query(
      query(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 3),
        groupBy: 'day',
      ),
    );
    final json = result.toJson();
    expect(json['items'], [for (final day in result.days) day.toJson()]);
    final hours = json['screen_on_by_hour'] as List;
    expect(hours, hasLength(24));
    expect(hours[9], {'hour': 9, 'label': '09:00', 'seconds': result.screenOnByHour![9]});
    expect(result.days, hasLength(2));
    expect(result.days[0].appSeconds, 40 * 60);
    expect(result.days[0].screenSeconds, 120 * 60);
    expect(result.days[1].appSeconds, 75 * 60);
    expect(result.days[1].screenSeconds, 60 * 60);
  });

  test('会话按同一应用间隔 60 秒内合并，按开始时刻倒序', () async {
    final result = await repository().query(
      query(
        start: DateTime(2026, 12, 2),
        end: DateTime(2026, 12, 3),
        groupBy: 'session',
        packageName: 'chat.liuxin.mission_book',
      ),
    );
    expect(result.items, hasLength(2));
    expect(result.items.first.start, DateTime(2026, 12, 2, 17));
    expect(result.items.last.start, DateTime(2026, 12, 2, 9));
  });

  test('过期 heartbeat 的当前段不计入；包过滤与清除接口生效', () async {
    final stale = FileAppUsageRepository(
      channel: channel,
      clock: () => now.add(const Duration(hours: 1)),
      supported: true,
    );
    final result = await stale.query(
      query(
        start: DateTime(2026, 12, 2),
        end: DateTime(2026, 12, 3),
        packageName: 'com.example.b',
      ),
    );
    expect(result.totalSeconds, 0);
    await stale.clear();
    expect(cleared, true);
  });

  test('本机平台默认支持判定只放行 Android 与 Windows', () {
    final repo = FileAppUsageRepository();
    expect(repo.supported, !kIsWeb && (Platform.isAndroid || Platform.isWindows));
    if (!kIsWeb && Platform.isWindows) expect(repo.supported, isTrue);
  });

  test('不支持平台返回平台中性说明且不发查询', () async {
    final repo = FileAppUsageRepository(channel: channel, supported: false);
    final result = await repo.query(
      query(start: DateTime(2026, 12, 2), end: DateTime(2026, 12, 3)),
    );
    expect(repo.supported, false);
    expect(result.hasData, false);
    expect(result.totalSeconds, 0);
    expect(result.note, '当前平台不支持应用使用记录');
  });

  test('Web 分支仓库使用同一平台中性说明', () async {
    const repo = UnsupportedAppUsageRepository();
    final result = await repo.query(
      query(start: DateTime(2026, 12, 2), end: DateTime(2026, 12, 3)),
    );
    expect(repo.supported, false);
    expect(result.note, '当前平台不支持应用使用记录');
  });
}
