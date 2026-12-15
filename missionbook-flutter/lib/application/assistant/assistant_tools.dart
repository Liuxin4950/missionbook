import '../../domain/calendar_date.dart';
import '../../domain/rules/mission_edit.dart';
import '../errors/user_error_message.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/repositories/repositories.dart';
import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../goals/goal_service.dart';
import 'assistant_ports.dart';
import 'assistant_schedule.dart';
import 'assistant_planning_scope.dart';
import 'assistant_goal_outline.dart';
import 'assistant_tool_result.dart';
import '../missions/mission_service.dart';

part 'assistant_tool_catalog.dart';
part 'assistant_tool_preparation.dart';
part 'assistant_tool_queries.dart';
part 'assistant_tool_execution.dart';

class PreparedToolCall {
  PreparedToolCall(
    this.input, {
    Map<String, Object?>? snapshot,
    this.scope,
    this.basis,
  }) : snapshot = snapshot ?? const {};

  Map<String, Object?> input;
  final Map<String, Object?> snapshot;
  final AssistantPlanningScope? scope;
  final PlanningBasis? basis;

  Map<String, Object?>? get planningBasis {
    final review = basis;
    if (review == null) return null;
    return {
      ...scope!.toJson(),
      'reviewMissionIds': review.reviewIds,
      'analysisVersions': review.versions,
      'missingAnalysisIds': review.missing,
      'staleMissionIds': review.stale,
    };
  }
}

typedef AssistantCallResolver = PreparedToolCall Function(String callId);

/// 把模型参数转成现有业务服务调用；工具输出只报告实际查询或提交结果。
class AssistantTools {
  AssistantTools({
    required UnifiedReader unifiedReader,
    required MissionService missions,
    required GoalService goals,
    required AssistantCallResolver resolveCall,
    List<AgentTool> extraTools = const [],
    MemoryRepository? memory,
    String Function()? userStatement,
    DateTime Function()? clock,
    String timeZone = defaultScheduleTimeZone,
    AssistantPlanningScope? planningScope,
    AssistantPlanningScope? Function()? resolvePlanningScope,
    this.onGoalOutlineCreated,
  }) : _memory = memory,
       _userStatement = userStatement ?? (() => ''),
       _unifiedReader = unifiedReader,
       _missions = missions,
       _goals = goals,
       _resolveCall = resolveCall,
       _planningScope = planningScope,
       _resolvePlanningScope = resolvePlanningScope,
       _clock = clock ?? DateTime.now,
       _location = tz.getLocation(timeZone) {
    _plans = AssistantScheduleService(
      missions: missions,
      clock: _clock,
      timeZone: timeZone,
    );
    _resultFormatter = AssistantToolResultFormatter(
      clock: _clock,
      timeZone: timeZone,
    );
    tools = List.unmodifiable(_buildCatalog(extraTools));
    _toolsByName = {for (final tool in tools) tool.definition.name: tool};
    if (_toolsByName.length != tools.length) {
      throw StateError('助手工具名称重复');
    }
  }
  final UnifiedReader _unifiedReader;
  final MemoryRepository? _memory;
  // 本轮最后一条真实用户消息；END 依据逐字校验用，与 contextTools 同一来源。
  final String Function() _userStatement;
  static const _offsetSchema = {
    'type': 'integer',
    'minimum': 0,
    'maximum': 10000000,
  };

  final MissionService _missions;
  final GoalService _goals;
  final AssistantCallResolver _resolveCall;
  final DateTime Function() _clock;
  final tz.Location _location;
  final AssistantPlanningScope? _planningScope;
  final AssistantPlanningScope? Function()? _resolvePlanningScope;
  final void Function(String goalId)? onGoalOutlineCreated;
  late final List<AgentTool> tools;
  late final Map<String, AgentTool> _toolsByName;
  late final AssistantScheduleService _plans;
  late final AssistantToolResultFormatter _resultFormatter;

  /// 读写属性来自实际注册的工具，不维护另一份名称清单。
  bool isWriteTool(String name) => !(_toolsByName[name]?.readOnly ?? false);

  AssistantPlanningScope? get planningScope => _planningScope;

  Future<PreparedToolCall> prepare(
    String toolName,
    Map<String, Object?> input, {
    String? sessionId,
    bool awaitingUserStatement = false,
    AssistantPlanningScope? planningScope,
  }) => _prepare(
    toolName,
    input,
    sessionId: sessionId,
    awaitingUserStatement: awaitingUserStatement,
    planningScope: planningScope ?? _planningScope,
  );

  String? validate(
    String toolName,
    Map<String, Object?> input, {
    AssistantPlanningScope? planningScope,
    Map<String, MissionDetail> originals = const {},
  }) => _validate(
    toolName,
    input,
    planningScope: planningScope ?? _planningScope,
    originals: originals,
  );

  Future<ToolOutput?> recoverOutcome({
    required String toolName,
    required String idempotencyKey,
    required Map<String, Object?> input,
  }) async {
    final result = await _recoverOutcome(
      toolName: toolName,
      idempotencyKey: idempotencyKey,
      input: input,
    );
    // 恢复写入回执必须与首次执行返回相同内容，不能加入恢复时刻。
    return result == null
        ? null
        : _resultFormatter.format(result, includeTimeContext: false);
  }

  Future<List<ScheduleConflict>> previewPlan(PreparedToolCall prepared) =>
      _previewPlan(prepared);

  /// 保留完整计划供宿主撤销，工具输出仅携带分页摘要。
  Future<({ScheduleProposal plan, ToolOutput output, bool blocked})>
  applyPreparedPlan(
    PreparedToolCall prepared,
    String callId, {
    String? sessionId,
    String? operationId,
  }) => _commitPlan(
    prepared,
    '${sessionId ?? 'standalone'}:$callId',
    operationId: operationId,
  );

  String _today() {
    final now = tz.TZDateTime.from(_clock(), _location);
    return calendarDate(now);
  }

  static String? _preview(String? value, int limit) =>
      value == null || value.length <= limit
      ? value
      : value.substring(0, limit);

  static ToolOutput _success(Map<String, Object?> value) =>
      ToolOutput.success(jsonEncode(value));

  static ExecutionEventType _executionType(String value) => switch (value) {
    'START' => ExecutionEventType.start,
    'PAUSE' => ExecutionEventType.pause,
    'RESUME' => ExecutionEventType.resume,
    'EXTEND' => ExecutionEventType.extend,
    'END' => ExecutionEventType.end,
    _ => throw ToolRejected('invalid_action', '不支持执行动作：$value'),
  };

  static AgentTool _tool(
    String name,
    String description,
    Map<String, Object?> schema,
    FutureOr<ToolOutput> Function(Map<String, Object?>, ToolContext) handler, {
    bool readOnly = false,
  }) => AgentTool(
    definition: ToolDefinition(
      name: name,
      description: description,
      inputSchema: schema,
    ),
    execute: handler,
    readOnly: readOnly,
  );

  static Map<String, Object?> _schema(
    Map<String, Object?> properties, {
    List<String> required = const [],
  }) => {
    'type': 'object',
    'properties': properties,
    'required': required,
    'additionalProperties': false,
  };

  static Map<String, Object?> _string(String description) => {
    'type': 'string',
    'description': description,
  };
  static Map<String, Object?> _integer(String description, {int? maximum}) => {
    'type': 'integer',
    'minimum': 1,
    'maximum': ?maximum,
    'description': description,
  };
  static Map<String, Object?> _boolean(String description) => {
    'type': 'boolean',
    'description': description,
  };
  static Map<String, Object?> _enum(String description, List<String> values) =>
      {'type': 'string', 'enum': values, 'description': description};
  static Map<String, Object?> _stringArray(String description) => {
    'type': 'array',
    'items': {'type': 'string'},
    'description': description,
  };
}
