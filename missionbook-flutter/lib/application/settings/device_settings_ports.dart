import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 首次体验状态是本机 UI 偏好，不属于任务、目标或助手业务事实。
///
/// 它只记录用户是否已经看过并结束新手引导；引导本身不申请权限、也不写入业务数据库。
abstract interface class OnboardingStore {
  Future<bool> readCompleted();

  Future<bool> readPermissionSetupPending();

  Future<void> markPermissionSetupPending();

  Future<void> clearPermissionSetupPending();

  Future<void> markCompleted();
}

/// 本机资料是应用偏好，不是账号，也不参与任务与目标的业务事实。
class LocalProfile {
  const LocalProfile({this.name = '本机使用者', this.bio = ''});

  final String name;
  final String bio;

  LocalProfile cleaned() {
    final cleanName = name.trim();
    if (cleanName.isEmpty) throw ArgumentError('请填写称呼');
    return LocalProfile(name: cleanName, bio: bio.trim());
  }

  Map<String, String> toJson() => {'name': name, 'bio': bio};

  factory LocalProfile.fromJson(Map<String, dynamic> json) => LocalProfile(
    name: json['name'] as String,
    bio: json['bio'] as String? ?? '',
  ).cleaned();
}

/// 应用感知状态的进程内单一副本：原生推送与设置页读取共用。
class ObservationController extends ChangeNotifier {
  ObservationController._();

  static final ObservationController instance = ObservationController._();
  static const _device = MethodChannel('mission_book/device');

  Map<String, Object?> _status = const {};
  Map<String, Object?> get status => _status;

  void update(Map<String, Object?> value) {
    if (mapEquals(_status, value)) return;
    _status = Map.unmodifiable(value);
    notifyListeners();
  }

  void invalidate() => notifyListeners();

  Future<void> refresh() async {
    try {
      final value = await _device.invokeMapMethod<String, Object?>(
        'observationStatus',
      );
      if (value != null) update(value);
    } catch (_) {
      // 非 Android 宿主、测试替身或损坏响应都保留最近成功状态。
    }
  }
}

enum DevicePlatform { android, windows, web, other }

/// 系统能力只描述查询结果，不把权限获准等同于提醒服务已经接通。
class DeviceCapabilities {
  const DeviceCapabilities({
    required this.version,
    this.buildNumber,
    this.architecture,
    this.notifications,
    this.exactAlarms,
    required this.platform,
    this.executionNotifications,
    this.islandSupported,
    this.focusPermission,
    this.focusConfigured,
  });
  final String version;
  final int? buildNumber;
  final String? architecture;
  final bool? notifications;
  final bool? exactAlarms;
  final DevicePlatform platform;
  final bool? executionNotifications;
  final bool? islandSupported;
  final bool? focusPermission;
  final bool? focusConfigured;
}

abstract interface class AppDevice {
  Future<LocalProfile> readProfile();
  Future<void> saveProfile(LocalProfile profile);
  Future<DeviceCapabilities> capabilities();
  Future<void> openSettings({required bool exactAlarms});
  // null 表示用户取消；浏览器返回下载交接说明，不声称文件已经保存。
  Future<String?> saveBackup(Uint8List bytes, String fileName);
  // 文件型保存：原生接收已流式写好的临时 File；浏览器没有临时文件，调用即不支持。
  // 用 Object 承载是为了让共享接口在 Web 编译；实现方按 File 处理。
  Future<String?> saveBackupFile(Object file, String fileName);
}

/// 桌面/移动端悬浮窗与监督应用列表的统一原生桥接入口；
/// 页面层不再直接持有 `MethodChannel('mission_book/device')`。
abstract final class DeviceOverlayBridge {
  static const _device = MethodChannel('mission_book/device');

  static Future<bool> isAssistantOverlayEnabled() async =>
      await _device.invokeMethod<bool>('assistantOverlayEnabled') ?? false;

  static Future<bool> toggleAssistantOverlay() async =>
      await _device.invokeMethod<bool>('toggleAssistantOverlay') ?? false;

  static Future<Map<String, Object?>?> observationStatus() =>
      _device.invokeMapMethod<String, Object?>('observationStatus');

  static Future<Map<String, Object?>?> configureObservation({
    bool? enabled,
    bool? paused,
  }) => _device.invokeMapMethod<String, Object?>('configureObservation', {
    'enabled': ?enabled,
    'paused': ?paused,
  });

  static Future<void> requestUsageAccess() =>
      _device.invokeMethod<void>('requestUsageAccess');

  static Future<List<({String key, String label})>> loadSupervisionApps() async {
    final raw = await _device.invokeMethod<Object?>('supervisionApps');
    if (raw is! List) return const [];
    final apps = <({String key, String label})>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final key = entry['key'];
      final label = entry['label'];
      if (key is String && key.trim().isNotEmpty) {
        apps.add((
          key: key.trim(),
          label: label is String && label.trim().isNotEmpty
              ? label.trim()
              : key.trim(),
        ));
      }
    }
    return apps;
  }
}

/// 桌面主窗口与系统托盘的统一原生桥接入口。
abstract final class DeviceWindowBridge {
  static const _device = MethodChannel('mission_book/device');

  /// 将桌面主窗口隐藏到系统托盘并发送托盘提示；
  /// 若当前平台不支持或用户已通过托盘菜单明确选择退出，则返回 `false`。
  static Future<bool> hideToTray({
    String title = 'MissionBook 仍在后台运行',
    String body = '持续目标、开发任务或定时任务运行中，可从系统托盘重新打开主窗口。',
  }) async {
    try {
      return await _device.invokeMethod<bool>('hideToTray', {
            'title': title,
            'body': body,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
