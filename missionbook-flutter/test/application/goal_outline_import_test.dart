import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/goals/goal_package_import_service.dart';
import 'package:mission_book/data/goal_import/goal_import_database.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_package_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';

const valid = '''{
  "schema":"mission-book.goal-outline","version":1,
  "goal":{"title":" 学 Flutter ","why":"自己完成项目"},
  "nodes":[{"key":"ui","title":"界面","children":[
    {"key":"routes","title":"导航","description":"理解路由"}
  ]},{"key":"data","title":"数据"}]
}''';

/// 断言导入错误码与出错路径，避免只看到“失败了”而不知道拒绝在哪一层。
Matcher importError(String code, {String? pathContains}) =>
    isA<GoalImportException>()
        .having((error) => error.code, 'code', code)
        .having(
          (error) => error.path,
          'path',
          pathContains == null ? anything : contains(pathContains),
        );

void main() {
  late AppDatabase db;
  late GoalImportDatabase stage;
  late GoalPackageImportService service;
  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    stage = GoalImportDatabase(executor: NativeDatabase.memory());
    service = GoalPackageImportService(
      stage: stage,
      repository: DriftGoalPackageRepository(
        db,
        clock: () => DateTime.utc(2026, 10, 27, 4),
      ),
    );
  });
  tearDown(() async {
    await stage.close();
    await db.close();
  });

  test('严格解析、路径错误与大小/层数/数量边界', () async {
    final preview = await service.prepare(GoalImportSource.text(valid));
    expect(preview.title, '学 Flutter');
    expect(preview.isOutline, isTrue);
    expect(preview.nodeCount, 3);
    expect(preview.missionCount, 0);
    expect(await db.select(db.goals).get(), isEmpty);
    final nodes = await service.page(preview, 'NODE', 0);
    // 暂存按前序遍历保留孩子归属与同级顺序，整棵树没有被拍平。
    expect(nodes.map((entry) => entry.orderIndex), [0, 0, 1]);
    expect(nodes[1].parentIndex, nodes[0].sourceIndex);
    expect(nodes[1].raw['description'], '理解路由');
    expect(nodes.last.key, 'data');
    await service.discard(preview.jobId);

    final invalid = <(String, Matcher)>[
      (
        valid.replaceFirst('"version":1', '"version":"1"'),
        importError('UNSUPPORTED_VERSION', pathContains: '/version'),
      ),
      (
        valid.replaceFirst('"key":"data"', '"key":"ui"'),
        importError('DUPLICATE_KEY'),
      ),
      (
        valid.replaceFirst('"title":"数据"', '"status":"ACTIVE","title":"数据"'),
        importError('UNKNOWN_FIELD', pathContains: '/nodes/1/status'),
      ),
      (
        valid.replaceFirst('"why":"自己完成项目"', '"why":null'),
        importError('INVALID_TEXT', pathContains: '/goal/why'),
      ),
      (
        // 节点按解析器进入对象时的前序编号：界面=0、导航=1、数据=2；
        // 后置校验沿用该编号，所以数据节点的位置是 /nodes/2，而不是 JSON 数组下标 1。
        valid.replaceFirst('"title":"数据"', '"title":3'),
        importError('INVALID_TEXT', pathContains: '/nodes/2/title'),
      ),
      (
        jsonEncode({
          'schema': 'mission-book.goal-outline',
          'version': 1,
          'goal': {'title': '目标'},
          'nodes': [
            for (var i = 0; i < GoalImportLimits.nodes + 1; i++)
              {'key': '$i', 'title': '节点'},
          ],
        }),
        importError(
          'LIMIT_NODE_TREE',
          pathContains: '/nodes/${GoalImportLimits.nodes}',
        ),
      ),
    ];
    for (final (text, matcher) in invalid) {
      await expectLater(
        service.prepare(GoalImportSource.text(text)),
        throwsA(matcher),
      );
      // 失败后暂存作业被丢弃，不会残留半份导入等待误提交。
      expect(await stage.pending(), isNull);
      expect(await db.select(db.goals).get(), isEmpty);
    }

    Object deep(int depth) => depth == 0
        ? {'key': 'leaf', 'title': '末级'}
        : {
            'key': '$depth',
            'title': '层级',
            'children': [deep(depth - 1)],
          };
    await expectLater(
      service.prepare(
        GoalImportSource.text(
          jsonEncode({
            'schema': 'mission-book.goal-outline',
            'version': 1,
            'goal': {'title': '目标'},
            'nodes': [deep(GoalImportLimits.depth)],
          }),
        ),
      ),
      throwsA(importError('LIMIT_NODE_TREE', pathContains: '/children/')),
    );
    expect(await stage.pending(), isNull);
    // 粘贴来源仍受 2 MiB 上限约束，超限在读取前就拒绝。
    expect(
      () => GoalImportSource.text(' ' * (GoalImportLimits.pasteBytes + 1)),
      throwsA(importError('LIMIT_BYTES', pathContains: '/')),
    );
    // 前面的失败不能把服务卡在 busy，合法文件仍可继续预览。
    expect((await service.prepare(GoalImportSource.text(valid))).nodeCount, 3);
  });

  test('导入一次提交全部目标节点，写中失败回滚，同一预览可安全重试', () async {
    final preview = await service.prepare(GoalImportSource.text(valid));
    expect(await db.select(db.goals).get(), isEmpty);
    final nodes = await service.page(preview, 'NODE', 0);
    expect(nodes.map((entry) => entry.id).toSet(), hasLength(3));
    expect(nodes.map((entry) => entry.orderIndex), [0, 0, 1]);
    await db.customStatement(
      "CREATE TRIGGER fail_import BEFORE INSERT ON goal_nodes WHEN NEW.title = '导航' BEGIN SELECT RAISE(ABORT, '模拟导入中断'); END",
    );
    await expectLater(
      service.commit(preview, const GoalImportOptions()),
      throwsException,
    );
    expect(await db.select(db.goals).get(), isEmpty);
    expect(await db.select(db.goalNodes).get(), isEmpty);
    // 失败的提交不伪造回执，同一预览仍可在暂存库中恢复重试。
    expect(
      (await service.recover())!.preview!.payloadHash,
      preview.payloadHash,
    );
    await db.customStatement('DROP TRIGGER fail_import');
    final result = await service.commit(preview, const GoalImportOptions());
    // 重复提交同一预览只确认原回执，不重复创建目标与节点。
    final repeated = await service.commit(preview, const GoalImportOptions());
    final saved = (await db.select(db.goals).get()).single;
    expect(saved.id, preview.goalId);
    expect(result.alreadyImported, isFalse);
    expect(repeated.alreadyImported, isTrue);
    expect(repeated.goalId, result.goalId);
    final rows = await db.select(db.goalNodes).get();
    expect(rows, hasLength(3));
    final byId = {for (final row in rows) row.id: row};
    expect(byId[nodes[1].id]!.parentNodeId, nodes[0].id);
    expect((await db.customSelect('PRAGMA foreign_key_check').get()), isEmpty);
  });
}
