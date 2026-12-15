import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_page.dart';
import 'package:mission_book/presentation/today/today_page.dart';

import '../../support/widget_readiness.dart';

void main() {
  late AppDatabase db;
  late DriftMissionRepository repository;
  late MissionService service;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 12, 16, 2);
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = DriftMissionRepository(db, clock: () => now);
    service = MissionService(repository, clock: () => now);
  });

  tearDown(() async {
    await service.dispose();
    await db.close();
  });

  Future<MissionDetail> seed({
    required String id,
    required String title,
    required String date,
    String timeZone = 'Asia/Shanghai',
    int minutes = 30,
  }) async {
    final created = DateTime.utc(2026, 12, 1);
    await repository.create(
      MissionCreation(
        mission: Mission(
          id: id,
          title: title,
          createdAt: created,
          updatedAt: created,
        ),
        scheduleId: '$id-schedule',
        planId: '$id-plan',
        scheduledDate: date,
        timeZone: timeZone,
        plannedDurationMinutes: minutes,
        objective: '目标 $id',
        steps: const [],
      ),
    );
    return (await service.findDetail(missionId: id))!;
  }

  Widget app() => MaterialApp(
    theme: AppTheme.light,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(
      body: TodayPage(missionService: service, clock: () => now),
    ),
  );

  testWidgets('今天视图按需展开待重新安排并复用详情编辑补做入口', (tester) async {
    await seed(id: 'today-task', title: '今天数学', date: '2026-12-16');
    await seed(id: 'overdue-task', title: '逾期阅读', date: '2026-12-14');
    await tester.pumpWidget(app());
    await pumpUntil(
      tester,
      () => find.text('待重新安排').evaluate().isNotEmpty,
      reason: '今天页应加载待重新安排摘要',
    );
    expect(find.textContaining('共 1 项'), findsOneWidget);
    expect(find.textContaining('12月14日'), findsOneWidget);
    expect(find.text('逾期阅读'), findsNothing, reason: '未展开时不加载条目');
    expect(find.text('今天数学'), findsOneWidget);

    await tester.tap(find.byKey(const Key('today-overdue-toggle')));
    await pumpUntil(
      tester,
      () => find.text('逾期阅读').evaluate().isNotEmpty,
      reason: '展开后应加载逾期待重新安排任务',
    );
    expect(
      find.byKey(const ValueKey('overdue-row-overdue-task')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('overdue-row-overdue-task')),
        matching: find.textContaining('原计划 12月14日'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('逾期阅读'));
    await pumpUntil(
      tester,
      () => find.byType(MissionDetailPage).evaluate().isNotEmpty,
      reason: '点击条目进入复用详情页',
    );
    await pumpUntil(
      tester,
      () => find.byKey(const Key('edit-mission')).evaluate().isNotEmpty,
      reason: '详情页应继续提供编辑/改期入口',
    );
    expect(find.byKey(const Key('edit-mission')), findsOneWidget);
    expect(find.text('改期 / 修改任务'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());

    // 返回今天页后用业务入口手工改期，列表自动刷新且逾期入口消失。
    await tester.pumpWidget(app());
    await pumpUntil(tester, () => find.text('待重新安排').evaluate().isNotEmpty);
    final detail = (await tester.runAsync(
      () => service.findDetail(missionId: 'overdue-task'),
    ))!;
    await tester.runAsync(
      () => service.edit(
        original: detail,
        input: MissionEditInput(
          title: detail.mission.title,
          objective: detail.executionPlan.objective,
          scheduledDate: '2026-12-16',
          plannedDurationMinutes: detail.schedule.plannedDurationMinutes,
          timePolicy: TimePolicy.flexible,
        ),
      ),
    );
    await pumpUntil(
      tester,
      () =>
          find.text('待重新安排').evaluate().isEmpty &&
          find.text('逾期阅读').evaluate().isNotEmpty,
      reason: '手工改期后今天视图自动刷新',
    );
    expect(find.text('逾期阅读'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('上海时间跨午夜自动进入新一天并显示新增逾期任务', (tester) async {
    // 上海 12 月 15 日 23:59，任务原计划同日尚未逾期；另一项为前一天积压。
    now = DateTime.utc(2026, 12, 15, 15, 59);
    await seed(id: 'dec14', title: '前日积压', date: '2026-12-14');
    await seed(id: 'dec15', title: '当日任务', date: '2026-12-15');
    await tester.pumpWidget(app());
    await pumpUntil(tester, () => find.text('待重新安排').evaluate().isNotEmpty);
    expect(find.textContaining('共 1 项'), findsOneWidget);
    expect(find.textContaining('12月14日'), findsOneWidget);

    now = DateTime.utc(2026, 12, 15, 16);
    await tester.pump(const Duration(minutes: 1));
    await pumpUntil(
      tester,
      () => find.textContaining('共 2 项').evaluate().isNotEmpty,
      reason: '跨午夜后应自动刷新今天视图和逾期数量',
    );
    expect(find.textContaining('12月15日'), findsOneWidget);
    await tester.tap(find.byKey(const Key('today-overdue-toggle')));
    await pumpUntil(
      tester,
      () =>
          find
              .byKey(const ValueKey('overdue-row-dec14'))
              .evaluate()
              .isNotEmpty &&
          find.byKey(const ValueKey('overdue-row-dec15')).evaluate().isNotEmpty,
      reason: '展开后按原计划日期升序加载两项逾期任务',
    );
    expect(find.text('前日积压'), findsWidgets);
    expect(find.text('当日任务'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('后台跨午夜恢复前台时滚动到今天并更新入口', (tester) async {
    now = DateTime.utc(2026, 12, 15, 15, 59);
    await seed(id: 'dec14', title: '前日积压', date: '2026-12-14');
    await seed(id: 'dec15', title: '当日任务', date: '2026-12-15');
    await tester.pumpWidget(app());
    await pumpUntil(tester, () => find.text('待重新安排').evaluate().isNotEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    now = DateTime.utc(2026, 12, 16, 1);
    await tester.runAsync(
      () => seed(id: 'dec15-late', title: '次日新建任务', date: '2026-12-15'),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpUntil(
      tester,
      () => find.textContaining('共 3 项').evaluate().isNotEmpty,
      reason: '恢复前台后应重读并显示新增的逾期任务',
    );
    expect(find.textContaining('12月15日'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
