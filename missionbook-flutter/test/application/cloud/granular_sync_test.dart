import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/cloud/drift_snapshot_sync_store.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_base.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_io.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

import '../../support/service_fixtures.dart';

Future<T> _authorized<T>(Future<T> Function(String token) action) =>
    action('token');

class _MemoryAttachmentStore implements AttachmentStore {
  final Map<String, Uint8List> values = {};

  @override
  Future<void> writeNew(String storageKey, Uint8List bytes) async {
    values[storageKey] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> read(String storageKey) async {
    final value = values[storageKey];
    if (value == null) throw StateError('missing attachment: $storageKey');
    return value;
  }

  @override
  Future<void> delete(String storageKey) async => values.remove(storageKey);

  @override
  Future<Set<String>> listKeys() async => values.keys.toSet();
}

class _FakeServer implements SnapshotSyncRemote {
  _FakeServer(this.now);
  final DateTime now;
  final List<({RemoteSnapshotHead head, Uint8List bytes, SyncSnapshot snapshot})>
  snapshots = [];
  final Map<String, Uint8List> files = {};
  final Set<String> downloadedFileHashes = {};

  int get version => snapshots.isEmpty ? 0 : snapshots.last.head.version;
  SyncSnapshot get latestSnapshot => snapshots.last.snapshot;

  @override
  Future<RemoteSnapshotHead?> headSnapshot(String accessToken) async =>
      snapshots.isEmpty ? null : snapshots.last.head;

  @override
  Future<Uint8List> downloadSnapshot(String accessToken, int version) async =>
      snapshots.firstWhere((item) => item.head.version == version).bytes;

  @override
  Future<RemoteSnapshotHead?> uploadSnapshot(
    String accessToken, {
    required int baseVersion,
    required String uploadId,
    required String deviceId,
    required Uint8List bytes,
    required SyncSnapshot snapshot,
  }) async {
    if (baseVersion != version) return null;
    for (final attachment in snapshot.attachments) {
      if (!files.containsKey(attachment.sha256)) {
        throw const CloudApiException(
          '附件缺失',
          statusCode: 400,
          code: 'BAD_REQUEST',
        );
      }
    }
    final next = version + 1;
    final head = RemoteSnapshotHead(
      version: next,
      sha256: sha256Hex(bytes),
      size: bytes.length,
      schemaVersion: snapshot.schemaVersion,
      schemaFingerprint: snapshot.schemaFingerprint,
      deviceId: deviceId,
      createdAt: now,
    );
    snapshots.add((
      head: head,
      bytes: Uint8List.fromList(bytes),
      snapshot: snapshot,
    ));
    return head;
  }

  @override
  Future<bool> hasFile(String accessToken, String sha256) async =>
      files.containsKey(sha256);

  @override
  Future<Uint8List> downloadFile(String accessToken, String sha256) async {
    downloadedFileHashes.add(sha256);
    return files[sha256]!;
  }

  @override
  Future<void> uploadFile(
    String accessToken,
    String sha256,
    Uint8List bytes,
  ) async {
    files[sha256] = Uint8List.fromList(bytes);
  }
}

class _Device {
  _Device._(
    this.database,
    this.attachments,
    this.tempDir,
    this.store,
    this.service,
  );

  final AppDatabase database;
  final _MemoryAttachmentStore attachments;
  final Directory tempDir;
  final DriftSnapshotSyncStore store;
  final SnapshotSyncService service;

  static Future<_Device> open(
    _FakeServer server,
    String deviceId,
    DateTime now,
  ) async {
    final tempDir = await Directory.systemTemp.createTemp('granular-sync-');
    final database = AppDatabase(executor: NativeDatabase.memory());
    final attachments = _MemoryAttachmentStore();
    final store = DriftSnapshotSyncStore(
      database: database,
      attachmentStore: attachments,
      fileStorage: IoSnapshotSyncFileStorage(
        directory: () async => tempDir,
        clock: () => now,
      ),
      deviceId: () => deviceId,
      clock: () => now,
    );
    final service = SnapshotSyncService(
      remote: server,
      store: store,
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => 'account-1',
      runAuthorized: _authorized,
      clock: () => now,
      quietDelay: const Duration(hours: 1),
      retryDelay: const Duration(hours: 1),
      pollInterval: const Duration(hours: 1),
    );
    return _Device._(database, attachments, tempDir, store, service);
  }

  Future<String> createMission(
    String title, {
    required DateTime now,
    String? goalId,
  }) async {
    final svc = MissionService(
      DriftMissionRepository(database, clock: () => now),
      clock: () => now,
    );
    final detail = await createMissionForTest(
      svc,
      title: title,
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      ownership: MissionOwnership(goalId: goalId),
    );
    return detail.mission.id;
  }

  Future<String> createGoal(String title, {required DateTime now}) async {
    final repo = DriftGoalRepository(database);
    final goal = Goal(
      id: 'goal-${title.hashCode.abs()}',
      title: title,
      status: GoalStatus.active,
      createdAt: now,
      updatedAt: now,
    );
    await repo.create(goal);
    return goal.id;
  }

  Future<void> createSession(
    String id,
    String title, {
    required DateTime now,
    String? attachmentKey,
    Uint8List? attachmentBytes,
  }) async {
    final sessionStore = DriftSessionStore(database, clock: () => now);
    final handle = await sessionStore.create(id);
    await handle.append('session_created', {'title': title});
    if (attachmentKey != null && attachmentBytes != null) {
      await attachments.writeNew(attachmentKey, attachmentBytes);
      await handle.append('user_message', {
        'text': '带附件消息',
        'attachment_storage_key': attachmentKey,
      });
    } else {
      await handle.append('user_message', {'text': '你好 $title'});
    }
    await handle.close();
  }

  Future<List<String>> missionTitles() async =>
      (await database.select(database.missions).get())
          .map((row) => row.title)
          .toList()
        ..sort();

  Future<List<String>> sessionIds() async =>
      (await database.select(database.assistantSessions).get())
          .map((row) => row.id)
          .toList()
        ..sort();

  Future<void> close() async {
    await service.close();
    await database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime.utc(2026, 12, 28, 12, 0);

  test('SyncScope 自动维护目标外键依赖并兼容序列化与反序列化', () {
    expect(SyncScope.all.isAll, isTrue);
    expect(SyncScope.none.isEmpty, isTrue);

    final withTasks = SyncScope.none.withCategory(SyncScopeCategory.tasks, true);
    expect(withTasks.contains(SyncScopeCategory.tasks), isTrue);
    expect(withTasks.contains(SyncScopeCategory.goals), isTrue);
    expect(withTasks.contains(SyncScopeCategory.sessions), isFalse);

    final sessionsAndTasks = withTasks.withCategory(
      SyncScopeCategory.sessions,
      true,
    );
    final withoutGoals = sessionsAndTasks.withCategory(
      SyncScopeCategory.goals,
      false,
    );
    expect(withoutGoals.contains(SyncScopeCategory.goals), isFalse);
    expect(withoutGoals.contains(SyncScopeCategory.tasks), isFalse);
    expect(withoutGoals.contains(SyncScopeCategory.sessions), isTrue);

    expect(SyncScope.fromJson(withoutGoals.toJson()), withoutGoals);
    expect(SyncScope.fromJson(const []), SyncScope.none);
    expect(SyncScope.fromJson(null), SyncScope.all);
    expect(SyncScope.fromJson(['unknown']), SyncScope.all);
  });

  test('基线编解码向后兼容旧版无 syncedScopes 文件并保留新范围元数据', () {
    final snapshot = SyncSnapshot(
      schemaVersion: 1,
      schemaFingerprint: 'fp',
      deviceId: 'dev-1',
      createdAt: now,
      tables: const {},
      attachments: const [],
    );
    final encoded = encodeBaselineFile(
      StoredBaseline(
        version: 3,
        snapshot: snapshot,
        syncedScopes: SyncScope.tasksAndGoals.categories,
      ),
    );
    final decoded = decodeBaselineFile(encoded);
    expect(decoded.version, 3);
    expect(decoded.syncedScopes, SyncScope.tasksAndGoals.categories);

    // 模拟旧版无 syncedScopes 字段的基线文件
    final legacyBytes = GZipEncoder().encodeBytes(
      utf8.encode(
        canonicalJson({
          'format': 'mission-book-sync-baseline',
          'formatVersion': 1,
          'version': 2,
          'snapshot': snapshot.toJson(),
        }),
      ),
    );
    final legacy = decodeBaselineFile(Uint8List.fromList(legacyBytes));
    expect(legacy.version, 2);
    expect(legacy.syncedScopes, SyncScope.all.categories);
  });

  test('仅同步任务与目标：不拉取/不下载云端 AI 会话，也不破坏云端其他设备的 AI 会话', () async {
    final server = _FakeServer(now);
    final deviceA = await _Device.open(server, 'device-a', now);
    final deviceB = await _Device.open(server, 'device-b', now);
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
    });

    final sessionAttachment = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
    await deviceA.createMission('云端任务A', now: now);
    await deviceA.createSession(
      'sess-cloud',
      '云端会话',
      now: now,
      attachmentKey: 'attachments/sess-cloud/note.png',
      attachmentBytes: sessionAttachment,
    );
    await deviceA.service.syncNow(manual: true);

    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.tasksAndGoals),
    );
    await deviceB.createSession('sess-local-b', '仅本机会话', now: now);
    await deviceB.createMission('本机任务B', now: now);
    final run = await deviceB.service.syncNow(manual: true);
    expect(run.applied, isTrue);
    expect(run.uploaded, isTrue);

    // B 拿到云端任务，保留自己的本机会话，不拉取云端会话也不下载会话附件。
    expect(await deviceB.missionTitles(), ['云端任务A', '本机任务B']);
    expect(await deviceB.sessionIds(), ['sess-local-b']);
    expect(
      server.downloadedFileHashes.contains(sha256Hex(sessionAttachment)),
      isFalse,
    );

    // 云端最新版本同时保留了新任务与 A 原有的云端会话及其附件！
    final cloudSessions =
        server.latestSnapshot.tables['assistant_sessions'] ?? const [];
    expect(cloudSessions.map((r) => r['id']), ['sess-cloud']);
    expect(
      server.latestSnapshot.attachments.map((a) => a.key),
      contains('attachments/sess-cloud/note.png'),
    );

    // 关闭 AI 会话同步时，本机新增会话不会触发静默改动检测。
    final baseline = (await deviceB.store.readBaseline())!;
    expect(
      await deviceB.store.hasLocalChanges(
        baseline.snapshot,
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
    await deviceB.createSession('sess-local-b-2', '再次本地聊天', now: now);
    expect(
      await deviceB.store.hasLocalChanges(
        baseline.snapshot,
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
  });

  test('仅同步 AI 会话：完全独立同步会话，互不干扰本机与云端任务', () async {
    final server = _FakeServer(now);
    final deviceA = await _Device.open(server, 'device-a', now);
    final deviceB = await _Device.open(server, 'device-b', now);
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
    });

    await deviceA.createMission('A的云端任务', now: now);
    await deviceA.createSession('sess-a', 'A的会话', now: now);
    await deviceA.service.syncNow(manual: true);

    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.sessionsOnly),
    );
    await deviceB.createMission('B的本地任务', now: now);
    await deviceB.createSession('sess-b', 'B的会话', now: now);
    await deviceB.service.syncNow(manual: true);

    expect(await deviceB.sessionIds(), ['sess-a', 'sess-b']);
    expect(await deviceB.missionTitles(), ['B的本地任务']);

    // 云端任务完整保留，未被 B 的本地任务覆盖或清空。
    final cloudMissions = server.latestSnapshot.tables['missions'] ?? const [];
    expect(cloudMissions.map((r) => r['title']), ['A的云端任务']);
  });

  test('关闭某类别同步后在本地删除，再重新开启时走安全并集合并不误删云端数据', () async {
    final server = _FakeServer(now);
    final deviceA = await _Device.open(server, 'device-a', now);
    final deviceB = await _Device.open(server, 'device-b', now);
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
    });

    await deviceA.createSession('sess-1', '重要对话', now: now);
    await deviceA.service.syncNow(manual: true);

    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.all),
    );
    await deviceB.service.syncNow(manual: true);
    expect(await deviceB.sessionIds(), ['sess-1']);

    // B 暂时关闭 AI 会话同步，本地清理旧会话并新建另一条会话。
    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.tasksAndGoals),
    );
    final sessionStoreB = DriftSessionStore(deviceB.database, clock: () => now);
    await sessionStoreB.delete('sess-1');
    await deviceB.createSession('sess-2', '离线新对话', now: now);

    // B 重新开启 AI 会话同步：sess-1 不应被误删，应安全恢复并把 sess-2 同步上去。
    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.all),
    );
    await deviceB.service.syncNow(manual: true);

    expect(await deviceB.sessionIds(), ['sess-1', 'sess-2']);
    final cloudSessionIds =
        (server.latestSnapshot.tables['assistant_sessions'] ?? const [])
            .map((row) => row['id'])
            .toList()
          ..sort();
    expect(cloudSessionIds, ['sess-1', 'sess-2']);
  });

  test('双侧外键校验：仅同步目标而不同步任务时，本地删除被云端任务引用的目标会触发冲突保护', () async {
    final server = _FakeServer(now);
    final deviceA = await _Device.open(server, 'device-a', now);
    final deviceB = await _Device.open(server, 'device-b', now);
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
    });

    final goalId = await deviceA.createGoal('年度大目标', now: now);
    await deviceA.createMission('关联任务', now: now, goalId: goalId);
    await deviceA.service.syncNow(manual: true);

    // B 只开「目标与大纲」，不开「任务与执行」。
    await deviceB.service.updatePreferences(
      SyncPreferences(
        automatic: false,
        scope: SyncScope(const {SyncScopeCategory.goals}),
      ),
    );
    await deviceB.service.syncNow(manual: true);
    expect(await deviceB.missionTitles(), isEmpty);

    // B 在本地直接删掉这个目标，再尝试同步。
    await deviceB.database.customStatement(
      'DELETE FROM goals WHERE id = ?',
      [goalId],
    );
    final result = await deviceB.service.syncNow(manual: true);
    expect(result.hasConflicts, isTrue);
    expect(result.uploaded, isFalse);

    // 云端目标仍然完好，外键没有被破坏。
    final cloudGoals = server.latestSnapshot.tables['goals'] ?? const [];
    expect(cloudGoals.map((row) => row['id']), [goalId]);
  });

  test('空业务范围（SyncScope.none）安全空转，且存储清理保留用户范围选择', () async {
    final server = _FakeServer(now);
    final device = await _Device.open(server, 'device-a', now);
    addTearDown(device.close);

    await device.service.updatePreferences(
      const SyncPreferences(automatic: true, scope: SyncScope.none),
    );
    final run = await device.service.syncNow(manual: true);
    expect(run.changed, isFalse);
    expect(run.uploaded, isFalse);
    expect(server.snapshots, isEmpty);

    await device.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.sessionsOnly),
    );
    await device.service.runStorageCleanup(() async {});
    expect(device.service.preferences.automatic, isFalse);
    expect(device.service.preferences.scope, SyncScope.sessionsOnly);
  });
}
