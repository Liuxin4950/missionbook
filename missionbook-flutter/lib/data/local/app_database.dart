import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'sqlite_errors.dart';
import 'package:path_provider/path_provider.dart';

import 'tables/mission_tables.dart';
import 'tables/goal_tables.dart';
import 'tables/assistant_tables.dart';
import 'tables/record_analysis_tables.dart';
import 'tables/memory_tables.dart';
import 'memory_tombstone.dart';
import 'analysis_triggers.dart';
import 'proactive_inbox_schema.dart';

part 'app_database.g.dart';

/// 按平台连接原生 SQLite 或浏览器存储，表结构与事务规则共用。
// 目标、节点与任务共用同一连接，关联校验和任务保存可以放在同一事务。
@DriftDatabase(
  include: {'mission_ownership_guards.drift'},
  tables: [
    Missions,
    MissionScheduleRevisions,
    ExecutionPlans,
    ExecutionEvents,
    FailureRecords,
    EvidenceRecords,
    Goals,
    GoalNodes,
    ImportReceipts,
    AssistantSessions,
    AssistantSessionRecords,
    OperationReceipts,
    Records,
    UserExecutionReports,
    AnalysisJobs,
    AnalysisVersions,
    MemoryItems,
    MemoryTopics,
    MemoryTopicAliases,
    MemoryVersions,
    MemoryEpisodes,
    MemoryProcedures,
    MemoryUsage,
    AppSettings,
    SearchUsage,
    ProactiveInbox,
  ],
)
class AppDatabase extends _$AppDatabase {
  // 正常按平台选择存储；测试时可传入独立连接，不访问用户数据库。
  AppDatabase({QueryExecutor? executor})
    // 传入父类的构造函数，初始化数据库连接器。
    : super(
        // 没有传入测试连接时，让 Drift 根据当前平台选择下面的连接配置。
        executor ??
            driftDatabase(
              name: 'mission_book',
              // 浏览器由 Worker 运行 SQLite；这两个相对地址来自 web/ 中的配套资源。
              // 原生平台会忽略 web 配置，继续使用下面的应用支持目录。
              web: DriftWebOptions(
                sqlite3Wasm: Uri.parse('sqlite3.wasm'),
                driftWorker: Uri.parse('drift_worker.js'),
                onResult: (result) {
                  // 纯内存模式刷新后会丢数据，不能把它当成本地持久化成功。
                  if (result.chosenImplementation ==
                      WasmStorageImplementation.inMemory) {
                    unawaited(result.resolvedExecutor.close());
                    throw StateError('当前浏览器无法持久保存任务，请允许网站存储后重新加载');
                  }
                },
              ),
              // 连接配置：保存到系统提供的应用支持目录。
              native: const DriftNativeOptions(
                databaseDirectory: getApplicationSupportDirectory,
              ),
            ),
      );

  // 当前开发结构：任务材料保存快照，来源记录独立维护；
  // v21 新增主动提示队列 proactive_inbox。
  @override
  int get schemaVersion => 21;

  /// v19 是首个允许进入正式使用的数据基座。
  /// 从这里开始只维护增量迁移，不能再通过删表重建丢用户数据。
  static const int initialSchemaVersion = 19;

  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) async {
    for (var attempt = 0; ; attempt++) {
      var entered = false;
      try {
        return await super.transaction(() {
          entered = true;
          return action();
        }, requireNew: requireNew);
      } catch (error) {
        // 只恢复 BEGIN 的竞争；正文或 COMMIT 已运行时绝不自动重放业务副作用。
        if (entered || attempt >= 3 || !isSqliteBusy(error)) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 25 * (1 << attempt)));
      }
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await installAnalysisTriggers(this);
    },
    // 开发阶段不保留历史结构转换；v19 起作为初始数据基座。
    // 低于基座的旧库没有可保留的业务语义，明确拒绝并保留原文件，避免静默丢数据。
    onUpgrade: (migrator, from, to) async {
      if (from < initialSchemaVersion) {
        throw StateError(
          '不支持从 v$from 升级：v$initialSchemaVersion 是初始数据基座，请备份后重新安装',
        );
      }
      if (from == 19) {
        await _migrateV19ToV20();
        if (to >= 21) await _migrateV20ToV21(migrator);
        return;
      }
      if (from == 20 && to >= 21) {
        await _migrateV20ToV21(migrator);
        return;
      }
      // 新增 schemaVersion 时必须在这里补对应版本的增量迁移，不能复用删表重建。
      throw StateError('缺少 v$from → v$to 的数据库迁移');
    },
    // 普通查询之前，设置此连接的写锁等待和外键检查。
    beforeOpen: (details) async {
      // 前台与后台引擎各自持有一个连接；等待写锁而不是立即返回 SQLITE_BUSY。
      await customStatement('PRAGMA busy_timeout = 5000');
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// 首个增量迁移。drift 在 onUpgrade 返回后才写 user_version，
  /// 所以本方法必须可重入：列已存在时跳过加列，只处理尚未清除的墓碑；
  /// 加列、建索引、墓碑改写与回执脱敏在同一事务内提交，失败整体回滚。
  Future<void> _migrateV19ToV20() async {
    // beforeOpen 在迁移之后才执行，这里先设置写锁等待。
    await customStatement('PRAGMA busy_timeout = 5000');
    final columns = await customSelect('PRAGMA table_info(memory_items)').get();
    final hasColumn = columns.any(
      (row) => row.read<String>('name') == 'content_hash',
    );
    await customStatement('BEGIN IMMEDIATE');
    try {
      if (!hasColumn) {
        await customStatement(
          'ALTER TABLE memory_items ADD COLUMN content_hash TEXT',
        );
      }
      await customStatement(
        'CREATE INDEX IF NOT EXISTS memory_items_tombstone '
        'ON memory_items(forgotten, goal_id, content_hash)',
      );
      await _purgeForgottenMemory();
      await customStatement('COMMIT');
    } catch (_) {
      try {
        await customStatement('ROLLBACK');
      } catch (_) {
        // COMMIT 已经结束时没有可回滚事务，保留原始错误。
      }
      rethrow;
    }
  }

  /// v20 → v21：只新建主动提示队列表与索引，不触碰既有业务数据。
  /// 表已存在（迁移中断或重复执行）时跳过建表，索引全部使用 IF NOT EXISTS；
  /// 建表与索引在同一事务内提交，失败整体回滚，user_version 仍停在 20 待下次重试。
  Future<void> _migrateV20ToV21(Migrator migrator) async {
    await customStatement('PRAGMA busy_timeout = 5000');
    final existing = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      variables: [Variable.withString(proactiveInboxTableName)],
    ).get();
    await customStatement('BEGIN IMMEDIATE');
    try {
      if (existing.isEmpty) {
        await migrator.createTable(proactiveInbox);
      }
      for (final sql in proactiveInboxIndexSql) {
        await customStatement(sql);
      }
      await customStatement('COMMIT');
    } catch (_) {
      try {
        await customStatement('ROLLBACK');
      } catch (_) {
        // COMMIT 已经结束时没有可回滚事务，保留原始错误。
      }
      rethrow;
    }
  }

  /// v19 的忘记只是软删除，正文仍留在行、版本与派生表中；v20 改为彻底清除。
  /// 只改写尚未写入哈希的行，绝不覆盖已有哈希；版本与派生行总是按编号清理，
  /// 以便从“行已改写、删除尚未完成”的中断状态继续。回执对全部 forgotten 条目脱敏，
  /// 重复执行不会产生新变化。
  Future<void> _purgeForgottenMemory() async {
    final rows = await customSelect(
      'SELECT id,content,content_hash FROM memory_items WHERE forgotten=1',
    ).get();
    final forgotten = <String>[];
    for (final row in rows) {
      final id = row.read<String>('id');
      forgotten.add(id);
      if (row.read<String?>('content_hash') == null) {
        await customStatement(
          'UPDATE memory_items SET content=?,content_hash=? WHERE id=?',
          ['', memoryContentHash(row.read<String>('content')), id],
        );
      }
      await customStatement('DELETE FROM memory_versions WHERE item_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM memory_episodes WHERE item_id=?', [
        id,
      ]);
      await customStatement('DELETE FROM memory_procedures WHERE item_id=?', [
        id,
      ]);
    }
    // 旧回执可能保存了已忘记条目的正文或摘要，迁移时脱敏处理。
    await sanitizeMemoryReceipts(this, forgotten);
  }
}
