import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_tools.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';

import '../../support/service_fixtures.dart';

class _PagedReader implements UnifiedReader {
  @override
  Future<Map<String, Object?>> getMission({
    String? mission,
    String? search,
    String? goalId,
    String? nodeId,
    String? date,
    String? beforeDate,
    String? phase,
    bool summaryOnly = false,
    int offset = 0,
  }) async => {
    'total': 1000,
    'offset': offset,
    'nextOffset': offset + 20,
    'items': [
      for (var i = 0; i < 20; i++)
        {'id': 'm${offset + i}', 'title': 'x' * 500, 'phase': 'notStarted'},
    ],
    'hint': '仅本页',
  };

  @override
  Future<Map<String, Object?>> content(
    String missionId,
    String field, {
    int offset = 0,
  }) async => throw UnimplementedError();

  @override
  Future<Map<String, Object?>> evidenceContent(
    String evidenceId, {
    int offset = 0,
  }) async => throw UnimplementedError();

  @override
  Future<Map<String, Object?>> getGoal({
    String? goal,
    String? node,
    String? mission,
    int offset = 0,
  }) async => throw UnimplementedError();

  @override
  Future<Map<String, Object?>> getSchedule({
    String? date,
    int offset = 0,
  }) async => throw UnimplementedError();

  @override
  Future<Map<String, Object?>> planningReview({
    required String goalId,
    String? nodeId,
    String? windowStartDate,
    String? windowEndDate,
    int? targetPlannedMinutes,
    int offset = 0,
    int limit = 10,
  }) async => {
    'goal': {'id': goalId},
    'nodes': const <Object?>[],
    'window': {
      'startDate': windowStartDate ?? '2026-10-29',
      'endDate': windowEndDate ?? '2026-11-04',
      'timeZone': 'Asia/Shanghai',
    },
    'recentEnded': {
      'total': 0,
      'offset': offset,
      'items': const <Object?>[],
      'nextOffset': null,
      'truncated': false,
    },
    'future': {'total': 0, 'items': const <Object?>[], 'truncated': false},
    'counts': const {
      'completed': 0,
      'notCompleted': 0,
      'pendingEvidence': 0,
      'missingAnalysis': 0,
      'staleAnalysis': 0,
    },
    'hint': '读取预算测试不核对规划事实。',
  };

  @override
  Future<Map<String, Object?>> records(
    String missionId,
    String section, {
    int offset = 0,
  }) async => throw UnimplementedError();
}

void main() {
  test('按需继续分页，累计字符量不会阻止正式或扩展查询', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(db));
    final goals = goalServiceForTest(DriftGoalRepository(db));
    final tools = AssistantTools(
      unifiedReader: _PagedReader(),
      missions: missions,
      goals: goals,
      resolveCall: (_) => throw StateError('本测试不准备写操作'),
      extraTools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'extraRead',
            description: '隔离查询',
            inputSchema: {'type': 'object'},
          ),
          readOnly: true,
          execute: (_, _) async => ToolOutput.success('{"found":true}'),
        ),
      ],
    );
    final query = tools.tools.firstWhere(
      (tool) => tool.definition.name == 'mission',
    );
    final context = ToolContext(
      callId: 'read-call',
      sessionId: 'session',
      cancellation: CancellationToken(),
    );
    var characters = 0;
    for (var offset = 0; offset < 140; offset += 20) {
      final output = await query.execute({'method': 'get', 'offset': offset}, context);
      expect(output.isError, false);
      expect(
        utf8.encode(output.text).length,
        lessThanOrEqualTo(ToolOutput.maxTextBytes),
      );
      final page = jsonDecode(output.text) as Map;
      expect(page['offset'], offset);
      expect(page['nextOffset'], offset + 20);
      characters += output.text.length;
    }
    expect(characters, greaterThan(64000));
    final extra = await tools.tools
        .firstWhere((t) => t.definition.name == 'extraRead')
        .execute({}, context);
    expect(extra.isError, false);
    expect(jsonDecode(extra.text)['found'], true);
    await missions.dispose();
    await goals.dispose();
    await db.close();
  });
}
