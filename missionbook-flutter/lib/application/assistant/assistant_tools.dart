import '../errors/user_error_message.dart';
import '../../domain/entities/mission_maintenance.dart';
import '../memory/memory_service.dart';
import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../domain/entities/execution_command.dart';
import '../../domain/entities/execution_plan.dart';
import '../../domain/entities/goal.dart';
import '../../domain/entities/mission.dart';
import '../../domain/entities/mission_phase.dart';
import '../../domain/entities/goal_node.dart';
import '../../domain/entities/execution_event.dart';
import '../../domain/entities/evidence.dart';
import '../../domain/entities/failure_record.dart';
import '../../domain/entities/mission_detail.dart';
import '../../domain/entities/historical_completion.dart';
import '../../domain/entities/schedule_proposal.dart';
import '../../domain/entities/mission_ownership.dart';
import '../../domain/entities/mission_schedule_revision.dart';
import '../../domain/rules/historical_completion_rules.dart';
import '../goals/goal_service.dart';
import 'unified_reader.dart';
import 'assistant_schedule.dart';
import 'assistant_planning_scope.dart';
import 'assistant_goal_outline.dart';
import 'assistant_operation_result.dart';
import 'assistant_tool_result.dart';
import '../missions/mission_service.dart';

part 'assistant_tool_catalog.dart';
part 'assistant_tool_preparation.dart';
part 'assistant_tool_queries.dart';
part 'assistant_tool_execution.dart';

class PreparedToolCall {
  PreparedToolCall(this.input, {Map<String, Object?>? snapshot})
    : snapshot = snapshot ?? const {};

  Map<String, Object?> input;
  final Map<String, Object?> snapshot;
}

typedef AssistantCallResolver = PreparedToolCall Function(String callId);

/// 把模型参数转成现有业务服务调用；工具输出只报告实际查询或提交结果。
class AssistantTools {
  late final _preparation = _AssistantToolPreparation(this);
  late final _queries = _AssistantToolQueries(this);
  late final _execution = _AssistantToolExecution(this);

  AssistantTools({
    required UnifiedReader unifiedReader,
    required MissionService missions,
    required GoalService goals,
    required AssistantCallResolver resolveCall,
    List<AgentTool> extraTools = const [],
    MemoryService? memory,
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
    _tools = _AssistantToolCatalog(this).build(extraTools);
    _toolsByName = {for (final tool in _tools) tool.definition.name: tool};
    if (_toolsByName.length != _tools.length) {
      throw StateError('助手工具名称重复');
    }
  }
  final UnifiedReader _unifiedReader;
  final MemoryService? _memory;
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
  late final List<AgentTool> _tools;
  late final Map<String, AgentTool> _toolsByName;
  late final AssistantScheduleService _plans;
  late final AssistantToolResultFormatter _resultFormatter;
  ToolOutput _formatOutput(
    ToolOutput output, {
    bool includeTimeContext = false,
  }) => _resultFormatter.format(output, includeTimeContext: includeTimeContext);

  List<AgentTool> get tools => List.unmodifiable(_tools);

  /// 读写属性来自实际注册的工具，不维护另一份名称清单。
  bool isWriteTool(String name) => !(_toolsByName[name]?.readOnly ?? false);

  AssistantPlanningScope? get planningScope => _planningScope;

  Future<PreparedToolCall> prepare(
    String toolName,
    Map<String, Object?> input, {
    String? sessionId,
    AssistantPlanningScope? planningScope,
    Map<String, MissionDetail> originals = const {},
  }) => _preparation.prepare(
    toolName,
    input,
    sessionId: sessionId,
    planningScope: planningScope ?? _planningScope,
    originals: originals,
  );

  String? validate(
    String toolName,
    Map<String, Object?> input, {
    AssistantPlanningScope? planningScope,
    Map<String, MissionDetail> originals = const {},
  }) => _preparation.validate(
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
    final result = await _execution.recoverOutcome(
      toolName: toolName,
      idempotencyKey: idempotencyKey,
      input: input,
    );
    return result == null ? null : _formatOutput(result);
  }

  Future<List<ScheduleConflict>> previewPlan(PreparedToolCall prepared) =>
      _preparation.previewPlan(prepared);

  Future<ToolOutput> _applyPlan(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._applyPlan(input, context);

  /// 直接执行已 prepare 并由用户确认的计划；快照与幂等身份仍由 _applyPlan 复核。
  Future<ToolOutput> applyPreparedPlan(
    String callId,
    Map<String, Object?> input, {
    String? sessionId,
  }) => _execution._applyPlan(
    input,
    ToolContext(
      callId: callId,
      cancellation: CancellationToken(),
      sessionId: sessionId,
    ),
  );

  Future<ToolOutput> _completeHistory(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._completeHistory(input, context);

  ToolOutput _readResult(Map<String, Object?> result) =>
      _queries._readResult(result);

  Future<ToolOutput> _scheduleQuery(
    Map<String, Object?> input,
    ToolContext context,
  ) => _queries._scheduleQuery(input, context);
  Future<ToolOutput> _missionQuery(
    Map<String, Object?> input,
    ToolContext context,
  ) => _queries._missionQuery(input, context);
  Future<ToolOutput> _goalQuery(
    Map<String, Object?> input,
    ToolContext context,
  ) => _queries._goalQuery(input, context);

  Future<ToolOutput> _planningReview(
    Map<String, Object?> input,
    ToolContext context,
  ) => _queries._planningReview(input, context);
  Future<ToolOutput> _missionContent(
    Map<String, Object?> input,
    ToolContext context,
  ) => _queries._missionContent(input, context);

  Future<ToolOutput> _updateGoal(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._updateGoal(input, context);

  Future<ToolOutput> _updateNode(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._updateNode(input, context);

  Future<ToolOutput> _createMission(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._createMission(input, context);

  Future<ToolOutput> _createGoalOutline(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._createGoalOutline(input, context);

  Future<ToolOutput> _retryMission(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._retryMission(input, context);

  DateTime _evidenceDeadline(String value) =>
      _preparation._evidenceDeadline(value);

  Future<ToolOutput> _rescheduleMission(
    Map<String, Object?> input,
    ToolContext context, {
    String operation = 'rescheduleMission',
  }) => _execution._rescheduleMission(input, context, operation: operation);

  Future<ToolOutput> _executeMission(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._executeMission(input, context);

  Future<ToolOutput> _cancelMission(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._cancelMission(input, context);

  Future<ToolOutput> _createGoal(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._createGoal(input, context);

  Future<ToolOutput> _createGoalNode(
    Map<String, Object?> input,
    ToolContext context,
  ) => _execution._createGoalNode(input, context);

  T _prepareWithoutWrite<T>(T Function() prepare) =>
      _preparation._prepareWithoutWrite(prepare);

  DateTime? _fixedStart(Map<String, Object?> input, {String? timeZone}) =>
      _preparation._fixedStart(input, timeZone: timeZone);

  Map<String, Object?> _detailSummary(
    MissionDetail detail, {
    bool includeEvents = false,
  }) => _queries._detailSummary(detail, includeEvents: includeEvents);

  Map<String, Object?> _reference(
    String id,
    String title, {
    String type = 'mission',
  }) => _queries._reference(id, title, type: type);

  String _today() {
    final now = tz.TZDateTime.from(_clock(), _location);
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static String? _preview(String? value, int limit) =>
      value == null || value.length <= limit
      ? value
      : value.substring(0, limit);

  static ToolOutput _success(Map<String, Object?> value) =>
      ToolOutput.success(jsonEncode(value));

  static List<String>? _stringList(Object? value) => value is List<Object?>
      ? [for (final item in value) item as String]
      : null;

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
