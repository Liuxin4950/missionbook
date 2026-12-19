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

import '../../support/service_fixtures.dart';

void main() {
  final now = DateTime.utc(2026, 11, 11, 2);
  late AppDatabase db;
  late DriftMissionRepository missionRepository;
  late DriftGoalRepository goalRepository;
  late MissionService missions;
  late GoalService goals;
  late AssistantTools tools;
  late String missionId;

  final prepared = <String, PreparedToolCall>{};

  setUp(() async {
    prepared.clear();
    db = AppDatabase(executor: NativeDatabase.memory());
    missionRepository = DriftMissionRepository(db, clock: () => now);
    missions = MissionService(missionRepository, clock: () => now);
    goalRepository = DriftGoalRepository(db);
    goals = goalServiceForTest(goalRepository);
    tools = _buildTools(db, missions, goals, prepared);
    final creation = missions.prepareCreation(
      title: '回执校验任务',
      notes: '原备注',
      scheduledDate: '2026-11-11',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(creation);
    missionId = creation.mission.id;
  });

  tearDown(() async {
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  Future<ToolOutput> execute(String toolName, {String callId = 'call'}) async {
    final call = prepared[callId]!;
    return await tools.tools
        .singleWhere((tool) => tool.definition.name == 'mission')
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
      'updateMission' => {'method': 'update', ...input},
      'rescheduleMission' => {'method': 'update', 'scope': 'schedule', ...input},
      _ => input,
    };
    prepared[callId] = await tools.prepare('mission', unified);
    return execute('mission', callId: callId);
  }

  test('助手只改标题应保留备注，空字符串明确清空', () async {
    await run('updateMission', {'missionId': missionId, 'title': '明天开会'});
    expect(
      (await missions.findDetail(missionId: missionId))!.executionPlan.notes,
      '原备注',
    );
    await run('updateMission', {
      'missionId': missionId,
      'notes': '',
    }, callId: 'clear');
    expect(
      (await missions.findDetail(missionId: missionId))!.executionPlan.notes,
      isNull,
    );
  });
  test('旧回执与当前状态碰巧一致，禁止当作本次成功', () async {
    await run('updateMission', {
      'missionId': missionId,
      'title': 'X',
    }, callId: 'old');
    await run('updateMission', {
      'missionId': missionId,
      'title': 'Y',
    }, callId: 'new');
    await expectLater(
      run('updateMission', {
        'missionId': missionId,
        'title': 'Y',
      }, callId: 'old'),
      throwsA(isA<ToolRejected>()),
    );
  });
  test('重启不能用当前值证明旧回执的请求', () async {
    await run('updateMission', {
      'missionId': missionId,
      'title': 'X',
    }, callId: 'old');
    await run('updateMission', {
      'missionId': missionId,
      'title': 'Y',
    }, callId: 'new');
    final recovered = await tools.recoverOutcome(
      toolName: 'updateMission',
      idempotencyKey: 'session:old',
      input: prepared['new']!.input,
    );
    expect(recovered, isNull);
  });
  test('授权后另一入口改了标题，拒绝旧快照', () async {
    prepared['old'] = await tools.prepare('mission', {
      'method': 'update',
      'missionId': missionId,
      'notes': '我的修改',
    });
    await run('updateMission', {
      'missionId': missionId,
      'title': 'Y',
    }, callId: 'new');
    await expectLater(
      execute('updateMission', callId: 'old'),
      throwsA(isA<ToolRejected>()),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.mission.title,
      'Y',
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
