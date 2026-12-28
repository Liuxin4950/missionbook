import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/sync_catalog.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/cloud/drift_snapshot_sync_store.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_io.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/service_fixtures.dart';

class _MemoryAttachmentStore implements AttachmentStore {
  final Map<String, Uint8List> values = {};

  @override
  Future<void> writeNew(String storageKey, Uint8List bytes) async {
    if (values.containsKey(storageKey)) {
      throw StateError('图片编号已存在，不能覆盖原始材料');
    }
    values[storageKey] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> read(String storageKey) async {
    final value = values[storageKey];
    if (value == null) throw StateError('图片文件已缺失');
    return value;
  }

  @override
  Future<void> delete(String storageKey) async => values.remove(storageKey);

  @override
  Future<Set<String>> listKeys() async => values.keys.toSet();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late AppDatabase database;
  late _MemoryAttachmentStore attachments;
  late IoSnapshotSyncFileStorage fileStorage;
  late DriftSnapshotSyncStore store;
  final now = DateTime.utc(2026, 12, 21, 8);
  final imageBytes = Uint8List.fromList(utf8.encode('fake-image-content'));

  MissionService missions() => MissionService(
    DriftMissionRepository(database, clock: () => now),
    clock: () => now,
  );

  Future<String> missionTitle(String id) async =>
      (await (database.select(database.missions)
                ..where((table) => table.id.equals(id)))
              .getSingle())
          .title;

  Future<void> seedMission(
    MissionService service, {
    required String title,
    String? attachmentKey,
  }) async {
    final detail = await createMissionForTest(
      service,
      title: title,
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    if (attachmentKey != null) {
      await attachments.writeNew(attachmentKey, imageBytes);
      await database.customStatement(
        'INSERT INTO evidence_records (id,mission_id,submission_id,type,source,attachment_storage_key,attachment_file_name,submitted_at) VALUES (?,?,?,?,?,?,?,?)',
        [
          'ev-$attachmentKey',
          detail.mission.id,
          'batch',
          'IMAGE',
          'FILE_SYSTEM',
          attachmentKey,
          '证明.png',
          now.millisecondsSinceEpoch,
        ],
      );
    }
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snapshot-sync-');
    database = AppDatabase(executor: NativeDatabase.memory());
    attachments = _MemoryAttachmentStore();
    fileStorage = IoSnapshotSyncFileStorage(
      directory: () async => tempDir,
      clock: () => now,
    );
    store = DriftSnapshotSyncStore(
      database: database,
      attachmentStore: attachments,
      fileStorage: fileStorage,
      deviceId: () => 'device-test',
      clock: () => now,
    );
    await store.initialize();
  });

  tearDown(() async {
    await database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('采集只包含同步表与业务设置/会话文件夹，并输出稳定附件清单', () async {
    final service = missions();
    final detail = await createMissionForTest(
      service,
      title: '采集任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final key = 'attachments/${detail.mission.id}/proof.png';
    await attachments.writeNew(key, imageBytes);
    await database.customStatement(
      'INSERT INTO evidence_records (id,mission_id,submission_id,type,source,attachment_storage_key,attachment_file_name,submitted_at) VALUES (?,?,?,?,?,?,?,?)',
      [
        'ev',
        detail.mission.id,
        'batch',
        'IMAGE',
        'FILE_SYSTEM',
        key,
        '证明.png',
        now.millisecondsSinceEpoch,
      ],
    );
    final handle = await DriftSessionStore(database).create('session-1');
    await handle.append('session_created', {'id': 'session-1', 'title': '会话'});
    await handle.append('message_added', {
      'message': {'role': 'user', 'content': '你好'},
    });
    await handle.close();
    await database.customStatement(
      "INSERT INTO app_settings (key,value,updated_at) VALUES ('memory.extraction.enabled','1',1)",
    );
    await database.customStatement(
      "INSERT INTO app_settings (key,value,updated_at) VALUES ('${sessionFolderSettingPrefix}session-1','工作',2)",
    );
    await database.customStatement(
      "INSERT INTO app_settings (key,value,updated_at) VALUES ('assistant.recentBrief.session-1','{}',2)",
    );
    await database.customStatement(
      "INSERT INTO app_settings (key,value,updated_at) VALUES ('cloud.missionSync.v1.account','legacy',2)",
    );
    await database.customStatement(
      "INSERT INTO analysis_jobs (scope,target_id,source_version,status,attempts,available_at) VALUES ('mission','m',1,'pending',0,0)",
    );

    final captured = await store.captureLocalSnapshot();
    final snapshot = captured.snapshot;
    expect(snapshot.schemaVersion, database.schemaVersion);
    expect(snapshot.schemaFingerprint, isNotEmpty);
    expect(snapshot.deviceId, 'device-test');
    expect(snapshot.tables.keys.toSet(), syncAggregateCatalog.tables.keys.toSet());
    expect(snapshot.tables.containsKey('analysis_jobs'), isFalse);
    expect(snapshot.tables.containsKey('proactive_inbox'), isFalse);
    final settings = snapshot.tables['app_settings']!;
    expect(
      settings.map((row) => row['key']),
      containsAll(['memory.extraction.enabled', '${sessionFolderSettingPrefix}session-1']),
    );
    expect(
      settings.map((row) => row['key']),
      isNot(contains('assistant.recentBrief.session-1')),
    );
    expect(
      settings.map((row) => row['key']),
      isNot(contains('cloud.missionSync.v1.account')),
    );
    expect(snapshot.attachments.single.key, key);
    expect(snapshot.attachments.single.bytes, imageBytes.length);
    expect(snapshot.attachments.single.sha256, sha256Hex(imageBytes));
    expect(
      snapshot.tables['assistant_sessions']!.single['writer_token'],
      isNull,
    );

    // 分域基线文件往返。
    final fullDataset = SyncDataset.fromSnapshot(syncAggregateCatalog, snapshot);
    final tasksDataset = extractDomainDataset(
      syncAggregateCatalog,
      fullDataset,
      SyncScopeCategory.tasks,
    );
    final tasksDomainSnapshot = SyncSnapshot(
      domain: SyncScopeCategory.tasks.name,
      schemaVersion: snapshot.schemaVersion,
      schemaFingerprint: snapshot.schemaFingerprint,
      deviceId: snapshot.deviceId,
      createdAt: snapshot.createdAt,
      tables: tasksDataset.toRows(),
      attachments: snapshot.attachments,
    );
    final goalsDataset = extractDomainDataset(
      syncAggregateCatalog,
      fullDataset,
      SyncScopeCategory.goals,
    );
    final goalsDomainSnapshot = SyncSnapshot(
      domain: SyncScopeCategory.goals.name,
      schemaVersion: snapshot.schemaVersion,
      schemaFingerprint: snapshot.schemaFingerprint,
      deviceId: snapshot.deviceId,
      createdAt: snapshot.createdAt,
      tables: goalsDataset.toRows(),
      attachments: const [],
    );
    await store.saveDomainBaseline(
      StoredDomainBaseline(
        domain: SyncScopeCategory.goals,
        version: 4,
        snapshot: goalsDomainSnapshot,
      ),
    );
    await store.saveDomainBaseline(
      StoredDomainBaseline(
        domain: SyncScopeCategory.tasks,
        version: 7,
        snapshot: tasksDomainSnapshot,
      ),
    );
    final baselines = await store.readDomainBaselines();
    expect(baselines[SyncScopeCategory.goals]!.version, 4);
    expect(baselines[SyncScopeCategory.tasks]!.version, 7);
    expect(
      baselines[SyncScopeCategory.tasks]!.snapshot.toJson(),
      tasksDomainSnapshot.toJson(),
    );

    // 本机改动检测基于分域聚合摘要。
    expect(
      await store.hasLocalDomainChanges(
        baselines,
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
    await database.customStatement(
      'UPDATE missions SET title=? WHERE id=?',
      ['改过的标题', detail.mission.id],
    );
    expect(
      await store.hasLocalDomainChanges(
        baselines,
        scope: SyncScope.tasksAndGoals,
      ),
      isTrue,
    );

    // 同步前快照保留最近 5 份。
    for (var index = 0; index < 6; index++) {
      await store.savePreSyncSnapshot(snapshot.copyWith(createdAt: now.add(Duration(minutes: index))));
    }
    final preSync = await store.listPreSyncSnapshots();
    expect(preSync, hasLength(5));
    expect((await store.preservedAttachmentKeys()).contains(key), isTrue);
    final restored = await store.readPreSyncSnapshot(preSync.first.name);
    expect(restored.schemaVersion, snapshot.schemaVersion);
  });

  test('隔离校验失败只把不通过的聚合转为冲突', () async {
    final service = missions();
    await seedMission(service, title: '任务甲');
    final b = await createMissionForTest(
      service,
      title: '任务乙',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final local = (await store.captureLocalSnapshot()).snapshot;
    final baseDataset = SyncDataset.fromSnapshot(syncAggregateCatalog, local);
    SyncSnapshot mutate(void Function(Map<String, List<Map<String, Object?>>> tables) edit) {
      final rows = {
        for (final entry in local.tables.entries)
          entry.key: [for (final row in entry.value) Map<String, Object?>.of(row)],
      };
      edit(rows);
      return local.copyWith(tables: rows);
    }

    final aId = local.tables['missions']!
        .firstWhere((row) => row['title'] == '任务甲')['id'] as String;
    final remoteSnapshot = mutate((tables) {
      for (final row in tables['missions']!) {
        if (row['id'] == aId) {
          row['title'] = '任务甲远端改';
          row['updated_at'] = (row['updated_at'] as int) + 1;
        }
      }
      // 任务乙删除执行方案行 → 合并后聚合不成立。
      tables['execution_plans']!.removeWhere(
        (row) => row['mission_id'] == b.mission.id,
      );
    });
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      remoteSnapshot,
    );
    final merge = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: baseDataset,
      local: baseDataset,
      remote: remoteDataset,
    );
    expect(merge.hasConflicts, isFalse);
    final validated = await store.validateMerge(
      merge,
      attachments: local.attachments,
    );
    expect(validated.hasConflicts, isTrue);
    expect(
      validated.conflicts.single.aggregateId,
      contains(b.mission.id),
    );
    final missionARow = validated.merged.tables['missions']!
        .values
        .firstWhere((row) => row['id'] == aId);
    expect(missionARow['title'], '任务甲远端改');
  });

  test('单事务应用只写变化行且不产生新的 analysis_jobs，可还原同步前快照', () async {
    final service = missions();
    final detail = await createMissionForTest(
      service,
      title: '原任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final key = 'attachments/${detail.mission.id}/proof.png';
    await attachments.writeNew(key, imageBytes);
    await database.customStatement(
      'INSERT INTO evidence_records (id,mission_id,submission_id,type,source,attachment_storage_key,attachment_file_name,submitted_at) VALUES (?,?,?,?,?,?,?,?)',
      [
        'ev',
        detail.mission.id,
        'batch',
        'IMAGE',
        'FILE_SYSTEM',
        key,
        '证明.png',
        now.millisecondsSinceEpoch,
      ],
    );
    await database.customStatement(
      "INSERT INTO analysis_jobs (scope,target_id,source_version,status,attempts,available_at) VALUES ('mission','sentinel',1,'pending',0,0)",
    );
    final beforeJobs = await database
        .customSelect('SELECT scope,target_id,source_version,status FROM analysis_jobs ORDER BY scope,target_id')
        .get();
    final beforeTriggers = await database
        .customSelect("SELECT type,name,sql FROM sqlite_master WHERE type='trigger' ORDER BY name")
        .get();

    final localCaptured = await store.captureLocalSnapshot();
    final localSnapshot = localCaptured.snapshot;
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localSnapshot,
    );
    final remoteRows = {
      for (final entry in localSnapshot.tables.entries)
        entry.key: [for (final row in entry.value) Map<String, Object?>.of(row)],
    };
    final missionRow = remoteRows['missions']!.single;
    missionRow['title'] = '远端标题';
    missionRow['updated_at'] = (missionRow['updated_at'] as int) + 1;
    final remoteSnapshot = localSnapshot.copyWith(tables: remoteRows);
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      remoteSnapshot,
    );
    final merged = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    final validated = await store.validateMerge(
      merged,
      attachments: localSnapshot.attachments,
    );
    expect(validated.hasConflicts, isFalse);

    final applied = await store.applyMerged(
      validated,
      expectedLocalFingerprint: localCaptured.fingerprint,
      preSyncSnapshot: localSnapshot,
    );
    expect(applied.changedRows, greaterThan(0));
    expect(await missionTitle(detail.mission.id), '远端标题');
    // 触发器已恢复，且应用过程没有因远端写入产生新的 analysis_jobs。
    final afterJobs = await database
        .customSelect('SELECT scope,target_id,source_version,status FROM analysis_jobs ORDER BY scope,target_id')
        .get();
    expect(
      afterJobs.map((row) => row.data).toList(),
      beforeJobs.map((row) => row.data).toList(),
    );
    final afterTriggers = await database
        .customSelect("SELECT type,name,sql FROM sqlite_master WHERE type='trigger' ORDER BY name")
        .get();
    expect(
      afterTriggers.map((row) => row.data).toList(),
      beforeTriggers.map((row) => row.data).toList(),
    );
    expect(await store.listPreSyncSnapshots(), hasLength(1));

    // 还原同步前快照：恢复任务标题并清空基线。
    final tasksBaselineSnap = SyncSnapshot(
      domain: SyncScopeCategory.tasks.name,
      schemaVersion: localSnapshot.schemaVersion,
      schemaFingerprint: localSnapshot.schemaFingerprint,
      deviceId: localSnapshot.deviceId,
      createdAt: localSnapshot.createdAt,
      tables: extractDomainDataset(
        syncAggregateCatalog,
        localDataset,
        SyncScopeCategory.tasks,
      ).toRows(),
      attachments: localSnapshot.attachments,
    );
    await store.saveDomainBaseline(
      StoredDomainBaseline(
        domain: SyncScopeCategory.tasks,
        version: 2,
        snapshot: tasksBaselineSnap,
      ),
    );
    await store.restorePreSyncSnapshot(localSnapshot);
    expect(await missionTitle(detail.mission.id), '原任务');
    expect(await store.readDomainBaselines(), isEmpty);
    expect(await store.readPendingConflictCount(), 0);
  });

  test('应用前指纹变化拒绝写入；附件按稳定键校验后写入', () async {
    final service = missions();
    final detail = await createMissionForTest(
      service,
      title: '原任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final localCaptured = await store.captureLocalSnapshot();
    final localSnapshot = localCaptured.snapshot;
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localSnapshot,
    );
    final remoteRows = {
      for (final entry in localSnapshot.tables.entries)
        entry.key: [for (final row in entry.value) Map<String, Object?>.of(row)],
    };
    remoteRows['missions']!.single['title'] = '远端标题';
    remoteRows['missions']!.single['updated_at'] =
        (remoteRows['missions']!.single['updated_at'] as int) + 1;
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localSnapshot.copyWith(tables: remoteRows),
    );
    final merged = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    await database.customStatement('UPDATE missions SET title=? WHERE id=?', [
      '期间被本机修改',
      detail.mission.id,
    ]);
    await expectLater(
      store.applyMerged(
        merged,
        expectedLocalFingerprint: localCaptured.fingerprint,
        preSyncSnapshot: localSnapshot,
      ),
      throwsA(isA<SnapshotSyncLocalChangedException>()),
    );
    expect(await missionTitle(detail.mission.id), '期间被本机修改');

    final key = 'attachments/${detail.mission.id}/new.png';
    final attachment = SnapshotAttachment(
      key: key,
      bytes: imageBytes.length,
      sha256: sha256Hex(imageBytes),
    );
    await expectLater(
      store.writeAttachment(
        attachment,
        Uint8List.fromList(utf8.encode('篡改内容')),
      ),
      throwsA(isA<FormatException>()),
    );
    await store.writeAttachment(attachment, imageBytes);
    expect(await store.hasAttachment(key), isTrue);
    expect(await store.readAttachment(key), imageBytes);
    await expectLater(
      store.writeAttachment(
        SnapshotAttachment(
          key: key,
          bytes: imageBytes.length,
          sha256: sha256Hex(imageBytes),
        ),
        Uint8List.fromList(utf8.encode('other-content')),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('同步自身元数据写入不影响本机指纹', () async {
    final service = missions();
    await createMissionForTest(
      service,
      title: '指纹任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final captured = await store.captureLocalSnapshot();
    await store.writePendingConflictCount(3);
    await store.savePendingCommit(
      PendingDomainCommit(
        commitId: 'commit-1',
        domainBaseVersions: const {SyncScopeCategory.tasks: 1},
        domainDigests: {SyncScopeCategory.tasks: 'a' * 64},
        createdAtMillis: 123,
      ),
    );
    await store.writeLastSuccessAt(now.add(const Duration(minutes: 5)));
    expect(await store.localFingerprint(), captured.fingerprint);
    final tasksDataset = extractDomainDataset(
      syncAggregateCatalog,
      SyncDataset.fromSnapshot(syncAggregateCatalog, captured.snapshot),
      SyncScopeCategory.tasks,
    );
    final tasksBaseline = StoredDomainBaseline(
      domain: SyncScopeCategory.tasks,
      version: 1,
      snapshot: SyncSnapshot(
        domain: SyncScopeCategory.tasks.name,
        schemaVersion: captured.snapshot.schemaVersion,
        schemaFingerprint: captured.snapshot.schemaFingerprint,
        deviceId: captured.snapshot.deviceId,
        createdAt: captured.snapshot.createdAt,
        tables: tasksDataset.toRows(),
        attachments: captured.snapshot.attachments,
      ),
    );
    expect(
      await store.hasLocalDomainChanges(
        {SyncScopeCategory.tasks: tasksBaseline},
        scope: SyncScope.tasksAndGoals,
      ),
      isFalse,
    );
  });

  test('隔离校验拒绝记录归属与节点目标不一致的字段选择', () async {
    await database.customStatement(
      "INSERT INTO goals (id,title,description,why,desire_level,status,created_at,updated_at) VALUES ('g1','目标一',NULL,NULL,NULL,'ACTIVE',1,1)",
    );
    await database.customStatement(
      "INSERT INTO goals (id,title,description,why,desire_level,status,created_at,updated_at) VALUES ('g2','目标二',NULL,NULL,NULL,'ACTIVE',1,1)",
    );
    await database.customStatement(
      "INSERT INTO goal_nodes (id,goal_id,parent_node_id,title,description,order_index,archived_at,created_at,updated_at) VALUES ('n1','g1',NULL,'节点',NULL,0,NULL,1,1)",
    );
    await database.customStatement(
      "INSERT INTO records (id,type,source,content,attachment_storage_key,attachment_file_name,attachment_mime_type,captured_at,occurred_at,created_at,goal_id,goal_node_id) VALUES ('r1','TEXT','USER','内容',NULL,NULL,NULL,NULL,1,1,'g1','n1')",
    );
    final localCaptured = await store.captureLocalSnapshot();
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot,
    );
    final remoteRows = _copySnapshotRows(localCaptured.snapshot.tables);
    remoteRows['records']!.single['goal_id'] = 'g2';
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot.copyWith(tables: remoteRows),
    );
    final merge = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    expect(merge.hasConflicts, isFalse);
    final validated = await store.validateMerge(
      merge,
      attachments: localCaptured.snapshot.attachments,
    );
    expect(validated.hasConflicts, isTrue);
    expect(validated.conflicts.single.aggregateId, contains('"r1"'));
  });

  test('跨聚合外键依赖回退不会把合法联动删除误判为冲突', () async {
    final service = missions();
    final m = await createMissionForTest(
      service,
      title: '联动任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final n = await createMissionForTest(
      service,
      title: '损坏任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await database.customStatement(
      "INSERT INTO goals (id,title,description,why,desire_level,status,created_at,updated_at) VALUES ('g-del','待删目标',NULL,NULL,NULL,'ACTIVE',1,1)",
    );
    await database.customStatement(
      "UPDATE missions SET goal_id='g-del', updated_at=updated_at+1 WHERE id=?",
      [m.mission.id],
    );
    final localCaptured = await store.captureLocalSnapshot();
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot,
    );
    final remoteRows = _copySnapshotRows(localCaptured.snapshot.tables);
    remoteRows['goals']!.removeWhere((row) => row['id'] == 'g-del');
    for (final table in [
      'execution_plans',
      'mission_schedule_revisions',
      'execution_events',
      'failure_records',
      'evidence_records',
      'user_execution_reports',
    ]) {
      remoteRows[table]!.removeWhere(
        (row) => row['mission_id'] == m.mission.id,
      );
    }
    remoteRows['missions']!.removeWhere((row) => row['id'] == m.mission.id);
    remoteRows['execution_plans']!.removeWhere(
      (row) => row['mission_id'] == n.mission.id,
    );
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot.copyWith(tables: remoteRows),
    );
    final merge = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    expect(merge.hasConflicts, isFalse);
    final validated = await store.validateMerge(
      merge,
      attachments: localCaptured.snapshot.attachments,
    );
    expect(validated.conflicts, hasLength(1));
    expect(validated.conflicts.single.aggregateId, contains(n.mission.id));
    expect(validated.conflicts.single.wholeRequired, isTrue);
    expect(
      validated.merged.tables['goals']!.containsKey(jsonEncode(['g-del'])),
      isFalse,
    );
    expect(
      validated.merged.tables['missions']!.containsKey(
        jsonEncode([m.mission.id]),
      ),
      isFalse,
    );
    expect(
      validated.merged.tables['missions']!.containsKey(
        jsonEncode([n.mission.id]),
      ),
      isTrue,
    );
    expect(
      validated.merged.tables['execution_plans']!.values.any(
        (row) => row['mission_id'] == n.mission.id,
      ),
      isTrue,
    );
  });

  test('应用与还原同步前快照会清理指向已删除记忆条目的本机使用计数', () async {
    await database.customStatement(
      "INSERT INTO memory_items (id,layer,topic_id,content,content_hash,certainty,importance,created_at,updated_at,expires_at,forgotten,user_edited,source_kind,source_ref,goal_id) VALUES ('mi','semantic',NULL,'内容',NULL,'stated',50,1,1,NULL,0,0,'manual',NULL,NULL)",
    );
    await database.customStatement(
      "INSERT INTO memory_usage (item_id,recall_count,inject_count,last_used_at) VALUES ('mi',2,1,1)",
    );
    final localCaptured = await store.captureLocalSnapshot();
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot,
    );
    final remoteRows = _copySnapshotRows(localCaptured.snapshot.tables);
    remoteRows['memory_items'] = [];
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot.copyWith(tables: remoteRows),
    );
    final merge = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    final validated = await store.validateMerge(
      merge,
      attachments: localCaptured.snapshot.attachments,
    );
    expect(validated.hasConflicts, isFalse);
    await store.applyMerged(
      validated,
      expectedLocalFingerprint: localCaptured.fingerprint,
      preSyncSnapshot: localCaptured.snapshot,
    );
    expect(
      (await database.customSelect('SELECT COUNT(*) n FROM memory_items')
              .getSingle())
          .read<int>('n'),
      0,
    );
    expect(
      (await database.customSelect('SELECT COUNT(*) n FROM memory_usage')
              .getSingle())
          .read<int>('n'),
      0,
    );
    await store.restorePreSyncSnapshot(localCaptured.snapshot);
    expect(
      (await database.customSelect('SELECT COUNT(*) n FROM memory_items')
              .getSingle())
          .read<int>('n'),
      1,
    );
  });

  test('快照行缺少或多出列时隔离校验转为冲突', () async {
    final service = missions();
    final detail = await createMissionForTest(
      service,
      title: '列校验任务',
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final localCaptured = await store.captureLocalSnapshot();
    final localDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot,
    );
    final remoteRows = _copySnapshotRows(localCaptured.snapshot.tables);
    remoteRows['missions']!.single['extra_column'] = '非法';
    final remoteDataset = SyncDataset.fromSnapshot(
      syncAggregateCatalog,
      localCaptured.snapshot.copyWith(tables: remoteRows),
    );
    final merge = threeWayMerge(
      catalog: syncAggregateCatalog,
      base: localDataset,
      local: localDataset,
      remote: remoteDataset,
    );
    final validated = await store.validateMerge(
      merge,
      attachments: localCaptured.snapshot.attachments,
    );
    expect(validated.hasConflicts, isTrue);
    expect(
      validated.conflicts.single.aggregateId,
      contains(detail.mission.id),
    );
  });
}

Map<String, List<Map<String, Object?>>> _copySnapshotRows(
  Map<String, List<Map<String, Object?>>> source,
) => {
  for (final entry in source.entries)
    entry.key: [for (final row in entry.value) Map<String, Object?>.of(row)],
};
