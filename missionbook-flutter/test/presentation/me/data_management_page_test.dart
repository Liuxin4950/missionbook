import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/cloud_account_controller.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/cloud_account_ports.dart';
import 'package:mission_book/application/cloud/data_management.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/presentation/me/cloud_account_page.dart';
import 'package:mission_book/presentation/me/data_management_page.dart';

Future<void> _settleWithCompute(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('DataManagementPage 支持一键全选、按类细分清理与未登录/未授权闭环引导', (
    tester,
  ) async {
    final localStore = _FakeStorageLocal();
    final authRemote = _FakeAuthRemote();
    final sessionStore = _MemorySessionStore();
    final account = CloudAccountController(
      remote: authRemote,
      store: sessionStore,
      clock: () => DateTime.utc(2026, 12, 28, 10),
    );
    addTearDown(account.dispose);

    final syncService = SnapshotSyncService(
      remote: _EmptyRemote(),
      store: _IdleSyncStore(),
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => account.currentUser?.id,
      runAuthorized: account.withValidAccessToken,
    );
    addTearDown(() => unawaited(syncService.close()));

    final reloads = <String>[];
    final management = DataManagementService(
      local: localStore,
      catalog: syncAggregateCatalog,
      sync: syncService,
      applyGuard: <T>(Future<T> Function() run) => run(),
      onReload: reloads.add,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: DataManagementPage(
          service: management,
          account: account,
          snapshotSync: syncService,
        ),
      ),
    );
    await _settleWithCompute(tester);

    // 本机视图：全选全部 -> 确认统一清空。
    expect(find.byKey(const Key('storage-preset-all')), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage-preset-all')));
    await tester.pumpAndSettle();
    expect(find.textContaining('统一清空本机全部数据'), findsOneWidget);

    await tester.tap(find.byKey(const Key('storage-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('storage-confirm')));
    await _settleWithCompute(tester);
    expect(localStore.cleanupCalls, 1);
    expect(reloads, isNotEmpty);

    // 切换到云端：未登录时展示引导登录按钮，点击进入登录页。
    await tester.tap(find.byKey(const Key('storage-location-cloud')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('storage-go-login')), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage-go-login')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudAccountPage), findsOneWidget);

    // 在登录页完成登录后返回数据管理页：展示未授权引导按钮，一键开启本机同步授权后自动拉取云端。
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
    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('storage-enable-sync')), findsOneWidget);
    await tester.tap(find.byKey(const Key('storage-enable-sync')));
    await _settleWithCompute(tester);
    expect(account.syncEnabledForCurrentDevice, isTrue);
    expect(find.text('云端暂无可清理的数据'), findsOneWidget);

    // 切换到双端模式不报错。
    await tester.tap(find.byKey(const Key('storage-location-both')));
    await _settleWithCompute(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DataManagementPage 在窄屏、宽屏与 2 倍字号下均不溢出', (tester) async {
    for (final width in [360.0, 840.0, 1200.0]) {
      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = Size(width, 960);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final management = DataManagementService(
          local: _FakeStorageLocal(),
          catalog: syncAggregateCatalog,
          applyGuard: <T>(Future<T> Function() run) => run(),
          onReload: (_) {},
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 960),
                textScaler: TextScaler.linear(scale),
              ),
              child: DataManagementPage(service: management),
            ),
          ),
        );
        await _settleWithCompute(tester);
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

class _FakeStorageLocal implements StorageLocal {
  int cleanupCalls = 0;
  bool _cleared = false;

  @override
  String get cleanupDeviceId => 'dev-1';

  @override
  Future<CapturedLocalSnapshot> captureLocalSnapshot() async {
    final tables = <String, List<Map<String, Object?>>>{
      for (final table in syncAggregateCatalog.tables.keys) table: [],
    };
    if (!_cleared) {
      tables['missions'] = [
        {'id': 'm-1', 'title': '测试任务'},
      ];
      tables['assistant_sessions'] = [
        {'id': 's-1', 'title': '测试会话'},
      ];
    }
    return CapturedLocalSnapshot(
      snapshot: SyncSnapshot(
        schemaVersion: 21,
        schemaFingerprint: 'fp',
        deviceId: 'dev-1',
        createdAt: DateTime.utc(2026, 12, 28),
        tables: tables,
        attachments: const [],
      ),
      fingerprint: 'local-fp',
    );
  }

  @override
  Future<LocalDiskUsage> localDiskUsage() async => _cleared
      ? (total: 0, historyBytes: 0, historyCount: 0)
      : (total: 4096, historyBytes: 1024, historyCount: 2);

  @override
  Future<void> validateCleanup(SyncSnapshot snapshot) async {}

  @override
  Future<void> applyCleanup(
    SyncSnapshot snapshot,
    String fingerprint,
    Set<DataCategory> selected,
  ) async {
    cleanupCalls++;
    _cleared = true;
  }
}

class _MemorySessionStore implements CloudSessionStore {
  CloudAuthSession? _session;

  @override
  Future<void> clearSession() async => _session = null;

  @override
  Future<CloudDeviceIdentity> readOrCreateDeviceIdentity() async =>
      const CloudDeviceIdentity(
        deviceId: 'dev-1',
        deviceName: '测试设备',
        platform: 'android',
      );

  @override
  Future<CloudAuthSession?> readSession() async => _session;

  @override
  Future<void> saveSession(CloudAuthSession session) async =>
      _session = session;
}

class _FakeAuthRemote implements CloudAuthRemote {
  bool _syncEnabled = false;
  final _now = DateTime.utc(2026, 12, 28, 10);

  CloudUserProfile get _user => CloudUserProfile(
    id: 'user-1',
    email: 'alice@example.com',
    nickname: 'Alice',
    role: 'USER',
    status: 'ACTIVE',
    createdAt: _now,
  );

  CloudDevice get _device => CloudDevice(
    id: 'row-1',
    deviceId: 'dev-1',
    deviceName: '测试设备',
    platform: 'android',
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
    accessToken: 'jwt',
    refreshToken: 'ref',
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

class _EmptyRemote implements SnapshotSyncRemote {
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

class _IdleSyncStore implements SnapshotSyncStore, SyncPreferencesStore {
  SyncPreferences _preferences = const SyncPreferences(automatic: false);

  @override
  Future<SyncPreferences> readSyncPreferences() async => _preferences;

  @override
  Future<void> writeSyncPreferences(SyncPreferences value) async {
    _preferences = value;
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
  Future<void> unbind() async {}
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
      'd';
  @override
  Future<String> localFingerprint() async => 'fp';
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
