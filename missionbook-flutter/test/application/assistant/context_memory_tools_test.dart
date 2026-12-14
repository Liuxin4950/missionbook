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
  });
  ToolContext context(String callId) => ToolContext(
    callId: callId,
    sessionId: 'session',
    cancellation: CancellationToken(),
  );
  AgentTool tool(String name) =>
      tools.singleWhere((t) => t.definition.name == name);

  test('时间更正工具不接受完成结果字段；补报工具说明缺省语义', () {
    final correction = tool('correctExecutionTime').definition.inputSchema;
    final correctionFields = (correction['properties'] as Map).keys.toSet();
    expect(correctionFields.contains('completed'), isFalse);
    expect(correctionFields.contains('submitOptionalEvidence'), isFalse);
    final reportSchema = tool('reportExecution').definition.inputSchema;
    final completed = (reportSchema['properties'] as Map)['completed'] as Map;
    expect(completed['description'], contains('只补时间声明'));
    final start = (reportSchema['properties'] as Map)['actualStart'] as Map;
    final end = (reportSchema['properties'] as Map)['actualEnd'] as Map;
    expect(start['description'], contains('成对'));
    expect(end['description'], contains('成对'));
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
          'content': '偏好晨跑',
          'layer': 'semantic',
          'certainty': certainty,
          'basis': ?basis,
        };
        if (basis == null) {
          expect(tool('saveMemory').validateInput(input), isNotNull);
        }
        await expectLater(
          tool('saveMemory').execute(input, context('invalid')),
          throwsA(
            isA<ToolRejected>().having(
              (e) => e.code,
              'code',
              'memory_basis_invalid',
            ),
          ),
        );
        expect(memory.writes, isEmpty);
      });
    }
    test('$certainty有当前逐字basis可保存并保留来源', () async {
      final input = <String, Object?>{
        'content': '偏好晨跑',
        'layer': 'semantic',
        'certainty': certainty,
        'basis': original,
      };
      expect(tool('saveMemory').validateInput(input), isNull);
      await tool('saveMemory').execute(input, context('save'));
      expect(memory.writes.single['certainty'], certainty);
      expect(memory.writes.single['sourceKind'], 'assistant');
      expect(memory.writes.single['sourceRef'], 'conversation:session:save');
      expect(memory.lastUserEdited, false);
      expect(memory.lastCorrection, false);
    });
  }

  test('AI明确更正传快照和explicitCorrection，不冒充用户手动编辑', () async {
    await tool('saveMemory').execute({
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
      tool('saveMemory').execute({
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
      tool('saveMemory').execute({
        'id': 'existing',
        'content': '早上跑步',
        'layer': 'semantic',
        'certainty': 'stated',
        'basis': original,
      }, context('missing-selection')),
      throwsA(isA<ToolRejected>()),
    );
    await expectLater(
      tool('saveMemory').execute({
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

  test('schema、工具描述和prompt统一要求所有certainty有basis，支持五层', () {
    final save = tool('saveMemory').definition;
    expect(save.inputSchema['required'] as List, contains('basis'));
    final properties = save.inputSchema['properties'] as Map;
    expect((properties['selectionId'] as Map)['description'], contains('必填'));
    expect((properties['itemId'] as Map)['description'], contains('必填'));
    expect(
      (properties['layer'] as Map)['description'],
      contains('episodic=有跨会话价值'),
    );
    expect(save.description, contains('stated、inferred、unverified'));
    expect((properties['certainty'] as Map)['description'], contains('所有值'));
    expect(
      buildAssistantSystemPrompt(const AssistantPersona()),
      contains('包括 inferred'),
    );
  });

  test('getMemory实际使用共享recorder，召回去重并与注入独立', () async {
    await tool('getMemory').execute({}, context('get-1'));
    await tool('getMemory').execute({}, context('get-2'));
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
