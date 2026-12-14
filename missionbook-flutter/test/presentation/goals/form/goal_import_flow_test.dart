import 'dart:convert';
import 'dart:typed_data';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/repositories/repositories.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/goals/goal_file_picker.dart';
import 'package:mission_book/application/goals/goal_package_import_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/goal_import/goal_import_database.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_package_repository.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/presentation/goals/list/goals_page.dart';

const outline = '''{"schema":"mission-book.goal-outline","version":1,
"goal":{"title":"完成自己的项目","why":"持续练习"},
"nodes":[{"key":"interface","title":"界面","children":[{"key":"routes","title":"导航"}]},
{"key":"data","title":"数据"}]}''';

class _Picker implements GoalFilePicker {
  Uint8List? bytes;
  @override
  Future<GoalImportSource?> pickSource() async {
    final value = bytes;
    return value == null
        ? null
        : GoalImportSource(
            name: '目标.json',
            length: value.length,
            openRead: () async* {
              yield value;
            },
          );
  }
}

/// 在真实包导入仓储外面模拟“已提交但回复丢失”，用于验证同一请求不会重复建树。
class _UncertainPackageRepository extends DriftGoalPackageRepository {
  _UncertainPackageRepository(super.database);
  bool loseReply = false;
  @override
  Future<GoalImportResult> importPackage(
    GoalImportStage stage,
    GoalImportPreview preview,
    GoalImportOptions options,
    GoalImportCancellation cancellation,
  ) async {
    final result = await super.importPackage(
      stage,
      preview,
      options,
      cancellation,
    );
    if (loseReply) {
      loseReply = false;
      throw StateError('测试：保存成功但回复丢失');
    }
    return result;
  }
}

void main() {
  late AppDatabase db;
  late GoalImportDatabase stage;
  late _UncertainPackageRepository packages;
  late GoalService goals;
  late _Picker picker;
  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    stage = GoalImportDatabase(executor: NativeDatabase.memory());
    picker = _Picker();
    packages = _UncertainPackageRepository(db);
    goals = GoalService(
      DriftGoalRepository(db),
      filePicker: picker,
      packages: GoalPackageImportService(
        stage: stage,
        repository: packages,
        onCommitted: () => goals.refreshAfterExternalCommit(),
      ),
    );
  });
  tearDown(() async {
    await goals.dispose();
    await stage.close();
    await db.close();
  });

  Future<void> open(WidgetTester tester) async {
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
        home: GoalsPage(service: goals),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 导入页把“粘贴 JSON”放在默认收起的一行里，展开后才能输入或读取草稿。
  Future<void> openImportPaste(WidgetTester tester) async {
    await tap(tester, 'goal-more-filters');
    await tap(tester, 'goal-import-menu');
    await tap(tester, 'goal-import-paste-toggle');
  }

  testWidgets('粘贴校验预览完整树，确认之前零写入，确认后原位显示正式目标', (tester) async {
    await open(tester);
    await openImportPaste(tester);
    await tester.enterText(find.byKey(const Key('goal-import-input')), outline);
    await tap(tester, 'goal-import-preview');
    expect(find.textContaining('完整大纲 · 3 个节点'), findsOneWidget);
    expect(find.text('界面 › 导航'), findsOneWidget);
    expect(await goals.reader.findGoals(), isEmpty);
    await tap(tester, 'goal-import-confirm');
    expect((await goals.reader.findGoals()).single.title, '完成自己的项目');
    final saved = (await goals.reader.findGoals()).single;
    expect(await goals.reader.findNodes(saved.id), hasLength(3));
    expect(find.byKey(const Key('goal-import-confirm')), findsNothing);
    expect(find.byKey(Key('goal-${saved.id}')), findsOneWidget);
  });

  testWidgets('非法字段指出位置，取消文件选择保留粘贴内容，放弃预览不写入', (tester) async {
    await open(tester);
    await openImportPaste(tester);
    await tester.enterText(
      find.byKey(const Key('goal-import-input')),
      outline.replaceFirst('"title":"数据"', '"title":" "'),
    );
    await tap(tester, 'goal-import-preview');
    // 空标题在第 3 个节点（前序：界面、导航、数据）被拒绝，并指出具体位置。
    expect(find.textContaining('第 3 个节点'), findsOneWidget);
    expect(await goals.reader.findGoals(), isEmpty);
    await tap(tester, 'goal-import-file'); // 系统选择取消，不清空草稿。
    expect(find.textContaining('"interface"'), findsWidgets);
    await tester.enterText(find.byKey(const Key('goal-import-input')), outline);
    await tap(tester, 'goal-import-preview');
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('离开目标导入？'), findsOneWidget);
    await tester.tap(find.text('继续查看'));
    await tester.pumpAndSettle();
    await tap(tester, 'goal-import-confirm');
    expect((await goals.reader.findGoals()).single.title, '完成自己的项目');
  });

  testWidgets('从文件读取后走同一预览与确认流程', (tester) async {
    picker.bytes = Uint8List.fromList(utf8.encode(outline));
    await open(tester);
    await tap(tester, 'goal-more-filters');
    await tap(tester, 'goal-import-menu');
    await tap(tester, 'goal-import-file');
    expect(find.textContaining('完整大纲 · 3 个节点'), findsOneWidget);
    expect(await goals.reader.findGoals(), isEmpty);
  });

  testWidgets('提交成功但回复丢失后确认同一请求，不产生第二棵树', (tester) async {
    await open(tester);
    await openImportPaste(tester);
    await tester.enterText(find.byKey(const Key('goal-import-input')), outline);
    await tap(tester, 'goal-import-preview');
    expect(await goals.reader.findGoals(), isEmpty);
    packages.loseReply = true;
    await tap(tester, 'goal-import-confirm');
    expect(await goals.reader.findGoals(), hasLength(1));
    expect(find.text('重试并确认原导入结果'), findsOneWidget);
    await tap(tester, 'goal-import-confirm');
    final saved = (await goals.reader.findGoals()).single;
    expect(await goals.reader.findNodes(saved.id), hasLength(3));
    expect(find.byKey(const Key('goal-import-confirm')), findsNothing);
  });

  testWidgets('已有目标从更多菜单打开导入，收起后仍能直接新建', (tester) async {
    await goals.create(goals.prepareCreation(title: '已有目标'));
    await open(tester);
    await openImportPaste(tester);
    expect(find.byKey(const Key('goal-import-input')), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goal-import-input')), findsNothing);
    await tap(tester, 'goal-create');
    expect(find.byKey(const Key('goal-title-input')), findsOneWidget);
    expect(await goals.reader.findGoals(), hasLength(1));
  });
}
