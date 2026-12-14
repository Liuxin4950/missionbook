import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Table, TableInfo;

import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

/// `proactive_inbox` 是本机队列，不进备份也不参与结构指纹。
const _inboxOmittedTables = <String>{proactiveInboxTableName};

/// 当前结构的指纹：版本、表列集合、索引与触发器名称；只用于同版本完整性校验。
Future<String> schemaFingerprint(AppDatabase db) => _schemaFingerprint(
  db,
  db.schemaVersion,
  const {},
  omittedTables: _inboxOmittedTables,
  omittedObjects: proactiveInboxObjectNames,
);

Future<String> _schemaFingerprint(
  AppDatabase db,
  int version,
  Map<String, Set<String>> omittedColumns, {
  Set<String> omittedTables = const {},
  Set<String> omittedObjects = const {},
}) async {
  final tables = [
    for (final table in db.allTables)
      if (!omittedTables.contains(table.actualTableName))
        '${table.actualTableName}(${_tableColumns(table, omittedColumns[table.actualTableName])})',
  ]..sort();
  final objects = await db
      .customSelect(
        "SELECT type,name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' AND type IN ('index','trigger') ORDER BY type,name",
      )
      .get();
  return sha256
      .convert(
        utf8.encode(
          jsonEncode({
            'version': version,
            'tables': tables,
            'objects': [
              for (final row in objects)
                if (!omittedObjects.contains(row.read<String>('name')))
                  '${row.read<String>('type')}:${row.read<String>('name')}',
            ],
          }),
        ),
      )
      .toString();
}

/// 保持表列文本格式（列表直接插入字符串），用于稳定复现结构指纹。
String _tableColumns(TableInfo<Table, dynamic> table, Set<String>? omitted) {
  final columns = [
    for (final column in table.$columns)
      if (!(omitted?.contains(column.$name) ?? false)) column.$name,
  ]..sort();
  return columns.toString();
}

/// 只用当前结构的表列与参数绑定写入行数据；触发器在写入期间停用，结束后重建。
Future<void> replaceAllRows(
  AppDatabase db,
  Map<String, List<Map<String, Object?>>> rows,
) => db.transaction(() async {
  final triggers = await db
      .customSelect("SELECT name,sql FROM sqlite_master WHERE type='trigger'")
      .get();
  await db.customStatement('PRAGMA defer_foreign_keys=ON');
  for (final trigger in triggers) {
    final name = trigger.read<String>('name').replaceAll('"', '""');
    await db.customStatement('DROP TRIGGER "$name"');
  }
  for (final table in db.allTables.toList().reversed) {
    await db.customStatement('DELETE FROM "${table.actualTableName}"');
  }
  for (final table in db.allTables) {
    // 本机队列由恢复器在所属事务内单独清空，备份行从不写回。
    if (table.actualTableName == proactiveInboxTableName) continue;
    final tableRows = rows[table.actualTableName];
    if (tableRows == null) continue;
    final columns = table.$columns.map((column) => column.$name).toList();
    final sql =
        'INSERT INTO "${table.actualTableName}" (${columns.map((name) => '"$name"').join(',')}) VALUES (${List.filled(columns.length, '?').join(',')})';
    for (final row in tableRows) {
      await db.customStatement(sql, [
        for (final column in columns) row[column],
      ]);
    }
  }
  for (final trigger in triggers) {
    await db.customStatement(trigger.read<String>('sql'));
  }
  if ((await db.customSelect('PRAGMA foreign_key_check').get()).isNotEmpty) {
    throw const FormatException('备份数据关联损坏，恢复已回滚');
  }
});
