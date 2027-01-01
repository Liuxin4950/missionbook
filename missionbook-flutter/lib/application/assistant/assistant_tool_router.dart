import 'package:agent_core/agent_core.dart';

/// 统一资源工具名（9 个工具覆盖全部既有能力，含 `AgentCore` 注册的 `skill`）。
const unifiedToolNames = <String>{
  'goal',
  'mission',
  'record',
  'memory',
  'library',
  'persona',
  'web',
  'usage',
  'skill',
};

/// 额外通过 `(method, scope, mode)` 路由、执行时需再次解析原始参数的工具。
/// 授权准备与提案编辑都必须保留路由参数，避免执行前丢失 `method` / `scope`。
const routedPlanningToolNames = <String>{
  'planningGoal',
  'devExecute',
  'planningSchedule',
};

/// 所有需要保留路由参数的已注册工具：9 个统一资源工具 + 规划专属额外工具。
const routedToolNames = <String>{
  ...unifiedToolNames,
  ...routedPlanningToolNames,
};

/// 资料库统一工具与历史旧工具名，供回执卡片等展示层统一识别资料库结果。
const libraryToolNames = <String>{
  'library',
  'listPlanningFiles',
  'listPlanningLibrary',
  'getPlanningFile',
  'getPlanningOutline',
  'readPlanningFile',
  'processPlanningPage',
  'createPlanningFile',
  'appendPlanningFile',
  'replacePlanningFile',
  'markPlanningFile',
  'deletePlanningFile',
  'inspectPlanningPage',
  'delegatePlanningFile',
};

/// 含写操作或混合读写能力的统一资源工具名。
const unifiedWriteResources = <String>{
  'goal',
  'mission',
  'record',
  'memory',
  'library',
  'persona',
  'skill',
};

/// 历史会话中可能已落盘的旧写工具名，仅用于回放展示、权限兼容与结果核对。
const legacyWriteTools = <String>{
  'manageGoal',
  'manageGoalNode',
  'updateRecord',
  'deleteRecord',
  'updateAssistantPersona',
  'rollbackAssistantPersona',
  'createPlanningFile',
  'appendPlanningFile',
  'replacePlanningFile',
  'deletePlanningFile',
  'markPlanningFile',
  'inspectPlanningPage',
  'delegatePlanningFile',
  'manageMissions',
  'completeHistory',
  'createGoalOutline',
  'retryMission',
  'planMissions',
  'updateGoal',
  'updateGoalNode',
  'createMission',
  'rescheduleMission',
  'updateMission',
  'executeMission',
  'reportExecution',
  'correctExecutionTime',
  'cancelMission',
  'createGoal',
  'createGoalNode',
  'saveRecord',
  'setRecordOwnership',
  'useRecordAsMaterial',
  'startMakeup',
  'saveMemory',
  'manageMemory',
  'writeNote',
  'forgetNote',
  'saveSkill',
  'manageSkill',
  'evaluateSkillOutcome',
  'retryAnalysis',
};

/// 历史只读工具名集合，供兼容查询与 `isWriteTool` 判断。
const legacyReadTools = <String>{
  'getAssistantPersona',
  'listPlanningFiles',
  'getPlanningFile',
  'getPlanningOutline',
  'readPlanningFile',
  'processPlanningPage',
  'getGoal',
  'getPlanningReview',
  'getMission',
  'getSchedule',
  'getMissionContent',
  'getMissionRecords',
  'getMaterial',
  'getRecord',
  'getMemory',
  'getNotes',
  'getOperation',
  'searchWeb',
  'fetchWeb',
  'usage_query',
  'listSkills',
  'loadSkill',
};

/// 解析后的内部标准调用，复用既有准备器、执行器与 UI 卡片分发逻辑。
final class ResolvedToolCall {
  const ResolvedToolCall({
    required this.legacyName,
    required this.input,
    required this.readOnly,
  });

  final String legacyName;
  final Map<String, Object?> input;
  final bool readOnly;
}

/// 统一资源工具按参数动态判定只读性；未知参数保守视为写入。
bool isUnifiedToolReadOnly(String toolName, Map<String, Object?> input) {
  final resolved = tryResolveToolCall(toolName, input);
  if (resolved != null) return resolved.readOnly;
  if (legacyReadTools.contains(toolName)) return true;
  if (unifiedWriteResources.contains(toolName)) return false;
  return false;
}

/// 非抛出版本，供 UI 展示、权限预检与历史日志兼容使用。
ResolvedToolCall? tryResolveToolCall(
  String toolName,
  Map<String, Object?> rawInput,
) {
  try {
    return resolveToolCall(toolName, rawInput);
  } on ToolRejected {
    return null;
  }
}

/// 从原始工具名与参数还原资料库读取范围；非列表/目录/正文读取操作返回 null。
String? planningLibraryScope(String toolName, Map<String, Object?> input) {
  switch (toolName) {
    case 'listPlanningFiles':
    case 'listPlanningLibrary':
      return 'list';
    case 'getPlanningOutline':
      return 'outline';
    case 'readPlanningFile':
      return 'read';
    case 'library':
      final scope = input['scope'];
      if (scope == 'list' || scope == 'outline' || scope == 'read') {
        return scope as String;
      }
      if (scope == null &&
          input['method'] == 'get' &&
          input['fileId'] == null &&
          input['id'] == null) {
        return 'list';
      }
      return null;
    default:
      return null;
  }
}

/// 将统一资源工具 `(toolName, method, scope, mode)` 映射到内部规范动作与参数。
/// 非统一名称（历史会话旧工具名）原样透传以保证向后兼容。
ResolvedToolCall resolveToolCall(
  String toolName,
  Map<String, Object?> rawInput,
) {
  switch (toolName) {
    case 'goal':
      return _resolveGoal(rawInput);
    case 'mission':
      return _resolveMission(rawInput);
    case 'record':
      return _resolveRecord(rawInput);
    case 'memory':
      return _resolveMemory(rawInput);
    case 'library':
      return _resolveLibrary(rawInput);
    case 'persona':
      return _resolvePersona(rawInput);
    case 'web':
      return _resolveWeb(rawInput);
    case 'usage':
      return _resolveUsage(rawInput);
    case 'planningGoal':
      return _resolvePlanningGoal(rawInput);
    case 'devExecute':
      return _resolveDevExecute(rawInput);
    case 'planningSchedule':
      return _resolvePlanningSchedule(rawInput);
    case 'skill':
      return _resolveSkill(rawInput);
    default:
      return ResolvedToolCall(
        legacyName: toolName,
        input: Map<String, Object?>.of(rawInput),
        readOnly: legacyReadTools.contains(toolName),
      );
  }
}

Map<String, Object?> _pick(
  Map<String, Object?> raw,
  Map<String, Object?> overrides, {
  List<String> keys = const [],
}) {
  final out = <String, Object?>{};
  for (final key in keys) {
    if (raw.containsKey(key) && raw[key] != null) {
      out[key] = raw[key];
    }
  }
  for (final entry in overrides.entries) {
    if (entry.value != null) {
      out[entry.key] = entry.value;
    }
  }
  return out;
}

void _require(
  Map<String, Object?> map,
  List<String> fields,
  String contextLabel, {
  String code = 'invalid_input',
}) {
  final missing = <String>[
    for (final f in fields)
      if (!map.containsKey(f) ||
          map[f] == null ||
          (map[f] is String && (map[f] as String).trim().isEmpty))
        f,
  ];
  if (missing.isNotEmpty) {
    throw ToolRejected(
      code,
      '$contextLabel 缺少必填参数：${missing.join('、')}',
      details: {
        'missingFields': missing,
        'requiredFields': fields,
        'correctable': true,
      },
    );
  }
}

String _methodOf(
  Map<String, Object?> raw, {
  required Set<String> allowed,
  required String toolName,
}) {
  final method = raw['method'];
  if (method is! String || !allowed.contains(method)) {
    throw ToolRejected(
      'invalid_input',
      '$toolName 的 method 必须是 ${allowed.join(' / ')}',
    );
  }
  return method;
}

ResolvedToolCall _resolveGoal(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'goal',
  );
  final scope = raw['scope'] as String?;
  switch (method) {
    case 'get':
      if (scope == 'review') {
        final input = _pick(
          raw,
          {'goalId': raw['goalId'] ?? raw['id'] ?? raw['goal']},
          keys: [
            'nodeId',
            'windowStartDate',
            'windowEndDate',
            'targetPlannedMinutes',
            'offset',
            'limit',
          ],
        );
        _require(input, ['goalId'], 'goal(get, review)');
        return ResolvedToolCall(
          legacyName: 'getPlanningReview',
          input: input,
          readOnly: true,
        );
      }
      if (scope != null && scope != 'goal' && scope != 'node') {
        throw ToolRejected(
          'invalid_input',
          'goal(get) 不支持 scope=$scope，可用 goal / node / review',
        );
      }
      return ResolvedToolCall(
        legacyName: 'getGoal',
        input: _pick(
          raw,
          {
            'goal': raw['goal'] ?? raw['goalId'] ?? raw['id'],
            'node': raw['node'] ?? raw['nodeId'],
            'mission': raw['mission'] ?? raw['missionId'],
          },
          keys: ['offset'],
        ),
        readOnly: true,
      );
    case 'post':
      // 不能在过滤字段时把整份大纲降为一个空目标或单节点。
      if (raw.containsKey('nodes') && scope != 'outline') {
        throw ToolRejected(
          'invalid_input',
          '提供 nodes 时请使用 goal(method="post", scope="outline")。本次未写入。',
          details: const {'correctable': true},
        );
      }
      if (scope == 'outline' &&
          raw['parentNodeId'] != null &&
          (raw['goalId'] ?? raw['id']) == null) {
        throw ToolRejected('invalid_input', '追加到父节点需要提供所属 goalId。');
      }
      if (scope == 'outline') {
        final goalId = raw['goalId'] ?? raw['id'];
        final input = _pick(
          raw,
          {'goalId': goalId},
          keys: [
            'title',
            'description',
            'why',
            'desireLevel',
            'nodes',
            'parentNodeId',
          ],
        );
        _require(
          input,
          goalId != null ? ['goalId', 'nodes'] : ['title', 'nodes'],
          'goal(post, outline)',
        );
        return ResolvedToolCall(
          legacyName: 'createGoalOutline',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'node') {
        final input = _pick(
          raw,
          {'goalId': raw['goalId'] ?? raw['id']},
          keys: ['title', 'parentNodeId', 'description'],
        );
        _require(input, ['goalId', 'title'], 'goal(post, node)');
        return ResolvedToolCall(
          legacyName: 'createGoalNode',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'goal') {
        throw ToolRejected(
          'invalid_input',
          'goal(post) 不支持 scope=$scope，可用 goal / node / outline',
        );
      }
      final input = _pick(
        raw,
        {},
        keys: ['title', 'description', 'why', 'desireLevel'],
      );
      _require(input, ['title'], 'goal(post)');
      return ResolvedToolCall(
        legacyName: 'createGoal',
        input: input,
        readOnly: false,
      );
    case 'update':
      if (scope == 'node') {
        final input = _pick(
          raw,
          {'nodeId': raw['nodeId'] ?? raw['node'] ?? raw['id']},
          keys: ['title', 'description'],
        );
        _require(input, ['nodeId'], 'goal(update, node)');
        return ResolvedToolCall(
          legacyName: 'updateGoalNode',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'goal') {
        throw ToolRejected(
          'invalid_input',
          'goal(update) 不支持 scope=$scope，可用 goal / node',
        );
      }
      final goalId = raw['goalId'] ?? raw['id'] ?? raw['goal'];
      final mode = raw['mode'];
      if (mode != null) {
        const allowedModes = {'active', 'paused', 'achieved', 'dropped'};
        if (mode is! String || !allowedModes.contains(mode)) {
          throw ToolRejected(
            'invalid_input',
            'goal(update) 仅支持状态变更 mode=active / paused / achieved / dropped；归档/恢复/清理请用 method="delete"',
          );
        }
        final hasTextEdit =
            raw['title'] != null ||
            raw['description'] != null ||
            raw['why'] != null ||
            raw.containsKey('desireLevel');
        if (hasTextEdit) {
          throw const ToolRejected(
            'invalid_input',
            '请将状态变更（mode）与编辑文字字段分两次调用',
          );
        }
        final input = _pick(raw, {'goalId': goalId, 'action': mode});
        _require(input, ['goalId'], 'goal(update)');
        return ResolvedToolCall(
          legacyName: 'manageGoal',
          input: input,
          readOnly: false,
        );
      }
      final input = _pick(
        raw,
        {'goalId': goalId},
        keys: ['title', 'description', 'why'],
      );
      if (raw.containsKey('desireLevel')) {
        input['desireLevel'] = raw['desireLevel'];
      }
      _require(input, ['goalId'], 'goal(update)');
      return ResolvedToolCall(
        legacyName: 'updateGoal',
        input: input,
        readOnly: false,
      );
    case 'delete':
      if (scope == 'node') {
        final mode = raw['mode'] ?? raw['action'] ?? 'archive';
        final input = _pick(raw, {
          'goalId': raw['goalId'] ?? raw['goal'],
          'nodeId': raw['nodeId'] ?? raw['node'] ?? raw['id'],
        });
        _require(input, ['goalId', 'nodeId'], 'goal(delete, node)');
        const allowedNodeModes = {'archive', 'restore', 'moveUp', 'moveDown'};
        if (mode is! String || !allowedNodeModes.contains(mode)) {
          throw ToolRejected(
            'invalid_input',
            'goal(delete, node) 不支持 mode=$mode，节点仅支持 archive / restore / moveUp / moveDown（目标级维护 detach/deleteFuture/purge 请用 scope="goal"）',
          );
        }
        input['action'] = mode;
        return ResolvedToolCall(
          legacyName: 'manageGoalNode',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'goal') {
        throw ToolRejected(
          'invalid_input',
          'goal(delete) 不支持 scope=$scope，可用 goal / node',
        );
      }
      final mode = raw['mode'] ?? raw['action'] ?? 'detach';
      final input = _pick(raw, {
        'goalId': raw['goalId'] ?? raw['id'] ?? raw['goal'],
      });
      _require(input, ['goalId'], 'goal(delete)');
      const allowedGoalModes = {
        'active',
        'paused',
        'achieved',
        'dropped',
        'archive',
        'restore',
        'detach',
        'deleteFuture',
        'purge',
        'delete',
      };
      if (mode is! String || !allowedGoalModes.contains(mode)) {
        throw ToolRejected(
          'invalid_input',
          'goal(delete) 不支持 mode=$mode，可用 active / paused / achieved / dropped / archive / restore / detach / deleteFuture / purge',
        );
      }
      input['action'] = mode;
      return ResolvedToolCall(
        legacyName: 'manageGoal',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 goal method: $method');
  }
}

ResolvedToolCall _resolveMission(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'mission',
  );
  final scope = raw['scope'] as String?;
  switch (method) {
    case 'get':
      if (scope == 'schedule') {
        return ResolvedToolCall(
          legacyName: 'getSchedule',
          input: _pick(raw, {}, keys: ['date', 'startAt', 'endAt', 'offset']),
          readOnly: true,
        );
      }
      if (scope == 'content') {
        final input = _pick(
          raw,
          {'missionId': raw['missionId'] ?? raw['id']},
          keys: ['field', 'offset'],
        );
        _require(input, ['missionId', 'field'], 'mission(get, content)');
        return ResolvedToolCall(
          legacyName: 'getMissionContent',
          input: input,
          readOnly: true,
        );
      }
      if (scope == 'records') {
        final input = _pick(
          raw,
          {'missionId': raw['missionId'] ?? raw['id']},
          keys: ['section', 'offset'],
        );
        _require(input, ['missionId', 'section'], 'mission(get, records)');
        return ResolvedToolCall(
          legacyName: 'getMissionRecords',
          input: input,
          readOnly: true,
        );
      }
      if (scope == 'material') {
        final input = _pick(
          raw,
          {'evidenceId': raw['evidenceId'] ?? raw['id']},
          keys: ['offset'],
        );
        _require(input, ['evidenceId'], 'mission(get, material)');
        return ResolvedToolCall(
          legacyName: 'getMaterial',
          input: input,
          readOnly: true,
        );
      }
      if (scope == 'operation') {
        final input = _pick(
          raw,
          {'operationId': raw['operationId'] ?? raw['id']},
          keys: ['offset'],
        );
        _require(input, [
          'operationId',
        ], '查询操作回执（使用批量操作返回的 operationId，查询任务请传 missionId）');
        return ResolvedToolCall(
          legacyName: 'getOperation',
          input: input,
          readOnly: true,
        );
      }
      if (scope != null && scope != 'mission') {
        throw ToolRejected(
          'invalid_input',
          'mission(get) 不支持 scope=$scope，可用 mission / schedule / content / records / material / operation'
              '${scope == 'plan' ? '（批量排期请用 method="post", scope="plan"）' : ''}',
        );
      }
      return ResolvedToolCall(
        legacyName: 'getMission',
        input: _pick(
          raw,
          {'mission': raw['mission'] ?? raw['missionId'] ?? raw['id']},
          keys: [
            'search',
            'date',
            'beforeDate',
            'phase',
            'summaryOnly',
            'goalId',
            'nodeId',
            'offset',
          ],
        ),
        readOnly: true,
      );
    case 'post':
      switch (scope) {
        case 'plan':
          final input = _pick(
            raw,
            {},
            keys: [
              'title',
              'intent',
              'executionBasis',
              'basis',
              'items',
              'appliedSkill',
            ],
          );
          _require(input, ['items'], 'mission(post, plan)');
          return ResolvedToolCall(
            legacyName: 'planMissions',
            input: input,
            readOnly: false,
          );
        case 'execution':
          final input = _pick(
            raw,
            {'missionId': raw['missionId'] ?? raw['id']},
            keys: [
              'type',
              'minutes',
              'reason',
              'report',
              'submitOptionalEvidence',
              'userReasonCategory',
              'userReasonText',
            ],
          );
          input['basis'] = raw['basis'];
          _require(input, ['missionId', 'type'], 'mission(post, execution)');
          return ResolvedToolCall(
            legacyName: 'executeMission',
            input: input,
            readOnly: false,
          );
        case 'report':
          final input = _pick(
            raw,
            {'missionId': raw['missionId'] ?? raw['id']},
            keys: [
              'occurrenceDate',
              'actualStart',
              'actualEnd',
              'basis',
              'completed',
              'submitOptionalEvidence',
            ],
          );
          if (input['completed'] == null && raw['report'] != null) {
            input['completed'] = switch (raw['report']) {
              'COMPLETED' => true,
              'NOT_COMPLETED' => false,
              _ => throw const ToolRejected(
                'invalid_input',
                'mission(post, report) 的 report 仅支持 COMPLETED / NOT_COMPLETED',
              ),
            };
          }
          _require(input, [
            'missionId',
            'occurrenceDate',
            'basis',
          ], 'mission(post, report)');
          return ResolvedToolCall(
            legacyName: 'reportExecution',
            input: input,
            readOnly: false,
          );
        case 'retry':
          final input = _pick(
            raw,
            {'missionId': raw['missionId'] ?? raw['id']},
            keys: [
              'scheduledDate',
              'plannedMinutes',
              'title',
              'objective',
              'steps',
              'notes',
              'location',
              'fixedStartLocal',
              'evidenceDeadlineLocal',
            ],
          );
          _require(input, [
            'missionId',
            'scheduledDate',
          ], 'mission(post, retry)');
          return ResolvedToolCall(
            legacyName: 'retryMission',
            input: input,
            readOnly: false,
          );
        case 'history':
          final input = _pick(
            raw,
            {},
            keys: ['goalId', 'beforeDate', 'afterDate', 'statement'],
          );
          _require(input, [
            'goalId',
            'beforeDate',
            'statement',
          ], 'mission(post, history)');
          return ResolvedToolCall(
            legacyName: 'completeHistory',
            input: input,
            readOnly: false,
          );
        case 'makeup':
          final input = _pick(
            raw,
            {'missionId': raw['missionId'] ?? raw['id']},
            keys: ['evidenceDeadlineAt'],
          );
          _require(input, ['missionId'], 'mission(post, makeup)');
          return ResolvedToolCall(
            legacyName: 'startMakeup',
            input: input,
            readOnly: false,
          );
        case null:
        case 'mission':
          final input = _pick(
            raw,
            {},
            keys: [
              'title',
              'scheduledDate',
              'plannedMinutes',
              'objective',
              'fixedStartLocal',
              'goalId',
              'goalNodeId',
              'steps',
              'notes',
              'description',
              'location',
              'why',
            ],
          );
          _require(input, [
            'title',
            'scheduledDate',
            'plannedMinutes',
          ], 'mission(post)');
          return ResolvedToolCall(
            legacyName: 'createMission',
            input: input,
            readOnly: false,
          );
        default:
          throw ToolRejected('invalid_input', 'mission(post) 不支持 scope=$scope');
      }
    case 'update':
      if (scope == 'time') {
        final input = _pick(
          raw,
          {'missionId': raw['missionId'] ?? raw['id']},
          keys: ['occurrenceDate', 'actualStart', 'actualEnd', 'basis'],
        );
        _require(input, [
          'missionId',
          'occurrenceDate',
          'basis',
        ], 'mission(update, time)');
        return ResolvedToolCall(
          legacyName: 'correctExecutionTime',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'schedule') {
        final input = _pick(
          raw,
          {'missionId': raw['missionId'] ?? raw['id']},
          keys: [
            'scheduledDate',
            'plannedMinutes',
            'timePolicy',
            'fixedStartLocal',
          ],
        );
        _require(input, [
          'missionId',
          'scheduledDate',
        ], 'mission(update, schedule)');
        return ResolvedToolCall(
          legacyName: 'rescheduleMission',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'mission') {
        throw ToolRejected('invalid_input', 'mission(update) 不支持 scope=$scope');
      }
      final input = _pick(
        raw,
        {'missionId': raw['missionId'] ?? raw['id']},
        keys: [
          'title',
          'objective',
          'steps',
          'notes',
          'description',
          'why',
          'location',
          'scheduledDate',
          'plannedMinutes',
          'timePolicy',
          'fixedStartLocal',
        ],
      );
      _require(input, ['missionId'], 'mission(update)');
      return ResolvedToolCall(
        legacyName: 'updateMission',
        input: input,
        readOnly: false,
      );
    case 'delete':
      final isBatch =
          scope == 'batch' ||
          raw['all'] == true ||
          raw['missionIds'] != null ||
          raw['beforeDate'] != null ||
          raw['goalId'] != null ||
          raw['phase'] != null ||
          raw['mode'] != null;
      if (isBatch) {
        final singleId = raw['missionId'] ?? raw['id'];
        final hasSingleId = singleId is String && singleId.trim().isNotEmpty;
        final input = _pick(
          raw,
          {
            'action': raw['mode'] ?? raw['action'] ?? 'cancel',
            if (raw['missionIds'] == null && hasSingleId)
              'missionIds': [singleId],
          },
          keys: ['all', 'missionIds', 'goalId', 'beforeDate', 'phase'],
        );
        _require(input, ['action'], 'mission(delete, batch)');
        return ResolvedToolCall(
          legacyName: 'manageMissions',
          input: input,
          readOnly: false,
        );
      }
      final input = _pick(raw, {'missionId': raw['missionId'] ?? raw['id']});
      _require(input, ['missionId'], 'mission(delete)');
      return ResolvedToolCall(
        legacyName: 'cancelMission',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 mission method: $method');
  }
}

ResolvedToolCall _resolveRecord(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'record',
  );
  final scope = raw['scope'] as String?;
  final recordId = raw['recordId'] ?? raw['record'] ?? raw['id'];
  switch (method) {
    case 'get':
      return ResolvedToolCall(
        legacyName: 'getRecord',
        input: _pick(
          raw,
          {'record': recordId},
          keys: [
            'goalId',
            'nodeId',
            'missionId',
            'date',
            'content',
            'contentOffset',
            'offset',
            'limit',
            'imageQuestion',
          ],
        ),
        readOnly: true,
      );
    case 'post':
      if (scope == 'material') {
        final input = _pick(
          raw,
          {'recordId': recordId},
          keys: ['missionId'],
        );
        _require(input, ['recordId', 'missionId'], 'record(post, material)');
        return ResolvedToolCall(
          legacyName: 'useRecordAsMaterial',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'analysis') {
        final input = _pick(
          raw,
          {'scope': raw['targetType'], 'id': raw['targetId'] ?? raw['id']},
          keys: ['closing', 'basis'],
        );
        _require(input, ['scope', 'id'], 'record(post, analysis)');
        return ResolvedToolCall(
          legacyName: 'retryAnalysis',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'record') {
        throw ToolRejected('invalid_input', 'record(post) 不支持 scope=$scope');
      }
      final input = _pick(
        raw,
        {},
        keys: ['content', 'type', 'goalId', 'nodeId', 'missionId'],
      );
      _require(input, ['content'], 'record(post)');
      return ResolvedToolCall(
        legacyName: 'saveRecord',
        input: input,
        readOnly: false,
      );
    case 'update':
      if (scope == 'ownership') {
        final input = _pick(
          raw,
          {'recordId': recordId},
          keys: ['goalId', 'nodeId'],
        );
        _require(input, ['recordId'], 'record(update, ownership)');
        return ResolvedToolCall(
          legacyName: 'setRecordOwnership',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'record') {
        throw ToolRejected('invalid_input', 'record(update) 不支持 scope=$scope');
      }
      final input = _pick(
        raw,
        {'recordId': recordId},
        keys: ['content'],
      );
      _require(input, ['recordId', 'content'], 'record(update)');
      return ResolvedToolCall(
        legacyName: 'updateRecord',
        input: input,
        readOnly: false,
      );
    case 'delete':
      final input = _pick(raw, {'recordId': recordId});
      _require(input, ['recordId'], 'record(delete)');
      return ResolvedToolCall(
        legacyName: 'deleteRecord',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 record method: $method');
  }
}

ResolvedToolCall _resolveMemory(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'memory',
  );
  switch (method) {
    case 'get':
      return ResolvedToolCall(
        legacyName: 'getNotes',
        input: _pick(
          raw,
          {},
          keys: ['scope', 'goalId', 'title', 'search', 'fullContent'],
        ),
        readOnly: true,
      );
    case 'post':
    case 'update':
      final input = _pick(
        raw,
        {},
        keys: [
          'scope',
          'goalId',
          'title',
          'content',
          'origin',
          'basis',
          'sourceRefs',
          'expiresAt',
          'expectedRevision',
        ],
      );
      _require(input, ['title', 'content'], 'memory($method)');
      return ResolvedToolCall(
        legacyName: 'writeNote',
        input: input,
        readOnly: false,
      );
    case 'delete':
      final input = _pick(
        raw,
        {},
        keys: ['id', 'scope', 'goalId', 'title'],
      );
      if (!input.containsKey('id') && !input.containsKey('title')) {
        throw const ToolRejected(
          'invalid_input',
          'memory(delete) 需要提供 title（及 scope/goalId）或 id',
        );
      }
      return ResolvedToolCall(
        legacyName: 'forgetNote',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 memory method: $method');
  }
}

ResolvedToolCall _resolveSkill(Map<String, Object?> raw) {
  final method = raw['method'] is String
      ? (raw['method'] as String).trim()
      : 'get';
  switch (method) {
    case 'get':
      final name = raw['name'];
      if (name != null) {
        return ResolvedToolCall(
          legacyName: 'loadSkill',
          input: _pick(raw, {'name': name}, keys: ['goalId']),
          readOnly: true,
        );
      }
      return ResolvedToolCall(
        legacyName: 'listSkills',
        input: _pick(raw, {}, keys: ['scope', 'goalId', 'search']),
        readOnly: true,
      );
    case 'post':
    case 'update':
      if (raw['scope'] == 'outcome') {
        final input = _pick(
          raw,
          {},
          keys: ['applicationId', 'outcomeStatus', 'note', 'goalId'],
        );
        _require(
          input,
          ['applicationId', 'outcomeStatus'],
          'skill($method, outcome)',
        );
        return ResolvedToolCall(
          legacyName: 'evaluateSkillOutcome',
          input: input,
          readOnly: false,
        );
      }
      final input = _pick(
        raw,
        {},
        keys: [
          'id',
          'name',
          'description',
          'content',
          'scope',
          'goalId',
          'status',
          'expectedOutcome',
          'evidenceRefs',
          'reason',
          'expectedRevision',
        ],
      );
      if (method == 'post') {
        _require(
          input,
          ['name', 'description', 'content'],
          'skill(post)',
        );
      } else if (!input.containsKey('name') && !input.containsKey('id')) {
        throw const ToolRejected(
          'invalid_input',
          'skill(update) 需要提供 name 或 id',
        );
      }
      return ResolvedToolCall(
        legacyName: 'saveSkill',
        input: input,
        readOnly: false,
      );
    case 'delete':
      final input = _pick(raw, {}, keys: ['id', 'name', 'mode', 'goalId']);
      if (!input.containsKey('id') && !input.containsKey('name')) {
        throw const ToolRejected('invalid_input', 'skill(delete) 需要提供 name 或 id');
      }
      return ResolvedToolCall(
        legacyName: 'manageSkill',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 skill method: $method');
  }
}

ResolvedToolCall _resolveLibrary(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'library',
  );
  final scope = raw['scope'] as String?;
  final fileId = raw['fileId'] ?? raw['id'];
  switch (method) {
    case 'get':
      if (scope == 'read') {
        final input = _pick(
          raw,
          {'fileId': fileId},
          keys: [
            'offset',
            'page',
            'query',
            'startLine',
            'endLine',
            'startChar',
            'maxChars',
            'limit',
          ],
        );
        _require(input, ['fileId'], 'library(get, read)');
        return ResolvedToolCall(
          legacyName: 'readPlanningFile',
          input: input,
          readOnly: true,
        );
      }
      if (scope == 'outline') {
        final input = _pick(raw, {'fileId': fileId}, keys: ['offset', 'limit']);
        _require(input, ['fileId'], 'library(get, outline)');
        return ResolvedToolCall(
          legacyName: 'getPlanningOutline',
          input: input,
          readOnly: true,
        );
      }
      if (scope == 'info' || (scope == null && fileId != null)) {
        final input = _pick(raw, {'fileId': fileId});
        _require(input, ['fileId'], 'library(get, info)');
        return ResolvedToolCall(
          legacyName: 'getPlanningFile',
          input: input,
          readOnly: true,
        );
      }
      if (scope != null && scope != 'list') {
        throw ToolRejected('invalid_input', 'library(get) 不支持 scope=$scope');
      }
      return ResolvedToolCall(
        legacyName: 'listPlanningFiles',
        input: _pick(raw, {}, keys: ['offset', 'query', 'limit']),
        readOnly: true,
      );
    case 'post':
      if (scope == 'create') {
        final input = _pick(raw, {}, keys: ['name', 'content', 'overwrite']);
        _require(input, ['name'], 'library(post, create)');
        if (input['content'] == null) {
          throw const ToolRejected(
            'invalid_input',
            'library(post, create) 缺少必填参数：content（可传空字符串先建文件再 append）',
          );
        }
        return ResolvedToolCall(
          legacyName: 'createPlanningFile',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'inspectPage') {
        final input = _pick(
          raw,
          {'fileId': fileId},
          keys: ['page', 'question', 'executionBasis'],
        );
        _require(input, [
          'fileId',
          'page',
          'question',
          'executionBasis',
        ], 'library(post, inspectPage)');
        return ResolvedToolCall(
          legacyName: 'inspectPlanningPage',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'delegate') {
        final input = _pick(
          raw,
          {'fileId': fileId},
          keys: ['offset', 'request', 'executionBasis'],
        );
        _require(input, [
          'fileId',
          'offset',
          'request',
          'executionBasis',
        ], 'library(post, delegate)');
        return ResolvedToolCall(
          legacyName: 'delegatePlanningFile',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'append' || scope == 'replace') {
        throw ToolRejected(
          'invalid_input',
          'library(post) 不支持 scope=$scope；追加或修改已有文件请改用 method="update", scope="$scope"（post 可用 create / processPage / inspectPage / delegate）',
        );
      }
      if (scope != null && scope != 'processPage') {
        throw ToolRejected(
          'invalid_input',
          'library(post) 不支持 scope=$scope，可用 create / processPage / inspectPage / delegate',
        );
      }
      if (scope == null &&
          (raw['name'] != null || raw['content'] != null) &&
          raw['page'] == null) {
        throw const ToolRejected(
          'invalid_input',
          'library(post) 新建资料文件必须显式指定 scope="create"（并传 name 和 content）',
        );
      }
      final input = _pick(
        raw,
        {
          'fileId': fileId,
          'method': raw['mode'] ?? raw['ocrMethod'] ?? 'automatic',
        },
        keys: ['page'],
      );
      _require(input, [
        'fileId',
        'page',
        'method',
      ], 'library(post, processPage)');
      return ResolvedToolCall(
        legacyName: 'processPlanningPage',
        input: input,
        readOnly: true,
      );
    case 'update':
      if (scope == 'append') {
        final input = _pick(
          raw,
          {'fileId': fileId},
          keys: ['content', 'ensureNewline'],
        );
        _require(input, ['fileId'], 'library(update, append)');
        if (input['content'] is! String) {
          throw const ToolRejected(
            'invalid_input',
            'library(update, append) 缺少必填参数：content（字符串）',
          );
        }
        return ResolvedToolCall(
          legacyName: 'appendPlanningFile',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'replace') {
        final input = _pick(
          raw,
          {'fileId': fileId},
          keys: ['content', 'oldText', 'newText', 'startLine', 'endLine'],
        );
        _require(input, ['fileId'], 'library(update, replace)');
        final hasOld = input['oldText'] != null;
        final hasNew = input['newText'] != null;
        if (hasOld != hasNew) {
          throw const ToolRejected(
            'invalid_input',
            'library(update, replace) 精确替换需要同时提供 oldText 和 newText',
          );
        }
        final hasExact = hasOld && hasNew;
        final hasStart = input['startLine'] != null;
        final hasEnd = input['endLine'] != null;
        if (!hasExact && hasEnd && !hasStart) {
          throw const ToolRejected(
            'invalid_input',
            'library(update, replace) 按行替换需要同时提供 startLine 和 endLine',
          );
        }
        final hasLineRange = hasStart;
        final hasContent = input['content'] != null;
        if (!hasExact && !hasLineRange && !hasContent) {
          throw const ToolRejected(
            'invalid_input',
            'library(update, replace) 需要提供 content、oldText+newText 或 startLine',
          );
        }
        return ResolvedToolCall(
          legacyName: 'replacePlanningFile',
          input: input,
          readOnly: false,
        );
      }
      if (scope != null && scope != 'mark') {
        throw ToolRejected(
          'invalid_input',
          'library(update) 不支持 scope=$scope，可用 append（追加正文）/ replace（修改正文）/ mark（保存阅读书签）',
        );
      }
      if (raw['content'] != null ||
          raw['oldText'] != null ||
          raw['newText'] != null ||
          raw['startLine'] != null ||
          raw['endLine'] != null) {
        throw const ToolRejected(
          'invalid_input',
          'library(update) 修改或追加文件正文必须显式指定 scope="append" 或 scope="replace"，不能落入书签更新',
        );
      }
      final input = _pick(raw, {'fileId': fileId}, keys: ['position', 'label']);
      _require(input, ['fileId', 'position'], 'library(update, mark)');
      return ResolvedToolCall(
        legacyName: 'markPlanningFile',
        input: input,
        readOnly: false,
      );
    case 'delete':
      if (scope != null && scope != 'file' && scope != 'delete') {
        throw ToolRejected(
          'invalid_input',
          'library(delete) 不支持 scope=$scope，可用 file / delete 或省略',
        );
      }
      final input = _pick(raw, {'fileId': fileId}, keys: ['name']);
      _require(input, ['fileId'], 'library(delete)');
      return ResolvedToolCall(
        legacyName: 'deletePlanningFile',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 library method: $method');
  }
}

ResolvedToolCall _resolvePersona(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'update'},
    toolName: 'persona',
  );
  if (method == 'get') {
    return ResolvedToolCall(
      legacyName: 'getAssistantPersona',
      input: _pick(raw, {}, keys: ['includeHistory']),
      readOnly: true,
    );
  }
  if (raw['revisionId'] != null) {
    final input = _pick(raw, {}, keys: ['revisionId']);
    _require(input, ['revisionId'], 'persona(update, rollback)');
    return ResolvedToolCall(
      legacyName: 'rollbackAssistantPersona',
      input: input,
      readOnly: false,
    );
  }
  final input = _pick(
    raw,
    {},
    keys: [
      'name',
      'userAddress',
      'rolePreset',
      'rolePrompt',
      'replyStylePreset',
      'replyStylePrompt',
    ],
  );
  // 兼容旧参数名，统一映射到 rolePrompt / replyStylePrompt。
  if (!input.containsKey('rolePrompt')) {
    if (raw.containsKey('customRole')) {
      input['rolePrompt'] = raw['customRole'];
    } else if (raw.containsKey('roleMarkdown')) {
      input['rolePrompt'] = raw['roleMarkdown'];
    }
  }
  if (!input.containsKey('replyStylePrompt') &&
      raw.containsKey('customReplyStyle')) {
    input['replyStylePrompt'] = raw['customReplyStyle'];
  }
  return ResolvedToolCall(
    legacyName: 'updateAssistantPersona',
    input: input,
    readOnly: false,
  );
}

ResolvedToolCall _resolveWeb(Map<String, Object?> raw) {
  final scope = raw['scope'] as String?;
  if (scope == 'fetch' || (scope == null && raw['url'] != null)) {
    final input = _pick(raw, {}, keys: ['url', 'offset']);
    _require(input, ['url'], 'web(fetch)');
    return ResolvedToolCall(
      legacyName: 'fetchWeb',
      input: input,
      readOnly: true,
    );
  }
  final input = _pick(
    raw,
    {},
    keys: ['query', 'domains', 'startDate', 'endDate'],
  );
  _require(input, ['query'], 'web(search)');
  return ResolvedToolCall(
    legacyName: 'searchWeb',
    input: input,
    readOnly: true,
  );
}

ResolvedToolCall _resolveUsage(Map<String, Object?> raw) {
  return ResolvedToolCall(
    legacyName: 'usage_query',
    input: _pick(
      raw,
      {},
      keys: ['range', 'start', 'end', 'group_by', 'package', 'limit'],
    ),
    readOnly: true,
  );
}

ResolvedToolCall _resolvePlanningGoal(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'update', 'post'},
    toolName: 'planningGoal',
  );
  final scope = raw['scope'] is String
      ? (raw['scope']! as String).trim()
      : null;
  switch (method) {
    case 'get':
      return const ResolvedToolCall(
        legacyName: 'getPlanningGoal',
        input: {},
        readOnly: true,
      );
    case 'update':
      final input = _pick(raw, {}, keys: ['steps', 'objective', 'note']);
      _require(input, ['steps'], 'planningGoal(update)');
      return ResolvedToolCall(
        legacyName: 'updatePlanningGoal',
        input: input,
        readOnly: false,
      );
    case 'post':
      if (scope == 'start' || scope == 'create' || scope == 'plan') {
        final input = _pick(
          raw,
          {},
          keys: ['objective', 'steps', 'criteria'],
        );
        _require(input, ['objective'], 'planningGoal(post, start)');
        return ResolvedToolCall(
          legacyName: 'startPlanningGoal',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'verify' || scope == 'complete') {
        final input = _pick(
          raw,
          {},
          keys: ['evidenceSummary', 'deliverableFileIds'],
        );
        _require(input, ['evidenceSummary'], 'planningGoal(post, verify)');
        return ResolvedToolCall(
          legacyName: 'verifyPlanningGoal',
          input: input,
          readOnly: false,
        );
      }
      if (scope == 'block' || scope == 'blocked') {
        final input = _pick(raw, {}, keys: ['code', 'message']);
        _require(input, ['message'], 'planningGoal(post, block)');
        return ResolvedToolCall(
          legacyName: 'blockPlanningGoal',
          input: input,
          readOnly: false,
        );
      }
      throw ToolRejected(
        'invalid_input',
        'planningGoal(post) 不支持 scope=$scope，可用 start / verify / block',
      );
    default:
      throw ToolRejected('invalid_input', '不支持的 planningGoal method: $method');
  }
}

ResolvedToolCall _resolveDevExecute(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post'},
    toolName: 'devExecute',
  );
  final scope = raw['scope'] is String
      ? (raw['scope']! as String).trim()
      : null;
  if (method == 'get') {
    return const ResolvedToolCall(
      legacyName: 'getDevEnvironment',
      input: {},
      readOnly: true,
    );
  }
  if (scope == 'rework') {
    final input = _pick(
      raw,
      {},
      keys: ['taskId', 'instruction', 'expectedDeliverables', 'timeoutMinutes'],
    );
    _require(input, ['taskId', 'instruction'], 'devExecute(post, rework)');
    return ResolvedToolCall(
      legacyName: 'reworkDevTask',
      input: input,
      readOnly: false,
    );
  }
  if (scope != null && scope != 'run') {
    throw ToolRejected(
      'invalid_input',
      'devExecute(post) 不支持 scope=$scope，可用 run / rework',
    );
  }
  final input = _pick(
    raw,
    {},
    keys: [
      'taskTitle',
      'instruction',
      'inputFileIds',
      'projectPath',
      'expectedDeliverables',
      'timeoutMinutes',
      'executionBasis',
    ],
  );
  _require(input, ['taskTitle', 'instruction'], 'devExecute(post, run)');
  return ResolvedToolCall(
    legacyName: 'runDevTask',
    input: input,
    readOnly: false,
  );
}

ResolvedToolCall _resolvePlanningSchedule(Map<String, Object?> raw) {
  final method = _methodOf(
    raw,
    allowed: const {'get', 'post', 'update', 'delete'},
    toolName: 'planningSchedule',
  );
  switch (method) {
    case 'get':
      return const ResolvedToolCall(
        legacyName: 'listPlanningSchedules',
        input: {},
        readOnly: true,
      );
    case 'post':
    case 'update':
      final create = method == 'post';
      final input = _pick(
        raw,
        {},
        keys: [
          if (!create) ...['taskId', 'enabled'],
          'title',
          'prompt',
          'kind',
          'intervalMinutes',
          'hour',
          'minute',
          'weekdays',
          'runAt',
        ],
      );
      final action = 'planningSchedule($method)';
      if (create && raw.containsKey('enabled')) {
        throw const ToolRejected('invalid_input', '新建任务默认启用，enabled 仅用于修改现有任务');
      }
      _require(
        input,
        create ? ['title', 'prompt', 'kind'] : ['taskId'],
        action,
      );
      if (!create && input.length == 1) {
        throw const ToolRejected('invalid_input', '请提供要修改的内容、触发规则或 enabled');
      }
      // 修改时间必须完整指定规则，避免把旧任务的时间参数带入新周期。
      const timeKeys = {
        'intervalMinutes',
        'hour',
        'minute',
        'weekdays',
        'runAt',
      };
      final timeFields = input.keys.where(timeKeys.contains);
      if (input.containsKey('kind') || timeFields.isNotEmpty) {
        final allowed = switch (input['kind']) {
          'at' => ['runAt'],
          'after' || 'every' => ['intervalMinutes'],
          'daily' => ['hour', 'minute'],
          'weekly' => ['hour', 'minute', 'weekdays'],
          _ => throw const ToolRejected('invalid_input', '请提供有效的定时类型 kind'),
        };
        _require(input, allowed.where((k) => k != 'minute').toList(), action);
        if (timeFields.any((key) => !allowed.contains(key))) {
          throw ToolRejected('invalid_input', '当前定时类型只接受 ${allowed.join("、")}');
        }
      }
      return ResolvedToolCall(
        legacyName: create
            ? 'createPlanningSchedule'
            : 'updatePlanningSchedule',
        input: input,
        readOnly: false,
      );
    case 'delete':
      final input = _pick(raw, {}, keys: ['taskId']);
      _require(input, ['taskId'], 'planningSchedule(delete)');
      return ResolvedToolCall(
        legacyName: 'deletePlanningSchedule',
        input: input,
        readOnly: false,
      );
    default:
      throw ToolRejected(
        'invalid_input',
        '不支持的 planningSchedule method: $method',
      );
  }
}

/// 统一工具中文动作标签，供主会话与桌面小窗共用。
String assistantToolActionLabel(
  String toolName,
  Map<String, Object?> input, {
  required bool isWrite,
}) {
  final canonical = tryResolveToolCall(toolName, input)?.legacyName ?? toolName;
  return switch (canonical) {
    'goal' => '目标操作',
    'mission' => '任务操作',
    'record' => '记录操作',
    'memory' => '记忆操作',
    'library' => '资料库操作',
    'persona' => '角色设置',
    'web' => '联网检索',
    'usage' => '应用使用统计',
    'skill' => '技能指南',
    'getPlanningReview' => '读取规划依据',
    'usage_query' => '查询应用使用情况',
    'listSkills' => '查看规划技能',
    'manageMissions' => '批量维护任务',
    'getGoal' => '读取目标与分层摘要',
    'getRecord' => '读取记录',
    'getMemory' || 'getNotes' => '读取助手笔记',
    'getOperation' => '读取操作回执',
    'saveRecord' => '保存记录',
    'setRecordOwnership' => '设置记录归属',
    'useRecordAsMaterial' => '提交记录材料',
    'reportExecution' => '补记执行情况',
    'correctExecutionTime' => '更正实际日期与时段',
    'startMakeup' => '现在补做并保留原排期',
    'saveMemory' || 'writeNote' => '写入助手笔记',
    'manageMemory' || 'forgetNote' => '忘记助手笔记',
    'saveSkill' => '保存独立技能',
    'manageSkill' => '停用或删除技能',
    'evaluateSkillOutcome' => '记录技能实测结果',
    'retryAnalysis' => '更新分析摘要',
    'completeHistory' => '批量补记历史完成',
    'createGoalOutline' => '创建目标与分层大纲',
    'retryMission' => '安排新的尝试',
    'getMission' => '读取任务详情',
    'listGoals' => '查看目标列表',
    'getGoalDetail' => '读取目标与节点',
    'createMission' => '创建任务',
    'rescheduleMission' => '调整任务安排',
    'updateMission' => '修改任务',
    'manageGoal' => '变更目标状态或删除目标',
    'manageGoalNode' => '管理目标节点',
    'updateRecord' => '修改记录正文',
    'deleteRecord' => '删除记录',
    'getAssistantPersona' => '读取助手设定',
    'updateAssistantPersona' => '修改助手设定',
    'rollbackAssistantPersona' => '回滚助手设定',
    'updateGoal' => '修改目标',
    'updateGoalNode' => '修改节点',
    'getGoalNode' => '读取节点',
    'findMissions' => '搜索任务',
    'getMissionContent' => '读取任务片段',
    'getMissionRecords' => '查看任务记录',
    'getMaterial' => '读取材料正文',
    'executeMission' => '提交执行动作',
    'cancelMission' => '取消任务',
    'createGoal' => '创建目标',
    'createGoalNode' => '创建目标节点',
    'getPlanningGoal' => '查看持续目标',
    'startPlanningGoal' => '制定执行计划',
    'updatePlanningGoal' => '更新目标进度',
    'verifyPlanningGoal' => '核验目标完成',
    'blockPlanningGoal' => '标记目标受阻',
    'getDevEnvironment' => '检查开发环境',
    'runDevTask' => '委派开发助手执行',
    'reworkDevTask' => '要求开发助手返工',
    'listPlanningSchedules' => '查看定时任务',
    'createPlanningSchedule' => '创建定时任务',
    'updatePlanningSchedule' => '调整定时任务',
    'deletePlanningSchedule' => '删除定时任务',
    'getSchedule' => '查看日程',
    'planMissions' => '批量安排任务',
    'listPlanningFiles' || 'listPlanningLibrary' => '浏览资料库',
    'getPlanningFile' => '查看资料信息',
    'getPlanningOutline' => '读取资料目录',
    'readPlanningFile' => '读取资料',
    'searchPlanningLibrary' => '检索资料库',
    'createPlanningFile' => '新建资料文件',
    'appendPlanningFile' => '追加资料内容',
    'replacePlanningFile' => '修改资料内容',
    'deletePlanningFile' => '删除资料文件',
    'markPlanningFile' => '保存资料书签',
    'processPlanningPage' => '解析或识别资料页面',
    'inspectPlanningPage' => '视觉查看资料页',
    'delegatePlanningFile' => '委派处理资料',
    'loadSkill' || 'readPlanningSkill' => '读取操作指南',
    'searchWeb' || 'webSearch' => '联网检索',
    'fetchWeb' || 'fetchWebPage' || 'webFetch' => '读取网页',
    _ => isWrite ? '执行写入' : '读取信息',
  };
}
