import '../../domain/entities/pending_request.dart';
import 'device_settings_ports.dart';

/// 系统能力/权限的统一标识；设置页、引导、待处理请求和原生桥接共用。
enum DeviceCapabilityKind {
  notifications('notifications'),
  exactAlarms('exact_alarms'),
  overlay('assistant_overlay'),
  usage('usage');

  const DeviceCapabilityKind(this.id);

  final String id;

  String get requestId => 'capability:$id';

  String get summary => switch (this) {
    DeviceCapabilityKind.notifications => '系统通知或任务提醒渠道未开启，部分提醒可能无法送达。',
    DeviceCapabilityKind.exactAlarms => '准时提醒权限未开启，固定任务提醒可能延迟。',
    DeviceCapabilityKind.overlay => '跨应用悬浮窗未开启，应用外无法发现待处理请求。',
    DeviceCapabilityKind.usage => '应用感知未开启，无法记录应用使用时间线。',
  };

  static DeviceCapabilityKind? fromId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final kind in values) {
      if (kind.id == id) return kind;
    }
    return null;
  }
}

/// 平台能力快照；未知值保持 null，界面不得把未知当成已开启或已关闭。
class DeviceCapabilitySnapshot {
  const DeviceCapabilitySnapshot({
    this.platform = DevicePlatform.other,
    this.notifications,
    this.executionNotifications,
    this.exactAlarms,
    this.overlayEnabled,
    this.usageEnabled,
    this.usageGranted,
    this.usagePaused,
  });

  final DevicePlatform platform;
  final bool? notifications;
  final bool? executionNotifications;
  final bool? exactAlarms;
  final bool? overlayEnabled;
  final bool? usageEnabled;
  final bool? usageGranted;
  final bool? usagePaused;

  bool get overlaySupported =>
      platform == DevicePlatform.android || platform == DevicePlatform.windows;

  bool isReady(DeviceCapabilityKind kind) => switch (kind) {
    // executionNotifications 为 null 表示通知渠道尚未被系统登记（如初次安装），
    // 不应视为关闭；只有明确为 false（用户手动关闭执行渠道）时才算未就绪。
    DeviceCapabilityKind.notifications =>
      notifications == true && executionNotifications != false,
    DeviceCapabilityKind.exactAlarms => exactAlarms == true,
    DeviceCapabilityKind.overlay => overlayEnabled == true,
    DeviceCapabilityKind.usage =>
      usageEnabled == true && usageGranted == true && usagePaused == false,
  };
}

/// 系统权限读取、申请与系统设置跳转的统一边界。
abstract interface class DeviceCapabilityGateway {
  Future<DeviceCapabilitySnapshot> read();

  Future<void> request(DeviceCapabilityKind kind);

  Future<void> openSettings(DeviceCapabilityKind kind);

  Future<void> configureUsage({bool? enabled, bool? paused});

  Future<bool> toggleAssistantOverlay();
}

/// 从待处理摘要解析能力类型；优先读取 target，兼容仅带 capability 前缀的旧数据。
DeviceCapabilityKind? capabilityKindOf(PendingRequestSummary request) {
  final direct = DeviceCapabilityKind.fromId(request.target?.capability);
  if (direct != null) return direct;
  const prefix = 'capability:';
  if (request.id.startsWith(prefix)) {
    return DeviceCapabilityKind.fromId(request.id.substring(prefix.length));
  }
  return null;
}

/// 待处理能力请求的统一打开方式：
/// 通知/闹钟进入对应系统设置，悬浮窗/应用感知走申请流程。
Future<void> openDeviceCapability(
  DeviceCapabilityGateway gateway,
  DeviceCapabilityKind kind,
) async {
  switch (kind) {
    case DeviceCapabilityKind.notifications:
    case DeviceCapabilityKind.exactAlarms:
      await gateway.openSettings(kind);
    case DeviceCapabilityKind.overlay:
    case DeviceCapabilityKind.usage:
      await gateway.request(kind);
  }
}
