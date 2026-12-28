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
  @override
  Future<RemoteSnapshotHead?> headSnapshot(String accessToken) async => null;

  @override
  Future<Uint8List> downloadSnapshot(String accessToken, int version) =>
      throw UnimplementedError();

  @override
  Future<RemoteSnapshotHead?> uploadSnapshot(
    String accessToken, {
    required int baseVersion,
    required String uploadId,
    required String deviceId,
    required Uint8List bytes,
    required SyncSnapshot snapshot,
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
  Future<StoredBaseline?> readBaseline() async => null;
  @override
  Future<void> saveBaseline(StoredBaseline baseline) async {}
  @override
  Future<void> clearBaseline() async {}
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
  Future<bool> hasLocalChanges(
    SyncSnapshot baseline, {
    SyncScope scope = SyncScope.all,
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
    List<SnapshotAttachment>? remoteAttachments,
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
  Future<PendingUpload?> readPendingUpload() async => null;
  @override
  Future<void> savePendingUpload(PendingUpload? upload) async {}
}

void main() {
  testWidgets('同步中心支持预设范围切换与单类别联动开关', (tester) async {
    final store = _MemorySyncStore();
    final service = SnapshotSyncService(
      remote: _IdleRemote(),
      store: store,
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => 'account-1',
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
