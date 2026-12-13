import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/local/database_schema_helpers.dart';
import 'package:mission_book/data/repositories/drift_memory_repository.dart';
import 'package:sqlite3/sqlite3.dart';

/// v19 的 forgotten 行是软删除；v20 迁移必须清空正文、补哈希并删除版本与派生行。
void main() {
  test('迁移 19→20 把 forgotten 行改成墓碑，活动记忆与其余版本保持原样', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-migration-v20-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book.sqlite');
    const forgottenContent = '旧版本中仍保留的忘记正文\n 需要清除  ';
    const liveContent = '仍然有效的记忆';

    final created = AppDatabase(executor: NativeDatabase(file));
    await created.customStatement(
      'INSERT INTO memory_items(id,layer,topic_id,content,certainty,importance,'
      'created_at,updated_at,expires_at,forgotten,user_edited,source_kind,'
      'source_ref,goal_id) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        'forgotten',
        'semantic',
        null,
        forgottenContent,
        'stated',
        50,
        1,
        1,
        null,
        1,
        1,
        'user',
        null,
        null,
      ],
    );
    await created.customStatement(
      'INSERT INTO memory_items(id,layer,topic_id,content,certainty,importance,'
      'created_at,updated_at,expires_at,forgotten,user_edited,source_kind,'
      'source_ref,goal_id) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        'live',
        'semantic',
        null,
        liveContent,
        'stated',
        50,
        1,
        1,
        null,
        0,
        0,
        'assistant',
        null,
        null,
      ],
    );
    for (final (id, itemId, kind) in [
      ('version-add', 'forgotten', 'add'),
      ('version-forget', 'forgotten', 'forget'),
      ('version-live', 'live', 'add'),
    ]) {
      await created.customStatement(
        'INSERT INTO memory_versions(id,item_id,change_kind,before_json,'
        'after_json,reason,operation_id,actor,created_at) VALUES (?,?,?,?,?,?,?,?,?)',
        [
          id,
          itemId,
          kind,
          null,
          '{"content":"$forgottenContent"}',
          'migration-test',
          null,
          'user',
          1,
        ],
      );
    }
    await created.customStatement(
      'INSERT INTO memory_episodes(item_id,source_refs_json) VALUES (?,?)',
      ['forgotten', '["conversation:s:1"]'],
    );
    await created.customStatement(
      'INSERT INTO memory_procedures(item_id,steps_json,trigger_context,'
      'source_refs_json) VALUES (?,?,?,?)',
      ['forgotten', '["步骤正文"]', '触发正文', '[]'],
    );
    for (final (id, kind, entityId, resultJson) in [
      (
        'selection-receipt',
        'memory_selection',
        'session',
        jsonEncode({
          'items': [
            {'itemId': '1', 'id': 'forgotten', 'content': forgottenContent},
          ],
        }),
      ),
      (
        'save-receipt',
        'memory_save',
        'forgotten',
        jsonEncode({'previousContent': forgottenContent}),
      ),
      (
        'live-receipt',
        'memory_save',
        'live',
        jsonEncode({'previousContent': liveContent}),
      ),
    ]) {
      await created.customStatement(
        'INSERT INTO operation_receipts(id,kind,fingerprint,entity_id,'
        'result_json,created_at) VALUES (?,?,?,?,?,?)',
        [id, kind, 'fingerprint', entityId, resultJson, 1],
      );
    }
    await created.close();

    // 还原成 v19 结构：没有 content_hash 列。
    final raw = sqlite3.open(file.path);
    raw.execute('DROP INDEX IF EXISTS memory_items_tombstone');
    raw.execute('ALTER TABLE memory_items DROP COLUMN content_hash');
    raw.execute('PRAGMA user_version = 19');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    final repository = DriftMemoryRepository(opened);
    addTearDown(() async {
      await opened.close();
    });
    final columns = await opened
        .customSelect('PRAGMA table_info(memory_items)')
        .get();
    expect(
      columns.where((row) => row.read<String>('name') == 'content_hash'),
      hasLength(1),
    );
    expect(
      (await opened.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      opened.schemaVersion,
    );
    final forgotten =
        (await opened
                .customSelect("SELECT * FROM memory_items WHERE id='forgotten'")
                .getSingle())
            .data;
    expect(forgotten['forgotten'], 1);
    expect(forgotten['content'], isEmpty);
    expect(
      forgotten['content_hash'],
      memoryContentHash(forgottenContent),
      reason: '迁移必须使用与仓储相同的归一化哈希',
    );
    expect(
      (await opened
              .customSelect("SELECT content FROM memory_items WHERE id='live'")
              .getSingle())
          .read<String>('content'),
      liveContent,
    );
    expect(
      await opened
          .customSelect(
            "SELECT id FROM memory_versions WHERE item_id='forgotten'",
          )
          .get(),
      isEmpty,
    );
    expect(
      (await opened
          .customSelect(
            "SELECT item_id FROM memory_versions WHERE item_id='live'",
          )
          .get()),
      hasLength(1),
    );
    expect(await opened.select(opened.memoryEpisodes).get(), isEmpty);
    expect(await opened.select(opened.memoryProcedures).get(), isEmpty);
    // 迁移把含已忘记正文的旧回执脱敏保留，不删除回执本身。
    final receipts = {
      for (final row in await opened.select(opened.operationReceipts).get())
        row.id: row,
    };
    expect(
      receipts.keys,
      containsAll(['selection-receipt', 'save-receipt', 'live-receipt']),
    );
    expect(
      receipts['save-receipt']!.resultJson,
      jsonEncode(forgottenSaveReceipt('forgotten')),
    );
    expect(
      (jsonDecode(receipts['selection-receipt']!.resultJson) as Map)['items'],
      isEmpty,
    );
    expect(receipts['live-receipt']!.resultJson, contains(liveContent));
    expect(
      receipts.values.map((row) => row.resultJson).join(),
      isNot(contains('旧版本中仍保留的忘记正文')),
    );
    expect(
      await opened
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='memory_items_tombstone'",
          )
          .get(),
      hasLength(1),
    );

    // 迁移写入的哈希继续承担墓碑职责：同内容（含空白差异）不能重新写入。
    final blocked = await repository.saveMemory({
      'id': 're-add',
      'content': '旧版本中仍保留的忘记正文 需要清除',
      'layer': 'semantic',
      'certainty': 'stated',
      'topic': '同一内容',
      'sourceKind': 'assistant',
    });
    expect(blocked['status'], 'blocked');
    expect(blocked['id'], 'forgotten');
    expect(blocked['reason'], 'protected_memory');
  });

  test('列已存在或部分清除后重开继续迁移，不覆盖已有哈希', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-migration-v20-reentry-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book.sqlite');
    const pendingContent = '尚未清除的正文';
    const clearedContent = '已经清除的正文';

    final created = AppDatabase(executor: NativeDatabase(file));
    await created.customStatement(
      'INSERT INTO memory_items(id,layer,topic_id,content,certainty,importance,'
      'created_at,updated_at,expires_at,forgotten,user_edited,source_kind,'
      'source_ref,goal_id,content_hash) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        'pending',
        'semantic',
        null,
        pendingContent,
        'stated',
        50,
        1,
        1,
        null,
        1,
        1,
        'user',
        null,
        null,
        null,
      ],
    );
    // 模拟旧版本升级中断：行已清空并写哈希，但版本与回执尚未处理。
    await created.customStatement(
      'INSERT INTO memory_items(id,layer,topic_id,content,certainty,importance,'
      'created_at,updated_at,expires_at,forgotten,user_edited,source_kind,'
      'source_ref,goal_id,content_hash) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        'cleared',
        'semantic',
        null,
        '',
        'stated',
        50,
        1,
        1,
        null,
        1,
        1,
        'user',
        null,
        null,
        memoryContentHash(clearedContent),
      ],
    );
    for (final id in ['pending', 'cleared']) {
      await created.customStatement(
        'INSERT INTO memory_versions(id,item_id,change_kind,before_json,'
        'after_json,reason,operation_id,actor,created_at) VALUES (?,?,?,?,?,?,?,?,?)',
        [
          'v-$id',
          id,
          'forget',
          null,
          jsonEncode({'content': pendingContent}),
          'old',
          null,
          'user',
          1,
        ],
      );
    }
    await created.customStatement(
      'INSERT INTO operation_receipts(id,kind,fingerprint,entity_id,'
      'result_json,created_at) VALUES (?,?,?,?,?,?)',
      [
        'save-pending',
        'memory_save',
        'fp',
        'pending',
        jsonEncode({'previousContent': pendingContent}),
        1,
      ],
    );
    await created.customStatement(
      'INSERT INTO operation_receipts(id,kind,fingerprint,entity_id,'
      'result_json,created_at) VALUES (?,?,?,?,?,?)',
      [
        'selection',
        'memory_selection',
        'fp',
        'session',
        jsonEncode({
          'selectionId': 'selection',
          'items': [
            {'itemId': '1', 'id': 'pending', 'content': pendingContent},
            {'itemId': '2', 'id': 'keep', 'content': '保留的正文'},
          ],
        }),
        1,
      ],
    );
    await created.close();

    // 列与索引已在，但 user_version 仍为 19：重开不能因重复加列失败。
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 19');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    addTearDown(opened.close);
    expect(
      (await opened.customSelect('PRAGMA user_version').getSingle()).read<int>(
        'user_version',
      ),
      opened.schemaVersion,
    );
    final pending =
        (await opened
                .customSelect(
                  "SELECT content,content_hash FROM memory_items WHERE id='pending'",
                )
                .getSingle())
            .data;
    expect(pending['content'], isEmpty);
    expect(pending['content_hash'], memoryContentHash(pendingContent));
    final cleared =
        (await opened
                .customSelect(
                  "SELECT content,content_hash FROM memory_items WHERE id='cleared'",
                )
                .getSingle())
            .data;
    expect(cleared['content'], isEmpty);
    expect(
      cleared['content_hash'],
      memoryContentHash(clearedContent),
      reason: '已有哈希不能被覆盖',
    );
    expect(await opened.select(opened.memoryVersions).get(), isEmpty);
    final receipts = await opened.select(opened.operationReceipts).get();
    expect(
      receipts.singleWhere((row) => row.id == 'save-pending').resultJson,
      jsonEncode(forgottenSaveReceipt('pending')),
    );
    final selection =
        jsonDecode(
              receipts.singleWhere((row) => row.id == 'selection').resultJson,
            )
            as Map;
    expect((selection['items'] as List).map((item) => (item as Map)['id']), [
      'keep',
    ]);
    expect(
      await opened
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name='memory_items_tombstone'",
          )
          .get(),
      hasLength(1),
    );
  });
}
