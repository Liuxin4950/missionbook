import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/me/me_page.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';
import '../../data/repositories/mission_cancellation_test.dart'
    show seedMission;

class _SpyRepository extends DriftMissionRepository {
  _SpyRepository(super.database, {super.clock});

  int reconcileCalls = 0;
  int allDetailsCalls = 0;
  int summaryCalls = 0;
  final pageCalls = <(int, int)>[];

  @override
  Future<int> reconcileEvidenceDeadlines() {
    reconcileCalls++;
    return super.reconcileEvidenceDeadlines();
  }

  @override
  Future<List<MissionDetail>> findAllDetails() {
    allDetailsCalls++;
    return super.findAllDetails();
  }

  @override
  Future<MissionStatistics> findActivitySummary(DateTime now) {
    summaryCalls++;
    return super.findActivitySummary(now);
  }

  @override
  Future<MissionPageData> findFinishedPage({int limit = 30, int offset = 0}) {
    pageCalls.add((limit, offset));
    return super.findFinishedPage(limit: limit, offset: offset);
  }
}

void main() {
  late AppDatabase db;
  late _SpyRepository repository;
  late MissionService missions;
  late GoalService goals;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 10, 23, 6);
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = _SpyRepository(db, clock: () => now);
    missions = MissionService(repository, clock: () => now);
    goals = goalServiceForTest(DriftGoalRepository(db));
  });

  tearDown(() async {
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  testWidgets('我的页统计走轻量查询，不触发截止对账或全量详情', (tester) async {
    await seedMission(repository, 'done');
    var detail = (await missions.findDetail(missionId: 'done'))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    now = now.add(const Duration(minutes: 5));
    detail = (await missions.findDetail(missionId: 'done'))!;
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );

    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MePage(
            device: TestAppDevice(),
            backup: TestBackup(),
            missions: missions,
            goals: goals,
            clock: () => now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('profile-stat-已结束任务')))
          .data,
      '1 项',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('profile-stat-累计专注'))).data,
      '5 分钟',
    );
    // 我的页只取一份轻量汇总，不分页拉取已结束任务，也不触发全量详情。
    expect(repository.summaryCalls, greaterThanOrEqualTo(1));
    expect(repository.pageCalls, isEmpty);
    expect(repository.reconcileCalls, 0);
    expect(repository.allDetailsCalls, 0);
    expect(tester.takeException(), isNull);
  });
}
