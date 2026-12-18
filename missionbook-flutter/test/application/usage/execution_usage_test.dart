import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_supervision_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/app_usage.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/repositories/repositories.dart';

class _FakeUsageRepository implements AppUsageRepository {
  final queries = <AppUsageQuery>[];

  @override
  bool get supported => true;

  @override
  Future<AppUsageResult> query(AppUsageQuery value) async {
    queries.add(value);
    final seconds = value.end.difference(value.start).inSeconds;
    return AppUsageResult(
      groupBy: value.groupBy,
      start: value.start,
      end: value.end,
      totalSeconds: seconds,
      screenOnSeconds: seconds,
      hasData: seconds > 0,
      items: [
        if (seconds > 0)
          AppUsageItem(
            key: 'com.bilibili',
            label: '哔哩哔哩',
            seconds: seconds,
            start: value.start,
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
  const channel = MethodChannel('mission_book/device');
  late AppDatabase db;
  late MissionService missions;
  late DateTime now;
  late _FakeUsageRepository repository;

  setUp(() {
    now = DateTime.utc(2026, 3, 25, 2);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    repository = _FakeUsageRepository();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'observationStatus') {
            return {
              'enabled': true,
              'paused': false,
              'granted': true,
              'selfPackage': 'chat.liuxin.mission_book',
              'systemPackages': ['com.android.systemui', 'com.miui.home'],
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

  test('无法枚举应用时以近七天使用明细提供白名单候选', () async {
    final apps = await loadSupervisionApps(
      usage: AppUsageService(repository, clock: () => now),
    );
    expect(repository.queries.single.groupBy, 'app');
    expect(apps.single.key, 'com.bilibili');
    expect(apps.single.label, '哔哩哔哩');
  });

  Future<MissionDetail> flexibleMissionWithPause() async {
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

  test('按执行区间与暂停间隔求交，使用精确分段并排除桌面与自身', () async {
    final detail = await flexibleMissionWithPause();
    final service = AppUsageService(
      repository,
      clock: () => now,
      executionStart: (_) async => null,
    );

    final segments = await service.executionUsage(detail);

    expect(segments, hasLength(2));
    expect(segments[0].eventId, detail.events[0].id);
    expect(segments[1].eventId, detail.events[2].id);
    expect(repository.queries, hasLength(2));
    final first = repository.queries[0];
    final second = repository.queries[1];
    expect(first.start, DateTime.utc(2026, 3, 25, 2));
    expect(first.end, DateTime.utc(2026, 3, 25, 2, 10));
    expect(second.start, DateTime.utc(2026, 3, 25, 2, 20));
    expect(second.end, DateTime.utc(2026, 3, 25, 2, 25));
    for (final query in repository.queries) {
      expect(query.groupBy, 'session');
      expect(query.exactSegments, isTrue);
      expect(
        query.excludedPackages,
        containsAll([
          'chat.liuxin.mission_book',
          'com.android.systemui',
          'com.miui.home',
        ]),
      );
    }
    expect(segments.every((segment) => !segment.estimated), isTrue);
    expect(segments[0].usage.totalSeconds, 600);
    expect(segments[1].usage.totalSeconds, 300);
  });

  test('固定任务优先使用本机实际开始时刻，缺少记录时按既有区间估算', () async {
    final fixedStart = DateTime.utc(2026, 3, 25, 2);
    final request = missions.prepareCreation(
      title: '固定早课',
      scheduledDate: '2026-03-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 45,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: fixedStart,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    now = fixedStart.add(const Duration(minutes: 12));
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    final actual = now;
    now = now.add(const Duration(minutes: 5));

    final recorded = AppUsageService(
      repository,
      clock: () => now,
      executionStart: (_) async => actual,
    );
    final first = await recorded.executionUsage(detail);
    expect(first.single.estimated, isFalse);
    expect(repository.queries.last.start, actual);

    repository.queries.clear();
    final estimated = AppUsageService(
      repository,
      clock: () => now,
      executionStart: (_) async => null,
    );
    final legacy = await estimated.executionUsage(detail);
    expect(legacy.single.estimated, isTrue);
    expect(repository.queries.last.start, fixedStart);
  });

  test('感知关闭或缺少权限时拒绝查询并给出明确原因', () async {
    final detail = await flexibleMissionWithPause();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'observationStatus') {
            return {'enabled': true, 'paused': true, 'granted': true};
          }
          return null;
        });
    final service = AppUsageService(repository, clock: () => now);
    await expectLater(
      service.executionUsage(detail),
      throwsA(
        isA<AppUsageException>().having(
          (error) => error.message,
          'message',
          contains('暂停'),
        ),
      ),
    );
    expect(repository.queries, isEmpty);
  });
}
