import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/assistant_knowledge.dart';
import '../../domain/entities/mission_evaluation.dart';
import '../../domain/repositories/assistant_knowledge_repository.dart';
import '../local/app_database.dart';
import '../local/database_schema_helpers.dart';

/// 助手笔记、独立技能、实际采用记录与学习开关的 Drift 事务实现。
/// 所有入口（主会话工具、后台主动规划、设置页）共用本仓储与同一套冲突/权限规则。
class DriftAssistantKnowledgeRepository
    implements AssistantKnowledgeRepository {
  DriftAssistantKnowledgeRepository(this.db, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  static const autoLearningSettingKey = 'assistant.learning.autoEnabled';
  static const memoryContextSettingKey = 'assistant.memory.contextEnabled';

  final AppDatabase db;
  final DateTime Function() _clock;
  final _changes = StreamController<void>.broadcast();
  bool _closed = false;

  @override
  Stream<void> get changes => _changes.stream;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _changes.close();
  }

  void _notify() {
    if (!_closed && !_changes.isClosed) _changes.add(null);
  }

  int _nowMs() => _clock().toUtc().millisecondsSinceEpoch;

  Future<void> _requireLearning() async {
    if (!await isAutoLearningEnabled()) {
      throw const KnowledgeConflictException('learning_disabled', '自动学习已关闭');
    }
  }

  Future<void> _lock() => db.customStatement(
    'UPDATE app_settings SET updated_at=updated_at WHERE 0',
  );

  @override
  Future<bool> commitLearningDecision(
    String? revision,
    Future<bool> Function() commit,
  ) => db.transaction(() async {
    await _lock();
    if (revision != null && revision != await contextRevision()) return false;
    return commit();
  });

  @override
  Future<String> contextRevision() async => (await contextSnapshot()).revision;

  @override
  Future<KnowledgeContextSnapshot> contextSnapshot() async {
    final now = _nowMs();
    final autoLearn = await isAutoLearningEnabled();
    final contextEnabled = await isMemoryContextEnabled();
    final notes = await db
        .customSelect(
          'SELECT id, revision, forgotten, expires_at FROM assistant_notes ORDER BY id',
        )
        .get();
    final skills = await db
        .customSelect(
          'SELECT id, revision, status, locked FROM assistant_skills ORDER BY id',
        )
        .get();
    final fingerprints = <String, KnowledgeFingerprint>{};
    final parts = <String>[
      'auto:${autoLearn ? 1 : 0}',
      'ctx:${contextEnabled ? 1 : 0}',
    ];
    for (final row in notes) {
      final id = row.read<String>('id');
      final revision = row.read<int>('revision');
      final forgotten = row.read<int>('forgotten');
      final expiresAt = row.read<int?>('expires_at');
      final expired = expiresAt != null && expiresAt <= now;
      final fp = '$revision:$forgotten:${expired ? 1 : 0}';
      fingerprints['n:$id'] = (
        value: fp,
        initial: revision == 1 && forgotten == 0 && !expired,
      );
      parts.add('n:$id:$fp');
    }
    for (final row in skills) {
      final id = row.read<String>('id');
      final revision = row.read<int>('revision');
      final status = SkillStatus.parse(row.read<String>('status'));
      final fp = '$revision:${status.code}:${row.read<int>('locked')}';
      fingerprints['s:$id'] = (
        value: fp,
        initial: revision == 1 && status.isSelectable,
      );
      parts.add('s:$id:$fp');
    }
    return (
      revision: knowledgeDigest(parts.join('|')),
      memoryContextEnabled: contextEnabled,
      autoLearningEnabled: autoLearn,
      fingerprints: fingerprints,
    );
  }

  @override
  Future<bool> isAutoLearningEnabled() async {
    final row = await (db.select(
      db.appSettings,
    )..where((t) => t.key.equals(autoLearningSettingKey))).getSingleOrNull();
    return row?.value != '0';
  }

  @override
  Future<void> saveAutoLearningEnabled(bool enabled) async {
    final now = _nowMs();
    await db.transaction(() async {
      await _lock();
      await db
          .into(db.appSettings)
          .insertOnConflictUpdate(
            AppSettingsCompanion.insert(
              key: autoLearningSettingKey,
              value: enabled ? '1' : '0',
              updatedAt: now,
            ),
          );
    });
    _notify();
  }

  @override
  Future<bool> isMemoryContextEnabled() async {
    final row = await (db.select(
      db.appSettings,
    )..where((t) => t.key.equals(memoryContextSettingKey))).getSingleOrNull();
    return row?.value != '0';
  }

  @override
  Future<void> saveMemoryContextEnabled(bool enabled) async {
    final now = _nowMs();
    await db.transaction(() async {
      await _lock();
      await db
          .into(db.appSettings)
          .insertOnConflictUpdate(
            AppSettingsCompanion.insert(
              key: memoryContextSettingKey,
              value: enabled ? '1' : '0',
              updatedAt: now,
            ),
          );
    });
    _notify();
  }

  @override
  Future<List<AssistantNote>> listNotes({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    bool includeExpired = false,
    String? search,
  }) async {
    final now = _nowMs();
    final clauses = <String>['forgotten = 0'];
    final vars = <Variable>[];
    if (scopeKind != null) {
      clauses.add('scope_kind = ?');
      vars.add(Variable.withString(scopeKind.code));
    }
    if (goalId != null) {
      clauses.add('goal_id = ?');
      vars.add(Variable.withString(goalId));
    }
    if (!includeExpired) {
      clauses.add('(expires_at IS NULL OR expires_at > ?)');
      vars.add(Variable.withInt(now));
    }
    final q = search?.trim().toLowerCase() ?? '';
    if (q.isNotEmpty) {
      clauses.add('(lower(title) LIKE ? OR lower(content_md) LIKE ?)');
      final pattern = '%$q%';
      vars.add(Variable.withString(pattern));
      vars.add(Variable.withString(pattern));
    }
    final rows = await db
        .customSelect(
          'SELECT * FROM assistant_notes WHERE ${clauses.join(' AND ')} '
          "ORDER BY CASE origin WHEN 'user_manual' THEN 0 WHEN 'user_stated' THEN 1 ELSE 2 END, "
          'updated_at DESC, id ASC',
          variables: vars,
        )
        .get();
    return [for (final row in rows) _noteFromRow(row)];
  }

  @override
  Future<AssistantNote?> findNote({
    required KnowledgeScopeKind scopeKind,
    String? goalId,
    required String title,
  }) async {
    final normalized = normalizeNoteTitle(title);
    if (normalized.isEmpty) return null;
    final cleanGoalId = _validateScopeGoal(scopeKind, goalId);
    final row = await db
        .customSelect(
          "SELECT * FROM assistant_notes WHERE forgotten = 0 "
          "AND scope_kind = ? AND coalesce(goal_id, '') = ? AND normalized_title = ? LIMIT 1",
          variables: [
            Variable.withString(scopeKind.code),
            Variable.withString(cleanGoalId ?? ''),
            Variable.withString(normalized),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _noteFromRow(row);
  }

  @override
  Future<AssistantNote?> findNoteById(String id) async {
    final row = await db
        .customSelect(
          'SELECT * FROM assistant_notes WHERE id = ? AND forgotten = 0 LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _noteFromRow(row);
  }

  @override
  Future<NoteWriteResult> upsertNote({
    required KnowledgeScopeKind scopeKind,
    String? goalId,
    required String title,
    required String contentMd,
    required NoteOrigin origin,
    required KnowledgeActor actor,
    List<String> sourceRefs = const [],
    DateTime? expiresAt,
    int? expectedRevision,
    String? operationId,
  }) async {
    final validTitle = validateNoteTitle(title);
    final validContent = validateNoteMarkdown(contentMd);
    final normalized = normalizeNoteTitle(validTitle);
    final cleanGoalId = _validateScopeGoal(scopeKind, goalId);
    final hash = knowledgeDigest(
      '${scopeKind.code}|${cleanGoalId ?? ''}|$normalized',
    );
    final cleanRefs = _cleanRefs(sourceRefs);
    final expiresAtMs = expiresAt?.toUtc().millisecondsSinceEpoch;
    final now = _nowMs();

    final result = await db.transaction(() async {
      await _lock();
      if (actor == KnowledgeActor.aiAuto) await _requireLearning();
      if (cleanGoalId != null) {
        final goalExists = await db
            .customSelect(
              'SELECT 1 FROM goals WHERE id = ? LIMIT 1',
              variables: [Variable.withString(cleanGoalId)],
            )
            .getSingleOrNull();
        if (goalExists == null) {
          throw ArgumentError('关联目标不存在，无法写入目标笔记');
        }
      }
      if (operationId != null) {
        final existingReceipt = await _readReceipt(
          operationId,
          expectedKind: 'note_write',
        );
        if (existingReceipt != null) {
          return _noteResultFromReceipt(existingReceipt);
        }
      }
      final existingRow = await db
          .customSelect(
            "SELECT * FROM assistant_notes WHERE forgotten = 0 "
            "AND scope_kind = ? AND coalesce(goal_id, '') = ? AND normalized_title = ? LIMIT 1",
            variables: [
              Variable.withString(scopeKind.code),
              Variable.withString(cleanGoalId ?? ''),
              Variable.withString(normalized),
            ],
          )
          .getSingleOrNull();
      final existing = existingRow == null ? null : _noteFromRow(existingRow);

      if (expectedRevision != null &&
          (existing == null || existing.revision != expectedRevision)) {
        throw const KnowledgeConflictException(
          'revision_conflict',
          '笔记已被修改，请重新读取后再写入',
        );
      }

      if (existing == null) {
        if (actor == KnowledgeActor.aiAuto) {
          final tombstone = await db
              .customSelect(
                'SELECT 1 FROM assistant_notes WHERE forgotten = 1 AND title_hash = ? LIMIT 1',
                variables: [Variable.withString(hash)],
              )
              .getSingleOrNull();
          if (tombstone != null) {
            throw const KnowledgeConflictException(
              'forgotten_note',
              '该条笔记已被用户忘记，AI 不能自动重新写入',
            );
          }
        }
        final id = const Uuid().v4();
        await db
            .into(db.assistantNotes)
            .insert(
              AssistantNotesCompanion.insert(
                id: id,
                scopeKind: scopeKind.code,
                goalId: Value(cleanGoalId),
                title: validTitle,
                normalizedTitle: normalized,
                titleHash: hash,
                contentMd: validContent,
                origin: origin.code,
                revision: const Value(1),
                sourceRefsJson: Value(jsonEncode(cleanRefs)),
                expiresAt: Value(expiresAtMs),
                forgotten: const Value(false),
                forgottenAt: const Value(null),
                createdAt: now,
                updatedAt: now,
              ),
            );
        final created = (await findNoteById(id))!;
        final outcome = NoteWriteResult(
          noteId: id,
          revision: 1,
          status: 'created',
          note: created,
        );
        if (operationId != null) {
          await _writeSafeReceipt(
            operationId: operationId,
            kind: 'note_write',
            entityId: id,
            payload: outcome.toSafeReceiptJson(),
            now: now,
          );
        }
        return outcome;
      }

      // 权威保护：AI 观察不能覆盖用户明确陈述或用户手工维护的笔记。
      if (existing.origin.isUserAuthority && !origin.isUserAuthority) {
        throw const KnowledgeConflictException(
          'authority_protected',
          'AI 观察不能覆盖用户明确表达或手工维护的笔记',
        );
      }

      // 幂等无副作用：内容与期限一致且来源权威不提升时不递增版本。
      final sameContent = existing.contentMd == validContent;
      final sameExpiry =
          existing.expiresAt?.millisecondsSinceEpoch == expiresAtMs;
      final sameOrLowerOrigin =
          existing.origin == origin ||
          (existing.origin.isUserAuthority && !origin.isUserAuthority);
      if (sameContent && sameExpiry && sameOrLowerOrigin) {
        final outcome = NoteWriteResult(
          noteId: existing.id,
          revision: existing.revision,
          status: 'unchanged',
          note: existing,
        );
        if (operationId != null) {
          await _writeSafeReceipt(
            operationId: operationId,
            kind: 'note_write',
            entityId: existing.id,
            payload: outcome.toSafeReceiptJson(),
            now: now,
          );
        }
        return outcome;
      }

      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantNotes,
      )..where((t) => t.id.equals(existing.id))).write(
        AssistantNotesCompanion(
          title: Value(validTitle),
          contentMd: Value(validContent),
          origin: Value(origin.code),
          revision: Value(nextRev),
          sourceRefsJson: Value(jsonEncode(cleanRefs)),
          expiresAt: Value(expiresAtMs),
          updatedAt: Value(now),
        ),
      );
      final updated = (await findNoteById(existing.id))!;
      final outcome = NoteWriteResult(
        noteId: existing.id,
        revision: nextRev,
        status: 'updated',
        note: updated,
      );
      if (operationId != null) {
        await _writeSafeReceipt(
          operationId: operationId,
          kind: 'note_write',
          entityId: existing.id,
          payload: outcome.toSafeReceiptJson(),
          now: now,
        );
      }
      return outcome;
    });
    if (result.status != 'unchanged') _notify();
    return result;
  }

  @override
  Future<NoteWriteResult> forgetNote({
    int? expectedRevision,
    String? id,
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    String? title,
    required KnowledgeActor actor,
    String? operationId,
  }) async {
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      if (actor == KnowledgeActor.aiAuto) await _requireLearning();
      QueryRow? row;
      if (id != null && id.trim().isNotEmpty) {
        row = await db
            .customSelect(
              'SELECT * FROM assistant_notes WHERE id = ? LIMIT 1',
              variables: [Variable.withString(id.trim())],
            )
            .getSingleOrNull();
      } else if (scopeKind != null &&
          title != null &&
          title.trim().isNotEmpty) {
        final cleanGoalId = _validateScopeGoal(scopeKind, goalId);
        final normalized = normalizeNoteTitle(title);
        row = await db
            .customSelect(
              "SELECT * FROM assistant_notes WHERE forgotten = 0 "
              "AND scope_kind = ? AND coalesce(goal_id, '') = ? AND normalized_title = ? LIMIT 1",
              variables: [
                Variable.withString(scopeKind.code),
                Variable.withString(cleanGoalId ?? ''),
                Variable.withString(normalized),
              ],
            )
            .getSingleOrNull();
      } else {
        throw ArgumentError('忘记笔记需要提供 id，或提供 scope 与 title');
      }
      if (row == null) {
        throw const KnowledgeConflictException('not_found', '未找到对应笔记');
      }
      final note = _noteFromRow(row);
      if (expectedRevision != null && note.revision != expectedRevision) {
        throw const KnowledgeConflictException(
          'revision_conflict',
          '笔记已更新，请重新确认',
        );
      }
      if (actor == KnowledgeActor.aiAuto && note.origin.isUserAuthority) {
        throw const KnowledgeConflictException(
          'authority_protected',
          'AI 不能自动忘记用户明确表达或手工维护的笔记',
        );
      }
      if (note.forgotten) {
        return NoteWriteResult(
          noteId: note.id,
          revision: note.revision,
          status: 'forgotten',
        );
      }
      final nextRev = note.revision + 1;
      // 保留最小无正文墓碑（仅 id + title_hash + forgotten=1），清空标题、正文与来源。
      await db.customUpdate(
        "UPDATE assistant_notes "
        "SET title='', normalized_title='', content_md='', source_refs_json='[]', "
        'expires_at=NULL, forgotten=1, forgotten_at=?, revision=?, updated_at=? '
        'WHERE id=?',
        variables: [
          Variable.withInt(now),
          Variable.withInt(nextRev),
          Variable.withInt(now),
          Variable.withString(note.id),
        ],
      );
      await _invalidateDependentsOfNote(note.id, now: now);
      final outcome = NoteWriteResult(
        noteId: note.id,
        revision: nextRev,
        status: 'forgotten',
      );
      if (operationId != null) {
        await _writeSafeReceipt(
          operationId: operationId,
          kind: 'note_forget',
          entityId: note.id,
          payload: outcome.toSafeReceiptJson(),
          now: now,
        );
      }
      return outcome;
    });
    _notify();
    return result;
  }

  /// 笔记被忘记后，清理引用它的派生技能依据、使相关待办上下文失效，并脱敏历史回执。
  Future<void> _invalidateDependentsOfNote(
    String noteId, {
    required int now,
  }) async {
    final refToken = 'note:$noteId';
    final skills = await db
        .customSelect(
          'SELECT * FROM assistant_skills WHERE status != ? AND instr(evidence_refs_json, ?) > 0',
          variables: [
            Variable.withString(SkillStatus.deleted.code),
            Variable.withString(refToken),
          ],
        )
        .get();
    for (final row in skills) {
      final skill = _skillFromRow(row);
      final remaining = skill.evidenceRefs.where((r) => r != refToken).toList();
      final shouldDisable =
          skill.ownership == SkillOwnership.ai &&
          skill.status.isSelectable &&
          remaining.isEmpty;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(skill.id))).write(
        AssistantSkillsCompanion(
          evidenceRefsJson: Value(jsonEncode(remaining)),
          status: Value(
            shouldDisable ? SkillStatus.disabled.code : skill.status.code,
          ),
          revision: Value(skill.revision + 1),
          updatedAt: Value(now),
        ),
      );
    }
    // 失效已绑定该笔记版本或尚未消费的主动待办（撤销回执除外）。
    await db.customUpdate(
      "UPDATE $proactiveInboxTableName SET status='expired', updated_at=? "
      "WHERE status IN ('pending','generating','ready','seen','failed') "
      'AND instr(coalesce(context_json, \'\'), ?) > 0 '
      "AND NOT (coalesce(question,'') LIKE '已自动调整后续排期：%' AND coalesce(quick_replies_json,'')='[\"撤销本次调整\"]')",
      variables: [Variable.withInt(now), Variable.withString(noteId)],
    );
    await db.customUpdate(
      "UPDATE operation_receipts SET result_json=? WHERE kind LIKE 'note_%' AND entity_id=?",
      variables: [
        Variable.withString(jsonEncode({'id': noteId, 'status': 'forgotten'})),
        Variable.withString(noteId),
      ],
    );
  }

  @override
  Future<List<AssistantSkill>> listSkills({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    Set<SkillStatus>? statuses,
    String? search,
  }) async {
    final clauses = <String>["status != 'deleted'"];
    final vars = <Variable>[];
    if (scopeKind != null) {
      clauses.add('scope_kind = ?');
      vars.add(Variable.withString(scopeKind.code));
    }
    if (goalId != null) {
      clauses.add('goal_id = ?');
      vars.add(Variable.withString(goalId));
    }
    if (statuses != null) {
      if (statuses.isEmpty) return const [];
      clauses.add('status IN (${List.filled(statuses.length, '?').join(',')})');
      for (final status in statuses) {
        vars.add(Variable.withString(status.code));
      }
    }
    final q = search?.trim().toLowerCase() ?? '';
    if (q.isNotEmpty) {
      clauses.add(
        '(lower(name) LIKE ? OR lower(description) LIKE ? OR lower(content_md) LIKE ?)',
      );
      final pattern = '%$q%';
      vars.add(Variable.withString(pattern));
      vars.add(Variable.withString(pattern));
      vars.add(Variable.withString(pattern));
    }
    final rows = await db
        .customSelect(
          'SELECT * FROM assistant_skills WHERE ${clauses.join(' AND ')} '
          "ORDER BY CASE status WHEN 'active' THEN 0 WHEN 'trial' THEN 1 ELSE 2 END, "
          'updated_at DESC, id ASC',
          variables: vars,
        )
        .get();
    return [for (final row in rows) _skillFromRow(row)];
  }

  @override
  Future<AssistantSkill?> findSkillByName(String name) async {
    final normalized = normalizeSkillName(name);
    if (normalized.isEmpty) return null;
    final row = await db
        .customSelect(
          "SELECT * FROM assistant_skills WHERE status != 'deleted' AND normalized_name = ? LIMIT 1",
          variables: [Variable.withString(normalized)],
        )
        .getSingleOrNull();
    return row == null ? null : _skillFromRow(row);
  }

  @override
  Future<AssistantSkill?> findSkillById(String id) async {
    final row = await db
        .customSelect(
          "SELECT * FROM assistant_skills WHERE id = ? AND status != 'deleted' LIMIT 1",
          variables: [Variable.withString(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _skillFromRow(row);
  }

  @override
  Future<SkillWriteResult> saveSkill({
    String? id,
    required String name,
    required String description,
    required String contentMd,
    required KnowledgeScopeKind scopeKind,
    String? goalId,
    required KnowledgeActor actor,
    SkillStatus? status,
    List<String> evidenceRefs = const [],
    String? expectedOutcome,
    String? reason,
    int? expectedRevision,
    String? operationId,
  }) async {
    final validName = validateSkillName(name);
    final validDescription = validateSkillDescription(description);
    final validContent = validateSkillMarkdown(contentMd);
    final normName = normalizeSkillName(validName);
    final nameHash = knowledgeDigest(normName);
    final contentHash = knowledgeDigest(normalizeKnowledgeBody(validContent));
    final cleanGoalId = _validateScopeGoal(scopeKind, goalId);
    final cleanRefs = _cleanRefs(evidenceRefs);
    final cleanOutcome = expectedOutcome?.trim().isEmpty == true
        ? null
        : expectedOutcome?.trim();
    final now = _nowMs();

    final result = await db.transaction(() async {
      await _lock();
      if (actor == KnowledgeActor.aiAuto) await _requireLearning();
      if (cleanGoalId != null) {
        final goalExists = await db
            .customSelect(
              'SELECT 1 FROM goals WHERE id = ? LIMIT 1',
              variables: [Variable.withString(cleanGoalId)],
            )
            .getSingleOrNull();
        if (goalExists == null) {
          throw ArgumentError('关联目标不存在，无法保存目标技能');
        }
      }
      if (operationId != null) {
        final existingReceipt = await _readReceipt(
          operationId,
          expectedKind: 'skill_write',
        );
        if (existingReceipt != null) {
          return _skillResultFromReceipt(existingReceipt);
        }
      }

      AssistantSkill? existing;
      if (id != null && id.trim().isNotEmpty) {
        existing = await findSkillById(id.trim());
        if (existing == null) {
          throw const KnowledgeConflictException('not_found', '技能不存在');
        }
      }
      existing ??= await findSkillByName(validName);
      if (actor == KnowledgeActor.aiAuto &&
          existing != null &&
          (existing.scopeKind != scopeKind || existing.goalId != cleanGoalId)) {
        throw const KnowledgeConflictException(
          'scope_conflict',
          '不能自动更改技能的适用范围',
        );
      }

      if (expectedRevision != null &&
          (existing == null || existing.revision != expectedRevision)) {
        throw const KnowledgeConflictException(
          'revision_conflict',
          '技能已被更新，请重新读取后再修改',
        );
      }

      if (existing == null) {
        if (actor == KnowledgeActor.aiAuto) {
          // 停用后的技能退出自动选择，不能简单换名自动恢复。
          final blocked = await db
              .customSelect(
                "SELECT 1 FROM assistant_skills WHERE status = 'disabled' "
                'AND (name_hash = ? OR content_hash = ?) LIMIT 1',
                variables: [
                  Variable.withString(nameHash),
                  Variable.withString(contentHash),
                ],
              )
              .getSingleOrNull();
          if (blocked != null) {
            throw const KnowledgeConflictException(
              'skill_disabled',
              '已有停用的相同或近似技能，不能自动恢复或换名重建',
            );
          }
        }
        final newId = const Uuid().v4();
        final ownership = actor == KnowledgeActor.userManual
            ? SkillOwnership.user
            : SkillOwnership.ai;
        final initialStatus =
            status ??
            (actor == KnowledgeActor.aiAuto
                ? SkillStatus.trial
                : SkillStatus.active);
        if (initialStatus == SkillStatus.deleted) {
          throw ArgumentError('不能创建已删除状态的技能');
        }
        await db
            .into(db.assistantSkills)
            .insert(
              AssistantSkillsCompanion.insert(
                id: newId,
                name: validName,
                normalizedName: normName,
                nameHash: nameHash,
                description: validDescription,
                contentMd: validContent,
                contentHash: contentHash,
                scopeKind: scopeKind.code,
                goalId: Value(cleanGoalId),
                ownership: ownership.code,
                status: initialStatus.code,
                locked: const Value(false),
                revision: const Value(1),
                previousVersionJson: const Value(null),
                pendingSuggestionJson: const Value(null),
                evidenceRefsJson: Value(jsonEncode(cleanRefs)),
                expectedOutcome: Value(cleanOutcome),
                createdAt: now,
                updatedAt: now,
              ),
            );
        final created = (await findSkillById(newId))!;
        final outcome = SkillWriteResult(
          skillId: newId,
          revision: 1,
          status: 'created',
          skill: created,
        );
        if (operationId != null) {
          await _writeSafeReceipt(
            operationId: operationId,
            kind: 'skill_write',
            entityId: newId,
            payload: outcome.toSafeReceiptJson(),
            now: now,
          );
        }
        return outcome;
      }

      // 停用后的技能不能被 AI 自动激活或改写恢复。
      if (actor == KnowledgeActor.aiAuto &&
          existing.status == SkillStatus.disabled) {
        throw const KnowledgeConflictException(
          'skill_disabled',
          '该技能已停用，AI 不能自动恢复',
        );
      }

      // 用户手写或锁定的技能，AI 只能提交改进建议，不能直接改写正文。
      if (actor == KnowledgeActor.aiAuto &&
          existing.isProtectedFromAiOverwrite) {
        final suggestion = SkillImprovementSuggestion(
          description: validDescription,
          contentMd: validContent,
          reason: (reason?.trim().isNotEmpty ?? false)
              ? reason!.trim()
              : '根据近期执行结果建议调整',
          sourceRefs: cleanRefs,
          createdAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        );
        await (db.update(
          db.assistantSkills,
        )..where((t) => t.id.equals(existing!.id))).write(
          AssistantSkillsCompanion(
            pendingSuggestionJson: Value(jsonEncode(suggestion.toJson())),
            updatedAt: Value(now),
          ),
        );
        final refreshed = (await findSkillById(existing.id))!;
        final outcome = SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'suggested',
          skill: refreshed,
        );
        if (operationId != null) {
          await _writeSafeReceipt(
            operationId: operationId,
            kind: 'skill_write',
            entityId: existing.id,
            payload: outcome.toSafeReceiptJson(),
            now: now,
          );
        }
        return outcome;
      }

      final nextStatus = status ?? existing.status;
      if (nextStatus == SkillStatus.deleted) {
        throw ArgumentError('请使用删除操作移除技能');
      }
      final unchanged =
          existing.name == validName &&
          existing.description == validDescription &&
          existing.contentMd == validContent &&
          existing.scopeKind == scopeKind &&
          existing.goalId == cleanGoalId &&
          existing.status == nextStatus &&
          existing.expectedOutcome == cleanOutcome;
      if (unchanged) {
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'unchanged',
          skill: existing,
        );
      }

      // 重命名时确保不与另一项未删除技能重名。
      if (existing.name != validName) {
        final collision = await findSkillByName(validName);
        if (collision != null && collision.id != existing.id) {
          throw KnowledgeConflictException(
            'duplicate_skill',
            '已存在同名技能「$validName」',
          );
        }
      }

      final previous = SkillPreviousVersion(
        revision: existing.revision,
        name: existing.name,
        description: existing.description,
        contentMd: existing.contentMd,
        status: existing.status,
        updatedAt: existing.updatedAt,
      );
      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(existing!.id))).write(
        AssistantSkillsCompanion(
          name: Value(validName),
          normalizedName: Value(normName),
          nameHash: Value(nameHash),
          description: Value(validDescription),
          contentMd: Value(validContent),
          contentHash: Value(contentHash),
          scopeKind: Value(scopeKind.code),
          goalId: Value(cleanGoalId),
          status: Value(nextStatus.code),
          revision: Value(nextRev),
          previousVersionJson: Value(jsonEncode(previous.toJson())),
          pendingSuggestionJson: actor == KnowledgeActor.userManual
              ? const Value(null)
              : const Value.absent(),
          evidenceRefsJson: Value(
            jsonEncode(cleanRefs.isEmpty ? existing.evidenceRefs : cleanRefs),
          ),
          expectedOutcome: Value(cleanOutcome ?? existing.expectedOutcome),
          updatedAt: Value(now),
        ),
      );
      final updated = (await findSkillById(existing.id))!;
      final outcome = SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: 'updated',
        skill: updated,
      );
      if (operationId != null) {
        await _writeSafeReceipt(
          operationId: operationId,
          kind: 'skill_write',
          entityId: existing.id,
          payload: outcome.toSafeReceiptJson(),
          now: now,
        );
      }
      return outcome;
    });
    if (result.status != 'unchanged') _notify();
    return result;
  }

  @override
  Future<SkillWriteResult> updateSkillStatus({
    required String id,
    required SkillStatus status,
    required KnowledgeActor actor,
    int? expectedRevision,
  }) async {
    if (status == SkillStatus.deleted) {
      throw ArgumentError('请使用明确的删除操作移除技能');
    }
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      if (actor == KnowledgeActor.aiAuto) await _requireLearning();
      final existing = await findSkillById(id);
      if (existing == null) {
        throw const KnowledgeConflictException('not_found', '技能不存在');
      }
      if (expectedRevision != null && existing.revision != expectedRevision) {
        throw const KnowledgeConflictException(
          'revision_conflict',
          '技能版本已变化，请刷新后重试',
        );
      }
      if (actor == KnowledgeActor.aiAuto) {
        if (existing.isProtectedFromAiOverwrite) {
          throw const KnowledgeConflictException(
            'authority_protected',
            '用户手写或已锁定的技能状态由用户控制',
          );
        }
        if (existing.status == SkillStatus.disabled && status.isSelectable) {
          throw const KnowledgeConflictException(
            'skill_disabled',
            '已停用的技能不能由 AI 自动重新启用',
          );
        }
      }
      if (existing.status == status) {
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'unchanged',
          skill: existing,
        );
      }
      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(existing.id))).write(
        AssistantSkillsCompanion(
          status: Value(status.code),
          revision: Value(nextRev),
          updatedAt: Value(now),
        ),
      );
      final updated = (await findSkillById(existing.id))!;
      return SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: status == SkillStatus.disabled ? 'disabled' : 'updated',
        skill: updated,
      );
    });
    if (result.status != 'unchanged') _notify();
    return result;
  }

  @override
  Future<SkillWriteResult> setSkillLocked({
    required String id,
    required bool locked,
  }) async {
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      final existing = await findSkillById(id);
      if (existing == null) {
        throw const KnowledgeConflictException('not_found', '技能不存在');
      }
      if (existing.locked == locked) {
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'unchanged',
          skill: existing,
        );
      }
      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(existing.id))).write(
        AssistantSkillsCompanion(
          locked: Value(locked),
          revision: Value(nextRev),
          updatedAt: Value(now),
        ),
      );
      return SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: 'updated',
        skill: (await findSkillById(existing.id))!,
      );
    });
    if (result.status != 'unchanged') _notify();
    return result;
  }

  @override
  Future<SkillWriteResult> rollbackSkill({required String id}) async {
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      final existing = await findSkillById(id);
      if (existing == null) {
        throw const KnowledgeConflictException('not_found', '技能不存在');
      }
      final prev = existing.previousVersion;
      if (prev == null) {
        throw const KnowledgeConflictException(
          'no_previous_version',
          '该技能没有可回退的上一版本',
        );
      }
      final swappedPrev = SkillPreviousVersion(
        revision: existing.revision,
        name: existing.name,
        description: existing.description,
        contentMd: existing.contentMd,
        status: existing.status,
        updatedAt: existing.updatedAt,
      );
      final normName = normalizeSkillName(prev.name);
      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(existing.id))).write(
        AssistantSkillsCompanion(
          name: Value(prev.name),
          normalizedName: Value(normName),
          nameHash: Value(knowledgeDigest(normName)),
          description: Value(prev.description),
          contentMd: Value(prev.contentMd),
          contentHash: Value(
            knowledgeDigest(normalizeKnowledgeBody(prev.contentMd)),
          ),
          status: Value(prev.status.code),
          revision: Value(nextRev),
          previousVersionJson: Value(jsonEncode(swappedPrev.toJson())),
          updatedAt: Value(now),
        ),
      );
      return SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: 'rolled_back',
        skill: (await findSkillById(existing.id))!,
      );
    });
    _notify();
    return result;
  }

  @override
  Future<SkillWriteResult> resolveSkillSuggestion({
    required String id,
    required bool accept,
  }) async {
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      final existing = await findSkillById(id);
      if (existing == null) {
        throw const KnowledgeConflictException('not_found', '技能不存在');
      }
      final suggestion = existing.pendingSuggestion;
      if (suggestion == null) {
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'unchanged',
          skill: existing,
        );
      }
      if (!accept) {
        await (db.update(
          db.assistantSkills,
        )..where((t) => t.id.equals(existing.id))).write(
          AssistantSkillsCompanion(
            pendingSuggestionJson: const Value(null),
            updatedAt: Value(now),
          ),
        );
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'updated',
          skill: (await findSkillById(existing.id))!,
        );
      }
      final prev = SkillPreviousVersion(
        revision: existing.revision,
        name: existing.name,
        description: existing.description,
        contentMd: existing.contentMd,
        status: existing.status,
        updatedAt: existing.updatedAt,
      );
      final nextRev = existing.revision + 1;
      await (db.update(
        db.assistantSkills,
      )..where((t) => t.id.equals(existing.id))).write(
        AssistantSkillsCompanion(
          description: Value(suggestion.description),
          contentMd: Value(suggestion.contentMd),
          contentHash: Value(
            knowledgeDigest(normalizeKnowledgeBody(suggestion.contentMd)),
          ),
          revision: Value(nextRev),
          previousVersionJson: Value(jsonEncode(prev.toJson())),
          pendingSuggestionJson: const Value(null),
          updatedAt: Value(now),
        ),
      );
      return SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: 'updated',
        skill: (await findSkillById(existing.id))!,
      );
    });
    if (result.status != 'unchanged') _notify();
    return result;
  }

  @override
  Future<SkillWriteResult> deleteSkill({
    required String id,
    required KnowledgeActor actor,
  }) async {
    final now = _nowMs();
    final result = await db.transaction(() async {
      await _lock();
      if (actor == KnowledgeActor.aiAuto) await _requireLearning();
      final row = await db
          .customSelect(
            'SELECT * FROM assistant_skills WHERE id = ? LIMIT 1',
            variables: [Variable.withString(id)],
          )
          .getSingleOrNull();
      if (row == null) {
        throw const KnowledgeConflictException('not_found', '技能不存在');
      }
      final existing = _skillFromRow(row);
      if (actor == KnowledgeActor.aiAuto &&
          existing.isProtectedFromAiOverwrite) {
        throw const KnowledgeConflictException(
          'authority_protected',
          'AI 不能删除用户编写或锁定的技能',
        );
      }
      if (existing.status == SkillStatus.deleted) {
        return SkillWriteResult(
          skillId: existing.id,
          revision: existing.revision,
          status: 'deleted',
        );
      }
      final nextRev = existing.revision + 1;
      await db.customUpdate(
        "UPDATE assistant_skills SET name='', normalized_name='', description='', "
        "content_md='', previous_version_json=NULL, pending_suggestion_json=NULL, "
        "evidence_refs_json='[]', expected_outcome=NULL, status='deleted', "
        'revision=?, updated_at=? WHERE id=?',
        variables: [
          Variable.withInt(nextRev),
          Variable.withInt(now),
          Variable.withString(existing.id),
        ],
      );
      await (db.delete(
        db.assistantSkillApplications,
      )..where((t) => t.skillId.equals(existing.id))).go();
      await db.customUpdate(
        "UPDATE operation_receipts SET result_json=? WHERE kind LIKE 'skill_%' AND entity_id=?",
        variables: [
          Variable.withString(
            jsonEncode({'id': existing.id, 'status': 'deleted'}),
          ),
          Variable.withString(existing.id),
        ],
      );
      return SkillWriteResult(
        skillId: existing.id,
        revision: nextRev,
        status: 'deleted',
      );
    });
    _notify();
    return result;
  }

  @override
  Future<SkillApplicationRecord> recordSkillApplication({
    required String skillId,
    required int skillRevision,
    String? missionId,
    String? goalId,
    String? expectedOutcome,
    Map<String, Object?>? userAdjustments,
  }) async {
    final cleanAdjustments =
        userAdjustments != null && userAdjustments.isNotEmpty
        ? Map<String, Object?>.unmodifiable(userAdjustments)
        : null;
    final now = _nowMs();
    final id = const Uuid().v4();
    final record = await db.transaction(() async {
      await _lock();
      await _requireLearning();
      final skill = await findSkillById(skillId);
      if (skill == null ||
          !skill.isAvailableFor(goalId) ||
          skillRevision < 1 ||
          skillRevision != skill.revision) {
        throw const KnowledgeConflictException('not_found', '关联技能不可用或版本已变化');
      }
      if (missionId != null) {
        final existingApp = await db
            .customSelect(
              'SELECT a.*, s.name AS skill_name '
              'FROM assistant_skill_applications a '
              'LEFT JOIN assistant_skills s ON s.id = a.skill_id '
              'WHERE a.skill_id = ? AND a.skill_revision = ? AND a.mission_id = ? '
              'LIMIT 1',
              variables: [
                Variable.withString(skillId),
                Variable.withInt(skillRevision),
                Variable.withString(missionId),
              ],
            )
            .getSingleOrNull();
        if (existingApp != null) {
          return _applicationFromRow(existingApp);
        }
        final mission = await (db.select(
          db.missions,
        )..where((t) => t.id.equals(missionId))).getSingleOrNull();
        if (mission == null ||
            mission.goalId != goalId ||
            mission.cancelledAt != null) {
          throw const KnowledgeConflictException(
            'invalid_target',
            '任务不属于当前目标或已取消',
          );
        }
      }
      await db
          .into(db.assistantSkillApplications)
          .insert(
            AssistantSkillApplicationsCompanion.insert(
              id: id,
              skillId: skillId,
              skillRevision: skillRevision,
              missionId: Value(missionId),
              goalId: Value(goalId),
              expectedOutcome: Value(expectedOutcome?.trim()),
              userAdjustmentsJson: Value(
                cleanAdjustments == null ? null : jsonEncode(cleanAdjustments),
              ),
              appliedAt: now,
              evaluationVersion: const Value(null),
              outcomeStatus: const Value('pending'),
              outcomeNote: const Value(null),
              evaluatedAt: const Value(null),
            ),
          );
      return SkillApplicationRecord(
        id: id,
        skillId: skillId,
        skillName: skill.name,
        skillRevision: skillRevision,
        missionId: missionId,
        goalId: goalId,
        expectedOutcome: expectedOutcome?.trim(),
        userAdjustments: cleanAdjustments,
        appliedAt: DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
        evaluationVersion: null,
        outcomeStatus: SkillOutcomeStatus.pending,
      );
    });
    _notify();
    return record;
  }

  @override
  Future<List<SkillApplicationRecord>> listSkillApplications({
    String? skillId,
    String? goalId,
    String? missionId,
    int limit = 20,
  }) async {
    final clauses = <String>[];
    final vars = <Variable>[];
    if (skillId != null) {
      clauses.add('a.skill_id = ?');
      vars.add(Variable.withString(skillId));
    }
    if (goalId != null) {
      clauses.add('a.goal_id = ?');
      vars.add(Variable.withString(goalId));
    }
    if (missionId != null) {
      clauses.add('a.mission_id = ?');
      vars.add(Variable.withString(missionId));
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    final rows = await db
        .customSelect(
          '''SELECT a.*,
                    s.name AS skill_name,
                    CASE
                      WHEN a.outcome_status IN ('effective', 'ineffective') AND (
                        m.id IS NULL OR m.cancelled_at IS NOT NULL
                        OR a.evaluation_version IS NULL
                        OR j.source_version IS NULL
                        OR j.status NOT IN ('ready', 'manual_ready')
                        OR a.evaluation_version <> j.source_version
                      ) THEN 'invalidated'
                      ELSE a.outcome_status
                    END AS derived_outcome_status
             FROM assistant_skill_applications a
             LEFT JOIN assistant_skills s ON s.id = a.skill_id
             LEFT JOIN missions m ON m.id = a.mission_id
             LEFT JOIN analysis_jobs j
               ON j.scope = 'mission' AND j.target_id = a.mission_id
             $where ORDER BY a.applied_at DESC, a.id DESC LIMIT ?''',
          variables: [...vars, Variable.withInt(limit.clamp(1, 100))],
        )
        .get();
    return [for (final row in rows) _applicationFromRow(row)];
  }

  @override
  Future<void> updateSkillApplicationOutcome({
    required String? goalId,
    required String applicationId,
    required SkillOutcomeStatus status,
    String? note,
  }) async {
    if (status == SkillOutcomeStatus.pending) {
      throw const KnowledgeConflictException(
        'attempt_required',
        '不能将技能验证结果改回待定',
      );
    }
    final cleanNote = note?.trim();
    final isConclusive =
        status == SkillOutcomeStatus.effective ||
        status == SkillOutcomeStatus.ineffective;
    if (isConclusive && (cleanNote == null || cleanNote.isEmpty)) {
      throw const KnowledgeConflictException(
        'basis_required',
        '判定技能有效或无效时必须说明执行报告、评价结果及方法实际使用依据',
      );
    }
    final now = _nowMs();
    await db.transaction(() async {
      await _lock();
      await _requireLearning();
      final existingApp = await db
          .customSelect(
            'SELECT id, goal_id FROM assistant_skill_applications WHERE id = ? LIMIT 1',
            variables: [Variable.withString(applicationId)],
          )
          .getSingleOrNull();
      if (existingApp == null) {
        throw KnowledgeConflictException(
          'not_found',
          '未找到技能应用记录「$applicationId」',
        );
      }
      if (existingApp.read<String?>('goal_id') != goalId) {
        throw const KnowledgeConflictException(
          'goal_mismatch',
          '该技能应用记录不属于当前目标',
        );
      }
      // 采纳只说明计划已保存；任务“已完成”也不等于方法有效。
      // 必须核实采纳后存在真实结束报告，且给出有效/无效结论前具备当前有效的任务评价与充分证据。
      final attempt = await db
          .customSelect(
            '''
        SELECT a.id,
               e.user_reported_result AS report_result,
               j.status AS job_status,
               j.source_version AS job_version,
               v.id AS version_id,
               v.structured_json AS structured_json
        FROM assistant_skill_applications a
        JOIN assistant_skills s ON s.id=a.skill_id AND s.status IN ('trial','active')
        JOIN missions m ON m.id=a.mission_id AND m.cancelled_at IS NULL
        JOIN execution_events e
          ON e.mission_id=m.id AND e.type='END' AND e.occurred_at>=a.applied_at
        LEFT JOIN analysis_jobs j
          ON j.scope='mission' AND j.target_id=m.id
        LEFT JOIN analysis_versions v
          ON v.scope='mission' AND v.target_id=m.id AND v.source_version=j.source_version
        WHERE a.id=? AND a.goal_id IS ? AND m.goal_id IS a.goal_id
          AND (s.scope_kind='personal' OR s.goal_id=a.goal_id)
          AND (
            a.outcome_status IN ('pending','inconclusive','invalidated')
            OR (
              a.outcome_status IN ('effective','ineffective')
              AND (
                a.evaluation_version IS NULL
                OR j.source_version IS NULL
                OR a.evaluation_version<>j.source_version
              )
            )
          )
        ORDER BY v.created_at DESC
        LIMIT 1
      ''',
            variables: [
              Variable.withString(applicationId),
              Variable<String>(goalId),
            ],
          )
          .getSingleOrNull();
      final reportResult = attempt?.read<String?>('report_result');
      if (attempt == null || reportResult == null) {
        throw const KnowledgeConflictException(
          'attempt_required',
          '需要当前目标下已实际尝试并有完成报告的待评价任务',
        );
      }
      final jobStatus = attempt.read<String?>('job_status');
      final jobVersion = attempt.read<int?>('job_version');
      final versionId = attempt.read<String?>('version_id');
      final evaluationReady =
          (jobStatus == 'ready' || jobStatus == 'manual_ready') &&
          versionId != null &&
          jobVersion != null;
      if (isConclusive) {
        if (!evaluationReady) {
          throw const KnowledgeConflictException(
            'evidence_insufficient',
            '任务尚无有效任务评价，证据不足时请保持 inconclusive',
          );
        }
        final evaluation = MissionEvaluation.tryParse(
          attempt.read<String?>('structured_json'),
        );
        if (evaluation == null) {
          throw const KnowledgeConflictException(
            'evidence_insufficient',
            '任务缺少结构化评价依据，证据不足时请保持 inconclusive',
          );
        }
        if (evaluation.evidenceStatus ==
                MissionEvidenceStatus.insufficientEvidence ||
            evaluation.evidenceStatus ==
                MissionEvidenceStatus.unreadableEvidence) {
          throw const KnowledgeConflictException(
            'evidence_insufficient',
            '任务评价证据不足或材料无法识别，请保持 inconclusive',
          );
        }
        if (status == SkillOutcomeStatus.effective &&
            (evaluation.evidenceStatus ==
                    MissionEvidenceStatus.conflictingEvidence ||
                evaluation.evidenceStatus == MissionEvidenceStatus.notMet)) {
          throw const KnowledgeConflictException(
            'evidence_insufficient',
            '任务未达成或存在证据冲突，不能判定技能有效',
          );
        }
        if (status == SkillOutcomeStatus.effective &&
            reportResult != 'COMPLETED') {
          throw const KnowledgeConflictException(
            'evidence_insufficient',
            '任务未完成，不能将技能判定为有效',
          );
        }
      }
      await (db.update(
        db.assistantSkillApplications,
      )..where((t) => t.id.equals(applicationId))).write(
        AssistantSkillApplicationsCompanion(
          evaluationVersion: Value(evaluationReady ? jobVersion : null),
          outcomeStatus: Value(status.code),
          outcomeNote: Value(cleanNote),
          evaluatedAt: Value(now),
        ),
      );
    });
    _notify();
  }

  String? _validateScopeGoal(KnowledgeScopeKind scope, String? goalId) {
    final trimmed = goalId?.trim();
    if (scope == KnowledgeScopeKind.personal) {
      if (trimmed != null && trimmed.isNotEmpty) {
        throw ArgumentError('个人作用域不能绑定 goalId');
      }
      return null;
    }
    if (trimmed == null || trimmed.isEmpty) {
      throw ArgumentError('目标作用域必须提供 goalId');
    }
    return trimmed;
  }

  List<String> _cleanRefs(List<String> refs) => <String>{
    for (final ref in refs)
      if (ref.trim().isNotEmpty) ref.trim(),
  }.toList();

  Future<Map<String, Object?>?> _readReceipt(
    String operationId, {
    required String expectedKind,
  }) async {
    final row = await db
        .customSelect(
          'SELECT kind, result_json FROM operation_receipts WHERE id = ? LIMIT 1',
          variables: [Variable.withString(operationId)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    if (row.read<String>('kind') != expectedKind) {
      throw const KnowledgeConflictException(
        'operation_conflict',
        '同一操作编号已用于其他写入操作',
      );
    }
    try {
      final decoded = jsonDecode(row.read<String>('result_json'));
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeSafeReceipt({
    required String operationId,
    required String kind,
    required String entityId,
    required Map<String, Object?> payload,
    required int now,
  }) async {
    await db.customUpdate(
      'INSERT OR IGNORE INTO operation_receipts(id, kind, entity_id, fingerprint, result_json, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      variables: [
        Variable.withString(operationId),
        Variable.withString(kind),
        Variable.withString(entityId),
        Variable.withString(
          knowledgeDigest('$kind:$entityId:${payload['revision']}'),
        ),
        Variable.withString(jsonEncode(payload)),
        Variable.withInt(now),
      ],
    );
  }

  NoteWriteResult _noteResultFromReceipt(Map<String, Object?> receipt) =>
      NoteWriteResult(
        noteId: receipt['id'] as String? ?? '',
        revision: receipt['revision'] as int? ?? 1,
        status: receipt['status'] as String? ?? 'unchanged',
      );

  SkillWriteResult _skillResultFromReceipt(Map<String, Object?> receipt) =>
      SkillWriteResult(
        skillId: receipt['id'] as String? ?? '',
        revision: receipt['revision'] as int? ?? 1,
        status: receipt['status'] as String? ?? 'unchanged',
      );

  AssistantNote _noteFromRow(QueryRow row) {
    final rawRefs = row.read<String>('source_refs_json');
    final refs = _parseStringListJson(rawRefs);
    final expiresAt = row.read<int?>('expires_at');
    final forgottenAt = row.read<int?>('forgotten_at');
    return AssistantNote(
      id: row.read<String>('id'),
      scopeKind: KnowledgeScopeKind.parse(row.read<String>('scope_kind')),
      goalId: row.read<String?>('goal_id'),
      title: row.read<String>('title'),
      contentMd: row.read<String>('content_md'),
      origin: NoteOrigin.parse(row.read<String>('origin')),
      revision: row.read<int>('revision'),
      sourceRefs: refs,
      expiresAt: expiresAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresAt, isUtc: true),
      forgotten: row.read<int>('forgotten') == 1,
      forgottenAt: forgottenAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(forgottenAt, isUtc: true),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
    );
  }

  AssistantSkill _skillFromRow(QueryRow row) => AssistantSkill(
    id: row.read<String>('id'),
    name: row.read<String>('name'),
    description: row.read<String>('description'),
    contentMd: row.read<String>('content_md'),
    scopeKind: KnowledgeScopeKind.parse(row.read<String>('scope_kind')),
    goalId: row.read<String?>('goal_id'),
    ownership: SkillOwnership.parse(row.read<String>('ownership')),
    status: SkillStatus.parse(row.read<String>('status')),
    locked: row.read<int>('locked') == 1,
    revision: row.read<int>('revision'),
    previousVersion: SkillPreviousVersion.tryParse(
      row.read<String?>('previous_version_json'),
    ),
    pendingSuggestion: SkillImprovementSuggestion.tryParse(
      row.read<String?>('pending_suggestion_json'),
    ),
    evidenceRefs: _parseStringListJson(row.read<String>('evidence_refs_json')),
    expectedOutcome: row.read<String?>('expected_outcome'),
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      row.read<int>('created_at'),
      isUtc: true,
    ),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      row.read<int>('updated_at'),
      isUtc: true,
    ),
  );

  SkillApplicationRecord _applicationFromRow(QueryRow row) {
    final evaluatedAt = row.read<int?>('evaluated_at');
    final rawAdjustments = row.read<String?>('user_adjustments_json');
    Map<String, Object?>? adjustments;
    if (rawAdjustments != null && rawAdjustments.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAdjustments);
        if (decoded is Map && decoded.isNotEmpty) {
          adjustments = Map<String, Object?>.unmodifiable(
            Map<String, Object?>.from(decoded),
          );
        }
      } on FormatException {
        adjustments = null;
      }
    }
    return SkillApplicationRecord(
      id: row.read<String>('id'),
      skillId: row.read<String>('skill_id'),
      skillName: row.read<String?>('skill_name'),
      skillRevision: row.read<int>('skill_revision'),
      missionId: row.read<String?>('mission_id'),
      goalId: row.read<String?>('goal_id'),
      expectedOutcome: row.read<String?>('expected_outcome'),
      userAdjustments: adjustments,
      appliedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('applied_at'),
        isUtc: true,
      ),
      evaluationVersion: row.read<int?>('evaluation_version'),
      outcomeStatus: SkillOutcomeStatus.parse(
        row.data.containsKey('derived_outcome_status')
            ? row.read<String>('derived_outcome_status')
            : row.read<String>('outcome_status'),
      ),
      outcomeNote: row.read<String?>('outcome_note'),
      evaluatedAt: evaluatedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(evaluatedAt, isUtc: true),
    );
  }

  List<String> _parseStringListJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
    } on FormatException {
      return const [];
    }
  }
}
