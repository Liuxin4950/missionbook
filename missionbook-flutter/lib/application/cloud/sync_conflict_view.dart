import 'dart:convert';

import 'sync_catalog.dart';
import 'three_way_merge.dart';

/// 冲突页展示模型：全部由应用层生成，页面只渲染，不解析行 JSON。
class SyncConflictView {
  const SyncConflictView({
    required this.groups,
    required this.autoMergedCount,
  });

  final List<SyncConflictGroupView> groups;
  final int autoMergedCount;

  bool get isEmpty => groups.isEmpty;

  List<String> get allChoiceKeys => [
    for (final group in groups)
      if (group.wholeRequired)
        group.wholeChoiceKey
      else
        for (final field in group.fields) field.choiceKey,
  ];
}

class SyncConflictGroupView {
  const SyncConflictGroupView({
    required this.aggregateId,
    required this.modelLabel,
    required this.title,
    required this.subtitle,
    required this.wholeRequired,
    required this.wholeChoiceKey,
    required this.fields,
    required this.localSummary,
    required this.remoteSummary,
    required this.localDeleted,
    required this.remoteDeleted,
    required this.showSideSummaries,
  });

  final String aggregateId;
  final String modelLabel;
  final String title;
  final String subtitle;
  final bool wholeRequired;
  final String wholeChoiceKey;
  final List<SyncFieldDiffView> fields;
  final String localSummary;
  final String remoteSummary;
  final bool localDeleted;
  final bool remoteDeleted;
  final bool showSideSummaries;

  String get localSideLabel => localDeleted ? '已删除' : localSummary;
  String get remoteSideLabel => remoteDeleted ? '已删除' : remoteSummary;
}

class SyncFieldDiffView {
  const SyncFieldDiffView({
    required this.choiceKey,
    required this.fieldLabel,
    required this.localValue,
    required this.remoteValue,
  });

  final String choiceKey;
  final String fieldLabel;
  final String localValue;
  final String remoteValue;
}

/// 把已校验的三方合并冲突转换为中文展示模型。
SyncConflictView buildSyncConflictView(MergeResult result) {
  final groups = <SyncConflictGroupView>[];
  var autoMerged = 0;
  final conflictIds = {for (final conflict in result.conflicts) conflict.aggregateId};
  for (final outcome in result.aggregates) {
    if (outcome.synthetic || outcome.hasConflict) continue;
    if (conflictIds.contains(outcome.aggregateId)) continue;
    if (aggregateDigestFromTables(outcome.localTables) !=
        aggregateDigestFromTables(outcome.mergedTables)) {
      autoMerged++;
    }
  }
  for (final conflict in result.conflicts) {
    final wholeRequired = conflict.wholeRequired;
    final fields = <SyncFieldDiffView>[];
    if (!wholeRequired) {
      for (final field in conflict.fieldConflicts) {
        fields.add(
          SyncFieldDiffView(
            choiceKey: field.choiceKey,
            fieldLabel: fieldLabel(field.table, field.column),
            localValue: formatFieldValue(field.table, field.column, field.localValue),
            remoteValue: formatFieldValue(
              field.table,
              field.column,
              field.remoteValue,
            ),
          ),
        );
      }
    }
    final localDeleted = _isEmptyTables(conflict.localTables);
    final remoteDeleted = _isEmptyTables(conflict.remoteTables);
    final localSummary = localDeleted
        ? '已删除'
        : _sideSummary(conflict.kind, conflict.localTables);
    final remoteSummary = remoteDeleted
        ? '已删除'
        : _sideSummary(conflict.kind, conflict.remoteTables);
    groups.add(
      SyncConflictGroupView(
        aggregateId: conflict.aggregateId,
        modelLabel: _modelLabel(conflict.kind),
        title: conflict.label,
        subtitle: wholeRequired
            ? _wholeSubtitle(conflict, localDeleted, remoteDeleted)
            : '字段冲突 ${fields.length} 处',
        wholeRequired: wholeRequired,
        wholeChoiceKey: wholeChoiceKey(conflict.aggregateId),
        fields: fields,
        localSummary: localSummary,
        remoteSummary: remoteSummary,
        localDeleted: localDeleted,
        remoteDeleted: remoteDeleted,
        showSideSummaries: conflict.kind == SyncAggregateKind.session,
      ),
    );
  }
  return SyncConflictView(groups: groups, autoMergedCount: autoMerged);
}

bool _isEmptyTables(Map<String, Map<String, SyncRow>> tables) =>
    tables.values.every((rows) => rows.isEmpty);

String _wholeSubtitle(
  AggregateConflict conflict,
  bool localDeleted,
  bool remoteDeleted,
) {
  if (localDeleted != remoteDeleted) return '一端删除、一端修改';
  switch (conflict.wholeReason) {
    case 'validation':
      return '合并后校验不成立';
    case 'mergeInvalid':
      return '两端执行或续聊冲突，合并后不成立';
    case 'deletionModification':
      return '一端删除、一端修改';
    default:
      return '需要整体选择';
  }
}

String _modelLabel(SyncAggregateKind kind) => switch (kind) {
  SyncAggregateKind.mission => '任务',
  SyncAggregateKind.goal => '目标',
  SyncAggregateKind.record => '记录',
  SyncAggregateKind.session => '会话',
  SyncAggregateKind.assistantNote => '助手笔记',
  SyncAggregateKind.assistantSkill => '独立技能',
  SyncAggregateKind.analysis => '分析结果',
  SyncAggregateKind.receipt => '操作回执',
  SyncAggregateKind.setting => '业务设置',
};

const _fieldLabels = <String, String>{
  'missions.title': '标题',
  'missions.description': '说明',
  'missions.location': '地点',
  'missions.why': '原因',
  'missions.verification_policy': '材料策略',
  'missions.cancelled_at': '取消时间',
  'missions.evidence_waived_at': '放弃材料时间',
  'missions.source_mission_id': '来源任务',
  'missions.relation_type': '关系',
  'missions.goal_id': '所属目标',
  'missions.goal_node_id': '所属节点',
  'execution_plans.objective': '目标',
  'execution_plans.steps': '步骤',
  'execution_plans.verification_criteria': '验收标准',
  'execution_plans.notes': '补充说明',
  'mission_schedule_revisions.scheduled_date': '计划日期',
  'mission_schedule_revisions.time_zone': '时区',
  'mission_schedule_revisions.time_policy': '时间策略',
  'mission_schedule_revisions.fixed_start_at': '固定开始时间',
  'mission_schedule_revisions.planned_duration_minutes': '计划时长',
  'mission_schedule_revisions.evidence_deadline_at': '材料截止时间',
  'mission_schedule_revisions.change_reason': '改期原因',
  'mission_schedule_revisions.revision_number': '排期版本',
  'execution_events.type': '执行动作',
  'execution_events.occurred_at': '发生时间',
  'execution_events.reason': '原因',
  'execution_events.user_reported_result': '执行结果',
  'evidence_records.content': '材料正文',
  'evidence_records.attachment_file_name': '附件名称',
  'failure_records.trigger': '失败类型',
  'failure_records.user_reason_category': '未完成原因',
  'failure_records.user_reason_text': '未完成说明',
  'user_execution_reports.occurrence_date': '补记日期',
  'user_execution_reports.actual_start': '实际开始',
  'user_execution_reports.actual_end': '实际结束',
  'user_execution_reports.basis': '补记依据',
  'goals.title': '目标名称',
  'goals.description': '目标说明',
  'goals.why': '意义',
  'goals.desire_level': '渴望程度',
  'goals.status': '状态',
  'goal_nodes.title': '节点名称',
  'goal_nodes.description': '节点说明',
  'goal_nodes.order_index': '顺序',
  'goal_nodes.archived_at': '归档时间',
  'records.type': '记录类型',
  'records.content': '内容',
  'records.occurred_at': '发生时间',
  'records.attachment_file_name': '附件名称',
  'assistant_sessions.title': '标题',
  'assistant_sessions.mission_id': '关联任务',
  'assistant_sessions.goal_id': '关联目标',
  'assistant_sessions.node_id': '关联节点',
  'assistant_notes.title': '笔记标题',
  'assistant_notes.content_md': '笔记正文',
  'assistant_notes.scope_kind': '作用域',
  'assistant_notes.goal_id': '关联目标',
  'assistant_notes.origin': '来源权威',
  'assistant_notes.revision': '修订版本',
  'assistant_notes.forgotten': '已忘记',
  'assistant_notes.expires_at': '有效期',
  'assistant_skills.name': '技能名称',
  'assistant_skills.description': '技能简介',
  'assistant_skills.content_md': '技能正文',
  'assistant_skills.scope_kind': '作用域',
  'assistant_skills.goal_id': '关联目标',
  'assistant_skills.ownership': '归属',
  'assistant_skills.status': '状态',
  'assistant_skills.locked': '锁定状态',
  'assistant_skills.revision': '修订版本',
  'assistant_skills.expected_outcome': '预期结果',
  'app_settings.value': '值',
};

String fieldLabel(String table, String column) =>
    _fieldLabels['$table.$column'] ?? column;

const _computedTables = <String>{
  'analysis_versions',
  'operation_receipts',
  'import_receipts',
  'assistant_skill_applications',
};

String formatFieldValue(String table, String column, Object? value) {
  if (value == null) return '未填写';
  if (_computedTables.contains(table)) {
    final raw = value.toString();
    return raw.length > 60 ? '${raw.substring(0, 60)}…' : raw;
  }
  if (_dateColumns.contains(column) && value is num) {
    final date = DateTime.fromMillisecondsSinceEpoch(
      value.toInt(),
      isUtc: true,
    ).toLocal();
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} $hour:$minute';
  }
  if (column == 'verification_policy') {
    return switch (value) {
      'SELF_REPORT' => '自报',
      'OPTIONAL_EVIDENCE' => '可选材料',
      'REQUIRED_EVIDENCE' => '必须材料',
      _ => value.toString(),
    };
  }
  if (column == 'time_policy') {
    return switch (value) {
      'FIXED' => '固定时间',
      'FLEXIBLE' => '自选时间',
      _ => value.toString(),
    };
  }
  if (column == 'status') {
    return switch (value) {
      'ACTIVE' => '进行中',
      'PAUSED' => '已暂停',
      'ACHIEVED' => '已达成',
      'DROPPED' => '已放弃',
      _ => value.toString(),
    };
  }
  if (column == 'layer') {
    return switch (value) {
      'identity' => '身份',
      'semantic' => '语义',
      'episodic' => '情节',
      'procedural' => '程序',
      'observation' => '观察',
      _ => value.toString(),
    };
  }
  if (column == 'certainty') {
    return switch (value) {
      'stated' => '已说明',
      'inferred' => '推断',
      'unverified' => '未验证',
      _ => value.toString(),
    };
  }
  if (column == 'planned_duration_minutes' && value is num) {
    return '${value.toInt()} 分钟';
  }
  if (column == 'desire_level' && value is num) {
    return '${value.toInt()} 级';
  }
  if (column == 'steps') {
    try {
      final decoded = jsonDecode(value.toString());
      if (decoded is List) return decoded.join('、');
    } catch (_) {
      // 非法 JSON 交给校验拦截，这里原样展示。
    }
  }
  if (value is bool) return value ? '是' : '否';
  final raw = value.toString();
  return raw.length > 120 ? '${raw.substring(0, 120)}…' : raw;
}

const _dateColumns = <String>{
  'created_at',
  'updated_at',
  'occurred_at',
  'submitted_at',
  'captured_at',
  'fixed_start_at',
  'evidence_deadline_at',
  'changed_at',
  'reported_at',
  'actual_start',
  'actual_end',
  'archived_at',
  'expires_at',
  'cancelled_at',
  'evidence_waived_at',
  'imported_at',
};

String _sideSummary(
  SyncAggregateKind kind,
  Map<String, Map<String, SyncRow>> tables,
) {
  SyncRow? first(String table) {
    final rows = tables[table]?.values;
    if (rows == null || rows.isEmpty) return null;
    return rows.first;
  }

  switch (kind) {
    case SyncAggregateKind.mission:
      return _missionExecutionSummary(tables);
    case SyncAggregateKind.goal:
      final row = first('goals');
      return '目标：${_short((row?['title'] ?? '未命名目标').toString())}';
    case SyncAggregateKind.record:
      final row = first('records');
      final content = row?['content'] ?? row?['attachment_file_name'];
      return content == null ? '空记录' : _short(content.toString());
    case SyncAggregateKind.session:
      return _sessionSummary(tables);
    case SyncAggregateKind.assistantNote:
      final row = first('assistant_notes');
      return _short(row?['title']?.toString() ?? '助手笔记');
    case SyncAggregateKind.assistantSkill:
      final row = first('assistant_skills');
      return '技能：${_short(row?['name']?.toString() ?? '')}';
    case SyncAggregateKind.analysis:
      return '分析结果';
    case SyncAggregateKind.receipt:
      return '操作回执';
    case SyncAggregateKind.setting:
      final row = first('app_settings');
      final key = row?['key']?.toString() ?? '';
      final value = row?['value']?.toString() ?? '';
      return '$key = ${_short(value)}';
  }
}

String _short(String value) {
  final trimmed = value.trim();
  return trimmed.length > 60 ? '${trimmed.substring(0, 60)}…' : trimmed;
}

String _missionExecutionSummary(Map<String, Map<String, SyncRow>> tables) {
  final mission = tables['missions']?.values.firstOrNull;
  if (mission == null) return '已删除';
  final events = [...?tables['execution_events']?.values]
    ..sort(
      (a, b) => ((a['sequence'] as num?) ?? 0).compareTo(
        (b['sequence'] as num?) ?? 0,
      ),
    );
  String hhmm(Object? millis) {
    if (millis is! num) return '--:--';
    final date = DateTime.fromMillisecondsSinceEpoch(
      millis.toInt(),
      isUtc: true,
    ).toLocal();
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  if (mission['cancelled_at'] != null) return '已取消';
  if (events.isEmpty) return '未开始';
  final start = events.first['occurred_at'];
  final last = events.last;
  final type = last['type'];
  if (type == 'START' || type == 'RESUME') {
    return '执行中 · 开始 ${hhmm(start)}';
  }
  if (type == 'PAUSE') return '已暂停 · 开始 ${hhmm(start)}';
  if (type == 'STOP') return '已到点停止 · 开始 ${hhmm(start)}';
  if (type == 'END') {
    final result = last['user_reported_result'];
    final label = result == 'COMPLETED' ? '已完成' : '未完成';
    return '$label · ${hhmm(start)}–${hhmm(last['occurred_at'])}';
  }
  return '执行记录 ${events.length} 条';
}

String _sessionSummary(Map<String, Map<String, SyncRow>> tables) {
  final session = tables['assistant_sessions']?.values.firstOrNull;
  if (session == null) return '已删除';
  final records = [...?tables['assistant_session_records']?.values]
    ..sort(
      (a, b) => ((a['sequence'] as num?) ?? 0).compareTo(
        (b['sequence'] as num?) ?? 0,
      ),
    );
  if (records.isEmpty) return '暂无消息';
  final snippets = <String>[];
  for (final row in records.reversed) {
    final text = _messageSnippet(row);
    if (text == null) continue;
    snippets.insert(0, text);
    if (snippets.length >= 3) break;
  }
  if (snippets.isEmpty) return '共 ${records.length} 条记录';
  return '最后消息：\n${snippets.join('\n')}';
}

String? _messageSnippet(SyncRow row) {
  final raw = row['data'];
  if (raw is! String) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final message = decoded['message'];
    String? content;
    String? role;
    if (message is Map) {
      role = message['role']?.toString();
      final rawContent = message['content'];
      if (rawContent is String) content = rawContent;
      if (rawContent is List) {
        final parts = <String>[];
        for (final part in rawContent) {
          if (part is Map && part['text'] is String) {
            parts.add(part['text'] as String);
          }
        }
        content = parts.join(' ');
      }
    } else if (decoded['text'] is String) {
      content = decoded['text'] as String;
    }
    if (content == null || content.trim().isEmpty) return null;
    final prefix = switch (role) {
      'user' => '用户：',
      'assistant' => '助手：',
      _ => '',
    };
    return '$prefix${_short(content)}';
  } catch (_) {
    return null;
  }
}
