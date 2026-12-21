import '../../application/cloud/sync_catalog.dart';

/// 同步聚合映射唯一来源：每张业务表要么归入某个聚合，要么在明确不同步名单中。
const syncAggregateCatalog = SyncCatalog(
  tables: {
    'missions': SyncTableSpec(
      table: 'missions',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'execution_plans': SyncTableSpec(
      table: 'execution_plans',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'mission_schedule_revisions': SyncTableSpec(
      table: 'mission_schedule_revisions',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'execution_events': SyncTableSpec(
      table: 'execution_events',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'failure_records': SyncTableSpec(
      table: 'failure_records',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'evidence_records': SyncTableSpec(
      table: 'evidence_records',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'user_execution_reports': SyncTableSpec(
      table: 'user_execution_reports',
      kind: SyncAggregateKind.mission,
      primaryKey: ['id'],
      groupColumns: ['mission_id'],
    ),
    'goals': SyncTableSpec(
      table: 'goals',
      kind: SyncAggregateKind.goal,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'goal_nodes': SyncTableSpec(
      table: 'goal_nodes',
      kind: SyncAggregateKind.goal,
      primaryKey: ['id'],
      groupColumns: ['goal_id'],
    ),
    'import_receipts': SyncTableSpec(
      table: 'import_receipts',
      kind: SyncAggregateKind.goal,
      primaryKey: ['schema_name', 'package_id'],
      groupColumns: ['goal_id'],
    ),
    'records': SyncTableSpec(
      table: 'records',
      kind: SyncAggregateKind.record,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'assistant_sessions': SyncTableSpec(
      table: 'assistant_sessions',
      kind: SyncAggregateKind.session,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'assistant_session_records': SyncTableSpec(
      table: 'assistant_session_records',
      kind: SyncAggregateKind.session,
      primaryKey: ['session_id', 'sequence'],
      groupColumns: ['session_id'],
    ),
    'memory_items': SyncTableSpec(
      table: 'memory_items',
      kind: SyncAggregateKind.memoryItem,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'memory_episodes': SyncTableSpec(
      table: 'memory_episodes',
      kind: SyncAggregateKind.memoryItem,
      primaryKey: ['item_id'],
      groupColumns: ['item_id'],
    ),
    'memory_procedures': SyncTableSpec(
      table: 'memory_procedures',
      kind: SyncAggregateKind.memoryItem,
      primaryKey: ['item_id'],
      groupColumns: ['item_id'],
    ),
    'memory_versions': SyncTableSpec(
      table: 'memory_versions',
      kind: SyncAggregateKind.memoryItem,
      primaryKey: ['id'],
      groupColumns: ['item_id'],
    ),
    'memory_topics': SyncTableSpec(
      table: 'memory_topics',
      kind: SyncAggregateKind.memoryTopic,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'memory_topic_aliases': SyncTableSpec(
      table: 'memory_topic_aliases',
      kind: SyncAggregateKind.memoryTopic,
      primaryKey: ['topic_id', 'normalized_alias'],
      groupColumns: ['topic_id'],
    ),
    'analysis_versions': SyncTableSpec(
      table: 'analysis_versions',
      kind: SyncAggregateKind.analysis,
      primaryKey: ['id'],
      groupColumns: ['scope', 'target_id'],
    ),
    'operation_receipts': SyncTableSpec(
      table: 'operation_receipts',
      kind: SyncAggregateKind.receipt,
      primaryKey: ['id'],
      groupColumns: ['id'],
    ),
    'app_settings': SyncTableSpec(
      table: 'app_settings',
      kind: SyncAggregateKind.setting,
      primaryKey: ['key'],
      groupColumns: ['key'],
    ),
  },
  excludedTables: {
    'proactive_inbox',
    'analysis_jobs',
    'memory_usage',
    'search_usage',
  },
);

/// 不同步原因（供文档与 review 对照）：
/// - proactive_inbox：本机待办队列；
/// - analysis_jobs：本机派生作业队列；
/// - memory_usage：本机召回/注入计数；
/// - search_usage：本机按月搜索额度。
const syncExcludedTableReasons = <String, String>{
  'proactive_inbox': '本机主动提示队列',
  'analysis_jobs': '本机派生分析作业队列',
  'memory_usage': '本机记忆使用计数',
  'search_usage': '本机搜索额度',
};
