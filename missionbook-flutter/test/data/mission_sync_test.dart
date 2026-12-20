import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/mission_sync_service.dart';
import 'package:mission_book/application/cloud/mission_sync_task.dart';
import 'package:mission_book/data/cloud/drift_mission_sync_replica.dart';
import 'package:mission_book/data/cloud/missionbook_api.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:uuid/uuid.dart';

void main() {
  const url = String.fromEnvironment('MISSIONBOOK_SYNC_TEST_URL');
  const fixtureToken = String.fromEnvironment('MISSIONBOOK_SYNC_TEST_TOKEN');
  final uri = Uri.parse(url.isEmpty ? 'https://missionbook.example.test' : url);
  final token = url.isEmpty ? 'a' * 43 : fixtureToken;

  test('两库同步改期和取消，写入后丢失响应可重试，删除传播为墓碑', () async {
    final remote = _TestRemote(
      url.isEmpty ? null : MissionBookApi(uri, channel: 'stable'),
    );
    final a = _Replica(remote, uri);
    final b = _Replica(remote, uri);
    addTearDown(a.close);
    addTearDown(b.close);
    final id = await a.create('整理会议纪要');
    expect((await a.sync.syncWithToken(token)).uploaded, 1);
    await b.sync.syncWithToken(token);
    final first = (await b.repository.findDetail(id))!;
    expect(first.executionPlan.steps, ['阅读记录']);
    expect(first.mission.location, '会议室');

    await a.edit(id, '整理会议纪要初稿', date: '2026-11-30');
    remote.loseNext = true;
    await expectLater(
      a.sync.syncWithToken(token),
      throwsA(isA<MissionSyncException>()),
    );
    await a.edit(id, '发出会议纪要', date: '2026-12-01');
    expect((await a.sync.syncWithToken(token)).uploaded, 1);
    expect((await b.sync.syncWithToken(token)).applied, 1);
    final edited = (await b.repository.findDetail(id))!;
    expect(edited.mission.title, '发出会议纪要');
    expect(edited.schedule.scheduledDate, '2026-12-01');
    expect(edited.schedule.revisionNumber, 2);

    await a.repository.cancel(id);
    await a.sync.syncWithToken(token);
    await b.sync.syncWithToken(token);
    expect(
      (await b.repository.findDetail(id))!.mission.cancelledAt,
      _Replica.now,
    );
    final proposal = await a.repository.prepareMaintenance(
      action: MissionMaintenanceAction.delete,
      ids: [id],
    );
    await a.repository.applyMaintenance(proposal, const Uuid().v4());
    expect((await a.sync.syncWithToken(token)).uploaded, 1);
    expect((await b.sync.syncWithToken(token)).applied, 1);
    expect(await b.repository.findDetail(id), isNull);
    expect(b.refreshes, 4);
  });

  test('并发编辑保留本地任务，固定任务保持在本地', () async {
    final remote = _TestRemote(
      url.isEmpty ? null : MissionBookApi(uri, channel: 'stable'),
    );
    final a = _Replica(remote, uri);
    final b = _Replica(remote, uri);
    addTearDown(a.close);
    addTearDown(b.close);
    final id = await a.create('共享任务');
    final fixed = await a.create('本机固定任务', fixed: true);
    final first = await a.sync.syncWithToken(token);
    expect(first.uploaded, 1);
    expect(first.skipped, 1);
    await b.sync.syncWithToken(token);
    expect(await b.repository.findDetail(fixed), isNull);

    await a.edit(id, '甲设备修改');
    await b.edit(id, '乙设备修改');
    await a.sync.syncWithToken(token);
    final result = await b.sync.syncWithToken(token);
    expect(result.uploaded, 0);
    expect(result.conflicts, ['乙设备修改']);
    expect((await b.repository.findDetail(id))!.mission.title, '乙设备修改');
  });

  test('绑定账号不一致时提示重置绑定，重置后可重新绑定其他账号', () async {
    final remote = _TestRemote(
      url.isEmpty ? null : MissionBookApi(uri, channel: 'stable'),
    );
    final a = _Replica(remote, uri);
    addTearDown(a.close);
    await a.create('待同步任务');
    await a.sync.syncWithToken(token);
    final replica = a.syncReplica;

    await expectLater(
      replica.bind('another-account'),
      throwsA(
        isA<MissionSyncException>().having(
          (e) => e.message,
          'message',
          contains('重置本机同步绑定'),
        ),
      ),
    );

    await a.sync.resetBinding();
    await replica.bind('another-account');
    expect(await replica.localIds(), isNotEmpty);
  });
}

class _Replica {
  _Replica(MissionSyncRemote remote, Uri server) {
    repository = DriftMissionRepository(database, clock: () => now);
    syncReplica = DriftMissionSyncReplica(
      repository,
      server: server,
      onCommitted: () => refreshes++,
    );
    sync = MissionSyncService(remote, syncReplica);
  }

  static final now = DateTime.utc(2026, 11, 29);
  final database = AppDatabase(executor: NativeDatabase.memory());
  late final DriftMissionRepository repository;
  late final DriftMissionSyncReplica syncReplica;
  late final MissionSyncService sync;
  int refreshes = 0;

  Future<String> create(String title, {bool fixed = false}) async {
    final id = const Uuid().v4();
    await repository.create(
      MissionCreation(
        mission: Mission(
          id: id,
          title: title,
          location: '会议室',
          verificationPolicy: VerificationPolicy.optionalEvidence,
          createdAt: now,
          updatedAt: now,
        ),
        scheduleId: const Uuid().v4(),
        planId: const Uuid().v4(),
        scheduledDate: '2026-11-29',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 30,
        timePolicy: fixed ? TimePolicy.fixed : TimePolicy.flexible,
        fixedStartAt: fixed ? now : null,
        objective: '完成整理',
        steps: const ['阅读记录'],
      ),
    );
    return id;
  }

  Future<void> edit(String id, String title, {String? date}) async {
    final original = (await repository.findDetail(id))!;
    await repository.edit(
      original: original,
      input: MissionEditInput(
        title: title,
        objective: original.executionPlan.objective,
        scheduledDate: date ?? original.schedule.scheduledDate,
        plannedDurationMinutes: original.schedule.plannedDurationMinutes,
        timePolicy: original.schedule.timePolicy,
        fixedStartAt: original.schedule.fixedStartAt,
      ),
    );
  }

  Future<void> close() async {
    await sync.close();
    await database.close();
  }
}

class _TestRemote implements MissionSyncRemote {
  _TestRemote(this.delegate);
  final MissionSyncRemote? delegate;
  final _snapshots = <String, RemoteMissionSnapshot>{};
  bool loseNext = false;

  @override
  Future<MissionSyncPage> listMissions(String token, {String? after}) async {
    final remote = delegate;
    if (remote != null) return remote.listMissions(token, after: after);
    return (
      account: 'fixture',
      missions: _snapshots.values.toList()
        ..sort((a, b) => a.id.compareTo(b.id)),
      nextAfter: null,
    );
  }

  @override
  Future<RemoteMissionSnapshot?> writeMission(
    String token,
    String id,
    int baseRevision,
    MissionSyncTask? task,
  ) async {
    final remote = delegate;
    final RemoteMissionSnapshot? saved;
    if (remote != null) {
      saved = await remote.writeMission(token, id, baseRevision, task);
    } else {
      final existing = _snapshots[id];
      if ((existing?.revision ?? 0) != baseRevision) return null;
      saved = _snapshots[id] = RemoteMissionSnapshot(
        id,
        baseRevision + 1,
        task,
      );
    }
    if (loseNext) {
      loseNext = false;
      throw const MissionSyncException('模拟响应丢失');
    }
    return saved;
  }
}
