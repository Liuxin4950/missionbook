import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/settings/device_capability_ports.dart';
import 'package:mission_book/application/settings/device_capability_service.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

class _FakeGateway implements DeviceCapabilityGateway {
  _FakeGateway(this.snapshot);

  DeviceCapabilitySnapshot snapshot;
  final requests = <DeviceCapabilityKind>[];
  final openedSettings = <DeviceCapabilityKind>[];
  final toggles = <bool>[];

  DeviceCapabilitySnapshot _copy({
    bool? notifications,
    bool? overlayEnabled,
  }) => DeviceCapabilitySnapshot(
    platform: snapshot.platform,
    notifications: notifications ?? snapshot.notifications,
    executionNotifications: snapshot.executionNotifications,
    exactAlarms: snapshot.exactAlarms,
    overlayEnabled: overlayEnabled ?? snapshot.overlayEnabled,
    usageEnabled: snapshot.usageEnabled,
    usageGranted: snapshot.usageGranted,
    usagePaused: snapshot.usagePaused,
  );

  @override
  Future<DeviceCapabilitySnapshot> read() async => snapshot;

  @override
  Future<void> request(DeviceCapabilityKind kind) async {
    requests.add(kind);
    if (kind == DeviceCapabilityKind.overlay) {
      snapshot = _copy(overlayEnabled: true);
    } else if (kind == DeviceCapabilityKind.notifications) {
      snapshot = _copy(notifications: true);
    }
  }

  @override
  Future<void> openSettings(DeviceCapabilityKind kind) async {
    openedSettings.add(kind);
  }

  @override
  Future<void> configureUsage({bool? enabled, bool? paused}) async {}

  @override
  Future<bool> toggleAssistantOverlay() async {
    final next = !(snapshot.overlayEnabled ?? false);
    toggles.add(next);
    snapshot = _copy(overlayEnabled: next);
    return next;
  }
}

void main() {
  test('能力刷新按当前快照登记与撤销待处理请求，并带上能力目标', () async {
    final pending = PendingRequestService();
    await pending.start();
    final gateway = _FakeGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: false,
        executionNotifications: true,
        overlayEnabled: false,
      ),
    );
    final service = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );
    await service.refresh();
    await pending.refresh();

    final overlay = pending.find('capability:assistant_overlay');
    expect(overlay, isNotNull);
    expect(overlay!.header.kind, PendingRequestKind.capability);
    expect(overlay.header.target?.capability, 'assistant_overlay');
    expect(
      overlay.header.summary,
      '跨应用悬浮窗未开启，应用外无法发现待处理请求。',
    );
    expect(pending.find('capability:notifications'), isNotNull);

    gateway.snapshot = const DeviceCapabilitySnapshot(
      platform: DevicePlatform.android,
      notifications: true,
      executionNotifications: true,
      overlayEnabled: true,
    );
    await service.refresh();
    await pending.refresh();
    expect(pending.find('capability:assistant_overlay'), isNull);
    expect(pending.find('capability:notifications'), isNull);

    service.dispose();
    pending.dispose();
  });

  test('悬浮窗能力请求走悬浮授权流程，授权后撤销待处理请求', () async {
    final pending = PendingRequestService();
    await pending.start();
    final gateway = _FakeGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: true,
        executionNotifications: true,
        overlayEnabled: false,
      ),
    );
    final service = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );
    await service.refresh();
    await pending.refresh();

    final summary = pending.summaries.single;
    expect(summary.id, 'capability:assistant_overlay');
    expect(await service.openPendingCapability(summary), isTrue);
    expect(gateway.requests, [DeviceCapabilityKind.overlay]);
    expect(gateway.openedSettings, isEmpty);
    await pending.refresh();
    expect(pending.find('capability:assistant_overlay'), isNull);

    service.dispose();
    pending.dispose();
  });

  test('通知能力请求打开系统通知设置而不是申请其他权限', () async {
    final pending = PendingRequestService();
    await pending.start();
    final gateway = _FakeGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: false,
        executionNotifications: true,
        overlayEnabled: true,
      ),
    );
    final service = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );
    await service.refresh();
    await pending.refresh();

    final summary = pending.summaries.single;
    expect(summary.id, 'capability:notifications');
    expect(await service.openPendingCapability(summary), isTrue);
    expect(gateway.openedSettings, [DeviceCapabilityKind.notifications]);
    expect(gateway.requests, isEmpty);

    service.dispose();
    pending.dispose();
  });

  test('任务提醒通知渠道单独关闭时登记同一通知能力请求', () async {
    final pending = PendingRequestService();
    await pending.start();
    final gateway = _FakeGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: true,
        executionNotifications: false,
        exactAlarms: true,
      ),
    );
    final service = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );

    await service.refresh();
    expect(pending.find('capability:notifications'), isNotNull);
    expect(pending.find('capability:exact_alarms'), isNull);

    service.dispose();
    pending.dispose();
  });

  test('Android 准时提醒权限关闭时登记请求并可直达对应系统设置', () async {
    final pending = PendingRequestService();
    await pending.start();
    final gateway = _FakeGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: true,
        executionNotifications: true,
        exactAlarms: false,
      ),
    );
    final service = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );

    await service.refresh();
    final request = pending.find('capability:exact_alarms');
    expect(request, isNotNull);
    expect(await service.openPendingCapability(request!.header.toSummary()), isTrue);
    expect(gateway.openedSettings, [DeviceCapabilityKind.exactAlarms]);

    service.dispose();
    pending.dispose();
  });

  test('仅带 capability 前缀的旧请求也能解析能力类型', () {
    const summary = PendingRequestSummary(
      id: 'capability:assistant_overlay',
      version: 'v1',
      kind: PendingRequestKind.capability,
      source: PendingRequestSource.platform,
      status: PendingRequestStatus.pending,
      summary: '旧请求',
      createdAt: 0,
      actions: [],
    );
    expect(capabilityKindOf(summary), DeviceCapabilityKind.overlay);
  });

  test('PendingRequestTarget 序列化保留能力标识', () {
    const target = PendingRequestTarget(capability: 'assistant_overlay');
    final decoded = PendingRequestTarget.fromJson(target.toJson());
    expect(decoded?.capability, 'assistant_overlay');
  });
}
