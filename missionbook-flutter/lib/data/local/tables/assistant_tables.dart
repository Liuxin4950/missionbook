import 'package:drift/drift.dart';

import '../database_schema_helpers.dart';

@TableIndex.sql(
  'CREATE INDEX assistant_sessions_updated ON assistant_sessions(updated_at, id)',
)
class AssistantSessions extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  TextColumn get missionId => text().nullable()();
  TextColumn get nodeId => text().nullable()();
  TextColumn get goalId => text().nullable()();
  TextColumn get writerToken => text().nullable()();
  IntColumn get writerLeaseUntil => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class AssistantSessionRecords extends Table {
  TextColumn get sessionId => text().references(AssistantSessions, #id)();
  IntColumn get sequence => integer()();
  IntColumn get timestamp => integer()();
  TextColumn get type => text()();
  TextColumn get data => text()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  BoolColumn get ignorable => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {sessionId, sequence};
}

@TableIndex.sql(
  'CREATE INDEX operation_receipts_entity ON operation_receipts(kind, entity_id)',
)
class OperationReceipts extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get fingerprint => text()();
  TextColumn get entityId => text()();
  TextColumn get resultJson => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 主动提示队列：只存结构化轻量字段（问题、快捷回复、草稿摘要），不存聊天正文。
/// 任务/目标删除与过期由 Store 的 expireFor* 维护，这里不建外键。
@DataClassName('ProactiveInboxRow')
@TableIndex.sql(proactiveInboxDedupeIndexSql)
@TableIndex.sql(proactiveInboxStatusIndexSql)
@TableIndex.sql(proactiveInboxMissionIndexSql)
@TableIndex.sql(proactiveInboxGoalIndexSql)
class ProactiveInbox extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get missionId => text().nullable()();
  TextColumn get goalId => text().nullable()();
  IntColumn get analysisVersion => integer()();

  /// 同一提示只保留一行；终态记录不会被同键写入复活。
  TextColumn get dedupeKey => text()();
  TextColumn get status => text()();
  TextColumn get question => text().nullable()();
  TextColumn get quickRepliesJson => text().nullable()();
  TextColumn get draftPlanJson => text().nullable()();
  TextColumn get contextJson => text().nullable()();
  TextColumn get error => text().nullable()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// 下一次可被 claim 的时刻；生成失败时顺延重试。
  IntColumn get availableAt => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get expiresAt => integer().nullable()();
  IntColumn get consumedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK (kind IN ('review','recover','plan','check_in'))",
    "CHECK (status IN ('pending','generating','ready','seen','consumed','dismissed','failed','expired'))",
    'CHECK (attempts >= 0)',
    'CHECK (mission_id IS NOT NULL OR goal_id IS NOT NULL)',
  ];
}
