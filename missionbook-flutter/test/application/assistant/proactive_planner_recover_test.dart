import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/proactive_planner.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  final now = DateTime.utc(2026, 10, 29, 4, 30);

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
  });

  tearDown(() async {
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  ProactiveInboxItem recoverItem(String missionId) => ProactiveInboxItem(
    id: 'item',
    kind: ProactiveInboxKind.recover,
    missionId: missionId,
    goalId: null,
    analysisVersion: 1,
    dedupeKey: 'dedupe',
    status: ProactiveInboxStatus.generating,
    question: null,
    quickRepliesJson: null,
    draftPlanJson: null,
    error: null,
    attempts: 1,
    availableAt: 0,
    createdAt: 0,
    updatedAt: 0,
    expiresAt: null,
    consumedAt: null,
  );

  Future<MissionDetail> unfinishedMission() async {
    final request = missions.prepareCreation(
      title: '未完成的任务',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 45,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.pause),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: UserReportedResult.notCompleted,
        userReasonText: '时间不足',
      ),
    );
    return (await missions.findDetail(missionId: request.mission.id))!;
  }

  test('recover 注入专注、失败、材料与只读记忆', () async {
    final detail = await unfinishedMission();
    final prompts = <String>[];
    String? memoryGoalId;
    final planner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async {
        prompts.add(prompt);
        return '{"question":"这次只专注了很短时间，是步骤太大吗？",'
            '"quickReplies":["拆成 15 分钟第一步","换个时间再试"]}';
      },
      clock: () => now,
      memoryContext: (goalId) async {
        memoryGoalId = goalId;
        return '上次同类任务也在开头卡住';
      },
    );

    final result = await planner.generate(recoverItem(detail.mission.id));

    expect(result.quickReplies, hasLength(2));
    final prompt = prompts.single;
    expect(prompt, contains('"plannedDurationMinutes":45'));
    expect(prompt, contains('"actualFocusMinutes"'));
    expect(prompt, contains('"failures"'));
    expect(prompt, contains('时间不足'));
    expect(prompt, contains('"evidenceDeadlineAt"'));
    expect(prompt, contains('上次同类任务也在开头卡住'));
    expect(prompt, contains('禁止泛泛安慰'));
    expect(prompt, contains('2–3 个具体、可执行的恢复动作'));
    expect(memoryGoalId, isNull, reason: '独立任务没有目标也允许读取全量记忆摘要');
  });

  test('无 START 的跨日任务明确保留完成状态未知并按排期时区取今天', () async {
    final request = missions.prepareCreation(
      title: '尚未开始的独立任务',
      scheduledDate: '2026-10-28',
      timeZone: 'America/Los_Angeles',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    final prompts = <String>[];
    var modelResponse = '{"decision":"none","question":"","quickReplies":[]}';
    final planner = ProactivePlanner(
      missions: missions,
      goals: goals,
      unifiedReader: DriftUnifiedReader(db),
      model: (prompt, {bool json = false}) async {
        prompts.add(prompt);
        return modelResponse;
      },
      clock: () => now,
    );

    final identity = FlexibleFollowUpIdentity(
      missionId: request.mission.id,
      scheduleId: (await missions.findDetail(
        missionId: request.mission.id,
      ))!.schedule.id,
      stage: FlexibleFollowUpStage.evening,
    );
    final item = ProactiveInboxItem(
      id: identity.id,
      kind: ProactiveInboxKind.recover,
      missionId: request.mission.id,
      goalId: null,
      analysisVersion: 1,
      dedupeKey: identity.id,
      status: ProactiveInboxStatus.generating,
      question: null,
      quickRepliesJson: null,
      draftPlanJson: null,
      error: null,
      attempts: 1,
      availableAt: 0,
      createdAt: 0,
      updatedAt: 0,
      expiresAt: null,
      consumedAt: null,
    );
    final result = await planner.generate(item);

    expect(prompts, hasLength(1));
    expect(prompts.single, contains('2026-10-28'));
    expect(prompts.single, contains('无开始记录不代表任务未完成'));
    expect(prompts.single, contains('快捷选项必须包含'));
    expect(result.isNoAction, isFalse);
    expect(result.quickReplies, contains('已完成，补记记录'));
    expect(result.quickReplies, contains('尚未完成，重新安排'));

    modelResponse =
        '{"question":"你没有完成任务，为什么？",'
        '"quickReplies":["继续做","稍后"]}';
    final guardedResult = await planner.generate(item);
    expect(guardedResult.question, '这项任务原定今天完成，但我没有开始或完成记录。你今天已经做完了吗？');
    expect(guardedResult.quickReplies, ['已完成，补记记录', '尚未完成，重新安排', '继续做']);
  });
}
