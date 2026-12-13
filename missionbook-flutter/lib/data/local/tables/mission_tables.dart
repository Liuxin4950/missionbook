import 'package:drift/drift.dart';

import 'goal_tables.dart';

// 指定 Drift 生成的“数据库行对象”叫 MissionRow，
// 避免与 domain 中的 Mission 混淆。
@DataClassName('MissionRow')
@TableIndex.sql(
  'CREATE INDEX missions_goal_node ON missions (goal_id, goal_node_id)',
)
class Missions extends Table {
  // 归属可为空，独立任务不需要目标或节点。
  TextColumn get goalId => text().nullable().references(Goals, #id)();
  TextColumn get goalNodeId => text()
      .nullable()
      .references(GoalNodes, #id)
      .check(
        const CustomExpression<bool>(
          'goal_node_id IS NULL OR goal_id IS NOT NULL',
        ),
      )();

  // 任务唯一编号，由创建流程生成后传入。
  TextColumn get id => text()();

  // 任务标题。
  // 数据库要求不能为 null；去除空白后非空由业务流程校验。
  TextColumn get title => text()();

  // 任务描述，可以没有。
  TextColumn get description => text().nullable()();

  // 地点独立于时间策略；历史任务未记录时为 null。
  TextColumn get location => text().nullable()();

  // 为什么现在做这个任务，可以没有。
  TextColumn get why => text().nullable()();

  // 验证策略，使用稳定字符串保存。
  // SELF_REPORT：自报
  // OPTIONAL_EVIDENCE：可选材料
  // REQUIRED_EVIDENCE：强制材料
  // 插入时省略该列，数据库默认使用 SELF_REPORT。
  TextColumn get verificationPolicy =>
      text().withDefault(const Constant('SELF_REPORT'))();

  // 创建时刻：距 Unix 纪元的毫秒数。
  IntColumn get createdAt => integer()();

  // 最近业务修改时刻：距 Unix 纪元的毫秒数。
  IntColumn get updatedAt => integer()();

  // 取消时刻：距 Unix 纪元的毫秒数。
  // null 表示没有取消。
  IntColumn get cancelledAt => integer().nullable()();

  // v5：用户放弃可选材料的 UTC 时刻；阶段仍从事实推导。
  IntColumn get evidenceWaivedAt => integer().nullable()();

  // v4：再次尝试的来源。只复制计划，不复制来源的事件、报告或材料。
  TextColumn get sourceMissionId =>
      text().nullable().references(Missions, #id)();
  TextColumn get relationType => text().nullable().customConstraint(
    "NULL CHECK (relation_type IS NULL OR relation_type = 'RETRY')",
  )();

  // 使用 id 作为主键，唯一标识每条任务记录。
  @override
  Set<Column> get primaryKey => {id};
}

// 两个“部分唯一索引”：分别只检查 START 行和 END 行。
// 不能直接让 {missionId, type} 唯一，否则同一任务也只能暂停一次。
@TableIndex.sql(
  "CREATE UNIQUE INDEX execution_events_one_start ON execution_events (mission_id) WHERE type = 'START'",
)
@TableIndex.sql(
  "CREATE UNIQUE INDEX execution_events_one_end ON execution_events (mission_id) WHERE type = 'END'",
)
@DataClassName('ExecutionEventRow')
class ExecutionEvents extends Table {
  // 本次操作的唯一编号；同一次请求重试应复用原编号。
  TextColumn get id => text()();

  // 所属任务。外键拒绝引用不存在的任务，不级联删除历史。
  TextColumn get missionId => text().references(Missions, #id)();

  // 同一任务内的顺序号，从 1 开始。
  // 数据库保证正数和不重复；连续性仍须在写事务内结合旧事件校验。
  IntColumn get sequence => integer()();

  // 用稳定字符串保存动作，不保存 Dart 枚举的下标。
  TextColumn get type => text()();

  // 动作生效时刻，固定 START 为计划起点；保存 UTC 毫秒，不使用页面计时器累计值。
  IntColumn get occurredAt => integer()();

  // START或历史补报有值。外键保证排期存在；同任务和最新版本在事务内校验。
  TextColumn get scheduleRevisionId =>
      text().nullable().references(MissionScheduleRevisions, #id)();

  // 仅 EXTEND 有值，单位分钟；null 表示这条事件没有增加额度。
  IntColumn get grantedDurationMinutes => integer().nullable()();

  // PAUSE原因或历史完成补报依据；未完成原因仍属于FailureRecord。
  TextColumn get reason => text().nullable()();

  // 仅 END 有报告：COMPLETED（完成）或 NOT_COMPLETED（未完成）。
  TextColumn get userReportedResult => text().nullable()();

  // 仅 END + 完成 + 可选材料策略适用。
  // true 为稍后补材料，false 为直接结束，null 为不适用，不能混用。
  BoolColumn get submitOptionalEvidence => boolean().nullable()();

  BoolColumn get isRetrospective =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  // A/1 与 B/1 可共存，A/1 不能重复；同时支持按任务与序号读取时间线。
  @override
  List<Set<Column>> get uniqueKeys => [
    {missionId, sequence},
  ];

  // CHECK 是 SQLite 对每条写入的基本检查；使用实际的 snake_case 列名。
  // 可空列值为 null 时允许通过，是否适用仍由业务规则结合动作/策略判断。
  @override
  List<String> get customConstraints => [
    'CHECK (sequence > 0)',
    "CHECK (type IN ('START', 'PAUSE', 'RESUME', 'EXTEND', 'STOP', 'END'))",
    'CHECK (granted_duration_minutes > 0)',
    "CHECK (user_reported_result IN ('COMPLETED', 'NOT_COMPLETED'))",
  ];
}

// 查询得到的一条方案记录，生成类型名为 ExecutionPlanRow。
@DataClassName('ExecutionPlanRow')
class ExecutionPlans extends Table {
  // 执行方案自身的唯一编号。
  TextColumn get id => text()();

  // 所属任务编号，引用 missions 表中的 id。
  // 同时要求该编号在本表内不能重复：一个任务最多一份方案。
  TextColumn get missionId => text().references(Missions, #id).unique()();

  // 本次任务的具体目标。
  // 用户未单独填写时，由创建流程采用任务标题。
  TextColumn get objective => text()();

  // 有序步骤列表，以 JSON 文本保存。
  // 例如 ["创建按钮","编写点击事件"]。
  // 未填写步骤时保存空列表文本 []。
  TextColumn get steps => text().withDefault(const Constant('[]'))();

  // 用户填写的验收方向。
  // 自报策略可以为空，材料策略的非空要求由业务流程校验。
  TextColumn get verificationCriteria => text().nullable()();

  // 补充说明，可以没有。
  TextColumn get notes => text().nullable()();

  // 方案首次创建时刻，保存为毫秒时间戳。
  IntColumn get createdAt => integer()();

  // 方案最近修改时刻，保存为毫秒时间戳。
  IntColumn get updatedAt => integer()();

  // 使用方案自身的 id 作为主键。
  @override
  Set<Column> get primaryKey => {id};
}

/// END 与必要失败记录同事务保存；原因可空，记录本身不可省略。
@DataClassName('FailureRecordRow')
class FailureRecords extends Table {
  TextColumn get id => text()();
  TextColumn get missionId => text().references(Missions, #id)();
  // USER_MARKED_NOT_COMPLETED / EVIDENCE_DEADLINE_MISSED，稳定字符串。
  TextColumn get trigger => text()();
  // UTC 毫秒；用户未完成时等于 END.occurredAt。
  IntColumn get occurredAt => integer()();
  TextColumn get userReasonCategory => text().nullable()();
  TextColumn get userReasonText => text().nullable()();
  // 实际落库时刻，UTC 毫秒。
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
  @override
  List<Set<Column>> get uniqueKeys => [
    {missionId, trigger},
  ];
  @override
  List<String> get customConstraints => [
    'CHECK ("trigger" IN (\'USER_MARKED_NOT_COMPLETED\', \'EVIDENCE_DEADLINE_MISSED\'))',
    "CHECK (user_reason_category IN ('TIME_INSUFFICIENT', 'TOO_DIFFICULT', 'URGENT_EVENT', 'BAD_STATE', 'DO_NOT_WANT_CONTINUE', 'ENVIRONMENT_PROBLEM', 'OTHER'))",
  ];
}

// 查询得到的一条排期记录，生成类型名为 MissionScheduleRevisionRow。
@DataClassName('MissionScheduleRevisionRow')
@TableIndex.sql(
  'CREATE INDEX mission_schedule_fixed ON mission_schedule_revisions(time_policy, fixed_start_at, mission_id, revision_number)',
)
class MissionScheduleRevisions extends Table {
  // 这条排期记录自身的唯一编号。
  TextColumn get id => text()();

  // 所属任务编号，引用 missions 表中的 id。
  TextColumn get missionId => text().references(Missions, #id)();

  // 同一任务内的排期版本号，从 1 开始递增。
  // 正整数、连续递增及首次必须为 1，由业务流程校验。
  IntColumn get revisionNumber => integer()();

  // 排期日期，保存为 YYYY-MM-DD，例如 2026-10-19。
  TextColumn get scheduledDate => text()();

  // 排期采用的 IANA 时区名称，例如 Asia/Shanghai。
  TextColumn get timeZone => text()();

  // 时间策略：FLEXIBLE 为自选时间，FIXED 为固定时间。
  // 插入时省略这一列，默认使用 FLEXIBLE。
  TextColumn get timePolicy => text().withDefault(const Constant('FLEXIBLE'))();

  // 固定开始时刻，保存为毫秒时间戳。
  // 固定时间策略必须有值，自选时间策略必须为空。
  IntColumn get fixedStartAt => integer().nullable()();

  // 计划投入的分钟数，业务流程要求为正整数。
  IntColumn get plannedDurationMinutes => integer()();

  // 强制材料提交截止时刻，保存为毫秒时间戳。
  // 仅强制材料策略需要，其他策略为空。
  IntColumn get evidenceDeadlineAt => integer().nullable()();

  // 用户填写的改期原因，可以没有。
  TextColumn get changeReason => text().nullable()();

  // 这条排期版本产生的时刻，保存为毫秒时间戳。
  IntColumn get changedAt => integer()();

  // 每条排期记录使用自己的 id 作为主键。
  @override
  Set<Column> get primaryKey => {id};

  // 同一任务内，排期版本号不能重复。
  @override
  List<Set<Column>> get uniqueKeys => [
    {missionId, revisionNumber},
  ];
}

/// 正式材料追加保存；草稿不入表。批次身份解决“保存成功但响应丢失”的重试。
@DataClassName('EvidenceRow')
@TableIndex.sql(
  'CREATE INDEX evidence_records_mission ON evidence_records(mission_id, submitted_at, id)',
)
class EvidenceRecords extends Table {
  TextColumn get id => text()();
  TextColumn get missionId => text().references(Missions, #id)();
  TextColumn get submissionId => text()();
  // 来源编号保留追溯；材料自持快照，来源删除不会删除材料。
  TextColumn get recordId => text().nullable().unique()();
  TextColumn get type => text()();
  TextColumn get source => text()();
  TextColumn get content => text().nullable()();
  TextColumn get attachmentStorageKey => text().nullable()();
  TextColumn get attachmentFileName => text().nullable()();
  TextColumn get attachmentMimeType => text().nullable()();
  IntColumn get capturedAt => integer().nullable()();
  IntColumn get submittedAt => integer()(); // UTC 毫秒；同批相同。
  TextColumn get supersedesEvidenceId =>
      text().nullable().unique().references(EvidenceRecords, #id)();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    "CHECK (((type IN ('TEXT', 'CODE', 'MANUAL_RECORD')) AND source = 'USER' AND content IS NOT NULL AND length(trim(content)) > 0 AND attachment_storage_key IS NULL AND attachment_file_name IS NULL AND attachment_mime_type IS NULL) OR (type = 'IMAGE' AND source IN ('FILE_SYSTEM', 'CAMERA') AND attachment_storage_key IS NOT NULL AND attachment_file_name IS NOT NULL) OR (type = 'FILE' AND source = 'FILE_SYSTEM' AND attachment_storage_key IS NOT NULL AND attachment_file_name IS NOT NULL))",
  ];
}
