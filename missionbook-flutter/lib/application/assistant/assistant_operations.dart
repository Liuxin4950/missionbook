part of 'assistant_controller.dart';

/// 助手控制器的独立职责；状态和生命周期由主控制器持有。
class _AssistantOperations {
  _AssistantOperations(this._controller);
  final AssistantController _controller;

  /// 同一调用只允许一个核对在途；重复点击或双入口并发时不再重复查询与追加回执。
  final _resolvingOutcomes = <String>{};

  bool _hasHistorySource(Map<String, Object?> input) {
    final statement = (input['statement'] as String?)?.trim() ?? '';
    if (statement.isEmpty) return false;
    return _controller._session?.transcript.whereType<UserMessage>().any(
          (message) => message.text.contains(statement),
        ) ??
        false;
  }

  Future<void> resolveUnknownOutcome(String callId) async {
    final session = _controller._requireSession();
    // 第二次点击在第一条核对完成前直接返回，避免重复追加恢复消息与回执。
    if (!_resolvingOutcomes.add(callId)) return;
    try {
      final operation = _controller._operations[callId];
      // 进入执行前重新读取：排队期间第一条核对可能已移除该未知结果。
      if (operation == null || session.unknownOutcomes[callId] == null) return;
      final output = await _controller._tools.recoverOutcome(
        toolName: operation.toolName,
        idempotencyKey: '${session.id}:$callId',
        input: operation.input,
      );
      if (output == null) {
        _controller._setError('暂时没有查到可确认的结果，请打开原任务或目标人工核对');
        return;
      }
      await session.resolveToolOutcome(
        callId,
        output,
        source: 'mission_book_recovery',
      );
      _controller._errorMessage = null;
      _controller._refreshSnapshot();
    } catch (error) {
      _controller._setError(userErrorMessage(error, fallback: '结果核对失败，请重试'));
    } finally {
      _resolvingOutcomes.remove(callId);
    }
  }

  /// 从 prepare 快照还原固定范围：编辑/确认必须沿用提出时范围，
  /// 不能信任切换引用后可能被清空的控制器内存态。
  AssistantPlanningScope? _snapshotScope(_PendingAuthorization pending) {
    final raw = pending.prepared.snapshot['planningScope'];
    if (raw is! Map) return null;
    final goalId = raw['goalId'];
    final start = raw['windowStartDate'];
    final end = raw['windowEndDate'];
    final timeZone = raw['timeZone'];
    if (goalId is! String || start is! String || end is! String ||
        timeZone is! String) {
      return null;
    }
    final mode = raw['mode'];
    return AssistantPlanningScope(
      goalId: goalId,
      nodeId: raw['nodeId'] as String?,
      mode: AssistantPlanningMode.values.firstWhere(
        (item) => item.name == mode,
        orElse: () => AssistantPlanningMode.rolling,
      ),
      windowStartDate: start,
      windowEndDate: end,
      timeZone: timeZone,
    );
  }

  Map<String, MissionDetail> _snapshotOriginals(_PendingAuthorization pending) {
    final plan = pending.prepared.snapshot['planOriginals'];
    if (plan is Map<String, MissionDetail>) return plan;
    // 单任务工具按快照 detail 提供原任务，供窗口/归属复核使用。
    final detail = pending.prepared.snapshot['detail'];
    if (detail is MissionDetail) {
      return {detail.mission.id: detail};
    }
    return const {};
  }

  /// 编辑后内容已变，计划身份必须随内容重算，不能让同一 id 对应两段内容。
  void _refreshPlanIdentity(_PendingAuthorization pending) {
    final scope = _snapshotScope(pending);
    final basis = pending.prepared.snapshot['planningBasis'];
    if (scope == null || basis is! Map) return;
    final versions = {
      for (final entry in (basis['analysisVersions'] as Map? ?? const {}).entries)
        if (entry.value is int) '${entry.key}': entry.value as int,
    };
    pending.prepared.snapshot['planOperationId'] =
        AssistantScheduleService.planningOperationId(
          goalId: scope.goalId,
          windowStartDate: scope.windowStartDate,
          windowEndDate: scope.windowEndDate,
          input: pending.prepared.input,
          analysisVersions: versions,
        );
  }

  String? updateProposal(String callId, Map<String, Object?> input) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) return '这份提案已失效，请重新检查';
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
      if (input['items'] is! List) return '计划条目格式无效';
      for (final value in input['items'] as List) {
        if (value is! Map) return '计划条目格式无效';
        final old = oldItems[value['itemId']];
        if (old == null) return '不能在编辑时增加未确认的条目，请重新提出计划';
        for (final field in ['kind', 'missionId', 'goalId', 'goalNodeId']) {
          if (value[field] != old[field]) return '不能在编辑时更换任务或归属';
        }
        if ((old['kind'] == 'RESCHEDULE' || old['kind'] == 'SKIP') &&
            value['title'] != old['title']) {
          return '批量改期或跳过保留原任务名称，请使用任务编辑或 UPDATE 修改名称';
        }
      }
    }
    // createMission 先按快照范围填充空 goalId/goalNodeId，避免编辑清空后被
    // 通用“更换对象”检查拒绝或提交写 null；显式其他目标仍由校验拒绝。
    if (pending.operation.toolName == 'createMission') {
      final scope = _snapshotScope(pending) ?? _controller.planningScope;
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
      planningScope: _snapshotScope(pending) ?? _controller.planningScope,
      originals: _snapshotOriginals(pending),
    );
    if (validation != null) return validation;
    pending.prepared.input = Map<String, Object?>.unmodifiable(input);
    pending.operation.input = pending.prepared.input;
    if (pending.operation.toolName == 'planMissions') {
      pending.operation.planPreviewReady = false;
      _refreshPlanIdentity(pending);
    }
    _controller._notifyListeners();
    return null;
  }

  /// 用户编辑后检查当前排期；旧检查返回时不能覆盖后来的一份预览。
  Future<String?> refreshPlanPreview(String callId) async {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) return '这份计划已失效';
    final operation = pending.operation;
    final input = pending.prepared.input;
    operation
      ..planChecking = true
      ..planPreviewReady = false
      ..planPreviewError = null;
    _controller._notifyListeners();
    String? error;
    try {
      final conflicts = await _controller._tools.previewPlan(pending.prepared);
      if (_controller._pending[callId] == pending &&
          identical(input, pending.prepared.input)) {
        operation
          ..planConflicts = conflicts
          ..planPreviewReady = true;
      }
    } catch (failure) {
      error = '计划检查失败：$failure';
      operation.planPreviewError = error;
    } finally {
      operation.planChecking = false;
      _controller._notifyListeners();
    }
    return error;
  }

  String? confirmProposal(String callId) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) return '这份提案已失效，请重新检查';
    if (pending.proactive) {
      pending.decided = true;
      pending.operation.status = AssistantOperationStatus.running;
      _controller._notifyListeners();
      unawaited(_executeProactivePlan(pending));
      return null;
    }
    if (pending.operation.toolName == 'completeHistory' &&
        !_hasHistorySource(pending.prepared.input)) {
      return '补记依据必须来自本会话的用户原话';
    }
    if (pending.operation.toolName == 'planMissions' &&
        (!pending.operation.planPreviewReady ||
            pending.operation.planChecking ||
            pending.operation.planConflicts.isNotEmpty)) {
      return '请先完成计划检查并调整有冲突的安排';
    }
    final validation = _controller._tools.validate(
      pending.operation.toolName,
      pending.prepared.input,
      planningScope: _snapshotScope(pending) ?? _controller.planningScope,
      originals: _snapshotOriginals(pending),
    );
    if (validation != null) return validation;
    pending.decided = true;
    pending.operation.status = AssistantOperationStatus.running;
    pending.completer.complete(
      ToolDecision.allowWithInput(pending.prepared.input),
    );
    _controller._notifyListeners();
    return null;
  }

  /// 注册主动计划确认卡；执行不依赖 Agent loop。
  void registerProactivePlan(
    PreparedToolCall prepared,
    AssistantOperation operation,
  ) {
    final callId = operation.callId;
    _controller._preparedCalls[callId] = prepared;
    _controller._pending[callId] = _PendingAuthorization(
      prepared,
      operation,
      proactive: true,
    );
    _controller._operations[callId] = operation;
    operation
      ..input = prepared.input
      ..targetTitle =
          prepared.snapshot['targetTitle'] as String? ??
          prepared.input['title'] as String?
      ..planConflicts =
          prepared.snapshot['planConflicts'] as List<ScheduleConflict>? ??
          const []
      ..planOriginals =
          prepared.snapshot['planOriginals'] as Map<String, MissionDetail>? ??
          const {}
      ..planningBasis =
          prepared.snapshot['planningBasis'] as Map<String, Object?>?
      ..planPreviewReady = true
      ..status = AssistantOperationStatus.waitingConfirmation;
  }

  /// 直接执行已 prepare 的计划并把真实结果写回会话，不重放模型轮次。
  Future<void> _executeProactivePlan(_PendingAuthorization pending) async {
    final operation = pending.operation;
    final callId = operation.callId;
    final sessionId = _controller.currentSessionId;
    ToolOutput? output;
    try {
      output = await _controller._tools.applyPreparedPlan(
        callId,
        pending.prepared.input,
        sessionId: sessionId,
      );
    } on ToolRejected catch (error) {
      operation
        ..error = error.code
        ..status = AssistantOperationStatus.failed;
      await _appendProactiveResult(
        sessionId,
        callId,
        error.message,
        isError: true,
        errorCode: error.code,
      );
    } catch (error) {
      final message = userErrorMessage(
        error,
        fallback: '计划执行失败，请重试',
      );
      operation
        ..error = message
        ..status = AssistantOperationStatus.failed;
      await _appendProactiveResult(
        sessionId,
        callId,
        message,
        isError: true,
      );
    }
    if (output != null) {
      operation
        ..output = output.text
        ..error = output.isError ? (output.errorCode ?? 'plan_failed') : null
        ..status = output.isError
            ? AssistantOperationStatus.failed
            : AssistantOperationStatus.succeeded;
      await _appendProactiveResult(
        sessionId,
        callId,
        output.text,
        isError: output.isError,
        errorCode: output.errorCode,
      );
    }
    _controller._pending.remove(callId);
    _controller._refreshOperations();
  }

  Future<void> _appendProactiveResult(
    String? sessionId,
    String callId,
    String text, {
    required bool isError,
    String? errorCode,
  }) async {
    if (sessionId == null) return;
    try {
      await _controller._sessions.appendToolResultToSession(
        sessionId,
        ToolResultMessage(
          toolCallId: callId,
          toolName: 'planMissions',
          text: text,
          isError: isError,
          errorCode: errorCode,
        ),
      );
    } catch (error) {
      debugPrint('主动计划结果写回失败：$error');
    }
  }

  void cancelProposal(String callId) {
    final pending = _controller._pending[callId];
    if (pending == null || pending.decided) return;
    pending.decided = true;
    pending.operation.status = AssistantOperationStatus.cancelled;
    if (!pending.completer.isCompleted) {
      pending.completer.complete(const ToolDecision.deny('用户取消了这份操作提案'));
    }
    if (pending.proactive) {
      _controller._pending.remove(callId);
      unawaited(_controller._sessions.cancelProactiveTurn());
    }
    _controller._notifyListeners();
  }

  Future<ToolDecision> _authorize(
    ToolDefinition tool,
    ToolCallBlock call,
    CancellationToken cancellation,
  ) async {
    final toolName = tool.name;
    if (_controller._confirmExternalWrites &&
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
      final userMessage = _controller._session?.transcript
          .whereType<UserMessage>()
          .lastOrNull;
      // UserMessage.text 会合并文本附件，授权依据只接受用户输入的正文块。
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
    _controller._preparedCalls[call.id] = prepared;
    final operation = _operationFor(call);
    operation
      ..input = prepared.input
      ..targetTitle = prepared.snapshot['targetTitle'] as String?
      ..historyMissions =
          prepared.snapshot['historyMissions'] as List<MissionDetail>? ??
          const []
      ..historySkippedCount =
          prepared.snapshot['historySkippedCount'] as int? ?? 0
      ..historyExcluded =
          prepared.snapshot['historyExcluded'] as List<MissionDetail>? ??
          const []
      ..missionBefore = prepared.snapshot['detail'] as MissionDetail?
      ..status = AssistantOperationStatus.waitingConfirmation;
    if (toolName == 'planMissions') {
      operation
        ..planConflicts =
            prepared.snapshot['planConflicts'] as List<ScheduleConflict>
        ..planOriginals =
            prepared.snapshot['planOriginals'] as Map<String, MissionDetail>
        ..planningBasis =
            prepared.snapshot['planningBasis'] as Map<String, Object?>?
        ..planPreviewReady = true;
    }
    // PLAN 是待用户决定的方案；完全权限只自动放行已委托的 EXECUTE。
    // 引文校验固定事实来源，语义判断仍由模型负责，不能把来源校验当成意图证明。
    final planOnly =
        toolName == 'planMissions' && prepared.input['intent'] != 'EXECUTE';
    if (!planOnly &&
        !(isWrite && _controller._confirmExternalWrites) &&
        !_controller._settings.permissionMode.requiresConfirmation(
          isWrite: isWrite,
        )) {
      operation.status = AssistantOperationStatus.running;
      return ToolDecision.allowWithInput(prepared.input);
    }
    final pending = _PendingAuthorization(prepared, operation);
    _controller._pending[call.id] = pending;
    _refreshOperations();
    try {
      return await cancellation.wait(pending.completer.future);
    } finally {
      _controller._pending.remove(call.id);
      if (!pending.decided) {
        pending.operation.status = AssistantOperationStatus.cancelled;
      }
      // 取消只结束了 wait；等待方仍需拿到明确结果，不能留下永久悬挂的 Future。
      if (!pending.completer.isCompleted) {
        pending.completer.complete(const ToolDecision.deny('已取消'));
      }
      _refreshOperations();
    }
  }

  /// 测试用：等待确认中的决策 Future，验证取消后等待方不会悬挂。
  @visibleForTesting
  Future<ToolDecision>? pendingDecision(String callId) =>
      _controller._pending[callId]?.completer.future;

  PreparedToolCall _resolveCall(String callId) {
    final prepared = _controller._preparedCalls[callId];
    if (prepared == null) throw StateError('找不到这次操作的固定提案');
    return prepared;
  }

  AssistantOperation _operationFor(ToolCallBlock call) =>
      _controller._operations[call.id] ??= AssistantOperation(
        callId: call.id,
        toolName: call.name,
        input: call.input,
        isWrite: _controller._tools.isWriteTool(call.name),
      );

  void _refreshOperations() {
    for (final message in _controller._transcript) {
      if (message is AssistantMessage) {
        for (final call in message.toolCalls) {
          final operation = _operationFor(call);
          if (operation.output == null &&
              !_controller._pending.containsKey(call.id)) {
            operation.input =
                _controller._session?.executedCalls[call.id]?.input ??
                call.input;
          }
        }
      } else if (message is ToolResultMessage) {
        final operation = _controller._operations[message.toolCallId];
        if (operation == null) continue;
        final resolved =
            _controller._session?.resolvedOutcomes[message.toolCallId];
        operation.output = resolved?.text ?? message.text;
        operation.error =
            resolved?.errorCode ??
            (resolved == null ? message.errorCode : null);
        var resultBlocked = false;
        if (operation.error == null) {
          try {
            final decoded = jsonDecode(operation.output ?? '');
            resultBlocked = decoded is Map && decoded['status'] == 'blocked';
          } on FormatException {
            // 文本结果不含结构化业务状态。
          }
        }
        operation.status = switch (operation.error) {
          'outcome_unknown' => AssistantOperationStatus.unknown,
          'permission_denied' => AssistantOperationStatus.cancelled,
          'cancelled' => AssistantOperationStatus.cancelled,
          null =>
            ((resolved?.isError ?? message.isError) || resultBlocked)
                ? AssistantOperationStatus.failed
                : AssistantOperationStatus.succeeded,
          _ => AssistantOperationStatus.failed,
        };
      }
    }
    for (final entry in _controller._pending.entries) {
      if (entry.value.decided) continue;
      final operation = _controller._operations[entry.key];
      if (operation != null) {
        operation
          ..input = entry.value.prepared.input
          ..status = AssistantOperationStatus.waitingConfirmation;
      }
    }
    _controller._notifyListeners();
  }
}
