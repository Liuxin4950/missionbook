import 'dart:convert';

import '../../domain/entities/assistant_knowledge.dart';
import '../../domain/repositories/assistant_knowledge_repository.dart';

/// 本轮装配给主会话或后台主动规划的笔记与独立技能只读上下文。
final class KnowledgeContextResult {
  const KnowledgeContextResult({
    this.blocks = const {},
    required this.injected,
    this.revision,
    this.stateFingerprints = const {},
    this.noteRevisions = const {},
    this.skillRevisions = const {},
    this.unreadNotes = const [],
    this.unreadSkills = const [],
    this.warning,
    this.memoryContextEnabled = false,
    this.autoLearningEnabled = false,
  });

  final Map<String, Object?> blocks;
  String get text => isEmpty ? '' : jsonEncode(blocks);
  final List<Map<String, Object?>> injected;
  final String? revision;
  final Map<String, KnowledgeFingerprint> stateFingerprints;
  final Map<String, int> noteRevisions;
  final Map<String, int> skillRevisions;
  final List<Map<String, Object?>> unreadNotes;
  final List<String> unreadSkills;
  final String? warning;
  final bool memoryContextEnabled;
  final bool autoLearningEnabled;

  bool get isEmpty => blocks.isEmpty;

  String get modelGuidance {
    if (warning != null) return '本轮笔记与个人技能读取失败，不能据此断言没有记忆。';
    final access = !memoryContextEnabled
        ? '已关闭记忆读取，不查询私人笔记与技能'
        : isEmpty
        ? '记忆读取已开启，本轮范围没有展开的笔记或个人技能'
        : '记忆读取已开启，先用本轮笔记与技能目录';
    return '$access。自动学习${autoLearningEnabled ? "已开启" : "已关闭，不主动写观察或技能"}。';
  }
}

/// 笔记与独立技能的统一应用层服务（唯一读写与上下文装配入口）。
///
/// 主会话工具、后台主动规划和设置页均共用本服务，确保权限、权威覆盖、
/// 自动学习开关、墓碑遗忘与技能版本管理全项目单一来源。
class AssistantKnowledgeService {
  AssistantKnowledgeService(this.repository, {DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.now().toUtc());

  static const readWarning = '本轮个人笔记与技能暂时无法读取，回答可能缺少已保存的个人偏好。下次发送时会重试。';
  static const defaultTokenBudget = 900;
  static const defaultProactiveTokenBudget = 1600;
  static const _maxInlineNoteRunes = 400;
  static const _maxInlineSkillRunes = 1200;

  final AssistantKnowledgeRepository repository;
  final DateTime Function() _clock;

  Stream<void> get changes => repository.changes;
  Future<String> contextRevision() => repository.contextRevision();

  // ---- 独立控制开关 ----

  Future<bool> isAutoLearningEnabled() => repository.isAutoLearningEnabled();
  Future<void> saveAutoLearningEnabled(bool enabled) =>
      repository.saveAutoLearningEnabled(enabled);

  Future<bool> isMemoryContextEnabled() => repository.isMemoryContextEnabled();
  Future<void> saveMemoryContextEnabled(bool enabled) =>
      repository.saveMemoryContextEnabled(enabled);

  // ---- 笔记读写 ----

  Future<List<AssistantNote>> listNotes({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    bool includeExpired = false,
    String? search,
  }) => repository.listNotes(
    scopeKind: scopeKind,
    goalId: goalId,
    includeExpired: includeExpired,
    search: search,
  );

  Future<AssistantNote?> findNote({
    required KnowledgeScopeKind scopeKind,
    String? goalId,
    required String title,
  }) => repository.findNote(scopeKind: scopeKind, goalId: goalId, title: title);

  Future<AssistantNote?> findNoteById(String id) => repository.findNoteById(id);

  Future<NoteWriteResult> writeNote({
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
  }) => repository.upsertNote(
    scopeKind: scopeKind,
    goalId: goalId,
    title: title,
    contentMd: contentMd,
    origin: origin,
    actor: actor,
    sourceRefs: sourceRefs,
    expiresAt: expiresAt,
    expectedRevision: expectedRevision,
    operationId: operationId,
  );

  Future<NoteWriteResult> forgetNote({
    int? expectedRevision,
    String? id,
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    String? title,
    required KnowledgeActor actor,
    String? operationId,
  }) => repository.forgetNote(
    expectedRevision: expectedRevision,
    id: id,
    scopeKind: scopeKind,
    goalId: goalId,
    title: title,
    actor: actor,
    operationId: operationId,
  );

  // ---- 独立技能读写 ----

  Future<List<AssistantSkill>> listSkills({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    Set<SkillStatus>? statuses,
    String? search,
  }) => repository.listSkills(
    scopeKind: scopeKind,
    goalId: goalId,
    statuses: statuses,
    search: search,
  );

  Future<AssistantSkill?> findSkillByName(String name) =>
      repository.findSkillByName(name);

  Future<AssistantSkill?> findSkillById(String id) =>
      repository.findSkillById(id);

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
  }) => repository.saveSkill(
    id: id,
    name: name,
    description: description,
    contentMd: contentMd,
    scopeKind: scopeKind,
    goalId: goalId,
    actor: actor,
    status: status,
    evidenceRefs: evidenceRefs,
    expectedOutcome: expectedOutcome,
    reason: reason,
    expectedRevision: expectedRevision,
    operationId: operationId,
  );

  Future<SkillWriteResult> updateSkillStatus({
    required String id,
    required SkillStatus status,
    required KnowledgeActor actor,
    int? expectedRevision,
  }) => repository.updateSkillStatus(
    id: id,
    status: status,
    actor: actor,
    expectedRevision: expectedRevision,
  );

  Future<SkillWriteResult> setSkillLocked({
    required String id,
    required bool locked,
  }) => repository.setSkillLocked(id: id, locked: locked);

  Future<SkillWriteResult> rollbackSkill({required String id}) =>
      repository.rollbackSkill(id: id);

  Future<SkillWriteResult> resolveSkillSuggestion({
    required String id,
    required bool accept,
  }) => repository.resolveSkillSuggestion(id: id, accept: accept);

  Future<SkillWriteResult> deleteSkill({
    required String id,
    required KnowledgeActor actor,
  }) => repository.deleteSkill(id: id, actor: actor);

  // ---- 技能采纳与实测检验 ----

  Future<SkillApplicationRecord> recordSkillApplication({
    required String skillId,
    required int skillRevision,
    String? missionId,
    String? goalId,
    String? expectedOutcome,
    Map<String, Object?>? userAdjustments,
  }) => repository.recordSkillApplication(
    skillId: skillId,
    skillRevision: skillRevision,
    missionId: missionId,
    goalId: goalId,
    expectedOutcome: expectedOutcome,
    userAdjustments: userAdjustments,
  );

  Future<List<SkillApplicationRecord>> listSkillApplications({
    String? skillId,
    String? goalId,
    String? missionId,
    int limit = 20,
  }) => repository.listSkillApplications(
    skillId: skillId,
    goalId: goalId,
    missionId: missionId,
    limit: limit,
  );

  Future<void> updateSkillApplicationOutcome({
    required String? goalId,
    required String applicationId,
    required SkillOutcomeStatus status,
    String? note,
  }) => repository.updateSkillApplicationOutcome(
    goalId: goalId,
    applicationId: applicationId,
    status: status,
    note: note,
  );

  /// 装配当前轮次可用的笔记与技能上下文：
  /// - 禁止访问记忆时绝不向模型发送任何笔记或个人技能；
  /// - 优先载入个人明确偏好与当前目标笔记，余额用于未读目录；
  /// - 后台规划（[includeSkillBodies]=true）无工具调用能力，预先提供相关技能正文与实测记录，
  ///   目录中的技能可按名补读。
  Future<KnowledgeContextResult> assembleContext({
    String? goalId,
    String? topic,
    int tokenBudget = defaultTokenBudget,
    bool includeSkillCatalog = true,
    bool includeSkillBodies = false,
    Set<String> requestedSkillNames = const {},
  }) async {
    try {
      final snapshot = await repository.contextSnapshot();
      if (!snapshot.memoryContextEnabled) {
        return KnowledgeContextResult(
          injected: [],
          // 后台规划提交时必须能与仓储版本核对，开关状态独立表达。
          revision: snapshot.revision,
          autoLearningEnabled: snapshot.autoLearningEnabled,
        );
      }
      final revision = snapshot.revision;
      final now = _clock().toUtc();
      final cleanGoalId = goalId?.trim().isEmpty == true
          ? null
          : goalId?.trim();
      final personalNotes = (await repository.listNotes(
        scopeKind: KnowledgeScopeKind.personal,
      )).where((n) => !n.isExpiredAt(now)).toList();
      final goalNotes = cleanGoalId == null
          ? const <AssistantNote>[]
          : (await repository.listNotes(
              scopeKind: KnowledgeScopeKind.goal,
              goalId: cleanGoalId,
            )).where((n) => !n.isExpiredAt(now)).toList();

      // 同一优先级中，用户本轮点名的笔记先占用正文预算，其余保持仓储顺序。
      final topicLower = topic?.trim().toLowerCase() ?? '';
      Iterable<AssistantNote> byTopic(Iterable<AssistantNote> notes) {
        if (topicLower.isEmpty) return notes;
        bool mentioned(AssistantNote note) =>
            topicLower.contains(note.title.toLowerCase());
        return notes
            .where(mentioned)
            .followedBy(notes.where((n) => !mentioned(n)));
      }

      final orderedNotes = <AssistantNote>[
        ...byTopic(personalNotes.where((n) => n.origin.isUserAuthority)),
        ...byTopic(goalNotes),
        ...byTopic(personalNotes.where((n) => !n.origin.isUserAuthority)),
      ];

      final injected = <Map<String, Object?>>[];
      final noteRevisions = <String, int>{};
      final skillRevisions = <String, int>{};
      final unreadNotes = <Map<String, Object?>>[];
      final unreadSkills = <String>[];
      final blocks = <String, List<Object>>{};
      var remainingWeight = tokenBudget * 10;
      // 请求补读时保留空间；目录、未读提示和效果记录也计入同一份预算。
      var reserved = requestedSkillNames.isNotEmpty
          ? remainingWeight * 3 ~/ 4
          : includeSkillCatalog
          ? remainingWeight ~/ 4
          : 0;
      bool append(String key, Object value) {
        final w = blocks.containsKey(key)
            ? _weight(jsonEncode(value)) + 4
            : _weight(
                jsonEncode({
                  key: [value],
                }),
              );
        if (w > remainingWeight - reserved) return false;
        remainingWeight -= w;
        (blocks[key] ??= []).add(value);
        return true;
      }

      for (final note in orderedNotes) {
        final runes = note.contentMd.runes
            .take(_maxInlineNoteRunes + 1)
            .toList();
        final truncated = runes.length > _maxInlineNoteRunes;
        final entry = <String, Object?>{
          'title': note.title,
          'origin': note.origin.code,
          'revision': note.revision,
          'content': truncated
              ? '${String.fromCharCodes(runes.take(_maxInlineNoteRunes))}…'
              : note.contentMd,
          if (note.expiresAt != null)
            'expiresAt': note.expiresAt!.toUtc().toIso8601String(),
          if (truncated) 'truncated': true,
        };
        final key = note.scopeKind == KnowledgeScopeKind.goal
            ? 'goalNotes'
            : 'personalNotes';
        if (!append(key, entry)) {
          unreadNotes.add({'scope': note.scopeKind.code, 'title': note.title});
          continue;
        }
        noteRevisions[note.id] = note.revision;
        injected.add({
          'id': note.id,
          'kind': 'note',
          'scope': note.scopeKind.code,
          'title': note.title,
          'origin': note.origin.code,
          'revision': note.revision,
        });
      }
      reserved = 0;
      if (includeSkillCatalog) {
        final allSelectable = await repository.listSkills(
          statuses: const {SkillStatus.active, SkillStatus.trial},
        );
        final scopedSkills = [
          for (final skill in allSelectable)
            if (skill.isAvailableFor(cleanGoalId)) skill,
        ];
        if (scopedSkills.isNotEmpty) {
          final loadedBodies = <String>{};
          final normalizedRequested = {
            for (final name in requestedSkillNames) normalizeSkillName(name),
          };
          // 先排被显式请求、当前目标专属、再按关键词匹配排序。
          final prioritized = List<AssistantSkill>.of(scopedSkills)
            ..sort((a, b) {
              int score(AssistantSkill s) {
                var v = 0;
                if (normalizedRequested.contains(normalizeSkillName(s.name))) {
                  v += 100;
                }
                if (cleanGoalId != null && s.goalId == cleanGoalId) v += 40;
                if (topicLower.isNotEmpty &&
                    (topicLower.contains(s.name.toLowerCase()) ||
                        s.name.toLowerCase().contains(topicLower) ||
                        s.description.toLowerCase().contains(topicLower))) {
                  v += 20;
                }
                if (s.status == SkillStatus.active) v += 5;
                return v;
              }

              return score(b).compareTo(score(a));
            });

          for (final skill in prioritized) {
            if (includeSkillBodies) {
              final shouldLoadBody =
                  normalizedRequested.contains(
                    normalizeSkillName(skill.name),
                  ) ||
                  (cleanGoalId != null && skill.goalId == cleanGoalId) ||
                  loadedBodies.length < 3;
              if (shouldLoadBody) {
                final runes = skill.contentMd.runes
                    .take(_maxInlineSkillRunes + 1)
                    .toList();
                final truncated = runes.length > _maxInlineSkillRunes;
                final bodyEntry = <String, Object?>{
                  'name': skill.name,
                  'revision': skill.revision,
                  'status': skill.status.code,
                  'ownership': skill.ownership.code,
                  'locked': skill.locked,
                  'content': truncated
                      ? '${String.fromCharCodes(runes.take(_maxInlineSkillRunes))}…'
                      : skill.contentMd,
                  if (skill.expectedOutcome != null)
                    'expectedOutcome': skill.expectedOutcome,
                  if (truncated) 'truncated': true,
                };
                if (append('skills', bodyEntry)) {
                  loadedBodies.add(skill.id);
                  skillRevisions[skill.id] = skill.revision;
                  injected.add({
                    'id': skill.id,
                    'kind': 'skill',
                    'name': skill.name,
                    'status': skill.status.code,
                    'revision': skill.revision,
                  });
                }
              }
            }
          }
          // 仅传未加载技能的目录，正文中已有名称和状态。
          for (final skill in prioritized) {
            if (loadedBodies.contains(skill.id)) continue;
            if (append('skillCatalog', {
              'name': skill.name,
              'description': skill.description,
              'scope': skill.scopeKind.code,
              'status': skill.status.code,
            })) {
              skillRevisions[skill.id] = skill.revision;
              unreadSkills.add(skill.name);
            }
          }
        }
        if (includeSkillBodies && cleanGoalId != null) {
          final apps = await repository.listSkillApplications(
            goalId: cleanGoalId,
            limit: 10,
          );
          for (final app in apps) {
            if (skillRevisions.containsKey(app.skillId)) {
              append('skillApplications', app.toJson());
            }
          }
        }
      }
      for (final note in unreadNotes) {
        if (!append('unreadNotes', note)) break;
      }

      if (revision != await repository.contextRevision()) {
        return const KnowledgeContextResult(injected: [], warning: readWarning);
      }
      return KnowledgeContextResult(
        blocks: blocks,
        injected: injected,
        revision: revision,
        stateFingerprints: snapshot.fingerprints,
        memoryContextEnabled: snapshot.memoryContextEnabled,
        autoLearningEnabled: snapshot.autoLearningEnabled,
        noteRevisions: noteRevisions,
        skillRevisions: skillRevisions,
        unreadNotes: unreadNotes,
        unreadSkills: unreadSkills,
      );
    } catch (_) {
      return const KnowledgeContextResult(injected: [], warning: readWarning);
    }
  }

  static int _weight(String value) {
    var weight = 0;
    for (final rune in value.runes) {
      weight += rune < 128
          ? 4
          : rune >= 0x3400 && rune <= 0x9fff
          ? 8
          : rune > 0xffff
          ? 30
          : 15;
    }
    return weight;
  }
}
