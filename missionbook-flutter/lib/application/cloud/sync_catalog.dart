import 'dart:convert';

import '../../core/config/app_config.dart';
import 'sync_preferences.dart';

/// 同步聚合类型：合并、校验与冲突选择都以聚合为单位。
enum SyncAggregateKind {
  mission,
  goal,
  record,
  session,
  assistantNote,
  assistantSkill,
  analysis,
  receipt,
  setting,
}

/// 会话文件夹设置键前缀；这些键按会话聚合随会话元数据一起同步。
const sessionFolderSettingPrefix = AppStorageKeys.sessionFolderPrefix;

/// 单张表在同步聚合中的元信息（唯一映射由数据层 `SyncAggregateCatalog` 提供）。
class SyncTableSpec {
  const SyncTableSpec({
    required this.table,
    required this.kind,
    required this.primaryKey,
    required this.groupColumns,
  });

  final String table;
  final SyncAggregateKind kind;

  /// 行身份主键列（按顺序拼接为稳定 rowKey）。
  final List<String> primaryKey;

  /// 聚合归属列：同一组值的行属于同一个聚合实例。
  final List<String> groupColumns;

  String rowKey(Map<String, Object?> row) =>
      jsonEncode([for (final column in primaryKey) row[column]]);

  String groupKey(Map<String, Object?> row) =>
      jsonEncode([for (final column in groupColumns) row[column]]);
}

/// 表到聚合的映射及明确不参与同步的表名单；由 `SyncAggregateCatalog` 构造。
class SyncCatalog {
  const SyncCatalog({required this.tables, required this.excludedTables});

  final Map<String, SyncTableSpec> tables;
  final Set<String> excludedTables;

  Iterable<SyncTableSpec> tablesOf(SyncAggregateKind kind) =>
      tables.values.where((spec) => spec.kind == kind);

  /// 聚合类型到可细分云端同步类别的唯一映射。
  ///
  /// 会话文件夹键在分组阶段已归入 [SyncAggregateKind.session]，
  /// 其余业务设置键（如 `goal.archive.*`）随 [SyncScopeCategory.goals] 同步。
  SyncScopeCategory categoryOfKind(SyncAggregateKind kind) => switch (kind) {
    SyncAggregateKind.goal || SyncAggregateKind.setting =>
      SyncScopeCategory.goals,
    SyncAggregateKind.mission || SyncAggregateKind.receipt =>
      SyncScopeCategory.tasks,
    SyncAggregateKind.record => SyncScopeCategory.records,
    SyncAggregateKind.session => SyncScopeCategory.sessions,
    SyncAggregateKind.assistantNote || SyncAggregateKind.assistantSkill =>
      SyncScopeCategory.memory,
    SyncAggregateKind.analysis => SyncScopeCategory.analysis,
  };

  /// 单个同步域所包含的表名集合（`app_settings` 按键前缀在 `goals` 与 `sessions` 间严格互斥拆分）。
  Set<String> tablesForCategory(SyncScopeCategory category) => {
    for (final spec in tables.values)
      if (categoryOfKind(spec.kind) == category) spec.table,
    if (category == SyncScopeCategory.sessions &&
        tables.containsKey('app_settings'))
      'app_settings',
  };

  /// 业务设置与会话文件夹键之外的行不属于同步范围。
  SettingKeyClassification classifySettingKey(Object? key) {
    if (key is! String) return SettingKeyClassification.excluded;
    if (key.startsWith(sessionFolderSettingPrefix)) {
      return SettingKeyClassification.sessionFolder;
    }
    if (key.startsWith(AppStorageKeys.assistantPrefix) ||
        key.startsWith(AppStorageKeys.recentBriefPrefix) ||
        key.startsWith(AppStorageKeys.deviceStatePrefix) ||
        key.startsWith(AppStorageKeys.developmentPrefix) ||
        key == AppStorageKeys.pendingRequests ||
        AppStorageKeys.isCloudSyncLocalSetting(key)) {
      return SettingKeyClassification.excluded;
    }
    return SettingKeyClassification.business;
  }
}

enum SettingKeyClassification { business, sessionFolder, excluded }

String syncAggregateId(SyncAggregateKind kind, String groupKey) =>
    '${kind.name}:$groupKey';

String settingRowAggregateKey(String key) => jsonEncode([key]);
