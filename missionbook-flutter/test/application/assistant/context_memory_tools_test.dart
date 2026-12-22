import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/context_tools.dart';
import 'package:mission_book/application/memory/memory_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/application/web/web_service.dart';
import 'package:mission_book/domain/repositories/repositories.dart';

/// 各业务入口互不相同的 `reader` 返回类型不能共用一个 noSuchMethod 桩，
/// 因此按接口拆成独立桩；任何误用都会立即失败。
class _UnusedRecords implements RecordService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用 ${invocation.memberName}');
}

class _UnusedMissions implements MissionService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用 ${invocation.memberName}');
}

class _UnusedAnalysis implements AnalysisStore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用 ${invocation.memberName}');
}

class _UnusedWeb implements WebService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用 ${invocation.memberName}');
}

class _Memory implements MemoryRepository {
  final writes = <Map<String, Object?>>[];
  bool? lastUserEdited;
  bool? lastCorrection;
  final usage = <({List<String> ids, bool injected})>[];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用 ${invocation.memberName}');

  @override
  Future<Map<String, Object?>> saveMemory(
    Map<String, Object?> entry, {
    bool userEdited = false,
    bool explicitCorrection = false,
    String? operationId,
  }) async {
    writes.add(entry);
    lastUserEdited = userEdited;
    lastCorrection = explicitCorrection;
    return {'saved': true};
  }

  @override
  Future<Map<String, Object?>> selectMemory({
    required String sessionId,
    required String selectionId,
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool fullContent = false,
    String? layer,
  }) async => {
    'items': [
      {'id': 'memory'},
      {'id': 'memory'},
    ],
  };

  @override
  Future<void> recordUsage({
    required List<String> ids,
    required bool injected,
  }) async => usage.add((ids: ids, injected: injected));
}

void main() {
  late _Memory memory;
  late MemoryUsageRecorder usage;
  late List<AgentTool> tools;
  const original = '我习惯早上跑步。\n每次先热身。';
  const version = <String, Object?>{
    'id': 'existing',
    'content': '晚上跑步',
    'layer': 'semantic',
    'certainty': 'stated',
    'source_ref': 'old-source',
  };
  late Map<String, ToolHandler> missionExtras;
  setUp(() {
    memory = _Memory();
    usage = MemoryUsageRecorder(memory);
    tools = contextTools(
      records: _UnusedRecords(),
      missions: _UnusedMissions(),
      memory: memory,
      analysis: _UnusedAnalysis(),
      web: _UnusedWeb(),
      analyze: (prompt, {imageKey, mime, json = true}) async => '',
      userStatement: () => original,
      usageRecorder: usage,
      snapshot: (_) => {'memoryVersion': version},
    );
    missionExtras = missionContextHandlers(
      missions: _UnusedMissions(),
      memory: memory,
      userStatement: () => original,
      snapshot: (_) => {'memoryVersion': version},
    );
  });
  ToolContext context(String callId) => ToolContext(
    callId: callId,
    sessionId: 'session',
    cancellation: CancellationToken(),
  );
  AgentTool tool(String name) =>
      tools.singleWhere((t) => t.definition.name == name);

  test('任务上下文子处理器已挂载供统一 mission 工具复用', () {
    expect(
      missionExtras.keys,
      containsAll([
        'reportExecution',
        'correctExecutionTime',
        'startMakeup',
        'getOperation',
      ]),
    );
  });

  for (final certainty in ['stated', 'inferred', 'unverified']) {
    for (final basis in <String?>[
      null,
      '',
      '   ',
      '之前说过的原话',
      '我习惯早上跑步。每次先热身。',
      ' 我习惯早上跑步。 ',
    ]) {
      test('$certainty拒绝非当前逐字basis ${basis ?? "missing"}，不写服务', () async {
        final input = <String, Object?>{
          'method': 'post',
          'content': '偏好晨跑',
          'layer': 'semantic',
          'certainty': certainty,
          'basis': ?basis,
        };
        if (basis == null) {
          await expectLater(
            tool('memory').execute(input, context('invalid')),
            throwsA(isA<ToolRejected>()),
          );
        } else {
          await expectLater(
            tool('memory').execute(input, context('invalid')),
            throwsA(
              isA<ToolRejected>().having(
                (e) => e.code,
                'code',
                'memory_basis_invalid',
              ),
            ),
          );
        }
        expect(memory.writes, isEmpty);
      });
    }
    test('$certainty有当前逐字basis可保存并保留来源', () async {
      final input = <String, Object?>{
        'method': 'post',
        'content': '偏好晨跑',
        'layer': 'semantic',
        'certainty': certainty,
        'basis': original,
      };
      expect(tool('memory').validateInput(input), isNull);
      await tool('memory').execute(input, context('save'));
      expect(memory.writes.single['certainty'], certainty);
      expect(memory.writes.single['sourceKind'], 'assistant');
      expect(memory.writes.single['sourceRef'], 'conversation:session:save');
      expect(memory.lastUserEdited, false);
      expect(memory.lastCorrection, false);
    });
  }

  test('update 不得隐式新增，省略 layer 时使用读取版本', () async {
    const input = {'method': 'update', 'content': '晨跑', 'basis': '我习惯早上跑步。'};
    await expectLater(
      tool('memory').execute(input, context('missing')),
      throwsA(isA<ToolRejected>()),
    );
    expect(memory.writes, isEmpty);
    await tool('memory').execute({
      ...input,
      'id': 'existing',
      'selectionId': 's',
      'itemId': '1',
    }, context('edit'));
    expect(memory.writes.single['layer'], 'semantic');
    expect(
      tool('memory').validateInput({...input, 'aliases': '晨跑'}),
      contains('10'),
    );
  });

  test('AI明确更正传快照和explicitCorrection，不冒充用户手动编辑', () async {
    await tool('memory').execute({
      'method': 'update',
      'id': 'existing',
      'selectionId': 'memory-selection:read-1',
      'itemId': '1',
      'content': '早上跑步',
      'layer': 'semantic',
      'certainty': 'stated',
      'basis': '我习惯早上跑步。',
    }, context('correct'));
    expect(memory.lastUserEdited, false);
    expect(memory.lastCorrection, true);
    expect(memory.writes.single['expectedVersion'], version);
    expect(memory.writes.single['sourceRef'], 'conversation:session:correct');
  });

  test('inferred不能更正已有条目，即使有合法basis', () async {
    await expectLater(
      tool('memory').execute({
        'method': 'update',
        'id': 'existing',
        'selectionId': 'memory-selection:read-2',
        'itemId': '1',
        'content': '早上跑步',
        'layer': 'semantic',
        'certainty': 'inferred',
        'basis': original,
      }, context('correct')),
      throwsA(isA<ToolRejected>()),
    );
    expect(memory.writes, isEmpty);
  });

  test('AI记忆更正缺少读取清单引用时拒绝，不静默刷新快照', () async {
    await expectLater(
      tool('memory').execute({
        'method': 'update',
        'id': 'existing',
        'content': '早上跑步',
        'layer': 'semantic',
        'certainty': 'stated',
        'basis': original,
      }, context('missing-selection')),
      throwsA(isA<ToolRejected>()),
    );
    await expectLater(
      tool('memory').execute({
        'method': 'update',
        'selectionId': 'memory-selection:read-3',
        'itemId': '1',
        'content': '早上跑步',
        'layer': 'semantic',
        'certainty': 'stated',
        'basis': original,
      }, context('missing-id')),
      throwsA(isA<ToolRejected>()),
    );
    expect(memory.writes, isEmpty);
  });

  test('统一 memory schema 与 prompt 要求 basis，支持五层', () {
    final save = tool('memory').definition;
    expect(save.inputSchema['required'] as List, contains('method'));
    final properties = save.inputSchema['properties'] as Map;
    expect(properties.containsKey('selectionId'), isTrue);
    expect(properties.containsKey('itemId'), isTrue);
    expect(
      ((properties['layer'] as Map)['enum'] as List),
      containsAll([
        'identity',
        'semantic',
        'episodic',
        'procedural',
        'observation',
      ]),
    );
    expect(save.description, contains('basis'));
    expect(
      buildAssistantSystemPrompt(const AssistantPersona()),
      contains('包括 inferred'),
    );
  });

  test('memory(get) 实际使用共享recorder，召回去重并与注入独立', () async {
    await tool('memory').execute({'method': 'get'}, context('get-1'));
    await tool('memory').execute({'method': 'get'}, context('get-2'));
    usage.record(['memory'], injected: true);
    await usage.drain();
    expect(memory.usage.map((call) => [call.ids, call.injected]), [
      [
        ['memory'],
        false,
      ],
      [
        ['memory'],
        true,
      ],
    ]);
  });
}
