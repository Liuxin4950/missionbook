import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/application/web/web_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/data/web/web_settings_store.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/record_entities.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

/// 已提交但应答丢失；用于构造真实的“未知结果”，再从回执核对。
class _PostCommitFailureRepository extends DriftRecordRepository {
  _PostCommitFailureRepository(super.db);

  @override
  Future<void> updateOwnership(
    String id, {
    String? goalId,
    String? nodeId,
    String? operationId,
  }) async {
    await super.updateOwnership(
      id,
      goalId: goalId,
      nodeId: nodeId,
      operationId: operationId,
    );
    throw StateError('模拟提交成功后的应答异常');
  }
}

/// 统计回执读取次数，用来区分“只核对一次”和“重复核对”。
class _CountingMissionRepository extends DriftMissionRepository {
  _CountingMissionRepository(super.database);

  int receiptReads = 0;

  @override
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId) {
    receiptReads++;
    return super.findOperationReceipt(operationId);
  }
}

void main() {
  late AppDatabase db;
  late _CountingMissionRepository missionRepository;
  late MissionService missions;
  late GoalService goals;
  late RecordService records;
  AssistantController? assistant;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missionRepository = _CountingMissionRepository(db);
    missions = MissionService(missionRepository);
    goals = goalServiceForTest(DriftGoalRepository(db));
    records = RecordService(_PostCommitFailureRepository(db), missions);
  });

  tearDown(() async {
    await assistant?.close();
    assistant = null;
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  Future<AssistantController> createController(
    ScriptedModel model, {
    AssistantPermissionMode permissionMode = AssistantPermissionMode.full,
  }) async {
    final knowledge = DriftAssistantKnowledgeRepository(db);
    addTearDown(knowledge.close);
    final result = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore()
        ..permissionMode = permissionMode,
      missions: missions,
      goals: goals,
      records: records,
      knowledge: AssistantKnowledgeService(knowledge),
      analysis: DriftAnalysisStore(db),
      web: WebService(
        settings: const SecureWebSettings(),
        quota: DriftSearchQuota(db),
        fetchClient: () => throw StateError('本测试不出网'),
      ),
      modelOverrides: {'deepseek-chat': model},
    );
    assistant = result;
    await result.initialize();
    await result.startNewSession();
    return result;
  }

  Future<void> seedRecord() => records.save(
    const RecordDraft(
      id: 'record',
      type: ContentType.text,
      source: ContentSource.user,
      content: '操作去重测试记录',
    ),
  );

  test('同一 callId 并发核对未知结果只执行一次', () async {
    await seedRecord();
    final goal = goals.prepareCreation(title: '去重测试目标');
    await goals.create(goal);
    final model = ScriptedModel([
      (_) => toolResponse('committed-record', 'record', {
        'method': 'update',
        'scope': 'ownership',
        'recordId': 'record',
        'goalId': goal.id,
      }),
    ]);
    final ai = await createController(model);
    await ai.send('设置记录归属');

    expect(ai.needsOutcomeResolution, true);
    final before = missionRepository.receiptReads;
    // 不 await 第一条，模拟用户连续两次点击“核对结果”。
    final first = ai.resolveUnknownOutcome('committed-record');
    final second = ai.resolveUnknownOutcome('committed-record');
    await Future.wait([first, second]);

    expect(
      missionRepository.receiptReads - before,
      1,
      reason: '第二次进入应立即返回，不再查询回执',
    );
    expect(ai.needsOutcomeResolution, false);
    expect(ai.operations.single.status, AssistantOperationStatus.succeeded);
  });

  test('等待确认的写操作被取消时，等待方拿到 deny(已取消)', () async {
    await seedRecord();
    final model = ScriptedModel([(_) => textResponse('不会被调用')]);
    final ai = await createController(
      model,
      permissionMode: AssistantPermissionMode.relaxed,
    );
    final token = CancellationToken();
    final tool = ToolDefinition(
      name: 'setRecordOwnership',
      description: '设置记录归属',
      inputSchema: {
        'type': 'object',
        'properties': {
          'recordId': {'type': 'string'},
        },
      },
    );
    final call = ToolCallBlock(
      id: 'pending-call',
      name: 'setRecordOwnership',
      input: const {'recordId': 'record'},
    );
    final authorization = ai.authorizeToolCallForTesting(tool, call, token);

    Future<ToolDecision>? waiting;
    for (var attempt = 0; attempt < 200 && waiting == null; attempt++) {
      waiting = ai.pendingDecision('pending-call');
      if (waiting == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    expect(waiting, isNotNull, reason: '写操作应进入等待确认');
    expect(
      ai.operations.single.status,
      AssistantOperationStatus.waitingConfirmation,
    );

    token.cancel();
    await expectLater(authorization, throwsA(isA<AgentCancelled>()));

    final decision = await waiting!.timeout(const Duration(seconds: 2));
    expect(decision.allowed, false);
    expect(decision.reason, '已取消');
    expect(ai.operations.single.status, AssistantOperationStatus.cancelled);
    expect(ai.pendingDecision('pending-call'), isNull);
  });
}
