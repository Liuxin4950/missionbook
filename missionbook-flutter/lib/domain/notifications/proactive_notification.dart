import 'dart:convert';

/// 主动助手系统通知的来源类型；与待办 kind 一一对应。
enum ProactiveNotificationKind { review, recover, plan }

/// 主动助手通知的投影内容：只携带打开待办所需身份，不参与任务提醒的
/// payload/ID 命名空间，点击后由装配层转交待办队列处理。
class ProactiveNotification {
  const ProactiveNotification({
    required this.inboxId,
    required this.kind,
    required this.title,
    required this.body,
    required this.notificationId,
    this.missionId,
    this.goalId,
    this.quickReplies = const [],
    this.canApplyPlan = false,
    this.autoApplied = false,
  });

  final String inboxId, title, body;
  final ProactiveNotificationKind kind;
  final int notificationId;
  final String? missionId, goalId;
  final List<String> quickReplies;
  final bool canApplyPlan;
  final bool autoApplied;

  /// 独立 ID 命名空间：高 4 位固定标记，避免与任务提醒编号互相覆盖。
  static int notificationIdFor(String inboxId) =>
      0x50000000 | (inboxId.hashCode & 0x0FFFFFFF);

  String toPayload() => jsonEncode({
    'proactiveInboxId': inboxId,
    'proactiveKind': kind.name,
    if (missionId != null) 'proactiveMissionId': missionId,
    if (goalId != null) 'proactiveGoalId': goalId,
    if (quickReplies.isNotEmpty)
      'proactiveQuickReplies': quickReplies.take(3).toList(),
    if (canApplyPlan) 'proactiveCanApply': true,
    if (autoApplied) 'proactiveAutoApplied': true,
  });

  static ProactiveNotification? fromPayload(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final inboxId = decoded['proactiveInboxId'];
      if (inboxId is! String || inboxId.isEmpty) return null;
      final kind =
          ProactiveNotificationKind.values.asNameMap()[decoded['proactiveKind']];
      if (kind == null) return null;
      final missionId = decoded['proactiveMissionId'];
      final goalId = decoded['proactiveGoalId'];
      final rawReplies = decoded['proactiveQuickReplies'];
      final replies = rawReplies is List
          ? [
              for (final item in rawReplies.take(3))
                if (item is String && item.trim().isNotEmpty) item.trim(),
            ]
          : const <String>[];
      return ProactiveNotification(
        inboxId: inboxId,
        kind: kind,
        title: '',
        body: '',
        notificationId: notificationIdFor(inboxId),
        missionId: missionId is String ? missionId : null,
        goalId: goalId is String ? goalId : null,
        quickReplies: List.unmodifiable(replies),
        canApplyPlan: decoded['proactiveCanApply'] == true,
        autoApplied: decoded['proactiveAutoApplied'] == true,
      );
    } on Object {
      // 损坏或旧格式 payload 按“非主动通知”处理，交给任务提醒解析兜底。
      return null;
    }
  }
}