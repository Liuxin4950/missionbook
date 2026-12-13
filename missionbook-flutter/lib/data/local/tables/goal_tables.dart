import 'package:drift/drift.dart';

/// 定义目标在 SQLite 中的存储结构，不承担页面交互或业务创建流程。
@DataClassName('GoalRow') // 生成的行叫 GoalRow，与业务对象 Goal 区分。
class Goals extends Table {
  TextColumn get id => text()(); // 创建流程生成的 UUID，重试保存沿用同一个编号。
  TextColumn get title => text().customConstraint(
    'NOT NULL CHECK (length(trim(title)) > 0)',
  )(); // 数据库也拒绝空名称；完整输入清理由业务入口负责。
  TextColumn get description => text().nullable()(); // 未填写说明时保存 null。
  TextColumn get why => text().nullable()(); // 用户为什么希望实现这个目标，可不填。
  IntColumn get desireLevel => integer().nullable().customConstraint(
    'CHECK (desire_level BETWEEN 1 AND 5)',
  )();
  TextColumn get status =>
      text().withDefault(const Constant('ACTIVE'))(); // 稳定文本。
  IntColumn get createdAt => integer()(); // UTC 时刻，单位为 Unix 毫秒。
  IntColumn get updatedAt => integer()(); // 最近修改时刻；不代表完整修改历史。

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK (status IN ('ACTIVE', 'PAUSED', 'ACHIEVED', 'DROPPED'))",
  ]; // 表级约束限定合法状态，不覆盖 Drift 提供的默认值。
}

/// 保存目标大纲的所有层级，通过父节点编号连接成树。
@TableIndex.sql(
  'CREATE INDEX goal_nodes_siblings ON goal_nodes (goal_id, parent_node_id, order_index)',
)
@DataClassName('GoalNodeRow') // 数据库行叫 GoalNodeRow，业务对象叫 GoalNode。
class GoalNodes extends Table {
  TextColumn get id => text()(); // 服务生成的节点编号；失败重试沿用这个编号。
  TextColumn get goalId => text().references(Goals, #id)(); // 引用已保存的目标。
  TextColumn get parentNodeId => text().nullable()(); // 顶层节点没有父节点，保存 null。
  TextColumn get title => text().customConstraint(
    'NOT NULL CHECK (length(trim(title)) > 0)',
  )(); // 名称必填；说明可以不填。
  TextColumn get description => text().nullable()();
  IntColumn get orderIndex => integer().customConstraint(
    'NOT NULL CHECK (order_index >= 0)',
  )(); // 同级顺序由仓储在事务内分配，页面不用猜下一个序号。
  IntColumn get archivedAt =>
      integer().nullable()(); // null 表示有效；有值表示归档的 UTC 毫秒。
  IntColumn get createdAt => integer()(); // 创建时刻，UTC 毫秒。
  IntColumn get updatedAt => integer()(); // 最近一次编辑、调序或归档恢复的时刻。

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'UNIQUE (id, goal_id)', // 供下面的组合外键引用同一行的编号和目标。
    'FOREIGN KEY (parent_node_id, goal_id) REFERENCES goal_nodes (id, goal_id)',
    'CHECK (parent_node_id IS NULL OR parent_node_id <> id)',
  ]; // 组合外键要求父节点与子节点属于同一目标；不级联删除任何记录。
}

/// 与创建数据同事务保存的回执；后续编辑任务不改变首次导入身份。
@TableIndex.sql(
  'CREATE INDEX import_receipts_content ON import_receipts(schema_name, content_sha256)',
)
class ImportReceipts extends Table {
  TextColumn get schemaName => text()();
  TextColumn get packageId => text()();
  IntColumn get schemaVersion => integer()();
  TextColumn get payloadSha256 => text()();
  TextColumn get contentSha256 => text()();
  TextColumn get goalId => text().references(Goals, #id)();
  IntColumn get importedAt => integer()();
  IntColumn get nodeCount => integer()();
  IntColumn get missionCount => integer()();
  @override
  Set<Column> get primaryKey => {schemaName, packageId};
}
