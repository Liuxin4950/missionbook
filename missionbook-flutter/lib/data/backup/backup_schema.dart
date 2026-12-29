import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

/// 只识别日志顶层的独立附件。跳过不含键名的内嵌图文，兼容转义的 JSON 键。
({String key, Map<String, Object?> data})? sessionFileReference(
  Map<String, Object?> row,
) {
  final raw = row['data'] as String;
  if (!raw.contains('"attachment_storage_key"') && !raw.contains(r'\u')) {
    return null;
  }
  final data = jsonDecode(raw);
  if (data is! Map<String, Object?>) return null;
  final key = data['attachment_storage_key'];
  return key is String && key.isNotEmpty ? (key: key, data: data) : null;
}

/// 当前版本只计算一份指纹，排除不参加备份的本机待办队列。
Future<String> schemaFingerprint(AppDatabase db) async {
  final tables = [
    for (final table in db.allTables)
      if (table.actualTableName != proactiveInboxTableName)
        '${table.actualTableName}(${table.$columns.map((c) => c.$name).toList()..sort()})',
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
            'version': db.schemaVersion,
            'tables': tables,
            'objects': [
              for (final row in objects)
                if (!proactiveInboxObjectNames.contains(
                  row.read<String>('name'),
                ))
                  '${row.read<String>('type')}:${row.read<String>('name')}',
            ],
          }),
        ),
      )
      .toString();
}

/// 笔记与独立技能独立归属 `BackupSection.memory`，与业务/角色设置严格隔离。
const backupMemoryTableNames = <String>{
  'assistant_notes',
  'assistant_skills',
  'assistant_skill_applications',
};

bool isBackupMemorySettingKey(Object? key) =>
    key is String &&
    (key.startsWith('assistant.learning.') ||
        key.startsWith('assistant.memory.'));

/// 隔离校验库和正式库使用同样的表顺序、参数绑定及外键检查。
/// 调用方在事务内提供已选分区。正式库须保留未选设置，隔离库直接写入所有行。
Future<void> replaceBackupRows(
  AppDatabase db,
  Map<String, List<Map<String, Object?>>> rows, {
  bool business = true,
  bool memory = true,
  bool assistant = true,
}) async {
  final triggers = await db
      .customSelect("SELECT name,sql FROM sqlite_master WHERE type='trigger'")
      .get();
  await db.customStatement('PRAGMA defer_foreign_keys=ON');
  for (final trigger in triggers) {
    final name = trigger.read<String>('name').replaceAll('"', '""');
    await db.customStatement('DROP TRIGGER "$name"');
  }
  for (final table in db.allTables.toList().reversed) {
    final name = table.actualTableName;
    if (name == proactiveInboxTableName) {
      await db.customStatement('DELETE FROM "$name"');
    } else if (!rows.containsKey(name)) {
      continue;
    } else if (name == 'app_settings') {
      if (business) {
        await db.customStatement(
          "DELETE FROM app_settings WHERE key NOT GLOB 'assistant.sessionFolder.*' "
          "AND key NOT GLOB 'assistant_*' "
          "AND key NOT GLOB 'assistant.learning.*' "
          "AND key NOT GLOB 'assistant.memory.*'",
        );
      }
      if (memory) {
        await db.customStatement(
          "DELETE FROM app_settings WHERE key GLOB 'assistant.learning.*' "
          "OR key GLOB 'assistant.memory.*'",
        );
      }
      if (assistant) {
        await db.customStatement(
          "DELETE FROM app_settings WHERE key GLOB 'assistant.sessionFolder.*'",
        );
      }
    } else {
      await db.customStatement('DELETE FROM "$name"');
    }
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
}
