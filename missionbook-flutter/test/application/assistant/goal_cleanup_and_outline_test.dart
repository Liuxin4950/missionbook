import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_permission.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_factory.dart';
import 'package:mission_book/application/assistant/assistant_tools.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import '../../support/service_fixtures.dart';
import 'package:timezone/data/latest.dart' as tz;

void main() {
  setUpAll(tz.initializeTimeZones);

  late AppDatabase db;
  late GoalService goals;
  late MissionService missions;
  late RecordService records;
  late DriftUnifiedReader reader;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 10, 25, 2); // 上海 10:00
    db = AppDatabase(executor: NativeDatabase.memory());
    final missionRepo = DriftMissionRepository(db, clock: () => now);
    final goalRepo = DriftGoalRepository(db);
    final recordRepo = DriftRecordRepository(db);
    missions = MissionService(missionRepo, clock: () => now);
    goals = goalServiceForTest(goalRepo);
    records = RecordService(recordRepo, missions);
    reader = DriftUnifiedReader(db);
  });

  tearDown(() async {
    await missions.dispose();
    await db.close();
  });

  test('全部注册写工具均在 _knownWriteTools 中且完全授权放行', () {
    final knowledge = DriftAssistantKnowledgeRepository(db);
    addTearDown(knowledge.close);
    final factory = AssistantToolFactory(
      unifiedReader: reader,
      missions: missions,
      goals: goals,
      records: records,
      knowledge: AssistantKnowledgeService(knowledge),
      analysis: DriftAnalysisStore(db),
    );
    final tools = factory.bind(
      persona: () => const AssistantPersona(),
      readPersonaHistory: () async => const [],
      savePersona: (_, {String source = 'assistant'}) async {},
      resolveCall: (_) => PreparedToolCall(const {}),
      userStatement: () => '确认',
      userMessageId: () => 'u1',
      analyze: (p, {imageKey, mime, json = false}) async => '',
    );
    final writeTools = tools.tools.where((t) => !t.readOnly).toList();
    expect(writeTools, isNotEmpty);
    for (final tool in writeTools) {
      final name = tool.definition.name;
      final input = switch (name) {
        'planMissions' => {'intent': 'EXECUTE', 'executionBasis': '确认'},
        'inspectPlanningPage' || 'delegatePlanningFile' => {
          'executionBasis': '确认',
        },
        _ => const <String, Object?>{},
      };
      final decision = decideAssistantToolPermission(
        toolName: name,
        isWrite: true,
        input: input,
        permissionMode: AssistantPermissionMode.full,
        planningStrategy: AssistantPlanningStrategy.collaborate,
        planningAuthorization: null,
        entryPoint: AssistantToolEntryPoint.chat,
        userMessageText: '确认',
      );
      expect(
        decision.outcome,
        AssistantPermissionOutcome.allow,
        reason: '$name reason=${decision.reasonCode}',
      );
    }
  });

  test('四级目标清理样本：5 节点、20 已完成、10 未来任务与跨目标共用材料', () async {
    Future<Goal> makeGoal(String title) async {
      final g = goals.prepareCreation(title: title);
      await goals.create(g);
      return g;
    }

    final targetGoal = await makeGoal('目标甲');
    final otherGoal = await makeGoal('目标乙');

    final nodes = <GoalNode>[];
    for (var i = 1; i <= 5; i++) {
      final n = goals.prepareNodeCreation(
        goalId: targetGoal.id,
        title: '节点$i',
      );
      await goals.createNode(n);
      nodes.add((await goals.reader.findNodes(targetGoal.id)).last);
    }

    // 20 个已完成任务 + 10 个未来未开始任务
    for (var i = 1; i <= 20; i++) {
      final m = missions.prepareCreation(
        title: '历史$i',
        scheduledDate: '2026-10-20',
        timeZone: 'Asia/Shanghai',
        timePolicy: TimePolicy.flexible,
        plannedDurationMinutes: 20,
        ownership: MissionOwnership(
          goalId: targetGoal.id,
          goalNodeId: nodes[i % 5].id,
        ),
      );
      await missions.createPrepared(m);
      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: m.mission.id))!,
          type: ExecutionEventType.start,
        ),
      );
      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: m.mission.id))!,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
    }
    for (var i = 1; i <= 10; i++) {
      final m = missions.prepareCreation(
        title: '未来$i',
        scheduledDate: '2026-11-01',
        timeZone: 'Asia/Shanghai',
        timePolicy: TimePolicy.flexible,
        plannedDurationMinutes: 25,
        ownership: MissionOwnership(
          goalId: targetGoal.id,
          goalNodeId: nodes[i % 5].id,
        ),
      );
      await missions.createPrepared(m);
    }

    // 归档 -> AI getGoal 可见 ARCHIVED -> 恢复
    final archiveDraft = await goals.prepareMaintenance(
      targetGoal.id,
      GoalMaintenanceAction.archive,
      now,
    );
    await goals.applyMaintenance(archiveDraft, missions);
    final archivedView = await reader.getGoal(goal: targetGoal.id);
    expect((archivedView['goal'] as Map)['status'], 'ARCHIVED');

    // 重复归档拒绝
    await expectLater(
      goals.prepareMaintenance(targetGoal.id, GoalMaintenanceAction.archive, now),
      throwsStateError,
    );

    final restoreDraft = await goals.prepareMaintenance(
      targetGoal.id,
      GoalMaintenanceAction.restore,
      now,
    );
    await goals.applyMaintenance(restoreDraft, missions);
    expect(
      (await goals.reader.findById(targetGoal.id))!.status,
      GoalStatus.active,
    );

    // 构造跨目标共用材料记录
    final otherMission = missions.prepareCreation(
      title: '乙任务',
      scheduledDate: '2026-10-26',
      timeZone: 'Asia/Shanghai',
      timePolicy: TimePolicy.flexible,
      plannedDurationMinutes: 20,
      ownership: MissionOwnership(goalId: otherGoal.id),
    );
    await missions.createPrepared(otherMission);
    const sharedRec = RecordDraft(
      id: 'shared-rec-1',
      type: ContentType.text,
      source: ContentSource.user,
      content: '共用笔记',
    );
    await records.save(sharedRec, goalId: targetGoal.id);
    await records.useAsMaterial(sharedRec.id, otherMission.mission.id);

    // 验证 detach 预览保留 30 项
    final detachDraft = await goals.prepareMaintenance(
      targetGoal.id,
      GoalMaintenanceAction.detach,
      now,
    );
    expect(detachDraft.counts['nodes'], 5);
    expect(detachDraft.counts['tasksDeleted'], 0);
    expect(detachDraft.counts['tasksKept'], 30);

    // 验证 deleteFuture 预览删除 10 项保留 20 项
    final futureDraft = await goals.prepareMaintenance(
      targetGoal.id,
      GoalMaintenanceAction.deleteFuture,
      now,
    );
    expect(futureDraft.counts['tasksDeleted'], 10);
    expect(futureDraft.counts['tasksKept'], 20);
    expect(futureDraft.counts['future'], 10);

    // 执行 purge：专属任务清零，跨目标共用记录保留
    final purgeDraft = await goals.prepareMaintenance(
      targetGoal.id,
      GoalMaintenanceAction.purge,
      now,
    );
    expect(purgeDraft.counts['tasksDeleted'], 30);
    expect(purgeDraft.counts['recordsKept'], 1);
    expect(goalMaintenanceDescription(purgeDraft), contains('受其他目标引用的共用材料会被保护'));

    await goals.applyMaintenance(purgeDraft, missions);
    expect(await goals.reader.findById(targetGoal.id), isNull);
    expect(await missions.reader.findForGoal(targetGoal.id), isEmpty);
    expect(
      (await records.reader.readRecords(id: sharedRec.id)).items,
      hasLength(1),
    );
  });

  test('createGoalOutline 返回临时 key 与真实 goalNodeId 映射', () async {
    final outline = goals.prepareOutlineImport(
      const GoalOutlineImport(
        title: '高数复习',
        nodes: [
          GoalImportNode(
            key: 'ch1',
            title: '极限',
            children: [GoalImportNode(key: 'ch1-1', title: '洛必达法则')],
          ),
        ],
        nodeCount: 2,
      ),
      requestId: 'req-outline-1',
    );
    await goals.importOutline(outline);
    expect(outline.nodes, hasLength(2));
    expect(outline.outlineKeysByNodeId[outline.nodes[0].id], (
      key: 'ch1',
      parentKey: null,
    ));
    expect(outline.outlineKeysByNodeId[outline.nodes[1].id], (
      key: 'ch1-1',
      parentKey: 'ch1',
    ));
  });
}
