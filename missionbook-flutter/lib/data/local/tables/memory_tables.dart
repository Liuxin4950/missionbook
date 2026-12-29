import 'package:drift/drift.dart';

import 'goal_tables.dart';

/// 少量跨模块设置；键值随备份导出，用于学习开关与归档标记等可恢复选项。
@DataClassName('AppSettingRow')
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();
  @override
  Set<Column> get primaryKey => {key};
}

/// 分段 Markdown 笔记：按作用域与规范化标题定位，整本笔记按需拼装。
/// 忘记时清除标题、正文与来源引用，仅保留 `id + title_hash + forgotten=1` 最小无正文墓碑。
@DataClassName('AssistantNoteRow')
@TableIndex.sql(
  "CREATE UNIQUE INDEX assistant_notes_active_title ON assistant_notes(scope_kind, coalesce(goal_id, ''), normalized_title) WHERE forgotten = 0",
)
@TableIndex.sql(
  'CREATE INDEX assistant_notes_scope ON assistant_notes(forgotten, scope_kind, goal_id, updated_at)',
)
@TableIndex.sql(
  'CREATE INDEX assistant_notes_tombstone ON assistant_notes(forgotten, title_hash)',
)
class AssistantNotes extends Table {
  TextColumn get id => text()();
  TextColumn get scopeKind => text().customConstraint(
    "NOT NULL CHECK (scope_kind IN ('personal', 'goal'))",
  )();
  TextColumn get goalId => text().nullable().references(Goals, #id)();
  TextColumn get title => text()();
  TextColumn get normalizedTitle => text()();
  TextColumn get titleHash => text()();
  TextColumn get contentMd => text()();
  TextColumn get origin => text().customConstraint(
    "NOT NULL CHECK (origin IN ('user_stated', 'user_manual', 'ai_observed'))",
  )();
  IntColumn get revision => integer().withDefault(const Constant(1))();
  TextColumn get sourceRefsJson => text().withDefault(const Constant('[]'))();
  IntColumn get expiresAt => integer().nullable()();
  BoolColumn get forgotten => boolean().withDefault(const Constant(false))();
  IntColumn get forgottenAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK ((scope_kind = 'personal' AND goal_id IS NULL) OR (scope_kind = 'goal' AND goal_id IS NOT NULL))",
  ];
}

/// 独立可复用 Markdown 技能：仅含说明文字，支持试用、修订、停用、锁定保护与上一版回退。
@DataClassName('AssistantSkillRow')
@TableIndex.sql(
  "CREATE UNIQUE INDEX assistant_skills_active_name ON assistant_skills(normalized_name) WHERE status != 'deleted'",
)
@TableIndex.sql(
  'CREATE INDEX assistant_skills_scope ON assistant_skills(status, scope_kind, goal_id, updated_at)',
)
@TableIndex.sql(
  'CREATE INDEX assistant_skills_content_hash ON assistant_skills(status, content_hash)',
)
class AssistantSkills extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get normalizedName => text()();
  TextColumn get nameHash => text()();
  TextColumn get description => text()();
  TextColumn get contentMd => text()();
  TextColumn get contentHash => text()();
  TextColumn get scopeKind => text().customConstraint(
    "NOT NULL CHECK (scope_kind IN ('personal', 'goal'))",
  )();
  TextColumn get goalId => text().nullable().references(Goals, #id)();
  TextColumn get ownership => text().customConstraint(
    "NOT NULL CHECK (ownership IN ('ai', 'user'))",
  )();
  TextColumn get status => text().customConstraint(
    "NOT NULL CHECK (status IN ('trial', 'active', 'disabled', 'deleted'))",
  )();
  BoolColumn get locked => boolean().withDefault(const Constant(false))();
  IntColumn get revision => integer().withDefault(const Constant(1))();
  TextColumn get previousVersionJson => text().nullable()();
  TextColumn get pendingSuggestionJson => text().nullable()();
  TextColumn get evidenceRefsJson => text().withDefault(const Constant('[]'))();
  TextColumn get expectedOutcome => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK ((scope_kind = 'personal' AND goal_id IS NULL) OR (scope_kind = 'goal' AND goal_id IS NOT NULL))",
  ];
}

/// 实际采纳并关联到任务的技能版本记录；只有用户实际尝试过的任务才用于检验方法效果。
@DataClassName('AssistantSkillApplicationRow')
@TableIndex.sql(
  'CREATE INDEX assistant_skill_apps_skill ON assistant_skill_applications(skill_id, skill_revision, applied_at)',
)
@TableIndex.sql(
  'CREATE INDEX assistant_skill_apps_mission ON assistant_skill_applications(mission_id)',
)
@TableIndex.sql(
  'CREATE INDEX assistant_skill_apps_goal ON assistant_skill_applications(goal_id, applied_at)',
)
class AssistantSkillApplications extends Table {
  TextColumn get id => text()();
  TextColumn get skillId =>
      text().references(AssistantSkills, #id, onDelete: KeyAction.cascade)();
  IntColumn get skillRevision => integer()();
  // 任务域允许不同步。保留来源编号，评价时必须在本机核实任务与执行事实。
  TextColumn get missionId => text().nullable()();
  TextColumn get goalId => text().nullable().references(Goals, #id)();
  TextColumn get expectedOutcome => text().nullable()();
  TextColumn get userAdjustmentsJson => text().nullable()();
  IntColumn get appliedAt => integer()();
  IntColumn get evaluationVersion => integer().nullable()();
  TextColumn get outcomeStatus => text().customConstraint(
    "NOT NULL DEFAULT 'pending' CHECK (outcome_status IN ('pending', 'effective', 'ineffective', 'inconclusive', 'invalidated'))",
  )();
  TextColumn get outcomeNote => text().nullable()();
  IntColumn get evaluatedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
