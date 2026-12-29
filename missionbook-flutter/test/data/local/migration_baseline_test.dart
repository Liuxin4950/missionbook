import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('v1 是全新 1.0 初始数据基座，重开同名库不执行迁移且数据保留', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-baseline-v1-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book_v1.sqlite');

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

  test('高于或不同于全新 1.0 基座的旧结构库拒绝写入或迁移，且不删除已有数据', () async {
    final directory = await Directory.systemTemp.createTemp(
      'missionbook-baseline-old-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/mission_book_v1.sqlite');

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

    // 直接驱动迁移策略：任何旧版或不匹配版本均明确拒绝，不删库不静默迁移。
    final opened = AppDatabase(executor: NativeDatabase(file));
    await expectLater(
      opened.migration.onUpgrade(opened.createMigrator(), 22, 1),
      throwsA(isA<StateError>()),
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

  test('缺少 v1 → v2 迁移时拒绝跨版本，不静默跳过', () async {
    final database = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(database.close);

    await expectLater(
      database.migration.onUpgrade(database.createMigrator(), 1, 2),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('不支持从 v1 升级到 v2'),
        ),
      ),
    );
  });
}
