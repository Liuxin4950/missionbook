import '../../domain/calendar_date.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/effective_execution_record.dart';
import '../repositories/drift_repository_support.dart';
import 'dart:convert';
import '../../domain/entities/record_entities.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../application/assistant/assistant_ports.dart';
import '../../application/missions/mission_schedulers.dart';
import '../local/app_database.dart';
import '../repositories/drift_record_repository.dart';
import '../repositories/drift_mission_repository.dart';
import 'drift_assistant_reader.dart';

/// 分层查询共用轻量索引，任务详情复用完整领域事实；正文与图片按需读取。
class DriftUnifiedReader implements UnifiedReader {
  DriftUnifiedReader(this.db)
    : recordRepository = DriftRecordRepository(db),
      taskReader = DriftAssistantReader(db);
  final AppDatabase db;
  final DriftRecordRepository recordRepository;
  final DriftAssistantReader taskReader;
  late final _missions = DriftMissionRepository(db);

  Future<void> _includeAnalysis(
    AnalysisScope scope,
    List<Map<String, Object?>> items, {
    Map<String, bool>? waitingByMission,
  }) async {
    final analyses = await recordRepository.analyses(scope, [
      for (final item in items) item['id'] as String,
    ], waitingByMission: waitingByMission);
    for (final item in items) {
      item['analysis'] = analyses[item['id']];
    }
  }

  Future<Map<String, MissionDetail>> _details(
    List<Map<String, Object?>> items,
  ) async {
    final details = await _missions.findDetailsByIds([
      for (final item in items) item['id'] as String,
    ]);
    return {for (final d in details) d.mission.id: d};
  }

  @override
  Future<Map<String, Object?>> records(
    String missionId,
    String section, {
    int offset = 0,
  }) async {
    if (section != 'revoked') {
      return taskReader.records(missionId, section, offset: offset);
    }
    if (offset < 0) throw ArgumentError('分页位置无效');
    final archives = await _missions.executionArchives(missionId);
    final items = <Map<String, Object?>>[];
    for (final archive in archives) {
      for (final table in [
        'execution_events',
        'user_execution_reports',
        'failure_records',
        'evidence_records',
      ]) {
        for (final raw in archive[table] as List) {
          final item = Map<String, Object?>.from(raw as Map);
          for (final field in ['content', 'basis', 'user_reason_text']) {
            final value = item[field];
            if (value is String && value.length > 500) {
              item[field] = value.substring(0, 500);
            }
          }
          item.remove('attachment_storage_key');
          items.add({
            'kind': table,
            'archivedAt': archive['archivedAt'],
            ...item,
          });
        }
      }
    }
    return {
      ...DriftRepositorySupport.page(
        items.skip(offset).take(20).toList(),
        items.length,
        offset,
      ),
      'hint': '这些事实已被用户撤销，仅作历史追溯，不参与当前阶段与计时。',
    };
  }

  @override
  Future<Map<String, Object?>> evidenceContent(
    String evidenceId, {
    int offset = 0,
  }) async {
    final current = await taskReader.evidenceContent(
      evidenceId,
      offset: offset,
    );
    if (current['ok'] != false) return current;
    final found = await recordRepository.rows(
      "SELECT e.value payload FROM operation_receipts r, json_each(r.result_json,'\$.evidence_records') e WHERE r.kind='missionExecutionArchive' AND json_extract(e.value,'\$.id')=? LIMIT 1",
      [evidenceId],
    );
    if (found.isEmpty) return current;
    final material = jsonDecode(found.single['payload'] as String) as Map;
    final content = (material['content'] as String? ?? '').runes.toList();
    final text = String.fromCharCodes(content.skip(offset).take(2000));
    final next = offset + text.runes.length;
    return {
      'ok': true,
      'evidenceId': evidenceId,
      'missionId': material['mission_id'],
      'type': material['type'],
      'source': material['source'],
      'text': text,
      'offset': offset,
      'totalCharacters': content.length,
      'hasMore': next < content.length,
      'nextOffset': next < content.length ? next : null,
      'revoked': true,
      'hint': '已撤销的历史材料，不参与当前阶段或评价；图片/文件的空正文不表示附件为空。',
    };
  }

  @override
  Future<Map<String, Object?>> content(
    String missionId,
    String field, {
    int offset = 0,
  }) => taskReader.content(missionId, field, offset: offset);

  Future<Map<String, Object?>> resolve(
    String table,
    String key, {
    String? goalId,
  }) async {
    final exact = await recordRepository.rows(
      'SELECT id,substr(title,1,200) title,length(title) titleLength FROM $table WHERE id=? ${goalId == null ? '' : 'AND goal_id=?'}',
      [key, ?goalId],
    );
    if (exact.isNotEmpty) return {'id': exact.single['id']};
    final found = await recordRepository.rows(
      'SELECT id,substr(title,1,200) title,length(title) titleLength FROM $table WHERE (id=? OR title=?) ${goalId == null ? '' : 'AND goal_id=?'} ORDER BY id LIMIT 21',
      [key, key, ?goalId],
    );
    if (found.length != 1) {
      return {
        'state': found.isEmpty ? 'not_found' : 'ambiguous',
        'candidates': found.take(20).toList(),
        'truncated': found.length > 20,
      };
    }
    return {'id': found.single['id']};
  }

  @override
  Future<Map<String, Object?>> getGoal({
    String? goal,
    String? node,
    String? mission,
    int offset = 0,
  }) => db.transaction(
    () => _getGoal(goal: goal, node: node, mission: mission, offset: offset),
  );
  Future<Map<String, Object?>> _getGoal({
    String? goal,
    String? node,
    String? mission,
    int offset = 0,
  }) async {
    if (offset < 0) throw ArgumentError('分页位置无效');
    if (goal == null) {
      if (node != null || mission != null) throw ArgumentError('查询节点或任务时先指定目标');
      final total =
          (await recordRepository.rows(
                'SELECT COUNT(*) n FROM goals',
              )).single['n']
              as int;
      final items = await recordRepository.rows(
        '''SELECT g.id,substr(g.title,1,200) title,length(g.title) titleLength,
        CASE WHEN EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || g.id) THEN 'ARCHIVED' ELSE g.status END AS status,
        g.status AS baseStatus,
        EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || g.id) AS archived,
        g.created_at AS createdAt,substr(g.why,1,300) why,length(g.why) whyLength,g.desire_level AS desireLevel,
        (SELECT COUNT(*) FROM goal_nodes n WHERE n.goal_id=g.id) nodeCount,
        (SELECT COUNT(*) FROM missions m WHERE m.goal_id=g.id) missionCount,
        (SELECT COUNT(*) FROM missions m JOIN execution_events e ON e.mission_id=m.id AND e.type='END' AND e.user_reported_result='COMPLETED' WHERE m.goal_id=g.id) completedMissionCount
        FROM goals g ORDER BY g.created_at DESC,g.id LIMIT 20 OFFSET ?''',
        [offset],
      );
      await _includeAnalysis(AnalysisScope.goal, items);
      return DriftRepositorySupport.page(items, total, offset);
    }
    final resolved = await resolve('goals', goal);
    if (resolved['id'] == null) return resolved;
    final goalId = resolved['id'] as String;
    String? nodeId;
    if (node != null) {
      final r = await resolve('goal_nodes', node, goalId: goalId);
      if (r['id'] == null) return r;
      nodeId = r['id'] as String;
    }
    if (mission != null && mission != '*') {
      final r = await resolve('missions', mission, goalId: goalId);
      if (r['id'] == null) return r;
      final d = (await _missions.findDetail(r['id'] as String))!;
      if (nodeId != null) {
        final membership = await recordRepository.rows(
          'WITH RECURSIVE subtree(id) AS (SELECT ? UNION ALL SELECT n.id FROM goal_nodes n JOIN subtree p ON n.parent_node_id=p.id) SELECT id FROM subtree WHERE id=?',
          [nodeId, d.mission.goalNodeId],
        );
        if (membership.isEmpty) return {'state': 'outside_node'};
      }
      return _overview(d);
    }
    final root = (await recordRepository.rows(
      '''SELECT id,substr(title,1,200) title,
      CASE WHEN EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || goals.id) THEN 'ARCHIVED' ELSE status END AS status,
      status AS baseStatus,
      EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || goals.id) AS archived,
      created_at AS createdAt,substr(why,1,300) why,length(why) whyLength,desire_level AS desireLevel FROM goals WHERE id=?''',
      [goalId],
    )).single;
    final prefix = nodeId == null
        ? ''
        : 'WITH RECURSIVE subtree(id) AS (SELECT ? UNION ALL SELECT n.id FROM goal_nodes n JOIN subtree p ON n.parent_node_id=p.id) ';
    final args = <Object?>[?nodeId, goalId];
    if (mission == '*') {
      final condition =
          'goal_id=? ${nodeId == null ? '' : 'AND goal_node_id IN (SELECT id FROM subtree)'}';
      final count =
          (await recordRepository.rows(
                '${prefix}SELECT COUNT(*) n FROM missions WHERE $condition',
                args,
              )).single['n']
              as int;
      final items = await recordRepository.rows(
        '''${prefix}SELECT m.id,substr(m.title,1,200) title,length(m.title) titleLength,m.created_at AS createdAt,
        (SELECT scheduled_date FROM mission_schedule_revisions r WHERE r.mission_id=m.id ORDER BY revision_number DESC LIMIT 1) scheduledDate,
        (SELECT user_reported_result FROM execution_events e WHERE e.mission_id=m.id AND e.type='END') userReportedResult
        FROM missions m WHERE $condition ORDER BY m.created_at,m.id LIMIT 20 OFFSET ?''',
        [...args, offset],
      );
      final details = await _details(items);
      final now = DateTime.now();
      for (final item in items) {
        final d = details[item['id']];
        if (d != null) item.addAll(missionProjection(d, now));
      }
      await _includeAnalysis(
        AnalysisScope.mission,
        items,
        waitingByMission: {
          for (final entry in details.entries)
            entry.key: entry.value.phase == MissionPhase.evidencePending,
        },
      );
      return {
        'goal': root,
        'nodeId': nodeId,
        ...DriftRepositorySupport.page(items, count, offset),
      };
    }
    final condition = 'goal_id=? AND parent_node_id IS ?';
    final total =
        (await recordRepository.rows(
              'SELECT COUNT(*) n FROM goal_nodes WHERE $condition',
              [goalId, nodeId],
            )).single['n']
            as int;
    final nodes = await recordRepository.rows(
      'SELECT id,substr(title,1,200) title,length(title) titleLength,parent_node_id AS parentNodeId,order_index AS orderIndex,archived_at AS archivedAt,created_at AS createdAt FROM goal_nodes WHERE $condition ORDER BY order_index,id LIMIT 20 OFFSET ?',
      [goalId, nodeId, offset],
    );
    await _includeAnalysis(AnalysisScope.node, nodes);
    return {
      'goal': root,
      'analysis': await recordRepository.analysis(
        nodeId == null ? AnalysisScope.goal : AnalysisScope.node,
        nodeId ?? goalId,
      ),
      'nodeId': nodeId,
      'nodes': DriftRepositorySupport.page(nodes, total, offset),
      'missions': await enhance(
        await taskReader.missions(
          goalId: goalId,
          nodeId: nodeId,
          directOnly: true,
          offset: offset,
        ),
      ),
      'hint':
          '默认仅展示当前层的直接子节点、直接任务及摘要。指定 node 逐层深入；mission=* 查询整个范围的任务；指定任务ID读取关键事实与详情入口。',
    };
  }

  @override
  Future<Map<String, Object?>> getMission({
    String? mission,
    String? search,
    String? goalId,
    String? nodeId,
    String? date,
    String? beforeDate,
    String? phase,
    bool summaryOnly = false,
    int offset = 0,
  }) => db.transaction(() async {
    if (offset < 0) throw ArgumentError('分页位置不能为负数');
    if (summaryOnly && offset != 0) {
      throw ArgumentError('summaryOnly 返回完整范围统计，不接受 offset');
    }
    if (date != null) validateScheduledDate(date);
    if (beforeDate != null) validateScheduledDate(beforeDate);
    if (phase != null && !MissionPhase.values.any((p) => p.name == phase)) {
      throw ArgumentError('任务阶段无效');
    }
    if (mission == null && goalId != null) {
      final goalExists = await recordRepository.rows(
        'SELECT 1 AS found FROM goals WHERE id=? LIMIT 1',
        [goalId],
      );
      if (goalExists.isEmpty) {
        return {
          'ok': false,
          'code': 'not_found',
          'message': '目标 $goalId 不存在，请先用 goal(method="get") 核对目标编号',
        };
      }
    }
    if (mission == null &&
        (date != null || beforeDate != null || phase != null || summaryOnly)) {
      // 先筛选编号，再装配完整事实以派生阶段，避免查一天就读取整个任务库。
      final clauses = <String>[];
      final args = <Object?>[];
      for (final filter in [
        ('instr(m.title, ?) > 0', search),
        ('m.goal_id = ?', goalId),
        ('m.goal_node_id = ?', nodeId),
        ('s.scheduled_date = ?', date),
        ('s.scheduled_date < ?', beforeDate),
      ]) {
        if (filter.$2 != null) {
          clauses.add(filter.$1);
          args.add(filter.$2);
        }
      }
      final candidates = await recordRepository.rows('''
        SELECT m.id FROM missions m
        JOIN mission_schedule_revisions s ON s.mission_id=m.id
          AND s.revision_number=(SELECT MAX(r.revision_number)
            FROM mission_schedule_revisions r WHERE r.mission_id=m.id)
        ${clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}'}
        ORDER BY s.scheduled_date,m.id
      ''', args);
      // SQL 已完成筛选和排序。批量读取不保证顺序，按原编号恢复顺序，只在这里派生阶段。
      final details = await _details(candidates);
      final selected = [
        for (final row in candidates)
          if (details[row['id']] case final d?)
            if (phase == null || d.phase.name == phase) d,
      ];
      final counts = <String, int>{};
      for (final d in selected) {
        counts.update(d.phase.name, (v) => v + 1, ifAbsent: () => 1);
      }
      final items = summaryOnly
          ? <Map<String, Object?>>[]
          : [
              for (final d in selected.skip(offset).take(20))
                missionIndexProjection(d, DateTime.now().toUtc()),
            ];
      final next = offset + items.length;
      return {
        'total': selected.length,
        'countsByPhase': counts,
        'summaryComplete': true,
        'items': items,
        'offset': offset,
        'nextOffset': !summaryOnly && next < selected.length ? next : null,
        'truncated': !summaryOnly && next < selected.length,
        'hint': summaryOnly
            ? 'summaryOnly 只返回完整范围统计，items 固定为空；请用 total 和 countsByPhase 判断数量，不要用 items.length。'
            : 'total 和 countsByPhase 覆盖完整筛选范围，items 仅为本页；指定 mission 稳定ID获取方案概览与详情入口。',
      };
    }
    if (mission == null) {
      return enhance(
        await taskReader.missions(
          search: search,
          goalId: goalId,
          nodeId: nodeId,
          offset: offset,
        ),
        includeAnalysis: false,
      );
    }
    final r = await resolve('missions', mission, goalId: goalId);
    if (r['id'] == null) return r;
    final d = (await _missions.findDetail(r['id'] as String))!;
    return _overview(d);
  });

  Future<Map<String, Object?>> _overview(MissionDetail d) async {
    final overview = missionProjection(d, DateTime.now().toUtc())
      ..remove('materials')
      ..remove('materialsTruncated');
    final analysisMap = await recordRepository.analyses(
      AnalysisScope.mission,
      [d.mission.id],
      waitingByMission: {d.mission.id: d.phase == MissionPhase.evidencePending},
    );
    return {
      ...overview,
      'analysis': analysisMap[d.mission.id],
      'details': {
        'plan': {
          'tool': 'mission',
          'method': 'get',
          'scope': 'content',
          'missionId': d.mission.id,
          'fields': [
            'title',
            'objective',
            'criteria',
            'steps',
            'notes',
            'description',
            'location',
            'why',
          ],
        },
        'records': {
          'tool': 'mission',
          'method': 'get',
          'scope': 'records',
          'missionId': d.mission.id,
          'sections': {
            'execution': d.events.length,
            'failures': d.failures.length,
            'evidence': d.evidence.length,
          },
        },
      },
      'hint': '已返回当前关键事实和摘要；details 指向可按需读取的方案全文、执行历史、失败原因和材料索引。',
    };
  }

  Future<Map<String, Object?>> enhance(
    Map<String, Object?> page, {
    bool includeAnalysis = true,
  }) async {
    final items = (page['items'] as List).cast<Map<String, Object?>>();
    final details = await _details(items);
    final now = DateTime.now().toUtc();
    for (final item in items) {
      final d = details[item['id']];
      if (d == null) continue;
      if (!includeAnalysis) item.clear();
      item.addAll(missionIndexProjection(d, now));
    }
    if (includeAnalysis) {
      await _includeAnalysis(
        AnalysisScope.mission,
        items,
        waitingByMission: {
          for (final entry in details.entries)
            entry.key: entry.value.phase == MissionPhase.evidencePending,
        },
      );
    }
    if (!includeAnalysis) {
      page.remove('references');
      page.remove('scope');
    }
    page['hint'] =
        '已返回本页任务关键事实与摘要；指定 getMission(mission:稳定ID) 获取方案概览和详情入口，nextOffset 继续查询下一页。';
    page['phaseIncluded'] = true;
    page['truncated'] = page['nextOffset'] != null;
    return page;
  }

  @override
  Future<Map<String, Object?>> planningReview({
    required String goalId,
    String? nodeId,
    String? windowStartDate,
    String? windowEndDate,
    int? targetPlannedMinutes,
    int offset = 0,
    int limit = 10,
  }) => db.transaction(() async {
    final goalPage = await _getGoal(goal: goalId, node: nodeId, offset: 0);
    if (goalPage['goal'] == null) {
      return {'state': 'not_found', 'goalId': goalId};
    }
    final goal = Map<String, Object?>.from(goalPage['goal'] as Map);
    final nodeRows = await recordRepository.rows(
      'SELECT id,title,parent_node_id,description FROM goal_nodes '
      'WHERE goal_id=? AND archived_at IS NULL '
      'ORDER BY parent_node_id,order_index,id LIMIT 100',
      [goalId],
    );
    final candidates = await recordRepository.rows(
      'SELECT id FROM missions WHERE goal_id=?'
      '${nodeId == null ? '' : ' AND goal_node_id=?'} ORDER BY id',
      [goalId, ?nodeId],
    );
    // 按 goal/node 取全部任务：分页索引页会把第 21 个及以后任务的 END 事实漏掉。
    final byId = await _details(candidates);
    final analyses = await recordRepository.analyses(
      AnalysisScope.mission,
      [
        for (final detail in byId.values)
          if (detail.endEvent != null) detail.mission.id,
      ],
      waitingByMission: {
        for (final detail in byId.values)
          if (detail.endEvent != null)
            detail.mission.id: detail.phase == MissionPhase.evidencePending,
      },
    );
    final start = windowStartDate ?? _today();
    final end = windowEndDate ?? _windowEnd(start);
    String boundedText(String? value, [int limit = 500]) =>
        value == null || value.length <= limit
        ? value ?? ''
        : value.substring(0, limit);
    final now = DateTime.now().toUtc();
    final effectiveRecords = effectiveExecutionRecordsOf(byId.values, now: now);
    final effectiveByMission = {
      for (final record in effectiveRecords) record.missionId: record,
    };
    final recentEnded = <Map<String, Object?>>[];
    final future = <Map<String, Object?>>[];
    final counts = <String, int>{
      'completed': 0,
      'notCompleted': 0,
      'pendingEvidence': 0,
      'missingAnalysis': 0,
      'staleAnalysis': 0,
    };
    for (final detail in byId.values) {
      final id = detail.mission.id;
      final endEvent = detail.endEvent;
      if (endEvent == null) {
        if (detail.phase != MissionPhase.cancelled &&
            detail.schedule.scheduledDate.compareTo(start) >= 0) {
          future.add({
            'missionId': id,
            'title': detail.mission.title,
            'goalNodeId': detail.mission.goalNodeId,
            'phase': detail.phase.name,
            'scheduledDate': detail.schedule.scheduledDate,
            'timeZone': detail.schedule.timeZone,
            'plannedMinutes': detail.schedule.plannedDurationMinutes,
            'timePolicy': detail.schedule.timePolicy.name,
            if (detail.schedule.fixedStartAt case final fixedStart?)
              'fixedStartAt': fixedStart.toIso8601String(),
            'objective': boundedText(detail.executionPlan.objective, 200),
            'steps': [
              for (final step in detail.executionPlan.steps.take(4))
                boundedText(step, 100),
            ],
            'scheduleRevisionId': detail.schedule.id,
            'adjustable':
                detail.phase == MissionPhase.notStarted &&
                detail.mission.cancelledAt == null,
          });
        }
        continue;
      }
      final record = effectiveByMission[id];
      if (record == null) continue;
      final analysis = analyses[id]!;
      final stales = analysis['stale'] == true;
      final ready = analysis['state'] == 'ready' && !stales;
      // 材料与评价计数只针对已结束任务：未来任务尚未触发分析不代表评价缺失。
      if (detail.phase == MissionPhase.evidencePending) {
        counts['pendingEvidence'] = (counts['pendingEvidence'] ?? 0) + 1;
      }
      if (!ready || analysis['source_version'] == null) {
        final key = stales ? 'staleAnalysis' : 'missingAnalysis';
        counts[key] = counts[key]! + 1;
      }
      // completionReport 只包含“已完成”，复盘需要 END 上的两种实际报告。
      final report = record.report;
      if (report != null) counts[report.name] = counts[report.name]! + 1;
      recentEnded.add({
        'missionId': id,
        'title': detail.mission.title,
        'phase': detail.phase.name,
        'scheduledDate': detail.schedule.scheduledDate,
        'plannedMinutes': record.plannedMinutes,
        'effectiveFocusMinutes': record.effectiveFocusMinutes,
        'pausedMinutes': record.pausedMinutes,
        'pauseCount': record.pauseCount,
        'extensionMinutes': record.extensionMinutes,
        'durationSource': record.durationSource.code,
        'effectiveOccurrenceDate': record.effectiveOccurrenceDate,
        if (record.actualOccurredAt != null)
          'actualOccurredAt': record.actualOccurredAt!.toIso8601String(),
        'endedAt': record.endedAt.toIso8601String(),
        'isRetrospective': record.isRetrospective,
        'hasUserTimeCorrection': record.hasUserTimeCorrection,
        'hasEvidenceCorrection': record.hasEvidenceCorrection,
        'report': report?.name,
        if (record.reportReason != null &&
            record.reportReason!.trim().isNotEmpty)
          'reportReason': boundedText(record.reportReason, 300),
        'waitingForEvidence': analysis['waitingForEvidence'] == true,
        'failureReasons': [
          for (final failure in detail.failures.take(5))
            {
              'category': failure.userReasonCategory,
              'text': boundedText(failure.userReasonText),
            },
        ],
        'evidence': {
          'pending': detail.phase == MissionPhase.evidencePending,
          'currentCount': detail.effectiveEvidence.length,
          'deadlineAt': detail.schedule.evidenceDeadlineAt?.toIso8601String(),
        },
        'analysis': {
          for (final key in const [
            'state',
            'manual',
            'stale',
            'source_version',
            'coverage',
            'created_at',
            'waitingForEvidence',
          ])
            if (analysis.containsKey(key)) key: analysis[key],
          if (analysis['structured'] != null)
            'structured': analysis['structured'],
          'contentPreview': boundedText(analysis['content'] as String?, 800),
        },
        'basisUsable': ready,
        'adjustable': detail.phase == MissionPhase.notStarted,
      });
    }
    recentEnded.sort((a, b) {
      final byDate = (b['effectiveOccurrenceDate'] as String).compareTo(
        a['effectiveOccurrenceDate'] as String,
      );
      if (byDate != 0) return byDate;
      return (b['endedAt'] as String).compareTo(a['endedAt'] as String);
    });
    final page = recentEnded.skip(offset).take(limit).toList();
    if (offset == 0) {
      for (final item in page.take(3)) {
        final detail = byId[item['missionId']];
        if (detail == null || detail.effectiveEvidence.isEmpty) continue;
        item['evidencePreview'] = [
          for (final evidence in detail.effectiveEvidence.take(3))
            {
              'type': evidence.type.name,
              if (evidence.content != null &&
                  evidence.content!.trim().isNotEmpty)
                'text': boundedText(evidence.content!.trim(), 400),
              if (evidence.attachmentFileName != null)
                'file': evidence.attachmentFileName,
            },
        ];
      }
    }
    final nextOffset = offset + page.length < recentEnded.length
        ? offset + page.length
        : null;
    future.sort(
      (a, b) => (a['scheduledDate'] as String).compareTo(
        b['scheduledDate'] as String,
      ),
    );
    final resolvedTargetMinutes =
        targetPlannedMinutes ??
        (future.isNotEmpty ? future.first['plannedMinutes'] as int? : null);
    final durationEstimate = summarizeDurationSamples(
      effectiveRecords,
      goalId: goalId,
      targetPlannedMinutes: resolvedTargetMinutes,
    );
    final durationByWorkload = summarizeDurationByWorkload(
      effectiveRecords,
      goalId: goalId,
    );
    return {
      'goal': {
        'id': goal['id'],
        'title': goal['title'],
        'status': goal['status'],
      },
      'nodes': [
        for (final node in nodeRows)
          {
            'id': node['id'],
            'title': node['title'],
            'parentNodeId': node['parent_node_id'],
            if (node['description'] is String &&
                (node['description'] as String).trim().isNotEmpty)
              'description': boundedText(
                (node['description'] as String).trim(),
                300,
              ),
          },
      ],
      'window': {
        'startDate': start,
        'endDate': end,
        'timeZone': defaultScheduleTimeZone,
      },
      'recentEnded': {
        'total': recentEnded.length,
        'offset': offset,
        'items': page,
        'nextOffset': nextOffset,
        'truncated': nextOffset != null,
      },
      'future': {
        'total': future.length,
        'items': future.take(30).toList(),
        'truncated': future.length > 30,
      },
      'goalDurationEstimate': {
        ...durationEstimate.toJson(),
        'targetPlannedMinutes': ?resolvedTargetMinutes,
      },
      if (durationByWorkload.isNotEmpty)
        'goalDurationByWorkload': {
          for (final entry in durationByWorkload.entries)
            entry.key: entry.value.toJson(),
        },
      'counts': counts,
      'hint':
          '只读；按实际发生日期与 END 时间倒序；未知耗时为 null（不按 0 计算）；评价缺失、待补材料或过期时依据不足，不能编造评价。',
    };
  });

  String _windowEnd(String start) {
    final parts = start.split('-').map(int.parse).toList();
    final local = tz.TZDateTime(
      tz.getLocation(defaultScheduleTimeZone),
      parts[0],
      parts[1],
      parts[2] + 6,
    );
    return calendarDate(local);
  }

  String _today() {
    final d = tz.TZDateTime.from(
      DateTime.now(),
      tz.getLocation(defaultScheduleTimeZone),
    );
    return calendarDate(d);
  }

  @override
  Future<Map<String, Object?>> getSchedule({String? date, int offset = 0}) =>
      db.transaction(() async {
        final day = date ?? _today();
        final page = await taskReader.missions(date: day, offset: offset);
        final items = page['items'] as List;
        final byId = await _details(items.cast<Map<String, Object?>>());
        return {
          'date': day,
          'total': page['total'],
          'offset': offset,
          if (page['nextOffset'] != null) 'nextOffset': page['nextOffset'],
          'items': [
            for (final item in items)
              if (byId[(item as Map)['id']] case final detail?)
                {
                  'id': detail.mission.id,
                  'title': String.fromCharCodes(
                    detail.mission.title.runes.take(120),
                  ),
                  'location': detail.mission.location,
                  'phase': detail.phase.name,
                  if (detail.schedule.fixedStartAt case final start?)
                    'fixedStartAt': start.toIso8601String(),
                  if (detail.schedule.timeZone != defaultScheduleTimeZone)
                    'timeZone': detail.schedule.timeZone,
                  'plannedMinutes': detail.schedule.plannedDurationMinutes,
                },
          ],
        };
      });
}
