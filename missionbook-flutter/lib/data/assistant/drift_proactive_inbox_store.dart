import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../../domain/rules/interaction_rules.dart';
import '../local/app_database.dart';
import '../repositories/drift_assistant_knowledge_repository.dart';
import '../local/database_schema_helpers.dart';

/// 主动待办队列的 SQLite 实现；全部走原生 SQL，不依赖生成的表行类型。
class DriftProactiveInboxStore implements ProactiveInboxStore {
  DriftProactiveInboxStore(this.db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  final AppDatabase db;

  static const _columns =
      'id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at';

  static const _maxTextLength = 500;
  static const _maxQuickReplies = 3;
  static const _maxQuickReplyLength = 80;
  static const _maxDraftPlanBytes = 16384;
  static const _defaultLifetimeMs = 72 * 60 * 60 * 1000;

  static const _expirableStatuses =
      "'pending','generating','ready','seen','failed'";

  final _changes = StreamController<void>.broadcast();
  bool _closed = false;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> upsert(ProactiveInboxDraft draft, {required int now}) async {
    _validateDraft(draft);
    final expiresAt = draft.expiresAt ?? now + _defaultLifetimeMs;
    final inserted = await db.customUpdate(
      'INSERT INTO $proactiveInboxTableName '
      '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,?,?,?,'pending',?,?,?,?,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      variables: [
        Variable.withString(draft.id),
        Variable.withString(draft.kind.code),
        Variable<String>(draft.missionId),
        Variable<String>(draft.goalId),
        Variable.withInt(draft.analysisVersion),
        Variable.withString(draft.dedupeKey),
        Variable<String>(draft.question),
        Variable<String>(draft.quickRepliesJson),
        Variable<String>(draft.draftPlanJson),
        Variable<String>(draft.contextJson),
        Variable.withInt(now),
        Variable.withInt(now),
        Variable.withInt(expiresAt),
      ],
    );
    if (inserted > 0) _notify();
  }

  @override
  Future<void> publishReady(
    ProactiveInboxDraft draft, {
    required String question,
    required String quickRepliesJson,
    required int now,
  }) async {
    _validateDraft(draft);
    _validateText(question, 'question');
    _validateQuickRepliesJson(quickRepliesJson);
    final expiresAt = draft.expiresAt ?? now + _defaultLifetimeMs;
    final inserted = await db.customUpdate(
      'INSERT INTO $proactiveInboxTableName '
      '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,?,?,?,'ready',?,?,NULL,?,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      variables: [
        Variable.withString(draft.id),
        Variable.withString(draft.kind.code),
        Variable<String>(draft.missionId),
        Variable<String>(draft.goalId),
        Variable.withInt(draft.analysisVersion),
        Variable.withString(draft.dedupeKey),
        Variable.withString(question),
        Variable.withString(quickRepliesJson),
        Variable<String>(draft.contextJson),
        Variable.withInt(now),
        Variable.withInt(now),
        Variable.withInt(expiresAt),
      ],
    );
    if (inserted > 0) _notify();
  }

  @override
  Future<ProactiveInboxItem?> findById(String id) => _findById(id);

  @override
  Future<ProactiveInboxItem?> findByDedupeKey(String dedupeKey) async {
    final row = await db
        .customSelect(
          'SELECT $_columns FROM $proactiveInboxTableName WHERE dedupe_key=?',
          variables: [Variable.withString(dedupeKey)],
        )
        .getSingleOrNull();
    return row == null ? null : _item(row);
  }

  @override
  Future<List<ProactiveInboxItem>> list({
    Set<ProactiveInboxStatus>? statuses,
  }) async {
    final filter = statuses == null
        ? ''
        : statuses.isEmpty
        ? ' WHERE 0=1'
        : ' WHERE status IN (${List.filled(statuses.length, '?').join(',')})';
    final rows = await db
        .customSelect(
          'SELECT $_columns FROM $proactiveInboxTableName$filter '
          'ORDER BY created_at ASC, id ASC',
          variables: [
            if (statuses != null)
              for (final status in statuses) Variable.withString(status.name),
          ],
        )
        .get();
    return [for (final row in rows) _item(row)];
  }

  @override
  Future<ProactiveInboxItem?> claimNext({
    required int now,
    bool reviewsOnly = false,
  }) async {
    var mutated = false;
    final item = await db.transaction(() async {
      final kindFilter = reviewsOnly
          ? "AND CASE WHEN json_valid(context_json) THEN json_extract(context_json, '\$.reviewType') END IN ('goal_review','mission_review') "
          : '';
      while (true) {
        final row = await db
            .customSelect(
              'SELECT $_columns FROM $proactiveInboxTableName '
              'WHERE status=? AND available_at<=? $kindFilter '
              'AND (expires_at IS NULL OR expires_at>?) '
              "ORDER BY CASE kind WHEN 'recover' THEN 0 WHEN 'review' THEN 1 "
              'ELSE 2 END, created_at ASC, id ASC LIMIT 1',
              variables: [
                Variable.withString(ProactiveInboxStatus.pending.name),
                Variable.withInt(now),
                Variable.withInt(now),
              ],
            )
            .getSingleOrNull();
        if (row == null) return null;
        final candidate = _item(row);
        final check = await _evaluateContext(
          goalId: candidate.goalId,
          missionId: candidate.missionId,
          context: candidate.context,
          itemId: candidate.id,
          analysisVersion: candidate.analysisVersion,
          now: now,
        );
        if (!check.goalOk) {
          await db.customUpdate(
            'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
            'WHERE id=? AND status=?',
            variables: [
              Variable.withString(ProactiveInboxStatus.expired.name),
              Variable.withInt(now),
              Variable.withString(candidate.id),
              Variable.withString(ProactiveInboxStatus.pending.name),
            ],
          );
          mutated = true;
          continue;
        }
        if (check.hasBoundVersions) {
          if (check.validBound.isEmpty) {
            await db.customUpdate(
              'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
              'WHERE id=? AND status=?',
              variables: [
                Variable.withString(ProactiveInboxStatus.expired.name),
                Variable.withInt(now),
                Variable.withString(candidate.id),
                Variable.withString(ProactiveInboxStatus.pending.name),
              ],
            );
            mutated = true;
            continue;
          }
          if (check.staleBound.isNotEmpty || !check.goalVersionMatches) {
            if (_isGoalReview(candidate)) {
              await _refreshPendingGoalReview(
                candidate,
                validBound: check.validBound,
                goalUpdatedAt: check.currentGoalUpdatedAt,
                now: now,
              );
              mutated = true;
            } else {
              await db.customUpdate(
                'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
                'WHERE id=? AND status=?',
                variables: [
                  Variable.withString(ProactiveInboxStatus.expired.name),
                  Variable.withInt(now),
                  Variable.withString(candidate.id),
                  Variable.withString(ProactiveInboxStatus.pending.name),
                ],
              );
              mutated = true;
              continue;
            }
          }
        } else if (!check.missionOk) {
          await db.customUpdate(
            'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
            'WHERE id=? AND status=?',
            variables: [
              Variable.withString(ProactiveInboxStatus.expired.name),
              Variable.withInt(now),
              Variable.withString(candidate.id),
              Variable.withString(ProactiveInboxStatus.pending.name),
            ],
          );
          mutated = true;
          continue;
        } else if (!check.goalVersionMatches &&
            candidate.kind == ProactiveInboxKind.checkIn) {
          await _refreshPendingGoalCheckIn(
            candidate,
            goalUpdatedAt: check.currentGoalUpdatedAt,
            now: now,
          );
          mutated = true;
        }
        final changed = await db.customUpdate(
          'UPDATE $proactiveInboxTableName '
          'SET status=?, attempts=attempts+1, updated_at=? '
          'WHERE id=? AND status=?',
          variables: [
            Variable.withString(ProactiveInboxStatus.generating.name),
            Variable.withInt(now),
            Variable.withString(candidate.id),
            Variable.withString(ProactiveInboxStatus.pending.name),
          ],
        );
        if (changed == 0) return null;
        mutated = true;
        return _findById(candidate.id);
      }
    });
    if (mutated) _notify();
    return item;
  }

  @override
  Future<void> markSeen(String id, {required int now}) => _transition(
    id,
    now: now,
    to: ProactiveInboxStatus.seen,
    allowedFrom: const {ProactiveInboxStatus.ready},
    sameStateOk: true,
  );

  @override
  Future<void> consume(String id, {required int now}) => _transition(
    id,
    now: now,
    to: ProactiveInboxStatus.consumed,
    allowedFrom: const {ProactiveInboxStatus.ready, ProactiveInboxStatus.seen},
    sameStateOk: true,
  );

  @override
  Future<void> dismiss(String id, {required int now}) => _transition(
    id,
    now: now,
    to: ProactiveInboxStatus.dismissed,
    allowedFrom: const {
      ProactiveInboxStatus.pending,
      ProactiveInboxStatus.ready,
      ProactiveInboxStatus.seen,
      ProactiveInboxStatus.failed,
    },
    sameStateOk: true,
  );

  @override
  Future<bool> dismissIfCurrent(
    String id,
    String requestVersion, {
    required int now,
  }) async {
    final dismissed = await db.transaction(() async {
      final row = await db
          .customSelect(
            'SELECT $_columns FROM $proactiveInboxTableName WHERE id=?',
            variables: [Variable.withString(id)],
          )
          .getSingleOrNull();
      if (row == null) return false;
      final item = _item(row);
      if (item.isTerminal ||
          proactiveInteractionRequest(item).version != requestVersion ||
          !const {
            ProactiveInboxStatus.pending,
            ProactiveInboxStatus.ready,
            ProactiveInboxStatus.seen,
            ProactiveInboxStatus.failed,
          }.contains(item.status)) {
        return false;
      }
      await db.customUpdate(
        'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
        'WHERE id=? AND status=?',
        variables: [
          Variable.withString(ProactiveInboxStatus.dismissed.name),
          Variable.withInt(now),
          Variable.withString(id),
          Variable.withString(item.status.name),
        ],
      );
      return true;
    });
    if (dismissed) _notify();
    return dismissed;
  }

  @override
  Future<void> completeGeneration(
    String id, {
    required String question,
    required String quickRepliesJson,
    String? draftPlanJson,
    String? contextJson,
    required int now,
  }) {
    _validateText(question, 'question');
    _validateQuickRepliesJson(quickRepliesJson);
    if (draftPlanJson != null) _validateDraftPlanJson(draftPlanJson);
    if (contextJson != null) _validateDraftPlanJson(contextJson);
    return _transition(
      id,
      now: now,
      to: ProactiveInboxStatus.ready,
      allowedFrom: const {ProactiveInboxStatus.generating},
      extraSets: [
        'question=?',
        'quick_replies_json=?',
        'draft_plan_json=?',
        if (contextJson != null) 'context_json=?',
        'error=NULL',
        'available_at=0',
      ],
      extraValues: [
        Variable.withString(question),
        Variable.withString(quickRepliesJson),
        Variable<String>(draftPlanJson),
        if (contextJson != null) Variable.withString(contextJson),
      ],
    );
  }

  @override
  Future<void> failGeneration(
    String id, {
    required String error,
    required int availableAt,
    required int now,
  }) {
    _validateText(error, 'error');
    return _transition(
      id,
      now: now,
      to: ProactiveInboxStatus.failed,
      allowedFrom: const {ProactiveInboxStatus.generating},
      extraSets: const ['error=?', 'available_at=?'],
      extraValues: [Variable.withString(error), Variable.withInt(availableAt)],
    );
  }

  @override
  Future<void> retryFailed(String id, {required int now}) => _transition(
    id,
    now: now,
    to: ProactiveInboxStatus.pending,
    allowedFrom: const {ProactiveInboxStatus.failed},
    extraSets: const ['error=NULL', 'available_at=?'],
    extraValues: [Variable.withInt(now)],
  );

  @override
  Future<int> expireDue({required int now}) async {
    final affected = await db.customUpdate(
      'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
      'WHERE status IN ($_expirableStatuses) '
      'AND expires_at IS NOT NULL AND expires_at<=?',
      variables: [
        Variable.withString(ProactiveInboxStatus.expired.name),
        Variable.withInt(now),
        Variable.withInt(now),
      ],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<int> expireForMission(String missionId, {required int now}) async {
    final affected = await db.customUpdate(
      'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
      'WHERE status IN ($_expirableStatuses) AND mission_id=?',
      variables: [
        Variable.withString(ProactiveInboxStatus.expired.name),
        Variable.withInt(now),
        Variable.withString(missionId),
      ],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<int> expireForGoal(String goalId, {required int now}) async {
    final affected = await db.customUpdate(
      'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
      'WHERE status IN ($_expirableStatuses) AND goal_id=?',
      variables: [
        Variable.withString(ProactiveInboxStatus.expired.name),
        Variable.withInt(now),
        Variable.withString(goalId),
      ],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<bool> isContextCurrent(String id) async {
    final item = await _findById(id);
    if (item == null || item.isTerminal) return false;
    final check = await _evaluateContext(
      goalId: item.goalId,
      missionId: item.missionId,
      context: item.context,
      itemId: item.id,
      analysisVersion: item.analysisVersion,
    );
    return check.isCurrent;
  }

  @override
  Future<bool> isContextSnapshotCurrent({
    required String? goalId,
    required String? missionId,
    required Map<String, Object?>? context,
    String? itemId,
    int? analysisVersion,
  }) async {
    final check = await _evaluateContext(
      goalId: goalId,
      missionId: missionId,
      context: context,
      itemId: itemId,
      analysisVersion: analysisVersion,
    );
    return check.isCurrent;
  }

  @override
  Future<int> expireStaleContexts({required int now}) async {
    final outcome = await db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT $_columns FROM $proactiveInboxTableName '
            'WHERE status IN ($_expirableStatuses) '
            "AND NOT (coalesce(question,'') LIKE '已自动调整后续排期：%' "
            "AND coalesce(quick_replies_json,'')='[\"撤销本次调整\"]')",
          )
          .get();
      var affected = 0;
      var mutated = false;
      for (final row in rows) {
        final item = _item(row);
        final check = await _evaluateContext(
          goalId: item.goalId,
          missionId: item.missionId,
          context: item.context,
          itemId: item.id,
          analysisVersion: item.analysisVersion,
          now: now,
        );
        if (check.isCurrent) continue;
        // 尚未生成决策的 pending/failed 目标级合并复查：剔除失效任务、刷新目标版本，
        // 保留同目标其余仍有效的任务复查需求，避免单个更正拖累整批丢失。
        final canPruneInPlace =
            _isGoalReview(item) &&
            (item.status == ProactiveInboxStatus.pending ||
                item.status == ProactiveInboxStatus.failed) &&
            check.goalOk &&
            check.validBound.isNotEmpty;
        if (canPruneInPlace) {
          await _refreshPendingGoalReview(
            item,
            validBound: check.validBound,
            goalUpdatedAt: check.currentGoalUpdatedAt,
            now: now,
          );
          mutated = true;
          continue;
        }
        // 待执行的 goal check_in 在目标内容更新后保留检查需求并刷新目标版本；
        // 已生成或展示中的决策仍必须过期，避免按旧目标执行建议。
        if (item.kind == ProactiveInboxKind.checkIn &&
            (item.status == ProactiveInboxStatus.pending ||
                item.status == ProactiveInboxStatus.failed) &&
            check.goalOk) {
          await _refreshPendingGoalCheckIn(
            item,
            goalUpdatedAt: check.currentGoalUpdatedAt,
            now: now,
          );
          mutated = true;
          continue;
        }
        final expired = await db.customUpdate(
          'UPDATE $proactiveInboxTableName SET status=?, updated_at=? '
          'WHERE id=? AND status IN ($_expirableStatuses)',
          variables: [
            Variable.withString(ProactiveInboxStatus.expired.name),
            Variable.withInt(now),
            Variable.withString(item.id),
          ],
        );
        if (expired == 0) continue;
        affected += expired;
        mutated = true;
        // 已生成/展示中的合并复查因部分任务失效而过期时，原决策绝不能继续执行；
        // 但若同目标下仍有未失真的有效任务复查且当前没有新的 pending 目标复查，
        // 为幸存任务补建一条待复查，确保有效任务不因兄弟任务更正而丢失。
        if (_isGoalReview(item) &&
            check.goalOk &&
            check.validBound.isNotEmpty &&
            check.goalVersionMatches) {
          final goalId = item.goalId!.trim();
          final existingPending = await db
              .customSelect(
                "SELECT 1 FROM $proactiveInboxTableName "
                "WHERE goal_id=? AND status='pending' "
                "AND CASE WHEN json_valid(context_json) THEN json_extract(context_json, '\$.reviewType') ELSE NULL END='goal_review' "
                'LIMIT 1',
                variables: [Variable.withString(goalId)],
              )
              .getSingleOrNull();
          if (existingPending == null) {
            await _requeueSurvivingGoalReview(
              expiredItem: item,
              goalId: goalId,
              validBound: check.validBound,
              goalUpdatedAt: check.currentGoalUpdatedAt,
              now: now,
            );
          }
        }
      }
      return (affected: affected, mutated: mutated);
    });
    if (outcome.mutated) _notify();
    return outcome.affected;
  }

  Future<void> _refreshPendingGoalCheckIn(
    ProactiveInboxItem item, {
    required int? goalUpdatedAt,
    required int now,
  }) async {
    final nextContext = <String, Object?>{
      ...?item.context,
      'reviewType': 'goal_check_in',
      if (item.goalId != null) 'goalId': item.goalId!.trim(),
      'goalUpdatedAt': ?goalUpdatedAt,
    };
    await db.customUpdate(
      'UPDATE $proactiveInboxTableName '
      'SET context_json=?, updated_at=? '
      'WHERE id=?',
      variables: [
        Variable.withString(jsonEncode(nextContext)),
        Variable.withInt(now),
        Variable.withString(item.id),
      ],
    );
  }

  @override
  Future<bool> scheduleGoalCheckIn({
    required String goalId,
    required int availableAt,
    required String purpose,
    String? expectedChange,
    required int goalUpdatedAt,
    required int now,
    String? sourceRef,
  }) async {
    final cleanGoalId = goalId.trim();
    final cleanPurpose = purpose.trim();
    if (cleanGoalId.isEmpty) {
      throw ArgumentError('goalId 不能为空');
    }
    if (cleanPurpose.isEmpty || cleanPurpose.length > _maxTextLength) {
      throw ArgumentError('检查目的无效');
    }
    final cleanExpected = expectedChange?.trim();
    final scheduledAt = availableAt < now ? now : availableAt;
    final expiresAt = scheduledAt + 7 * 24 * 60 * 60 * 1000;
    final scheduled = await db.transaction(() async {
      final goalRow = await db
          .customSelect(
            '''SELECT g.status, g.updated_at,
                      EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || g.id) AS archived
               FROM goals g WHERE g.id=?''',
            variables: [Variable.withString(cleanGoalId)],
          )
          .getSingleOrNull();
      final active =
          goalRow != null &&
          goalRow.read<String>('status') == 'ACTIVE' &&
          goalRow.read<int>('archived') == 0;
      // 始终先过期同目标旧的待执行 check_in，确保每个活跃目标至多保留一条下一次检查。
      await db.customUpdate(
        "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
        "WHERE goal_id=? AND kind='check_in' AND status IN ('pending','failed')",
        variables: [Variable.withInt(now), Variable.withString(cleanGoalId)],
      );
      if (!active) return false;
      final currentGoalUpdatedAt = goalRow.read<int>('updated_at');
      final effectiveGoalUpdatedAt = goalUpdatedAt > 0
          ? goalUpdatedAt
          : currentGoalUpdatedAt;
      final id = 'goal-checkin:$cleanGoalId:$scheduledAt:$now';
      final contextJson = jsonEncode({
        'reviewType': 'goal_check_in',
        'goalId': cleanGoalId,
        'goalUpdatedAt': effectiveGoalUpdatedAt,
        'purpose': cleanPurpose,
        if (cleanExpected != null && cleanExpected.isNotEmpty)
          'expectedChange': cleanExpected,
        'scheduledFor': scheduledAt,
        if (sourceRef != null && sourceRef.trim().isNotEmpty)
          'sourceRef': sourceRef.trim(),
      });
      await db.customUpdate(
        'INSERT INTO $proactiveInboxTableName '
        '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
        'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
        'available_at, created_at, updated_at, expires_at, consumed_at) '
        "VALUES (?,?,NULL,?,0,?,'pending',NULL,NULL,NULL,?,NULL,0,?,?,?,?,NULL) "
        'ON CONFLICT(dedupe_key) DO NOTHING',
        variables: [
          Variable.withString(id),
          Variable.withString(ProactiveInboxKind.checkIn.code),
          Variable.withString(cleanGoalId),
          Variable.withString(id),
          Variable.withString(contextJson),
          Variable.withInt(scheduledAt),
          Variable.withInt(now),
          Variable.withInt(now),
          Variable.withInt(expiresAt),
        ],
      );
      return true;
    });
    _notify();
    return scheduled;
  }

  @override
  Future<int> cancelPendingGoalCheckIns(
    String goalId, {
    required int now,
  }) async {
    final cleanGoalId = goalId.trim();
    if (cleanGoalId.isEmpty) return 0;
    final affected = await db.customUpdate(
      "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
      "WHERE goal_id=? AND kind='check_in' AND status IN ('pending','failed')",
      variables: [Variable.withInt(now), Variable.withString(cleanGoalId)],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<int> coalesceOverdueCheckIns({required int now}) async {
    final affected = await db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT $_columns FROM $proactiveInboxTableName '
            "WHERE kind='check_in' AND status IN ('pending','failed') "
            'AND available_at<=? '
            "ORDER BY goal_id ASC, CASE status WHEN 'pending' THEN 0 ELSE 1 END, "
            'available_at DESC, created_at DESC',
            variables: [Variable.withInt(now)],
          )
          .get();
      if (rows.isEmpty) return 0;
      var expiredCount = 0;
      final keptByGoal = <String, String>{};
      for (final row in rows) {
        final item = _item(row);
        final goalId = item.goalId?.trim() ?? '';
        if (goalId.isEmpty) continue;
        // 如果该目标已有待执行的任务评价复查，冗余的定时检查一并合并取消。
        final hasGoalReview = await db
            .customSelect(
              'SELECT 1 FROM $proactiveInboxTableName '
              "WHERE goal_id=? AND kind IN ('plan','review','recover') "
              "AND status IN ('pending','generating') LIMIT 1",
              variables: [Variable.withString(goalId)],
            )
            .getSingleOrNull();
        if (hasGoalReview != null || keptByGoal.containsKey(goalId)) {
          expiredCount += await db.customUpdate(
            "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
            "WHERE id=? AND status IN ('pending','failed')",
            variables: [Variable.withInt(now), Variable.withString(item.id)],
          );
          continue;
        }
        // 保留唯一存活条目；失败条目的重试上限与唤醒统一由编排器维护循环控制，避免绕过 3 次上限。
        keptByGoal[goalId] = item.id;
      }
      return expiredCount;
    });
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<int> countRecentGoalCheckIns(
    String goalId, {
    required int sinceMs,
  }) async {
    final cleanGoalId = goalId.trim();
    if (cleanGoalId.isEmpty) return 0;
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM $proactiveInboxTableName '
          "WHERE goal_id=? AND kind='check_in' AND attempts>0 AND updated_at>=?",
          variables: [
            Variable.withString(cleanGoalId),
            Variable.withInt(sinceMs),
          ],
        )
        .getSingle();
    return row.read<int>('cnt');
  }

  bool _isGoalReview(ProactiveInboxItem item) =>
      item.goalId != null &&
      item.goalId!.trim().isNotEmpty &&
      item.context?['reviewType'] == 'goal_review';

  Future<void> _refreshPendingGoalReview(
    ProactiveInboxItem item, {
    required Map<String, int> validBound,
    required int? goalUpdatedAt,
    required int now,
  }) async {
    final entries = validBound.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final currentLatest = item.context?['latestMissionId'] as String?;
    final primaryEntry =
        currentLatest != null && validBound.containsKey(currentLatest)
        ? MapEntry(currentLatest, validBound[currentLatest]!)
        : entries.last;
    final nextContext = <String, Object?>{
      ...?item.context,
      'reviewType': 'goal_review',
      'goalId': item.goalId!.trim(),
      'latestMissionId': primaryEntry.key,
      'boundAnalysisVersions': validBound,
      'goalUpdatedAt': ?goalUpdatedAt,
    };
    await db.customUpdate(
      'UPDATE $proactiveInboxTableName '
      'SET mission_id=?, analysis_version=?, context_json=?, updated_at=? '
      'WHERE id=?',
      variables: [
        Variable.withString(primaryEntry.key),
        Variable.withInt(primaryEntry.value),
        Variable.withString(jsonEncode(nextContext)),
        Variable.withInt(now),
        Variable.withString(item.id),
      ],
    );
  }

  Future<void> _requeueSurvivingGoalReview({
    required ProactiveInboxItem expiredItem,
    required String goalId,
    required Map<String, int> validBound,
    required int? goalUpdatedAt,
    required int now,
  }) async {
    final entries = validBound.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final primary = entries.last;
    final canonical = [
      for (final e in entries) '${e.key}=${e.value}',
    ].join(',');
    final id = 'goal-review:$goalId:requeue:${expiredItem.id}:$canonical';
    final contextJson = jsonEncode({
      'reviewType': 'goal_review',
      'goalId': goalId,
      'latestMissionId': primary.key,
      'boundAnalysisVersions': validBound,
      'goalUpdatedAt': ?goalUpdatedAt,
    });
    await db.customUpdate(
      'INSERT INTO $proactiveInboxTableName '
      '(id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, context_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,?,?,?,'pending',NULL,NULL,NULL,?,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      variables: [
        Variable.withString(id),
        Variable.withString(expiredItem.kind.code),
        Variable.withString(primary.key),
        Variable.withString(goalId),
        Variable.withInt(primary.value),
        Variable.withString(id),
        Variable.withString(contextJson),
        Variable.withInt(now),
        Variable.withInt(now),
        Variable.withInt(now + _defaultLifetimeMs),
      ],
    );
  }

  Future<
    ({
      bool isCurrent,
      bool goalOk,
      bool goalVersionMatches,
      bool missionOk,
      int? currentGoalUpdatedAt,
      bool hasBoundVersions,
      Map<String, int> validBound,
      Map<String, int> staleBound,
    })
  >
  _evaluateContext({
    required String? goalId,
    required String? missionId,
    required Map<String, Object?>? context,
    String? itemId,
    int? analysisVersion,
    int? now,
  }) async {
    var goalOk = true;
    var goalVersionMatches = true;
    int? currentGoalUpdatedAt;
    final normalizedGoalId = goalId?.trim();
    if (normalizedGoalId != null && normalizedGoalId.isNotEmpty) {
      final goalRow = await db
          .customSelect(
            '''SELECT g.status, g.updated_at,
                      EXISTS (SELECT 1 FROM app_settings a WHERE a.key = 'goal.archive.' || g.id) AS archived
               FROM goals g WHERE g.id=?''',
            variables: [Variable.withString(normalizedGoalId)],
          )
          .getSingleOrNull();
      if (goalRow == null ||
          goalRow.read<String>('status') != 'ACTIVE' ||
          goalRow.read<int>('archived') == 1) {
        goalOk = false;
      } else {
        currentGoalUpdatedAt = goalRow.read<int>('updated_at');
        final boundGoalUpdatedAt = context?['goalUpdatedAt'];
        if (boundGoalUpdatedAt is int &&
            currentGoalUpdatedAt != boundGoalUpdatedAt) {
          goalVersionMatches = false;
        }
      }
    }

    final validBound = <String, int>{};
    final staleBound = <String, int>{};
    var hasBoundVersions = false;
    final rawBound = context?['boundAnalysisVersions'];
    if (rawBound is Map && rawBound.isNotEmpty) {
      hasBoundVersions = true;
      for (final entry in rawBound.entries) {
        final targetMissionId = entry.key.toString();
        final expectedVersion = entry.value;
        if (expectedVersion is! int) {
          staleBound[targetMissionId] = -1;
          continue;
        }
        final row = await db
            .customSelect(
              '''SELECT
                   EXISTS (SELECT 1 FROM missions m WHERE m.id=? AND m.cancelled_at IS NULL) AS mission_exists,
                   EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id=? AND e.type='END') AS has_end,
                   j.source_version AS job_version,
                   j.status AS job_status,
                   EXISTS (SELECT 1 FROM analysis_versions v
                           WHERE v.scope='mission' AND v.target_id=? AND v.source_version=?) AS has_version
                 FROM (SELECT 1) AS _seed
                 LEFT JOIN analysis_jobs j
                   ON j.scope='mission' AND j.target_id=?''',
              variables: [
                Variable.withString(targetMissionId),
                Variable.withString(targetMissionId),
                Variable.withString(targetMissionId),
                Variable.withInt(expectedVersion),
                Variable.withString(targetMissionId),
              ],
            )
            .getSingle();
        final valid =
            row.read<int>('mission_exists') == 1 &&
            row.read<int>('has_end') == 1 &&
            row.read<int?>('job_version') == expectedVersion &&
            (row.read<String?>('job_status') == 'ready' ||
                row.read<String?>('job_status') == 'manual_ready') &&
            row.read<int>('has_version') == 1;
        if (valid) {
          validBound[targetMissionId] = expectedVersion;
        } else {
          staleBound[targetMissionId] = expectedVersion;
        }
      }
    }

    var missionOk = true;
    final normalizedMissionId = missionId?.trim();
    if (normalizedMissionId != null && normalizedMissionId.isNotEmpty) {
      // 执行态触发信号（卡点、材料临近截止、材料失败）必须独立核对当前触发任务，
      // 不能因同目标绑定了其他已完成任务的评价版本而跳过。
      final isRecoverSignal =
          itemId != null &&
          (itemId.contains(':stuck:') ||
              itemId.contains(':evidence:') ||
              itemId.contains(':evidence-failed:'));
      if (isRecoverSignal || !hasBoundVersions) {
        missionOk = await _isRecoverMissionSignalCurrent(
          missionId: normalizedMissionId,
          itemId: itemId,
          analysisVersion: analysisVersion,
        );
      }
    }

    final isCurrent =
        goalOk &&
        goalVersionMatches &&
        missionOk &&
        staleBound.isEmpty &&
        await _knowledgeIsCurrent(context, now: now);
    return (
      isCurrent: isCurrent,
      goalOk: goalOk,
      goalVersionMatches: goalVersionMatches,
      missionOk: missionOk,
      currentGoalUpdatedAt: currentGoalUpdatedAt,
      hasBoundVersions: hasBoundVersions,
      validBound: validBound,
      staleBound: staleBound,
    );
  }

  /// 核对无评价版本绑定的执行态信号（卡点、材料临近截止、材料失败）是否仍成立；
  /// 任务一旦结束、提交/放弃材料或推进到新执行序号，旧提醒立即失效。
  Future<bool> _isRecoverMissionSignalCurrent({
    required String missionId,
    String? itemId,
    int? analysisVersion,
  }) async {
    if (itemId != null && itemId.contains(':stuck:')) {
      final startId = itemId.split(':stuck:').last;
      final row = await db
          .customSelect(
            '''SELECT 1 FROM missions m
               WHERE m.id=? AND m.cancelled_at IS NULL
                 AND NOT EXISTS (
                   SELECT 1 FROM execution_events e
                   WHERE e.mission_id=m.id AND e.type='END'
                 )
                 AND (
                   SELECT e.id FROM execution_events e
                   WHERE e.mission_id=m.id AND e.type='START'
                   ORDER BY e.sequence DESC LIMIT 1
                 ) = ?
               LIMIT 1''',
            variables: [
              Variable.withString(missionId),
              Variable.withString(startId),
            ],
          )
          .getSingleOrNull();
      return row != null;
    }
    if (itemId != null && itemId.contains(':evidence:')) {
      final row = await db
          .customSelect(
            '''SELECT 1 FROM missions m
               WHERE m.id=? AND m.cancelled_at IS NULL
                 AND m.evidence_waived_at IS NULL
                 AND NOT EXISTS (
                   SELECT 1 FROM failure_records f WHERE f.mission_id=m.id
                 )
                 AND NOT EXISTS (
                   SELECT 1 FROM evidence_records e
                   WHERE e.mission_id=m.id
                     AND NOT EXISTS (
                       SELECT 1 FROM evidence_records n
                       WHERE n.supersedes_evidence_id=e.id
                     )
                 )
               LIMIT 1''',
            variables: [Variable.withString(missionId)],
          )
          .getSingleOrNull();
      return row != null;
    }
    if (itemId != null && itemId.contains(':evidence-failed:')) {
      final row = await db
          .customSelect(
            '''SELECT
                 (SELECT COALESCE(MAX(sequence), 0) FROM execution_events e WHERE e.mission_id=m.id) AS last_seq
               FROM missions m
               WHERE m.id=? AND m.cancelled_at IS NULL
                 AND EXISTS (
                   SELECT 1 FROM failure_records f WHERE f.mission_id=m.id
                 )
               LIMIT 1''',
            variables: [Variable.withString(missionId)],
          )
          .getSingleOrNull();
      if (row == null) return false;
      if (analysisVersion != null && analysisVersion > 0) {
        return row.read<int>('last_seq') == analysisVersion;
      }
      return true;
    }
    final row = await db
        .customSelect(
          'SELECT 1 FROM missions WHERE id=? AND cancelled_at IS NULL LIMIT 1',
          variables: [Variable.withString(missionId)],
        )
        .getSingleOrNull();
    return row != null;
  }

  Future<bool> _knowledgeIsCurrent(
    Map<String, Object?>? context, {
    int? now,
  }) async {
    final notes = context?['noteRevisions'];
    final skills = context?['skillRevisions'];
    if (notes == null && skills == null) return true;
    final checkNow = now ?? _clock().millisecondsSinceEpoch;
    final row = await db
        .customSelect(
          '''
      SELECT 1 AS ok WHERE NOT EXISTS (
        SELECT 1 FROM app_settings WHERE key=? AND value='0'
      ) AND NOT EXISTS (
        SELECT 1 FROM json_each(?) ref LEFT JOIN assistant_notes n ON ref.key=n.id
        WHERE n.id IS NULL OR n.revision<>ref.value OR n.forgotten=1 OR n.expires_at<=?
      ) AND NOT EXISTS (
        SELECT 1 FROM json_each(?) ref LEFT JOIN assistant_skills s ON ref.key=s.id
        WHERE s.id IS NULL OR s.revision<>ref.value OR s.status IN ('disabled','deleted')
      )
    ''',
          variables: [
            Variable.withString(
              DriftAssistantKnowledgeRepository.memoryContextSettingKey,
            ),
            Variable.withString(jsonEncode(notes ?? const {})),
            Variable.withInt(checkNow),
            Variable.withString(jsonEncode(skills ?? const {})),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<void> expireById(String id, {required int now}) => _transition(
    id,
    now: now,
    to: ProactiveInboxStatus.expired,
    allowedFrom: const {
      ProactiveInboxStatus.pending,
      ProactiveInboxStatus.generating,
      ProactiveInboxStatus.ready,
      ProactiveInboxStatus.seen,
      ProactiveInboxStatus.failed,
    },
    sameStateOk: true,
  );

  @override
  Future<int> recoverGenerating({required int now}) async {
    final affected = await db.customUpdate(
      'UPDATE $proactiveInboxTableName '
      'SET status=?, available_at=0, updated_at=?, error=NULL '
      'WHERE status=?',
      variables: [
        Variable.withString(ProactiveInboxStatus.pending.name),
        Variable.withInt(now),
        Variable.withString(ProactiveInboxStatus.generating.name),
      ],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<int> releaseGenerating(String id, {required int now}) async {
    final affected = await db.customUpdate(
      'UPDATE $proactiveInboxTableName '
      'SET status=?, available_at=0, updated_at=? '
      'WHERE id=? AND status=?',
      variables: [
        Variable.withString(ProactiveInboxStatus.pending.name),
        Variable.withInt(now),
        Variable.withString(id),
        Variable.withString(ProactiveInboxStatus.generating.name),
      ],
    );
    if (affected > 0) _notify();
    return affected;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _changes.close();
  }

  @override
  Future<void> reset() async {
    await db.customStatement('DELETE FROM $proactiveInboxTableName');
    _notify();
  }

  /// 事务提交后再通知，订阅方不会读到未提交中间态。
  void _notify() {
    if (_closed || _changes.isClosed) return;
    _changes.add(null);
  }

  Future<ProactiveInboxItem?> _findById(String id) async {
    final row = await db
        .customSelect(
          'SELECT $_columns FROM $proactiveInboxTableName WHERE id=?',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _item(row);
  }

  /// 单事务完成状态校验与写入；同态调用在 `sameStateOk` 下直接成功。
  Future<ProactiveInboxItem?> _transition(
    String id, {
    required int now,
    required ProactiveInboxStatus to,
    required Set<ProactiveInboxStatus> allowedFrom,
    bool sameStateOk = false,
    List<String> extraSets = const [],
    List<Variable> extraValues = const [],
  }) async {
    final outcome = await db.transaction(() async {
      final row = await db
          .customSelect(
            'SELECT status FROM $proactiveInboxTableName WHERE id=?',
            variables: [Variable.withString(id)],
          )
          .getSingleOrNull();
      if (row == null) throw StateError('待办不存在');
      final current = ProactiveInboxStatus.values.byName(
        row.read<String>('status'),
      );
      if (current == to && sameStateOk) {
        return (item: await _findById(id), changed: false);
      }
      if (!allowedFrom.contains(current)) {
        throw ProactiveInboxInvalidTransition(id, current, to);
      }
      final sets = ['status=?', 'updated_at=?', ...extraSets];
      final values = <Variable>[
        Variable.withString(to.name),
        Variable.withInt(now),
        ...extraValues,
      ];
      await db.customUpdate(
        'UPDATE $proactiveInboxTableName SET ${sets.join(',')} WHERE id=?',
        variables: [...values, Variable.withString(id)],
      );
      return (item: await _findById(id), changed: true);
    });
    if (outcome.changed) _notify();
    return outcome.item;
  }

  ProactiveInboxItem _item(QueryRow row) => ProactiveInboxItem(
    id: row.read<String>('id'),
    kind: ProactiveInboxKind.parse(row.read<String>('kind')),
    missionId: row.read<String?>('mission_id'),
    goalId: row.read<String?>('goal_id'),
    analysisVersion: row.read<int>('analysis_version'),
    dedupeKey: row.read<String>('dedupe_key'),
    status: ProactiveInboxStatus.values.byName(row.read<String>('status')),
    question: row.read<String?>('question'),
    quickRepliesJson: row.read<String?>('quick_replies_json'),
    draftPlanJson: row.read<String?>('draft_plan_json'),
    contextJson: row.read<String?>('context_json'),
    error: row.read<String?>('error'),
    attempts: row.read<int>('attempts'),
    availableAt: row.read<int>('available_at'),
    createdAt: row.read<int>('created_at'),
    updatedAt: row.read<int>('updated_at'),
    expiresAt: row.read<int?>('expires_at'),
    consumedAt: row.read<int?>('consumed_at'),
  );

  void _validateDraft(ProactiveInboxDraft draft) {
    _validateIdentity(draft.id, 'id');
    _validateIdentity(draft.dedupeKey, 'dedupeKey');
    final hasMission =
        draft.missionId != null && draft.missionId!.trim().isNotEmpty;
    final hasGoal = draft.goalId != null && draft.goalId!.trim().isNotEmpty;
    if (!hasMission && !hasGoal) {
      throw ArgumentError('主动待办必须至少关联一个任务或目标');
    }
    final question = draft.question;
    if (question != null) _validateText(question, 'question');
    final quickRepliesJson = draft.quickRepliesJson;
    if (quickRepliesJson != null) {
      _validateQuickRepliesJson(quickRepliesJson);
    }
    final draftPlanJson = draft.draftPlanJson;
    if (draftPlanJson != null) _validateDraftPlanJson(draftPlanJson);
    final contextJson = draft.contextJson;
    if (contextJson != null) _validateDraftPlanJson(contextJson);
  }

  void _validateIdentity(String value, String name) {
    if (value.trim().isEmpty) {
      throw ArgumentError.value(value, name, '不能为空');
    }
  }

  void _validateText(String value, String name) {
    if (value.length > _maxTextLength) {
      throw ArgumentError.value(value, name, '长度不能超过 $_maxTextLength');
    }
  }

  void _validateQuickRepliesJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw ArgumentError.value(raw, 'quickRepliesJson', '必须是 JSON 数组');
    }
    if (decoded is! List) {
      throw ArgumentError.value(raw, 'quickRepliesJson', '必须是 JSON 数组');
    }
    if (decoded.length > _maxQuickReplies) {
      throw ArgumentError.value(
        raw,
        'quickRepliesJson',
        '最多 $_maxQuickReplies 项',
      );
    }
    for (final value in decoded) {
      if (value is! String) {
        throw ArgumentError.value(raw, 'quickRepliesJson', '每一项都必须是字符串');
      }
      if (value.length > _maxQuickReplyLength) {
        throw ArgumentError.value(
          raw,
          'quickRepliesJson',
          '每一项不能超过 $_maxQuickReplyLength 字符',
        );
      }
    }
  }

  void _validateDraftPlanJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw ArgumentError.value(raw, 'draftPlanJson', '必须是 JSON 对象');
    }
    if (decoded is! Map) {
      throw ArgumentError.value(raw, 'draftPlanJson', '必须是 JSON 对象');
    }
    if (utf8.encode(raw).length > _maxDraftPlanBytes) {
      throw ArgumentError.value(
        raw,
        'draftPlanJson',
        '内容超过 $_maxDraftPlanBytes 字节',
      );
    }
  }
}
