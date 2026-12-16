import 'dart:async';

import '../../domain/entities/mission_entities.dart';
import '../../domain/notifications/notification_models.dart';
import '../../domain/rules/execution_event_rules.dart';

/// 主动助手系统通知端口：平台实现只负责呈现与撤销，不含投递策略。
abstract interface class ProactiveNotificationPort {
  bool get supported;

  Future<void> show(ProactiveNotification notice);

  Future<void> cancel(String inboxId);
}

/// Web 或不支持系统通知的平台：如实上报不支持并全部 no-op。
class UnsupportedProactiveNotificationPort
    implements ProactiveNotificationPort {
  const UnsupportedProactiveNotificationPort();

  @override
  bool get supported => false;

  @override
  Future<void> show(ProactiveNotification notice) async {}

  @override
  Future<void> cancel(String inboxId) async {}
}

/// 通知插件初始化/重试的最长等待。
///
/// 平台通道可能永不返回（插件挂起、通道无响应）；恢复与退出都等待这些
/// Future，必须限时，否则用户只能强杀进程。
const Duration notificationRuntimeTimeout = Duration(seconds: 3);

/// 把不可信的平台 Future 变成限时且不抛错的等待：超时记为失败后继续。
///
/// 返回的 Future 只等最多 [timeout]，原 Future 不完成也不会继续阻塞调用方。
Future<void>? boundNotificationRuntime(
  Future<void>? future, {
  required String name,
  required void Function(String name, Object error, StackTrace stack) onError,
  Duration timeout = notificationRuntimeTimeout,
}) {
  if (future == null) return null;
  return () async {
    try {
      await future.timeout(timeout);
    } catch (error, stack) {
      onError(name, error, stack);
    }
  }();
}

/// 提醒服务需要的当前排期送达状态。
abstract interface class ReminderStatus {
  bool get delivered;
  bool get waitingDelivered;
}

/// 提醒偏好和系统通知编号的持久化契约。
abstract interface class ReminderStorePort {
  int get reminderLeadMinutes;
  Set<String> get synchronizedMissions;
  Map<String, int> get notificationIds;
  ReminderStatus? preferenceOf(String missionId);
  Future<void> load();
  Future<void> setReminderLeadMinutes(int minutes);
  Future<void> rememberSynchronizedMissions(Set<String> ids);
  Future<int> notificationIdOf(String key);

  /// 对应系统通知已成功撤销后，回收过期键；已分配的数字不重复使用。
  Future<void> forgetNotificationIds(Iterable<String> keys);
  Future<void> markDelivered(String missionId);
  Future<void> markWaitingDelivered(String missionId);
  Future<void> register({
    required String missionId,
    required String scheduleRevisionId,
  });
  Future<void> discard(String missionId);
}

/// Windows 当前版本未接入系统提醒：启动状态记录与设置页只读说明共用。
const windowsNotificationUnavailableStatus =
    'Windows 提醒暂不支持：当前版本尚未接入系统提醒，任务不会发送提醒。';

/// 系统通知分发端口：调度、撤销、立即显示。
///
/// 平台实现（Android/Windows）只做“把提醒交给系统”，不含业务判断；
/// 不支持的平台用 [UnsupportedNotificationDispatcher] 明确降级。
abstract class NotificationDispatcher {
  /// 是否支持真正的定时调度与撤销（N3.1 实测后按平台定档）。
  bool get supportsScheduling;

  /// 调度（或同幂等键覆盖）一条提醒。
  Future<void> schedule(ReminderRequest request);

  /// 撤销一条提醒。非 MSIX 的 Windows 无法撤销已排调度项，
  /// 实现必须如实降级，不得用“覆盖成失效态”冒充撤销。
  Future<void> cancel(int notificationId);

  /// 立即显示（过期未送达的补发、执行通知刷新）。
  Future<void> show(ReminderRequest request);
}

/// 不支持系统通知的平台（如 Web 预览）：全部 no-op 且如实上报不支持。
class UnsupportedNotificationDispatcher implements NotificationDispatcher {
  const UnsupportedNotificationDispatcher();

  @override
  bool get supportsScheduling => false;

  @override
  Future<void> schedule(ReminderRequest request) async {}

  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> show(ReminderRequest request) async {}
}

/// 前台与后台使用相同通知 id、动作身份和事实摘要，避免各造一套执行通知。
ReminderRequest executionReminder(
  MissionDetail detail,
  int notificationId, {
  DateTime? now,
}) {
  final id = detail.mission.id;
  final sequence = detail.lastSequence;
  final running = detail.phase == MissionPhase.running;
  final projectedAt = (now ?? DateTime.now()).toUtc();
  final times = detail.timesAt(projectedAt);
  final budget = currentBudget(
    times,
    detail.schedule.plannedDurationMinutes,
  ).inMinutes;
  final seconds = times.focus.inSeconds;
  String two(int value) => value.toString().padLeft(2, '0');
  final minuteSeconds = '${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
  final focus = seconds >= 3600
      ? '${two(seconds ~/ 3600)}:$minuteSeconds'
      : minuteSeconds;
  return ReminderRequest(
    idempotencyKey: 'mission-$id-execution',
    notificationId: notificationId,
    missionId: id,
    scheduleRevisionId: detail.schedule.id,
    kind: running
        ? ReminderKind.executionRunning
        : detail.phase == MissionPhase.reportPending
        ? ReminderKind.executionStopped
        : ReminderKind.executionPaused,
    title: detail.mission.title,
    body:
        '${running
            ? '执行中'
            : detail.phase == MissionPhase.reportPending
            ? '待确认'
            : '已暂停'} · $focus / $budget 分钟${times.clockBehind ? ' · 请校时' : ''}',
    focusMilliseconds: times.focus.inMilliseconds,
    projectedAt: projectedAt,
    budgetMinutes: budget,
    clockBehind: times.clockBehind,
    expectedSequence: sequence,
    candidateEventIds: {
      'pause': 'notif-pause-$id-$sequence',
      if (detail.phase != MissionPhase.reportPending)
        'resume': 'notif-resume-$id-$sequence',
    },
  );
}
/// 待处理请求系统通知端口：平台实现只负责呈现与撤销，投递策略在 notifier。
abstract interface class PendingRequestNotificationPort {
  bool get supported;

  Future<void> show(PendingRequestNotification notification);

  Future<void> cancel(String requestId);
}

/// 不支持系统通知的平台：如实上报不支持并全部 no-op。
class UnsupportedPendingRequestNotificationPort
    implements PendingRequestNotificationPort {
  const UnsupportedPendingRequestNotificationPort();

  @override
  bool get supported => false;

  @override
  Future<void> show(PendingRequestNotification notification) async {}

  @override
  Future<void> cancel(String requestId) async {}
}
