import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

/// 领取任务后立刻执行删除，模拟 claim 与用户删除目标交错。
class _DeleteAfterClaimStore extends DriftAnalysisStore {
  _DeleteAfterClaimStore(super.db, this.afterClaim);
  final Future<void> Function() afterClaim;

  @override
  Future<AnalysisWork?> claim({Set<AnalysisScope>? automaticScopes}) async {
    final work = await super.claim(automaticScopes: automaticScopes);
    if (work != null) await afterClaim();
    return work;
  }
}

void main() {
  late AppDatabase db;
  late DriftMissionRepository repo;
  late MissionService missions;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 10, 30, 8);
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = DriftMissionRepository(db, clock: () => now);
    missions = MissionService(repo, clock: () => now);
  });

  tearDown(() async {
    await missions.dispose();
    await db.close();
  });

  Future<String> seedMission() async {
    final creation = missions.prepareCreation(
      title: '午餐记录',
      scheduledDate: '2026-10-30',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      verificationPolicy: VerificationPolicy.selfReport,
      ownership: const MissionOwnership(),
    );
    await missions.createPrepared(creation);
    return creation.mission.id;
  }

  Future<void> startAndFinish(String id) async {
    await missions.execute(
      missions.prepareExecution(
        detail: (await repo.findDetail(id))!,
        type: ExecutionEventType.start,
      ),
    );
    await missions.execute(
      missions.prepareExecution(
        detail: (await repo.findDetail(id))!,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );
  }

  /// 物理删除任务及事实行但保留待办队列，模拟 claim 后目标被删除的残留任务。
  Future<void> deleteMission(String id) async {
    await db.transaction(() async {
      for (final table in [
        'evidence_records',
        'execution_events',
        'execution_plans',
        'mission_schedule_revisions',
        'failure_records',
        'user_execution_reports',
      ]) {
        await db.customStatement('DELETE FROM $table WHERE mission_id=?', [id]);
      }
      await db.customStatement(
        'UPDATE missions SET source_mission_id=NULL, relation_type=NULL WHERE source_mission_id=?',
        [id],
      );
      await db.customStatement('DELETE FROM missions WHERE id=?', [id]);
    });
  }

  Future<List<QueryRow>> jobsOf(String scope, String id) =>
      db
          .customSelect(
            'SELECT * FROM analysis_jobs WHERE scope=? AND target_id=?',
            variables: [
              Variable.withString(scope),
              Variable.withString(id),
            ],
          )
          .get();

  test('目标已删除的分析任务返回不可用并回收队列，不抛空值或 StateError', () async {
    final store = DriftAnalysisStore(db);
    for (final scope in [
      AnalysisScope.mission,
      AnalysisScope.goal,
      AnalysisScope.node,
    ]) {
      await db.customStatement(
        "INSERT INTO analysis_jobs(scope,target_id,source_version,status,attempts,available_at) VALUES(?,?,1,'running',0,0)",
        [scope.name, 'gone-${scope.name}'],
      );
      await expectLater(
        store.input(AnalysisWork(scope, 'gone-${scope.name}', 1, false)),
        throwsA(isA<AnalysisUnavailable>()),
      );
      expect(await jobsOf(scope.name, 'gone-${scope.name}'), isEmpty);
    }
  });

  test('claim 后任务被删除：input 返回不可用且队列已回收', () async {
    final id = await seedMission();
    await startAndFinish(id);
    final store = DriftAnalysisStore(db);
    final work = await store.claim();
    expect(work, isNotNull);
    expect(work!.scope, AnalysisScope.mission);
    expect(work.id, id);

    await deleteMission(id);
    expect(await repo.findDetail(id), isNull);

    await expectLater(store.input(work), throwsA(isA<AnalysisUnavailable>()));
    expect(await jobsOf(AnalysisScope.mission.name, id), isEmpty);
  });

  test('目标删除后 drain 不调用模型，也不进入 5 次失败重试', () async {
    final id = await seedMission();
    await startAndFinish(id);
    final store = _DeleteAfterClaimStore(db, () => deleteMission(id));
    var modelCalls = 0;
    final service = AnalysisService(
      store: store,
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async {
        modelCalls++;
        return '不应调用的分析结果';
      },
    );
    for (var round = 0; round < 5; round++) {
      await service.drain();
    }
    await service.dispose();

    expect(modelCalls, 0);
    expect(await jobsOf(AnalysisScope.mission.name, id), isEmpty);
  });
}