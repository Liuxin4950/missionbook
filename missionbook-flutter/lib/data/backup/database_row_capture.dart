import '../local/app_database.dart';
import 'backup_schema.dart';

/// 在调用方事务内读取指定表的全部行并计算当前结构指纹。
/// 备份导出与云端快照共用同一行采集路径，保证两者行格式一致。
class CapturedDatabaseRows {
  const CapturedDatabaseRows({
    required this.tables,
    required this.fingerprint,
    required this.capturedAt,
  });

  final Map<String, List<Map<String, Object?>>> tables;
  final String fingerprint;
  final DateTime capturedAt;
}

Future<CapturedDatabaseRows> captureDatabaseRows(
  AppDatabase database, {
  required Set<String> tables,
  bool Function(String table, Map<String, Object?> row)? filter,
}) async {
  final captured = <String, List<Map<String, Object?>>>{};
  for (final table in database.allTables) {
    final name = table.actualTableName;
    if (!tables.contains(name)) continue;
    final rows = await database.customSelect('SELECT * FROM "$name"').get();
    final kept = <Map<String, Object?>>[];
    for (final row in rows) {
      final data = Map<String, Object?>.of(row.data);
      if (filter == null || filter(name, data)) kept.add(data);
    }
    captured[name] = kept;
  }
  return CapturedDatabaseRows(
    tables: captured,
    fingerprint: await schemaFingerprint(database),
    capturedAt: DateTime.now().toUtc(),
  );
}
