import 'dart:convert';

/// 主动待办的来源类型；只描述触发场景，不携带模型调用语义。
enum ProactiveInboxKind {
  review('review'),
  recover('recover'),
  plan('plan'),
  checkIn('check_in');

  const ProactiveInboxKind(this.code);

  /// 数据库持久化取值，与 `proactive_inbox` 表的 CHECK 约束保持一致。
  final String code;

  static ProactiveInboxKind parse(String raw) => switch (raw) {
    'review' => review,
    'recover' => recover,
    'plan' => plan,
    'check_in' || 'checkIn' => checkIn,
    _ => throw FormatException('未知主动待办类型：$raw'),
  };
}

/// 主动待办的单向生命周期状态。
enum ProactiveInboxStatus {
  pending,
  generating,
  ready,
  seen,
  consumed,
  dismissed,
  failed,
  expired,
}

/// 已落库的主动待办；时间字段均为毫秒时间戳，由 Store 统一提供。
final class ProactiveInboxItem {
  const ProactiveInboxItem({
    required this.id,
    required this.kind,
    this.missionId,
    required this.goalId,
    required this.analysisVersion,
    required this.dedupeKey,
    required this.status,
    required this.question,
    required this.quickRepliesJson,
    required this.draftPlanJson,
    this.contextJson,
    required this.error,
    required this.attempts,
    required this.availableAt,
    required this.createdAt,
    required this.updatedAt,
    required this.expiresAt,
    required this.consumedAt,
  });

  final String id, dedupeKey;
  final String? missionId,
      goalId,
      question,
      quickRepliesJson,
      draftPlanJson,
      contextJson,
      error;
  final int analysisVersion, attempts, availableAt, createdAt, updatedAt;
  final int? expiresAt, consumedAt;
  final ProactiveInboxKind kind;
  final ProactiveInboxStatus status;

  /// 结构化上下文（如目标复查绑定的任务评价版本）；损坏时按 null 降级。
  Map<String, Object?>? get context {
    final raw = contextJson;
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  /// 展示用快捷回复；存库内容损坏时按空列表降级，不影响队列读取。
  List<String> get quickReplies {
    final raw = quickRepliesJson;
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final value in decoded)
          if (value is String) value,
      ];
    } on FormatException {
      return const [];
    }
  }

  /// 损坏的草案只提供查看入口，不展示应用或撤销动作。
  Map<String, Object?>? get plan {
    final raw = draftPlanJson;
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  bool get hasPendingDraft {
    final draft = plan;
    return draft != null && draft['autoApplied'] != true;
  }

  bool get isTerminal =>
      status == ProactiveInboxStatus.consumed ||
      status == ProactiveInboxStatus.dismissed ||
      status == ProactiveInboxStatus.expired;
}

/// 新建或刷新待办时的输入；状态、尝试次数与创建时间由 Store 决定。
final class ProactiveInboxDraft {
  const ProactiveInboxDraft({
    required this.id,
    required this.kind,
    this.missionId,
    required this.goalId,
    required this.analysisVersion,
    required this.dedupeKey,
    this.question,
    this.quickRepliesJson,
    this.draftPlanJson,
    this.contextJson,
    this.expiresAt,
  });

  final String id, dedupeKey;
  final String? missionId,
      goalId,
      question,
      quickRepliesJson,
      draftPlanJson,
      contextJson;
  final int analysisVersion;
  final int? expiresAt;
  final ProactiveInboxKind kind;
}

/// 非法状态流转；调用方据此区分“已终态”和真正写入失败。
final class ProactiveInboxInvalidTransition implements Exception {
  const ProactiveInboxInvalidTransition(this.id, this.from, this.to);

  final String id;
  final ProactiveInboxStatus from, to;

  @override
  String toString() =>
      'ProactiveInboxInvalidTransition($id: ${from.name} -> ${to.name})';
}
