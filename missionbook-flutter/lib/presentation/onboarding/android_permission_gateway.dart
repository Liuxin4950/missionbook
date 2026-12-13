import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// A capability that can be enabled from the Android first-run flow.
enum AndroidPermissionKind { notifications, exactAlarms, overlay, usage }

/// The permission facts needed by the onboarding and the full settings sheet.
///
/// Nullable values stay unknown when Android cannot report a capability. The
/// UI must not turn an unknown value into an enabled state.
class AndroidPermissionSnapshot {
  const AndroidPermissionSnapshot({
    this.notifications,
    this.executionNotifications,
    this.exactAlarms,
    this.overlayEnabled,
    this.usageEnabled,
    this.usageGranted,
    this.usagePaused,
  });

  final bool? notifications;
  final bool? executionNotifications;
  final bool? exactAlarms;
  final bool? overlayEnabled;
  final bool? usageEnabled;
  final bool? usageGranted;
  final bool? usagePaused;

  bool isReady(AndroidPermissionKind kind) => switch (kind) {
    // executionNotifications 为 null 表示通知渠道尚未被系统登记（如初次安装），
    // 不应视为关闭；只有明确为 false（用户手动关闭执行渠道）时才算未就绪。
    AndroidPermissionKind.notifications =>
      notifications == true && executionNotifications != false,
    AndroidPermissionKind.exactAlarms => exactAlarms == true,
    AndroidPermissionKind.overlay => overlayEnabled == true,
    AndroidPermissionKind.usage =>
      usageEnabled == true && usageGranted == true && usagePaused == false,
  };
}

/// Boundary for Android permission reads and actions.
abstract interface class AndroidPermissionGateway {
  Future<AndroidPermissionSnapshot> read();

  Future<void> request(AndroidPermissionKind kind);

  Future<void> openSettings(AndroidPermissionKind kind);

  Future<void> configureUsage({bool? enabled, bool? paused});
}

AndroidPermissionGateway createAndroidPermissionGateway() =>
    MethodChannelAndroidPermissionGateway();

/// Reuses the existing MissionBook Android channels for both onboarding and
/// the later settings maintenance page.
class MethodChannelAndroidPermissionGateway
    implements AndroidPermissionGateway {
  MethodChannelAndroidPermissionGateway();

  static const _device = MethodChannel('mission_book/device');
  final _notifications = FlutterLocalNotificationsPlugin();

  @override
  Future<AndroidPermissionSnapshot> read() async {
    final values = await Future.wait<Object?>([
      _device.invokeMapMethod<String, Object?>('capabilities'),
      _device.invokeMethod<bool>('assistantOverlayEnabled'),
      _device.invokeMapMethod<String, Object?>('observationStatus'),
    ]);
    final capabilities = values[0] as Map<String, Object?>?;
    final usage = values[2] as Map<String, Object?>?;
    return AndroidPermissionSnapshot(
      notifications: capabilities?['notifications'] as bool?,
      executionNotifications: capabilities?['executionNotifications'] as bool?,
      exactAlarms: capabilities?['exactAlarms'] as bool?,
      overlayEnabled: values[1] as bool?,
      usageEnabled: usage?['enabled'] as bool?,
      usageGranted: usage?['granted'] as bool?,
      usagePaused: usage?['paused'] as bool?,
    );
  }

  @override
  Future<void> request(AndroidPermissionKind kind) async {
    switch (kind) {
      case AndroidPermissionKind.notifications:
        final before = await read();
        if (before.notifications == true &&
            before.executionNotifications == false) {
          await openSettings(kind);
          return;
        }
        final android = _notifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        if (android != null) {
          try {
            await android.requestNotificationsPermission();
          } on PlatformException {
            // 部分系统/targetSdk 28 兼容模式下运行时弹窗可能被拒绝或卡住，回退到系统通知设置。
          }
        }
        // 再次核对系统实际开关：若运行时弹窗未弹出或系统仍未开启，直接打开通知设置页。
        final after = await read();
        if (!after.isReady(AndroidPermissionKind.notifications)) {
          await openSettings(kind);
        }
      case AndroidPermissionKind.exactAlarms:
        final android = _notifications
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        if (android != null) {
          try {
            await android.requestExactAlarmsPermission();
            return;
          } on PlatformException {
            // permissionRequestInProgress 等情况回退到系统设置。
          }
        }
        await openSettings(kind);
      case AndroidPermissionKind.overlay:
        await _device.invokeMethod<bool>('requestAssistantOverlay');
      case AndroidPermissionKind.usage:
        final snapshot = await read();
        if (snapshot.usageGranted == true) {
          await configureUsage(enabled: true, paused: false);
        } else {
          await _device.invokeMethod<void>('requestUsageAccess');
        }
    }
  }

  @override
  Future<void> openSettings(AndroidPermissionKind kind) async {
    switch (kind) {
      case AndroidPermissionKind.notifications:
        await _device.invokeMethod<void>('notificationSettings');
      case AndroidPermissionKind.exactAlarms:
        await _device.invokeMethod<void>('exactAlarmSettings');
      case AndroidPermissionKind.overlay:
        await _device.invokeMethod<void>('overlaySettings');
      case AndroidPermissionKind.usage:
        await _device.invokeMethod<void>('requestUsageAccess');
    }
  }

  @override
  Future<void> configureUsage({bool? enabled, bool? paused}) async {
    final arguments = <String, Object?>{};
    if (enabled != null) arguments['enabled'] = enabled;
    if (paused != null) arguments['paused'] = paused;
    await _device.invokeMethod<void>('configureObservation', arguments);
  }
}
