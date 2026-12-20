import 'package:flutter/widgets.dart';

import '../../../application/settings/device_capability_ports.dart';
import '../../../domain/entities/pending_request.dart';
import '../../onboarding/android_permission_gateway.dart'
    show createDeviceCapabilityGateway;
import '../entry/assistant_scope.dart';

/// 聊天、启动器、外壳与悬浮窗共用的能力请求打开入口。
///
/// 生产装配使用 [AssistantScope.deviceCapabilities] 的全局服务；
/// 独立页面测试没有作用域时退回同一套网关分发，不再固定跳转通知设置。
Future<bool> openCapabilityPendingRequest(
  BuildContext context,
  PendingRequestSummary request,
) async {
  final service = AssistantScope.maybeOf(context)?.deviceCapabilities;
  if (service != null) return service.openPendingCapability(request);
  final kind = capabilityKindOf(request);
  if (kind == null) return false;
  await openDeviceCapability(createDeviceCapabilityGateway(), kind);
  return true;
}
