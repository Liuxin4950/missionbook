import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/cloud/mission_sync_service.dart';
import 'package:mission_book/application/cloud/mission_sync_task.dart';
import 'package:mission_book/data/cloud/drift_mission_sync_replica.dart';
import 'package:mission_book/data/cloud/missionbook_api.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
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
    expect((await a.sync.sync(token)).uploaded, 1);
    await b.sync.sync(token);
    final first = (await b.repository.findDetail(id))!;
    expect(first.executionPlan.steps, ['阅读记录']);
    expect(first.mission.location, '会议室');

    await a.edit(id, '整理会议纪要初稿', date: '2026-11-30');
    remote.loseNext = true;
    await expectLater(a.sync.sync(token), throwsA(isA<MissionSyncException>()));
    await a.edit(id, '发出会议纪要', date: '2026-12-01');
    expect((await a.sync.sync(token)).uploaded, 1);
    expect((await b.sync.sync(token)).applied, 1);
    final edited = (await b.repository.findDetail(id))!;
    expect(edited.mission.title, '发出会议纪要');
    expect(edited.schedule.scheduledDate, '2026-12-01');
    expect(edited.schedule.revisionNumber, 2);

    await a.repository.cancel(id);
    await a.sync.sync(token);
    await b.sync.sync(token);
    expect(
      (await b.repository.findDetail(id))!.mission.cancelledAt,
      _Replica.now,
    );
    final proposal = await a.repository.prepareMaintenance(
      action: MissionMaintenanceAction.delete,
      ids: [id],
    );
    await a.repository.applyMaintenance(proposal, const Uuid().v4());
    expect((await a.sync.sync(token)).uploaded, 1);
    expect((await b.sync.sync(token)).applied, 1);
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
    final first = await a.sync.sync(token);
    expect(first.uploaded, 1);
    expect(first.skipped, 1);
    await b.sync.sync(token);
    expect(await b.repository.findDetail(fixed), isNull);

    await a.edit(id, '甲设备修改');
    await b.edit(id, '乙设备修改');
    await a.sync.sync(token);
    final result = await b.sync.sync(token);
    expect(result.uploaded, 0);
    expect(result.conflicts, ['乙设备修改']);
    expect((await b.repository.findDetail(id))!.mission.title, '乙设备修改');
  });
}

class _Replica {
  _Replica(MissionSyncRemote remote, Uri server) {
    repository = DriftMissionRepository(database, clock: () => now);
    sync = MissionSyncService(
      remote,
      DriftMissionSyncReplica(
        repository,
        server: server,
        onCommitted: () => refreshes++,
      ),
    );
  }

  static final now = DateTime.utc(2026, 11, 29);
  final database = AppDatabase(executor: NativeDatabase.memory());
  late final DriftMissionRepository repository;
  late final MissionSyncService sync;
  int refreshes = 0;

  Future<String> create(String title, {bool fixed = false}) async {
    final id = const Uuid().v4();
    await repository.create(
      mission: Mission(
        id: id,
        title: title,
        location: '会议室',
        verificationPolicy: VerificationPolicy.optionalEvidence,
        createdAt: now,
        updatedAt: now,
      ),
      initialSchedule: MissionScheduleRevision(
        id: const Uuid().v4(),
        missionId: id,
        revisionNumber: 1,
        scheduledDate: '2026-11-29',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 30,
        timePolicy: fixed ? TimePolicy.fixed : TimePolicy.flexible,
        fixedStartAt: fixed ? now : null,
        changedAt: now,
      ),
      executionPlan: ExecutionPlan(
        id: const Uuid().v4(),
        missionId: id,
        objective: '完成整理',
        steps: ['阅读记录'],
        createdAt: now,
        updatedAt: now,
      ),
    );
    return id;
  }

  Future<void> edit(String id, String title, {String? date}) async {
    final original = (await repository.findDetail(id))!;
    await repository.edit(
      original: original,
      title: title,
      objective: original.executionPlan.objective,
      schedule: date == null
          ? original.schedule
          : MissionScheduleRevision(
              id: const Uuid().v4(),
              missionId: id,
              revisionNumber: original.schedule.revisionNumber + 1,
              scheduledDate: date,
              timeZone: original.schedule.timeZone,
              plannedDurationMinutes: original.schedule.plannedDurationMinutes,
              changedAt: now,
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
