part of 'assistant_controller.dart';

/// 剥离附件与资料库引用块。剩余文本可能是宿主投递的自动消息。
String userTextWithoutAttachments(UserMessage? message) =>
    message?.content
        .whereType<TextBlock>()
        .where(
          (block) => !block.text.startsWith(AssistantAttachment.textPrefix),
        )
        .map((block) => block.text)
        .join('\n') ??
    '';

/// 持续目标续轮可沿用上次用户陈述。定时投递有自己的指令，不能回溯借用更早的授权。
String? _userStatement(String raw) {
  final text = raw.trim();
  if (text.startsWith('[持续目标自动续轮')) return null;
  if (text.startsWith(_scheduledTaskPrefix)) return '';
  return extractUserStatementText(text);
}

class _AssistantOperations {
  _AssistantOperations(this._controller);
  final AssistantController _controller;

  final _resolvingOutcomes = <AssistantOperation>{};

  bool _hasHistorySource(Map<String, Object?> input) {
    final statement = (input['statement'] as String?)?.trim() ?? '';
    if (statement.isEmpty) {
      return false;
    }
    return _controller._sessions.active?.transcript
            .whereType<UserMessage>()
            .any(
              (message) =>
                  _userStatement(
                    userTextWithoutAttachments(message),
                  )?.contains(statement) ==
                  true,
            ) ??
        false;
  }

  Future<void> resolveUnknownOutcome(String callId) async {
    final session = _controller._sessions._requireSession();
    final operation = _controller._operations[callId];
    if (operation == null ||
        session.unknownOutcomes[callId] == null ||
        !_resolvingOutcomes.add(operation)) {
      return;
    }
    bool current() =>
        _controller._sessions.active == session && !_controller._closed;
    try {
      final output = await _controller._tools.recoverOutcome(
        toolName: operation.toolName,
        idempotencyKey: '${session.id}:$callId',
        input: operation.input,
      );
      if (!current()) return;
      if (output == null) {
        _controller._setError('暂时没有查到可确认的结果，请人工核对后点击「确认已生效」或「未生效，继续会话」');
        return;
      }
      await session.resolveToolOutcome(
        callId,
        output,
        source: 'mission_book_recovery',
      );
      if (!current()) return;
      _controller._sessions._errorMessage = null;
      _controller._sessions._refreshSnapshot();
    } catch (error) {
      if (current()) {
        _controller._setError(userErrorMessage(error, fallback: '结果核对失败，请重试'));
      }
    } finally {
      _resolvingOutcomes.remove(operation);
    }
  }

  /// 当自动核对无法确认结果时，允许用户人工确认是否已生效并解除会话锁定。
  Future<void> acknowledgeUnknownOutcome(
    String callId, {
    required bool committed,
  }) async {
    final session = _controller._sessions._requireSession();
    final operation = _controller._operations[callId];
    if (operation == null ||
        session.unknownOutcomes[callId] == null ||
        !_resolvingOutcomes.add(operation)) {
      return;
    }
    bool current() =>
        _controller._sessions.active == session && !_controller._closed;
    try {
      final output = committed
          ? ToolOutput.success(
              jsonEncode({
                'ok': true,
                'status': 'acknowledged_committed',
                'resolvedByUser': true,
                'message': '用户已人工确认该操作已生效，后续请勿重复执行同一写入。',
              }),
            )
          : ToolOutput.failure(
              'acknowledged_not_committed',
              '用户已人工确认该操作未生效，会话已解锁，可修正参数后重新发起。',
              details: const {
                'resolvedByUser': true,
                'dataChangesCommitted': false,
              },
            );
      await session.resolveToolOutcome(
        callId,
        output,
        source: 'user_acknowledgment',
      );
      if (!current()) return;
      _controller._sessions._errorMessage = null;
      _controller._sessions._refreshSnapshot();
    } catch (error) {
      if (current()) {
        _controller._setError(userErrorMessage(error, fallback: '解除锁定失败，请重试'));
      }
    } finally {
      _resolvingOutcomes.remove(operation);
    }
  }

  Map<String, MissionDetail> _snapshotOriginals(_PendingAuthorization pending) {
    final plan = pending.prepared.snapshot['planOriginals'];
    if (plan is Map<String, MissionDetail>) {
      return plan;
    }
    final detail = pending.prepared.snapshot['detail'];
    if (detail is MissionDetail) {
      return {detail.mission.id: detail};
    }
    return const {};
  }

  String? updateProposal(String callId, Map<String, Object?> input) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) {
      return '这份提案已失效，请重新检查';
    }
    if (routedToolNames.contains(pending.operation.toolName)) {
      for (final fixed in ['method', 'scope', 'mode']) {
        if (input[fixed] != pending.prepared.input[fixed]) {
          return '不能在编辑提案时更改操作类型或范围，请取消后重新提出';
        }
      }
    }
    final resolvedOld = tryResolveToolCall(
      pending.operation.toolName,
      pending.prepared.input,
    );
    final resolvedNew = tryResolveToolCall(pending.operation.toolName, input);
    final canonicalTool = resolvedOld?.legacyName ?? pending.operation.toolName;
    final canonicalOld = resolvedOld?.input ?? pending.prepared.input;
    final canonicalNew = resolvedNew?.input ?? input;

    if (canonicalTool == 'completeHistory' &&
        !_hasHistorySource(canonicalNew)) {
      return '补记依据必须来自本会话的用户原话';
    }
    if (const {
          'forgetNote',
          'manageSkill',
          'manageGoal',
          'manageGoalNode',
          'loadSkill',
          'inspectPlanningPage',
          'delegatePlanningFile',
          'deletePlanningFile',
        }.contains(canonicalTool) &&
        jsonEncode(input) != jsonEncode(pending.prepared.input)) {
      return '范围或操作变化后需要重新查询并提出提案';
    }
    if (canonicalTool == 'planMissions') {
      if (jsonEncode(canonicalNew['basis']) !=
          jsonEncode(canonicalOld['basis'])) {
        return '规划依据变化后需要重新读取并提出计划';
      }
      for (final field in ['intent', 'executionBasis']) {
        if (canonicalNew[field] != canonicalOld[field]) {
          return '不能在编辑计划时更换规划意图或执行依据，请重新提出计划';
        }
      }
      final oldItems = {
        for (final item in AssistantScheduleService.rows(canonicalOld))
          item['itemId']: item,
      };
      if (canonicalNew['items'] is! List) {
        return '计划条目格式无效';
      }
      for (final value in canonicalNew['items'] as List) {
        if (value is! Map) {
          return '计划条目格式无效';
        }
        final old = oldItems[value['itemId']];
        if (old == null) {
          return '不能在编辑时增加未确认的条目，请重新提出计划';
        }
        for (final field in ['kind', 'missionId', 'goalId', 'goalNodeId']) {
          if (value[field] != old[field]) {
            return '不能在编辑时更换任务或归属';
          }
        }
        if ((old['kind'] == 'RESCHEDULE' || old['kind'] == 'SKIP') &&
            value['title'] != old['title']) {
          return '批量改期或跳过保留原任务名称，请使用任务编辑或 UPDATE 修改名称';
        }
      }
    }
    final mutableInput = Map<String, Object?>.of(input);
    if (canonicalTool == 'createMission') {
      final scope = pending.prepared.scope ?? _controller.planningScope;
      if (scope != null) {
        AssistantScheduleService.fillCreateMissionScope(mutableInput, scope);
      }
    }
    for (final key in [
      'id',
      'missionId',
      'goalId',
      'nodeId',
      'goalNodeId',
      'parentNodeId',
      'recordId',
      'fileId',
      'taskId',
      'projectPath',
    ]) {
      if (mutableInput[key] != pending.prepared.input[key]) {
        return '不能在编辑提案时更换操作对象，请取消后重新提出';
      }
    }
    if (canonicalTool == 'completeHistory' &&
        (canonicalNew['beforeDate'] != canonicalOld['beforeDate'] ||
            canonicalNew['afterDate'] != canonicalOld['afterDate'])) {
      return '日期范围变化后需要重新预览，请取消并重新提出';
    }
    final validation = _controller._tools.validate(
      pending.operation.toolName,
      mutableInput,
      planningScope: pending.prepared.scope ?? _controller.planningScope,
      originals: _snapshotOriginals(pending),
    );
    if (validation != null) {
      return validation;
    }
    pending.prepared.input = Map<String, Object?>.unmodifiable(mutableInput);
    pending.operation.input = pending.prepared.input;
    if (canonicalTool == 'planMissions') {
      _recordPlanUserAdjustments(
        pending.prepared,
        newItems: AssistantScheduleService.rows(canonicalNew),
      );
      pending.operation
        .._preview = null
        ..planPreviewReady = false
        ..planPreviewError = null;
    }
    _controller._outputChanged();
    return null;
  }

  Object? _normalizedPlanField(Map<String, Object?> item, String field) {
    final raw = item[field];
    if (field == 'timePolicy') {
      final text = raw is String ? raw.trim() : '';
      return text.isEmpty ? 'FLEXIBLE' : text;
    }
    if (field == 'steps') {
      if (raw is! List) return null;
      final cleaned = [
        for (final step in raw)
          if (step is String && step.trim().isNotEmpty) step.trim(),
      ];
      return cleaned.isEmpty ? null : cleaned;
    }
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    return raw;
  }

  /// 记录用户相对 AI 原始提案所做的真实调整差异（`suggested` → `accepted`），
  /// 保留技能关联与修改事实供 Astra 后续复盘自行理解，仅剔除已被移除或改为 SKIP 的条目。
  void _recordPlanUserAdjustments(
    PreparedToolCall prepared, {
    required List<Map<String, Object?>> newItems,
  }) {
    final rawSuggested = prepared.snapshot['suggestedPlanItems'];
    final suggestedById = <String, Map<String, Object?>>{
      if (rawSuggested is List)
        for (final item in rawSuggested)
          if (item is Map && item['itemId'] is String)
            item['itemId'] as String: Map<String, Object?>.from(item),
    };
    final newById = <String, Map<String, Object?>>{
      for (final item in newItems)
        if (item['itemId'] is String) item['itemId'] as String: item,
    };

    const trackedFields = [
      'kind',
      'title',
      'objective',
      'description',
      'steps',
      'notes',
      'why',
      'scheduledDate',
      'plannedMinutes',
      'timePolicy',
      'fixedStartLocal',
      'location',
    ];
    final adjustmentsByItem = <String, Map<String, Object?>>{};
    for (final entry in newById.entries) {
      final suggested = suggestedById[entry.key];
      if (suggested == null) continue;
      final diff = <String, Object?>{};
      for (final field in trackedFields) {
        final before = _normalizedPlanField(suggested, field);
        final after = _normalizedPlanField(entry.value, field);
        if (jsonEncode(before) != jsonEncode(after)) {
          diff[field] = {'suggested': before, 'accepted': after};
        }
      }
      if (diff.isNotEmpty) {
        adjustmentsByItem[entry.key] = diff;
      }
    }
    if (adjustmentsByItem.isEmpty) {
      prepared.snapshot.remove('userAdjustmentsByItemId');
    } else {
      prepared.snapshot['userAdjustmentsByItemId'] = adjustmentsByItem;
    }

    final rawApplied = prepared.snapshot['appliedSkill'];
    if (rawApplied is! Map) return;
    final rawItemIds = rawApplied['itemIds'];
    if (rawItemIds is! List || rawItemIds.isEmpty) return;
    final surviving = <String>[
      for (final id in rawItemIds.whereType<String>())
        if (newById[id] != null && newById[id]!['kind'] != 'SKIP') id,
    ];
    if (surviving.length == rawItemIds.length) return;
    if (surviving.isEmpty) {
      prepared.snapshot.remove('appliedSkill');
    } else {
      prepared.snapshot['appliedSkill'] = <String, Object?>{
        ...Map<String, Object?>.from(rawApplied),
        'itemIds': surviving,
      };
    }
  }

  Future<String?> refreshPlanPreview(String callId) async {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) {
      return '这份计划已失效';
    }
    final operation = pending.operation;
    final preview = Future.sync(
      () => _controller._tools.previewPlan(pending.prepared),
    );
    operation
      .._preview = preview
      ..planPreviewReady = false
      ..planPreviewError = null;
    _controller._outputChanged();
    try {
      final conflicts = await preview;
      if (operation._preview == preview) {
        operation
          ..planConflicts = conflicts
          ..planPreviewReady = true;
      }
    } catch (failure) {
      if (operation._preview == preview) {
        operation.planPreviewError = '计划检查失败：$failure';
      }
    } finally {
      if (operation._preview == preview) {
        operation._preview = null;
        _controller._outputChanged();
      }
    }
    return operation.planPreviewError;
  }

  String _canonicalTool(String name, Map<String, Object?> input) =>
      tryResolveToolCall(name, input)?.legacyName ?? name;

  String? confirmProposal(String callId) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) {
      return '这份提案已失效，请重新检查';
    }
    final canonical = _canonicalTool(
      pending.operation.toolName,
      pending.prepared.input,
    );
    if (canonical == 'completeHistory' &&
        !_hasHistorySource(pending.prepared.input)) {
      return '补记依据必须来自本会话的用户原话';
    }
    if (canonical == 'planMissions' && !pending.operation.canConfirmPlan) {
      return '请先完成计划检查并调整有冲突的安排';
    }
    final validation = canonical == 'loadSkill'
        ? null
        : _controller._tools.validate(
            pending.operation.toolName,
            pending.prepared.input,
            planningScope: pending.prepared.scope ?? _controller.planningScope,
            originals: _snapshotOriginals(pending),
          );
    if (validation != null) {
      return validation;
    }
    if (canonical == 'runDevTask' || canonical == 'reworkDevTask') {
      final projectPath = canonical == 'runDevTask'
          ? pending.prepared.input['projectPath']
          : pending.prepared.snapshot['externalProjectPath'];
      if (projectPath is String && projectPath.trim().isNotEmpty) {
        _controller._authorizeProjectDirForCurrentSession(projectPath);
      }
    }
    pending.approve();
    _controller._outputChanged();
    if (pending.proactive) unawaited(_executeProactivePlan(pending));
    return null;
  }

  void registerProactivePlan(
    PreparedToolCall prepared,
    AssistantOperation operation,
  ) {
    final callId = operation.callId;
    _bindProposal(operation, prepared);
    _controller._operations[callId] = operation;
    _controller._pending[callId] = _PendingAuthorization(
      operation,
      proactive: true,
    );
  }

  void _bindProposal(AssistantOperation operation, PreparedToolCall prepared) {
    operation
      .._prepared = prepared
      ..input = prepared.input
      ..targetTitle = prepared.snapshot['targetTitle'] as String?
      ..historyMissions =
          prepared.snapshot['historyMissions'] as List<MissionDetail>? ??
          const []
      ..historyExcluded =
          prepared.snapshot['historyExcluded'] as List<MissionDetail>? ??
          const []
      ..missionBefore = prepared.snapshot['detail'] as MissionDetail?
      ..status = AssistantOperationStatus.waitingConfirmation;
    if (_canonicalTool(operation.toolName, prepared.input) == 'planMissions') {
      final resolvedInput =
          tryResolveToolCall(operation.toolName, prepared.input)?.input ??
          prepared.input;
      prepared.snapshot['suggestedPlanItems'] ??= [
        for (final row in AssistantScheduleService.rows(resolvedInput))
          Map<String, Object?>.from(row),
      ];
      operation
        ..planConflicts =
            prepared.snapshot['planConflicts'] as List<ScheduleConflict>
        ..planOriginals =
            prepared.snapshot['planOriginals'] as Map<String, MissionDetail>
        ..planningBasis = prepared.planningBasis
        ..planPreviewReady = true;
    }
  }

  Future<void> _executeProactivePlan(_PendingAuthorization pending) async {
    final operation = pending.operation;
    final callId = operation.callId;
    final sessionId = _controller.currentSessionId;
    late final ToolOutput output;
    try {
      if (!await _controller._isPreparedProactiveBasisCurrent(
        pending.prepared,
      )) {
        throw const ToolRejected(
          'planning_basis_stale',
          AssistantController._proactiveStaleMessage,
        );
      }
      final result = await _controller._tools.applyPreparedPlan(
        pending.prepared,
        callId,
        sessionId: sessionId,
        operationId:
            pending.prepared.snapshot['decisionOperationId'] as String?,
      );
      output = result.blocked
          ? ToolOutput.failure(
              'plan_blocked',
              '排期冲突，整份计划未保存',
              details: jsonDecode(result.output.text) as Map<String, Object?>,
            )
          : result.output;
    } on ToolRejected catch (error) {
      output = ToolOutput.failure(error.code, error.message);
    } catch (error) {
      output = ToolOutput.failure(
        'plan_failed',
        userErrorMessage(error, fallback: '计划执行失败，请重试'),
      );
    }
    if (sessionId != null) {
      try {
        await _controller._sessions.appendToolResultToSession(
          sessionId,
          ToolResultMessage(
            toolCallId: callId,
            toolName: operation.toolName,
            text: output.text,
            isError: output.isError,
            errorCode: output.errorCode,
          ),
        );
      } catch (error) {
        debugPrint('主动计划结果写回失败：$error');
      }
    }
    if (_controller._pending[callId] == pending) {
      _controller._pending.remove(callId);
      if (operation.output == null) {
        _finish(callId, output.text, output.isError, output.errorCode);
      }
      _controller._outputChanged();
    }
  }

  void cancelProposal(String callId) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) {
      return;
    }
    pending.deny('用户取消了这份操作提案');
    if (pending.proactive) {
      pending.operation._prepared = null;
      _controller._pending.remove(callId);
      unawaited(_controller._sessions.cancelProactiveTurn());
    }
    _controller._outputChanged();
  }

  Future<ToolDecision> _authorize(
    ToolDefinition tool,
    ToolCallBlock call,
    CancellationToken cancellation,
  ) async {
    final toolName = tool.name;
    final canonical =
        tryResolveToolCall(toolName, call.input)?.legacyName ?? toolName;
    if (canonical == 'loadSkill') {
      final name = call.input['name'];
      final isBuiltin =
          name is String &&
          _controller.skills.skills.any((s) => s.name == name.trim());
      if (isBuiltin) {
        return const ToolDecision.allow();
      }
    }
    String? resolvedExternalProjectPath;
    final AssistantPermissionDecision decision;
    final bool isWrite;
    try {
      final resolved = tryResolveToolCall(toolName, call.input);
      final canonicalInput = resolved?.input ?? call.input;
      // 补记依据必须来自本会话用户原话，属于内容校验而非入口特判。
      if ((resolved?.legacyName ?? toolName) == 'completeHistory' &&
          !_hasHistorySource(canonicalInput)) {
        return const ToolDecision.deny('补记依据必须来自本会话的用户原话');
      }
      if (canonical == 'reworkDevTask') {
        final taskId = (canonicalInput['taskId'] as String?)?.trim() ?? '';
        final task = taskId.isEmpty
            ? null
            : await _controller._executionOrchestrator?.inspectTask(taskId);
        if (task != null) {
          final activeSessionId = _controller.currentSessionId ?? 'planning';
          if (task.planningSessionId.isNotEmpty &&
              task.planningSessionId != activeSessionId) {
            return const ToolDecision.deny(
              '该开发任务属于其他规划会话，不能跨会话返工。',
              code: 'session_mismatch',
            );
          }
          if (!task.isIsolated) {
            resolvedExternalProjectPath = task.workingDirectory;
          }
        }
      } else if (canonical == 'runDevTask') {
        final rawPath = canonicalInput['projectPath'];
        if (rawPath is String && rawPath.trim().isNotEmpty) {
          resolvedExternalProjectPath = rawPath.trim();
        }
      }
      isWrite = _controller._tools.isWriteTool(toolName, call.input);
      final userMessage = _controller._sessions.active?.transcript
          .whereType<UserMessage>()
          .lastOrNull;
      final userText = userTextWithoutAttachments(userMessage);
      if (canonical == 'createPlanningSchedule' &&
          userText.trimLeft().startsWith(_scheduledTaskPrefix)) {
        return const ToolDecision.deny('这是到期投递，请执行本次指令，不要递归创建定时任务。');
      }
      decision = decideAssistantToolPermission(
        toolName: toolName,
        isWrite: isWrite,
        input: call.input,
        permissionMode: _controller._settings.permissionMode,
        planningStrategy: _controller._settings.planningStrategy,
        planningAuthorization: _controller._settings.planningAuthorization,
        entryPoint: _controller.toolEntryPoint,
        userMessageText: _userStatement(userText),
        authorizedProjectDirs: _controller._currentAuthorizedProjectDirs,
        externalProjectPath: resolvedExternalProjectPath,
      );
    } on AgentCancelled {
      rethrow;
    } on AgentPersistenceException {
      rethrow;
    } catch (error) {
      debugPrint('工具授权检查异常（$toolName）：${error.runtimeType}');
      return const ToolDecision.deny(
        '工具授权检查失败，未执行，可重试',
        code: 'authorization_failed',
      );
    }
    if (decision.outcome == AssistantPermissionOutcome.reject) {
      return ToolDecision.deny(
        decision.message ?? '当前操作未获授权',
        code: decision.reasonCode,
      );
    }
    if (decision.outcome == AssistantPermissionOutcome.allow && !isWrite) {
      return const ToolDecision.allow();
    }
    final session = _controller._sessions.active;
    final PreparedToolCall prepared;
    try {
      final proposal = await _controller._tools.prepare(
        tool.name,
        call.input,
        sessionId: _controller.currentSessionId,
        planningScope: _controller.planningScope,
      );
      if (canonical == 'updatePlanningSchedule' ||
          canonical == 'deletePlanningSchedule') {
        final service = _controller.planningSchedules!;
        await service.ensureLoaded();
        final target = service.tasks
            .where((task) => task.id == proposal.input['taskId'])
            .firstOrNull;
        if (target == null) {
          throw const ToolRejected('not_found', '未找到定时任务，请重新查询任务编号');
        }
        prepared = PreparedToolCall(
          proposal.input,
          snapshot: {
            'targetTitle': '${target.title} · ${target.scheduleSummary}',
            'schedule': target,
          },
        );
      } else {
        prepared = proposal;
      }
    } on ToolRejected catch (error) {
      return ToolDecision.deny(
        error.message,
        code: error.code,
        details: error.details,
      );
    } on AgentCancelled {
      rethrow;
    } on AgentPersistenceException {
      rethrow;
    } on TimeoutException {
      return const ToolDecision.deny(
        '读取工具所需数据超时，未执行，可稍后重试',
        code: 'preparation_timeout',
        details: {'retryable': true},
      );
    } catch (error) {
      debugPrint('工具准备异常（${tool.name}）：${error.runtimeType}');
      return const ToolDecision.deny(
        '工具准备失败，未执行。请检查数据来源，勿反复修改相同参数',
        code: 'preparation_failed',
      );
    }
    cancellation.throwIfCancelled();
    if (_controller._closed || session != _controller._sessions.active) {
      return const ToolDecision.deny('会话已切换');
    }
    if (resolvedExternalProjectPath != null) {
      prepared.snapshot['externalProjectPath'] = resolvedExternalProjectPath;
      prepared.snapshot['targetTitle'] ??= canonical == 'reworkDevTask'
          ? '在外部目录返工开发任务 · $resolvedExternalProjectPath'
          : '在外部目录执行开发任务 · $resolvedExternalProjectPath';
    }
    final operation = _operationFor(call);
    _bindProposal(operation, prepared);
    if (decision.outcome == AssistantPermissionOutcome.allow) {
      operation.status = AssistantOperationStatus.running;
      return ToolDecision.allowWithInput(prepared.input);
    }
    operation
      ..permissionReasonCode = decision.reasonCode
      ..permissionMessage = decision.message
      ..entryPoint = _controller.toolEntryPoint;
    final pending = _PendingAuthorization(operation);
    _controller._pending[call.id] = pending;
    _controller._outputChanged();
    try {
      return await cancellation.wait(pending.completer.future);
    } finally {
      if (_controller._pending[call.id] == pending) {
        _controller._pending.remove(call.id);
        pending.deny('已取消');
        _controller._outputChanged();
      }
    }
  }

  @visibleForTesting
  Future<ToolDecision>? pendingDecision(String callId) =>
      _controller._pending[callId]?.completer.future;

  PreparedToolCall _resolveCall(String callId) {
    final prepared = _controller._operations[callId]?._prepared;
    if (prepared == null) {
      throw StateError('找不到这次操作的固定提案');
    }
    return prepared;
  }

  AssistantOperation _operationFor(ToolCallBlock call) =>
      _controller._operations[call.id] ??= AssistantOperation(
        callId: call.id,
        toolName: call.name,
        input: call.input,
        isWrite: _controller._tools.isWriteTool(call.name, call.input),
      );

  /// 同一会话的日志只追加。首次进入重放全部，后续只处理新增调用、结果和核对通知。
  void appendMessages(AgentSession session, Iterable<AgentMessage> messages) {
    for (final message in messages) {
      if (message is AssistantMessage) {
        for (final call in message.toolCalls) {
          _operationFor(session.executedCall(call.id) ?? call);
        }
      } else if (message is ToolResultMessage) {
        _finish(
          message.toolCallId,
          message.text,
          message.isError,
          message.errorCode,
        );
      } else if (message is ContextMessage) {
        final resolution = session.resolutionForNotice(message.id);
        if (resolution == null) continue;
        final (id, result) = resolution;
        _finish(id, result.text, result.isError, result.errorCode);
      }
    }
  }

  void _finish(String id, String text, bool isError, String? code) {
    final operation = _controller._operations[id];
    if (operation == null) return;
    var blocked = false;
    if (!isError && code == null) {
      try {
        final decoded = jsonDecode(text);
        blocked = decoded is Map && decoded['status'] == 'blocked';
      } on FormatException {
        // 普通文本结果不含结构化状态。
      }
    }
    operation
      .._prepared = null
      ..output = text
      ..error = code
      ..status = switch (code) {
        'outcome_unknown' => AssistantOperationStatus.unknown,
        'permission_denied' ||
        'proposal_cancelled' ||
        'cancelled' => AssistantOperationStatus.cancelled,
        null when !isError && !blocked => AssistantOperationStatus.succeeded,
        _ => AssistantOperationStatus.failed,
      };
  }
}
