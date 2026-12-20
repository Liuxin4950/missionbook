import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_controller.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/cloud_account_ports.dart';
import 'package:mission_book/application/cloud/mission_sync_service.dart';

void main() {
  test('注册后自动登录保存会话且新设备默认不开启云端同步', () async {
    final store = _MemorySessionStore();
    final remote = _FakeCloudAuthRemote();
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);

    await controller.register(
      email: 'alice@example.com',
      password: 'Password123',
      nickname: 'Alice',
    );

    expect(controller.isSignedIn, isTrue);
    expect(controller.currentUser?.email, 'alice@example.com');
    expect(controller.syncEnabledForCurrentDevice, isFalse);
    expect(store.savedSession?.refreshToken, 'refresh-1');
  });

  test('并发请求遇到临近过期令牌时只触发一次单飞刷新，不触发后端重放误杀', () async {
    var now = DateTime.utc(2026, 12, 20, 10, 14, 30);
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-old',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 10, 15, 0),
      ),
    );
    final remote = _FakeCloudAuthRemote()..refreshDelay = const Duration(milliseconds: 20);
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => now,
    );
    addTearDown(controller.dispose);

    final tokens = await Future.wait([
      controller.withValidAccessToken((token) async => token),
      controller.withValidAccessToken((token) async => token),
      controller.withValidAccessToken((token) async => token),
    ]);

    expect(remote.refreshCalls, 1);
    expect(tokens, ['access-refreshed-1', 'access-refreshed-1', 'access-refreshed-1']);
    expect(store.savedSession?.refreshToken, 'refresh-refreshed-1');
  });

  test('刷新失败返回 401 时清理本地失效会话', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-expired',
        refreshToken: 'refresh-revoked',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 9),
      ),
    );
    final remote = _FakeCloudAuthRemote()
      ..refreshError = const CloudApiException(
        '令牌已失效',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      );
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);

    await expectLater(
      controller.withValidAccessToken((token) async => token),
      throwsA(isA<CloudApiException>().having((e) => e.isUnauthenticated, '401', isTrue)),
    );
    expect(controller.isSignedIn, isFalse);
    expect(store.savedSession, isNull);
  });

  test('开启本机同步授权后更新当前设备状态；同步遇 403 翻译为清晰红线提示', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-valid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final remote = _FakeCloudAuthRemote();
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final syncService = MissionSyncService(
      _ForbiddenSyncRemote(),
      _UnusedReplica(),
      runAuthorized: controller.withValidAccessToken,
    );
    await expectLater(
      syncService.sync(),
      throwsA(
        isA<MissionSyncException>().having(
          (e) => e.message,
          'message',
          contains('尚未开启云端同步'),
        ),
      ),
    );

    await controller.setDeviceSyncEnabled('dev-1', true);
    expect(controller.syncEnabledForCurrentDevice, isTrue);
    expect(store.savedSession?.device.syncEnabled, isTrue);
  });

  test('远端登出失败时仍清理本地会话，防止卡死退出流程', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-valid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final remote = _FakeCloudAuthRemote()..failLogout = true;
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.logoutCurrentDevice();
    expect(controller.isSignedIn, isFalse);
    expect(store.savedSession, isNull);
  });

  test('远端返回 401 时自动单飞刷新一次并重试成功', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-invalid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final remote = _FakeCloudAuthRemote();
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    var attempts = 0;
    final token = await controller.withValidAccessToken((accessToken) async {
      attempts++;
      if (attempts == 1) {
        throw const CloudApiException(
          '令牌已过期',
          statusCode: 401,
          code: 'UNAUTHENTICATED',
        );
      }
      return accessToken;
    });
    expect(attempts, 2);
    expect(remote.refreshCalls, 1);
    expect(token, 'access-refreshed-1');
  });

  test('刷新在途时登出并换号，旧刷新结果不会覆盖或清空新会话', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-a',
        refreshToken: 'refresh-a',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final refreshGate = Completer<CloudAuthSession>();
    final refreshStarted = Completer<void>();
    final remote = _FakeCloudAuthRemote()
      ..refreshStartedNotifier = refreshStarted
      ..loginSession = _session(
        accessToken: 'access-b',
        refreshToken: 'refresh-b',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
        userId: 'user-2',
        email: 'bob@example.com',
      )
      ..refreshHandler = () => refreshGate.future;
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final pending = controller.withValidAccessToken((accessToken) async {
      if (accessToken == 'access-a') {
        throw const CloudApiException(
          '令牌已过期',
          statusCode: 401,
          code: 'UNAUTHENTICATED',
        );
      }
      return accessToken;
    });
    await refreshStarted.future;

    await controller.logoutCurrentDevice();
    await controller.login(email: 'bob@example.com', password: 'Password123');
    expect(controller.currentUser?.email, 'bob@example.com');

    refreshGate.complete(
      _session(
        accessToken: 'access-a-refreshed',
        refreshToken: 'refresh-a-refreshed',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 13),
      ),
    );
    await expectLater(pending, throwsA(isA<CloudApiException>()));
    expect(controller.currentUser?.email, 'bob@example.com');
    expect(controller.session?.refreshToken, 'refresh-b');
    expect(store.savedSession?.refreshToken, 'refresh-b');
  });

  test('旧刷新返回 401 时不会误清新账号会话', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-a',
        refreshToken: 'refresh-a',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final refreshGate = Completer<CloudAuthSession>();
    final refreshStarted = Completer<void>();
    final remote = _FakeCloudAuthRemote()
      ..refreshStartedNotifier = refreshStarted
      ..loginSession = _session(
        accessToken: 'access-b',
        refreshToken: 'refresh-b',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
        userId: 'user-2',
        email: 'bob@example.com',
      )
      ..refreshHandler = () => refreshGate.future;
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    final pending = controller.withValidAccessToken((accessToken) async {
      if (accessToken == 'access-a') {
        throw const CloudApiException(
          '令牌已过期',
          statusCode: 401,
          code: 'UNAUTHENTICATED',
        );
      }
      return accessToken;
    });
    await refreshStarted.future;

    await controller.logoutCurrentDevice();
    await controller.login(email: 'bob@example.com', password: 'Password123');
    refreshGate.completeError(
      const CloudApiException(
        '刷新令牌已吊销',
        statusCode: 401,
        code: 'UNAUTHENTICATED',
      ),
    );
    await expectLater(pending, throwsA(isA<CloudApiException>()));
    expect(controller.currentUser?.email, 'bob@example.com');
    expect(store.savedSession?.refreshToken, 'refresh-b');
  });

  test('refreshAccountState 并行请求同时失败时只抛出受控异常且不遗留未处理错误', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-valid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final remote = _FakeCloudAuthRemote()
      ..failProfile = true
      ..failDevices = true;
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await expectLater(
      controller.refreshAccountState(),
      throwsA(isA<CloudApiException>()),
    );
    expect(controller.busy, isFalse);
    expect(controller.isSignedIn, isTrue);
  });

  test('全端登出成功后清空本地会话与安全存储', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-valid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final controller = CloudAccountController(
      remote: _FakeCloudAuthRemote(),
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.logoutAllDevices();
    expect(controller.isSignedIn, isFalse);
    expect(store.savedSession, isNull);
  });

  test('全端登出远端失败时仍清理本地会话', () async {
    final store = _MemorySessionStore(
      initial: _session(
        accessToken: 'access-valid',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ),
    );
    final remote = _FakeCloudAuthRemote()..failLogoutAll = true;
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.logoutAllDevices();
    expect(controller.isSignedIn, isFalse);
    expect(store.savedSession, isNull);
  });
}

CloudAuthSession _session({
  required String accessToken,
  required String refreshToken,
  required DateTime accessExpiresAt,
  bool syncEnabled = false,
  String userId = 'user-1',
  String email = 'alice@example.com',
}) {
  final now = DateTime.utc(2026, 12, 20, 10);
  return CloudAuthSession(
    accessToken: accessToken,
    refreshToken: refreshToken,
    accessTokenExpiresAt: accessExpiresAt,
    refreshTokenExpiresAt: now.add(const Duration(days: 30)),
    user: CloudUserProfile(
      id: userId,
      email: email,
      nickname: 'Alice',
      role: 'USER',
      status: 'ACTIVE',
      createdAt: now,
    ),
    device: CloudDevice(
      id: 'row-1',
      deviceId: 'dev-1',
      deviceName: 'Windows 电脑',
      platform: 'windows',
      syncEnabled: syncEnabled,
      currentDevice: true,
      hasActiveSession: true,
      lastActiveAt: now,
      createdAt: now,
    ),
  );
}

class _MemorySessionStore implements CloudSessionStore {
  _MemorySessionStore({CloudAuthSession? initial}) : savedSession = initial;

  CloudAuthSession? savedSession;

  @override
  Future<void> clearSession() async => savedSession = null;

  @override
  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity() async =>
      const CloudDeviceIdentity(
        deviceId: 'dev-1',
        deviceName: 'Windows 电脑',
        platform: 'windows',
      );

  @override
  Future<CloudAuthSession?> readSession() async => savedSession;

  @override
  Future<void> saveSession(CloudAuthSession session) async =>
      savedSession = session;
}

class _FakeCloudAuthRemote implements CloudAuthRemote {
  int refreshCalls = 0;
  Duration refreshDelay = Duration.zero;
  CloudApiException? refreshError;
  bool failLogout = false;
  bool failLogoutAll = false;
  bool failProfile = false;
  bool failDevices = false;
  CloudAuthSession? loginSession;
  Future<CloudAuthSession> Function()? refreshHandler;
  Completer<void>? refreshStartedNotifier;

  @override
  Future<CloudUserProfile> register({
    required String email,
    required String password,
    String? nickname,
  }) async => CloudUserProfile(
    id: 'user-1',
    email: email,
    nickname: nickname,
    role: 'USER',
    status: 'ACTIVE',
    createdAt: DateTime.utc(2026, 12, 20, 10),
  );

  @override
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    required CloudDeviceIdentity device,
  }) async =>
      loginSession ??
      _session(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 10, 15),
      );

  @override
  Future<CloudAuthSession> refresh({
    required String refreshToken,
    required String deviceId,
  }) async {
    refreshCalls++;
    final notifier = refreshStartedNotifier;
    if (notifier != null && !notifier.isCompleted) {
      notifier.complete();
    }
    final handler = refreshHandler;
    if (handler != null) return handler();
    if (refreshDelay > Duration.zero) {
      await Future<void>.delayed(refreshDelay);
    }
    if (refreshError != null) throw refreshError!;
    return _session(
      accessToken: 'access-refreshed-$refreshCalls',
      refreshToken: 'refresh-refreshed-$refreshCalls',
      accessExpiresAt: DateTime.utc(2026, 12, 20, 11),
    );
  }

  @override
  Future<void> logout(String accessToken) async {
    if (failLogout) throw const CloudApiException('网络断开');
  }

  @override
  Future<void> logoutAll(String accessToken) async {
    if (failLogoutAll) throw const CloudApiException('网络断开');
  }

  @override
  Future<CloudUserProfile> getProfile(String accessToken) async {
    if (failProfile) throw const CloudApiException('资料请求失败');
    return _session(
      accessToken: accessToken,
      refreshToken: 'refresh-1',
      accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
    ).user;
  }

  @override
  Future<CloudUserProfile> updateProfile(
    String accessToken, {
    required String? nickname,
  }) async => CloudUserProfile(
    id: 'user-1',
    email: 'alice@example.com',
    nickname: nickname,
    role: 'USER',
    status: 'ACTIVE',
    createdAt: DateTime.utc(2026, 12, 20, 10),
  );

  @override
  Future<void> changePassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  }) async {}

  @override
  Future<List<CloudDevice>> listDevices(String accessToken) async {
    if (failDevices) throw const CloudApiException('设备请求失败');
    return [
      _session(
        accessToken: accessToken,
        refreshToken: 'refresh-1',
        accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
      ).device,
    ];
  }

  @override
  Future<CloudDevice> updateDeviceSync(
    String accessToken,
    String deviceId, {
    required bool syncEnabled,
  }) async => _session(
    accessToken: accessToken,
    refreshToken: 'refresh-1',
    accessExpiresAt: DateTime.utc(2026, 12, 20, 12),
    syncEnabled: syncEnabled,
  ).device;

  @override
  Future<void> revokeDevice(String accessToken, String deviceId) async {}
}

class _ForbiddenSyncRemote implements MissionSyncRemote {
  @override
  Future<MissionSyncPage> listMissions(String accessToken, {String? after}) =>
      throw const CloudApiException('无权执行此操作', statusCode: 403, code: 'FORBIDDEN');

  @override
  Future<RemoteMissionSnapshot?> writeMission(
    String accessToken,
    String id,
    int baseRevision,
    task,
  ) => throw UnimplementedError();
}

class _UnusedReplica implements MissionSyncReplica {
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
  Future<void> unbind() async {}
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
