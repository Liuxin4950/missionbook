import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../application/settings/device_capability_ports.dart';
import '../../application/settings/device_settings_ports.dart';

export '../../application/settings/device_capability_ports.dart';

typedef AndroidPermissionKind = DeviceCapabilityKind;
typedef AndroidPermissionSnapshot = DeviceCapabilitySnapshot;
typedef AndroidPermissionGateway = DeviceCapabilityGateway;
typedef MethodChannelAndroidPermissionGateway =
    MethodChannelDeviceCapabilityGateway;

DeviceCapabilityGateway createAndroidPermissionGateway() =>
    createDeviceCapabilityGateway();

DeviceCapabilityGateway createDeviceCapabilityGateway() =>
    MethodChannelDeviceCapabilityGateway();

/// 复用 `mission_book/device` 通道读取和申请系统能力；引导与设置面板共用。
class MethodChannelDeviceCapabilityGateway implements DeviceCapabilityGateway {
  MethodChannelDeviceCapabilityGateway();

  static const _device = MethodChannel('mission_book/device');
  final _notifications = FlutterLocalNotificationsPlugin();

  DevicePlatform get _platform {
    if (kIsWeb) return DevicePlatform.web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => DevicePlatform.android,
      TargetPlatform.windows => DevicePlatform.windows,
      _ => DevicePlatform.other,
    };
  }

  @override
  Future<DeviceCapabilitySnapshot> read() async {
    final platform = _platform;
    if (platform != DevicePlatform.android &&
        platform != DevicePlatform.windows) {
      return DeviceCapabilitySnapshot(platform: platform);
    }
    try {
      final values = await Future.wait<Object?>([
        _device.invokeMapMethod<String, Object?>('capabilities'),
        _device.invokeMethod<bool>('assistantOverlayEnabled'),
        _device.invokeMapMethod<String, Object?>('observationStatus'),
      ]);
      final capabilities = values[0] as Map<String, Object?>?;
      final usage = values[2] as Map<String, Object?>?;
      return DeviceCapabilitySnapshot(
        platform: platform,
        notifications: capabilities?['notifications'] as bool?,
        executionNotifications:
            capabilities?['executionNotifications'] as bool?,
        exactAlarms: capabilities?['exactAlarms'] as bool?,
        overlayEnabled: values[1] as bool?,
        usageEnabled: usage?['enabled'] as bool?,
        usageGranted: usage?['granted'] as bool?,
        usagePaused: usage?['paused'] as bool?,
      );
    } on MissingPluginException {
      return DeviceCapabilitySnapshot(platform: platform);
    }
  }

  @override
  Future<void> request(DeviceCapabilityKind kind) async {
    switch (kind) {
      case DeviceCapabilityKind.notifications:
        if (_platform == DevicePlatform.windows) {
          await openSettings(kind);
          return;
        }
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
        if (!after.isReady(DeviceCapabilityKind.notifications)) {
          await openSettings(kind);
        }
      case DeviceCapabilityKind.exactAlarms:
        if (_platform == DevicePlatform.windows) {
          await openSettings(kind);
          return;
        }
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
      case DeviceCapabilityKind.overlay:
        if (_platform == DevicePlatform.windows) {
          final enabled =
              await _device.invokeMethod<bool>('assistantOverlayEnabled') ??
              false;
          if (!enabled) {
            await _device.invokeMethod<bool>('toggleAssistantOverlay');
          }
          return;
        }
        await _device.invokeMethod<bool>('requestAssistantOverlay');
      case DeviceCapabilityKind.usage:
        final snapshot = await read();
        if (snapshot.usageGranted == true) {
          await configureUsage(enabled: true, paused: false);
        } else {
          await _device.invokeMethod<void>('requestUsageAccess');
        }
    }
  }

  @override
  Future<void> openSettings(DeviceCapabilityKind kind) async {
    switch (kind) {
      case DeviceCapabilityKind.notifications:
        if (_platform == DevicePlatform.windows) {
          throw UnsupportedError('请在 Windows 通知设置中管理通知权限');
        }
        await _device.invokeMethod<void>('notificationSettings');
      case DeviceCapabilityKind.exactAlarms:
        if (_platform == DevicePlatform.windows) {
          throw UnsupportedError('请在 Windows 通知设置中管理提醒权限');
        }
        await _device.invokeMethod<void>('exactAlarmSettings');
      case DeviceCapabilityKind.overlay:
        if (_platform == DevicePlatform.windows) {
          await request(kind);
          return;
        }
        await _device.invokeMethod<void>('overlaySettings');
      case DeviceCapabilityKind.usage:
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

  @override
  Future<bool> toggleAssistantOverlay() async =>
      await _device.invokeMethod<bool>('toggleAssistantOverlay') ?? false;
}
