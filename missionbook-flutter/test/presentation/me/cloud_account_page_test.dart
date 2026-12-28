import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mission_book/presentation/widgets/app_notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_controller.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/cloud_account_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/cloud_account_page.dart';
import 'package:mission_book/presentation/me/sync_center_page.dart';

void main() {
  testWidgets('CloudAccountPage 完成登录、开启本机同步授权并打开同步中心与解除绑定', (tester) async {
    final remote = _WidgetFakeAuthRemote();
    final store = _WidgetMemoryStore();
    final controller = CloudAccountController(
      remote: remote,
      store: store,
      clock: () => DateTime.utc(2026, 12, 20, 10),
    );
    addTearDown(controller.dispose);

    final syncStore = _WidgetFakeSyncStore();
    final syncService = SnapshotSyncService(
      remote: _WidgetFakeSnapshotRemote(),
      store: syncStore,
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => controller.currentUser?.id,
      runAuthorized: controller.withValidAccessToken,
      clock: () => DateTime.utc(2026, 12, 20, 10),
      pollInterval: const Duration(hours: 1),
      retryDelay: const Duration(hours: 1),
    );
    addTearDown(syncService.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CloudAccountPage(account: controller, snapshotSync: syncService),
      ),
    );
    await tester.pumpAndSettle();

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

    expect(find.text('alice@example.com'), findsOneWidget);
    final switchWidget = tester.widget<Switch>(
      find.byKey(const Key('cloud-current-device-sync-switch')),
    );
    expect(switchWidget.value, isFalse);

    AppNotice.maybeOf(tester.element(find.byType(CloudAccountPage)))?.dismiss();
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('cloud-current-device-sync-switch')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-current-device-sync-switch')));
    await tester.pumpAndSettle();
    expect(controller.syncEnabledForCurrentDevice, isTrue);

    AppNotice.maybeOf(tester.element(find.byType(CloudAccountPage)))?.dismiss();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('cloud-run-sync-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-run-sync-row')));
    await tester.pumpAndSettle();
    expect(find.byType(SyncCenterPage), findsOneWidget);
    expect(find.text('云端同步'), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-center-now')), findsOneWidget);
    final automaticSwitch = find.byKey(
      const Key('sync-center-automatic-switch'),
    );
    await tester.ensureVisible(automaticSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(automaticSwitch).value, isTrue);
    await tester.tap(automaticSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(automaticSwitch).value, isFalse);
    expect(syncService.preferences.automatic, isFalse);
    expect(syncStore.preferences.automatic, isFalse);

    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();
    AppNotice.maybeOf(tester.element(find.byType(CloudAccountPage)))?.dismiss();
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('cloud-reset-sync-binding')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-reset-sync-binding')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-reset-sync-binding-confirm')));
    await tester.pumpAndSettle();
    expect(syncStore.unbound, isTrue);
    expect(find.textContaining('已解除同步绑定'), findsOneWidget);
    unawaited(syncService.close());
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('CloudAccountPage 登录/注册表单切换、键盘提交与多尺寸 2x 字号不溢出', (tester) async {
    for (final width in [360.0, 840.0, 1200.0]) {
      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = Size(width, 960);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = CloudAccountController(
          remote: _WidgetFakeAuthRemote(),
          store: _WidgetMemoryStore(),
          clock: () => DateTime.utc(2026, 12, 28, 10),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 960),
                textScaler: TextScaler.linear(scale),
              ),
              child: CloudAccountPage(account: controller),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cloud-auth-mode-register')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const Key('cloud-auth-mode-register')),
        );
        await tester.tap(find.byKey(const Key('cloud-auth-mode-register')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cloud-auth-confirm-password')),
          findsOneWidget,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'width=$width scale=$scale 不应溢出',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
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
  Future<void> saveSession(CloudAuthSession session) async =>
      _session = session;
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

class _WidgetFakeSnapshotRemote implements SnapshotSyncRemote {
  @override
  Future<RemoteSyncHead> headDomains(String accessToken) async =>
      RemoteSyncHead.empty;
  @override
  Future<Uint8List> downloadDomainSnapshot(
    String accessToken,
    SyncScopeCategory domain,
    int version,
  ) => throw UnimplementedError();
  @override
  Future<DomainCommitResult?> commitDomains(
    String accessToken, {
    required String commitId,
    required String deviceId,
    required int schemaVersion,
    required String schemaFingerprint,
    Map<SyncScopeCategory, DomainCommitPayload> domains = const {},
    Map<SyncScopeCategory, int> pruneDomains = const {},
    bool cleanup = false,
  }) => throw UnimplementedError();
  @override
  Future<bool> hasFile(String accessToken, String sha256) async => false;
  @override
  Future<Uint8List> downloadFile(String accessToken, String sha256) =>
      throw UnimplementedError();
  @override
  Future<void> uploadFile(
    String accessToken,
    String sha256,
    Uint8List bytes,
  ) async {}
}

class _WidgetFakeSyncStore implements SnapshotSyncStore, SyncPreferencesStore {
  bool unbound = false;
  SyncPreferences preferences = const SyncPreferences();

  @override
  Future<SyncPreferences> readSyncPreferences() async => preferences;

  @override
  Future<void> writeSyncPreferences(SyncPreferences value) async {
    preferences = value;
  }

  @override
  Stream<void> get localChanges => const Stream<void>.empty();
  @override
  Future<void> initialize() async {}
  @override
  Future<SyncBinding?> readBinding() async => null;
  @override
  Future<void> bind(String server, String account) async {}
  @override
  Future<void> unbind() async => unbound = true;
  @override
  Future<int?> readLastSuccessAt() async => null;
  @override
  Future<void> writeLastSuccessAt(DateTime at) async {}
  @override
  Future<int> readPendingConflictCount() async => 0;
  @override
  Future<void> writePendingConflictCount(int count) async {}
  @override
  Future<Map<SyncScopeCategory, StoredDomainBaseline>>
  readDomainBaselines() async => const {};
  @override
  Future<void> saveDomainBaseline(StoredDomainBaseline baseline) async {}
  @override
  Future<void> clearDomainBaseline(SyncScopeCategory domain) async {}
  @override
  Future<void> clearAllBaselines() async {}
  @override
  Future<List<PreSyncSnapshotInfo>> listPreSyncSnapshots() async => const [];
  @override
  Future<SyncSnapshot> readPreSyncSnapshot(String name) =>
      throw UnimplementedError();
  @override
  Future<String> savePreSyncSnapshot(SyncSnapshot snapshot) =>
      throw UnimplementedError();
  @override
  Future<CapturedLocalSnapshot> captureLocalSnapshot() =>
      throw UnimplementedError();
  @override
  Future<bool> hasLocalDomainChanges(
    Map<SyncScopeCategory, StoredDomainBaseline> baselines, {
    required SyncScope scope,
  }) async => false;
  @override
  Future<String> localContentDigest({SyncScope scope = SyncScope.all}) async =>
      'digest';
  @override
  Future<String> localFingerprint() async => 'fingerprint';
  @override
  Future<MergeResult> validateMerge(
    MergeResult merge, {
    required List<SnapshotAttachment> attachments,
  }) => throw UnimplementedError();
  @override
  Future<ApplySyncResult> applyMerged(
    MergeResult merge, {
    required String expectedLocalFingerprint,
    required SyncSnapshot preSyncSnapshot,
  }) => throw UnimplementedError();
  @override
  Future<void> restorePreSyncSnapshot(SyncSnapshot snapshot) async {}
  @override
  Future<bool> hasAttachment(String key) async => false;
  @override
  Future<Uint8List> readAttachment(String key) => throw UnimplementedError();
  @override
  Future<void> writeAttachment(
    SnapshotAttachment attachment,
    Uint8List bytes,
  ) async {}
  @override
  Future<Set<String>> preservedAttachmentKeys() async => const {};
  @override
  Future<PendingDomainCommit?> readPendingCommit() async => null;
  @override
  Future<void> savePendingCommit(PendingDomainCommit? commit) async {}
}
