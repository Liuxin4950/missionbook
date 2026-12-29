import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_evaluation.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../../domain/entities/record_entities.dart';
import '../local/database_schema_helpers.dart';
import 'dart:convert';
import 'dart:math';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../../application/analysis/analysis_service.dart';
import '../../domain/entities/mission_entities.dart';
import '../local/app_database.dart';
import '../repositories/drift_record_repository.dart';
import '../repositories/drift_mission_repository.dart';

class DriftAnalysisStore implements AnalysisStore {
  DriftAnalysisStore(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      records = DriftRecordRepository(db, clock: clock);
  final AppDatabase db;
  final DateTime Function() _clock;
  final DriftRecordRepository records;
  @override
  Future<void> recover() async {
    await db.customStatement(
      "UPDATE analysis_jobs SET status=CASE WHEN status='manual_running' THEN 'manual_pending' ELSE 'pending' END WHERE status IN ('running','manual_running')",
    );
  }

  @override
  Future<void> resumeBlocked() async {
    await db.customStatement(
      "UPDATE analysis_jobs SET status=CASE WHEN status='manual_blocked' THEN 'manual_pending' ELSE 'pending' END,attempts=0,available_at=0,error=NULL WHERE status IN ('blocked','manual_blocked')",
    );
  }

  @override
  Future<AnalysisWork?> claim({
    Set<AnalysisScope>? automaticScopes,
  }) => db.transaction(() async {
    await records.lock();
    final now = _clock().millisecondsSinceEpoch;
    final rows = await records.rows(
      "SELECT * FROM analysis_jobs WHERE scope!='record' AND ((status IN ('pending','failed') AND ${automaticScopes == null
          ? '1=1'
          : automaticScopes.isEmpty
          ? '0=1'
          : 'scope IN (${List.filled(automaticScopes.length, '?').join(',')})'}) OR status IN ('manual_pending','manual_failed')) AND attempts<5 AND available_at<=? AND (scope!='mission' OR EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=analysis_jobs.target_id AND e.type='END')) ORDER BY CASE scope WHEN 'mission' THEN 0 WHEN 'node' THEN 1 WHEN 'goal' THEN 2 ELSE 3 END, available_at",
      [...?automaticScopes?.map((scope) => scope.name), now],
    );
    final missionsRepo = DriftMissionRepository(db);
    for (final r in rows) {
      final scope = AnalysisScope.parse(r['scope'] as String);
      final targetId = r['target_id'] as String;
      final manual = (r['status'] as String).startsWith('manual_');
      // 自动验收先等必选/待补材料提交完成，避免在 evidencePending 阶段过早评价或阻塞后续任务。
      if (!manual && scope == AnalysisScope.mission) {
        final detail = await missionsRepo.findDetail(targetId);
        if (detail != null && detail.phase == MissionPhase.evidencePending) {
          continue;
        }
      }
      await db.customStatement(
        'UPDATE analysis_jobs SET status=? WHERE scope=? AND target_id=?',
        [manual ? 'manual_running' : 'running', scope.name, targetId],
      );
      return AnalysisWork(
        scope,
        targetId,
        r['source_version'] as int,
        r['closing'] == 1,
        r['attempts'] as int,
        manual,
      );
    }
    return null;
  });
  @override
  Future<AnalysisInput> input(AnalysisWork w) async {
    if (w.scope == AnalysisScope.mission) {
      final d = await DriftMissionRepository(db).findDetail(w.id);
      if (d == null) {
        await _discardMissingTarget(w);
        throw const AnalysisUnavailable('任务已删除，已跳过本次分析');
      }
      final items = <Map<String, Object?>>[
        for (final e in d.effectiveEvidence)
          {
            'id': e.id,
            'scope': 'mission',
            'version': e.submittedAt.millisecondsSinceEpoch,
            'state': 'snapshot',
            'type': e.type.name,
            'content': e.content?.substring(
              0,
              min(8000, e.content?.length ?? 0),
            ),
            'contentTruncated': (e.content?.length ?? 0) > 8000,
            'attachmentFileName': e.attachmentFileName,
            'attachmentStorageKey': e.attachmentStorageKey,
            'capturedAt': e.capturedAt?.toIso8601String(),
            'submittedAt': e.submittedAt.toIso8601String(),
            'supersedesId': e.supersedesEvidenceId,
          },
      ];
      final events = d.events
          .map(
            (e) => {
              'id': e.id,
              'type': e.type.name,
              'occurredAt': e.occurredAt.toIso8601String(),
              'report': e.userReportedResult?.name,
              'retrospective': e.isRetrospective,
              'basis': e.reason,
            },
          )
          .toList();
      return AnalysisInput(
        {
          'id': d.mission.id,
          'title': d.mission.title,
          if (d.ownershipInfo case final owner?) ...{
            'goalId': owner.goal.id,
            'goalTitle': owner.goal.title,
            'goalStatus': owner.goal.status.name,
            'nodePath': owner.label,
          },
          'policy': d.mission.verificationPolicy.name,
          'evidencePending': d.phase == MissionPhase.evidencePending,
          'objective': d.executionPlan.objective,
          'steps': d.executionPlan.steps,
          'criteria': d.executionPlan.verificationCriteria,
          'deadline': d.schedule.evidenceDeadlineAt?.toIso8601String(),
          'phase': d.phase.name,
          'events': events.length <= 100
              ? events
              : [...events.take(99), events.last],
          'eventCount': events.length,
          'eventsTruncated': events.length > 100,
          'failures': d.failures
              .map(
                (f) => {
                  'id': f.id,
                  'trigger': f.trigger,
                  'occurredAt': f.occurredAt.toIso8601String(),
                  'category': f.userReasonCategory,
                  'text': f.userReasonText,
                },
              )
              .toList(),
          'userTime': d.effectiveUserReport == null
              ? null
              : {
                  'date': d.effectiveUserReport!.occurrenceDate,
                  'start': d.effectiveUserReport!.actualStart
                      ?.toIso8601String(),
                  'end': d.effectiveUserReport!.actualEnd?.toIso8601String(),
                  'basis': d.effectiveUserReport!.basis,
                },
          'materialCount': d.effectiveEvidence.length,
        },
        items,
        images: [
          for (final e in d.effectiveEvidence)
            if (e.type == ContentType.image && e.attachmentStorageKey != null)
              AnalysisImage(
                materialId: e.id,
                storageKey: e.attachmentStorageKey!,
                mime: e.attachmentMimeType,
              ),
        ],
      );
    }
    final node = w.scope == AnalysisScope.node;
    final facts = (await records.rows(
      'SELECT * FROM ${node ? 'goal_nodes' : 'goals'} WHERE id=?',
      [w.id],
    )).firstOrNull;
    if (facts == null) {
      await _discardMissingTarget(w);
      throw AnalysisUnavailable(node ? '节点已删除，已跳过本次分析' : '目标已删除，已跳过本次分析');
    }
    final scope = node
        ? 'm.goal_node_id=?'
        : 'm.goal_id=? AND m.goal_node_id IS NULL';
    final allMissionCount =
        (await records.rows('SELECT COUNT(*) n FROM missions m WHERE $scope', [
              w.id,
            ])).single['n']
            as int;
    final meaningful = await records.rows(
      "SELECT m.id FROM missions m WHERE $scope AND (EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=m.id AND e.type='END') OR EXISTS(SELECT 1 FROM analysis_versions v WHERE v.scope='mission' AND v.target_id=m.id))",
      [w.id],
    );
    facts['directMissionCount'] = allMissionCount;
    facts['missionsWithoutReviewFacts'] = allMissionCount - meaningful.length;
    final nodes = await records.rows(
      node
          ? 'SELECT id FROM goal_nodes WHERE parent_node_id=?'
          : 'SELECT id FROM goal_nodes WHERE goal_id=? AND parent_node_id IS NULL',
      [w.id],
    );
    final items = <Map<String, Object?>>[];
    for (final group in [
      (meaningful, AnalysisScope.mission),
      (nodes, AnalysisScope.node),
    ]) {
      items.addAll(
        await _children(
          group.$2,
          group.$1.map((row) => row['id'] as String).toList(),
        ),
      );
    }
    return AnalysisInput(facts, items);
  }

  /// claim 后目标被删除时回收本次任务；不把目标缺失当成模型/网络失败重试。
  Future<void> _discardMissingTarget(AnalysisWork w) async {
    await db.customStatement(
      'DELETE FROM analysis_jobs WHERE scope=? AND target_id=? AND source_version=? AND status=?',
      [w.scope.name, w.id, w.version, w.manual ? 'manual_running' : 'running'],
    );
  }

  /// 批量读取同一层级的摘要和展示事实，避免每个子项触发三次 SQL。
  Future<List<Map<String, Object?>>> _children(
    AnalysisScope scope,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return const [];
    final table = switch (scope) {
      AnalysisScope.mission => 'missions',
      AnalysisScope.node => 'goal_nodes',
      _ => throw ArgumentError.value(scope, 'scope', '不支持的子摘要范围'),
    };
    final facts = switch (scope) {
      AnalysisScope.mission =>
        ',x.title,(SELECT user_reported_result FROM execution_events e WHERE e.mission_id=x.id AND e.type=\'END\') userReportedResult,(SELECT COUNT(*) FROM evidence_records e WHERE e.mission_id=x.id AND NOT EXISTS(SELECT 1 FROM evidence_records n WHERE n.supersedes_evidence_id=e.id)) materialCount',
      AnalysisScope.node => ',x.title,x.archived_at',
      _ => '',
    };
    final result = <Map<String, Object?>>[];
    // 保持低于常见 SQLite 绑定参数上限，也不让单条语句过长。
    for (var offset = 0; offset < ids.length; offset += 400) {
      final page = ids.sublist(offset, min(offset + 400, ids.length));
      final rows = await records.rows(
        '''SELECT x.id $facts,
                  j.status AS job_status,j.source_version AS job_source_version,
                  j.error AS job_error,
                  v.content AS version_content,
                  v.source_version AS version_source_version,
                  v.coverage AS version_coverage,
                  v.created_at AS version_created_at,
                  v.closing AS version_closing
           FROM $table x
           LEFT JOIN analysis_jobs j
             ON j.scope=? AND j.target_id=x.id
           LEFT JOIN analysis_versions v ON v.id=(
             SELECT av.id FROM analysis_versions av
             WHERE av.scope=? AND av.target_id=x.id
             ORDER BY av.source_version DESC,av.created_at DESC,av.id DESC LIMIT 1
           )
           WHERE x.id IN (${List.filled(page.length, '?').join(',')})''',
        [scope.name, scope.name, ...page],
      );
      for (final row in rows) {
        final status = row['job_status'] as String?;
        final jobVersion = row['job_source_version'] as int?;
        final version = row['version_source_version'] as int?;
        final summary = <String, Object?>{
          'state': status == null
              ? 'not_requested'
              : status.replaceFirst('manual_', ''),
          'manual': status?.startsWith('manual_') ?? false,
          if (status != null) 'error': row['job_error'],
          if (version != null) ...{
            'content': row['version_content'],
            'source_version': version,
            'coverage': row['version_coverage'],
            'created_at': row['version_created_at'],
            'closing': row['version_closing'],
          },
          'stale':
              version != null && jobVersion != null && version != jobVersion,
        };
        final index = switch (scope) {
          AnalysisScope.mission => <String, Object?>{
            'id': row['id'],
            'title': row['title'],
            'userReportedResult': row['userReportedResult'],
            'materialCount': row['materialCount'],
          },
          AnalysisScope.node => <String, Object?>{
            'id': row['id'],
            'title': row['title'],
            'archived_at': row['archived_at'],
          },
          _ => const <String, Object?>{},
        };
        result.add({
          'id': row['id'],
          'scope': scope.name,
          'version': version,
          'facts': index,
          ...summary,
        });
      }
    }
    return result;
  }

  @override
  Future<bool> publish(
    AnalysisWork w,
    String content,
    List<Map<String, Object?>> sources,
    int coverage, {
    String? structuredJson,
  }) => db.transaction(() async {
    await records.lock();
    final rows = await records.rows(
      'SELECT source_version,status FROM analysis_jobs WHERE scope=? AND target_id=?',
      [w.scope.name, w.id],
    );
    if (rows.isEmpty ||
        rows.single['source_version'] != w.version ||
        rows.single['status'] != (w.manual ? 'manual_running' : 'running')) {
      return false;
    }
    MissionDetail? missionDetail;
    if (w.scope == AnalysisScope.mission) {
      missionDetail = await DriftMissionRepository(db).findDetail(w.id);
      if (missionDetail == null || missionDetail.endEvent == null) {
        return false;
      }
      if (structuredJson != null &&
          MissionEvaluation.tryParse(structuredJson) == null) {
        throw const FormatException('结构化任务评价 JSON 无效');
      }
    }
    final now = _clock().millisecondsSinceEpoch;
    await db
        .into(db.analysisVersions)
        .insert(
          AnalysisVersionsCompanion.insert(
            id: const Uuid().v4(),
            scope: w.scope.name,
            targetId: w.id,
            sourceVersion: w.version,
            content: content,
            sourcesJson: jsonEncode(sources),
            coverage: coverage,
            structuredJson: Value(structuredJson),
            createdAt: now,
            closing: Value(w.closing),
          ),
        );
    await db.customStatement(
      "UPDATE analysis_jobs SET status='ready',error=NULL,closing=0 WHERE scope=? AND target_id=?",
      [w.scope.name, w.id],
    );
    if (missionDetail != null) {
      await db.customStatement(
        "UPDATE assistant_skill_applications "
        "SET outcome_status='invalidated', "
        "outcome_note='关联任务材料或评价已更新，原结论已失效，待重新检验' "
        "WHERE mission_id=? AND outcome_status IN ('effective','ineffective') "
        'AND (evaluation_version IS NULL OR evaluation_version<>?)',
        [w.id, w.version],
      );
    }
    await parents(w.scope, w.id);
    if (missionDetail != null) {
      await _enqueueProactiveReview(missionDetail, w.version, now);
    }
    return true;
  });

  /// 与任务评价同事务落盘主动复查待办；进程在提交后退出也不会丢失复查。
  Future<void> _enqueueProactiveReview(
    MissionDetail detail,
    int analysisVersion,
    int now,
  ) async {
    final end = detail.endEvent!;
    final blocked =
        detail.failures.isNotEmpty ||
        end.userReportedResult == UserReportedResult.notCompleted;
    final goalId = detail.mission.goalId;
    const defaultLifetimeMs = 72 * 60 * 60 * 1000;
    const undoCondition =
        "NOT (coalesce(question,'') LIKE '已自动调整后续排期：%' AND coalesce(quick_replies_json,'')='[\"撤销本次调整\"]')";

    if (goalId != null && goalId.trim().isNotEmpty) {
      final goalRows = await records.rows(
        '''SELECT g.status, g.updated_at,
                  EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || g.id) AS archived
           FROM goals g WHERE g.id=?''',
        [goalId],
      );
      if (goalRows.isEmpty) return;
      final goalStatus = goalRows.single['status'] as String?;
      final archived = goalRows.single['archived'] == 1;
      if (goalStatus != 'ACTIVE' || archived) {
        // 目标已暂停、已达成、已放弃或已归档：停止主动推进并失效旧待办。
        await db.customStatement(
          "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
          "WHERE goal_id=? AND status IN ('pending','generating','ready','seen','failed') "
          'AND $undoCondition',
          [now, goalId],
        );
        return;
      }

      final kind = blocked ? ProactiveInboxKind.recover : ProactiveInboxKind.plan;
      final goalUpdatedAt = goalRows.single['updated_at'] as int;
      final existingPending = await records.rows(
        "SELECT id, kind, context_json FROM $proactiveInboxTableName "
        "WHERE goal_id=? AND status='pending' "
        "AND CASE WHEN json_valid(context_json) THEN json_extract(context_json, '\$.reviewType') ELSE NULL END='goal_review' "
        'ORDER BY created_at DESC LIMIT 1',
        [goalId],
      );
      if (existingPending.isNotEmpty) {
        final row = existingPending.single;
        final existingId = row['id'] as String;
        final existingKind = ProactiveInboxKind.parse(row['kind'] as String);
        final mergedKind =
            (existingKind == ProactiveInboxKind.recover || blocked)
            ? ProactiveInboxKind.recover
            : ProactiveInboxKind.plan;
        final context = _decodeContextMap(row['context_json']);
        final bound = <String, int>{};
        final rawBound = context['boundAnalysisVersions'];
        if (rawBound is Map) {
          for (final entry in rawBound.entries) {
            final boundMissionId = entry.key.toString();
            final boundVersion = entry.value;
            if (boundVersion is! int) continue;
            // 合并入箱前剔除已经因更正/撤销而失效的旧任务版本，避免污染新复查。
            final check = await records.rows(
              '''SELECT
                   EXISTS (SELECT 1 FROM missions m WHERE m.id=? AND m.cancelled_at IS NULL) AS mission_exists,
                   EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id=? AND e.type='END') AS has_end,
                   j.source_version AS job_version,
                   j.status AS job_status
                 FROM (SELECT 1) AS _seed
                 LEFT JOIN analysis_jobs j ON j.scope='mission' AND j.target_id=?''',
              [boundMissionId, boundMissionId, boundMissionId],
            );
            final r = check.single;
            if (r['mission_exists'] == 1 &&
                r['has_end'] == 1 &&
                r['job_version'] == boundVersion &&
                (r['job_status'] == 'ready' ||
                    r['job_status'] == 'manual_ready')) {
              bound[boundMissionId] = boundVersion;
            }
          }
        }
        bound[detail.mission.id] = analysisVersion;
        final updatedContext = jsonEncode({
          'reviewType': 'goal_review',
          'goalId': goalId,
          'latestMissionId': detail.mission.id,
          'boundAnalysisVersions': bound,
          'goalUpdatedAt': goalUpdatedAt,
        });
        await db.customStatement(
          'UPDATE $proactiveInboxTableName '
          'SET kind=?, mission_id=?, analysis_version=?, context_json=?, updated_at=? '
          'WHERE id=?',
          [
            mergedKind.code,
            detail.mission.id,
            analysisVersion,
            updatedContext,
            now,
            existingId,
          ],
        );
        return;
      }

      // 已有新作答评价发布时，立即取消该目标下冗余的待执行定时检查，提前进入复查。
      await db.customStatement(
        "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
        "WHERE goal_id=? AND kind='check_in' AND status IN ('pending','failed') "
        'AND $undoCondition',
        [now, goalId],
      );

      // 旧版本目标复查若正在生成或已展示，新评价发布后立即让其失效，避免重复打扰。
      await db.customStatement(
        "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
        "WHERE goal_id=? AND status IN ('generating','ready','seen','failed') "
        "AND CASE WHEN json_valid(context_json) THEN json_extract(context_json, '\$.reviewType') ELSE NULL END='goal_review' "
        'AND $undoCondition',
        [now, goalId],
      );

      final id = 'goal-review:$goalId:${detail.mission.id}:$analysisVersion';
      final contextJson = jsonEncode({
        'reviewType': 'goal_review',
        'goalId': goalId,
        'latestMissionId': detail.mission.id,
        'boundAnalysisVersions': {detail.mission.id: analysisVersion},
        'goalUpdatedAt': goalUpdatedAt,
      });
      await db.customStatement(
        'INSERT INTO $proactiveInboxTableName '
        '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
        'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
        'available_at, created_at, updated_at, expires_at, consumed_at) '
        "VALUES (?,?,?,?,?,?,'pending',NULL,NULL,NULL,?,NULL,0,0,?,?,?,NULL) "
        'ON CONFLICT(dedupe_key) DO NOTHING',
        [
          id,
          kind.code,
          detail.mission.id,
          goalId,
          analysisVersion,
          id,
          contextJson,
          now,
          now,
          now + defaultLifetimeMs,
        ],
      );
      return;
    }

    // 独立任务：不虚构目标，保留任务级复盘/恢复。
    final kind = blocked ? ProactiveInboxKind.recover : ProactiveInboxKind.review;
    await db.customStatement(
      "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
      "WHERE mission_id=? AND goal_id IS NULL AND analysis_version<? "
      "AND status IN ('pending','generating','ready','seen','failed') "
      "AND CASE WHEN json_valid(context_json) THEN json_extract(context_json, '\$.reviewType') ELSE NULL END='mission_review' "
      'AND $undoCondition',
      [now, detail.mission.id, analysisVersion],
    );
    final dedupeKey = '${detail.mission.id}:$analysisVersion';
    final id = '$dedupeKey:${kind.code}';
    final contextJson = jsonEncode({
      'reviewType': 'mission_review',
      'boundAnalysisVersions': {detail.mission.id: analysisVersion},
    });
    await db.customStatement(
      'INSERT INTO $proactiveInboxTableName '
      '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,NULL,?,?,'pending',NULL,NULL,NULL,?,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      [
        id,
        kind.code,
        detail.mission.id,
        analysisVersion,
        dedupeKey,
        contextJson,
        now,
        now,
        now + defaultLifetimeMs,
      ],
    );
  }

  static Map<String, Object?> _decodeContextMap(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : const {};
    } on FormatException {
      return const {};
    }
  }
  Future<void> parents(AnalysisScope scope, String id) async {
    List<Map<String, Object?>> targets = [];
    if (scope == AnalysisScope.mission) {
      targets = await records.rows(
        "SELECT 'node' scope,goal_node_id id FROM missions WHERE id=? AND goal_node_id IS NOT NULL UNION SELECT 'goal',goal_id FROM missions WHERE id=? AND goal_id IS NOT NULL",
        [id, id],
      );
    } else if (scope == AnalysisScope.node) {
      targets = await records.rows(
        "SELECT 'node' scope,parent_node_id id FROM goal_nodes WHERE id=? AND parent_node_id IS NOT NULL UNION SELECT 'goal',goal_id FROM goal_nodes WHERE id=?",
        [id, id],
      );
    }
    for (final t in targets) {
      await retry(
        AnalysisScope.parse(t['scope'] as String),
        t['id'] as String,
        manual: false,
      );
    }
  }

  @override
  Future<void> fail(
    AnalysisWork w,
    String message, {
    bool blocked = false,
    bool interrupted = false,
  }) async {
    final next = _clock()
        .add(
          Duration(
            seconds: interrupted ? 5 : 30 * pow(2, min(5, w.attempts)).toInt(),
          ),
        )
        .millisecondsSinceEpoch;
    await db.customStatement(
      'UPDATE analysis_jobs SET status=?,error=?,attempts=attempts+?,available_at=? WHERE scope=? AND target_id=? AND source_version=? AND status=?',
      [
        '${w.manual ? 'manual_' : ''}${blocked
            ? 'blocked'
            : interrupted
            ? 'pending'
            : 'failed'}',
        message,
        interrupted ? 0 : 1,
        next,
        w.scope.name,
        w.id,
        w.version,
        w.manual ? 'manual_running' : 'running',
      ],
    );
  }

  @override
  Future<void> retry(
    AnalysisScope scope,
    String id, {
    bool closing = false,
    bool manual = true,
    String? operationId,
  }) => records.command(
    operationId,
    'analysis_retry',
    id,
    {'scope': scope.name, 'closing': closing},
    {'queued': true},
    () => _retry(scope, id, closing: closing, manual: manual),
  );
  Future<void> _retry(
    AnalysisScope scope,
    String id, {
    bool closing = false,
    bool manual = true,
  }) async {
    await db.customStatement(
      "INSERT INTO analysis_jobs(scope,target_id,source_version,status,attempts,available_at,closing) VALUES(?,?,1,?,0,0,?) ON CONFLICT(scope,target_id) DO UPDATE SET source_version=source_version+1,status=excluded.status,attempts=0,available_at=0,error=NULL,closing=MAX(closing,excluded.closing)",
      [scope.name, id, manual ? 'manual_pending' : 'pending', closing ? 1 : 0],
    );
  }
}
