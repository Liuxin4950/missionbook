import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/presentation/goals/list/goals_page.dart';

import '../../../support/service_fixtures.dart';

// 模拟提交前失败、提交后响应丢失，以及慢请求；仍执行真实数据库保存。
class _UncertainRepository extends DriftGoalRepository {
  _UncertainRepository(super.database);
  bool failBefore = false;
  bool loseReply = false;
  Completer<void>? gate;
  @override
  Future<void> create(Goal goal) async {
    if (gate != null) await gate!.future;
    if (failBefore) throw StateError('测试：写入前失败');
    await super.create(goal);
    if (loseReply) {
      loseReply = false;
      throw StateError('测试：成功响应丢失');
    }
  }
}

void main() {
  late AppDatabase db;
  late _UncertainRepository repository;
  late GoalService service;
  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = _UncertainRepository(db);
    service = goalServiceForTest(repository);
  });
  tearDown(() async {
    await service.dispose();
    await db.close();
  });

  Future<void> open(
    WidgetTester tester, {
    double scale = 1,
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: GoalsPage(service: service),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 导入页把“粘贴 JSON”放在默认收起的一行里，展开后才能输入或读取草稿。
  Future<void> openImportPaste(WidgetTester tester) async {
    if (find.byKey(const Key('goal-import-input')).evaluate().isEmpty) {
      if (find
          .byKey(const Key('goal-import-paste-toggle'))
          .evaluate()
          .isEmpty) {
        await tap(tester, 'goal-more-filters');
        await tap(tester, 'goal-import-menu');
      }
      await tap(tester, 'goal-import-paste-toggle');
    }
  }

  testWidgets('空列表→校验→保存→详情→返回列表→重建重读', (tester) async {
    await open(tester);
    expect(find.text('还没有目标'), findsOneWidget);
    await tap(tester, 'goal-create');
    await tap(tester, 'goal-save');
    expect(find.text('请填写目标名称'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('goal-title-input')),
      '  独立开发 Flutter 应用  ',
    );
    await tester.enterText(
      find.byKey(const Key('goal-description-input')),
      '把业务流程做完整',
    );
    await tester.enterText(find.byKey(const Key('goal-why-input')), '想做自己的工具');
    await tap(tester, 'goal-save');
    expect(find.text('目标详情'), findsNothing);
    final created = (await service.reader.findGoals()).single;
    expect(find.byKey(Key('goal-${created.id}')), findsOneWidget);
    await tap(tester, 'goal-details-${created.id}');
    expect(find.text('独立开发 Flutter 应用'), findsOneWidget);
    await tap(tester, 'goal-description-toggle');
    expect(find.text('想做自己的工具'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    final goal = (await service.reader.findGoals()).single;
    expect(find.byKey(Key('goal-${goal.id}')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await tap(tester, 'goal-details-${goal.id}');
    expect(find.text('目标详情'), findsOneWidget);
  });

  testWidgets('编辑目标、搁置、达成、放弃及从隐藏列表恢复都读取正式状态', (tester) async {
    final goal = service.prepareCreation(title: '原目标');
    await service.create(goal);
    await open(tester);
    await tap(tester, 'goal-details-${goal.id}');
    await tap(tester, 'goal-status-menu');
    await tap(tester, 'goal-edit');
    await tester.enterText(find.byKey(const Key('goal-title-input')), '修改后的目标');
    await tap(tester, 'goal-save');
    expect((await service.reader.findById(goal.id))!.title, '修改后的目标');
    expect(find.text('修改后的目标'), findsOneWidget);

    await tap(tester, 'goal-status-menu');
    await tester.tap(find.text('暂时搁置').last);
    await tester.pumpAndSettle();
    expect((await service.reader.findById(goal.id))!.status, GoalStatus.paused);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('修改后的目标'), findsNothing);
    await tap(tester, 'goal-filter-paused');
    expect(find.text('修改后的目标'), findsOneWidget);
    await tap(tester, 'goal-details-${goal.id}');
    await tap(tester, 'goal-status-menu');
    await tester.tap(find.text('标为已达成').last);
    await tester.pumpAndSettle();
    expect(
      (await service.reader.findById(goal.id))!.status,
      GoalStatus.achieved,
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tap(tester, 'goal-filter-achieved');
    await tap(tester, 'goal-details-${goal.id}');
    await tap(tester, 'goal-status-menu');
    await tester.tap(find.text('放弃目标').last);
    await tester.pumpAndSettle();
    expect(find.text('放弃这项目标？'), findsOneWidget);
    await tester.tap(find.text('放弃目标').last);
    await tester.pumpAndSettle();
    expect(
      (await service.reader.findById(goal.id))!.status,
      GoalStatus.dropped,
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('修改后的目标'), findsNothing);
    await tap(tester, 'goal-more-filters');
    await tester.tap(find.text('已放弃的目标').last);
    await tester.pumpAndSettle();
    await tap(tester, 'goal-details-${goal.id}');
    await tap(tester, 'goal-status-menu');
    await tester.tap(find.text('恢复推进').last);
    await tester.pumpAndSettle();
    expect((await service.reader.findById(goal.id))!.status, GoalStatus.active);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('修改后的目标'), findsNothing);
    await tap(tester, 'goal-filter-active');
    expect(find.text('修改后的目标'), findsOneWidget);
  });

  testWidgets('已放弃分类有独立选中项，大字体下可切回进行中', (tester) async {
    await open(tester, scale: 2);
    await tap(tester, 'goal-more-filters');
    await tester.tap(find.text('已放弃的目标'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goal-filter-dropped')), findsOneWidget);
    expect(find.text('没有已放弃的目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tap(tester, 'goal-filter-active');
    expect(find.byKey(const Key('goal-filter-dropped')), findsNothing);
    expect(find.text('还没有目标'), findsOneWidget);
  });

  testWidgets('目标分类空态与分类栏等宽，共用插画和标题对齐', (tester) async {
    for (final width in [390.0, 768.0, 1366.0]) {
      await open(tester, width: width);
      final filter = find.byKey(const Key('goal-filter-active'));
      final top = tester.getTopLeft(filter).dy;
      final card = find.byKey(const Key('goal-empty-state'));
      final original = tester.getRect(card);
      for (final (status, title) in [
        ('active', '还没有目标'),
        ('paused', '没有已搁置的目标'),
        ('achieved', '没有已达成的目标'),
      ]) {
        await tap(tester, 'goal-filter-$status');
        final heading = tester.widget<Text>(find.text(title));
        expect(
          heading.style,
          Theme.of(tester.element(find.text(title))).textTheme.titleMedium,
        );
        expect(heading.textAlign, TextAlign.center);
        expect(tester.getRect(card).left, original.left);
        expect(tester.getRect(card).width, original.width);
        expect(
          find.byKey(Key('goal-empty-illustration-$status')),
          findsOneWidget,
        );
        expect(tester.getTopLeft(filter).dy, top);
        expect(find.text('0 个目标'), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('goal-return-active')));
      await tester.pumpAndSettle();
      expect(find.text('还没有目标'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('进行中空态只保留创建，导入从右上角菜单进入', (tester) async {
    await open(tester);
    expect(find.text('导入文件'), findsNothing);
    expect(find.byKey(const Key('goal-create')), findsOneWidget);
    expect(find.byKey(const Key('goal-import-menu')), findsNothing);
    await openImportPaste(tester);
    final importInput = find.descendant(
      of: find.byKey(const Key('goal-import-input')),
      matching: find.byType(TextField),
    );
    final input = tester.widget<TextField>(importInput);
    expect(
      input.style,
      Theme.of(
        tester.element(find.byKey(const Key('goal-import-input'))),
      ).textTheme.bodyLarge,
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goal-import-input')), findsNothing);
    await tap(tester, 'goal-create');
    expect(find.byKey(const Key('goal-title-input')), findsOneWidget);
    expect(await service.reader.findGoals(), isEmpty);
  });

  testWidgets('搁置和达成空态仅显示本分类，手机和宽屏均不混入进行中目标或导入创建', (tester) async {
    final active = service.prepareCreation(title: '现有进行中目标');
    await service.create(active);
    for (final width in [390.0, 1366.0]) {
      await open(tester, width: width);
      for (final (status, title) in [
        ('paused', '没有已搁置的目标'),
        ('achieved', '没有已达成的目标'),
      ]) {
        await tap(tester, 'goal-filter-$status');
        expect(find.text(title), findsOneWidget);
        expect(find.text('0 个目标'), findsOneWidget);
        expect(find.text(active.title), findsNothing);
        expect(find.text('进行中的目标'), findsNothing);
        expect(find.text('继续探索'), findsNothing);
        expect(find.byKey(const Key('goal-create')), findsNothing);
        expect(find.byKey(const Key('goal-import-input')), findsNothing);
        expect(find.text('导入大纲'), findsNothing);
        await tap(tester, 'goal-more-filters');
        expect(find.text('导入目标大纲'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tap(tester, 'goal-filter-active');
      expect(find.byKey(Key('goal-${active.id}')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('导入页返回保护草稿，放弃后可切换分类并重新导入', (tester) async {
    const draft = '{"尚未保存":"导入草稿"}';
    for (final width in [390.0, 1366.0]) {
      await open(tester, width: width);
      await openImportPaste(tester);
      await tester.enterText(find.byKey(const Key('goal-import-input')), draft);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('离开目标导入？'), findsOneWidget);
      await tester.tap(find.text('继续查看'));
      await tester.pumpAndSettle();
      expect(find.text('没有已搁置的目标'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('goal-import-input')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        draft,
      );
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃输入'));
      await tester.pumpAndSettle();
      await tap(tester, 'goal-filter-achieved');
      expect(find.text('没有已达成的目标'), findsOneWidget);
      expect(find.byKey(const Key('goal-import-input')), findsNothing);
      await tap(tester, 'goal-filter-active');
      await openImportPaste(tester);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const Key('goal-import-input')),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        isEmpty,
      );
      expect(await service.reader.findGoals(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('系统返回保留或放弃草稿，放弃不写入', (tester) async {
    await open(tester);
    await tap(tester, 'goal-create');
    await tester.enterText(find.byKey(const Key('goal-title-input')), '未保存目标');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续填写'));
    await tester.pumpAndSettle();
    expect(find.text('未保存目标'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('离开'));
    await tester.pumpAndSettle();
    expect(await service.reader.findGoals(), isEmpty);
  });

  testWidgets('写入前失败保留输入，可确认未保存后继续编辑', (tester) async {
    repository.failBefore = true;
    await open(tester);
    await tap(tester, 'goal-create');
    await tester.enterText(find.byKey(const Key('goal-title-input')), '原目标');
    await tap(tester, 'goal-save');
    expect(find.textContaining('暂时未能确认保存结果'), findsOneWidget);
    await tester.tap(find.text('确认结果并继续编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('goal-title-input')), '调整后的目标');
    repository.failBefore = false;
    await tap(tester, 'goal-save');
    expect((await service.reader.findGoals()).single.title, '调整后的目标');
  });

  testWidgets('提交后响应丢失，重试同一请求只创建一个目标', (tester) async {
    repository.loseReply = true;
    await open(tester);
    await tap(tester, 'goal-create');
    await tester.enterText(find.byKey(const Key('goal-title-input')), '稳定请求');
    await tap(tester, 'goal-save');
    expect(find.text('重试保存'), findsOneWidget);
    expect(await service.reader.findGoals(), hasLength(1));
    await tap(tester, 'goal-save');
    expect(find.text('目标详情'), findsNothing);
    expect(find.text('稳定请求'), findsOneWidget);
    expect(await service.reader.findGoals(), hasLength(1));
  });

  testWidgets('保存期间阻止重复点击和返回；窄屏大字体可滚动完成', (tester) async {
    await open(tester, scale: 2);
    await tap(tester, 'goal-create');
    await tester.enterText(
      find.byKey(const Key('goal-title-input')),
      '长一点的目标名称，循序渐进学习',
    );
    repository.gate = Completer<void>();
    await tap(tester, 'goal-save');
    expect(find.text('正在保存…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('新建目标'), findsOneWidget);
    repository.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('目标详情'), findsNothing);
    expect(find.text('长一点的目标名称，循序渐进学习'), findsOneWidget);
    expect(await service.reader.findGoals(), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
