import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_page.dart';
import 'package:mission_book/presentation/missions/form/mission_form_page.dart';
import 'package:mission_book/presentation/missions/execution/mission_execution_page.dart';
import 'package:mission_book/presentation/widgets/detail_pane.dart';
import 'package:mission_book/presentation/widgets/app_top_bar.dart';
import 'package:mission_book/application/notifications/app_notification_service.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';
import 'package:mission_book/data/notifications/reminder_store.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/goals/list/goals_page.dart';
import 'package:mission_book/presentation/missions/record/mission_record_workspace.dart';
import 'package:mission_book/presentation/goals/detail/goal_detail_page.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/me/me_page.dart';
import 'package:mission_book/presentation/today/today_page.dart';
import 'package:mission_book/presentation/goals/form/goal_form_page.dart';
import 'package:mission_book/presentation/goals/form/goal_import_page.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';

/// Phase 2 验收闸口：右栏导航链（列表 → 详情 → 编辑 → 保存 → 返回）
/// 在宽屏/窄屏两载体下业务结果一致，缩放迁移不丢页面。
void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late DateTime now;
  late String missionId;

  setUp(() async {
    now = DateTime.utc(2026, 10, 25, 0);
    database = AppDatabase(executor: NativeDatabase.memory());
    goals = goalServiceForTest(DriftGoalRepository(database));
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    await createMissionForTest(
      missions,
      title: '验收任务',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    missionId = (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).single.mission.id;
  });
  tearDown(() async {
    await goals.dispose();
    await missions.dispose();
    await database.close();
  });

  Future<void> open(
    WidgetTester tester, {
    required double width,
    AppNotificationService? notifications,
    MotionSettings? motion,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shell = AppShell(
      missionService: missions,
      goalService: goals,
      backupService: TestBackup(),
      device: TestAppDevice(),
      notifications: notifications,
      clock: () => now,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: motion == null
            ? shell
            : MotionSettingsHost(settings: motion, child: shell),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    expect(finder, findsOneWidget, reason: '操作前应存在唯一入口：$key');
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapBack(WidgetTester tester) async {
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
  }

  Future<String> finishRecentMissions() async {
    Future<void> finish(String id) async {
      var detail = (await missions.findDetail(missionId: id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.start,
        ),
      );
      now = now.add(const Duration(minutes: 5));
      detail = (await missions.findDetail(missionId: id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
    }

    await finish(missionId);
    await createMissionForTest(
      missions,
      title: '另一条最近行动',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    final second = (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).firstWhere((item) => item.mission.id != missionId).mission.id;
    await finish(second);
    return second;
  }

  testWidgets('目标创建与导入互切，并保护未保存的创建草稿', (tester) async {
    await open(tester, width: 1280);
    await tester.tap(find.byKey(const ValueKey('navigation-item-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建目标').first);
    await tester.pumpAndSettle();
    expect(find.byType(GoalFormPage), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '未保存的目标');
    await tester.tap(find.byKey(const Key('goal-more-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-import-menu')));
    await tester.pumpAndSettle();
    expect(find.text('离开本次填写？'), findsOneWidget);
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.text('未保存的目标'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goal-more-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-import-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('离开').last);
    await tester.pumpAndSettle();
    expect(find.byType(GoalImportPage), findsOneWidget);
    // 导入工作区的粘贴入口默认收起，展开后再写草稿。
    await tapKey(tester, 'goal-import-paste-toggle');
    await tester.enterText(find.byKey(const Key('goal-import-input')), '导入草稿');
    await tester.tap(find.text('创建目标').first);
    await tester.pumpAndSettle();
    expect(find.text('离开目标导入？'), findsOneWidget);
    await tester.tap(find.text('放弃输入'));
    await tester.pumpAndSettle();
    expect(find.byType(GoalFormPage), findsOneWidget);
  });

  testWidgets('我的最近行动可连续互切，右栏整条返回链替换且连点不叠页', (tester) async {
    final secondId = await finishRecentMissions();
    await open(tester, width: 1280);
    await tester.tap(find.byKey(const ValueKey('navigation-item-3')));
    await tester.pumpAndSettle();
    await tapKey(tester, 'profile-record-$missionId');
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;

    for (final id in [secondId, missionId]) {
      await tapKey(tester, 'profile-record-$id');
      expect(
        tester
            .widget<MissionRecordWorkspace>(find.byType(MissionRecordWorkspace))
            .detail
            .mission
            .id,
        id,
      );
      expect(controller.entries, hasLength(1));
    }
    // 右栏内部再打开详情后，左栏仍应能切换整条链。
    await tester.tap(find.byTooltip('任务详情'));
    await tester.pumpAndSettle();
    expect(controller.entries, hasLength(2));
    final other = find.byKey(ValueKey('profile-record-$secondId'));
    await tester.ensureVisible(other);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(controller.entries, hasLength(1));
    expect(find.byType(MissionDetailPage), findsNothing);
    expect(
      tester
          .widget<MissionRecordWorkspace>(find.byType(MissionRecordWorkspace))
          .detail
          .mission
          .id,
      secondId,
    );
    // 缩到单列仍保留同一记录实例，返回后可以打开另一条。
    final recordState = tester.state(find.byType(MissionRecordWorkspace));
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(
      tester.state(find.byType(MissionRecordWorkspace)),
      same(recordState),
    );
    await tapBack(tester);
    await tapKey(tester, 'profile-record-$missionId');
    expect(
      tester
          .widget<MissionRecordWorkspace>(find.byType(MissionRecordWorkspace))
          .detail
          .mission
          .id,
      missionId,
    );
    await tapBack(tester);
    expect(controller.entries, isEmpty);
    expect(find.byType(MissionRecordWorkspace), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('我的目标、记录和设置可交替切换，设置不因旧页面关闭而锁住', (tester) async {
    await finishRecentMissions();
    final firstGoal = goals.prepareCreation(title: '第一个真实目标');
    final secondGoal = goals.prepareCreation(title: '第二个真实目标');
    await goals.create(firstGoal);
    await goals.create(secondGoal);
    await open(tester, width: 1280);
    await tester.tap(find.byKey(const ValueKey('navigation-item-3')));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    for (final goal in [firstGoal, secondGoal]) {
      await tapKey(tester, 'profile-goal-${goal.id}');
      expect(
        tester.widget<GoalDetailPage>(find.byType(GoalDetailPage)).goalId,
        goal.id,
      );
      await tapKey(tester, 'profile-record-$missionId');
      expect(find.byType(MissionRecordWorkspace), findsOneWidget);
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(MePage),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await tapKey(tester, 'me-settings');
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(controller.entries, hasLength(1));
    }
    await tapBack(tester);
    expect(controller.entries, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('我的右栏切换仍保护目标编辑草稿，取消后可再次选择记录', (tester) async {
    await finishRecentMissions();
    final goal = goals.prepareCreation(title: '有草稿的目标');
    await goals.create(goal);
    await open(tester, width: 1280);
    await tester.tap(find.byKey(const ValueKey('navigation-item-3')));
    await tester.pumpAndSettle();
    await tapKey(tester, 'profile-goal-${goal.id}');
    await tapKey(tester, 'goal-status-menu');
    await tapKey(tester, 'goal-edit');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('goal-title-input')),
        matching: find.byType(TextFormField),
      ),
      '还没有保存的修改',
    );
    await tester.pumpAndSettle();
    await tapKey(tester, 'profile-record-$missionId');
    expect(find.text('放弃这次修改？'), findsOneWidget);
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.byType(GoalFormPage), findsOneWidget);
    expect(find.text('还没有保存的修改'), findsOneWidget);
    await tapKey(tester, 'profile-record-$missionId');
    await tester.tap(find.text('离开'));
    await tester.pumpAndSettle();
    expect(find.byType(MissionRecordWorkspace), findsOneWidget);
    expect((await goals.reader.findById(goal.id))!.title, '有草稿的目标');
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    expect(controller.entries, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('宽屏右栏：列表→详情→编辑→保存→返回，结果与 push 载体一致', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    // 真正进入嵌套右栏：左侧列表和导航同时保留，不能回退成全屏push。
    expect(find.byType(MissionDetailPage), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsOneWidget);
    final host = tester.widget<DetailPaneHost>(find.byType(DetailPaneHost));
    expect(host.controller.hasContent, isTrue);
    expect(host.controller.entries.single.label, '任务详情');
    final listBounds = tester.getRect(find.byKey(const Key('today-list')));
    final detailBounds = tester.getRect(find.byType(MissionDetailPage));
    expect(listBounds.width, greaterThanOrEqualTo(480));
    expect(detailBounds.width, inInclusiveRange(360, 640));
    expect(listBounds.right, lessThan(detailBounds.left));
    await tapKey(tester, 'edit-mission');
    expect(find.byType(MissionFormPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('mission-title')), '验收任务改');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存修改'));
    await tester.pumpAndSettle();
    // 保存结果回传：返回链回到详情并显示新标题。
    expect(find.byType(MissionDetailPage), findsOneWidget);
    expect(find.text('验收任务改'), findsWidgets);
    await tapBack(tester);
    // 返回链走空后外壳恢复，导航回归。
    expect(find.byKey(const ValueKey('navigation-item-0')), findsOneWidget);
    final saved = (await missions.findDetail(missionId: missionId))!;
    expect(saved.mission.title, '验收任务改');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('右栏表单未保存时返回先确认，取消保留草稿，放弃才离开', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'edit-mission');
    await tester.enterText(find.byKey(const Key('mission-title')), '未保存草稿');
    await tester.pumpAndSettle();
    await tapBack(tester);
    // 未保存确认出现：继续填写保留草稿。
    expect(find.text('放弃本次修改？'), findsOneWidget);
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.byType(MissionFormPage), findsOneWidget);
    expect(find.text('未保存草稿'), findsOneWidget);
    await tapBack(tester);
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.byType(MissionFormPage), findsNothing);
    // 放弃后原任务不变。
    final saved = (await missions.findDetail(missionId: missionId))!;
    expect(saved.mission.title, '验收任务');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窗口缩放只换载体：右栏栈原样保留，返回链和页面身份不丢', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'edit-mission');
    await tester.enterText(find.byKey(const Key('mission-title')), '缩放保留');
    await tester.pumpAndSettle();
    final originalFormState = tester.state(find.byType(MissionFormPage));
    // 1280（并排）→ 390（全屏接管）：同一个表单实例，草稿还在。
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(MissionFormPage), findsOneWidget);
    expect(find.text('缩放保留'), findsOneWidget);
    expect(tester.state(find.byType(MissionFormPage)), same(originalFormState));
    // 390 → 1280：仍然是同一个表单，未重建。
    tester.view.physicalSize = const Size(1280, 844);
    await tester.pumpAndSettle();
    expect(find.byType(MissionFormPage), findsOneWidget);
    expect(find.text('缩放保留'), findsOneWidget);
    expect(tester.state(find.byType(MissionFormPage)), same(originalFormState));
    await tapBack(tester);
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄屏全屏接管：链路与宽屏一致，子页不复制底部导航', (tester) async {
    await open(tester, width: 390);
    await tapKey(tester, 'mission-$missionId');
    expect(find.byType(MissionDetailPage), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsNothing);
    await tapBack(tester);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('上海跨年仍按注入时钟查询今天，不使用宿主日期或UTC日期', (tester) async {
    // UTC 仍是上一年；页面必须展示上海已经进入的 2032-01-01。
    now = DateTime.utc(2031, 12, 31, 16, 5);
    await createMissionForTest(
      missions,
      title: '跨年任务',
      scheduledDate: '2032-01-01',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    final nextYearMission = (await missions.findScheduledOn(
      scheduledDate: '2032-01-01',
    )).single;
    await open(tester, width: 1280);
    expect(find.byKey(Key('mission-$missionId')), findsNothing);
    await tapKey(tester, 'mission-${nextYearMission.mission.id}');
    expect(find.byType(MissionDetailPage), findsOneWidget);
    expect(find.text('跨年任务'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('替换或清空右栏不能绕过未保存表单守卫', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'edit-mission');
    await tester.enterText(find.byKey(const Key('mission-title')), '保留的草稿');
    await tester.pumpAndSettle();
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    for (final replace in [DetailPaneReplace.top, DetailPaneReplace.all]) {
      final result = controller.open<void>(
        DetailPaneEntry('其他任务', (_) => const Scaffold(body: Text('替换目标'))),
        replace: replace,
      );
      result.ignore();
      await tester.pumpAndSettle();
      expect(find.text('放弃本次修改？'), findsOneWidget);
      await tester.tap(find.text('继续填写'));
      await tester.pumpAndSettle();
      expect(find.text('保留的草稿'), findsOneWidget);
      expect(find.text('替换目标'), findsNothing);
      expect(controller.entries, hasLength(2));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('宽屏结束后不退出右栏，今天立即显示已结束并移除当前任务', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'execution-start');
    now = now.add(const Duration(minutes: 3));
    await tapKey(tester, 'execution-end');
    await tapKey(tester, 'report-completed');
    await tapKey(tester, 'report-confirm');
    final row = find.byKey(Key('mission-$missionId'));
    expect(
      find.descendant(of: row, matching: find.textContaining('已结束')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && (widget.properties.label?.contains('已结束') ?? false),
      )),
      findsOneWidget,
    );
    expect(find.byKey(const Key('active-mission')), findsNothing);
    expect(
      (await missions.findDetail(missionId: missionId))!.phase,
      MissionPhase.closed,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('关闭分页偏好即时收起并排，整页与重开均不出现错误的还原入口', (tester) async {
    final motion = MotionSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(motion.dispose);
    await motion.load();
    await open(tester, width: 1280, motion: motion);
    await tapKey(tester, 'mission-$missionId');
    expect(find.byType(MissionDetailPage), findsOneWidget);
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);

    await motion.selectOpenSubpagesInPane(false);
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(controller.canRestorePaneSplit, isFalse);
    expect(find.byKey(const Key('pane-split-door')), findsNothing);
    expect(find.byKey(const Key('pane-restore-split')), findsNothing);

    await tapKey(tester, 'edit-mission');
    expect(find.byType(MissionFormPage), findsOneWidget);
    expect(find.byKey(const Key('pane-restore-split')), findsNothing);

    await motion.selectOpenSubpagesInPane(true);
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('宽屏点击主导航会关闭旧面板，目标立即出现在可见工作区', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tester.tap(find.byKey(const ValueKey('navigation-item-1')));
    await tester.pumpAndSettle();
    expect(find.byType(GoalsPage), findsOneWidget);
    expect(find.byType(MissionDetailPage), findsNothing);
    expect(
      tester
          .widget<DetailPaneHost>(find.byType(DetailPaneHost))
          .controller
          .hasContent,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('主导航切换先确认草稿，取消不偷换底层页面', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'edit-mission');
    await tester.enterText(find.byKey(const Key('mission-title')), '导航草稿');
    await tester.tap(find.byKey(const ValueKey('navigation-item-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.text('导航草稿'), findsOneWidget);
    expect(find.byType(GoalsPage), findsNothing);
    await tester.tap(find.byKey(const ValueKey('navigation-item-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(find.byType(GoalsPage), findsOneWidget);
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '验收任务',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('左侧选择另一任务替换右栏，返回不再翻出旧任务', (tester) async {
    await createMissionForTest(
      missions,
      title: '第二任务',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    final second = (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).firstWhere((item) => item.mission.id != missionId);
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'mission-${second.mission.id}');
    final detail = tester.widget<MissionDetailPage>(
      find.byType(MissionDetailPage),
    );
    expect(detail.missionId, second.mission.id);
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    expect(controller.entries, hasLength(1));
    final background = tester.widget<ColoredBox>(
      find.byKey(const Key('workspace-background')),
    );
    expect(background.color, AppTheme.light.scaffoldBackgroundColor);
    await tapBack(tester);
    expect(find.byType(MissionDetailPage), findsNothing);
    expect(controller.entries, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('当前任务固定在底部，多个暂停任务只在点开后展示，小窗大字体仍可滚动', (tester) async {
    final first = (await missions.findDetail(missionId: missionId))!;
    await missions.execute(
      missions.prepareExecution(detail: first, type: ExecutionEventType.start),
    );
    final running = (await missions.findDetail(missionId: missionId))!;
    await missions.execute(
      missions.prepareExecution(
        detail: running,
        type: ExecutionEventType.pause,
      ),
    );
    await createMissionForTest(
      missions,
      title: '正在专注的第二项',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 20,
    );
    final second = (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).firstWhere((item) => item.mission.id != missionId);
    final next = (await missions.findDetail(missionId: second.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: next, type: ExecutionEventType.start),
    );
    for (final width in [320.0, 390.0, 768.0, 1280.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = width == 320 ? 2 : 1;
      await open(tester, width: width);
      final bar = tester.getRect(find.byKey(const Key('active-mission')));
      final list = tester.getRect(find.byKey(const Key('today-list')));
      expect(bar.top, greaterThan(list.top + list.height * .5));
      expect(bar.height, lessThan(120));
      expect(find.byType(ExpansionTile), findsNothing);
      expect(tester.takeException(), isNull);
    }
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.tap(find.byKey(const Key('active-missions-picker')));
    await tester.pumpAndSettle();
    expect(find.text('当前任务'), findsOneWidget);
    final paused = find.widgetWithText(ListTile, '验收任务');
    expect(paused, findsOneWidget);
    await tester.tap(paused);
    await tester.pumpAndSettle();
    expect(find.byType(MissionExecutionPage), findsOneWidget);
    expect(
      (await missions.findDetail(missionId: missionId))!.phase,
      MissionPhase.paused,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('切换主导航不能丢失结束报告草稿', (tester) async {
    await open(tester, width: 1280);
    await tapKey(tester, 'mission-$missionId');
    await tapKey(tester, 'execution-start');
    await tapKey(tester, 'execution-end');
    await tapKey(tester, 'report-not-completed');
    await tester.enterText(find.byKey(const Key('report-reason')), '报告草稿');
    await tester.tap(find.byKey(const ValueKey('navigation-item-1')));
    await tester.pumpAndSettle();
    expect(find.text('放弃本次报告？'), findsOneWidget);
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.text('报告草稿'), findsOneWidget);
    expect(find.byType(GoalsPage), findsNothing);
    expect(
      (await missions.findDetail(missionId: missionId))!.phase,
      MissionPhase.paused,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 在真实 AppShell 里放一条助手会话入口，专测橱窗门与返回矩阵。
  Future<DetailPaneController> openFakeChat(WidgetTester tester) async {
    final controller = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    unawaited(
      controller.open<void>(
        DetailPaneEntry(
          '助手会话',
          (_) => Scaffold(
            appBar: const AppTopBar(title: '测试会话'),
            body: const SizedBox.expand(key: Key('fake-chat')),
          ),
          identity: assistantConversationPaneIdentity,
          maxWidth: AppLayout.assistantPaneMaxWidth,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('宽屏橱窗门整高 24dp、贴着右栏，外侧没有隐形命中区', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    final door = find.byKey(const Key('pane-split-door'));
    expect(door, findsOneWidget);
    final doorRect = tester.getRect(door);
    final chatRect = tester.getRect(find.byKey(const Key('fake-chat')));
    final listRect = tester.getRect(find.byKey(const Key('today-list')));
    expect(doorRect.width, AppLayout.splitDoorWidth);
    expect(doorRect.height, 844);
    expect(doorRect.right, closeTo(chatRect.left, 0.01));
    expect(listRect.right, lessThanOrEqualTo(doorRect.left));
    expect(
      tester.getSize(find.byKey(const Key('pane-split-door-track'))).width,
      AppLayout.splitDoorTrackWidth,
    );

    // 门槽左侧 12dp 属于工作区：起拖不进入调宽。
    final outside = await tester.startGesture(
      Offset(doorRect.left - 12, doorRect.center.dy),
    );
    await outside.moveBy(const Offset(-60, 0));
    await tester.pump();
    expect(controller.isPaneResizing, isFalse);
    await outside.up();
    await tester.pumpAndSettle();
    expect(controller.paneSplitRatio, 0.5);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('从 10%/50%/90% 高度都能起拖并实时改两栏', (tester) async {
    await open(tester, width: 1578);
    final controller = await openFakeChat(tester);
    final door = find.byKey(const Key('pane-split-door'));
    var previous = controller.paneSplitRatio;
    for (final fraction in [0.1, 0.5, 0.9]) {
      final rect = tester.getRect(door);
      final gesture = await tester.startGesture(
        Offset(rect.center.dx, rect.top + rect.height * fraction),
      );
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      // 拖动预览实时改两栏，提交要等松手。
      expect(controller.isPaneResizing, isTrue);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.paneSplitRatio, greaterThan(previous));
      previous = controller.paneSplitRatio;
    }
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('拖到边缘只夹取页面宽度，不吸附或移除右侧页面', (tester) async {
    await open(tester, width: 1578);
    final controller = await openFakeChat(tester);
    final today = tester.state(find.byType(TodayPage));
    final navigator = controller.navigatorKey.currentState;
    final door = find.byKey(const Key('pane-split-door'));

    // 向右拖过边界后仍停在最小右栏宽度，不吸附到单栏。
    var rect = tester.getRect(door);
    var gesture = await tester.startGesture(rect.center);
    await gesture.moveBy(const Offset(900, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(find.byKey(const Key('fake-chat')), findsOneWidget);
    // 拖动只改栏宽：工作区页面与右栏 Navigator 都是原实例。
    expect(tester.state(find.byType(TodayPage)), same(today));
    expect(controller.navigatorKey.currentState, same(navigator));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('门从安全区顶接到底、不随工作区滚动，键盘出现时止于内容底部', (tester) async {
    await open(tester, width: 1280);
    await openFakeChat(tester);
    final door = find.byKey(const Key('pane-split-door'));
    final before = tester.getRect(door);
    expect(before.top, 0);
    expect(before.bottom, 844);

    // 工作区滚动只改自身内容，门不跟着滚动。
    final todayScroll = find
        .descendant(
          of: find.byType(TodayPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(todayScroll, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.getRect(door), before);

    // 键盘出现：止于可用内容底部，不铺到键盘下面。
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final withKeyboard = tester.getRect(door);
    expect(withKeyboard.top, 0);
    expect(withKeyboard.bottom, lessThanOrEqualTo(844 - 160 + .01));
    expect(withKeyboard.width, AppLayout.splitDoorWidth);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('点击分隔门全屏显示页面，显式还原保持同一页面实例', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    final chat = tester.widget(find.byKey(const Key('fake-chat')));
    await tester.tap(find.byKey(const Key('pane-split-door')));
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byKey(const Key('pane-split-door')), findsNothing);
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsNothing);
    expect(tester.widget(find.byKey(const Key('fake-chat'))), same(chat));
    controller.restorePaneSplit();
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isFalse);
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    expect(tester.widget(find.byKey(const Key('fake-chat'))), same(chat));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手动折叠后系统返回先恢复两栏，再次返回才离开聊天', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(controller.entries, hasLength(1));
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.entries, isEmpty);
    expect(
      find.byKey(const Key('fake-chat'), skipOffstage: false),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('聊天之上的未登记历史页优先返回，门不越过它显示', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    final navigator = controller.navigatorKey.currentState!;
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) =>
              const Scaffold(body: SizedBox.expand(key: Key('fake-history'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-history')), findsOneWidget);
    // 子页仍由同一右侧工作区承载，分隔门继续控制当前右侧页面工作区。
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    expect(controller.entries, hasLength(1));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-history')), findsNothing);
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    expect(controller.entries, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窄窗接管：同一聊天铺满窗口，返回按当前可见内容处理', (tester) async {
    await open(tester, width: 390);
    final controller = await openFakeChat(tester);
    expect(find.byKey(const Key('fake-chat')), findsOneWidget);
    expect(find.byKey(const Key('pane-split-door')), findsNothing);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.entries, isEmpty);
    expect(find.byKey(const ValueKey('navigation-item-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('全屏页面跨窗口缩放保持全屏，明确还原后出现分隔门', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byKey(const Key('fake-chat')), findsOneWidget);
    tester.view.physicalSize = const Size(1280, 844);
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byKey(const Key('pane-split-door')), findsNothing);
    controller.restorePaneSplit();
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pane-split-door')), findsOneWidget);
    expect(controller.paneSplitRatio, 0.5);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('窗口宽度变化丢弃拖动预览并保留上次提交比例', (tester) async {
    await open(tester, width: 1280);
    final controller = await openFakeChat(tester);
    final rect = tester.getRect(find.byKey(const Key('pane-split-door')));
    final gesture = await tester.startGesture(rect.center);
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(controller.isPaneResizing, isTrue);
    expect(controller.paneSplitRatio, 0.5);

    tester.view.physicalSize = const Size(1400, 844);
    await tester.pumpAndSettle();
    expect(controller.isPaneResizing, isFalse);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.paneSplitRatio, 0.5);
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('通知服务晚于外壳挂载仍能接收停止意图', (tester) async {
    final dir = Directory.systemTemp.createTempSync('shell_notification_fix_');
    final notifications = AppNotificationService(
      missions: missions,
      store: ReminderStore(File('${dir.path}/reminders.json')),
      dispatcher: const UnsupportedNotificationDispatcher(),
      now: () => now,
    );
    addTearDown(() async {
      await tester.runAsync(notifications.dispose);
      dir.deleteSync(recursive: true);
    });
    final before = (await missions.findDetail(missionId: missionId))!;
    await missions.execute(
      missions.prepareExecution(detail: before, type: ExecutionEventType.start),
    );
    await open(tester, width: 1280);
    await open(tester, width: 1280, notifications: notifications);
    final running = (await missions.findDetail(missionId: missionId))!;
    await tester.runAsync(
      () => notifications.handleAction(
        ReminderRequest(
          idempotencyKey: 'test-stop',
          notificationId: 88,
          missionId: missionId,
          scheduleRevisionId: running.schedule.id,
          kind: ReminderKind.executionRunning,
          title: '',
          body: '',
          expectedSequence: running.lastSequence,
          candidateEventIds: const {'pause': 'test-pause'},
        ),
        actionId: 'stop',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MissionExecutionPage), findsOneWidget);
    final paused = await tester.runAsync(
      () => missions.findDetail(missionId: missionId),
    );
    expect(paused!.phase.name, 'paused');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
