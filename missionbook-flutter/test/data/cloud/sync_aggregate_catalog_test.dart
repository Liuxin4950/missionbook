import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/data/local/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppDatabase 每张表都登记在同步聚合或明确不同步名单中', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final actual = {
      for (final table in db.allTables) table.actualTableName: table,
    };
    final synced = syncAggregateCatalog.tables.keys.toSet();
    final excluded = syncAggregateCatalog.excludedTables;
    expect(
      synced.intersection(excluded),
      isEmpty,
      reason: '同一张表不能既参与同步又列入不同步名单',
    );
    expect(
      {...synced, ...excluded},
      equals(actual.keys.toSet()),
      reason: '新增表必须在 SyncAggregateCatalog 登记同步聚合或明确不同步',
    );
    expect(syncExcludedTableReasons.keys.toSet(), equals(excluded));
    for (final spec in syncAggregateCatalog.tables.values) {
      final table = actual[spec.table];
      expect(table, isNotNull, reason: '目录登记了不存在的表 ${spec.table}');
      final columns = {
        for (final column in table!.$columns) column.$name,
      };
      for (final column in spec.primaryKey) {
        expect(
          columns,
          contains(column),
          reason: '${spec.table} 主键列 $column 不存在',
        );
      }
      for (final column in spec.groupColumns) {
        expect(
          columns,
          contains(column),
          reason: '${spec.table} 聚合归属列 $column 不存在',
        );
      }
      expect(spec.primaryKey, isNotEmpty);
      expect(spec.groupColumns, isNotEmpty);
    }
  });
}
