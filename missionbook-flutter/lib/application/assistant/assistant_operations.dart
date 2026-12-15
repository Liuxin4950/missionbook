part of 'assistant_controller.dart';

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
            .any((message) => message.text.contains(statement)) ??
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
        _controller._setError('暂时没有查到可确认的结果，请打开原任务或目标人工核对');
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
    if (pending.operation.toolName == 'completeHistory' &&
        !_hasHistorySource(input)) {
      return '补记依据必须来自本会话的用户原话';
    }
    if (pending.operation.toolName == 'manageMemory' &&
        jsonEncode(input) != jsonEncode(pending.prepared.input)) {
      return '选择范围变化后需要重新查询并提出操作';
    }
    if (pending.operation.toolName == 'saveMemory') {
      for (final field in ['id', 'selectionId', 'itemId']) {
        if (input[field] != pending.prepared.input[field]) {
          return '记忆更正对象或读取版本不能在确认卡中更换，请重新查询并提出更正';
        }
      }
    }
    if (pending.operation.toolName == 'planMissions') {
      if (jsonEncode(input['basis']) !=
          jsonEncode(pending.prepared.input['basis'])) {
        return '规划依据变化后需要重新读取并提出计划';
      }
      for (final field in ['intent', 'executionBasis']) {
        if (input[field] != pending.prepared.input[field]) {
          return '不能在编辑计划时更换规划意图或执行依据，请重新提出计划';
        }
      }
      final oldItems = {
        for (final item in AssistantScheduleService.rows(
          pending.prepared.input,
        ))
          item['itemId']: item,
      };
      if (input['items'] is! List) {
        return '计划条目格式无效';
      }
      for (final value in input['items'] as List) {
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
    if (pending.operation.toolName == 'createMission') {
      final scope = pending.prepared.scope ?? _controller.planningScope;
      if (scope != null) {
        AssistantScheduleService.fillCreateMissionScope(input, scope);
      }
    }
    for (final key in ['missionId', 'goalId', 'nodeId']) {
      if (input[key] != pending.prepared.input[key]) {
        return '不能在编辑提案时更换操作对象，请取消后重新提出';
      }
    }
    if (pending.operation.toolName == 'completeHistory' &&
        (input['beforeDate'] != pending.prepared.input['beforeDate'] ||
            input['afterDate'] != pending.prepared.input['afterDate'])) {
      return '日期范围变化后需要重新预览，请取消并重新提出';
    }
    final validation = _controller._tools.validate(
      pending.operation.toolName,
      input,
      planningScope: pending.prepared.scope ?? _controller.planningScope,
      originals: _snapshotOriginals(pending),
    );
    if (validation != null) {
      return validation;
    }
    pending.prepared.input = Map<String, Object?>.unmodifiable(input);
    pending.operation.input = pending.prepared.input;
    if (pending.operation.toolName == 'planMissions') {
      pending.operation
        .._preview = null
        ..planPreviewReady = false
        ..planPreviewError = null;
    }
    _controller._outputChanged();
    return null;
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

  String? confirmProposal(String callId) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) {
      return '这份提案已失效，请重新检查';
    }
    if (pending.operation.toolName == 'completeHistory' &&
        !_hasHistorySource(pending.prepared.input)) {
      return '补记依据必须来自本会话的用户原话';
    }
    if (pending.operation.toolName == 'planMissions' &&
        !pending.operation.canConfirmPlan) {
      return '请先完成计划检查并调整有冲突的安排';
    }
    final validation = _controller._tools.validate(
      pending.operation.toolName,
      pending.prepared.input,
      planningScope: pending.prepared.scope ?? _controller.planningScope,
      originals: _snapshotOriginals(pending),
    );
    if (validation != null) {
      return validation;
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
    if (operation.toolName == 'planMissions') {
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
            toolName: 'planMissions',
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
    // Packaged guides contain no private user data or side effects.
    if (_controller.skills.tools.any((t) => identical(t.definition, tool))) {
      return const ToolDecision.allow();
    }
    if (_controller._sessions._confirmExternalWrites &&
        (toolName == 'createMission' ||
            (toolName == 'updateMission' &&
                call.input.keys.any(
                  const {
                    'scheduledDate',
                    'fixedStartLocal',
                    'plannedMinutes',
                  }.contains,
                )))) {
      return const ToolDecision.deny(
        '悬浮日程需使用 planMissions，即使只安排一项，以便核对时间和显示确认。',
      );
    }
    if (toolName == 'completeHistory' && !_hasHistorySource(call.input)) {
      return const ToolDecision.deny('补记依据必须来自本会话的用户原话');
    }
    if (toolName == 'planMissions' && call.input['intent'] == 'EXECUTE') {
      final basis = call.input['executionBasis'];
      final userMessage = _controller._sessions.active?.transcript
          .whereType<UserMessage>()
          .lastOrNull;
      final userText =
          userMessage?.content
              .whereType<TextBlock>()
              .where(
                (block) =>
                    !block.text.startsWith(AssistantAttachment.textPrefix),
              )
              .map((block) => block.text)
              .join('\n') ??
          '';
      if (basis is! String ||
          basis.trim().isEmpty ||
          !userText.contains(basis)) {
        return const ToolDecision.deny(
          '执行依据必须逐字来自当前用户消息；没有明确写入委托时改用 PLAN 展示提案。',
          code: 'invalid_execution_basis',
        );
      }
    }
    final isWrite = _controller._tools.isWriteTool(toolName);
    if (!isWrite &&
        !_controller._settings.permissionMode.requiresConfirmation(
          isWrite: false,
        )) {
      return const ToolDecision.allow();
    }
    final session = _controller._sessions.active;
    final PreparedToolCall prepared;
    try {
      prepared = await _controller._tools.prepare(
        tool.name,
        call.input,
        sessionId: _controller.currentSessionId,
        planningScope: _controller.planningScope,
      );
    } on ToolRejected catch (error) {
      return ToolDecision.deny(error.message, code: error.code);
    }
    cancellation.throwIfCancelled();
    if (_controller._closed || session != _controller._sessions.active) {
      return const ToolDecision.deny('会话已切换');
    }
    final operation = _operationFor(call);
    _bindProposal(operation, prepared);
    final planOnly =
        toolName == 'planMissions' && prepared.input['intent'] != 'EXECUTE';
    if (!planOnly &&
        !(isWrite && _controller._sessions._confirmExternalWrites) &&
        !_controller._settings.permissionMode.requiresConfirmation(
          isWrite: isWrite,
        )) {
      operation.status = AssistantOperationStatus.running;
      return ToolDecision.allowWithInput(prepared.input);
    }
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
        isWrite:
            !_controller.skills.tools.any(
              (t) => t.definition.name == call.name,
            ) &&
            _controller._tools.isWriteTool(call.name),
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
        'cancelled' => AssistantOperationStatus.cancelled,
        null when !isError && !blocked => AssistantOperationStatus.succeeded,
        _ => AssistantOperationStatus.failed,
      };
  }
}
