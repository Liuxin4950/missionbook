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

void main() {
  late AppDatabase db;
  late GoalService service;
  late Goal goal;

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    service = goalServiceForTest(DriftGoalRepository(db));
    goal = service.prepareCreation(title: '包含大量节点的目标');
    await service.create(goal);
  });

  tearDown(() async {
    await service.dispose();
    await db.close();
  });

  testWidgets('超过窗口阈值的目录只挂载可见行', (tester) async {
    final ids = <String>[];
    for (var index = 0; index < 100; index++) {
      final request = service.prepareNodeCreation(
        goalId: goal.id,
        title: '节点 $index',
      );
      await service.createNode(request);
      ids.add(request.id);
    }

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: GoalsPage(service: service),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('goal-outline-toggle-${goal.id}')));
    await tester.pumpAndSettle();

    // 大目录进入可见窗口模式：首行挂载，窗口外的行不构建。
    expect(find.byKey(const Key('goal-outline-window')), findsOneWidget);
    expect(find.byKey(Key('node-row-${ids.first}')), findsOneWidget);
    expect(find.byKey(Key('node-row-${ids[50]}')), findsNothing);
    expect(find.byKey(Key('node-row-${ids.last}')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
