import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/presentation/me/sync_center_page.dart';

class _IdleRemote implements SnapshotSyncRemote {
  _IdleRemote({RemoteSyncHead? head}) : _head = head ?? RemoteSyncHead.empty;

  final RemoteSyncHead _head;

  @override
  Future<RemoteSyncHead> headDomains(String accessToken) async => _head;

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

class _MemorySyncStore implements SnapshotSyncStore, SyncPreferencesStore {
  SyncPreferences preferences = const SyncPreferences(automatic: false);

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
      'digest';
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

void main() {
  testWidgets('同步中心支持预设范围切换、单类别联动开关并展示各域云端版本', (tester) async {
    final store = _MemorySyncStore();
    final remoteHead = RemoteSyncHead(
      domains: {
        SyncScopeCategory.tasks: RemoteDomainHead(
          domain: SyncScopeCategory.tasks,
          version: 4,
          sha256: 'a' * 64,
          size: 2048,
          schemaVersion: 21,
          schemaFingerprint: 'fp',
          deviceId: 'dev-1',
          createdAt: DateTime.utc(2026, 12, 28),
        ),
      },
    );
    final service = SnapshotSyncService(
      remote: _IdleRemote(head: remoteHead),
      store: store,
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => 'account-1',
      runAuthorized: <T>(action) => action('token'),
    );
    addTearDown(() => unawaited(service.close()));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SyncCenterPage(service: service),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> scrollToAndTap(Key key) async {
      final list = find.byType(ListView);
      final target = find.byKey(key);
      if (target.evaluate().isEmpty) {
        await tester.dragUntilVisible(target, list, const Offset(0, -240));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.dragUntilVisible(
      find.byKey(const Key('sync-center-scope-summary')),
      find.byType(ListView),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前同步：全部业务数据'), findsOneWidget);

    await tester.dragUntilVisible(
      find.byKey(const Key('sync-scope-switch-tasks')),
      find.byType(ListView),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('云端 v4'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, 320));
    await tester.pumpAndSettle();

    await scrollToAndTap(const Key('sync-scope-preset-tasks'));
    expect(service.preferences.scope, SyncScope.tasksAndGoals);
    expect(find.text('当前同步：目标 · 任务'), findsOneWidget);

    await scrollToAndTap(const Key('sync-scope-preset-sessions'));
    expect(service.preferences.scope, SyncScope.sessionsOnly);
    expect(find.text('当前同步：AI 会话'), findsOneWidget);

    // 勾选「任务与执行」会自动勾选「目标与大纲」。
    await scrollToAndTap(const Key('sync-scope-switch-tasks'));
    expect(
      service.preferences.scope.contains(SyncScopeCategory.goals),
      isTrue,
    );
    expect(
      service.preferences.scope.contains(SyncScopeCategory.tasks),
      isTrue,
    );
    expect(
      service.preferences.scope.contains(SyncScopeCategory.sessions),
      isTrue,
    );

    // 回到范围预设区，切换到「暂不同步业务」后立即同步按钮禁用。
    await tester.drag(find.byType(ListView), const Offset(0, 320));
    await tester.pumpAndSettle();
    await scrollToAndTap(const Key('sync-scope-preset-none'));
    expect(service.preferences.scope, SyncScope.none);
    expect(find.text('当前同步：已暂停业务数据同步'), findsOneWidget);
  });
}
