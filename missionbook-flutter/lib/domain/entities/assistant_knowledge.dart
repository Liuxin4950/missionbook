import 'dart:convert';

/// 内置规划指南名称始终只读，不允许被个人或 AI 技能覆盖。
const reservedBuiltinSkillNames = <String>{
  'planning',
  'planning-schedule',
  'workspace',
  'tasks',
  'memory',
  'sources',
  'presentation',
  'personal',
};

/// 笔记或技能的作用域。
enum KnowledgeScopeKind {
  personal('personal'),
  goal('goal');

  const KnowledgeScopeKind(this.code);
  final String code;

  static KnowledgeScopeKind parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知作用域：$raw');
  }
}

/// 笔记来源权威等级：用户明确表达与手工维护始终优先于 AI 观察。
enum NoteOrigin {
  userStated('user_stated'),
  userManual('user_manual'),
  aiObserved('ai_observed');

  const NoteOrigin(this.code);
  final String code;

  bool get isUserAuthority => this == userStated || this == userManual;

  static NoteOrigin parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知笔记来源：$raw');
  }
}

/// 写入发起方；统一写入口据此执行自动学习开关、权威覆盖与锁定保护。
enum KnowledgeActor {
  /// 用户在设置页直接手工维护；关闭自动学习时依然允许。
  userManual,

  /// 当前对话轮次中用户明确陈述或更正。
  userStated,

  /// 助手或后台主动规划的自主观察与方法改进；受自动学习开关约束。
  aiAuto,
}

/// 一段可独立读写的 Markdown 笔记。
final class AssistantNote {
  AssistantNote({
    required this.id,
    required this.scopeKind,
    required this.goalId,
    required this.title,
    required this.contentMd,
    required this.origin,
    required this.revision,
    List<String> sourceRefs = const [],
    this.expiresAt,
    this.forgotten = false,
    this.forgottenAt,
    required this.createdAt,
    required this.updatedAt,
  }) : sourceRefs = List.unmodifiable(sourceRefs);

  final String id;
  final KnowledgeScopeKind scopeKind;
  final String? goalId;
  final String title;
  final String contentMd;
  final NoteOrigin origin;
  final int revision;
  final List<String> sourceRefs;
  final DateTime? expiresAt;
  final bool forgotten;
  final DateTime? forgottenAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool isExpiredAt(DateTime now) =>
      expiresAt != null && !expiresAt!.isAfter(now);

  Map<String, Object?> toSummaryJson({bool includeContent = false}) => {
    'id': id,
    'scope': scopeKind.code,
    'goalId': ?goalId,
    'title': title,
    'origin': origin.code,
    'revision': revision,
    if (sourceRefs.isNotEmpty) 'sourceRefs': sourceRefs,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (includeContent) 'content': contentMd,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

/// 技能归属：用户编写或锁定的技能只能由 AI 提交改进建议，不能直接改写正文。
enum SkillOwnership {
  ai('ai'),
  user('user');

  const SkillOwnership(this.code);
  final String code;

  static SkillOwnership parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知技能归属：$raw');
  }
}

/// 独立技能生命周期状态。
enum SkillStatus {
  trial('trial'),
  active('active'),
  disabled('disabled'),
  deleted('deleted');

  const SkillStatus(this.code);
  final String code;

  bool get isSelectable => this == trial || this == active;

  static SkillStatus parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知技能状态：$raw');
  }
}

/// 保留一份可恢复的上一版本快照，用于设置页查看变化与一键回退。
final class SkillPreviousVersion {
  const SkillPreviousVersion({
    required this.revision,
    required this.name,
    required this.description,
    required this.contentMd,
    required this.status,
    required this.updatedAt,
  });

  final int revision;
  final String name;
  final String description;
  final String contentMd;
  final SkillStatus status;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'revision': revision,
    'name': name,
    'description': description,
    'contentMd': contentMd,
    'status': status.code,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static SkillPreviousVersion? tryParse(Object? raw) {
    if (raw == null) return null;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return null;
      return SkillPreviousVersion(
        revision: decoded['revision'] as int,
        name: decoded['name'] as String,
        description: decoded['description'] as String,
        contentMd: decoded['contentMd'] as String,
        status: SkillStatus.parse(decoded['status']),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          decoded['updatedAt'] as int,
          isUtc: true,
        ),
      );
    } on Object {
      return null;
    }
  }
}

/// AI 对用户手写或锁定技能提出的改进建议，等待用户决定采纳或忽略。
final class SkillImprovementSuggestion {
  SkillImprovementSuggestion({
    required this.description,
    required this.contentMd,
    required this.reason,
    List<String> sourceRefs = const [],
    required this.createdAt,
  }) : sourceRefs = List.unmodifiable(sourceRefs);

  final String description;
  final String contentMd;
  final String reason;
  final List<String> sourceRefs;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'description': description,
    'contentMd': contentMd,
    'reason': reason,
    'sourceRefs': sourceRefs,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };

  static SkillImprovementSuggestion? tryParse(Object? raw) {
    if (raw == null) return null;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return null;
      return SkillImprovementSuggestion(
        description: decoded['description'] as String,
        contentMd: decoded['contentMd'] as String,
        reason: decoded['reason'] as String,
        sourceRefs: [
          for (final item in decoded['sourceRefs'] as List? ?? const [])
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ],
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          decoded['createdAt'] as int,
          isUtc: true,
        ),
      );
    } on Object {
      return null;
    }
  }
}

/// 一项独立可复用的 Markdown 技能（仅说明文字，不能执行脚本或扩展权限）。
final class AssistantSkill {
  AssistantSkill({
    required this.id,
    required this.name,
    required this.description,
    required this.contentMd,
    required this.scopeKind,
    required this.goalId,
    required this.ownership,
    required this.status,
    required this.locked,
    required this.revision,
    this.previousVersion,
    this.pendingSuggestion,
    List<String> evidenceRefs = const [],
    this.expectedOutcome,
    required this.createdAt,
    required this.updatedAt,
  }) : evidenceRefs = List.unmodifiable(evidenceRefs);

  final String id;
  final String name;
  final String description;
  final String contentMd;
  final KnowledgeScopeKind scopeKind;
  final String? goalId;
  final SkillOwnership ownership;
  final SkillStatus status;
  final bool locked;
  final int revision;
  final SkillPreviousVersion? previousVersion;
  final SkillImprovementSuggestion? pendingSuggestion;
  final List<String> evidenceRefs;
  final String? expectedOutcome;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool isAvailableFor(String? currentGoalId) =>
      status.isSelectable &&
      (scopeKind == KnowledgeScopeKind.personal ||
          (currentGoalId != null && goalId == currentGoalId));

  bool get isProtectedFromAiOverwrite =>
      ownership == SkillOwnership.user || locked;

  Map<String, Object?> toCatalogJson({bool includeContent = false}) => {
    'id': id,
    'name': name,
    'description': description,
    'scope': scopeKind.code,
    'goalId': ?goalId,
    'ownership': ownership.code,
    'status': status.code,
    'locked': locked,
    'revision': revision,
    if (expectedOutcome != null && expectedOutcome!.trim().isNotEmpty)
      'expectedOutcome': expectedOutcome,
    if (evidenceRefs.isNotEmpty) 'evidenceRefs': evidenceRefs,
    if (includeContent) 'content': contentMd,
    'hasPreviousVersion': previousVersion != null,
    'hasPendingSuggestion': pendingSuggestion != null,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

/// 实际采纳某版本技能后的检验结果；未实际使用过的方法不生成记录，也不计成败。
enum SkillOutcomeStatus {
  pending('pending'),
  effective('effective'),
  ineffective('ineffective'),
  inconclusive('inconclusive'),
  invalidated('invalidated');

  const SkillOutcomeStatus(this.code);
  final String code;

  static SkillOutcomeStatus parse(Object? raw) {
    for (final value in values) {
      if (value.code == raw) return value;
    }
    throw FormatException('未知技能验证结果：$raw');
  }
}

final class SkillApplicationRecord {
  const SkillApplicationRecord({
    required this.id,
    required this.skillId,
    required this.skillName,
    required this.skillRevision,
    required this.missionId,
    required this.goalId,
    required this.expectedOutcome,
    this.userAdjustments,
    required this.appliedAt,
    this.evaluationVersion,
    required this.outcomeStatus,
    this.outcomeNote,
    this.evaluatedAt,
  });

  final String id;
  final String skillId;
  final String? skillName;
  final int skillRevision;
  final String? missionId;
  final String? goalId;
  final String? expectedOutcome;
  final Map<String, Object?>? userAdjustments;
  final DateTime appliedAt;
  final int? evaluationVersion;
  final SkillOutcomeStatus outcomeStatus;
  final String? outcomeNote;
  final DateTime? evaluatedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'skillId': skillId,
    'skillName': ?skillName,
    'skillRevision': skillRevision,
    'missionId': ?missionId,
    'goalId': ?goalId,
    'expectedOutcome': ?expectedOutcome,
    if (userAdjustments != null && userAdjustments!.isNotEmpty)
      'userAdjustments': userAdjustments,
    'appliedAt': appliedAt.toUtc().toIso8601String(),
    'evaluationVersion': ?evaluationVersion,
    'outcomeStatus': outcomeStatus.code,
    'outcomeNote': ?outcomeNote,
    if (evaluatedAt != null) 'evaluatedAt': evaluatedAt!.toUtc().toIso8601String(),
  };
}

/// 并发修改、权威保护或停用拦截时的明确业务冲突异常。
final class KnowledgeConflictException implements Exception {
  const KnowledgeConflictException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

const maxNoteTitleLength = 80;
const maxNoteContentLength = 4000;
const maxSkillNameLength = 60;
const maxSkillDescriptionLength = 160;
const maxSkillContentLength = 6000;
final _controlChars = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');
final _singleLineControlChars = RegExp(r'[\x00-\x1f\x7f]');

String normalizeNoteTitle(String title) =>
    title.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String normalizeSkillName(String name) =>
    name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String normalizeKnowledgeBody(String content) =>
    content.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String validateNoteTitle(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty ||
      trimmed.runes.length > maxNoteTitleLength ||
      _singleLineControlChars.hasMatch(trimmed)) {
    throw ArgumentError('笔记标题需为 1–$maxNoteTitleLength 个单行字符');
  }
  return trimmed;
}

String validateNoteMarkdown(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.runes.length > maxNoteContentLength ||
      _controlChars.hasMatch(trimmed)) {
    throw ArgumentError('笔记正文需为 1–$maxNoteContentLength 个字符，不能包含控制字符');
  }
  return trimmed;
}

String validateSkillName(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty ||
      trimmed.runes.length > maxSkillNameLength ||
      _singleLineControlChars.hasMatch(trimmed)) {
    throw ArgumentError('技能名称需为 1–$maxSkillNameLength 个单行字符');
  }
  if (reservedBuiltinSkillNames.contains(normalizeSkillName(trimmed))) {
    throw ArgumentError('「$trimmed」是内置指南保留名称，不能覆盖');
  }
  return trimmed;
}

String validateSkillDescription(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty ||
      trimmed.runes.length > maxSkillDescriptionLength ||
      _singleLineControlChars.hasMatch(trimmed)) {
    throw ArgumentError('技能简介需为 1–$maxSkillDescriptionLength 个单行字符');
  }
  return trimmed;
}

String validateSkillMarkdown(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.runes.length > maxSkillContentLength ||
      _controlChars.hasMatch(trimmed)) {
    throw ArgumentError('技能正文需为 1–$maxSkillContentLength 个字符，不能包含控制字符');
  }
  return trimmed;
}
