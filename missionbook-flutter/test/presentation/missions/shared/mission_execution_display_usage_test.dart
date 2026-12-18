import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/repositories/repositories.dart';
import 'package:mission_book/presentation/missions/shared/mission_execution_display.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _FakeUsageRepository implements AppUsageRepository {
  @override
  bool get supported => true;

  @override
  Future<AppUsageResult> query(AppUsageQuery value) async {
    final seconds = value.end.difference(value.start).inSeconds;
    final middle = value.start.add(value.end.difference(value.start) ~/ 2);
    return AppUsageResult(
      groupBy: value.groupBy,
      start: value.start,
      end: value.end,
      totalSeconds: seconds,
      screenOnSeconds: seconds,
      hasData: true,
      items: [
        AppUsageItem(
          key: 'com.bilibili',
          label: '哔哩哔哩',
          seconds: seconds,
          start: value.start,
          end: middle,
        ),
        AppUsageItem(
          key: 'com.android.calculator2',
          label: '计算器',
          seconds: 0,
          start: middle,
          end: value.end,
        ),
      ],
    );
  }

  @override
  Future<void> clear() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!tz.timeZoneDatabase.isInitialized) tzdata.initializeTimeZones();
  const channel = MethodChannel('mission_book/device');
  late AppDatabase db;
  late MissionService missions;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 3, 25, 2);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'observationStatus') {
            return {
              'enabled': true,
              'paused': false,
              'granted': true,
              'selfPackage': 'chat.liuxin.mission_book',
              'systemPackages': ['com.android.systemui'],
            };
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await missions.dispose();
    await db.close();
  });

  Future<MissionDetail> pausedMission() async {
    final request = missions.prepareCreation(
      title: '写周报',
      scheduledDate: '2026-03-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 60,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    now = now.add(const Duration(minutes: 10));
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.pause),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    now = now.add(const Duration(minutes: 10));
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.resume,
      ),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    now = now.add(const Duration(minutes: 5));
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  testWidgets('本次时间线按执行段展示折叠应用使用摘要，展开显示应用与时段', (tester) async {
    final detail = await pausedMission();
    final usage = AppUsageService(
      _FakeUsageRepository(),
      clock: () => now,
      executionStart: (_) async => null,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MissionEventTimeline(detail: detail, usage: usage),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本次时间线'), findsOneWidget);
    expect(find.text('本机应用使用'), findsNWidgets(2));
    expect(find.text('10 分钟'), findsOneWidget);
    expect(find.text('5 分钟'), findsOneWidget);
    expect(find.text('哔哩哔哩'), findsNothing);

    await tester.tap(find.text('本机应用使用').first);
    await tester.pumpAndSettle();
    expect(find.text('哔哩哔哩'), findsOneWidget);
    expect(find.text('计算器'), findsOneWidget);
    expect(find.textContaining('10:00:00–10:05'), findsOneWidget);
  });
}
