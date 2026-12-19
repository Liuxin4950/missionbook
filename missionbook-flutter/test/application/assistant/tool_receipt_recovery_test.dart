import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_tools.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

import '../../support/service_fixtures.dart';

/// 可注入“提交成功但响应丢失”“写入失败”“恢复读取中断”的任务仓储。
class _FaultMissionRepository extends DriftMissionRepository {
  _FaultMissionRepository(super.database, {required super.clock});

  bool failEditBeforeWrite = false;
  bool loseEditResponse = false;
  bool loseCreateResponse = false;
  bool loseCancelResponse = false;
  Future<void> Function()? afterEdit;
  int failNextFindDetail = 0;

  @override
  Future<void> edit({
    required MissionDetail original,
    required MissionEditInput input,
  }) async {
    if (failEditBeforeWrite) {
      failEditBeforeWrite = false;
      throw StateError('模拟写入失败');
    }
    await super.edit(original: original, input: input);
    final hook = afterEdit;
    if (hook != null) {
      afterEdit = null;
      await hook();
    }
    if (loseEditResponse) {
      loseEditResponse = false;
      throw StateError('模拟提交成功后响应丢失');
    }
  }

  @override
  Future<void> create(MissionCreation request) async {
    await super.create(request);
    if (loseCreateResponse) {
      loseCreateResponse = false;
      throw StateError('模拟创建成功后响应丢失');
    }
  }

  @override
  Future<void> cancel(String missionId, {String? operationId}) async {
    await super.cancel(missionId, operationId: operationId);
    if (loseCancelResponse) {
      loseCancelResponse = false;
      throw StateError('模拟取消成功后响应丢失');
    }
  }

  @override
  Future<MissionDetail?> findDetail(String missionId) async {
    if (failNextFindDetail > 0) {
      failNextFindDetail--;
      throw StateError('模拟恢复读取再次中断');
    }
    return super.findDetail(missionId);
  }
}

/// 可注入“提交成功但响应丢失”的目标仓储。
class _FaultGoalRepository extends DriftGoalRepository {
  _FaultGoalRepository(super.database);

  bool loseUpdateGoalResponse = false;

  @override
  Future<void> updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    bool updateDesire = false,
    String? operationId,
  }) async {
    await super.updateGoal(
      expected,
      title: title,
      description: description,
      why: why,
      desireLevel: desireLevel,
      updateDesire: updateDesire,
      operationId: operationId,
    );
    if (loseUpdateGoalResponse) {
      loseUpdateGoalResponse = false;
      throw StateError('模拟目标更新成功后响应丢失');
    }
  }
}

void main() {
  final now = DateTime.utc(2026, 11, 11, 2);
  late AppDatabase db;
  late _FaultMissionRepository missionRepository;
  late _FaultGoalRepository goalRepository;
  late MissionService missions;
  late GoalService goals;
  late AssistantTools tools;
  late String missionId;
  late String goalId;
  final prepared = <String, PreparedToolCall>{};

  setUp(() async {
    prepared.clear();
    db = AppDatabase(executor: NativeDatabase.memory());
    missionRepository = _FaultMissionRepository(db, clock: () => now);
    missions = MissionService(missionRepository, clock: () => now);
    goalRepository = _FaultGoalRepository(db);
    goals = goalServiceForTest(goalRepository);
    tools = _buildTools(db, missions, goals, prepared);
    final creation = missions.prepareCreation(
      title: '回执校验任务',
      scheduledDate: '2026-11-11',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(creation);
    missionId = creation.mission.id;
    final goal = goals.prepareCreation(title: '回执校验目标');
    await goals.create(goal);
    goalId = goal.id;
  });

  tearDown(() async {
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  Future<ToolOutput> execute(String toolName, {String callId = 'call'}) async {
    final call = prepared[callId]!;
    final targetTool = const {
      'manageGoal',
      'manageGoalNode',
      'updateGoal',
      'updateGoalNode',
      'createGoal',
      'createGoalNode',
      'createGoalOutline',
    }.contains(toolName)
        ? 'goal'
        : const {
            'saveRecord',
            'setRecordOwnership',
            'useRecordAsMaterial',
            'updateRecord',
            'deleteRecord',
            'retryAnalysis',
          }.contains(toolName)
        ? 'record'
        : const {'saveMemory', 'manageMemory'}.contains(toolName)
        ? 'memory'
        : 'mission';
    return await tools.tools
        .singleWhere((tool) => tool.definition.name == targetTool)
        .execute(
          call.input,
          ToolContext(
            callId: callId,
            sessionId: 'session',
            cancellation: CancellationToken(),
          ),
        );
  }

  Future<ToolOutput> run(
    String toolName,
    Map<String, Object?> input, {
    String callId = 'call',
  }) async {
    final unified = switch (toolName) {
      'manageGoal' => {
        'method': 'delete',
        'goalId': input['goalId'],
        'mode': input['action'],
      },
      'updateGoal' => {'method': 'update', ...input},
      'updateGoalNode' => {'method': 'update', 'scope': 'node', ...input},
      'createGoal' => {'method': 'post', ...input},
      'createGoalNode' => {'method': 'post', 'scope': 'node', ...input},
      'createGoalOutline' => {'method': 'post', 'scope': 'outline', ...input},
      'createMission' => {'method': 'post', ...input},
      'retryMission' => {'method': 'post', 'scope': 'retry', ...input},
      'updateMission' => {'method': 'update', ...input},
      'rescheduleMission' => {'method': 'update', 'scope': 'schedule', ...input},
      'cancelMission' => {'method': 'delete', ...input},
      'executeMission' => {'method': 'post', 'scope': 'execution', ...input},
      'manageMissions' => {
        'method': 'delete',
        'scope': 'batch',
        'mode': input['action'],
        ...Map<String, Object?>.from(input)..remove('action'),
      },
      'completeHistory' => {'method': 'post', 'scope': 'history', ...input},
      'planMissions' => {'method': 'post', 'scope': 'plan', ...input},
      _ => input,
    };
    final targetTool = const {
      'manageGoal',
      'manageGoalNode',
      'updateGoal',
      'updateGoalNode',
      'createGoal',
      'createGoalNode',
      'createGoalOutline',
    }.contains(toolName)
        ? 'goal'
        : 'mission';
    prepared[callId] = await tools.prepare(targetTool, unified);
    return execute(toolName, callId: callId);
  }

  Future<String> seedMission(String title) async {
    final creation = missions.prepareCreation(
      title: title,
      scheduledDate: '2026-11-11',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(creation);
    return creation.mission.id;
  }

  test('目标放弃、恢复、永久删除及快照失效', () async {
    await run('manageGoal', {'goalId': goalId, 'action': 'dropped'});
    expect((await goals.reader.findById(goalId))!.status, GoalStatus.dropped);
    prepared['old'] = await tools.prepare('goal', {
      'method': 'delete',
      'goalId': goalId,
      'mode': 'delete',
    });
    await run('manageGoal', {'goalId': goalId, 'action': 'active'});
    await expectLater(
      execute('manageGoal', callId: 'old'),
      throwsA(isA<ToolRejected>()),
    );
    await run('manageGoal', {'goalId': goalId, 'action': 'delete'});
    expect(await goals.reader.findById(goalId), isNull);
  });

  test('相同身份相同请求重复执行幂等成功且不重复写', () async {
    final input = <String, Object?>{'missionId': missionId, 'title': '重复执行标题'};
    prepared['idem'] = await tools.prepare('mission', {
      'method': 'update',
      ...input,
    });
    final first = await execute('updateMission', callId: 'idem');
    final afterFirst = (await missions.findDetail(missionId: missionId))!;
    final second = await execute('updateMission', callId: 'idem');
    final afterSecond = (await missions.findDetail(missionId: missionId))!;

    expect(first.isError, isFalse);
    expect(second.isError, isFalse);
    expect(afterSecond.mission.title, '重复执行标题');
    expect(
      afterSecond.mission.updatedAt.millisecondsSinceEpoch,
      afterFirst.mission.updatedAt.millisecondsSinceEpoch,
    );
    expect(
      (await db.select(db.missionScheduleRevisions).get()).length,
      1,
      reason: '同一请求重试不应追加排期版本',
    );
  });

  test('相同身份不同请求内容拒绝且不报成功', () async {
    await run('updateMission', {
      'missionId': missionId,
      'title': '第一次内容',
    }, callId: 'same-id-different-content');

    await expectLater(
      run('updateMission', {
        'missionId': missionId,
        'title': '第二次内容',
      }, callId: 'same-id-different-content'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '第一次内容',
    );
  });

  test('相同身份先编辑任务A再编辑任务B拒绝且B不误报成功', () async {
    final otherMissionId = await seedMission('另一个任务');
    await run('updateMission', {
      'missionId': missionId,
      'title': '任务A已修改',
    }, callId: 'cross-mission');

    await expectLater(
      run('updateMission', {
        'missionId': otherMissionId,
        'title': '任务B不应成功',
      }, callId: 'cross-mission'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: otherMissionId))!.mission.title,
      '另一个任务',
    );
  });

  test('相同身份先更新目标再更新任务拒绝', () async {
    await run('updateGoal', {
      'goalId': goalId,
      'title': '目标已改名',
    }, callId: 'cross-tool');

    await expectLater(
      run('updateMission', {
        'missionId': missionId,
        'title': '任务不应成功',
      }, callId: 'cross-tool'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '回执校验任务',
    );
  });

  test('数据已提交但响应丢失时按权威状态判定成功', () async {
    missionRepository.loseEditResponse = true;
    final result = await run('updateMission', {
      'missionId': missionId,
      'title': '响应丢失但已提交',
    }, callId: 'lost-response');

    expect(result.isError, isFalse);
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '响应丢失但已提交',
    );
  });

  test('目标更新响应丢失时按回执和内容判定成功', () async {
    goalRepository.loseUpdateGoalResponse = true;
    final result = await run('updateGoal', {
      'goalId': goalId,
      'title': '目标响应丢失但已提交',
    }, callId: 'goal-lost-response');

    expect(result.isError, isFalse);
    expect((await goals.reader.findById(goalId))!.title, '目标响应丢失但已提交');
  });

  test('写入失败但存在历史回执拒绝', () async {
    final operationId = 'session:stale-receipt';
    await db
        .into(db.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: operationId,
            kind: 'mission_edit',
            fingerprint: 'historical',
            entityId: 'other-mission',
            resultJson: '{"ok":true}',
            createdAt: now.millisecondsSinceEpoch,
          ),
        );
    missionRepository.failEditBeforeWrite = true;

    await expectLater(
      run('updateMission', {
        'missionId': missionId,
        'title': '不应成功的标题',
      }, callId: 'stale-receipt'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '回执校验任务',
    );
  });

  test('写入成功后实体又被用户修改不得误报为本次成功', () async {
    missionRepository.loseEditResponse = true;
    missionRepository.afterEdit = () async {
      await db.customStatement('UPDATE missions SET title = ? WHERE id = ?', [
        '用户后来修改的标题',
        missionId,
      ]);
    };

    await expectLater(
      run('updateMission', {
        'missionId': missionId,
        'title': '助手本次提交的标题',
      }, callId: 'modified-after-commit'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '用户后来修改的标题',
    );
  });

  test('执行期间取消正确处理', () async {
    missionRepository.loseCancelResponse = true;
    final cancelled = await run('cancelMission', {
      'missionId': missionId,
    }, callId: 'cancel-lost-response');
    expect(cancelled.isError, isFalse);
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.cancelledAt,
      isNotNull,
    );

    final activeMissionId = await seedMission('用户已取消的任务');
    await missions.cancel(missionId: activeMissionId);
    await expectLater(
      run('updateMission', {
        'missionId': activeMissionId,
        'title': '取消后不应写入',
      }, callId: 'edit-cancelled'),
      throwsA(isA<ToolRejected>()),
    );
  });

  test('写前重读失败保持未知，不留回执，可按原请求重试', () async {
    prepared['before'] = await tools.prepare('mission', {
      'method': 'update',
      'missionId': missionId,
      'title': '写前读取失败',
    });
    missionRepository.failNextFindDetail = 1;
    await expectLater(
      execute('updateMission', callId: 'before'),
      throwsA(isA<StateError>()),
    );
    expect(
      await missions.reader.findOperationReceipt('session:before'),
      isNull,
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '回执校验任务',
    );
    expect((await execute('updateMission', callId: 'before')).isError, isFalse);
  });

  test('恢复过程再次中断时不误报且下次可以恢复', () async {
    prepared['recovery-interrupted'] = await tools.prepare('mission', {
      'method': 'update',
      'missionId': missionId,
      'title': '恢复中断标题',
    });
    missionRepository.loseEditResponse = true;
    missionRepository.afterEdit = () async {
      missionRepository.failNextFindDetail = 1;
    };

    await expectLater(
      execute('updateMission', callId: 'recovery-interrupted'),
      throwsA(isA<StateError>()),
    );

    expect(
      await missions.reader.findOperationReceipt(
        'session:recovery-interrupted',
      ),
      isNotNull,
    );
    final recovered = await execute(
      'updateMission',
      callId: 'recovery-interrupted',
    );
    expect(recovered.isError, isFalse);
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      '恢复中断标题',
    );
  });

  test('重启后恢复未完成调用按权威状态判定', () async {
    const createKey = 'session:restart-create';
    final request = missions.prepareCreation(
      title: '重启前已创建',
      scheduledDate: '2026-11-12',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      requestId: createKey,
    );
    await missions.createPrepared(request);
    final restarted = _buildTools(db, missions, goals, prepared);

    final recovered = await restarted.recoverOutcome(
      toolName: 'createMission',
      idempotencyKey: createKey,
      input: const {
        'title': '重启前已创建',
        'scheduledDate': '2026-11-12',
        'plannedMinutes': 30,
      },
    );
    expect(recovered, isNotNull);
    expect(recovered!.isError, isFalse);

    final mismatch = await restarted.recoverOutcome(
      toolName: 'createMission',
      idempotencyKey: createKey,
      input: const {
        'title': '与已保存内容不同',
        'scheduledDate': '2026-11-12',
        'plannedMinutes': 30,
      },
    );
    expect(mismatch, isNull);
  });

  test('createMission同id已存在但内容不同时不报已创建', () async {
    const callId = 'create-same-id';
    await run('createMission', {
      'title': '首次创建的任务',
      'scheduledDate': '2026-11-12',
      'plannedMinutes': 30,
    }, callId: callId);

    await expectLater(
      run('createMission', {
        'title': '同身份不同内容的任务',
        'scheduledDate': '2026-11-12',
        'plannedMinutes': 30,
      }, callId: callId),
      throwsA(isA<ToolRejected>()),
    );
  });

  test('retryMission同id已存在但内容不同时不报已创建', () async {
    final source = missions.prepareCreation(
      title: '需要再次尝试的来源',
      scheduledDate: '2026-11-11',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(source);
    await missions.cancel(missionId: source.mission.id);
    final sourceMissionId = source.mission.id;

    const callId = 'retry-same-id';
    await run('retryMission', {
      'missionId': sourceMissionId,
      'scheduledDate': '2026-11-12',
      'plannedMinutes': 30,
      'title': '首次尝试任务',
    }, callId: callId);

    await expectLater(
      run('retryMission', {
        'missionId': sourceMissionId,
        'scheduledDate': '2026-11-12',
        'plannedMinutes': 30,
        'title': '同身份不同内容的尝试',
      }, callId: callId),
      throwsA(isA<ToolRejected>()),
    );
  });
}

AssistantTools _buildTools(
  AppDatabase db,
  MissionService missions,
  GoalService goals,
  Map<String, PreparedToolCall> prepared,
) => AssistantTools(
  unifiedReader: DriftUnifiedReader(db),
  missions: missions,
  goals: goals,
  resolveCall: (callId) => prepared[callId]!,
  clock: () => DateTime.utc(2026, 11, 11, 2),
);
