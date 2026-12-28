import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/attachments/attachment_file_service.dart';
import 'package:mission_book/application/cloud/data_management.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/application/cloud/cloud_account_models.dart';
import 'package:mission_book/application/cloud/snapshot_sync_ports.dart';
import 'package:mission_book/application/cloud/snapshot_sync_service.dart';
import 'package:mission_book/application/cloud/sync_preferences.dart';
import 'package:mission_book/application/cloud/sync_snapshot.dart';
import 'package:mission_book/application/cloud/three_way_merge.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/cloud/drift_snapshot_sync_store.dart';
import 'package:mission_book/data/cloud/sync_aggregate_catalog.dart';
import 'package:mission_book/data/cloud/sync_snapshot_storage_io.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/service_fixtures.dart';

Future<T> _authorized<T>(Future<T> Function(String token) action) =>
    action('token');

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

class _HookedSnapshotStore extends DriftSnapshotSyncStore {
  _HookedSnapshotStore({
    required super.database,
    required super.attachmentStore,
    required super.fileStorage,
    required super.deviceId,
    super.clock,
  });

  Future<void> Function()? afterHasLocalChanges;

  @override
  Future<bool> hasLocalChanges(
    SyncSnapshot baseline, {
    SyncScope scope = SyncScope.all,
  }) async {
    final result = await super.hasLocalChanges(baseline, scope: scope);
    final hook = afterHasLocalChanges;
    if (hook != null) {
      afterHasLocalChanges = null;
      await hook();
    }
    return result;
  }
}

class _StoredSnapshot {
  _StoredSnapshot(this.head, this.bytes, this.snapshot);
  RemoteSnapshotHead head;
  final Uint8List bytes;
  final SyncSnapshot snapshot;
}

class _TestServer implements StorageRemote {
  @override
  Future<CloudDiskUsage> storageUsage(String token) async => (
    version:version, snapshots:snapshots.length,
    snapshotBytes:snapshots.fold<int>(0,(n,s)=>n+s.bytes.length),
    fileBytes:files.values.fold<int>(0,(n,s)=>n+s.length),
  );

  @override
  Future<RemoteSnapshotHead?> replaceAndPrune(String token, {
      required int baseVersion, required String uploadId, required Uint8List bytes,
      required SyncSnapshot snapshot}) async {
    final result = await uploadSnapshot(token,baseVersion:baseVersion,uploadId:uploadId,
        deviceId:snapshot.deviceId,bytes:bytes,snapshot:snapshot);
    if (result != null) snapshots.removeRange(0,snapshots.length-1);
    return result;
  }

  _TestServer(this.now);
  final DateTime now;
  final List<_StoredSnapshot> snapshots = [];
  final Map<String, Uint8List> files = {};
  final Map<String, int> _uploadIds = {};
  Future<void> Function()? beforeUpload;
  bool loseNextUploadResponse = false;
  bool failNextUploadNetwork = false;
  int headCalls = 0;

  int get version => snapshots.isEmpty ? 0 : snapshots.last.head.version;

  @override
  Future<RemoteSnapshotHead?> headSnapshot(String accessToken) async {
    headCalls++;
    return snapshots.isEmpty ? null : snapshots.last.head;
  }

  @override
  Future<Uint8List> downloadSnapshot(String accessToken, int version) async {
    final item = snapshots.where((e) => e.head.version == version).firstOrNull;
    if (item == null) {
      throw const CloudApiException(
        '快照不存在',
        statusCode: 404,
        code: 'NOT_FOUND',
      );
    }
    return item.bytes;
  }

  @override
  Future<RemoteSnapshotHead?> uploadSnapshot(
    String accessToken, {
    required int baseVersion,
    required String uploadId,
    required String deviceId,
    required Uint8List bytes,
    required SyncSnapshot snapshot,
  }) async {
    final callback = beforeUpload;
    if (callback != null) {
      beforeUpload = null;
      await callback();
    }
    final existingVersion = _uploadIds[uploadId];
    if (existingVersion != null) {
      return snapshots
          .firstWhere((item) => item.head.version == existingVersion)
          .head;
    }
    if (baseVersion != version) return null;
    if (failNextUploadNetwork) {
      failNextUploadNetwork = false;
      throw const CloudApiException('无法连接服务，请检查网络或服务地址');
    }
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
    final digest = sha256Hex(bytes);
    final head = RemoteSnapshotHead(
      version: next,
      sha256: digest,
      size: bytes.length,
      schemaVersion: snapshot.schemaVersion,
      schemaFingerprint: snapshot.schemaFingerprint,
      deviceId: deviceId,
      createdAt: now,
    );
    snapshots.add(_StoredSnapshot(head, Uint8List.fromList(bytes), snapshot));
    _uploadIds[uploadId] = next;
    if (loseNextUploadResponse) {
      loseNextUploadResponse = false;
      throw const CloudApiException('无法连接服务，请检查网络或服务地址');
    }
    return head;
  }

  void replaceHead(SyncSnapshot snapshot) {
    final bytes = snapshot.encodeGzip();
    final head = RemoteSnapshotHead(
      version: version == 0 ? 1 : version,
      sha256: sha256Hex(bytes),
      size: bytes.length,
      schemaVersion: snapshot.schemaVersion,
      schemaFingerprint: snapshot.schemaFingerprint,
      deviceId: snapshot.deviceId,
      createdAt: now,
    );
    if (snapshots.isEmpty) {
      snapshots.add(_StoredSnapshot(head, bytes, snapshot));
    } else {
      snapshots[snapshots.length - 1] = _StoredSnapshot(head, bytes, snapshot);
    }
  }

  @override
  Future<bool> hasFile(String accessToken, String sha256) async =>
      files.containsKey(sha256);

  @override
  Future<Uint8List> downloadFile(String accessToken, String sha256) async {
    final bytes = files[sha256];
    if (bytes == null) {
      throw const CloudApiException(
        '附件不存在',
        statusCode: 404,
        code: 'NOT_FOUND',
      );
    }
    return bytes;
  }

  @override
  Future<void> uploadFile(
    String accessToken,
    String sha256,
    Uint8List bytes,
  ) async {
    if (sha256Hex(bytes) != sha256) {
      throw const CloudApiException(
        '附件校验失败',
        statusCode: 400,
        code: 'BAD_REQUEST',
      );
    }
    files[sha256] = Uint8List.fromList(bytes);
  }
}

class _Device {
  _Device._(
    this.server,
    this.deviceId,
    this.database,
    this.attachments,
    this.tempDir,
    this.store,
    this.service,
    this.reloadNotices,
  );

  final _TestServer server;
  final String deviceId;
  final AppDatabase database;
  final _MemoryAttachmentStore attachments;
  final Directory tempDir;
  final DriftSnapshotSyncStore store;
  final SnapshotSyncService service;
  final List<String> notices = [];
  final List<String> reloadNotices;

  static Future<_Device> open(
    _TestServer server,
    String deviceId,
    DateTime now, {
    String accountId = 'account-1',
    Duration quietDelay = const Duration(hours: 1),
    Duration pollInterval = const Duration(hours: 1),
    Duration retryDelay = const Duration(hours: 1),
    DateTime Function()? clock,
  }) async {
    final effectiveClock = clock ?? (() => now);
    final tempDir = await Directory.systemTemp.createTemp('snapshot-service-');
    final database = AppDatabase(executor: NativeDatabase.memory());
    final attachments = _MemoryAttachmentStore();
    final store = _HookedSnapshotStore(
      database: database,
      attachmentStore: attachments,
      fileStorage: IoSnapshotSyncFileStorage(
        directory: () async => tempDir,
        clock: effectiveClock,
      ),
      deviceId: () => deviceId,
      clock: effectiveClock,
    );
    final reloadNotices = <String>[];
    final device = _Device._(
      server,
      deviceId,
      database,
      attachments,
      tempDir,
      store,
      SnapshotSyncService(
        remote: server,
        store: store,
        catalog: syncAggregateCatalog,
        serverUrl: 'https://sync.example.test',
        currentAccountId: () => accountId,
        runAuthorized: _authorized,
        onReloadRequested: reloadNotices.add,
        clock: effectiveClock,
        quietDelay: quietDelay,
        retryDelay: retryDelay,
        pollInterval: pollInterval,
      ),
      reloadNotices,
    );
    device.service.addListener(() {
      final notice = device.service.lastError;
      if (notice != null) device.notices.add(notice);
    });
    return device;
  }

  MissionService missionService(DateTime now) => MissionService(
    DriftMissionRepository(database, clock: () => now),
    clock: () => now,
  );

  Future<String> seedMission(String title, {required DateTime now}) async {
    final detail = await createMissionForTest(
      missionService(now),
      title: title,
      scheduledDate: '2026-12-21',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    return detail.mission.id;
  }

  Future<void> seedAttachment(
    String missionId,
    Uint8List bytes, {
    required DateTime now,
  }) async {
    final key = 'attachments/$missionId/proof.png';
    await attachments.writeNew(key, bytes);
    await database.customStatement(
      'INSERT INTO evidence_records (id,mission_id,submission_id,type,source,attachment_storage_key,attachment_file_name,submitted_at) VALUES (?,?,?,?,?,?,?,?)',
      [
        'ev-$missionId',
        missionId,
        'batch',
        'IMAGE',
        'FILE_SYSTEM',
        key,
        '证明.png',
        now.millisecondsSinceEpoch,
      ],
    );
  }

  Future<String> missionTitle(String missionId) async =>
      (await (database.select(
        database.missions,
      )..where((table) => table.id.equals(missionId))).getSingle()).title;

  Future<void> renameMission(String missionId, String title) =>
      database.customStatement(
        'UPDATE missions SET title=?, updated_at=updated_at+1 WHERE id=?',
        [title, missionId],
      );

  Future<void> close() async {
    await service.close();
    await database.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 21, 8);
  final imageBytes = Uint8List.fromList(utf8.encode('image-bytes'));

  DataManagementService management(_Device device) => DataManagementService(
      local:device.store, catalog:syncAggregateCatalog, sync:device.service,
      applyGuard:<T>(Future<T> Function() run)=>run(), onReload:device.reloadNotices.add);

  Future<void> seedSession(_Device device) async {
    final handle = await DriftSessionStore(device.database).create('session-1');
    await handle.append('session_created', {'id':'session-1','title':'测试会话'});
    await handle.append('message_added', {'message':{'role':'user','content':'保留草稿'}});
    await handle.close();
    await device.database.customStatement(
        "INSERT INTO app_settings (key,value,updated_at) VALUES ('assistant.recentBrief.session-1','{}',2)");
  }

  test('数据管理只删除本机会话和相关缓存，保留任务、云端版本，关闭自动同步', () async {
    final server = _TestServer(now);
    final device = await _Device.open(server,'device-clean',now);
    addTearDown(device.close);
    await device.seedMission('重要任务',now:now);
    await seedSession(device);
    await device.service.syncNow(manual:true);
    final version = server.version;
    final data = management(device);
    final report = await data.inspect(DataLocation.local);
    expect(report.usage[DataCategory.sessions]?.count,1);
    expect(report.usage[DataCategory.tasks]?.count,1);
    expect(report.usage[DataCategory.history]?.bytes,greaterThan(0));
    await data.delete(report,{DataCategory.sessions});
    final current = (await device.store.captureLocalSnapshot()).snapshot;
    expect(current.tables['assistant_sessions'],isEmpty);
    expect(current.tables['assistant_session_records'],isEmpty);
    expect(current.tables['missions'],hasLength(1));
    expect(await device.database.customSelect("SELECT * FROM app_settings WHERE key LIKE 'assistant.recentBrief.%'").get(),isEmpty);
    expect(await device.store.readBaseline(),isNull);
    expect((await device.store.readSyncPreferences()).automatic,isFalse);
    expect(server.version,version);
    expect(server.snapshots.last.snapshot.tables['assistant_sessions'],hasLength(1));
    expect(device.reloadNotices.last,contains('本机'));
  });

  test('数据管理本机预览过期拒绝删除，新预览可清理任务和无引用附件', () async {
    final device = await _Device.open(_TestServer(now),'local-change',now);
    addTearDown(device.close);
    final id = await device.seedMission('带附件',now:now);
    await device.seedAttachment(id,imageBytes,now:now);
    final data = management(device);
    final report = await data.inspect(DataLocation.local);
    await device.seedMission('稍后新增',now:now);
    await expectLater(data.delete(report,{DataCategory.tasks}),throwsA(isA<SnapshotSyncLocalChangedException>()));
    expect(await device.attachments.listKeys(),hasLength(1));
    await seedSession(device);
    final updated = await data.inspect(DataLocation.local);
    expect(updated.usage[DataCategory.tasks]?.count,2);
    await device.store.savePreSyncSnapshot((await device.store.captureLocalSnapshot()).snapshot);
    await data.delete(await data.inspect(DataLocation.local),{DataCategory.tasks});
    expect(await device.store.listPreSyncSnapshots(),isEmpty);
    expect(await device.attachments.listKeys(),isEmpty);
    expect(await device.database.select(device.database.missions).get(),isEmpty);
    expect(await device.database.select(device.database.assistantSessions).get(),hasLength(1));
    expect(await device.database.customSelect('PRAGMA foreign_key_check').get(),isEmpty);
  });

  test('云端按类别清理只使用云端快照，拒绝跨账号和旧版本，保留本地内容', () async {
    final server = _TestServer(now);
    final a = await _Device.open(server,'device-a',now);
    final other = await _Device.open(server,'device-b',now,accountId:'different');
    addTearDown(a.close);
    addTearDown(other.close);
    await a.seedMission('云上任务',now:now);
    await seedSession(a);
    await a.service.syncNow(manual:true);
    final data = management(a);
    final old = await data.inspect(DataLocation.cloud);
    await expectLater(management(other).delete(old,{DataCategory.tasks}), throwsA(isA<SnapshotSyncException>()));
    await a.seedMission('后续任务',now:now);
    await a.service.syncNow(manual:true);
    await expectLater(data.delete(old,{DataCategory.tasks}), throwsA(isA<SnapshotSyncException>()));
    expect(server.snapshots.last.snapshot.tables['missions'],hasLength(2));
    await a.seedMission('仅本机',now:now);
    final report = await data.inspect(DataLocation.cloud);
    expect(report.usage[DataCategory.tasks]?.count,2);
    await data.delete(report,{DataCategory.sessions});
    expect(server.snapshots,hasLength(1));
    expect(server.snapshots.single.snapshot.tables['missions'],hasLength(2));
    expect(server.snapshots.single.snapshot.tables['assistant_sessions'],isEmpty);
    final local = (await a.store.captureLocalSnapshot()).snapshot;
    expect(local.tables['missions'],hasLength(3));
    expect(local.tables['assistant_sessions'],hasLength(1));
    expect(a.service.preferences.automatic,isFalse);
  });

  test('关闭自动同步后启动、前后台和本机变动不触发同步，手动仍可同步', () async {
    final server = _TestServer(now);
    final device = await _Device.open(
      server,
      'manual-device',
      now,
      quietDelay: const Duration(milliseconds: 30),
      pollInterval: const Duration(milliseconds: 20),
    );
    addTearDown(device.close);
    await device.store.writeSyncPreferences(
      const SyncPreferences(automatic: false),
    );
    await device.service.initialize();
    expect(device.service.preferences.automatic, isFalse);
    device.service.onAppStarted();
    device.service.onAppResumed();
    await device.seedMission('仅手动同步', now: now);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    device.service.onAppBackgrounded();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(server.headCalls, 0);
    expect(server.snapshots, isEmpty);
    expect((await device.service.syncNow(manual: true)).uploaded, isTrue);
    expect(server.snapshots, hasLength(1));
    await device.store.unbind();
    expect((await device.store.readSyncPreferences()).automatic, isFalse);
  });

  test('关闭自动同步取消已安排的网络重试，重新开启后恢复自动同步', () async {
    final server = _TestServer(now)..failNextUploadNetwork = true;
    final device = await _Device.open(
      server,
      'retry-device',
      now,
      retryDelay: const Duration(milliseconds: 120),
    );
    addTearDown(device.close);
    await device.seedMission('等待重试', now: now);
    await expectLater(
      device.service.syncNow(manual: true),
      throwsA(isA<SnapshotSyncException>()),
    );
    final callsAfterFailure = server.headCalls;
    await device.service.updatePreferences(
      const SyncPreferences(automatic: false),
    );
    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect(server.headCalls, callsAfterFailure);
    expect(server.snapshots, isEmpty);
    await device.service.updatePreferences(
      const SyncPreferences(automatic: true),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (server.snapshots.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(server.snapshots, hasLength(1));
  });

  test('正在同步时不能更改自动同步设置', () async {
    final server = _TestServer(now);
    final device = await _Device.open(server, 'busy-device', now);
    addTearDown(device.close);
    await device.seedMission('正在上传', now: now);
    final reachedUpload = Completer<void>();
    final releaseUpload = Completer<void>();
    server.beforeUpload = () async {
      reachedUpload.complete();
      await releaseUpload.future;
    };
    final syncing = device.service.syncNow(manual: true);
    await reachedUpload.future;
    await expectLater(
      device.service.updatePreferences(const SyncPreferences(automatic: false)),
      throwsA(isA<SnapshotSyncException>()),
    );
    expect(device.service.preferences.automatic, isTrue);
    releaseUpload.complete();
    await syncing;
  });

  test('空设备首次同步得到与手机一致的数据与图片', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final id = await phone.seedMission('手机任务', now: now);
    await phone.seedAttachment(id, imageBytes, now: now);

    final first = await phone.service.syncNow();
    expect(first.conflicts, 0);
    expect(first.uploaded, isTrue);
    expect(server.snapshots, hasLength(1));
    expect(phone.service.lastSuccessAt, now);

    final second = await tablet.service.syncNow();
    expect(second.conflicts, 0);
    expect(second.applied, isTrue);
    expect(await tablet.missionTitle(id), '手机任务');
    expect(
      await tablet.attachments.read('attachments/$id/proof.png'),
      imageBytes,
    );
    expect(await tablet.store.readBaseline(), isNotNull);
    expect(tablet.service.conflictCount, 0);
  });

  test('两端离线修改不同任务，同步后自动合并无冲突提示', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final a = await phone.seedMission('任务 A', now: now);
    final b = await phone.seedMission('任务 B', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();

    await phone.renameMission(a, '任务 A 手机改');
    await tablet.renameMission(b, '任务 B 平板改');
    expect((await phone.service.syncNow()).conflicts, 0);
    final merged = await tablet.service.syncNow();
    expect(merged.conflicts, 0);
    expect(merged.applied, isTrue);
    expect(merged.uploaded, isTrue);
    expect(await tablet.missionTitle(a), '任务 A 手机改');
    expect(await tablet.missionTitle(b), '任务 B 平板改');
    expect(server.snapshots, hasLength(3));

    expect((await phone.service.syncNow()).conflicts, 0);
    expect(await phone.missionTitle(b), '任务 B 平板改');
  });

  test('两端改同一字段进入冲突页，逐字段选择后应用并上传', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final id = await phone.seedMission('原任务', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();

    await phone.renameMission(id, '手机改');
    await phone.service.syncNow();
    await tablet.renameMission(id, '平板改');
    final conflicted = await tablet.service.syncNow();
    expect(conflicted.conflicts, 1);
    expect(tablet.service.conflictCount, 1);
    expect(await tablet.missionTitle(id), '平板改');
    expect(server.snapshots, hasLength(2));

    final view = await tablet.service.prepareConflictView();
    expect(view.groups, hasLength(1));
    final group = view.groups.single;
    expect(group.modelLabel, '任务');
    expect(group.wholeRequired, isFalse);
    final field = group.fields.single;
    expect(field.fieldLabel, '标题');
    expect(field.localValue, '平板改');
    expect(field.remoteValue, '手机改');
    await expectLater(
      tablet.service.applyConflictChoices({}),
      throwsA(isA<SnapshotSyncException>()),
    );
    await tablet.service.applyConflictChoices({
      field.choiceKey: SyncChoiceSide.remote,
    });
    expect(await tablet.missionTitle(id), '手机改');
    expect(tablet.service.conflictCount, 0);
    expect((await tablet.store.readBaseline())!.version, 2);
    expect(server.snapshots, hasLength(2));

    // 再次冲突选择保留本机：结果上传为云端新版本。
    await phone.renameMission(id, '手机二改');
    await phone.service.syncNow();
    await tablet.renameMission(id, '平板二改');
    final second = await tablet.service.syncNow();
    expect(second.conflicts, 1);
    final secondView = await tablet.service.prepareConflictView();
    await tablet.service.applyConflictChoices({
      secondView.groups.single.fields.single.choiceKey: SyncChoiceSide.local,
    });
    expect(await tablet.missionTitle(id), '平板二改');
    expect(server.snapshots, hasLength(4));
    await phone.service.syncNow();
    expect(await phone.missionTitle(id), '平板二改');
  });

  test('schemaVersion 或 schemaFingerprint 不一致时提示升级且不写入', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final id = await phone.seedMission('手机任务', now: now);
    await phone.service.syncNow();
    final localId = await tablet.seedMission('平板本地任务', now: now);
    final head = server.snapshots.last.snapshot;
    server.replaceHead(
      head.copyWith(schemaVersion: 999, schemaFingerprint: 'b' * 64),
    );
    await expectLater(
      tablet.service.syncNow(),
      throwsA(isA<SnapshotSyncSchemaMismatchException>()),
    );
    expect(await tablet.missionTitle(localId), '平板本地任务');
    expect(await tablet.store.readBaseline(), isNull);
    await expectLater(tablet.missionTitle(id), throwsA(isA<StateError>()));
    expect(server.snapshots, hasLength(1));
  });

  test('上传响应丢失后重试只保留一个云端版本', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    addTearDown(phone.close);
    final id = await phone.seedMission('原任务', now: now);
    await phone.service.syncNow();
    expect(server.snapshots, hasLength(1));
    await phone.renameMission(id, '断网前修改');
    server.loseNextUploadResponse = true;
    await expectLater(
      phone.service.syncNow(),
      throwsA(isA<SnapshotSyncException>()),
    );
    expect(server.snapshots, hasLength(2));
    final retry = await phone.service.syncNow();
    expect(retry.conflicts, 0);
    expect(server.snapshots, hasLength(2));
    expect((await phone.store.readBaseline())!.version, 2);
    expect(phone.service.lastError, isNull);
  });

  test('上传返回 409 时重新拉取合并再上传', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final a = await phone.seedMission('任务 A', now: now);
    final b = await phone.seedMission('任务 B', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();

    await tablet.renameMission(a, 'A 平板改');
    server.beforeUpload = () async {
      await phone.renameMission(b, 'B 手机改');
      await phone.service.syncNow();
    };
    final result = await tablet.service.syncNow();
    expect(result.conflicts, 0);
    expect(result.applied, isTrue);
    expect(server.snapshots, hasLength(3));
    expect(await tablet.missionTitle(a), 'A 平板改');
    expect(await tablet.missionTitle(b), 'B 手机改');
    await phone.service.syncNow();
    expect(await phone.missionTitle(a), 'A 平板改');
  });

  test('换账号时拒绝同步，解除绑定不删本机数据并可重新绑定', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    addTearDown(phone.close);
    final id = await phone.seedMission('本机任务', now: now);
    await phone.service.syncNow();

    final other = SnapshotSyncService(
      remote: server,
      store: phone.store,
      catalog: syncAggregateCatalog,
      serverUrl: 'https://sync.example.test',
      currentAccountId: () => 'account-2',
      runAuthorized: _authorized,
      clock: () => now,
      retryDelay: const Duration(hours: 1),
      pollInterval: const Duration(hours: 1),
    );
    addTearDown(other.close);
    await expectLater(
      other.syncNow(),
      throwsA(
        isA<SnapshotSyncBindingConflictException>().having(
          (error) => error.message,
          'message',
          contains('解除绑定'),
        ),
      ),
    );
    await other.unbind();
    expect(await phone.missionTitle(id), '本机任务');
    expect(await phone.store.readBinding(), isNull);
    expect(await phone.store.readBaseline(), isNull);
    final result = await other.syncNow();
    expect(result.conflicts, 0);
    expect((await phone.store.readBinding())!.account, 'account-2');
  });

  test('本机静默改动 90 秒后自动上传', () async {
    final server = _TestServer(now);
    final device = await _Device.open(
      server,
      'quiet-device',
      now,
      quietDelay: const Duration(milliseconds: 80),
      pollInterval: const Duration(milliseconds: 20),
    );
    addTearDown(device.close);
    final id = await device.seedMission('自动上传任务', now: now);
    await device.service.syncNow();
    expect(server.snapshots, hasLength(1));
    final completed = Completer<void>();
    void onSyncStateChanged() {
      if (!device.service.busy &&
          server.snapshots.length >= 2 &&
          !completed.isCompleted) {
        completed.complete();
      }
    }

    device.service.addListener(onSyncStateChanged);
    addTearDown(() => device.service.removeListener(onSyncStateChanged));
    await device.renameMission(id, '静默修改');
    await completed.future.timeout(const Duration(seconds: 15));
    expect(server.snapshots.length, 2);
    expect((await device.store.readBaseline())!.version, 2);
  });

  test('同步结束检查基线期间的本机修改仍会触发下一次上传', () async {
    final server = _TestServer(now);
    final device = await _Device.open(
      server,
      'racing-device',
      now,
      quietDelay: const Duration(milliseconds: 30),
      pollInterval: const Duration(milliseconds: 30),
    );
    addTearDown(device.close);
    final id = await device.seedMission('第一次上传', now: now);
    (device.store as _HookedSnapshotStore).afterHasLocalChanges = () =>
        device.renameMission(id, '同步期间修改');
    final completed = Completer<void>();
    void onSyncStateChanged() {
      if (!device.service.busy && server.snapshots.length >= 2 && !completed.isCompleted) {
        completed.complete();
      }
    }

    device.service.addListener(onSyncStateChanged);
    addTearDown(() => device.service.removeListener(onSyncStateChanged));
    await device.service.syncNow(manual: true);
    await completed.future.timeout(const Duration(seconds: 15));
    final mission = server.snapshots.last.snapshot.tables['missions']!.single;
    expect(mission['title'], '同步期间修改');
  });

  test('真实时钟推进下冲突选择仍可应用（同步元数据不计入本机指纹）', () async {
    final server = _TestServer(now);
    var tick = 0;
    DateTime clock() => now.add(Duration(milliseconds: ++tick));
    final phone = await _Device.open(server, 'phone', now, clock: clock);
    final tablet = await _Device.open(server, 'tablet', now, clock: clock);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final id = await phone.seedMission('原任务', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();
    await phone.renameMission(id, '手机改');
    await phone.service.syncNow();
    await tablet.renameMission(id, '平板改');
    expect((await tablet.service.syncNow()).conflicts, 1);
    final view = await tablet.service.prepareConflictView();
    await tablet.service.applyConflictChoices({
      view.groups.single.fields.single.choiceKey: SyncChoiceSide.remote,
    });
    expect(await tablet.missionTitle(id), '手机改');
    expect(tablet.service.conflictCount, 0);
    expect((await tablet.store.readBaseline())!.version, 2);
  });

  test('准备冲突后解除绑定，应用选择会被拒绝且不改本机数据', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final id = await phone.seedMission('原任务', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();
    await phone.renameMission(id, '手机改');
    await phone.service.syncNow();
    await tablet.renameMission(id, '平板改');
    expect((await tablet.service.syncNow()).conflicts, 1);
    final view = await tablet.service.prepareConflictView();
    await tablet.store.unbind();
    await expectLater(
      tablet.service.applyConflictChoices({
        view.groups.single.fields.single.choiceKey: SyncChoiceSide.remote,
      }),
      throwsA(isA<SnapshotSyncBindingConflictException>()),
    );
    expect(await tablet.missionTitle(id), '平板改');
    expect(server.snapshots, hasLength(2));
  });

  test('冲突应用后上传失败会清空待处理冲突，后续同步可继续上传', () async {
    final server = _TestServer(now);
    final phone = await _Device.open(server, 'phone', now);
    final tablet = await _Device.open(server, 'tablet', now);
    addTearDown(phone.close);
    addTearDown(tablet.close);
    final m = await phone.seedMission('原任务', now: now);
    final x = await phone.seedMission('原任务 X', now: now);
    await phone.service.syncNow();
    await tablet.service.syncNow();
    await phone.renameMission(m, '手机改');
    await phone.service.syncNow();
    await tablet.renameMission(m, '平板改');
    await tablet.renameMission(x, '平板改 X');
    expect((await tablet.service.syncNow()).conflicts, 1);
    final view = await tablet.service.prepareConflictView();
    server.failNextUploadNetwork = true;
    await expectLater(
      tablet.service.applyConflictChoices({
        view.groups.single.fields.single.choiceKey: SyncChoiceSide.remote,
      }),
      throwsA(isA<SnapshotSyncException>()),
    );
    expect(await tablet.missionTitle(m), '手机改');
    expect(await tablet.missionTitle(x), '平板改 X');
    expect(tablet.service.conflictCount, 0);
    expect(await tablet.store.readPendingConflictCount(), 0);
    expect(tablet.reloadNotices, isNotEmpty);
    expect(server.snapshots, hasLength(2));

    final retry = await tablet.service.syncNow();
    expect(retry.conflicts, 0);
    expect(server.snapshots, hasLength(3));
    await phone.service.syncNow();
    expect(await phone.missionTitle(x), '平板改 X');
  });
}
