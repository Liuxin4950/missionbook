import '../entities/assistant_knowledge.dart';

/// 两次装配之间首次出现的条目可能已经被修改、遗忘或停用。
typedef KnowledgeFingerprint = ({String value, bool initial});

/// 笔记写入结果；通用回执只记录稳定标识、版本与状态，不暴露正文或标题。
final class NoteWriteResult {
  const NoteWriteResult({
    required this.noteId,
    required this.revision,
    required this.status,
    this.note,
  });

  final String noteId;
  final int revision;

  /// `created` / `updated` / `unchanged` / `forgotten`
  final String status;
  final AssistantNote? note;

  /// 安全操作回执：不含正文、标题或搜索词。
  Map<String, Object?> toSafeReceiptJson() => {
    'id': noteId,
    'revision': revision,
    'status': status,
  };
}

/// 技能写入结果；通用回执同样只保存标识、版本与状态。
final class SkillWriteResult {
  const SkillWriteResult({
    required this.skillId,
    required this.revision,
    required this.status,
    this.skill,
  });

  final String skillId;
  final int revision;

  /// `created` / `updated` / `unchanged` / `suggested` / `rolled_back` / `disabled` / `deleted`
  final String status;
  final AssistantSkill? skill;

  Map<String, Object?> toSafeReceiptJson() => {
    'id': skillId,
    'revision': revision,
    'status': status,
  };
}

typedef KnowledgeContextSnapshot = ({
  String revision,
  bool autoLearningEnabled,
  bool memoryContextEnabled,
  Map<String, KnowledgeFingerprint> fingerprints,
});

/// 助手笔记、独立技能、技能实测应用记录与学习开关的统一仓储契约。
abstract interface class AssistantKnowledgeRepository {
  Stream<void> get changes;

  /// 笔记与技能的综合事实版本（更正、忘记、停用、回退、到期均反映），用于失效旧投影。
  Future<String> contextRevision();

  /// 返回综合事实版本及按条目细分的指纹（`n:<id>`、`s:<id>`），
  /// 供会话区分“纯新增”与“修改/撤回/禁用”。
  Future<KnowledgeContextSnapshot> contextSnapshot();

  /// 在同一本地事务中复核模型读到的版本，再提交学习和后续检查。
  Future<bool> commitLearningDecision(
    String? revision,
    Future<bool> Function() commit,
  );

  // ---- 自动学习与记忆访问独立开关 ----

  Future<bool> isAutoLearningEnabled();
  Future<void> saveAutoLearningEnabled(bool enabled);
  Future<bool> isMemoryContextEnabled();
  Future<void> saveMemoryContextEnabled(bool enabled);

  // ---- 分段 Markdown 笔记 ----

  Future<List<AssistantNote>> listNotes({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    bool includeExpired = false,
    String? search,
  });

  Future<AssistantNote?> findNote({
    required KnowledgeScopeKind scopeKind,
    String? goalId,
    required String title,
  });

  Future<AssistantNote?> findNoteById(String id);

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
  });

  /// 彻底忘记一条笔记：清除标题、正文和来源引用，保留最小无正文墓碑，
  /// 使依赖它的 AI 技能与待处理上下文失效，不删除原始任务/对话/导出文件。
  Future<NoteWriteResult> forgetNote({
    int? expectedRevision,
    String? id,
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    String? title,
    required KnowledgeActor actor,
    String? operationId,
  });

  // ---- 独立技能 ----

  Future<List<AssistantSkill>> listSkills({
    KnowledgeScopeKind? scopeKind,
    String? goalId,
    Set<SkillStatus>? statuses,
    String? search,
  });

  Future<AssistantSkill?> findSkillByName(String name);
  Future<AssistantSkill?> findSkillById(String id);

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
  });

  Future<SkillWriteResult> updateSkillStatus({
    required String id,
    required SkillStatus status,
    required KnowledgeActor actor,
    int? expectedRevision,
  });

  Future<SkillWriteResult> setSkillLocked({
    required String id,
    required bool locked,
  });

  Future<SkillWriteResult> rollbackSkill({required String id});

  Future<SkillWriteResult> resolveSkillSuggestion({
    required String id,
    required bool accept,
  });

  Future<SkillWriteResult> deleteSkill({
    required String id,
    required KnowledgeActor actor,
  });

  // ---- 技能实际采用与检验记录 ----

  Future<SkillApplicationRecord> recordSkillApplication({
    required String skillId,
    required int skillRevision,
    String? missionId,
    String? goalId,
    String? expectedOutcome,
    Map<String, Object?>? userAdjustments,
  });

  Future<List<SkillApplicationRecord>> listSkillApplications({
    String? skillId,
    String? goalId,
    String? missionId,
    int limit = 20,
  });

  Future<void> updateSkillApplicationOutcome({
    required String? goalId,
    required String applicationId,
    required SkillOutcomeStatus status,
    String? note,
  });
}
