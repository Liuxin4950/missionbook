import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/local/database_schema_helpers.dart';
import 'package:mission_book/data/repositories/drift_memory_repository.dart';

/// v20 起“忘记”是彻底清除：正文、版本、派生行和相关回执都不能再读到原文。
void main() {
  late AppDatabase db;
  late DateTime now;
  late DriftMemoryRepository repository;

  setUp(() {
    now = DateTime.utc(2030, 1, 1, 8);
    db = AppDatabase(executor: NativeDatabase.memory());
    repository = DriftMemoryRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  Map<String, Object?> entry(
    String id,
    String content, {
    String layer = 'semantic',
    String certainty = 'stated',
    String sourceKind = 'user',
    int importance = 50,
    List<String> sourceRefs = const [],
    List<String>? steps,
    String? trigger,
  }) => {
    'id': id,
    'content': content,
    'layer': layer,
    'certainty': certainty,
    'topic': '主题 $id',
    'importance': importance,
    'sourceKind': sourceKind,
    if (sourceRefs.isNotEmpty) 'sourceRefs': sourceRefs,
    'steps': ?steps,
    'trigger': ?trigger,
  };

  Future<MemoryItemRow> item(String id) => (db.select(
    db.memoryItems,
  )..where((table) => table.id.equals(id))).getSingle();

  Future<List<MemoryVersionRow>> versions(String id) => (db.select(
    db.memoryVersions,
  )..where((table) => table.itemId.equals(id))).get();

  test('忘记彻底清除正文、版本、派生行与仍含正文的记忆回执', () async {
    await repository.saveMemory(entry('semantic', '需要彻底清除的偏好  '));
    await repository.saveMemory({
      ...entry('semantic', '更正后的偏好'),
    }, userEdited: true);
    await repository.saveMemory(
      entry(
        'episodic',
        '一次难忘的复盘',
        layer: 'episodic',
        sourceRefs: ['conversation:s:1'],
      ),
    );
    await repository.saveMemory(
      entry(
        'procedural',
        '每周日晚整理',
        layer: 'procedural',
        steps: ['收集记录', '写复盘'],
        trigger: '周日晚',
      ),
    );
    await repository.saveMemory(entry('live', '保留的事实'));
    await repository.saveMemory(
      entry('receipted', '带保存回执的偏好'),
      operationId: 'save-op',
    );
    final selection = await repository.selectMemory(
      sessionId: 'session',
      selectionId: 'selection',
    );
    expect((selection['items'] as List), isNotEmpty);
    expect(
      (await db.select(db.operationReceipts).get()).map((row) => row.kind),
      containsAll(['memory_save', 'memory_selection']),
    );

    await repository.forgetMemory('semantic');
    await repository.forgetMemory('episodic');
    await repository.forgetMemory('procedural');
    await repository.forgetMemory('receipted');

    final tombstone = await item('semantic');
    expect(tombstone.forgotten, true);
    expect(tombstone.userEdited, true);
    expect(tombstone.content, isEmpty);
    expect(tombstone.contentHash, memoryContentHash('更正后的偏好'));
    expect(await versions('semantic'), isEmpty);
    expect(await versions('episodic'), isEmpty);
    expect(await versions('procedural'), isEmpty);
    expect((await item('episodic')).content, isEmpty);
    expect((await item('procedural')).content, isEmpty);
    expect(await db.select(db.memoryEpisodes).get(), isEmpty);
    expect(await db.select(db.memoryProcedures).get(), isEmpty);
    final receipts = await db.select(db.operationReceipts).get();
    expect(
      receipts.singleWhere((row) => row.kind == 'memory_save').resultJson,
      jsonEncode(forgottenSaveReceipt('receipted')),
    );
    final selectionItems =
        (jsonDecode(
                  receipts
                      .singleWhere((row) => row.kind == 'memory_selection')
                      .resultJson,
                )
                as Map)['items']
            as List;
    expect(selectionItems.map((item) => (item as Map)['id']), ['live']);
    expect(
      receipts.map((row) => row.resultJson).join(),
      isNot(contains('带保存回执的偏好')),
    );
    // 未清除的条目保持原样，仍可正常读取。
    expect((await item('live')).content, '保留的事实');
    expect(await versions('live'), hasLength(1));
    expect(
      ((await repository.queryMemory())['items'] as List).map(
        (row) => (row as Map)['id'],
      ),
      ['live'],
    );
    expect(
      ((await repository.reflectionInput())['items'] as List).map(
        (row) => (row as Map)['id'],
      ),
      ['live'],
    );
  });

  test('重复忘记不覆盖原墓碑，同内容（含空白差异）仍被拦截', () async {
    await repository.saveMemory(entry('tomb', '  需要记住  '));
    await repository.forgetMemory('tomb');
    final first = await item('tomb');
    await repository.forgetMemory('tomb');
    final second = await item('tomb');
    expect(second.contentHash, first.contentHash);
    expect(second.contentHash, memoryContentHash('需要记住'));
    expect(second.content, isEmpty);

    final blocked = await repository.saveMemory(entry('again', '需要记住'));
    expect(blocked['status'], 'blocked');
    expect(blocked['id'], 'tomb');
    expect(blocked['reason'], 'protected_memory');
    final created = await repository.saveMemory(entry('other', '不同内容'));
    expect(created['status'], 'created');
  });

  test('已更正条目被忘记后记忆事实版本仍会变化', () async {
    final initial = await repository.contextRevision();
    await repository.saveMemory(entry('revise', '最初正文'));
    expect(await repository.contextRevision(), initial);
    await repository.saveMemory({
      ...entry('revise', '更正后的正文'),
    }, userEdited: true);
    final edited = await repository.contextRevision();
    expect(edited, isNot(initial));
    // 版本行被删除会减少更新计数，遗忘计数必须独立变化，避免回到旧版本串。
    await repository.forgetMemory('revise');
    expect(await repository.contextRevision(), isNot(edited));
  });

  test('自动衰减同样清除正文与版本，并留下可拦截的墓碑', () async {
    await repository.saveMemory(
      entry(
        'decay',
        '低重要度推断',
        certainty: 'inferred',
        sourceKind: 'reflection',
        importance: 10,
      ),
      operationId: 'decay-save',
    );
    await db.customStatement(
      'UPDATE memory_items SET updated_at=? WHERE id=?',
      [now.subtract(const Duration(days: 100)).millisecondsSinceEpoch, 'decay'],
    );
    final result = await repository.applyReflection([
      {'action': 'decay_item', 'id': 'decay'},
    ]);
    expect(result['applied'], hasLength(1));
    final tombstone = await item('decay');
    expect(tombstone.forgotten, true);
    expect(tombstone.content, isEmpty);
    expect(tombstone.contentHash, memoryContentHash('低重要度推断'));
    expect(await versions('decay'), isEmpty);
    expect(
      (await db.select(db.operationReceipts).get()).single.resultJson,
      jsonEncode(forgottenSaveReceipt('decay')),
    );
    final blocked = await repository.saveMemory(entry('rewrite', '低重要度推断'));
    expect(blocked['reason'], 'protected_memory');
  });

  test('清除后的回执脱敏保留，记忆工具不能再读到正文', () async {
    await repository.saveMemory(
      entry('pinned', '会被引用的正文'),
      operationId: 'save-pinned',
    );
    final selection = await repository.selectMemory(
      sessionId: 'session',
      selectionId: 'selection',
    );
    final itemId =
        ((selection['items'] as List).single as Map)['itemId'] as String;
    expect(
      await repository.selectionItemVersion(
        sessionId: 'session',
        selectionId: 'selection',
        itemId: itemId,
      ),
      isNotNull,
    );
    await repository.forgetMemory('pinned');
    expect(
      await repository.selectionItemVersion(
        sessionId: 'session',
        selectionId: 'selection',
        itemId: itemId,
      ),
      isNull,
    );
    // 回执脱敏保留：选择清单移除条目，保存回执固定 blocked，正文不再出现。
    final receipts = await db.select(db.operationReceipts).get();
    expect(
      (jsonDecode(
            receipts
                .singleWhere((row) => row.kind == 'memory_selection')
                .resultJson,
          )
          as Map)['items'],
      isEmpty,
    );
    expect(
      receipts.singleWhere((row) => row.kind == 'memory_save').resultJson,
      jsonEncode(forgottenSaveReceipt('pinned')),
    );
    expect(
      receipts.map((row) => row.resultJson).join(),
      isNot(contains('会被引用的正文')),
    );
  });

  test('同一 operationId 在清除后重放返回一致的 blocked 回执且不重新写入', () async {
    final saved = await repository.saveMemory(
      entry('replay', '会被清除的正文'),
      operationId: 'op-replay',
    );
    expect(saved['status'], 'created');
    await repository.forgetMemory('replay');
    final replay = await repository.saveMemory(
      entry('replay', '会被清除的正文'),
      operationId: 'op-replay',
    );
    expect(replay, {
      'status': 'blocked',
      'reason': 'forgotten_memory',
      'id': 'replay',
    });
    final tombstone = await item('replay');
    expect(tombstone.forgotten, true);
    expect(tombstone.content, isEmpty);
    expect(await versions('replay'), isEmpty);
    expect(await db.select(db.memoryItems).get(), hasLength(1));
    expect(
      (await db.select(db.operationReceipts).get()).single.resultJson,
      jsonEncode(forgottenSaveReceipt('replay')),
    );
  });
}
