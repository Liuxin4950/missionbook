import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../../domain/rules/interaction_rules.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

/// 主动待办队列的 SQLite 实现；全部走原生 SQL，不依赖生成的表行类型。
class DriftProactiveInboxStore implements ProactiveInboxStore {
  DriftProactiveInboxStore(this.db);

  final AppDatabase db;

  static const _columns =
      'id, kind, mission_id, goal_id, analysis_version, dedupe_key, status, '
      'question, quick_replies_json, draft_plan_json, error, attempts, '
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
      'question, quick_replies_json, draft_plan_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,?,?,?,'pending',?,?,?,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      variables: [
        Variable.withString(draft.id),
        Variable.withString(draft.kind.name),
        Variable.withString(draft.missionId),
        Variable<String>(draft.goalId),
        Variable.withInt(draft.analysisVersion),
        Variable.withString(draft.dedupeKey),
        Variable<String>(draft.question),
        Variable<String>(draft.quickRepliesJson),
        Variable<String>(draft.draftPlanJson),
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
      'question, quick_replies_json, draft_plan_json, error, attempts, '
      'available_at, created_at, updated_at, expires_at, consumed_at) '
      "VALUES (?,?,?,?,?,?,'ready',?,?,NULL,NULL,0,0,?,?,?,NULL) "
      'ON CONFLICT(dedupe_key) DO NOTHING',
      variables: [
        Variable.withString(draft.id),
        Variable.withString(draft.kind.name),
        Variable.withString(draft.missionId),
        Variable<String>(draft.goalId),
        Variable.withInt(draft.analysisVersion),
        Variable.withString(draft.dedupeKey),
        Variable.withString(question),
        Variable.withString(quickRepliesJson),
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
  Future<ProactiveInboxItem?> claimNext({required int now}) async {
    final item = await db.transaction(() async {
      final row = await db
          .customSelect(
            'SELECT $_columns FROM $proactiveInboxTableName '
            'WHERE status=? AND available_at<=? '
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
      final id = row.read<String>('id');
      final changed = await db.customUpdate(
        'UPDATE $proactiveInboxTableName '
        'SET status=?, attempts=attempts+1, updated_at=? '
        'WHERE id=? AND status=?',
        variables: [
          Variable.withString(ProactiveInboxStatus.generating.name),
          Variable.withInt(now),
          Variable.withString(id),
          Variable.withString(ProactiveInboxStatus.pending.name),
        ],
      );
      return changed == 0 ? null : _findById(id);
    });
    if (item != null) _notify();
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
    required int now,
  }) {
    _validateText(question, 'question');
    _validateQuickRepliesJson(quickRepliesJson);
    if (draftPlanJson != null) _validateDraftPlanJson(draftPlanJson);
    return _transition(
      id,
      now: now,
      to: ProactiveInboxStatus.ready,
      allowedFrom: const {ProactiveInboxStatus.generating},
      extraSets: const [
        'question=?',
        'quick_replies_json=?',
        'draft_plan_json=?',
        'error=NULL',
        'available_at=0',
      ],
      extraValues: [
        Variable.withString(question),
        Variable.withString(quickRepliesJson),
        Variable<String>(draftPlanJson),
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
    kind: ProactiveInboxKind.values.byName(row.read<String>('kind')),
    missionId: row.read<String>('mission_id'),
    goalId: row.read<String?>('goal_id'),
    analysisVersion: row.read<int>('analysis_version'),
    dedupeKey: row.read<String>('dedupe_key'),
    status: ProactiveInboxStatus.values.byName(row.read<String>('status')),
    question: row.read<String?>('question'),
    quickRepliesJson: row.read<String?>('quick_replies_json'),
    draftPlanJson: row.read<String?>('draft_plan_json'),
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
    _validateIdentity(draft.missionId, 'missionId');
    _validateIdentity(draft.dedupeKey, 'dedupeKey');
    final question = draft.question;
    if (question != null) _validateText(question, 'question');
    final quickRepliesJson = draft.quickRepliesJson;
    if (quickRepliesJson != null) {
      _validateQuickRepliesJson(quickRepliesJson);
    }
    final draftPlanJson = draft.draftPlanJson;
    if (draftPlanJson != null) _validateDraftPlanJson(draftPlanJson);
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
