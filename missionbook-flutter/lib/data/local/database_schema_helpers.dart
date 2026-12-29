import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:sqlite3/common.dart' show SqliteException;

/// Native 后台连接会包装原异常；保留 SQLite 结果码判断，不解析驱动错误文案。
bool isSqliteBusy(Object error) {
  var cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }
  return cause is SqliteException && [5, 6].contains(cause.resultCode);
}

/// 主动提示队列的表名、索引名与索引 SQL 由建库、Store 与备份共用，避免多处漂移。
const proactiveInboxTableName = 'proactive_inbox';
const proactiveInboxDedupeIndex = 'proactive_inbox_dedupe';
const proactiveInboxStatusIndex = 'proactive_inbox_status_available';
const proactiveInboxMissionIndex = 'proactive_inbox_mission_version';
const proactiveInboxGoalIndex = 'proactive_inbox_goal';
const proactiveInboxDedupeIndexSql =
    'CREATE UNIQUE INDEX IF NOT EXISTS proactive_inbox_dedupe ON proactive_inbox(dedupe_key)';
const proactiveInboxStatusIndexSql =
    'CREATE INDEX IF NOT EXISTS proactive_inbox_status_available ON proactive_inbox(status, available_at)';
const proactiveInboxMissionIndexSql =
    'CREATE INDEX IF NOT EXISTS proactive_inbox_mission_version ON proactive_inbox(mission_id, analysis_version)';
const proactiveInboxGoalIndexSql =
    'CREATE INDEX IF NOT EXISTS proactive_inbox_goal ON proactive_inbox(goal_id)';
const proactiveInboxIndexSql = <String>[
  proactiveInboxDedupeIndexSql,
  proactiveInboxStatusIndexSql,
  proactiveInboxMissionIndexSql,
  proactiveInboxGoalIndexSql,
];
const proactiveInboxObjectNames = <String>{
  proactiveInboxDedupeIndex,
  proactiveInboxStatusIndex,
  proactiveInboxMissionIndex,
  proactiveInboxGoalIndex,
};

/// 所有写入入口共用事务内失效规则；触发器只排待办，不调用模型。
/// 已移除旧的逐条消息记忆抽取触发器 `analysis_conversation_memory`。
Future<void> installAnalysisTriggers(GeneratedDatabase db) async {
  for (final name in [
    'analysis_records_insert',
    'analysis_records_update',
    'analysis_records_old_scope',
    'analysis_conversation_memory',
  ]) {
    await db.customStatement('DROP TRIGGER IF EXISTS $name');
  }
  String enqueue(String scope, String target) =>
      '''
    INSERT INTO analysis_jobs(scope,target_id,source_version,status,attempts,available_at)
    SELECT '$scope',$target,1,'pending',0,0 WHERE $target IS NOT NULL
    ON CONFLICT(scope,target_id) DO UPDATE SET source_version=source_version+1,
      status='pending',attempts=0,available_at=0,error=NULL;
  ''';
  String enqueueAncestors(String node, {String? condition}) =>
      '''
      INSERT INTO analysis_jobs(scope,target_id,source_version,status,attempts,available_at)
      SELECT 'node',id,1,'pending',0,0 FROM (
        WITH RECURSIVE parents(id) AS (SELECT $node UNION SELECT n.parent_node_id
          FROM goal_nodes n JOIN parents p ON n.id=p.id WHERE n.parent_node_id IS NOT NULL)
        SELECT id FROM parents) WHERE id IS NOT NULL ${condition == null ? '' : 'AND ($condition)'}
      ON CONFLICT(scope,target_id) DO UPDATE SET source_version=source_version+1,status='pending',attempts=0,available_at=0,error=NULL;
    ''';
  final sources = <String, (String, String)>{
    'evidence_records': ('mission', 'NEW.mission_id'),
    'execution_events': ('mission', 'NEW.mission_id'),
    'execution_plans': ('mission', 'NEW.mission_id'),
    'mission_schedule_revisions': ('mission', 'NEW.mission_id'),
    'failure_records': ('mission', 'NEW.mission_id'),
    'user_execution_reports': ('mission', 'NEW.mission_id'),
    'missions': ('mission', 'NEW.id'),
    'goal_nodes': ('node', 'NEW.id'),
    'goals': ('goal', 'NEW.id'),
  };
  for (final entry in sources.entries) {
    final missionId = entry.key == 'missions' ? 'NEW.id' : 'NEW.mission_id';
    final missionHasFacts = entry.value.$1 == 'mission'
        ? '''(
      EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=$missionId AND e.type='END') OR
      EXISTS(SELECT 1 FROM analysis_versions v WHERE v.scope='mission' AND v.target_id=$missionId))'''
        : null;
    String? node;
    String? goal;
    if (entry.key == 'missions') {
      node = 'NEW.goal_node_id';
      goal = 'NEW.goal_id';
    } else if (entry.key == 'goal_nodes') {
      node = 'NEW.parent_node_id';
      goal = 'NEW.goal_id';
    } else if (entry.value.$1 == 'mission') {
      node = '(SELECT goal_node_id FROM missions WHERE id=NEW.mission_id)';
      goal = '(SELECT goal_id FROM missions WHERE id=NEW.mission_id)';
    }
    final ancestors = node == null
        ? ''
        : enqueueAncestors(node, condition: missionHasFacts);
    final parentGoal = goal == null
        ? null
        : missionHasFacts == null
        ? goal
        : 'CASE WHEN $missionHasFacts THEN $goal ELSE NULL END';
    for (final action in ['INSERT', 'UPDATE']) {
      final trigger = 'analysis_${entry.key}_${action.toLowerCase()}';
      await db.customStatement('DROP TRIGGER IF EXISTS $trigger');
      await db.customStatement('''CREATE TRIGGER $trigger
        AFTER $action ON ${entry.key} BEGIN
          ${enqueue(entry.value.$1, missionHasFacts == null ? entry.value.$2 : 'CASE WHEN $missionHasFacts THEN ${entry.value.$2} ELSE NULL END')}
          $ancestors
          ${parentGoal == null ? '' : enqueue('goal', parentGoal)}
        END''');
    }
  }
  // 任务调整归属时，旧节点的全部祖先和旧目标也需重新总结。
  for (final table in ['missions']) {
    await db.customStatement(
      'DROP TRIGGER IF EXISTS analysis_${table}_old_scope',
    );
    await db.customStatement(
      '''CREATE TRIGGER analysis_${table}_old_scope
      AFTER UPDATE ON $table
      WHEN (OLD.goal_id IS NOT NEW.goal_id OR OLD.goal_node_id IS NOT NEW.goal_node_id)
        AND (EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=OLD.id AND e.type='END')
          OR EXISTS(SELECT 1 FROM analysis_versions v WHERE v.scope='mission' AND v.target_id=OLD.id))
      BEGIN ${enqueueAncestors('OLD.goal_node_id')} ${enqueue('goal', 'OLD.goal_id')} END''',
    );
  }
  for (final action in ['INSERT', 'UPDATE']) {
    await db.customStatement(
      '''CREATE TRIGGER IF NOT EXISTS records_scope_${action.toLowerCase()}
      BEFORE $action ON records
      WHEN NEW.goal_node_id IS NOT NULL AND NOT EXISTS(
        SELECT 1 FROM goal_nodes n WHERE n.id=NEW.goal_node_id AND n.goal_id=NEW.goal_id)
      BEGIN SELECT RAISE(ABORT,'记录节点与目标不一致'); END''',
    );
  }
  // 任务材料或执行报告变更使评价版本递增时，同事务将基于旧版本得出的技能效果结论置为失效，
  // 允许 Astra 在新评价发布后重新检验，避免错误经验固化。
  await db.customStatement(
    'DROP TRIGGER IF EXISTS analysis_skill_outcomes_invalidate',
  );
  await db.customStatement(
    '''CREATE TRIGGER analysis_skill_outcomes_invalidate
    AFTER UPDATE OF source_version ON analysis_jobs
    WHEN NEW.scope = 'mission' AND NEW.source_version <> OLD.source_version
    BEGIN
      UPDATE assistant_skill_applications
      SET outcome_status = 'invalidated',
          outcome_note = '关联任务材料或评价已更新，原结论已失效，待重新检验'
      WHERE mission_id = NEW.target_id
        AND outcome_status IN ('effective', 'ineffective')
        AND (evaluation_version IS NULL OR evaluation_version <> NEW.source_version);
    END''',
  );
}

/// 笔记墓碑与技能内容查重共用的 SHA-256 摘要，不存明文标题或正文。
String knowledgeDigest(String value) =>
    sha256.convert(utf8.encode(value)).toString();
