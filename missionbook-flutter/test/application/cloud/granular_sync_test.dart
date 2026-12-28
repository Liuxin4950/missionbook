import 'dart:io';
import 'dart:typed_data';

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

class _FakeDomainServer implements SnapshotSyncRemote {
  _FakeDomainServer(this.now);
  final DateTime now;
  final Map<
    SyncScopeCategory,
    List<({RemoteDomainHead head, Uint8List bytes, SyncSnapshot snapshot})>
  >
  chains = {};
  final Map<String, Uint8List> files = {};
  final List<SyncScopeCategory> downloadedDomains = [];
  final List<Set<SyncScopeCategory>> committedDomainSets = [];
  final Set<String> downloadedFileHashes = {};
  int conflicts409 = 0;

  int versionOf(SyncScopeCategory domain) =>
      chains[domain]?.isNotEmpty == true ? chains[domain]!.last.head.version : 0;

  SyncSnapshot? latestOf(SyncScopeCategory domain) =>
      chains[domain]?.isNotEmpty == true ? chains[domain]!.last.snapshot : null;

  RemoteSyncHead _headSummary() {
    final domains = <SyncScopeCategory, RemoteDomainHead>{};
    for (final entry in chains.entries) {
      if (entry.value.isEmpty) continue;
      final last = entry.value.last.head;
      final historyBytes = entry.value.fold<int>(
        0,
        (sum, item) => sum + item.bytes.length,
      );
      domains[entry.key] = RemoteDomainHead(
        domain: entry.key,
        version: last.version,
        sha256: last.sha256,
        size: last.size,
        schemaVersion: last.schemaVersion,
        schemaFingerprint: last.schemaFingerprint,
        deviceId: last.deviceId,
        createdAt: last.createdAt,
        historyCount: entry.value.length,
        historyBytes: historyBytes,
      );
    }
    return RemoteSyncHead(
      domains: domains,
      fileBytes: files.values.fold<int>(0, (sum, b) => sum + b.length),
    );
  }

  @override
  Future<RemoteSyncHead> headDomains(String accessToken) async => _headSummary();

  @override
  Future<Uint8List> downloadDomainSnapshot(
    String accessToken,
    SyncScopeCategory domain,
    int version,
  ) async {
    downloadedDomains.add(domain);
    return chains[domain]!
        .firstWhere((item) => item.head.version == version)
        .bytes;
  }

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
  }) async {
    for (final entry in domains.entries) {
      if (versionOf(entry.key) != entry.value.baseVersion) {
        conflicts409++;
        return null;
      }
    }
    for (final payload in domains.values) {
      for (final attachment in payload.snapshot.attachments) {
        if (!files.containsKey(attachment.sha256)) {
          throw const CloudApiException(
            '附件缺失',
            statusCode: 400,
            code: 'BAD_REQUEST',
          );
        }
      }
    }
    committedDomainSets.add(domains.keys.toSet());
    for (final entry in domains.entries) {
      final list = chains.putIfAbsent(entry.key, () => []);
      final next = versionOf(entry.key) + 1;
      final head = RemoteDomainHead(
        domain: entry.key,
        version: next,
        sha256: entry.value.sha256,
        size: entry.value.bytes.length,
        schemaVersion: schemaVersion,
        schemaFingerprint: schemaFingerprint,
        deviceId: deviceId,
        createdAt: now,
      );
      list.add((
        head: head,
        bytes: Uint8List.fromList(entry.value.bytes),
        snapshot: entry.value.snapshot,
      ));
    }
    final summary = _headSummary();
    return DomainCommitResult(
      committed: {
        for (final domain in domains.keys) domain: summary.domains[domain]!,
      },
      head: summary,
    );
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
    _FakeDomainServer server,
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

  test('SyncScope 自动维护目标外键依赖并支持序列化与反序列化', () {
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

  test('分域基线文件编解码校验域标识并拒绝不匹配载荷', () {
    final snapshot = SyncSnapshot(
      domain: SyncScopeCategory.tasks.name,
      schemaVersion: 21,
      schemaFingerprint: 'fp',
      deviceId: 'dev-1',
      createdAt: now,
      tables: const {},
      attachments: const [],
    );
    final encoded = encodeDomainBaselineFile(
      StoredDomainBaseline(
        domain: SyncScopeCategory.tasks,
        version: 3,
        snapshot: snapshot,
      ),
    );
    final decoded = decodeDomainBaselineFile(encoded);
    expect(decoded.domain, SyncScopeCategory.tasks);
    expect(decoded.version, 3);
    expect(decoded.snapshot.domain, 'tasks');

    expect(
      () => encodeDomainBaselineFile(
        StoredDomainBaseline(
          domain: SyncScopeCategory.sessions,
          version: 1,
          snapshot: snapshot,
        ),
      ),
      returnsNormally,
    );
    final mismatched = encodeDomainBaselineFile(
      StoredDomainBaseline(
        domain: SyncScopeCategory.sessions,
        version: 1,
        snapshot: snapshot,
      ),
    );
    expect(
      () => decodeDomainBaselineFile(mismatched),
      throwsA(isA<FormatException>()),
    );
  });

  test('真分域隔离：仅同步任务与目标时零下载/零上传 AI 会话，也绝不破坏云端会话', () async {
    final server = _FakeDomainServer(now);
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
    expect(server.committedDomainSets.last, {
      SyncScopeCategory.tasks,
      SyncScopeCategory.sessions,
    });
    server.downloadedDomains.clear();
    server.committedDomainSets.clear();

    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.tasksAndGoals),
    );
    await deviceB.createSession('sess-local-b', '仅本机会话', now: now);
    await deviceB.createMission('本机任务B', now: now);
    final run = await deviceB.service.syncNow(manual: true);
    expect(run.applied, isTrue);
    expect(run.uploaded, isTrue);

    // 核心验证：B 从未下载 sessions 分域快照，也从未下载会话附件，提交也仅含 tasks！
    expect(server.downloadedDomains, [SyncScopeCategory.tasks]);
    expect(server.committedDomainSets, [
      {SyncScopeCategory.tasks},
    ]);
    expect(
      server.downloadedFileHashes.contains(sha256Hex(sessionAttachment)),
      isFalse,
    );

    expect(await deviceB.missionTitles(), ['云端任务A', '本机任务B']);
    expect(await deviceB.sessionIds(), ['sess-local-b']);

    // 云端 sessions 域版本未被推进且数据完整保留。
    expect(server.versionOf(SyncScopeCategory.sessions), 1);
    expect(
      server
          .latestOf(SyncScopeCategory.sessions)!
          .tables['assistant_sessions']!
          .map((r) => r['id']),
      ['sess-cloud'],
    );

    // 本机新增未勾选类别的会话不触发改动检测。
    final baselines = await deviceB.store.readDomainBaselines();
    expect(baselines.containsKey(SyncScopeCategory.sessions), isFalse);
    expect(
      await deviceB.store.hasLocalDomainChanges(
        baselines,
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
    await deviceB.createSession('sess-local-b-2', '再次本地聊天', now: now);
    expect(
      await deviceB.store.hasLocalDomainChanges(
        baselines,
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
  });

  test('正交域真正零冲突：电脑持续提交 AI 会话，手机同时提交任务零 409 且无需重拉', () async {
    final server = _FakeDomainServer(now);
    final desktop = await _Device.open(server, 'desktop', now);
    final phone = await _Device.open(server, 'phone', now);
    addTearDown(() async {
      await desktop.close();
      await phone.close();
    });

    await desktop.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.sessionsOnly),
    );
    await phone.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.tasksAndGoals),
    );

    await phone.createMission('手机任务1', now: now);
    await phone.service.syncNow(manual: true);

    // 电脑连续提交 3 次 AI 会话，把 sessions 推进到 v3。
    await desktop.createSession('s1', '会话1', now: now);
    await desktop.service.syncNow(manual: true);
    await desktop.createSession('s2', '会话2', now: now);
    await desktop.service.syncNow(manual: true);
    await desktop.createSession('s3', '会话3', now: now);
    await desktop.service.syncNow(manual: true);
    expect(server.versionOf(SyncScopeCategory.sessions), 3);

    // 手机基于本地 tasks v1 直接修改任务提交：零 409、零下载！
    server.downloadedDomains.clear();
    await phone.createMission('手机任务2', now: now);
    final run = await phone.service.syncNow(manual: true);
    expect(run.uploaded, isTrue);
    expect(server.conflicts409, 0);
    expect(server.downloadedDomains, isEmpty);
    expect(server.versionOf(SyncScopeCategory.tasks), 2);
    expect(server.versionOf(SyncScopeCategory.sessions), 3);
  });

  test('关闭某类别同步后清除本地基线，重新开启时走无基线安全并集合并不误删云端数据', () async {
    final server = _FakeDomainServer(now);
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
    expect(
      (await deviceB.store.readDomainBaselines())
          .containsKey(SyncScopeCategory.sessions),
      isTrue,
    );

    // B 关闭 AI 会话同步 → 本机立刻清除 sessions 基线文件。
    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.tasksAndGoals),
    );
    expect(
      (await deviceB.store.readDomainBaselines())
          .containsKey(SyncScopeCategory.sessions),
      isFalse,
    );
    final sessionStoreB = DriftSessionStore(deviceB.database, clock: () => now);
    await sessionStoreB.delete('sess-1');
    await deviceB.createSession('sess-2', '离线新对话', now: now);

    // B 重新开启 AI 会话同步：sess-1 安全恢复，sess-2 上传到云端。
    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.all),
    );
    await deviceB.service.syncNow(manual: true);

    expect(await deviceB.sessionIds(), ['sess-1', 'sess-2']);
    final cloudSessionIds =
        server
            .latestOf(SyncScopeCategory.sessions)!
            .tables['assistant_sessions']!
            .map((row) => row['id'])
            .toList()
          ..sort();
    expect(cloudSessionIds, ['sess-1', 'sess-2']);
  });

  test('跨依赖域原子提交：同时删除目标与关联任务在单次 commit 中原子生效；仅删目标被本地任务阻断为冲突', () async {
    final server = _FakeDomainServer(now);
    final deviceA = await _Device.open(server, 'device-a', now);
    final deviceB = await _Device.open(server, 'device-b', now);
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
    });

    final goalId = await deviceA.createGoal('年度大目标', now: now);
    final missionId = await deviceA.createMission(
      '关联任务',
      now: now,
      goalId: goalId,
    );
    await deviceA.service.syncNow(manual: true);
    expect(server.committedDomainSets.last, {
      SyncScopeCategory.goals,
      SyncScopeCategory.tasks,
    });

    await deviceB.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.all),
    );
    await deviceB.service.syncNow(manual: true);

    // A 在同一轮中删除关联任务与目标：单次原子提交同时更新 goals 与 tasks。
    await deviceA.database.customStatement(
      'DELETE FROM mission_schedule_revisions WHERE mission_id = ?',
      [missionId],
    );
    await deviceA.database.customStatement(
      'DELETE FROM execution_plans WHERE mission_id = ?',
      [missionId],
    );
    await deviceA.database.customStatement(
      'DELETE FROM missions WHERE id = ?',
      [missionId],
    );
    await deviceA.database.customStatement(
      'DELETE FROM goals WHERE id = ?',
      [goalId],
    );
    server.committedDomainSets.clear();
    await deviceA.service.syncNow(manual: true);
    expect(server.committedDomainSets, [
      {SyncScopeCategory.goals, SyncScopeCategory.tasks},
    ]);

    // B 离线保留着关联任务但只勾选了 goals：拉取空 goals 会被本机 SQLite 外键校验拦截为冲突，绝不破坏本地库。
    await deviceB.service.updatePreferences(
      SyncPreferences(
        automatic: false,
        scope: SyncScope(const {SyncScopeCategory.goals}),
      ),
    );
    final conflicted = await deviceB.service.syncNow(manual: true);
    expect(conflicted.hasConflicts, isTrue);
    expect(
      await deviceB.database.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );
  });

  test('空业务范围（SyncScope.none）安全空转，且存储清理保留用户范围选择', () async {
    final server = _FakeDomainServer(now);
    final device = await _Device.open(server, 'device-a', now);
    addTearDown(device.close);

    await device.service.updatePreferences(
      const SyncPreferences(automatic: true, scope: SyncScope.none),
    );
    final run = await device.service.syncNow(manual: true);
    expect(run.changed, isFalse);
    expect(run.uploaded, isFalse);
    expect(server.chains, isEmpty);

    await device.service.updatePreferences(
      const SyncPreferences(automatic: false, scope: SyncScope.sessionsOnly),
    );
    await device.service.runStorageCleanup(() async {});
    expect(device.service.preferences.automatic, isFalse);
    expect(device.service.preferences.scope, SyncScope.sessionsOnly);
  });
}
