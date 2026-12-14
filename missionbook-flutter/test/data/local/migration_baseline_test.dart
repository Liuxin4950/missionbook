import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('v21 是 1.0 初始数据基座，重开同名库不执行迁移且数据保留', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-baseline-v21-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book.sqlite');

    final original = AppDatabase(executor: NativeDatabase(file));
    await original
        .into(original.missions)
        .insert(
          MissionsCompanion.insert(
            id: 'kept',
            title: '重开后保留的任务',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await original.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    try {
      expect(
        (await opened.select(opened.missions).getSingle()).title,
        '重开后保留的任务',
      );
      expect(
        (await opened.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        opened.schemaVersion,
      );
    } finally {
      await opened.close();
    }
  });

  test('低于 1.0 基座的数据库拒绝升级，且不删除已有数据', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-baseline-old-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book.sqlite');

    final original = AppDatabase(executor: NativeDatabase(file));
    await original
        .into(original.missions)
        .insert(
          MissionsCompanion.insert(
            id: 'kept',
            title: '需要保留的任务',
            createdAt: 1,
            updatedAt: 1,
          ),
        );
    await original.close();

    // 模拟旧开发结构：版本号低于 v21，但业务表里已有数据。
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 19');
    raw.close();

    final opened = AppDatabase(executor: NativeDatabase(file));
    await expectLater(
      opened.select(opened.missions).get(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('1.0 初始数据基座'),
        ),
      ),
    );
    await opened.close();

    // 升级被拒绝时原文件必须保持可读，不能被删表重建。
    final check = sqlite3.open(file.path);
    try {
      expect(
        check.select('SELECT title FROM missions WHERE id = ?', [
          'kept',
        ]).single['title'],
        '需要保留的任务',
      );
    } finally {
      check.close();
    }
  });

  test('缺少 v21 → v22 迁移时拒绝跨版本，不静默跳过', () async {
    final database = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(database.close);

    // 直接驱动迁移策略：未来 schemaVersion 升到 22 时，v21 库必须显式迁移。
    await expectLater(
      database.migration.onUpgrade(database.createMigrator(), 21, 22),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('缺少 v21 → v22 的数据库迁移'),
        ),
      ),
    );
  });
}
