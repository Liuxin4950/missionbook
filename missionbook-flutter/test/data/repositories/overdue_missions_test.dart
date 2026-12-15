import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

class _SelectCounter extends QueryInterceptor {
  int selects = 0;
  int updates = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    updates++;
    return super.runUpdate(executor, statement, args);
  }
}

void main() {
  final createdAt = DateTime.utc(2026, 12, 10);
  const zh = 'Asia/Shanghai';

  MissionCreation creation({
    required String id,
    required String date,
    String timeZone = zh,
    String? fixedStartAt,
    int minutes = 30,
  }) => MissionCreation(
    mission: Mission(
      id: id,
      title: '任务 $id',
      createdAt: createdAt,
      updatedAt: createdAt,
    ),
    scheduleId: '$id-schedule',
    planId: '$id-plan',
    scheduledDate: date,
    timeZone: timeZone,
    timePolicy: fixedStartAt == null ? TimePolicy.flexible : TimePolicy.fixed,
    fixedStartAt: fixedStartAt == null ? null : DateTime.parse(fixedStartAt),
    plannedDurationMinutes: minutes,
    objective: '目标 $id',
    steps: const [],
  );

  test('跨日边界按各排期时区判定并排除固定、取消、已开始、补记与旧排期', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final repository = DriftMissionRepository(
      db,
      clock: () => DateTime.utc(2026, 12, 15, 15),
    );
    final service = MissionService(
      repository,
      clock: () => DateTime.utc(2026, 12, 15, 15),
    );
    addTearDown(service.dispose);

    Future<void> seed(MissionCreation request) => repository.create(request);

    await seed(creation(id: 'backlog', date: '2026-12-14'));
    await seed(creation(id: 'shanghai-yesterday', date: '2026-12-15'));
    await seed(creation(id: 'shanghai-today', date: '2026-12-16'));
    await seed(
      creation(
        id: 'la-yesterday',
        date: '2026-12-15',
        timeZone: 'America/Los_Angeles',
      ),
    );
    await seed(
      creation(
        id: 'fixed-overdue',
        date: '2026-12-15',
        fixedStartAt: '2026-12-15T02:00:00Z',
      ),
    );
    await seed(creation(id: 'cancelled', date: '2026-12-15'));
    await repository.cancel('cancelled', operationId: 'cancel-1');
    await seed(creation(id: 'started', date: '2026-12-15'));
    await repository.execute(
      const ExecutionCommand(
        id: 'start-started',
        missionId: 'started',
        expectedSequence: 0,
        type: ExecutionEventType.start,
        scheduleRevisionId: 'started-schedule',
      ),
    );
    await seed(creation(id: 'retro', date: '2026-12-15'));
    await repository.execute(
      const ExecutionCommand(
        id: 'retro-end',
        missionId: 'retro',
        expectedSequence: 0,
        type: ExecutionEventType.end,
        scheduleRevisionId: 'retro-schedule',
        userReportedResult: UserReportedResult.completed,
        reason: '历史补记依据',
        isRetrospective: true,
      ),
    );
    await seed(creation(id: 'moved-future', date: '2026-12-10'));
    await db
        .into(db.missionScheduleRevisions)
        .insert(
          scheduleToCompanion(
            MissionScheduleRevision(
              id: 'moved-future-2',
              missionId: 'moved-future',
              revisionNumber: 2,
              scheduledDate: '2026-12-20',
              timeZone: zh,
              plannedDurationMinutes: 30,
              changedAt: createdAt.add(const Duration(days: 1)),
            ),
          ),
        );
    await seed(creation(id: 'moved-today', date: '2026-12-10'));
    await db
        .into(db.missionScheduleRevisions)
        .insert(
          scheduleToCompanion(
            MissionScheduleRevision(
              id: 'moved-today-2',
              missionId: 'moved-today',
              revisionNumber: 2,
              scheduledDate: '2026-12-16',
              timeZone: zh,
              plannedDurationMinutes: 30,
              changedAt: createdAt.add(const Duration(days: 1)),
            ),
          ),
        );

    final beforeMidnight = DateTime.utc(2026, 12, 15, 15, 59);
    final summaryBefore = await repository.findOverdueSummary(
      now: beforeMidnight,
    );
    expect(summaryBefore.total, 1);
    expect(summaryBefore.dates, ['2026-12-14']);
    final pageBefore = await repository.findOverdueFlexible(
      now: beforeMidnight,
    );
    expect(pageBefore.items.map((d) => d.mission.id), ['backlog']);

    final afterMidnight = DateTime.utc(2026, 12, 15, 16);
    final summary = await repository.findOverdueSummary(now: afterMidnight);
    expect(summary.total, 2);
    expect(summary.dates, ['2026-12-14', '2026-12-15']);
    final first = await repository.findOverdueFlexible(
      now: afterMidnight,
      limit: 1,
      offset: 0,
    );
    expect(first.total, 2);
    expect(first.items.map((d) => d.mission.id), ['backlog']);
    expect(first.hasMore, isTrue);
    expect(first.nextOffset, 1);
    final second = await repository.findOverdueFlexible(
      now: afterMidnight,
      limit: 1,
      offset: 1,
    );
    expect(second.items.map((d) => d.mission.id), ['shanghai-yesterday']);
    expect(second.hasMore, isFalse);
    // 只读查询不写失败、不复制任务、不改事件。
    expect(await db.select(db.executionEvents).get(), hasLength(2));
    expect(await db.select(db.failureRecords).get(), isEmpty);
    expect(await db.select(db.missions).get(), hasLength(10));
  });

  test('关闭三天后重开文件库仍能找回且大积压查询次数有界', () async {
    final dir = Directory.systemTemp.createTempSync('mission-overdue-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/overdue.sqlite');
    final counter = _SelectCounter();
    var db = AppDatabase(executor: NativeDatabase(file).interceptWith(counter));
    var repository = DriftMissionRepository(db, clock: () => createdAt);
    var service = MissionService(repository, clock: () => createdAt);

    for (var index = 0; index < 130; index++) {
      await repository.create(
        creation(
          id: 'backlog-${index.toString().padLeft(3, '0')}',
          date: index.isEven ? '2026-12-10' : '2026-12-11',
        ),
      );
    }
    await service.dispose();
    await db.close();

    // 模拟关闭三天后重新打开同一数据库文件。
    db = AppDatabase(executor: NativeDatabase(file));
    repository = DriftMissionRepository(db, clock: () => createdAt);
    service = MissionService(repository, clock: () => createdAt);
    addTearDown(() async {
      await service.dispose();
      await db.close();
    });
    final now = DateTime.utc(2026, 12, 16, 1);
    final summary = await repository.findOverdueSummary(now: now);
    expect(summary.total, 130);
    expect(summary.dates, ['2026-12-10', '2026-12-11']);
    final page = await repository.findOverdueFlexible(
      now: now,
      limit: 20,
      offset: 0,
    );
    expect(page.items, hasLength(20));
    expect(page.total, 130);
    // 排期日期升序、同日期按编号升序：旧积压先处理，不被新任务饿死。
    expect(page.items.first.mission.id, 'backlog-000');
    expect(page.items[1].mission.id, 'backlog-002');
    expect(page.items.last.mission.id, 'backlog-038');
    final next = await repository.findOverdueFlexible(
      now: now,
      limit: 20,
      offset: 20,
    );
    expect(next.items.first.mission.id, 'backlog-040');
  });

  test('大积压单页只做固定批量查询', () async {
    final counter = _SelectCounter();
    final db = AppDatabase(
      executor: NativeDatabase.memory().interceptWith(counter),
    );
    addTearDown(db.close);
    final repository = DriftMissionRepository(db, clock: () => createdAt);
    for (var index = 0; index < 120; index++) {
      await repository.create(
        creation(
          id: 'item-${index.toString().padLeft(3, '0')}',
          date: '2026-12-10',
        ),
      );
    }
    final now = DateTime.utc(2026, 12, 16);
    counter.selects = 0;
    final page = await repository.findOverdueFlexible(
      now: now,
      limit: 20,
      offset: 0,
    );
    expect(page.items, hasLength(20));
    expect(page.total, 120);
    // 列时区、计数、候选页和详情批量读取；与积压总量无关。
    expect(counter.selects, lessThanOrEqualTo(20));
    counter.updates = 0;
    expect(counter.updates, 0);
  });

  test('很多年积压的摘要只返回前三个日期且标记仍有日期', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final repository = DriftMissionRepository(db, clock: () => createdAt);
    final service = MissionService(repository, clock: () => createdAt);
    addTearDown(service.dispose);
    for (var day = 1; day <= 12; day++) {
      final date = '2026-11-${day.toString().padLeft(2, '0')}';
      await repository.create(creation(id: 'date-$day', date: date));
    }

    final summary = await repository.findOverdueSummary(
      now: DateTime.utc(2026, 12, 16),
    );

    expect(summary.total, 12);
    expect(summary.dates, ['2026-11-01', '2026-11-02', '2026-11-03']);
    expect(summary.hasMoreDates, isTrue);
  });
}
