import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart'
    show GoalFilter;

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

const _prompt = '帮我创建学习 Java 目标，生成三个月的学习大纲';
const _outline = {
  'method': 'post',
  'scope': 'outline',
  'title': '学习 Java',
  'nodes': [
    {'key': 'a', 'title': '第一个月 · 基础'},
    {'key': 'b', 'parentKey': 'a', 'title': '集合与泛型'},
    {'key': 'c', 'title': '第二个月 · 并发'},
    {'key': 'd', 'title': '第三个月 · 项目'},
  ],
};

String _frame(Map<String, Object?> delta, [String? finish]) =>
    'data: ${jsonEncode({
      'model': 'test-chat',
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': finish},
      ],
    })}\n\n';

String _toolStream(String arguments, {bool conflict = false}) {
  final split = arguments.length ~/ 2;
  return [
    _frame({'role': 'assistant', 'reasoning_content': '核对阶段'}),
    _frame({'content': '正在创建学习目标。'}),
    _frame({
      'tool_calls': [
        {
          'index': 0,
          'id': 'call-1',
          'type': 'function',
          'function': {
            'name': 'goal',
            'arguments': arguments.substring(0, split),
          },
        },
      ],
    }),
    _frame({
      'tool_calls': [
        {
          'index': 0,
          'id': conflict ? 'call-2' : '',
          'function': {'name': '', 'arguments': arguments.substring(split)},
        },
      ],
    }),
    _frame({}, 'tool_calls'),
    'data: [DONE]\n\n',
  ].join();
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late AssistantController assistant;
  final requests = <Map<String, dynamic>>[];
  final responses = <String>[];
  setUp(() async {
    requests.clear();
    responses.clear();
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(db));
    goals = goalServiceForTest(DriftGoalRepository(db));
    final client = MockClient((request) async {
      requests.add(
        jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>,
      );
      return http.Response.bytes(
        utf8.encode(responses.removeAt(0)),
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    addTearDown(client.close);
    final model = HttpAgentModel(
      profile: AgentConfiguration.deepSeek().profile('deepseek-chat'),
      client: client,
      credentials: (_) => 'test',
    );
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore()
        ..permissionMode = AssistantPermissionMode.standard,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model},
    );
    await assistant.initialize();
    await assistant.setReasoningEffort(ReasoningEffort.max);
  });
  tearDown(() async {
    await assistant.close();
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });

  test('HTTP 流首次参数损坏，纠正后只审批一次、事务写入并重开恢复，工具回执传给下一次请求', () async {
    responses.addAll([
      _toolStream('{"method":"post","private":"PRIVATE_TEXT"'),
      _toolStream(jsonEncode(_outline)),
      '${_frame({'content': '已创建学习 Java 和四个节点。'}, 'stop')}data: [DONE]\n\n',
    ]);
    final sending = assistant.send(_prompt);
    for (var i = 0; i < 300; i++) {
      if (assistant.operations.any(
            (op) => op.status == AssistantOperationStatus.waitingConfirmation,
          ) ||
          assistant.errorMessage != null) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(assistant.errorMessage, isNull);
    expect(requests, hasLength(2));
    expect(requests.first['tools'].toString(), contains('outline'));
    expect(requests.first['reasoning_effort'], 'max');
    expect(requests.last['thinking'], {'type': 'enabled'});
    expect(requests[1]['messages'].toString(), contains('该批调用未执行'));
    expect(requests[1]['messages'].toString(), isNot(contains('PRIVATE_TEXT')));
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.waitingConfirmation,
    );
    expect(await goals.reader.findGoals(filter: GoalFilter.all), isEmpty);
    expect(assistant.confirmProposal('call-1'), isNull);
    final result = await sending;
    expect(
      result?.reason,
      AgentStopReason.completed,
      reason: assistant.errorMessage,
    );
    expect(requests, hasLength(3));
    final goal = (await goals.reader.findGoals(filter: GoalFilter.all)).single;
    expect(goal.title, '学习 Java');
    final nodes = await goals.reader.findNodes(goal.id);
    expect(nodes, hasLength(4));
    expect(
      nodes.singleWhere((n) => n.title == '集合与泛型').parentNodeId,
      nodes.singleWhere((n) => n.title.contains('第一个月')).id,
    );
    final receipt = (requests.last['messages'] as List).singleWhere(
      (m) => m['role'] == 'tool',
    );
    expect(receipt['tool_call_id'], 'call-1');
    expect(receipt['content'], contains(goal.id));
    expect(receipt['content'], contains('goalNodeId'));
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(1));
    expect(assistant.transcript.whereType<ToolResultMessage>(), hasLength(1));
    final sessionId = assistant.currentSessionId!;
    await assistant.startNewSession();
    await assistant.openConversation(sessionId);
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );
    expect(await goals.reader.findGoals(filter: GoalFilter.all), hasLength(1));
    expect(await missions.reader.findAllDetails(), isEmpty);
    expect(assistant.recoveryPending, isFalse);
  });

  test('已提交目标后下一步工具参数损坏，纠正请求携带原回执且不重放写入', () async {
    await assistant.setPermissionMode(AssistantPermissionMode.full);
    responses.addAll([
      _toolStream(jsonEncode(_outline)),
      _toolStream('{"method":"get",').replaceAll('call-1', 'call-2'),
      '${_frame({'content': '大纲已保存。'}, 'stop')}data: [DONE]\n\n',
    ]);
    final result = await assistant.send(_prompt);
    expect(
      result?.reason,
      AgentStopReason.completed,
      reason: assistant.errorMessage,
    );
    expect(requests, hasLength(3));
    final goal = (await goals.reader.findGoals(filter: GoalFilter.all)).single;
    expect(await goals.reader.findNodes(goal.id), hasLength(4));
    final correction = requests.last['messages'] as List;
    final receipt = correction.singleWhere((m) => m['role'] == 'tool');
    expect(receipt['tool_call_id'], 'call-1');
    expect(receipt['content'], contains(goal.id));
    expect(correction.toString(), isNot(contains('call-2')));
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.succeeded,
    );
    expect(assistant.transcript.whereType<UserMessage>(), hasLength(1));
  });

  for (final conflict in [true, false]) {
    test(conflict ? '同一索引换编号会停止，严禁猜测工具归属' : '连续坏参数只纠正一次，没有整轮重放或任何写入', () async {
      final frame = _toolStream('{"nodes": [', conflict: conflict);
      responses.addAll([frame, frame]);
      final result = await assistant.send(_prompt);
      await Future<void>.delayed(Duration.zero);
      expect(
        result?.failure?.code,
        conflict ? 'invalid_response' : 'invalid_tool_arguments',
      );
      expect(requests, hasLength(conflict ? 1 : 2));
      expect(assistant.recoveryPending, isFalse);
      expect(assistant.operations, isEmpty);
      expect(assistant.transcript.whereType<AssistantMessage>(), isEmpty);
      expect(assistant.turns.single.attempts, hasLength(requests.length));
      expect(await goals.reader.findGoals(filter: GoalFilter.all), isEmpty);
      expect(await db.select(db.goalNodes).get(), isEmpty);
      final sessionId = assistant.currentSessionId!;
      await assistant.startNewSession();
      await assistant.openConversation(sessionId);
      expect(assistant.canContinueInterrupted, isTrue);
      expect(assistant.errorMessage, contains('上次模型响应未完成'));
    });
  }

  test('漏写 outline 不得静默丢弃 nodes 并创建空目标', () async {
    await assistant.setPermissionMode(AssistantPermissionMode.full);
    responses.addAll([
      _toolStream(jsonEncode({..._outline}..remove('scope'))),
      '${_frame({'content': '需要修正参数。'}, 'stop')}data: [DONE]\n\n',
    ]);
    await assistant.send(_prompt);
    final error = assistant.transcript.whereType<ToolResultMessage>().single;
    expect(error.isError, isTrue);
    expect(error.text, contains('outline'));
    expect(await goals.reader.findGoals(filter: GoalFilter.all), isEmpty);
  });
}
