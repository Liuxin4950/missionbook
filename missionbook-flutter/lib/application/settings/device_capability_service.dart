import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';
import '../assistant/pending_request_service.dart';
import 'device_capability_ports.dart';
import 'device_settings_ports.dart';

/// 全局唯一的系统能力状态与待处理请求同步器。
///
/// 能力缺失是平台实时状态而非业务事实：只在这里按当前快照登记/撤销待处理请求，
/// 启动、回前台与每次权限操作后统一刷新，避免页面各自维护一份状态。
class DeviceCapabilityService extends ChangeNotifier {
  DeviceCapabilityService({
    required this.pendingRequests,
    required this.gateway,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PendingRequestService pendingRequests;
  final DeviceCapabilityGateway gateway;
  final DateTime Function() _clock;

  DeviceCapabilitySnapshot? _snapshot;
  bool _disposed = false;
  bool _refreshAgain = false;
  Future<void>? _refreshFuture;

  DeviceCapabilitySnapshot? get snapshot => _snapshot;
  bool? get overlayEnabled => _snapshot?.overlayEnabled;
  bool get overlaySupported => _snapshot?.overlaySupported ?? false;

  /// 合并并发刷新；读取期间又收到刷新请求时，丢弃旧结果后再读一次。
  Future<void> refresh() {
    if (_disposed) return Future.value();
    _refreshAgain = true;
    final running = _refreshFuture;
    if (running != null) return running;
    final future = _runRefresh().whenComplete(() {
      _refreshFuture = null;
      if (_refreshAgain && !_disposed) unawaited(refresh());
    });
    _refreshFuture = future;
    return future;
  }

  Future<void> _runRefresh() async {
    do {
      _refreshAgain = false;
      DeviceCapabilitySnapshot next;
      try {
        next = await gateway.read();
      } catch (error) {
        debugPrint('读取系统能力失败：$error');
        return;
      }
      if (_disposed || _refreshAgain) continue;
      _snapshot = next;
      _syncPendingCapabilities(next);
      notifyListeners();
    } while (_refreshAgain && !_disposed);
  }

  void _syncPendingCapabilities(DeviceCapabilitySnapshot snapshot) {
    _updatePendingCapability(
      DeviceCapabilityKind.notifications,
      denied:
          snapshot.notifications == false ||
          (snapshot.notifications == true &&
              snapshot.executionNotifications == false),
    );
    _updatePendingCapability(
      DeviceCapabilityKind.exactAlarms,
      denied:
          snapshot.platform == DevicePlatform.android &&
          snapshot.exactAlarms == false,
    );
    if (snapshot.overlaySupported && snapshot.overlayEnabled != null) {
      _updatePendingCapability(
        DeviceCapabilityKind.overlay,
        denied: snapshot.overlayEnabled == false,
      );
    } else {
      pendingRequests.removeManual(DeviceCapabilityKind.overlay.requestId);
    }
  }

  void _updatePendingCapability(
    DeviceCapabilityKind kind, {
    required bool denied,
  }) {
    final id = kind.requestId;
    if (!denied) {
      pendingRequests.removeManual(id);
      return;
    }
    final existing = pendingRequests.find(id);
    pendingRequests.putManual(
      PendingRequest(
        header: PendingRequestHeader(
          id: id,
          version: 'capability:${kind.id}:denied',
          kind: PendingRequestKind.capability,
          source: PendingRequestSource.platform,
          status: PendingRequestStatus.pending,
          summary: kind.summary,
          createdAt:
              existing?.header.createdAt ?? _clock().millisecondsSinceEpoch,
          target: PendingRequestTarget(capability: kind.id),
          actions: const [
            PendingRequestActionSpec(
              action: PendingRequestAction.openSettings,
              label: '打开设置',
              requiresUi: true,
            ),
          ],
        ),
        content: CapabilityPendingContent(
          capability: kind.id,
          platformState: 'denied',
        ),
      ),
    );
  }

  DeviceCapabilityKind? capabilityOf(PendingRequestSummary request) =>
      capabilityKindOf(request);

  /// 打开待处理能力请求对应的真实权限入口；无法识别时返回 false。
  Future<bool> openPendingCapability(PendingRequestSummary request) async {
    final kind = capabilityOf(request);
    if (kind == null) return false;
    await openDeviceCapability(gateway, kind);
    await refresh();
    return true;
  }

  Future<void> requestCapability(DeviceCapabilityKind kind) async {
    await gateway.request(kind);
    await refresh();
  }

  Future<void> openCapabilitySettings(DeviceCapabilityKind kind) async {
    await gateway.openSettings(kind);
    await refresh();
  }

  Future<bool> toggleAssistantOverlay() async {
    final enabled = await gateway.toggleAssistantOverlay();
    await refresh();
    return enabled;
  }

  Future<void> configureUsage({bool? enabled, bool? paused}) async {
    await gateway.configureUsage(enabled: enabled, paused: paused);
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
