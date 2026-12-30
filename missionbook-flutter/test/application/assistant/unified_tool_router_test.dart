import 'dart:convert';
import 'package:mission_book/application/assistant/assistant_tools.dart'
    show PreparedToolCall;

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_factory.dart';
import 'package:mission_book/application/assistant/assistant_tool_router.dart';
import 'package:mission_book/application/assistant/planning_skills.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/application/usage/app_usage_service.dart';
import 'package:mission_book/application/web/web_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/application/memory/assistant_knowledge_service.dart';
import 'package:mission_book/data/repositories/drift_assistant_knowledge_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/presentation/assistant/operations/assistant_operation_card.dart';

import '../../support/service_fixtures.dart';

void main() {
  test('全能力启用下工具总数收敛为 9 个且按参数动态区分读写', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final missions = MissionService(DriftMissionRepository(db));
    final goals = goalServiceForTest(DriftGoalRepository(db));
    final records = RecordService(DriftRecordRepository(db), missions);
    final analysis = DriftAnalysisStore(db);
    final web = _FakeWebService();
    final usage = _FakeUsageService();
    addTearDown(missions.dispose);
    addTearDown(goals.dispose);

    final knowledge = DriftAssistantKnowledgeRepository(db);
    addTearDown(knowledge.close);
    final factory = AssistantToolFactory(
      unifiedReader: DriftUnifiedReader(db),
      missions: missions,
      goals: goals,
      records: records,
      knowledge: AssistantKnowledgeService(knowledge),
      analysis: analysis,
      web: web,
      usage: usage,
    );
    final bound = factory.bind(
      builtinSkills: planningSkills(hasContextTools: true),
      library: _FakeLibrary(),
      planningVision: (_, _, _) async => 'ok',
      planningDelegate: (_, _, _, _, _, _) async => {'ok': true},
      persona: () => const AssistantPersona(),
      readPersonaHistory: () async => const [],
      savePersona: (_, {source = 'settings'}) async {},
      resolveCall: (_) => throw StateError('unused'),
      userStatement: () => '',
      userMessageId: () => null,
      analyze: (_, {imageKey, mime, json = false}) async => '',
    );
    final allTools = bound.tools;
    final names = allTools.map((t) => t.definition.name).toSet();

    expect(allTools, hasLength(9));
    expect(names, equals(unifiedToolNames));

    final schemaBytes = utf8
        .encode(
          jsonEncode([
            for (final t in allTools)
              {
                'name': t.definition.name,
                'description': t.definition.description,
                'inputSchema': t.definition.inputSchema,
              },
          ]),
        )
        .length;
    expect(schemaBytes, lessThan(25000));

    // 动态只读与写入判定
    expect(bound.isWriteTool('goal', {'method': 'get'}), isFalse);
    expect(bound.isWriteTool('goal', {'method': 'post', 'title': 'x'}), isTrue);
    expect(
      bound.isWriteTool('goal', {'method': 'delete', 'goalId': 'g1'}),
      isTrue,
    );
    expect(
      bound.isWriteTool('mission', {'method': 'get', 'scope': 'schedule'}),
      isFalse,
    );
    expect(
      bound.isWriteTool('mission', {
        'method': 'post',
        'scope': 'plan',
        'items': [],
      }),
      isTrue,
    );
    expect(bound.isWriteTool('record', {'method': 'get'}), isFalse);
    expect(
      bound.isWriteTool('record', {'method': 'delete', 'recordId': 'r1'}),
      isTrue,
    );
    expect(bound.isWriteTool('memory', {'method': 'get'}), isFalse);
    expect(
      bound.isWriteTool('memory', {
        'method': 'post',
        'title': '个人偏好',
        'content': 'a',
        'basis': 'a',
      }),
      isTrue,
    );
    expect(
      bound.isWriteTool('library', {'method': 'get', 'scope': 'list'}),
      isFalse,
    );
    expect(
      bound.isWriteTool('library', {
        'method': 'post',
        'scope': 'processPage',
        'fileId': 'f1',
        'page': 1,
      }),
      isFalse,
    );
    expect(
      bound.isWriteTool('library', {
        'method': 'post',
        'scope': 'inspectPage',
        'fileId': 'f1',
        'page': 1,
        'question': 'q',
        'executionBasis': 'b',
      }),
      isTrue,
    );
    expect(
      bound.isWriteTool('library', {
        'method': 'post',
        'scope': 'delegate',
        'fileId': 'f1',
        'offset': 0,
        'request': 'r',
        'executionBasis': 'b',
      }),
      isTrue,
    );
    expect(
      bound.isWriteTool('library', {
        'method': 'delete',
        'fileId': 'f1',
        'name': 'a.pdf',
      }),
      isTrue,
    );
    expect(bound.isWriteTool('persona', {'method': 'get'}), isFalse);
    expect(
      bound.isWriteTool('persona', {'method': 'update', 'name': '新名'}),
      isTrue,
    );
    expect(bound.isWriteTool('web', {'method': 'get', 'query': 'q'}), isFalse);
    expect(bound.isWriteTool('usage', {'method': 'get'}), isFalse);
  });

  test('library(get, info) 按需建立文本索引并传递取消令牌', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final missions = MissionService(DriftMissionRepository(db));
    final goals = goalServiceForTest(DriftGoalRepository(db));
    addTearDown(missions.dispose);
    addTearDown(goals.dispose);
    final library = _RecordingLibrary();
    final knowledge = DriftAssistantKnowledgeRepository(db);
    addTearDown(knowledge.close);
    final factory = AssistantToolFactory(
      unifiedReader: DriftUnifiedReader(db),
      missions: missions,
      goals: goals,
      records: RecordService(DriftRecordRepository(db), missions),
      knowledge: AssistantKnowledgeService(knowledge),
      analysis: DriftAnalysisStore(db),
      web: _FakeWebService(),
      usage: _FakeUsageService(),
    );
    final bound = factory.bind(
      library: library,
      planningVision: (_, _, _) async => 'ok',
      planningDelegate: (_, _, _, _, _, _) async => {'ok': true},
      persona: () => const AssistantPersona(),
      readPersonaHistory: () async => const [],
      savePersona: (_, {source = 'settings'}) async {},
      resolveCall: (_) => PreparedToolCall({}),
      userStatement: () => '',
      userMessageId: () => null,
      analyze: (_, {imageKey, mime, json = false}) async => '',
    );
    final tool = bound.tools.firstWhere((t) => t.definition.name == 'library');
    final token = CancellationToken();
    final output = await tool.execute({
      'method': 'get',
      'scope': 'info',
      'fileId': 'f1',
    }, ToolContext(callId: 'c1', sessionId: 's1', cancellation: token));
    expect(output.isError, isFalse);
    expect(output.text, contains('"parts":2'));
    expect(library.ensureIndex, isTrue);
    expect(library.token, same(token));
    expect(tool.maxOutputBytes, 512 * 1024);
    expect(jsonDecode(output.text), isNot(contains('outline')));
    final results = await Future.wait([
      for (final call in ['c2', 'c3'])
        Future.sync(
          () => tool.execute({
            'method': 'get',
            'scope': 'info',
            'fileId': 'f1',
          }, ToolContext(callId: call, sessionId: 's1', cancellation: token)),
        ),
    ]);
    expect(library.calls, 2);
    expect(results.last.text, contains('repeatHint'));
    final outline = resolveToolCall('library', {
      'method': 'get',
      'scope': 'outline',
      'fileId': 'f1',
      'offset': 200,
      'limit': 25,
    });
    expect(outline.readOnly, true);
    expect(outline.input['offset'], 200);
    final persona = bound.tools.firstWhere(
      (t) => t.definition.name == 'persona',
    );
    final saved = await persona.execute({
      'method': 'update',
      'rolePrompt': '认真校对文字',
    }, ToolContext(callId: 'role', sessionId: 's1', cancellation: token));
    final receipt = jsonDecode(saved.text);
    expect(receipt['values'], {'rolePrompt': '认真校对文字'});
    expect(receipt['effective'], 'next_turn');
  });

  test('library 新增 append/replace/read 自主读量参数路由与三档权限边界', () {
    final readCall = resolveToolCall('library', {
      'method': 'get',
      'scope': 'read',
      'fileId': 'f1',
      'startLine': 10,
      'endLine': 80,
      'startChar': 0,
      'maxChars': 90000,
      'limit': 20,
    });
    expect(readCall.legacyName, 'readPlanningFile');
    expect(readCall.readOnly, isTrue);
    expect(readCall.input['maxChars'], 90000);
    expect(readCall.input['startLine'], 10);
    expect(readCall.input['endLine'], 80);
    expect(readCall.input['limit'], 20);

    final createEmpty = resolveToolCall('library', {
      'method': 'post',
      'scope': 'create',
      'name': 'novel.txt',
      'content': '',
      'overwrite': true,
    });
    expect(createEmpty.legacyName, 'createPlanningFile');
    expect(createEmpty.readOnly, isFalse);
    expect(createEmpty.input['content'], '');
    expect(createEmpty.input['overwrite'], isTrue);

    final appendCall = resolveToolCall('library', {
      'method': 'update',
      'scope': 'append',
      'fileId': 'f1',
      'content': '第一章 正文',
    });
    expect(appendCall.legacyName, 'appendPlanningFile');
    expect(appendCall.readOnly, isFalse);

    final replaceCall = resolveToolCall('library', {
      'method': 'update',
      'scope': 'replace',
      'fileId': 'f1',
      'oldText': '旧词',
      'newText': '新词',
    });
    expect(replaceCall.legacyName, 'replacePlanningFile');
    expect(replaceCall.readOnly, isFalse);

    AssistantPermissionDecision decide(
      AssistantPermissionMode mode,
      Map<String, Object?> input,
    ) => decideAssistantToolPermission(
      toolName: 'library',
      isWrite: true,
      input: input,
      permissionMode: mode,
      planningStrategy: AssistantPlanningStrategy.collaborate,
      planningAuthorization: null,
      entryPoint: AssistantToolEntryPoint.chat,
    );
    expect(
      decide(AssistantPermissionMode.relaxed, {
        'method': 'update',
        'scope': 'append',
        'fileId': 'f1',
        'content': '章节',
      }).outcome,
      AssistantPermissionOutcome.confirm,
    );
    expect(
      decide(AssistantPermissionMode.full, {
        'method': 'update',
        'scope': 'append',
        'fileId': 'f1',
        'content': '章节',
      }).outcome,
      AssistantPermissionOutcome.allow,
    );
    expect(
      decide(AssistantPermissionMode.full, {
        'method': 'update',
        'scope': 'replace',
        'fileId': 'f1',
        'oldText': 'a',
        'newText': 'b',
      }).outcome,
      AssistantPermissionOutcome.allow,
    );
  });

  test('统一资源工具在三档权限下保持与规范动作一致的授权边界', () {
    AssistantPermissionDecision decide(
      String tool,
      Map<String, Object?> input, {
      required AssistantPermissionMode mode,
      required bool isWrite,
      String userText = '',
    }) => decideAssistantToolPermission(
      toolName: tool,
      isWrite: isWrite,
      input: input,
      permissionMode: mode,
      planningStrategy: AssistantPlanningStrategy.collaborate,
      planningAuthorization: null,
      entryPoint: AssistantToolEntryPoint.chat,
      userMessageText: userText,
    );

    // standard 询问档：读也确认
    expect(
      decide(
        'goal',
        {'method': 'get'},
        mode: AssistantPermissionMode.standard,
        isWrite: false,
      ).outcome,
      AssistantPermissionOutcome.confirm,
    );
    // relaxed 自动档：读放行、写确认
    expect(
      decide(
        'goal',
        {'method': 'get'},
        mode: AssistantPermissionMode.relaxed,
        isWrite: false,
      ).outcome,
      AssistantPermissionOutcome.allow,
    );
    expect(
      decide(
        'goal',
        {'method': 'post', 'title': 'A'},
        mode: AssistantPermissionMode.relaxed,
        isWrite: true,
      ).outcome,
      AssistantPermissionOutcome.confirm,
    );
    // full 完全档：常规写直接放行
    expect(
      decide(
        'record',
        {'method': 'delete', 'recordId': 'r1'},
        mode: AssistantPermissionMode.full,
        isWrite: true,
      ).outcome,
      AssistantPermissionOutcome.allow,
    );
    // library(post, create) 为写操作，遵循三档权限；library(get, list, query) 为只读
    final listCall = resolveToolCall('library', {
      'method': 'get',
      'scope': 'list',
      'query': '数学',
    });
    expect(listCall.legacyName, 'listPlanningFiles');
    expect(listCall.readOnly, isTrue);
    expect(listCall.input['query'], '数学');
    final createCall = resolveToolCall('library', {
      'method': 'post',
      'scope': 'create',
      'name': 'note.md',
      'content': '# 整理',
    });
    expect(createCall.legacyName, 'createPlanningFile');
    expect(createCall.readOnly, isFalse);
    expect(
      decide(
        'library',
        {
          'method': 'post',
          'scope': 'create',
          'name': 'note.md',
          'content': 'a',
        },
        mode: AssistantPermissionMode.relaxed,
        isWrite: true,
      ).outcome,
      AssistantPermissionOutcome.confirm,
    );
    expect(
      decide(
        'library',
        {
          'method': 'post',
          'scope': 'create',
          'name': 'note.md',
          'content': 'a',
        },
        mode: AssistantPermissionMode.full,
        isWrite: true,
      ).outcome,
      AssistantPermissionOutcome.allow,
    );
    // 计划提案：PLAN 始终需确认，EXECUTE 校验原话
    expect(
      decide(
        'mission',
        {'method': 'post', 'scope': 'plan', 'intent': 'PLAN', 'items': []},
        mode: AssistantPermissionMode.full,
        isWrite: true,
      ).outcome,
      AssistantPermissionOutcome.confirm,
    );
    expect(
      decide(
        'mission',
        {
          'method': 'post',
          'scope': 'plan',
          'intent': 'EXECUTE',
          'executionBasis': '帮我直接保存',
          'items': [],
        },
        mode: AssistantPermissionMode.full,
        isWrite: true,
        userText: '请你帮我直接保存这份安排',
      ).outcome,
      AssistantPermissionOutcome.allow,
    );
    // 外发资料页：无逐字同意原话直接拒绝
    expect(
      decide(
        'library',
        {
          'method': 'post',
          'scope': 'inspectPage',
          'fileId': 'f1',
          'page': 1,
          'question': '看图',
          'executionBasis': '不存在',
        },
        mode: AssistantPermissionMode.full,
        isWrite: true,
        userText: '看看本机文字',
      ).outcome,
      AssistantPermissionOutcome.reject,
    );
  });

  test('统一工具与历史旧工具名在 UI 标签、可编辑字段和路由中均兼容', () {
    expect(
      assistantToolLabel('goal', {
        'method': 'post',
        'scope': 'outline',
        'title': 'T',
        'nodes': [],
      }),
      '创建目标与分层大纲',
    );
    expect(assistantToolLabel('createGoalOutline'), '创建目标与分层大纲');
    expect(
      assistantToolLabel('mission', {
        'method': 'post',
        'scope': 'plan',
        'items': [],
      }),
      '批量安排任务',
    );
    expect(assistantToolLabel('planMissions'), '批量安排任务');
    expect(
      assistantToolLabel('library', {
        'method': 'post',
        'scope': 'processPage',
        'fileId': 'f1',
        'page': 1,
      }),
      '解析或识别资料页面',
    );
    expect(
      assistantToolLabel('persona', {'method': 'update', 'revisionId': 'r1'}),
      '回滚助手设定',
    );

    final unifiedRecord = AssistantOperation(
      callId: 'c1',
      toolName: 'record',
      input: {'method': 'update', 'recordId': 'r1', 'content': '正文'},
      isWrite: true,
    );
    final legacyRecord = AssistantOperation(
      callId: 'c2',
      toolName: 'updateRecord',
      input: {'recordId': 'r1', 'content': '正文'},
      isWrite: true,
    );
    expect(assistantEditableKeys(unifiedRecord), {'content'});
    expect(assistantEditableKeys(legacyRecord), {'content'});

    // 历史旧名直接透传
    final passthrough = resolveToolCall('planMissions', {'items': []});
    expect(passthrough.legacyName, 'planMissions');
    expect(passthrough.readOnly, isFalse);

    // 缺失必填参数明确抛出 invalid_input
    expect(
      () => resolveToolCall('goal', {'method': 'update'}),
      throwsA(isA<Object>()),
    );
  });

  test(
    '修复 library limit/delete scope、goal outline goalId 校验与 mission 单任务 mode',
    () {
      final listWithLimit = resolveToolCall('library', {
        'method': 'get',
        'scope': 'list',
        'limit': 10,
      });
      expect(listWithLimit.legacyName, 'listPlanningFiles');
      expect(listWithLimit.input['limit'], 10);

      final deleteWithScope = resolveToolCall('library', {
        'method': 'delete',
        'scope': 'delete',
        'fileId': 'f1',
        'name': 'note.md',
      });
      expect(deleteWithScope.legacyName, 'deletePlanningFile');
      expect(deleteWithScope.readOnly, isFalse);

      final deleteWithFileScope = resolveToolCall('library', {
        'method': 'delete',
        'scope': 'file',
        'fileId': 'f1',
        'name': 'note.md',
      });
      expect(deleteWithFileScope.legacyName, 'deletePlanningFile');

      expect(
        () => resolveToolCall('library', {
          'method': 'delete',
          'scope': 'unknown',
          'fileId': 'f1',
          'name': 'note.md',
        }),
        throwsA(
          isA<ToolRejected>().having((e) => e.code, 'code', 'invalid_input'),
        ),
      );

      final outlineAppend = resolveToolCall('goal', {
        'method': 'post',
        'scope': 'outline',
        'goalId': 'g1',
        'parentNodeId': 'p1',
        'nodes': [
          {'key': 'n1', 'title': '节点一'},
        ],
      });
      expect(outlineAppend.legacyName, 'createGoalOutline');
      expect(outlineAppend.input['goalId'], 'g1');
      expect(outlineAppend.input['parentNodeId'], 'p1');
      expect(outlineAppend.input.containsKey('title'), isFalse);

      final singleDelete = resolveToolCall('mission', {
        'method': 'delete',
        'missionId': 'm1',
        'mode': 'delete',
      });
      expect(singleDelete.legacyName, 'manageMissions');
      expect(singleDelete.input['action'], 'delete');
      expect(singleDelete.input['missionIds'], ['m1']);

      final singleReset = resolveToolCall('mission', {
        'method': 'delete',
        'missionId': 'm2',
        'mode': 'reset',
      });
      expect(singleReset.legacyName, 'manageMissions');
      expect(singleReset.input['action'], 'reset');
      expect(singleReset.input['missionIds'], ['m2']);
    },
  );

  test('资料库续读范围按统一工具与历史工具名归一化', () {
    expect(
      planningLibraryScope('library', {
        'method': 'get',
        'scope': 'outline',
        'fileId': 'f1',
      }),
      'outline',
    );
    expect(
      planningLibraryScope('library', {'method': 'get', 'scope': 'list'}),
      'list',
    );
    expect(planningLibraryScope('library', {'method': 'get'}), 'list');
    expect(
      planningLibraryScope('library', {'method': 'get', 'fileId': 'f1'}),
      isNull,
    );
    expect(planningLibraryScope('library', {'method': 'post'}), isNull);
    expect(planningLibraryScope('listPlanningFiles', {}), 'list');
    expect(planningLibraryScope('getPlanningOutline', {}), 'outline');
    expect(planningLibraryScope('readPlanningFile', {}), 'read');
    expect(
      libraryToolNames,
      containsAll([
        'library',
        'listPlanningFiles',
        'getPlanningOutline',
        'readPlanningFile',
      ]),
    );
  });

  test('goal(post, scope=outline) 传 goalId 端到端追加到已有目标且幂等', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final missions = MissionService(DriftMissionRepository(db));
    final goalRepo = DriftGoalRepository(db);
    final goals = goalServiceForTest(goalRepo);
    final records = RecordService(DriftRecordRepository(db), missions);
    final analysis = DriftAnalysisStore(db);
    addTearDown(missions.dispose);
    addTearDown(goals.dispose);

    final created = goals.prepareCreation(title: '已有目标');
    await goals.create(created);
    final firstNode = goals.prepareNodeCreation(
      goalId: created.id,
      title: '既有阶段',
    );
    await goals.createNode(firstNode);

    final knowledge = DriftAssistantKnowledgeRepository(db);
    addTearDown(knowledge.close);
    final factory = AssistantToolFactory(
      unifiedReader: DriftUnifiedReader(db),
      missions: missions,
      goals: goals,
      records: records,
      knowledge: AssistantKnowledgeService(knowledge),
      analysis: analysis,
      web: _FakeWebService(),
      usage: _FakeUsageService(),
    );
    final bound = factory.bind(
      library: _FakeLibrary(),
      persona: () => const AssistantPersona(),
      readPersonaHistory: () async => const [],
      savePersona: (_, {source = 'settings'}) async {},
      resolveCall: (_) => throw StateError('fallback to raw'),
      userStatement: () => '帮我把大纲追加到已有目标',
      userMessageId: () => 'u1',
      analyze: (_, {imageKey, mime, json = false}) async => '',
    );
    final goalTool = bound.tools.singleWhere(
      (t) => t.definition.name == 'goal',
    );
    final payload = <String, Object?>{
      'method': 'post',
      'scope': 'outline',
      'goalId': created.id,
      'parentNodeId': firstNode.id,
      'nodes': [
        {'key': 'k1', 'title': '子模块 A'},
        {'key': 'k2', 'parentKey': 'k1', 'title': '子任务 B'},
      ],
    };
    final ctx = ToolContext(
      callId: 'outline-append-1',
      sessionId: 's1',
      cancellation: CancellationToken(),
    );
    final output = await goalTool.execute(payload, ctx);
    final decoded = jsonDecode(output.text) as Map<String, Object?>;
    expect(decoded['ok'], isTrue);
    expect(decoded['goalId'], created.id);
    expect(decoded['appended'], isTrue);
    expect(decoded['nodeCount'], 2);

    // 幂等重放不重复创建目标或节点
    await goalTool.execute(payload, ctx);

    final allGoals = await goalRepo.findGoals(filter: GoalFilter.all);
    expect(allGoals, hasLength(1));
    final allNodes = await goalRepo.findNodes(created.id);
    expect(allNodes, hasLength(3));
    final childA = allNodes.singleWhere((n) => n.title == '子模块 A');
    final childB = allNodes.singleWhere((n) => n.title == '子任务 B');
    expect(childA.parentNodeId, firstNode.id);
    expect(childB.parentNodeId, childA.id);
  });

  test('工具契约回归：PDF page、goal 状态与节点校验、别名、library delete 可选 name、planningGoal start', () async {
    // 1. library(get, read) 保留 page 参数
    final libRead = resolveToolCall('library', {
      'method': 'get',
      'scope': 'read',
      'fileId': 'f1',
      'page': 5,
    });
    expect(libRead.legacyName, 'readPlanningFile');
    expect(libRead.input['page'], 5);

    // 2. library(post, scope=append) 提示改用 update
    expect(
      () => resolveToolCall('library', {
        'method': 'post',
        'scope': 'append',
        'fileId': 'f1',
        'content': 'hi',
      }),
      throwsA(
        isA<ToolRejected>().having(
          (e) => e.message,
          'message',
          allOf(contains('update'), contains('append')),
        ),
      ),
    );

    // 3. library(delete) 不再强求 name
    final libDelete = resolveToolCall('library', {
      'method': 'delete',
      'fileId': 'f1',
    });
    expect(libDelete.legacyName, 'deletePlanningFile');
    expect(libDelete.input['fileId'], 'f1');

    // 4. goal(update, mode=achieved) 正确映射为 manageGoal
    final goalAchieve = resolveToolCall('goal', {
      'method': 'update',
      'goalId': 'g1',
      'mode': 'achieved',
    });
    expect(goalAchieve.legacyName, 'manageGoal');
    expect(goalAchieve.input['action'], 'achieved');

    // 5. goal(delete, node, mode=detach) 提前明确拒绝
    expect(
      () => resolveToolCall('goal', {
        'method': 'delete',
        'scope': 'node',
        'goalId': 'g1',
        'nodeId': 'n1',
        'mode': 'detach',
      }),
      throwsA(
        isA<ToolRejected>().having((e) => e.message, 'message', contains('detach')),
      ),
    );

    // 6. goal(delete) 缺少 goalId 不再泄露内部字段 action
    expect(
      () => resolveToolCall('goal', {'method': 'delete'}),
      throwsA(
        isA<ToolRejected>().having(
          (e) => e.details['missingFields'],
          'missingFields',
          ['goalId'],
        ),
      ),
    );

    // 7. record(delete) 识别 record 别名
    final recDelete = resolveToolCall('record', {
      'method': 'delete',
      'record': 'r1',
    });
    expect(recDelete.legacyName, 'deleteRecord');
    expect(recDelete.input['recordId'], 'r1');

    // 8. mission(post, report) 允许仅传 report="COMPLETED"
    final report = resolveToolCall('mission', {
      'method': 'post',
      'scope': 'report',
      'missionId': 'm1',
      'occurrenceDate': '2026-12-30',
      'basis': '我完成了',
      'report': 'COMPLETED',
    });
    expect(report.legacyName, 'reportExecution');
    expect(report.input['completed'], isTrue);

    // 9. planningGoal(post, scope=start)
    final pgStart = resolveToolCall('planningGoal', {
      'method': 'post',
      'scope': 'start',
      'objective': '整理周报',
      'steps': [
        {'title': '收集记录', 'status': 'pending'},
      ],
    });
    expect(pgStart.legacyName, 'startPlanningGoal');
    expect(pgStart.input['objective'], '整理周报');

    // 10. skill 子操作完整透传 goalId
    final skGet = resolveToolCall('skill', {
      'method': 'get',
      'name': '目标解题法',
      'goalId': 'g1',
    });
    expect(skGet.legacyName, 'loadSkill');
    expect(skGet.input['goalId'], 'g1');

    final skOutcome = resolveToolCall('skill', {
      'method': 'update',
      'scope': 'outcome',
      'applicationId': 'a1',
      'outcomeStatus': 'effective',
      'goalId': 'g1',
    });
    expect(skOutcome.legacyName, 'evaluateSkillOutcome');
    expect(skOutcome.input['goalId'], 'g1');

    final skDelete = resolveToolCall('skill', {
      'method': 'delete',
      'name': '目标解题法',
      'mode': 'disable',
      'goalId': 'g1',
    });
    expect(skDelete.legacyName, 'manageSkill');
    expect(skDelete.input['goalId'], 'g1');
  });
}

class _FakeWebService implements WebService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUsageService implements AppUsageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLibrary implements PlanningLibrary {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLibrary implements PlanningLibrary {
  int calls = 0;
  bool? ensureIndex;
  CancellationToken? token;

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) async {
    calls++;
    this.ensureIndex = ensureIndex;
    this.token = token;
    return {
      'fileId': id,
      'name': 'notes.txt',
      'kind': 'text',
      'version': 'v1',
      'parts': 2,
      'characters': 100,
      'lines': 5,
      'outline': const [],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
