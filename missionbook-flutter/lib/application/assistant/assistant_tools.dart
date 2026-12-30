import '../../domain/calendar_date.dart';
import '../../domain/rules/mission_edit.dart';
import '../errors/user_error_message.dart';
import '../../domain/entities/mission_entities.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../domain/entities/assistant_knowledge.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../goals/goal_service.dart';
import '../memory/assistant_knowledge_service.dart';
import 'assistant_ports.dart';
import 'context_tools.dart' show resolveKnowledgeGoal;
import 'planning_library.dart';
import 'assistant_settings.dart';
import 'assistant_schedule.dart';
import 'assistant_planning_scope.dart';
import 'assistant_goal_outline.dart';
import 'assistant_tool_result.dart';
import 'assistant_tool_router.dart';
import '../missions/mission_service.dart';

export 'assistant_tool_router.dart';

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
    Map<String, ToolHandler> missionExtras = const {},
    AssistantKnowledgeService? knowledge,
    this.defaultGoalId,
    String Function()? userStatement,
    DateTime Function()? clock,
    String timeZone = defaultScheduleTimeZone,
    AssistantPlanningScope? planningScope,
    AssistantPlanningScope? Function()? resolvePlanningScope,
    this.library,
    this.planningVision,
    this.planningVisionVersion,
    this.planningDelegate,
    this.persona,
    this.requestPersona,
    this.readPersonaHistory,
    this.savePersona,
    this.onGoalOutlineCreated,
    int? Function(String? sessionId, String skillId)? loadedSkillRevision,
    void Function()? onSkillApplicationRecorded,
  }) : _knowledge = knowledge,
       _loadedSkillRevision = loadedSkillRevision,
       _onSkillApplicationRecorded = onSkillApplicationRecorded,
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
    tools = List.unmodifiable(_buildCatalog(extraTools, missionExtras));
    _toolsByName = {for (final tool in tools) tool.definition.name: tool};
    if (_toolsByName.length != tools.length) {
      throw StateError('助手工具名称重复');
    }
  }
  final PlanningLibrary? library;
  final _infoRequests =
      <(String, CancellationToken), Future<Map<String, Object?>>>{};
  ({String? session, String key, Stopwatch age})? _lastLibraryRequest;
  final Future<String> Function(Uint8List jpeg, String text, String question)?
  planningVision;
  final String Function()? planningVisionVersion;
  final PlanningDelegate? planningDelegate;
  final AssistantPersona Function()? persona;
  final AssistantPersona Function()? requestPersona;
  final Future<List<AssistantPersonaRevision>> Function()? readPersonaHistory;
  final Future<void> Function(AssistantPersona, {String source})? savePersona;
  final UnifiedReader _unifiedReader;
  final AssistantKnowledgeService? _knowledge;
  final int? Function(String? sessionId, String skillId)? _loadedSkillRevision;
  final void Function()? _onSkillApplicationRecorded;
  final String? Function()? defaultGoalId;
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

  /// 读写属性来自实际注册的工具与参数，兼容历史旧工具名。
  bool isWriteTool(String name, [Map<String, Object?> input = const {}]) {
    final tool = _toolsByName[name];
    if (tool != null) return !tool.isReadOnly(input);
    return !isUnifiedToolReadOnly(name, input);
  }

  AssistantPersona _buildUpdatedPersona(
    AssistantPersona old,
    Map<String, Object?> input,
  ) {
    if (input.isEmpty) {
      throw const ToolRejected('invalid_input', '至少提供一个要修改的字段');
    }

    var role = old.role;
    String? customRole = old.customRole;
    if (input.containsKey('rolePreset')) {
      final presetName = (input['rolePreset'] as String?)?.trim();
      final matched = AssistantRole.values
          .where((item) => item.name == presetName)
          .firstOrNull;
      if (matched == null) {
        throw ToolRejected('invalid_input', '无效的角色预设: $presetName');
      }
      role = matched;
      customRole = null;
    }
    if (input.containsKey('rolePrompt')) {
      final prompt = (input['rolePrompt'] as String?)?.trim() ?? '';
      if (prompt.isEmpty) {
        customRole = null;
      } else {
        final matched = AssistantRole.values
            .where((item) => item.instruction == prompt)
            .firstOrNull;
        if (matched != null) {
          role = matched;
          customRole = null;
        } else {
          customRole = prompt;
        }
      }
    }

    var replyStyle = old.replyStyle;
    String? customReplyStyle = old.customReplyStyle;
    if (input.containsKey('replyStylePreset')) {
      final presetName = (input['replyStylePreset'] as String?)?.trim();
      final matched = AssistantReplyStyle.values
          .where((item) => item.name == presetName)
          .firstOrNull;
      if (matched == null) {
        throw ToolRejected('invalid_input', '无效的风格预设: $presetName');
      }
      replyStyle = matched;
      customReplyStyle = null;
    }
    if (input.containsKey('replyStylePrompt')) {
      final prompt = (input['replyStylePrompt'] as String?)?.trim() ?? '';
      if (prompt.isEmpty) {
        customReplyStyle = null;
      } else {
        final matched = AssistantReplyStyle.values
            .where((item) => item.instruction == prompt)
            .firstOrNull;
        if (matched != null) {
          replyStyle = matched;
          customReplyStyle = null;
        } else {
          customReplyStyle = prompt;
        }
      }
    }

    final next = AssistantPersona(
      name: (input['name'] as String?)?.trim() ?? old.name,
      userAddress: (input['userAddress'] as String?)?.trim() ?? old.userAddress,
      role: role,
      customRole: customRole,
      replyStyle: replyStyle,
      customReplyStyle: customReplyStyle,
      avatar: old.avatar,
      customAvatarBase64: old.customAvatarBase64,
    );
    try {
      next.validate();
    } on ArgumentError catch (e) {
      throw ToolRejected('invalid_input', e.message.toString());
    }
    return next;
  }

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
    associateSession: sessionId != null,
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

  static const _defaultPreservedOutputKeys = <String>[
    'fileId',
    'selectionId',
    'missionId',
    'goalId',
    'nodeId',
  ];

  static AgentTool _tool(
    String name,
    String description,
    Map<String, Object?> schema,
    FutureOr<ToolOutput> Function(Map<String, Object?>, ToolContext) handler, {
    bool readOnly = false,
    bool Function(Map<String, Object?> input)? readOnlyWhen,
    int? maxOutputBytes,
    Set<String> foldableInputKeys = const {},
    String? foldRecoveryHint,
    List<String> preservedOutputKeys = _defaultPreservedOutputKeys,
    List<String> historyOutputKeys = const [],
  }) => AgentTool(
    definition: ToolDefinition(
      name: name,
      description: description,
      inputSchema: schema,
    ),
    execute: handler,
    readOnly: readOnly,
    readOnlyWhen: readOnlyWhen,
    maxOutputBytes: maxOutputBytes,
    foldableInputKeys: foldableInputKeys,
    foldRecoveryHint: foldRecoveryHint,
    preservedOutputKeys: preservedOutputKeys,
    historyOutputKeys: historyOutputKeys,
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
