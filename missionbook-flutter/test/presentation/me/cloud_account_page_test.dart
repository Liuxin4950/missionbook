import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_controller.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/cloud_account_ports.dart';
import 'package:mission_book/application/cloud/mission_sync_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/cloud_account_page.dart';
import 'package:mission_book/presentation/me/mission_sync_sheet.dart';

void main() {
  testWidgets('CloudAccountPage 完成登录、开启本机同步授权并直接触发同步（无需手输凭据）', (tester) async {
    final remote = _WidgetFakeAuthRemote();
    final store = _WidgetMemoryStore();
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);

    final syncRemote = _WidgetFakeSyncRemote();
    final replica = _WidgetEmptyReplica();
    final syncService = MissionSyncService(
      syncRemote,
      replica,
      runAuthorized: controller.withValidAccessToken,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CloudAccountPage(account: controller, missionSync: syncService),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 登录表单可见
    await tester.enterText(
      find.byKey(const Key('cloud-auth-email')),
      'alice@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('cloud-auth-password')),
      'Password123',
    );
    await tester.tap(find.byKey(const Key('cloud-auth-submit')));
    await tester.pumpAndSettle();

    // 2. 登录后默认未开启本机同步（红线）
    expect(find.text('alice@example.com'), findsOneWidget);
    final switchWidget = tester.widget<Switch>(
      find.byKey(const Key('cloud-current-device-sync-switch')),
    );
    expect(switchWidget.value, isFalse);

    // 3. 开启本机云端同步开关
    await tester.tap(find.byKey(const Key('cloud-current-device-sync-switch')));
    await tester.pumpAndSettle();
    expect(controller.syncEnabledForCurrentDevice, isTrue);

    // 4. 点击「立即同步任务」打开新版同步弹层，无需手输凭据直接同步
    await tester.tap(find.byKey(const Key('cloud-run-sync-row')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byKey(const Key('sync-missions-now')));
    await tester.pumpAndSettle();
    expect(syncRemote.listCalls, 1);
    expect(find.textContaining('已上传 0 项'), findsOneWidget);

    // 5. 关闭弹层后重置本机同步绑定，清空旧账号绑定与本地同步进度
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('cloud-reset-sync-binding')));
    await tester.tap(find.byKey(const Key('cloud-reset-sync-binding')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('cloud-reset-sync-binding-confirm')),
    );
    await tester.pumpAndSettle();
    expect(replica.unbound, isTrue);
    // 之前登录与开启同步的提示仍在队列中，推进时间让「重置绑定」提示上屏。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('已重置本机同步绑定'), findsOneWidget);
  });

  testWidgets('MissionSyncSheet 未登录时引导前往登录', (tester) async {
    final controller = CloudAccountController(
      remote: _WidgetFakeAuthRemote(),
      store: _WidgetMemoryStore(),
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    final service = MissionSyncService(
      _WidgetFakeSyncRemote(),
      _WidgetEmptyReplica(),
      runAuthorized: controller.withValidAccessToken,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MissionSyncSheet(service: service, account: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('尚未登录云端账号'), findsOneWidget);
    expect(find.byKey(const Key('sync-open-account')), findsOneWidget);
    expect(find.byKey(const Key('sync-missions-now')), findsNothing);
  });

  testWidgets('MissionSyncSheet 本机未授权时可直接开启并进入就绪态', (tester) async {
    final controller = CloudAccountController(
      remote: _WidgetFakeAuthRemote(),
      store: _WidgetMemoryStore(),
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.login(email: 'alice@example.com', password: 'Password123');
    final service = MissionSyncService(
      _WidgetFakeSyncRemote(),
      _WidgetEmptyReplica(),
      runAuthorized: controller.withValidAccessToken,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MissionSyncSheet(service: service, account: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本机尚未开启云端同步'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sync-enable-device-now')));
    await tester.pumpAndSettle();
    expect(controller.syncEnabledForCurrentDevice, isTrue);
    expect(find.text('本机同步已就绪'), findsOneWidget);
    expect(find.byKey(const Key('sync-missions-now')), findsOneWidget);
  });
}

class _WidgetMemoryStore implements CloudSessionStore {
  CloudAuthSession? _session;

  @override
  Future<void> clearSession() async => _session = null;

  @override
  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity() async =>
      const CloudDeviceIdentity(
        deviceId: 'dev-a',
        deviceName: 'Windows 电脑',
        platform: 'windows',
      );

  @override
  Future<CloudAuthSession?> readSession() async => _session;

  @override
  Future<void> saveSession(CloudAuthSession session) async => _session = session;
}

class _WidgetFakeAuthRemote implements CloudAuthRemote {
  bool _syncEnabled = false;
  final _now = DateTime.utc(2026, 12, 20, 10);

  CloudUserProfile get _user => CloudUserProfile(
    id: 'user-1',
    email: 'alice@example.com',
    nickname: 'Alice',
    role: 'USER',
    status: 'ACTIVE',
    createdAt: _now,
  );

  CloudDevice get _device => CloudDevice(
    id: 'd-row-1',
    deviceId: 'dev-a',
    deviceName: 'Windows 电脑',
    platform: 'windows',
    syncEnabled: _syncEnabled,
    currentDevice: true,
    hasActiveSession: true,
    lastActiveAt: _now,
    createdAt: _now,
  );

  @override
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    required CloudDeviceIdentity device,
  }) async => CloudAuthSession(
    accessToken: 'jwt-valid',
    refreshToken: 'refresh-1',
    accessTokenExpiresAt: _now.add(const Duration(minutes: 15)),
    refreshTokenExpiresAt: _now.add(const Duration(days: 30)),
    user: _user,
    device: _device,
  );

  @override
  Future<CloudDevice> updateDeviceSync(
    String accessToken,
    String deviceId, {
    required bool syncEnabled,
  }) async {
    _syncEnabled = syncEnabled;
    return _device;
  }

  @override
  Future<List<CloudDevice>> listDevices(String accessToken) async => [_device];
  @override
  Future<CloudUserProfile> getProfile(String accessToken) async => _user;
  @override
  Future<CloudUserProfile> register({
    required String email,
    required String password,
    String? nickname,
  }) async => _user;
  @override
  Future<CloudAuthSession> refresh({
    required String refreshToken,
    required String deviceId,
  }) => throw UnimplementedError();
  @override
  Future<void> logout(String accessToken) async {}
  @override
  Future<void> logoutAll(String accessToken) async {}
  @override
  Future<CloudUserProfile> updateProfile(
    String accessToken, {
    required String? nickname,
  }) async => _user;
  @override
  Future<void> changePassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  }) async {}
  @override
  Future<void> revokeDevice(String accessToken, String deviceId) async {}
}

class _WidgetFakeSyncRemote implements MissionSyncRemote {
  int listCalls = 0;

  @override
  Future<MissionSyncPage> listMissions(String accessToken, {String? after}) async {
    listCalls++;
    return (account: 'user-1', missions: const <RemoteMissionSnapshot>[], nextAfter: null);
  }

  @override
  Future<RemoteMissionSnapshot?> writeMission(
    String accessToken,
    String id,
    int baseRevision,
    task,
  ) async => null;
}

class _WidgetEmptyReplica implements MissionSyncReplica {
  bool unbound = false;

  @override
  Future<void> acknowledge(RemoteMissionSnapshot snapshot) async {}
  @override
  Future<bool> apply(
    RemoteMissionSnapshot snapshot,
    LocalMissionSyncState expected,
  ) async => false;
  @override
  Future<void> bind(String account) async {}
  @override
  Future<void> unbind() async => unbound = true;
  @override
  Future<Set<String>> localIds() async => {};
  @override
  Future<bool> markPending(
    String id,
    int baseRevision,
    LocalMissionSyncState expected,
  ) async => false;
  @override
  Future<Map<String, LocalMissionSyncState>> readBatch(List<String> ids) async =>
      {};
}
