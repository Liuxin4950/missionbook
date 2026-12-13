import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/notifications/proactive_notification.dart';
import '../../domain/notifications/reminder_request.dart';
import '../../application/notifications/notification_ports.dart';

/// Windows 分发端：C++/WinRT Toast。
///
/// 分发形态差异（规格 §7.3）：非 MSIX 打包时系统不允许撤销已排调度项，
/// [cancel] 会如实降级为 no-op 并由对账负责不再重排——不用“覆盖成失效态”
/// 冒充撤销。N3.1 实测（待触发取消/通知中心清除/退出后回调/MSIX 行为）
/// 定档后在此更新能力位与注释。
class WindowsNotificationDispatcher implements NotificationDispatcher {
  WindowsNotificationDispatcher({
    required FlutterLocalNotificationsPlugin plugin,
    this.canCancelScheduled = true,
  }) : _plugin = plugin;

  final FlutterLocalNotificationsPlugin _plugin;

  /// 非 MSIX 直发形态下为 false；实测后由装配层传入。
  final bool canCancelScheduled;

  /// 主动助手通知复用同一插件实例直发；撤销受限时如实降级。
  ProactiveNotificationPort get proactivePort =>
      WindowsProactiveNotificationPort(
        _plugin,
        canCancel: canCancelScheduled,
      );

  @override
  bool get supportsScheduling => true;

  @override
  Future<void> schedule(ReminderRequest request) async {
    final at = request.scheduledFor;
    if (at == null) return show(request);
    await _plugin.zonedSchedule(
      id: request.notificationId,
      title: request.title,
      body: request.body,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: const NotificationDetails(),
      // Windows 不使用该参数，但插件签名要求统一传入。
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: request.toPayload(),
    );
  }

  @override
  Future<void> cancel(int notificationId) async {
    // 撤销不了就明确不撤：残留提醒点击进入应用显示“任务已取消/已开始”。
    if (!canCancelScheduled) return;
    await _plugin.cancel(id: notificationId);
  }

  @override
  Future<void> show(ReminderRequest request) => _plugin.show(
    id: request.notificationId,
    title: request.title,
    body: request.body,
    notificationDetails: const NotificationDetails(),
    payload: request.toPayload(),
  );
}
/// 主动助手通知：复用插件直发；无法撤销时只放弃本地呈现记录。
class WindowsProactiveNotificationPort implements ProactiveNotificationPort {
  const WindowsProactiveNotificationPort(
    this._plugin, {
    required bool canCancel,
  }) : _canCancel = canCancel;

  final FlutterLocalNotificationsPlugin _plugin;
  final bool _canCancel;

  @override
  bool get supported => true;

  @override
  Future<void> show(ProactiveNotification notice) => _plugin.show(
    id: notice.notificationId,
    title: notice.title,
    body: notice.body,
    notificationDetails: const NotificationDetails(),
    payload: notice.toPayload(),
  );

  @override
  Future<void> cancel(String inboxId) async {
    if (!_canCancel) return;
    await _plugin.cancel(
      id: ProactiveNotification.notificationIdFor(inboxId),
    );
  }
}
