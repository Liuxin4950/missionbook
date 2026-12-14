import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/rules/execution_event_rules.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _SpyRepository extends DriftMissionRepository {
  _SpyRepository(super.database);

  int reconcileCalls = 0;
  int finishedCalls = 0;
  int allDetailsCalls = 0;
  int summaryCalls = 0;

  @override
  Future<int> reconcileEvidenceDeadlines() {
    reconcileCalls++;
    return super.reconcileEvidenceDeadlines();
  }

  @override
  Future<MissionPageData> findFinishedPage({int limit = 30, int offset = 0}) {
    finishedCalls++;
    return super.findFinishedPage(limit: limit, offset: offset);
  }

  @override
  Future<MissionStatistics> findActivitySummary(DateTime now) {
    summaryCalls++;
    return super.findActivitySummary(now);
  }

  @override
  Future<List<MissionDetail>> findAllDetails() {
    allDetailsCalls++;
    return super.findAllDetails();
  }
}

void main() {
  setUpAll(tzdata.initializeTimeZones);
  late AppDatabase db;
  late _SpyRepository repository;
  late MissionService service;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = _SpyRepository(db);
    service = MissionService(
      repository,
      clock: () => DateTime.utc(2026, 12, 2),
    );
  });

  tearDown(() async {
    await service.dispose();
    await db.close();
  });

  Future<void> seed({
    required String id,
    required String scheduledDate,
    required DateTime endAt,
    DateTime? startAt,
    DateTime? stopAt,
    bool retrospective = false,
    UserExecutionReport? report,
    int plannedMinutes = 20,
    bool includeExecution = true,
  }) => db.transaction(() async {
    const created = 1;
    await db
        .into(db.missions)
        .insert(
          MissionsCompanion.insert(
            id: id,
            title: '历史 $id',
            createdAt: created,
            updatedAt: created,
            verificationPolicy: const Value('SELF_REPORT'),
          ),
        );
    await db
        .into(db.missionScheduleRevisions)
        .insert(
          MissionScheduleRevisionsCompanion.insert(
            id: '$id-schedule',
            missionId: id,
            revisionNumber: 1,
            scheduledDate: scheduledDate,
            timeZone: 'Asia/Shanghai',
            plannedDurationMinutes: plannedMinutes,
            changedAt: created,
          ),
        );
    await db
        .into(db.executionPlans)
        .insert(
          ExecutionPlansCompanion.insert(
            id: '$id-plan',
            missionId: id,
            objective: '目标 $id',
            createdAt: created,
            updatedAt: created,
          ),
        );
    if (!includeExecution) return;
    var sequence = 1;
    if (startAt != null) {
      await db
          .into(db.executionEvents)
          .insert(
            ExecutionEventsCompanion.insert(
              id: '$id-start',
              missionId: id,
              sequence: sequence++,
              type: 'START',
              occurredAt: startAt.millisecondsSinceEpoch,
              scheduleRevisionId: Value('$id-schedule'),
            ),
          );
    }
    if (stopAt != null) {
      await db
          .into(db.executionEvents)
          .insert(
            ExecutionEventsCompanion.insert(
              id: '$id-stop',
              missionId: id,
              sequence: sequence++,
              type: 'STOP',
              occurredAt: stopAt.millisecondsSinceEpoch,
            ),
          );
    }
    await db
        .into(db.executionEvents)
        .insert(
          ExecutionEventsCompanion.insert(
            id: '$id-end',
            missionId: id,
            sequence: sequence,
            type: 'END',
            occurredAt: endAt.millisecondsSinceEpoch,
            scheduleRevisionId: retrospective
                ? Value('$id-schedule')
                : const Value.absent(),
            userReportedResult: const Value('COMPLETED'),
            isRetrospective: Value(retrospective),
            reason: retrospective ? const Value('历史补记') : const Value.absent(),
          ),
        );
    if (report != null) {
      await db
          .into(db.userExecutionReports)
          .insert(
            UserExecutionReportsCompanion.insert(
              id: report.id,
              missionId: id,
              occurrenceDate: report.occurrenceDate,
              timeZoneId: report.timeZoneId,
              basis: report.basis,
              reportedAt: report.reportedAt!.millisecondsSinceEpoch,
              actualStart: Value(report.actualStart?.millisecondsSinceEpoch),
              actualEnd: Value(report.actualEnd?.millisecondsSinceEpoch),
              supersedesId: Value(report.supersedesId),
            ),
          );
    }
  });

  test('历史分页与完整排序一致，边界、总数与参数校验明确', () async {
    for (var index = 0; index < 7; index++) {
      final day = 20 + index;
      await seed(
        id: 'day-$day',
        scheduledDate: '2026-11-$day',
        startAt: DateTime.utc(2026, 11, day, 1),
        endAt: DateTime.utc(2026, 11, day, 1, 5),
      );
    }
    // 自报日期覆盖 END 日期，排在所有普通记录之前。
    await seed(
      id: 'reported',
      scheduledDate: '2026-11-20',
      startAt: DateTime.utc(2026, 11, 20, 1),
      endAt: DateTime.utc(2026, 11, 20, 1, 5),
      report: UserExecutionReport(
        id: 'reported-report',
        missionId: 'reported',
        occurrenceDate: '2026-11-28',
        timeZoneId: 'Asia/Shanghai',
        basis: '补记实际日期',
        actualStart: DateTime.utc(2026, 11, 27, 16, 10),
        actualEnd: DateTime.utc(2026, 11, 27, 17, 25),
        reportedAt: DateTime.utc(2026, 11, 28),
      ),
    );
    // 补记 END 按原计划日期排序。
    await seed(
      id: 'retro',
      scheduledDate: '2026-11-22',
      endAt: DateTime.utc(2026, 12, 1, 1),
      retrospective: true,
    );
    // 靠近本地午夜的结束事实仍按设备本地日期归组。
    await seed(
      id: 'midnight',
      scheduledDate: '2026-11-23',
      startAt: DateTime.utc(2026, 11, 23, 16, 10),
      endAt: DateTime.utc(2026, 11, 23, 16, 30),
    );

    final fullPage = await repository.findFinishedPage(limit: 100);
    expect(fullPage.items, hasLength(fullPage.total));
    final fullIds = fullPage.items.map((detail) => detail.mission.id).toList();
    final pages = <String>[];
    var offset = 0;
    int? total;
    while (true) {
      final page = await repository.findFinishedPage(limit: 3, offset: offset);
      total = page.total;
      pages.addAll(page.items.map((detail) => detail.mission.id));
      if (page.nextOffset == null) break;
      offset = page.nextOffset!;
    }
    expect(total, fullIds.length);
    expect(pages, fullIds);
    expect(pages.first, 'reported');
    expect(pages, contains('retro'));
    expect(pages.toSet(), hasLength(pages.length));
    final beyond = await repository.findFinishedPage(limit: 3, offset: 100);
    expect(beyond.items, isEmpty);
    expect(beyond.total, fullIds.length);
    await expectLater(
      repository.findFinishedPage(limit: 0, offset: 0),
      throwsArgumentError,
    );
    await expectLater(
      repository.findFinishedPage(limit: 30, offset: -1),
      throwsArgumentError,
    );
  });

  test('取消分页按取消时刻倒序，末页与总数正确', () async {
    for (var index = 0; index < 12; index++) {
      await seed(
        id: 'cancel-$index',
        scheduledDate: '2026-11-20',
        endAt: DateTime.utc(2026, 11, 20, 1, 5),
        includeExecution: false,
      );
      await db.customStatement(
        'UPDATE missions SET cancelled_at=? WHERE id=?',
        [1000 + index, 'cancel-$index'],
      );
    }
    final fullIds = (await repository.findCancelledPage(
      limit: 100,
    )).items.map((detail) => detail.mission.id).toList();
    final pages = <String>[];
    var offset = 0;
    int? total;
    while (true) {
      final page = await repository.findCancelledPage(limit: 5, offset: offset);
      total = page.total;
      pages.addAll(page.items.map((detail) => detail.mission.id));
      if (page.nextOffset == null) break;
      offset = page.nextOffset!;
    }
    expect(total, 12);
    expect(pages, fullIds);
    expect(pages.first, 'cancel-11');
    expect(pages.toSet(), hasLength(12));
    expect(
      (await repository.findCancelledPage(limit: 5, offset: 10)).items,
      hasLength(2),
    );
  });

  test('累计统计与近七日口径和完整详情一致，且不触发维护写入', () async {
    // 普通完成：5 分钟专注。
    await seed(
      id: 'normal',
      scheduledDate: '2026-11-26',
      startAt: DateTime.utc(2026, 11, 26, 1),
      endAt: DateTime.utc(2026, 11, 26, 1, 5),
    );
    // 到点停止后再 END：专注只算到 STOP。
    await seed(
      id: 'stopped',
      scheduledDate: '2026-11-27',
      startAt: DateTime.utc(2026, 11, 27, 1),
      stopAt: DateTime.utc(2026, 11, 27, 1, 10),
      endAt: DateTime.utc(2026, 11, 27, 1, 40),
    );
    // 自报实际时段 75 分钟；周活跃按上海实际开始日期 11-29 归组。
    await seed(
      id: 'reported',
      scheduledDate: '2026-11-28',
      startAt: DateTime.utc(2026, 11, 28, 1),
      endAt: DateTime.utc(2026, 11, 28, 1, 5),
      report: UserExecutionReport(
        id: 'reported-report',
        missionId: 'reported',
        occurrenceDate: '2026-11-29',
        timeZoneId: 'Asia/Shanghai',
        basis: '补记实际日期',
        actualStart: DateTime.utc(2026, 11, 28, 16, 10),
        actualEnd: DateTime.utc(2026, 11, 28, 17, 25),
        reportedAt: DateTime.utc(2026, 11, 29),
      ),
    );
    // 补记 END：按原计划日期 11-28 进入本周。
    await seed(
      id: 'retro',
      scheduledDate: '2026-11-28',
      endAt: DateTime.utc(2026, 12, 1, 1),
      retrospective: true,
    );
    // 窗口外（上海 11-25 23:00），不能混入。
    await seed(
      id: 'outside',
      scheduledDate: '2026-11-25',
      startAt: DateTime.utc(2026, 11, 25, 14, 55),
      endAt: DateTime.utc(2026, 11, 25, 15),
    );
    final now = DateTime.utc(2026, 12, 2, 2);

    // 测试参照：用完整详情逐条累计，验证统计查询不改口径。
    final full = (await repository.findFinishedPage(limit: 100)).items;
    final zone = tz.getLocation('Asia/Shanghai');
    DateTime dayOf(DateTime instant) {
      final local = tz.TZDateTime.from(instant, zone);
      return DateTime.utc(local.year, local.month, local.day);
    }

    // 周起点与仓储一致：上海日历日 now 往前 6 天。
    final firstDay = dayOf(now).subtract(const Duration(days: 6));
    final expectedSeconds = List.filled(7, 0);
    final expectedCounts = List.filled(7, 0);
    var expectedEnded = 0;
    var expectedFocus = Duration.zero;
    var expectedReported = Duration.zero;
    for (final detail in full) {
      if (detail.events.isEmpty ||
          detail.events.last.type != ExecutionEventType.end) {
        continue;
      }
      final end = detail.events.last;
      final focus = calculateExecutionTimes(
        detail.events,
        end.occurredAt,
        schedule: detail.schedule,
      ).focus;
      expectedEnded++;
      expectedFocus += focus;
      final report = detail.effectiveUserReport;
      expectedReported += report?.duration ?? Duration.zero;
      // 自报实际开始日期优先；补记 END 用原计划日期；其余用停止/结束时刻。
      final start = report?.actualStart;
      final executionInstant =
          detail.events
              .where((event) => event.type == ExecutionEventType.stop)
              .firstOrNull
              ?.occurredAt ??
          end.occurredAt;
      final day = start != null
          ? dayOf(start)
          : end.isRetrospective
          ? DateTime.parse('${detail.schedule.scheduledDate}T00:00:00Z')
          : dayOf(executionInstant);
      final index = day.difference(firstDay).inDays;
      if (index >= 0 && index < 7) {
        expectedSeconds[index] += focus.inSeconds;
        expectedCounts[index]++;
      }
    }
    repository.finishedCalls = 0;
    repository.reconcileCalls = 0;
    repository.allDetailsCalls = 0;
    repository.summaryCalls = 0;

    final stats = await service.reader.findActivitySummary(now);
    final week = stats.week;
    expect(repository.summaryCalls, 1);
    expect(stats.endedCount, expectedEnded);
    expect(stats.focusMinutes, expectedFocus.inMinutes);
    expect(stats.reportedMinutes, expectedReported.inMinutes);
    expect(stats.reportedMinutes, 75);
    expect(week.days, hasLength(7));
    expect(
      week.totalFocusMinutes,
      expectedSeconds.reduce((a, b) => a + b) ~/ 60,
    );
    expect(week.activeDays, expectedCounts.where((count) => count > 0).length);
    expect(week.days.map((day) => day.endedCount), expectedCounts);
    // 上海 11-29 由自报实际开始日期归组，11-28 由补记计划日期归组。
    expect('${week.days[3].date.month}月${week.days[3].date.day}日', '11月29日');
    expect(week.days[3].endedCount, 1);
    expect(week.days[2].endedCount, 1);
    expect(repository.reconcileCalls, 0);
    expect(repository.finishedCalls, 0);
    expect(repository.allDetailsCalls, 0);
  });

  test('大样本累计统计只读轻量事实，不装配完整详情', () async {
    const count = 60;
    await db.transaction(() async {
      for (var index = 0; index < count; index++) {
        final endAt = DateTime.utc(
          2026,
          1,
          1,
        ).add(Duration(days: index, minutes: 5));
        await seed(
          id: 'bulk-$index',
          scheduledDate: '2026-01-01',
          startAt: endAt.subtract(const Duration(minutes: 5)),
          endAt: endAt,
        );
      }
    });
    repository.finishedCalls = 0;
    repository.reconcileCalls = 0;
    repository.allDetailsCalls = 0;
    final stats = await service.reader.findActivitySummary(
      DateTime.utc(2026, 1, 1),
    );
    expect(stats.endedCount, count);
    expect(stats.focusMinutes, count * 5);
    expect(repository.finishedCalls, 0);
    expect(repository.reconcileCalls, 0);
    expect(repository.allDetailsCalls, 0);
  });
}
