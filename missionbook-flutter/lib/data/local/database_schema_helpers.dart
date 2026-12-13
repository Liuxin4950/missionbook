import 'dart:convert';
import 'dart:math' as math;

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

/// 主动提示队列的表名、索引名与索引 SQL 由迁移、Store 与备份共用，避免三处漂移。
/// 索引 SQL 带 `IF NOT EXISTS`，新建与增量迁移共用同一文本，可重复执行。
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
Future<void> installAnalysisTriggers(GeneratedDatabase db) async {
  for (final name in [
    'analysis_records_insert',
    'analysis_records_update',
    'analysis_records_old_scope',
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
  await db.customStatement(
    '''CREATE TRIGGER IF NOT EXISTS analysis_conversation_memory
    AFTER INSERT ON assistant_session_records
    WHEN NEW.type='message_added' AND
      CASE WHEN json_valid(NEW.data) THEN json_extract(NEW.data,'\$.message.role') ELSE NULL END='user' AND
      coalesce((SELECT value FROM app_settings WHERE key='memory.extraction.enabled'),'1')!='0'
    BEGIN INSERT OR IGNORE INTO analysis_jobs(scope,target_id,source_version,status,attempts,available_at)
      VALUES('memory',NEW.session_id || ':' || NEW.sequence,1,'pending',0,0); END''',
  );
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
}

/// 记忆正文的归一化规则；写入去重、墓碑比对、数据库迁移与旧备份升级共用同一实现。
String normalizeMemoryContent(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 彻底清除后只保留归一化正文的 sha256：用于阻止同内容被立即重新写入，
/// 正文本身写入空串，不再保存在记忆行、版本历史或派生表中。
String memoryContentHash(String content) =>
    sha256.convert(utf8.encode(normalizeMemoryContent(content))).toString();

/// 被清除条目的保存回执固定结果；同一 operationId 重放直接返回它，不重新执行写入。
Map<String, Object?> forgottenSaveReceipt(String id) => {
  'status': 'blocked',
  'reason': 'forgotten_memory',
  'id': id,
};

/// 从选择清单回执中移除已清除条目，保留其余条目与其他字段。
/// 未命中已清除条目时返回 null，调用方无需改写。
String? sanitizedSelectionResult(String resultJson, Set<String> cleared) {
  Object? decoded;
  try {
    decoded = jsonDecode(resultJson);
  } on FormatException {
    // 损坏回执无法解析，保持原样；它本身也不能被当前读取路径使用。
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  final items = decoded['items'];
  if (items is! List) return null;
  final kept = <Object?>[];
  var removed = 0;
  for (final item in items) {
    if (item is Map && cleared.contains(item['id'])) {
      removed++;
      continue;
    }
    kept.add(item);
  }
  if (removed == 0) return null;
  return jsonEncode({...decoded, 'items': kept});
}

/// 把仍引用已清除记忆的回执脱敏：
/// 保存回执改为固定的 blocked 结果，选择清单移除对应条目并保留其余内容。
/// 迁移、忘记/衰减与 v19 备份升级共用同一语义；按 400 个编号分批，避免变量上限。
Future<void> sanitizeMemoryReceipts(
  GeneratedDatabase db,
  List<String> ids,
) async {
  final cleared = ids.toSet();
  if (cleared.isEmpty) return;
  final list = cleared.toList();
  for (var start = 0; start < list.length; start += 400) {
    final batch = list.sublist(start, math.min(start + 400, list.length));
    final placeholders = List.filled(batch.length, '?').join(',');
    final saves = await db
        .customSelect(
          "SELECT id,entity_id,result_json FROM operation_receipts "
          "WHERE kind='memory_save' AND entity_id IN ($placeholders)",
          variables: [for (final id in batch) Variable.withString(id)],
        )
        .get();
    for (final row in saves) {
      final entityId = row.read<String>('entity_id');
      final sanitized = jsonEncode(forgottenSaveReceipt(entityId));
      if (row.read<String>('result_json') == sanitized) continue;
      await db.customStatement(
        'UPDATE operation_receipts SET result_json=? WHERE id=?',
        [sanitized, row.read<String>('id')],
      );
    }
    // 选择清单用单参数子串预筛候选，再由 Dart 精确解析与过滤，避免 JSON1 变量上限。
    final conditions = List.filled(
      batch.length,
      'instr(result_json, ?) > 0',
    ).join(' OR ');
    final selections = await db
        .customSelect(
          "SELECT id,result_json FROM operation_receipts "
          "WHERE kind='memory_selection' AND ($conditions)",
          variables: [
            for (final id in batch)
              Variable.withString('"id":${jsonEncode(id)}'),
          ],
        )
        .get();
    for (final row in selections) {
      final sanitized = sanitizedSelectionResult(
        row.read<String>('result_json'),
        cleared,
      );
      if (sanitized == null) continue;
      await db.customStatement(
        'UPDATE operation_receipts SET result_json=? WHERE id=?',
        [sanitized, row.read<String>('id')],
      );
    }
  }
}
