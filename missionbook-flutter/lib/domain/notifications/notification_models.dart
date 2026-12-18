import 'dart:convert';

import '../entities/interaction_entities.dart';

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
    this.requestId,
    this.requestVersion,
    this.missionId,
    this.goalId,
    this.options = const [],
    this.canApplyPlan = false,
    this.autoApplied = false,
  });

  final String inboxId, title, body;
  final String? requestId, requestVersion;
  final ProactiveNotificationKind kind;
  final int notificationId;
  final String? missionId, goalId;
  final List<InteractionOption> options;
  final bool canApplyPlan;
  final bool autoApplied;

  /// 独立 ID 命名空间：高 4 位固定标记，避免与任务提醒编号互相覆盖。
  static int notificationIdFor(String inboxId) =>
      0x50000000 | (inboxId.hashCode & 0x0FFFFFFF);

  String toPayload() => jsonEncode({
    'proactiveInboxId': inboxId,
    'proactiveKind': kind.name,
    if (requestId != null && requestVersion != null) ...{
      'proactiveRequestId': requestId,
      'proactiveRequestVersion': requestVersion,
    },
    if (missionId != null) 'proactiveMissionId': missionId,
    if (goalId != null) 'proactiveGoalId': goalId,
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
      final kind = ProactiveNotificationKind.values
          .asNameMap()[decoded['proactiveKind']];
      if (kind == null) return null;
      final missionId = decoded['proactiveMissionId'];
      final goalId = decoded['proactiveGoalId'];
      final requestId = decoded['proactiveRequestId'];
      final requestVersion = decoded['proactiveRequestVersion'];
      return ProactiveNotification(
        inboxId: inboxId,
        kind: kind,
        title: '',
        body: '',
        notificationId: notificationIdFor(inboxId),
        requestId: requestId is String && requestId.isNotEmpty
            ? requestId
            : null,
        requestVersion: requestVersion is String && requestVersion.isNotEmpty
            ? requestVersion
            : null,
        missionId: missionId is String ? missionId : null,
        goalId: goalId is String ? goalId : null,
        options: const [],
        canApplyPlan: decoded['proactiveCanApply'] == true,
        autoApplied: decoded['proactiveAutoApplied'] == true,
      );
    } on Object {
      // 损坏或旧格式 payload 按“非主动通知”处理，交给任务提醒解析兜底。
      return null;
    }
  }
}

/// 提醒/通知种类（规格《数据落地与平台》§7.1–7.2）。
///
/// 材料截止不发系统通知（到点只做事实补算），每日回顾等无规格依据的不做。
enum ReminderKind {
  /// 计划开始前的预告，只打开详情供调整，不开始任务。
  upcomingReminder,

  /// 执行通知（执行中）：标题 + Focus 摘要 +「停止」。
  executionRunning,

  /// 执行通知（暂停中）：标题 + Focus 摘要 +「继续」。
  executionPaused,

  /// 固定日程到点停止：点击进入报告，没有继续计时按钮。
  executionStopped,
}

/// 系统提醒的投影内容：由任务事实与提醒偏好生成，只读，不写回业务表。
///
/// payload 带 Mission ID、所依据的排期版本/执行 sequence，以及各动作的
/// 稳定候选事件 id（§7.2）：重复回调共用同一身份按领域规则幂等，
/// 旧 sequence 的延迟按钮会被拒绝并提示刷新。
class ReminderRequest {
  const ReminderRequest({
    required this.idempotencyKey,
    required this.notificationId,
    required this.missionId,
    required this.scheduleRevisionId,
    required this.kind,
    required this.title,
    required this.body,
    required this.expectedSequence,
    required this.candidateEventIds,
    this.scheduledFor,
    this.focusMilliseconds,
    this.projectedAt,
    this.budgetMinutes,
    this.clockBehind = false,
  });

  /// 幂等键 `mission-<id>-<kind>-<scheduleRevisionId>`：改期换键，杜绝旧延后沿用。
  final String idempotencyKey;

  /// 稳定的通知 id（由 ReminderStore 分配并持久化，重排=同 id 覆盖）。
  final int notificationId;

  final String missionId;
  final String scheduleRevisionId;
  final ReminderKind kind;

  /// 通知标题与正文：由阶段与事件投影，文案不进业务表。
  final String title;
  final String body;

  /// 生成本提醒时任务的执行序号；动作执行前校验，旧按钮只提示刷新。
  final int expectedSequence;

  /// 各动作的稳定候选事件 id（动作名 → 事件 id），重试复用。
  final Map<String, String> candidateEventIds;

  /// 计划触发时刻（UTC）；空表示立即显示（补发/执行通知）。
  final DateTime? scheduledFor;

  /// 只读执行摘要，供平台呈现计时；不属于动作身份，也不写回业务表。
  final int? focusMilliseconds;
  final DateTime? projectedAt;
  final int? budgetMinutes;
  final bool clockBehind;

  String toPayload() => jsonEncode({
    'missionId': missionId,
    'scheduleRevisionId': scheduleRevisionId,
    'kind': kind.name,
    'expectedSequence': expectedSequence,
    'candidateEventIds': candidateEventIds,
    'idempotencyKey': idempotencyKey,
    'notificationId': notificationId,
  });

  static ReminderRequest? fromPayload(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final kind = ReminderKind.values.asNameMap()[json['kind']];
      if (kind == null) return null;
      return ReminderRequest(
        idempotencyKey: json['idempotencyKey'] as String,
        notificationId: json['notificationId'] as int,
        missionId: json['missionId'] as String,
        scheduleRevisionId: json['scheduleRevisionId'] as String,
        kind: kind,
        title: '',
        body: '',
        expectedSequence: json['expectedSequence'] as int,
        candidateEventIds: {
          for (final entry
              in (json['candidateEventIds'] as Map<String, dynamic>).entries)
            entry.key: entry.value as String,
        },
      );
    } on Object {
      // 设置损坏按“无 payload”处理，调用方提示可能丢失偏好（§7.1）。
      return null;
    }
  }
}
/// 统一待处理请求的系统通知投影。
///
/// payload 只携带请求身份、版本与动作，不复制标题、正文或工具参数，
/// 避免从通知侧泄露业务正文；正文与完整审查留在应用内。
final class PendingRequestNotification {
  const PendingRequestNotification({
    required this.requestId,
    required this.requestVersion,
    required this.title,
    required this.body,
    required this.actions,
    this.assistantName = '书祺',
  });

  final String requestId;
  final String requestVersion;
  final String title;
  final String body;
  final List<PendingRequestNotificationAction> actions;
  final String assistantName;

  /// 与任务提醒（0x50000000 附近）隔离的高位命名空间；同请求复用同 id 以便覆盖。
  static int notificationIdFor(String requestId) {
    var hash = 2166136261;
    for (final byte in utf8.encode(requestId)) {
      hash = ((hash ^ byte) * 16777619) & 0xffffffff;
    }
    return 0x60000000 | (hash & 0x0fffffff);
  }

  String toPayload() => jsonEncode({
    'pendingRequestId': requestId,
    'pendingRequestVersion': requestVersion,
    'pendingRequestAction': 'openReview',
  });

  static PendingRequestNotification? fromPayload(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final requestId = decoded['pendingRequestId'];
      final requestVersion = decoded['pendingRequestVersion'];
      if (requestId is! String || requestId.isEmpty) return null;
      if (requestVersion is! String || requestVersion.isEmpty) return null;
      return PendingRequestNotification(
        requestId: requestId,
        requestVersion: requestVersion,
        title: '',
        body: '',
        actions: const [],
      );
    } on Object {
      // 损坏或旧格式 payload 按“非待处理通知”处理，交给其他解析兜底。
      return null;
    }
  }

  /// 从通知按钮 actionId（requestId|version|action）提取请求身份；正文 payload 不适用。
  static String? requestIdFromActionId(String? raw) {
    if (raw == null || raw.isEmpty || raw.startsWith('{')) return null;
    final last = raw.lastIndexOf('|');
    if (last <= 0) return null;
    final prev = raw.lastIndexOf('|', last - 1);
    if (prev <= 0) return null;
    final requestId = raw.substring(0, prev);
    return requestId.isEmpty ? null : requestId;
  }
}

/// 通知上的可点击动作；actionId 由 notifier 编码为 `requestId|version|action.name`。
final class PendingRequestNotificationAction {
  const PendingRequestNotificationAction({
    required this.actionId,
    required this.label,
    this.takesText = false,
  });

  final String actionId;
  final String label;
  final bool takesText;
}
