import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/local/database_schema_helpers.dart';
import 'package:sqlite3/sqlite3.dart';

/// v20 库里没有 proactive_inbox；v21 迁移只增量建表与索引，并保留全部业务数据。
void main() {
  test('迁移 19→20→21 建出主动提示表与索引，任务数据保持原样', () async {
    final file = await _tempDatabase('missionbook-migration-v21-chain-');
    final created = AppDatabase(executor: NativeDatabase(file));
    await created
        .into(created.missions)
        .insert(
          MissionsCompanion.insert(
            id: 'kept',
            title: '升级后保留的任务',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await created.close();

    // 还原成 v19 结构：没有 content_hash 列，也没有主动提示队列。
    final raw = sqlite3.open(file.path);
    _dropInbox(raw);
    raw.execute('DROP INDEX IF EXISTS memory_items_tombstone');
    raw.execute('ALTER TABLE memory_items DROP COLUMN content_hash');
    raw.execute('PRAGMA user_version = 19');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    addTearDown(opened.close);
    expect((await opened.select(opened.missions).getSingle()).title, '升级后保留的任务');
    expect(await _userVersion(opened), 21);
    final memoryColumns = await opened
        .customSelect('PRAGMA table_info(memory_items)')
        .get();
    expect(
      memoryColumns.where((row) => row.read<String>('name') == 'content_hash'),
      hasLength(1),
    );
    await _expectInboxStructure(opened);
    // v19→v20 的既有迁移把 content_hash 追加在列尾；SQLite 语义不受顺序影响，
    // 因此这里只校验新表结构，完整内存列顺序由 v20 迁移基线测试覆盖。
  });

  test('迁移 20→21 建出主动提示表与索引，不重建既有表', () async {
    final file = await _tempDatabase('missionbook-migration-v21-');
    final created = AppDatabase(executor: NativeDatabase(file));
    await created
        .into(created.missions)
        .insert(
          MissionsCompanion.insert(
            id: 'kept-v20',
            title: 'v20 业务数据',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await created.close();

    final raw = sqlite3.open(file.path);
    _dropInbox(raw);
    raw.execute('PRAGMA user_version = 20');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    addTearDown(opened.close);
    expect((await opened.select(opened.missions).getSingle()).title, 'v20 业务数据');
    expect(await _userVersion(opened), 21);
    await _expectInboxStructure(opened);
    await opened.validateDatabaseSchema();
  });

  test('表已存在但版本仍为 20 时重开继续迁移，不报错也不重复建索引', () async {
    final file = await _tempDatabase('missionbook-migration-v21-reentry-');
    final created = AppDatabase(executor: NativeDatabase(file));
    await created.customStatement(
      'INSERT INTO proactive_inbox(id,kind,mission_id,goal_id,analysis_version,'
      'dedupe_key,status,question,quick_replies_json,draft_plan_json,error,'
      'attempts,available_at,created_at,updated_at,expires_at,consumed_at) '
      'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        'existing',
        'review',
        'mission-a',
        null,
        1,
        'mission-a:1',
        'pending',
        null,
        null,
        null,
        null,
        0,
        0,
        1,
        1,
        null,
        null,
      ],
    );
    await created.close();

    // 模拟“建表完成、user_version 尚未推进”的中断状态。
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 20');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    addTearDown(opened.close);
    expect(await _userVersion(opened), 21);
    await _expectInboxStructure(opened);
    expect(await opened.select(opened.proactiveInbox).get(), hasLength(1));
    await opened.validateDatabaseSchema();
  });

  test('升级后的主动提示结构与新装一致', () async {
    final upgradedFile = await _tempDatabase('missionbook-migration-v21-layout-');
    final created = AppDatabase(executor: NativeDatabase(upgradedFile));
    await created.close();
    final raw = sqlite3.open(upgradedFile.path);
    _dropInbox(raw);
    raw.execute('PRAGMA user_version = 20');
    raw.close();
    final upgraded = AppDatabase(executor: NativeDatabase(upgradedFile));
    addTearDown(upgraded.close);
    final upgradedColumns = await _inboxColumns(upgraded);
    final upgradedIndexes = await _inboxIndexes(upgraded);

    final freshFile = await _tempDatabase('missionbook-migration-v21-fresh-');
    final fresh = AppDatabase(executor: NativeDatabase(freshFile));
    addTearDown(fresh.close);
    expect(await _inboxColumns(fresh), upgradedColumns);
    expect(await _inboxIndexes(fresh), upgradedIndexes);
  });
}

Future<File> _tempDatabase(String prefix) async {
  final directory = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => directory.delete(recursive: true));
  return File('${directory.path}/mission_book.sqlite');
}

void _dropInbox(Database raw) {
  raw.execute('DROP TABLE IF EXISTS proactive_inbox');
  for (final name in proactiveInboxObjectNames) {
    raw.execute('DROP INDEX IF EXISTS $name');
  }
}

Future<int> _userVersion(AppDatabase database) async {
  final row = await database.customSelect('PRAGMA user_version').getSingle();
  return row.read<int>('user_version');
}

Future<void> _expectInboxStructure(AppDatabase database) async {
  final tables = await database
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        variables: [Variable.withString(proactiveInboxTableName)],
      )
      .get();
  expect(tables, hasLength(1));
  final indexes = await database
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type='index' AND tbl_name=?",
        variables: [Variable.withString(proactiveInboxTableName)],
      )
      .get();
  expect(
    indexes
        .where(
          (row) =>
              !row.read<String>('name').startsWith('sqlite_autoindex_'),
        )
        .map((row) => row.read<String>('name'))
        .toSet(),
    proactiveInboxObjectNames,
  );
  expect((await _inboxColumns(database)).map((row) => row['name']), [
    'id',
    'kind',
    'mission_id',
    'goal_id',
    'analysis_version',
    'dedupe_key',
    'status',
    'question',
    'quick_replies_json',
    'draft_plan_json',
    'error',
    'attempts',
    'available_at',
    'created_at',
    'updated_at',
    'expires_at',
    'consumed_at',
  ]);
}

/// 列清单只取名称与可空/默认信息，迁移与新装必须逐列一致。
Future<List<Map<String, Object?>>> _inboxColumns(AppDatabase database) async {
  final rows = await database
      .customSelect('PRAGMA table_info(proactive_inbox)')
      .get();
  return [
    for (final row in rows)
      {
        'name': row.read<String>('name'),
        'type': row.read<String>('type'),
        'notnull': row.read<int>('notnull'),
        'dflt_value': row.read<String?>('dflt_value'),
        'pk': row.read<int>('pk'),
      },
  ];
}

/// 索引 SQL 文本由共用常量生成，比较归一化后的定义即可确认无漂移。
Future<Map<String, String>> _inboxIndexes(AppDatabase database) async {
  final rows = await database
      .customSelect(
        "SELECT name, sql FROM sqlite_master WHERE type='index' AND tbl_name=? "
        'AND sql IS NOT NULL',
        variables: [Variable.withString(proactiveInboxTableName)],
      )
      .get();
  return {
    for (final row in rows)
      if (!row.read<String>('name').startsWith('sqlite_autoindex_'))
        row.read<String>('name'): row
            .read<String>('sql')
            .replaceAll(' (', '(')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim(),
  };
}