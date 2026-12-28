import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_controller.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/cloud_account_ports.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/me/cloud_account_page.dart';
import 'package:mission_book/presentation/me/me_page.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';

const _syncHelp =
    '数据始终保存在本机；可在同步中心按类别细分选择目标、任务、记录、AI 会话、记忆与总结是否同步，模型配置和密钥亦可单独选择同步（资料库原件与本机偏好不参与）。';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 10, 23, 6);
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db), clock: () => now);
    goals = goalServiceForTest(DriftGoalRepository(db));
  });

  tearDown(() async {
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  CloudAccountController controllerFor(
    _MemoryStore store, [
    _FakeAuthRemote? remote,
  ]) {
    final controller = CloudAccountController(
      remote: remote ?? _FakeAuthRemote(),
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> open(
    WidgetTester tester, {
    CloudAccountController? cloudAccount,
    double scale = 1,
    Size size = const Size(390, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: MePage(
            device: TestAppDevice(),
            backup: TestBackup(),
            missions: missions,
            goals: goals,
            cloudAccount: cloudAccount,
            clock: () => now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  AppSegmentedControl<bool> modeControl(WidgetTester tester) =>
      tester.widget<AppSegmentedControl<bool>>(
        find.byKey(const Key('profile-cloud-mode')),
      );

  testWidgets('云端模式下资料与账号融合为单行：账号文字纯展示，未登录隐藏编辑', (tester) async {
    final controller = controllerFor(_MemoryStore());
    await open(tester, cloudAccount: controller, size: const Size(1200, 1000));

    final cardFinder = find.byKey(const Key('profile-card'));
    final card = tester.getRect(cardFinder);
    expect(find.text('尚未登录云端账号'), findsOneWidget);
    expect(find.text('本机使用者'), findsNothing);
    expect(find.text('登录 / 注册'), findsNothing);
    expect(find.byKey(const Key('profile-edit')), findsNothing);
    expect(
      find.descendant(
        of: cardFinder,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: cardFinder,
        matching: find.byKey(const Key('profile-cloud-mode')),
      ),
      findsOneWidget,
    );
    expect(modeControl(tester).pill, isTrue);
    expect(modeControl(tester).selected, isFalse);
    expect(card.height, lessThan(130));

    final account = tester.getRect(find.byKey(const Key('profile-cloud-account')));
    final mode = tester.getRect(find.byKey(const Key('profile-cloud-mode')));
    final settings = tester.getRect(find.byKey(const Key('me-settings')));
    expect(mode.right, lessThanOrEqualTo(settings.left));
    for (final rect in [account, mode, settings]) {
      expect(rect.center.dy, closeTo(card.center.dy, 1));
    }
    expect(mode.width, lessThan(260));

    await tester.tap(find.text('尚未登录云端账号'));
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsNothing);

    await tester.tap(find.byKey(const Key('profile-cloud-sync')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsOneWidget);
  });

  testWidgets('未登录隐藏编辑；登录后显示账号与编辑，可切换同步并进入账号管理', (tester) async {
    final remote = _FakeAuthRemote();
    final controller = controllerFor(_MemoryStore(), remote);
    await open(tester, cloudAccount: controller);

    expect(find.byKey(const Key('profile-edit')), findsNothing);
    await tester.tap(find.byKey(const Key('profile-cloud-sync')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cloud-auth-email')), 'alice@example.com');
    await tester.enterText(find.byKey(const Key('cloud-auth-password')), 'Password123');
    await tester.tap(find.byKey(const Key('cloud-auth-submit')));
    await tester.pumpAndSettle();
    expect(controller.isSignedIn, isTrue);
    expect(controller.syncEnabledForCurrentDevice, isFalse);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('尚未登录云端账号'), findsNothing);
    expect(find.text('Alice · alice@example.com'), findsOneWidget);
    expect(find.byKey(const Key('profile-edit')), findsOneWidget);
    expect(remote.updateSyncCalls, 0);
    expect(modeControl(tester).selected, isFalse);

    await tester.tap(find.byKey(const Key('profile-cloud-sync')));
    await tester.pumpAndSettle();
    expect(remote.updateSyncCalls, 1);
    expect(controller.syncEnabledForCurrentDevice, isTrue);
    expect(modeControl(tester).selected, isTrue);

    await tester.tap(find.byKey(const Key('profile-cloud-local')));
    await tester.pumpAndSettle();
    expect(remote.updateSyncCalls, 2);
    expect(controller.syncEnabledForCurrentDevice, isFalse);
    expect(modeControl(tester).selected, isFalse);

    await tester.tap(find.byKey(const Key('me-settings')));
    await tester.pumpAndSettle();
    final entry = find.byKey(const Key('settings-cloud-account-entry'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsOneWidget);
    expect(find.text('账号信息'), findsOneWidget);
  });

  testWidgets('已登录点编辑资料可修改账号昵称；帮助提示不跳转；同步切换失败保持原状态', (tester) async {
    final remote = _FakeAuthRemote()..syncEnabled = true;
    final controller = controllerFor(
      _MemoryStore(initial: _session(syncEnabled: true)),
      remote,
    );
    await open(tester, cloudAccount: controller, size: const Size(1200, 1000));

    expect(find.text('Alice · alice@example.com'), findsOneWidget);
    expect(modeControl(tester).selected, isTrue);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('help-Alice · alice@example.com')));
    await tester.pumpAndSettle();
    expect(find.text(_syncHelp), findsOneWidget);
    expect(find.byType(CloudAccountPage), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('profile-edit')));
    await tester.pumpAndSettle();
    expect(find.text('修改账号昵称'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cloud-nickname-input')), 'Bob');
    await tester.tap(find.byKey(const Key('cloud-nickname-save')));
    await tester.pumpAndSettle();
    expect(controller.currentUser?.nickname, 'Bob');
    expect(find.text('Bob · alice@example.com'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    remote.updateSyncError = const CloudApiException(
      '无权执行此操作',
      statusCode: 403,
      code: 'FORBIDDEN',
    );
    await tester.tap(find.byKey(const Key('profile-cloud-local')));
    await tester.pumpAndSettle();
    expect(controller.syncEnabledForCurrentDevice, isTrue);
    expect(modeControl(tester).selected, isTrue);
    expect(find.text('无权执行此操作'), findsOneWidget);

    remote.updateSyncError = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-cloud-local')));
    await tester.pumpAndSettle();
    expect(controller.syncEnabledForCurrentDevice, isFalse);
    expect(modeControl(tester).selected, isFalse);
    expect(remote.updateSyncCalls, 2);
  });

  testWidgets('会话读取完成前只显示读取中，不闪现账号或胶囊', (tester) async {
    final gate = Completer<CloudAuthSession?>();
    final store = _MemoryStore()..readGate = gate;
    final controller = controllerFor(store);
    await open(tester, cloudAccount: controller);

    expect(find.byKey(const Key('profile-cloud-loading')), findsOneWidget);
    expect(find.byKey(const Key('profile-cloud-account')), findsNothing);
    expect(find.byKey(const Key('profile-cloud-mode')), findsNothing);
    expect(find.byKey(const Key('profile-edit')), findsNothing);
    expect(find.byKey(const Key('me-settings')), findsOneWidget);

    gate.complete(_session());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-cloud-loading')), findsNothing);
    expect(find.text('Alice · alice@example.com'), findsOneWidget);
    expect(find.byKey(const Key('profile-cloud-mode')), findsOneWidget);
    expect(find.byKey(const Key('profile-edit')), findsOneWidget);
  });

  testWidgets('纯本机模式保留本机名称且不显示编辑资料与胶囊', (tester) async {
    await open(tester);
    expect(find.text('本机使用者'), findsOneWidget);
    expect(find.byKey(const Key('profile-edit')), findsNothing);
    expect(find.byKey(const Key('me-settings')), findsOneWidget);
    expect(find.byKey(const Key('profile-cloud-section')), findsNothing);
    expect(find.byKey(const Key('profile-cloud-mode')), findsNothing);
    expect(find.byKey(const Key('profile-cloud-account')), findsNothing);
  });

  testWidgets('窄屏大字下胶囊换行左对齐且不溢出，仍可点云端同步进入登录页', (tester) async {
    final controller = controllerFor(_MemoryStore());
    await open(tester, cloudAccount: controller, scale: 2);

    expect(find.byKey(const Key('profile-cloud-account')), findsOneWidget);
    expect(find.byKey(const Key('profile-cloud-mode')), findsOneWidget);
    expect(find.byKey(const Key('profile-edit')), findsNothing);
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byKey(const Key('profile-card')));
    final settings = tester.getRect(find.byKey(const Key('me-settings')));
    final mode = tester.getRect(find.byKey(const Key('profile-cloud-mode')));
    expect(mode.top, greaterThanOrEqualTo(settings.bottom));
    expect(mode.left, closeTo(card.left + 20, 0.1));
    expect(mode.right, lessThanOrEqualTo(card.right));
    await tester.ensureVisible(find.byKey(const Key('profile-cloud-sync')));
    await tester.tap(find.byKey(const Key('profile-cloud-sync')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsOneWidget);
  });
}

CloudAuthSession _session({bool syncEnabled = false, String? nickname = 'Alice'}) {
  final now = DateTime.utc(2026, 12, 20, 10);
  return CloudAuthSession(
    accessToken: 'jwt-valid',
    refreshToken: 'refresh-1',
    accessTokenExpiresAt: now.add(const Duration(minutes: 15)),
    refreshTokenExpiresAt: now.add(const Duration(days: 30)),
    user: CloudUserProfile(
      id: 'user-1',
      email: 'alice@example.com',
      nickname: nickname,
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

class _MemoryStore implements CloudSessionStore {
  _MemoryStore({this.initial});

  CloudAuthSession? initial;
  Completer<CloudAuthSession?>? readGate;

  @override
  Future<void> clearSession() async => initial = null;

  @override
  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity() async =>
      const CloudDeviceIdentity(
        deviceId: 'dev-1',
        deviceName: 'Windows 电脑',
        platform: 'windows',
      );

  @override
  Future<CloudAuthSession?> readSession() => readGate?.future ?? Future.value(initial);

  @override
  Future<void> saveSession(CloudAuthSession session) async => initial = session;
}

class _FakeAuthRemote implements CloudAuthRemote {
  bool syncEnabled = false;
  int updateSyncCalls = 0;
  CloudApiException? updateSyncError;
  String? nickname = 'Alice';
  final _now = DateTime.utc(2026, 12, 20, 10);

  CloudUserProfile get _user => CloudUserProfile(
    id: 'user-1',
    email: 'alice@example.com',
    nickname: nickname,
    role: 'USER',
    status: 'ACTIVE',
    createdAt: _now,
  );

  CloudDevice get _device => CloudDevice(
    id: 'row-1',
    deviceId: 'dev-1',
    deviceName: 'Windows 电脑',
    platform: 'windows',
    syncEnabled: syncEnabled,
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
  Future<CloudUserProfile> register({
    required String email,
    required String password,
    String? nickname,
  }) async => _user;

  @override
  Future<CloudAuthSession> refresh({
    required String refreshToken,
    required String deviceId,
  }) async => CloudAuthSession(
    accessToken: 'jwt-refreshed',
    refreshToken: 'refresh-2',
    accessTokenExpiresAt: _now.add(const Duration(minutes: 15)),
    refreshTokenExpiresAt: _now.add(const Duration(days: 30)),
    user: _user,
    device: _device,
  );

  @override
  Future<void> logout(String accessToken) async {}

  @override
  Future<void> logoutAll(String accessToken) async {}

  @override
  Future<CloudUserProfile> getProfile(String accessToken) async => _user;

  @override
  Future<CloudUserProfile> updateProfile(
    String accessToken, {
    required String? nickname,
  }) async {
    this.nickname = nickname;
    return _user;
  }

  @override
  Future<void> changePassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  }) async {}

  @override
  Future<List<CloudDevice>> listDevices(String accessToken) async => [_device];

  @override
  Future<CloudDevice> updateDeviceSync(
    String accessToken,
    String deviceId, {
    required bool syncEnabled,
  }) async {
    updateSyncCalls++;
    final error = updateSyncError;
    if (error != null) throw error;
    this.syncEnabled = syncEnabled;
    return _device;
  }

  @override
  Future<void> revokeDevice(String accessToken, String deviceId) async {}
}
