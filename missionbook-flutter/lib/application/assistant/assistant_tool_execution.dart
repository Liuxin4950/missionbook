part of 'assistant_tools.dart';

/// 模型工具的参数准备或执行职责。
class _AssistantToolExecution {
  _AssistantToolExecution(this._tools);
  final AssistantTools _tools;
  List<AgentTool> get tools => _tools.tools;
  Future<OperationReceiptInfo?> _receipt(String id) =>
      _tools._missions.findOperationReceipt(id);
  Map<String, Object?> _receiptMap(OperationReceiptInfo receipt) =>
      Map<String, Object?>.from(jsonDecode(receipt.resultJson) as Map);
  Future<ToolOutput?> _receiptPage(
    String id,
    String kind,
    Map<String, Object?> Function(Map<String, Object?> result) page, {
    Object? entityId,
  }) async {
    final receipt = await _receipt(id);
    if (receipt?.kind != kind) return null;
    if (entityId != null && receipt?.entityId != entityId) return null;
    return ToolOutput.success(jsonEncode(page(_receiptMap(receipt!))));
  }

  /// 回执身份核对：区分“没有回执（结果未知）”“回执属于本次调用”和
  /// “同一操作编号已用于其他工具或实体（身份冲突）”。
  Future<_ReceiptStatus> _receiptMatches({
    required String operationId,
    required String kind,
    String? entityId,
  }) async {
    final receipt = await _receipt(operationId);
    if (receipt == null) {
      return const _ReceiptStatus(_ReceiptMatch.absent, null);
    }
    if (receipt.kind != kind ||
        (entityId != null && receipt.entityId != entityId)) {
      return _ReceiptStatus(_ReceiptMatch.conflict, receipt);
    }
    return _ReceiptStatus(_ReceiptMatch.matched, receipt);
  }

  /// 未知结果恢复：回执身份和本次请求字段必须同时吻合最新任务才算已应用。
  Future<ToolOutput?> _receiptDetail(
    String id,
    Map<String, Object?> input,
    String operation,
  ) async {
    final missionId = input['missionId'] as String?;
    if (missionId == null) return null;
    final receipt = await _receiptMatches(
      operationId: id,
      kind: 'mission_edit',
      entityId: missionId,
    );
    if (receipt.match != _ReceiptMatch.matched) return null;
    final detail = await _tools._missions.findDetail(missionId: missionId);
    if (detail == null || !_missionInputApplied(detail, input)) return null;
    return _missionResult(operation, detail);
  }

  Future<ToolOutput?> recoverOutcome({
    required String toolName,
    required String idempotencyKey,
    required Map<String, Object?> input,
  }) async {
    const uuid = Uuid();
    if (toolName == 'manageMissions') {
      return _receiptPage(
        idempotencyKey,
        'missions_${input['action']}',
        (result) => maintenanceOperationPage(result, 0),
      );
    }
    if (toolName == 'startMakeup') {
      final detail = await _tools._missions.findDetail(
        missionId: input['missionId'] as String,
      );
      return detail?.events.any(
                (e) => e.id == uuid.v5(Namespace.url.value, idempotencyKey),
              ) ==
              true
          ? ToolOutput.success(
              jsonEncode({'saved': true, 'missionId': input['missionId']}),
            )
          : null;
    }
    final commandId = uuid.v5(Namespace.url.value, idempotencyKey);
    final receiptTarget = switch (toolName) {
      'saveRecord' => ('record_save', commandId),
      'setRecordOwnership' => ('record_ownership', input['recordId']),
      'useRecordAsMaterial' => ('record_material', input['missionId']),
      'reportExecution' ||
      'correctExecutionTime' => ('execution_report', input['missionId']),
      'saveMemory' => ('memory_save', input['id'] ?? commandId),
      'manageMemory' => (
        'memory_forget_batch',
        idempotencyKey.substring(0, idempotencyKey.lastIndexOf(':')),
      ),
      'retryAnalysis' => ('analysis_retry', input['id']),
      _ => null,
    };
    if (receiptTarget != null) {
      final receipt = await _receipt(commandId);
      if (receipt?.kind != receiptTarget.$1 ||
          receipt?.entityId != receiptTarget.$2) {
        return null;
      }
      if (toolName == 'useRecordAsMaterial') {
        final result = jsonDecode(receipt!.resultJson);
        if (result is! Map || result['recordId'] != input['recordId']) {
          return null;
        }
        final detail = await _tools._missions.findDetail(
          missionId: input['missionId'] as String,
        );
        if (detail == null) return null;
        final submittedAt = detail.evidence
            .where((item) => item.sourceRecordId == input['recordId'])
            .map((item) => item.submittedAt)
            .firstOrNull;
        final deadline = detail.schedule.evidenceDeadlineAt;
        final missed =
            detail.failures.any(
              (failure) => failure.trigger == evidenceDeadlineMissedTrigger,
            ) ||
            (deadline != null &&
                submittedAt != null &&
                !submittedAt.isBefore(deadline));
        final deadlineResult = deadline == null
            ? EvidenceSubmissionResult.noDeadline
            : missed
            ? EvidenceSubmissionResult.deadlineMissed
            : EvidenceSubmissionResult.submitted;
        return ToolOutput.success(
          jsonEncode({
            ...Map<String, Object?>.from(result),
            'deadlineStatus': evidenceDeadlineStatus(deadlineResult),
          }),
        );
      }
      if (toolName == 'manageMemory' && _tools._memory != null) {
        return ToolOutput.success(
          jsonEncode(
            await _tools._memory.operation(
              sessionId: receiptTarget.$2 as String,
              operationId: commandId,
            ),
          ),
        );
      }
      return ToolOutput.success(receipt!.resultJson);
    }
    switch (toolName) {
      case 'completeHistory':
        return _receiptPage(
          idempotencyKey,
          toolName,
          (result) => historyOperationPage(result, 0),
        );
      case 'planMissions':
        return _receiptPage(
          idempotencyKey,
          toolName,
          (result) => planOperationPage(result, 0),
        );
      case 'updateGoal':
      case 'updateGoalNode':
        return _goalReceiptOutcome(idempotencyKey, toolName, input);
      case 'createMission':
      case 'retryMission':
        final missionId = uuid.v5(
          Namespace.url.value,
          '$idempotencyKey:mission',
        );
        final detail = await _tools._missions.findDetail(missionId: missionId);
        return detail != null &&
                _creationInputApplied(detail, input, idempotencyKey)
            ? _missionResult(toolName, detail)
            : null;
      case 'rescheduleMission':
      case 'updateMission':
        return _receiptDetail(idempotencyKey, input, toolName);
      case 'executeMission':
        final rawType = input['type'];
        final missionId = input['missionId'];
        if (missionId is! String || rawType is! String) return null;
        final ExecutionEventType type;
        try {
          type = AssistantTools._executionType(rawType);
        } on ToolRejected {
          return null;
        }
        final report = switch (input['report']) {
          'COMPLETED' => UserReportedResult.completed,
          'NOT_COMPLETED' => UserReportedResult.notCompleted,
          _ => null,
        };
        final detail = await _tools._missions.findDetail(missionId: missionId);
        final event = detail?.events
            .where((item) => item.id == idempotencyKey)
            .firstOrNull;
        if (event == null ||
            event.type != type ||
            event.userReportedResult != report ||
            event.reason !=
                (type == ExecutionEventType.end
                    ? input['basis']
                    : input['reason'])) {
          return null;
        }
        return _eventResult(event, missionId);
      case 'cancelMission':
        final receipt = await _receipt(idempotencyKey);
        if (receipt?.kind != 'cancelMission' ||
            receipt?.entityId != input['missionId']) {
          return null;
        }
        return AssistantTools._success({
          'ok': true,
          'operation': toolName,
          'missionId': receipt!.entityId,
        });
      case 'createGoal':
      case 'createGoalOutline':
        final goalId = uuid.v5(Namespace.url.value, '$idempotencyKey:goal');
        final goal = await _tools._goals.findById(goalId);
        if (goal == null ||
            goal.title != _trimmedText(input['title']) ||
            !_goalUpdateApplied(goal, input)) {
          return null;
        }
        return AssistantTools._success({
          'ok': true,
          'operation': toolName,
          'goalId': goal.id,
          'title': goal.title,
          'references': [
            {'type': 'goal', 'id': goal.id, 'title': goal.title},
          ],
        });
      case 'createGoalNode':
        final nodeId = uuid.v5(Namespace.url.value, '$idempotencyKey:node');
        final node = await _tools._goals.findNodeById(nodeId);
        if (node == null ||
            node.goalId != input['goalId'] ||
            (input.containsKey('parentNodeId') &&
                node.parentNodeId != input['parentNodeId']) ||
            !_nodeUpdateApplied(node, input)) {
          return null;
        }
        return AssistantTools._success({
          'ok': true,
          'operation': toolName,
          'goalId': node.goalId,
          'nodeId': node.id,
        });
      default:
        return null;
    }
  }

  /// 提交前重查规划依据：任务仍已结束、仍在范围内、评价仍是准备时的版本。
  Future<void> _verifyPlanningBasis(PreparedToolCall prepared) async {
    final basis = prepared.snapshot['planningBasis'];
    final scope = prepared.snapshot['planningScope'];
    if (basis is! Map || scope is! Map) return;
    final reviewIds = basis['reviewMissionIds'];
    final versions = basis['analysisVersions'];
    if (reviewIds is! List || versions is! Map) return;
    final goalId = scope['goalId'];
    final nodeId = scope['nodeId'] as String?;
    for (final raw in reviewIds) {
      if (raw is! String) continue;
      final expected = versions[raw];
      final mission = await _tools._unifiedReader.getMission(mission: raw);
      if (mission['id'] == null ||
          mission['goalId'] != goalId ||
          (nodeId != null && mission['nodeId'] != nodeId)) {
        throw ToolRejected(
          'planning_basis_stale',
          '任务 $raw 不存在或不属于当前规划目标，计划未保存；请重新调用 getPlanningReview 后再提出计划',
        );
      }
      final detail = await _tools._missions.findDetail(missionId: raw);
      if (detail == null ||
          !detail.events.any((event) => event.type == ExecutionEventType.end)) {
        throw ToolRejected(
          'planning_basis_stale',
          '任务 $raw 尚未结束，计划未保存；请重新读取后再提出计划',
        );
      }
      // 只对实际采用的评价版本重查；未被采用的缺失/过期评价不阻断。
      if (expected is! int) continue;
      final analysis = mission['analysis'] is Map
          ? Map<String, Object?>.from(mission['analysis'] as Map)
          : const <String, Object?>{};
      if (analysis['state'] != 'ready' ||
          analysis['stale'] == true ||
          analysis['source_version'] != expected) {
        throw ToolRejected(
          'planning_basis_stale',
          '任务 $raw 的评价已更新或尚不可用，计划未保存；请重新调用 getPlanningReview 后再提出计划',
        );
      }
    }
  }

  Future<ToolOutput> _applyPlan(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final originals = prepared.snapshot['planOriginals'];
    if (originals is! Map<String, MissionDetail>) {
      // 应用重启或超时恢复后可能没有原任务快照；宁可要求重新提案，也不能用空快照写入。
      throw const ToolRejected('plan_rejected', '计划提案上下文已丢失，请重新查询任务并提出计划');
    }
    try {
      await _verifyPlanningBasis(prepared);
      final operationId =
          prepared.snapshot['planOperationId'] as String? ??
          context.idempotencyKey;
      final plan = _tools._plans.build(prepared.input, originals, operationId);
      final receipt = await _tools._missions.applyPlan(plan);
      final page = planOperationPage(_receiptMap(receipt), 0);
      final scope = prepared.snapshot['planningScope'];
      return ToolOutput.success(
        jsonEncode({
          ...page,
          if (prepared.snapshot['planningBasis'] != null)
            'planningBasis': prepared.snapshot['planningBasis'],
          if (scope is Map)
            'planningWindow': {
              'startDate': scope['windowStartDate'],
              'endDate': scope['windowEndDate'],
              'timeZone': scope['timeZone'],
            },
        }),
      );
    } on ToolRejected {
      // 依据过期、提案上下文丢失等已带用户可读码值，保留原码交由 Agent 恢复。
      rethrow;
    } on MissionEditConflict catch (error) {
      throw ToolRejected(
        'plan_changed',
        userErrorMessage(error, fallback: '整份计划未保存，请重试'),
      );
    } on ArgumentError catch (error) {
      throw ToolRejected('invalid_plan', '整份计划未保存：${error.message}');
    } on StateError catch (error) {
      throw ToolRejected(
        'plan_rejected',
        userErrorMessage(error, fallback: '整份计划未保存，请重试'),
      );
    }
  }

  Future<ToolOutput> _completeHistory(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    try {
      final receipt = await _tools._missions.completeHistory(
        HistoricalCompletion(
          id: context.idempotencyKey,
          goalId: prepared.input['goalId'] as String,
          beforeDate: prepared.input['beforeDate'] as String,
          afterDate: prepared.input['afterDate'] as String?,
          statement: prepared.input['statement'] as String,
          originals:
              prepared.snapshot['historyMissions'] as List<MissionDetail>,
          excluded: prepared.snapshot['historyExcluded'] as List<MissionDetail>,
        ),
      );
      return ToolOutput.success(
        jsonEncode(historyOperationPage(_receiptMap(receipt), 0)),
      );
    } on ExecutionConflict catch (error) {
      throw ToolRejected(
        'history_changed',
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    } on ArgumentError catch (error) {
      throw ToolRejected(
        'invalid_history',
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    }
  }

  Future<ToolOutput> _updateGoal(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final goal = prepared.snapshot['goal'] as Goal;
    final values = prepared.input;
    final updateDesire = values.containsKey('desireLevel');
    final expectedTitle = (values['title'] as String? ?? goal.title).trim();
    final expectedDescription = values.containsKey('description')
        ? _trimmedText(values['description'])
        : goal.description;
    final expectedWhy = values.containsKey('why')
        ? _trimmedText(values['why'])
        : goal.why;
    final expectedDesire = updateDesire
        ? values['desireLevel'] as int?
        : goal.desireLevel;
    return _updateWithReceipt(
      context,
      kind: 'updateGoal',
      entityId: goal.id,
      rejectedCode: 'edit_rejected',
      applied: () async {
        final saved = await _tools._goals.findById(goal.id);
        return saved != null &&
            saved.title == expectedTitle &&
            saved.description == expectedDescription &&
            saved.why == expectedWhy &&
            saved.desireLevel == expectedDesire;
      },
      write: () => _tools._goals.updateGoal(
        goal,
        title: values['title'] as String? ?? goal.title,
        description: values.containsKey('description')
            ? values['description'] as String?
            : goal.description,
        why: values.containsKey('why') ? values['why'] as String? : goal.why,
        desireLevel: values['desireLevel'] as int?,
        updateDesire: updateDesire,
        operationId: context.idempotencyKey,
      ),
    );
  }

  Future<ToolOutput> _updateNode(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final node = prepared.snapshot['node'] as GoalNode;
    final values = prepared.input;
    final expectedTitle = (values['title'] as String? ?? node.title).trim();
    final expectedDescription = values.containsKey('description')
        ? _trimmedText(values['description'])
        : node.description;
    return _updateWithReceipt(
      context,
      kind: 'updateGoalNode',
      entityId: node.id,
      rejectedCode: 'edit_rejected',
      applied: () async {
        final saved = await _tools._goals.findNodeById(node.id);
        return saved != null &&
            saved.title == expectedTitle &&
            saved.description == expectedDescription;
      },
      write: () => _tools._goals.updateNode(
        node,
        title: values['title'] as String? ?? node.title,
        description: values.containsKey('description')
            ? values['description'] as String?
            : node.description,
        operationId: context.idempotencyKey,
      ),
    );
  }

  /// 目标/节点更新的未知结果恢复：回执 kind、entity 与权威内容三者一致才算成功。
  Future<ToolOutput> _updateWithReceipt(
    ToolContext context, {
    required String kind,
    required String entityId,
    required Future<bool> Function() applied,
    required Future<void> Function() write,
    required String rejectedCode,
  }) async {
    try {
      await write();
    } catch (error) {
      final receipt = await _receiptMatches(
        operationId: context.idempotencyKey,
        kind: kind,
        entityId: entityId,
      );
      if (receipt.match == _ReceiptMatch.matched && await applied()) {
        return ToolOutput.success(receipt.receipt!.resultJson);
      }
      if (receipt.match == _ReceiptMatch.matched) {
        // 回执确实属于本次身份，但权威内容不是本次请求写入的结果。
        throw ToolRejected(
          rejectedCode,
          '同一操作编号已用于其他内容，或目标已在其他入口修改，请读取最新内容后重试',
        );
      }
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          rejectedCode,
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    final receipt = await _receiptMatches(
      operationId: context.idempotencyKey,
      kind: kind,
      entityId: entityId,
    );
    if (receipt.match != _ReceiptMatch.matched) {
      throw StateError('写入后未找到匹配的操作回执');
    }
    return ToolOutput.success(receipt.receipt!.resultJson);
  }

  /// 创建类工具的共同提交与未知结果恢复：提交后读取任务作为最终回执。
  /// 恢复时任务编号必须由本次操作编号派生，且关键内容与本次请求一致。
  Future<ToolOutput> _saveCreation(
    MissionCreation request,
    String operation,
    String rejectedCode,
    String missingMessage, {
    required String operationId,
  }) async {
    try {
      await _tools._missions.createPrepared(request);
    } catch (error) {
      final saved = await _tools._missions.findDetail(
        missionId: request.mission.id,
      );
      if (saved != null) {
        if (_creationApplied(saved, request, operationId)) {
          return _missionResult(operation, saved);
        }
        throw ToolRejected(
          rejectedCode,
          '同一操作编号已保存为其他内容，或任务已被再次修改，请核对任务记录',
        );
      }
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          rejectedCode,
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    final saved = await _tools._missions.findDetail(
      missionId: request.mission.id,
    );
    if (saved == null) throw StateError(missingMessage);
    return _missionResult(operation, saved);
  }

  Future<ToolOutput> _createMission(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final values = prepared.input;
    final request = _tools._prepareWithoutWrite(
      () => _tools._missions.prepareCreation(
        title: values['title'] as String,
        scheduledDate: values['scheduledDate'] as String,
        timeZone: _tools._location.name,
        plannedDurationMinutes: values['plannedMinutes'] as int,
        timePolicy: values['fixedStartLocal'] == null
            ? TimePolicy.flexible
            : TimePolicy.fixed,
        fixedStartAt: _tools._fixedStart(values),
        objective: values['objective'] as String?,
        ownership: MissionOwnership(
          goalId: values['goalId'] as String?,
          goalNodeId: values['goalNodeId'] as String?,
        ),
        steps: AssistantTools._stringList(values['steps']),
        notes: values['notes'] as String?,
        description: values['description'] as String?,
        location: values['location'] as String?,
        why: values['why'] as String?,
        requestId: context.idempotencyKey,
      ),
    );
    return _saveCreation(
      request,
      'createMission',
      'create_rejected',
      '创建提交后未能读取任务',
      operationId: context.idempotencyKey,
    );
  }

  Future<ToolOutput> _createGoalOutline(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final values = _call(context, input).input;
    final recovered = await recoverOutcome(
      toolName: 'createGoalOutline',
      idempotencyKey: context.idempotencyKey,
      input: values,
    );
    if (recovered != null) return recovered;
    final request = _tools._prepareWithoutWrite(
      () => _tools._goals.prepareOutlineImport(
        AssistantGoalOutline.parse(values),
        requestId: context.idempotencyKey,
      ),
    );
    try {
      // 复用目标导入的单一事务，不逐个创建节点造成半份大纲。
      await _tools._goals.importOutline(request);
    } catch (error) {
      final saved = await recoverOutcome(
        toolName: 'createGoalOutline',
        idempotencyKey: context.idempotencyKey,
        input: values,
      );
      if (saved != null) return saved;
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          'outline_rejected',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    // 导入事务实际成功后才把目标设为首轮规划范围；恢复旧回执不回调。
    _tools.onGoalOutlineCreated?.call(request.goal.id);
    return AssistantTools._success({
      'ok': true,
      'operation': 'createGoalOutline',
      'goalId': request.goal.id,
      'title': request.goal.title,
      'nodeCount': request.nodes.length,
      'references': [
        {'type': 'goal', 'id': request.goal.id, 'title': request.goal.title},
      ],
      'nextStep': AssistantGoalOutline.nextStep,
    });
  }

  Future<ToolOutput> _retryMission(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final values = prepared.input;
    final source = prepared.snapshot['detail'] as MissionDetail;
    final request = _tools._prepareWithoutWrite(
      () => _tools._missions.prepareCreation(
        title: values['title'] as String,
        scheduledDate: values['scheduledDate'] as String,
        timeZone: _tools._location.name,
        plannedDurationMinutes: values['plannedMinutes'] as int,
        timePolicy: values['fixedStartLocal'] == null
            ? TimePolicy.flexible
            : TimePolicy.fixed,
        fixedStartAt: _tools._fixedStart(values),
        retrySource: source,
        ownership: source.mission.ownership,
        objective: values['objective'] as String,
        steps: values.containsKey('steps')
            ? AssistantTools._stringList(values['steps'])
            : null,
        notes: values['notes'] as String?,
        description: source.mission.description,
        location: values.containsKey('location')
            ? values['location'] as String?
            : source.mission.location,
        why: source.mission.why,
        verificationPolicy: source.mission.verificationPolicy,
        verificationCriteria: source.executionPlan.verificationCriteria,
        evidenceDeadlineAt: values['evidenceDeadlineLocal'] == null
            ? null
            : _tools._evidenceDeadline(
                values['evidenceDeadlineLocal'] as String,
              ),
        requestId: context.idempotencyKey,
      ),
    );
    return _saveCreation(
      request,
      'retryMission',
      'retry_rejected',
      '新尝试保存后未能读取，请核对结果',
      operationId: context.idempotencyKey,
    );
  }

  Future<ToolOutput> _rescheduleMission(
    Map<String, Object?> input,
    ToolContext context, {
    String operation = 'rescheduleMission',
  }) async {
    final prepared = _call(context, input);
    final values = prepared.input;
    final original = prepared.snapshot['detail'] as MissionDetail;
    final timePolicy = switch (values['timePolicy']) {
      'FIXED' => TimePolicy.fixed,
      'FLEXIBLE' => TimePolicy.flexible,
      _ => original.schedule.timePolicy,
    };
    final editInput = MissionEditInput(
      title: values['title'] as String? ?? original.mission.title,
      objective:
          values['objective'] as String? ?? original.executionPlan.objective,
      scheduledDate: values['scheduledDate'] as String,
      plannedDurationMinutes:
          values['plannedMinutes'] as int? ??
          original.schedule.plannedDurationMinutes,
      timePolicy: timePolicy,
      fixedStartAt: timePolicy == TimePolicy.fixed
          ? _tools._fixedStart(values, timeZone: original.schedule.timeZone)
          : null,
      content: values.containsKey('steps') || values.containsKey('notes')
          ? ExecutionPlanContent(
              steps:
                  AssistantTools._stringList(values['steps']) ??
                  original.executionPlan.steps,
              notes: values.containsKey('notes')
                  ? values['notes'] as String?
                  : original.executionPlan.notes,
            )
          : null,
      description: _textEdit(values, 'description'),
      location: _textEdit(values, 'location'),
      why: _textEdit(values, 'why'),
      operationId: context.idempotencyKey,
    );
    try {
      await _tools._missions.edit(original: original, input: editInput);
    } catch (error) {
      return _recoverEdit(
        operationId: context.idempotencyKey,
        original: original,
        input: editInput,
        operation: operation,
        error: error,
      );
    }
    final saved = await _tools._missions.findDetail(
      missionId: original.mission.id,
    );
    if (saved == null) throw StateError('改期提交后未能读取任务');
    return _missionResult(operation, saved);
  }

  Future<ToolOutput> _executeMission(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    final values = prepared.input;
    final detail = prepared.snapshot['detail'] as MissionDetail;
    final type = AssistantTools._executionType(values['type'] as String);
    final report = switch (values['report']) {
      'COMPLETED' => UserReportedResult.completed,
      'NOT_COMPLETED' => UserReportedResult.notCompleted,
      null => null,
      _ => throw const ToolRejected('invalid_report', '未知结束报告'),
    };
    if (type == ExecutionEventType.end && report == null) {
      throw const ToolRejected('report_required', '结束任务必须提供用户明确报告的结果');
    }
    if (type != ExecutionEventType.end && report != null) {
      throw const ToolRejected('unexpected_report', '只有 END 可以携带用户报告');
    }
    String? basis;
    if (type == ExecutionEventType.end) {
      basis = (values['basis'] as String?)?.trim();
      if (basis == null || basis.isEmpty) {
        throw const ToolRejected('basis_required', '结束任务必须提供用户完成依据的原话');
      }
      if (!_tools._userStatement().contains(basis)) {
        final shown = basis.length > 200
            ? '${basis.substring(0, 200)}…'
            : basis;
        throw ToolRejected(
          'user_basis_required',
          '结束未保存：basis 必须逐字引用当前用户消息（本轮最后一条用户消息）中明确说明完成结果的连续原文，保留换行标点，不能拼接、省略或改写。收到的 basis 是 ${jsonEncode(shown)}。',
        );
      }
    } else if (values['basis'] != null) {
      throw const ToolRejected('unexpected_basis', '只有 END 可以携带完成依据');
    }
    final command = _tools._prepareWithoutWrite(
      () => _tools._missions.prepareExecution(
        detail: detail,
        type: type,
        minutes: values['minutes'] as int?,
        reason: type == ExecutionEventType.end
            ? basis
            : values['reason'] as String?,
        report: report,
        submitOptionalEvidence: values['submitOptionalEvidence'] as bool?,
        userReasonCategory: values['userReasonCategory'] as String?,
        userReasonText: values['userReasonText'] as String?,
        commandId: context.idempotencyKey,
      ),
    );
    try {
      final event = await _tools._missions.execute(command);
      return _eventResult(event, detail.mission.id);
    } catch (error) {
      final current = await _tools._missions.findDetail(
        missionId: detail.mission.id,
      );
      final existing = current?.events
          .where((event) => event.id == command.id)
          .firstOrNull;
      if (existing != null) {
        final matches =
            existing.type == command.type &&
            existing.userReportedResult == command.userReportedResult &&
            existing.reason == command.reason &&
            existing.grantedDurationMinutes == command.grantedDurationMinutes;
        if (matches) return _eventResult(existing, detail.mission.id);
        throw const ToolRejected(
          'execution_rejected',
          '同一操作编号已记录为其他执行动作，请核对任务执行记录',
        );
      }
      if (error is ExecutionConflict || error is ArgumentError) {
        throw ToolRejected(
          'execution_rejected',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
  }

  Map<String, Object?> _cancelResult(String missionId) => {
    'ok': true,
    'operation': 'cancelMission',
    'missionId': missionId,
  };
  Future<ToolOutput> _cancelMission(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final missionId = _call(context, input).input['missionId'] as String;
    try {
      await _tools._missions.cancel(
        missionId: missionId,
        operationId: context.idempotencyKey,
      );
    } catch (error) {
      final receipt = await _receiptMatches(
        operationId: context.idempotencyKey,
        kind: 'cancelMission',
        entityId: missionId,
      );
      if (receipt.match == _ReceiptMatch.matched) {
        return AssistantTools._success(_cancelResult(missionId));
      }
      if (error is ExecutionConflict ||
          error is ArgumentError ||
          error is StateError) {
        throw ToolRejected(
          'cancel_rejected',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    return AssistantTools._success(_cancelResult(missionId));
  }

  Future<ToolOutput> _createGoal(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input).input;
    final goal = _tools._prepareWithoutWrite(
      () => _tools._goals.prepareCreation(
        title: prepared['title'] as String,
        description: prepared['description'] as String?,
        why: prepared['why'] as String?,
        desireLevel: prepared['desireLevel'] as int?,
        requestId: context.idempotencyKey,
      ),
    );
    final expectedId = const Uuid().v5(
      Namespace.url.value,
      '${context.idempotencyKey}:goal',
    );
    try {
      await _tools._goals.create(goal);
    } catch (error) {
      final saved = await _tools._goals.findById(goal.id);
      if (saved != null) {
        if (_goalCreationApplied(saved, goal, expectedId)) {
          return AssistantTools._success({
            'ok': true,
            'operation': 'createGoal',
            'goalId': saved.id,
            'title': saved.title,
          });
        }
        throw const ToolRejected(
          'createGoal_rejected',
          '同一操作编号已保存为其他目标，或目标已被再次修改，请核对目标记录',
        );
      }
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          'createGoal_rejected',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    return AssistantTools._success({
      'ok': true,
      'operation': 'createGoal',
      'goalId': goal.id,
      'title': goal.title,
    });
  }

  Future<ToolOutput> _createGoalNode(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input).input;
    final request = _tools._prepareWithoutWrite(
      () => _tools._goals.prepareNodeCreation(
        goalId: prepared['goalId'] as String,
        title: prepared['title'] as String,
        parentNodeId: prepared['parentNodeId'] as String?,
        description: prepared['description'] as String?,
        requestId: context.idempotencyKey,
      ),
    );
    final expectedId = const Uuid().v5(
      Namespace.url.value,
      '${context.idempotencyKey}:node',
    );
    try {
      await _tools._goals.createNode(request);
    } catch (error) {
      final saved = await _tools._goals.findNodeById(request.id);
      if (saved != null) {
        if (_nodeCreationApplied(saved, request, expectedId)) {
          return AssistantTools._success({
            'ok': true,
            'operation': 'createGoalNode',
            'goalId': saved.goalId,
            'nodeId': saved.id,
          });
        }
        throw const ToolRejected(
          'node_create_rejected',
          '同一操作编号已保存为其他节点，或节点已被再次修改，请核对目标大纲',
        );
      }
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          'node_create_rejected',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    return AssistantTools._success({
      'ok': true,
      'operation': 'createGoalNode',
      'goalId': request.goalId,
      'nodeId': request.id,
    });
  }

  PreparedToolCall _call(ToolContext context, Map<String, Object?> input) {
    try {
      return _tools._resolveCall(context.callId);
    } catch (_) {
      return PreparedToolCall(input);
    }
  }

  /// 可选文本字段的三态：缺省保持原值，空串清空，其余写入新值。
  EditValue<String> _textEdit(Map<String, Object?> values, String key) {
    if (!values.containsKey(key)) return const KeepValue<String>();
    final raw = values[key] as String?;
    return raw == null || raw.trim().isEmpty
        ? const ClearValue<String>()
        : SetValue(raw);
  }

  /// 任务编辑响应丢失后的权威校验：只有命令期望的完整状态落到最新任务才算成功。
  Future<ToolOutput> _recoverEdit({
    required String operationId,
    required MissionDetail original,
    required MissionEditInput input,
    required String operation,
    required Object error,
  }) async {
    final receipt = await _receiptMatches(
      operationId: operationId,
      kind: 'mission_edit',
      entityId: original.mission.id,
    );
    if (receipt.match == _ReceiptMatch.conflict) {
      throw const ToolRejected(
        'edit_rejected',
        '同一操作编号已用于其他任务或工具，请核对最新任务后重新操作',
      );
    }
    if (receipt.match == _ReceiptMatch.matched) {
      final saved = await _tools._missions.findDetail(
        missionId: original.mission.id,
      );
      if (saved != null && _ExpectedMissionEdit(original, input).matches(saved)) {
        return _missionResult(operation, saved);
      }
      // 回执证明本次身份确实写过该任务，但权威内容不是本次命令的结果。
      throw const ToolRejected(
        'edit_rejected',
        '同一操作编号已用于其他内容，或任务已被再次修改，请读取最新任务后重新操作',
      );
    }
    // 没有回执：参数/并发类错误可确认本次没有落盘，按明确失败上报；其余保持未知，
    // 尤其不能把恢复读取中断误报成业务拒绝。
    if (error is ArgumentError || error is MissionEditConflict) {
      throw ToolRejected(
        'edit_rejected',
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    }
    throw error;
  }

  /// 重启后恢复任务编辑：回执身份与本次输入字段都必须吻合权威状态。
  bool _missionInputApplied(
    MissionDetail detail,
    Map<String, Object?> input,
  ) {
    final mission = detail.mission;
    final plan = detail.executionPlan;
    final schedule = detail.schedule;
    if (input.containsKey('title') &&
        mission.title != _trimmedText(input['title'])) {
      return false;
    }
    if (input.containsKey('objective') &&
        plan.objective != _trimmedText(input['objective'])) {
      return false;
    }
    if (input.containsKey('steps')) {
      final steps = AssistantTools._stringList(input['steps']);
      if (steps == null || !_sameStrings(plan.steps, steps)) return false;
    }
    if (input.containsKey('notes') && plan.notes != input['notes']) {
      return false;
    }
    if (input.containsKey('description') &&
        mission.description != _trimmedText(input['description'])) {
      return false;
    }
    if (input.containsKey('why') &&
        mission.why != _trimmedText(input['why'])) {
      return false;
    }
    if (input.containsKey('location') &&
        mission.location != normalizeMissionLocation(input['location'] as String?)) {
      return false;
    }
    final scheduledDate = input['scheduledDate'];
    if (scheduledDate is String && schedule.scheduledDate != scheduledDate) {
      return false;
    }
    final plannedMinutes = input['plannedMinutes'];
    if (plannedMinutes is int &&
        schedule.plannedDurationMinutes != plannedMinutes) {
      return false;
    }
    final policy = switch (input['timePolicy']) {
      'FIXED' => TimePolicy.fixed,
      'FLEXIBLE' => TimePolicy.flexible,
      _ => null,
    };
    if (policy != null && schedule.timePolicy != policy) return false;
    if (input['fixedStartLocal'] != null &&
        schedule.timePolicy == TimePolicy.fixed) {
      final expected = _tools._fixedStart(
        {...input, 'scheduledDate': schedule.scheduledDate},
        timeZone: schedule.timeZone,
      );
      if (!_sameInstant(schedule.fixedStartAt, expected)) return false;
    }
    return true;
  }

  /// 创建任务恢复：任务编号由本次操作身份派生，且关键内容与固定请求一致。
  bool _creationApplied(
    MissionDetail saved,
    MissionCreation request,
    String operationId,
  ) {
    final expectedId = const Uuid().v5(
      Namespace.url.value,
      '$operationId:mission',
    );
    if (request.mission.id != expectedId || saved.mission.id != expectedId) {
      return false;
    }
    final mission = saved.mission;
    final plan = saved.executionPlan;
    final schedule = saved.schedule;
    return mission.title == request.mission.title &&
        mission.description == request.mission.description &&
        mission.location == request.mission.location &&
        mission.why == request.mission.why &&
        mission.ownership == request.mission.ownership &&
        mission.sourceMissionId == request.mission.sourceMissionId &&
        mission.relationType == request.mission.relationType &&
        mission.verificationPolicy == request.mission.verificationPolicy &&
        plan.objective == request.plan.objective &&
        _sameStrings(plan.steps, request.plan.steps) &&
        plan.notes == request.plan.notes &&
        plan.verificationCriteria == request.plan.verificationCriteria &&
        schedule.scheduledDate == request.schedule.scheduledDate &&
        schedule.timeZone == request.schedule.timeZone &&
        schedule.timePolicy == request.schedule.timePolicy &&
        _sameInstant(schedule.fixedStartAt, request.schedule.fixedStartAt) &&
        schedule.evidenceDeadlineAt == request.schedule.evidenceDeadlineAt &&
        schedule.plannedDurationMinutes ==
            request.schedule.plannedDurationMinutes;
  }

  /// 重启后恢复创建：只核对输入中实际提供的字段与权威任务。
  bool _creationInputApplied(
    MissionDetail detail,
    Map<String, Object?> input,
    String operationId,
  ) {
    final expectedId = const Uuid().v5(
      Namespace.url.value,
      '$operationId:mission',
    );
    if (detail.mission.id != expectedId) return false;
    final title = _trimmedText(input['title']);
    if (title == null || detail.mission.title != title) return false;
    if (detail.executionPlan.objective !=
        (_trimmedText(input['objective']) ?? title)) {
      return false;
    }
    final scheduledDate = input['scheduledDate'];
    if (scheduledDate is! String ||
        detail.schedule.scheduledDate != scheduledDate) {
      return false;
    }
    final plannedMinutes = input['plannedMinutes'];
    if (plannedMinutes is! int ||
        detail.schedule.plannedDurationMinutes != plannedMinutes) {
      return false;
    }
    final policy = input['fixedStartLocal'] == null
        ? TimePolicy.flexible
        : TimePolicy.fixed;
    if (detail.schedule.timePolicy != policy) return false;
    if (policy == TimePolicy.fixed) {
      final expected = _tools._fixedStart(
        input,
        timeZone: detail.schedule.timeZone,
      );
      if (!_sameInstant(detail.schedule.fixedStartAt, expected)) return false;
    } else if (detail.schedule.fixedStartAt != null) {
      return false;
    }
    if (detail.schedule.timeZone != _tools._location.name) return false;
    return _missionInputApplied(detail, input);
  }

  bool _goalCreationApplied(Goal saved, Goal expected, String expectedId) =>
      expected.id == expectedId &&
      saved.id == expectedId &&
      saved.title == expected.title &&
      saved.description == expected.description &&
      saved.why == expected.why &&
      saved.desireLevel == expected.desireLevel;

  bool _nodeCreationApplied(
    GoalNode saved,
    GoalNodeCreation request,
    String expectedId,
  ) =>
      request.id == expectedId &&
      saved.id == expectedId &&
      saved.goalId == request.goalId &&
      saved.parentNodeId == request.parentNodeId &&
      saved.title == request.title &&
      saved.description == request.description;

  /// 目标/节点更新的未知结果恢复：回执身份与权威内容同时吻合才返回成功。
  Future<ToolOutput?> _goalReceiptOutcome(
    String operationId,
    String toolName,
    Map<String, Object?> input,
  ) async {
    final entityId = input[toolName == 'updateGoal' ? 'goalId' : 'nodeId'];
    if (entityId is! String) return null;
    final receipt = await _receiptMatches(
      operationId: operationId,
      kind: toolName,
      entityId: entityId,
    );
    if (receipt.match != _ReceiptMatch.matched) return null;
    if (toolName == 'updateGoal') {
      final goal = await _tools._goals.findById(entityId);
      if (goal == null || !_goalUpdateApplied(goal, input)) return null;
    } else {
      final node = await _tools._goals.findNodeById(entityId);
      if (node == null || !_nodeUpdateApplied(node, input)) return null;
    }
    return ToolOutput.success(receipt.receipt!.resultJson);
  }

  bool _goalUpdateApplied(Goal goal, Map<String, Object?> input) {
    if (input.containsKey('title') &&
        goal.title != _trimmedText(input['title'])) {
      return false;
    }
    if (input.containsKey('description') &&
        goal.description != _trimmedText(input['description'])) {
      return false;
    }
    if (input.containsKey('why') &&
        goal.why != _trimmedText(input['why'])) {
      return false;
    }
    if (input.containsKey('desireLevel') &&
        goal.desireLevel != input['desireLevel']) {
      return false;
    }
    return true;
  }

  bool _nodeUpdateApplied(GoalNode node, Map<String, Object?> input) {
    if (input.containsKey('title') &&
        node.title != _trimmedText(input['title'])) {
      return false;
    }
    if (input.containsKey('description') &&
        node.description != _trimmedText(input['description'])) {
      return false;
    }
    return true;
  }

  ToolOutput _missionResult(String operation, MissionDetail detail) =>
      AssistantTools._success({
        'ok': true,
        'operation': operation,
        'missionId': detail.mission.id,
        'mission': _tools._detailSummary(detail),
        'references': [
          _tools._reference(detail.mission.id, detail.mission.title),
        ],
      });
  ToolOutput _eventResult(ExecutionEvent event, String missionId) =>
      AssistantTools._success({
        'ok': true,
        'operation': 'executeMission',
        'missionId': missionId,
        'event': {
          'id': event.id,
          'sequence': event.sequence,
          'type': event.type.name,
          'occurredAt': event.occurredAt.toUtc().toIso8601String(),
          'report': event.userReportedResult?.name,
        },
        'references': [_tools._reference(missionId, '查看任务')],
      });
}
/// 回执身份核对结果：未找到、身份一致或身份冲突。
enum _ReceiptMatch { absent, matched, conflict }

class _ReceiptStatus {
  const _ReceiptStatus(this.match, this.receipt);

  final _ReceiptMatch match;
  final OperationReceiptInfo? receipt;
}

String? _trimmedText(Object? value) {
  final text = (value as String?)?.trim();
  return text == null || text.isEmpty ? null : text;
}

bool _sameStrings(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameInstant(DateTime? left, DateTime? right) =>
    left?.toUtc() == right?.toUtc();

String? _resolveEditText(EditValue<String> editValue, String? originalValue) =>
    switch (editValue) {
      KeepValue<String>() => originalValue,
      ClearValue<String>() => null,
      SetValue<String>(:final value) => _trimmedText(value),
    };

String? _resolveEditLocation(
  EditValue<String> editValue,
  String? originalValue,
) => switch (editValue) {
  KeepValue<String>() => originalValue,
  ClearValue<String>() => null,
  SetValue<String>(:final value) => normalizeMissionLocation(value),
};

MissionOwnership _resolveEditOwnership(
  EditValue<MissionOwnership> editValue,
  MissionOwnership originalValue,
) => switch (editValue) {
  KeepValue<MissionOwnership>() => originalValue,
  ClearValue<MissionOwnership>() => const MissionOwnership(),
  SetValue<MissionOwnership>(:final value) => value,
};

/// 按本次 [MissionEditInput] 与编辑前快照解析出的完整期望状态。
/// 任务编辑成功与否只以权威任务是否等于该状态判定，不依赖回执是否存在。
class _ExpectedMissionEdit {
  _ExpectedMissionEdit(MissionDetail original, MissionEditInput input)
    : title = input.title.trim(),
      objective = input.objective.trim(),
      steps = input.content?.steps ?? original.executionPlan.steps,
      notes = input.content == null
          ? original.executionPlan.notes
          : input.content!.notes,
      verificationPolicy =
          input.verificationPolicy ?? original.mission.verificationPolicy,
      verificationCriteria = _resolveEditText(
        input.verificationCriteria,
        original.executionPlan.verificationCriteria,
      ),
      description = _resolveEditText(
        input.description,
        original.mission.description,
      ),
      location = _resolveEditLocation(input.location, original.mission.location),
      why = _resolveEditText(input.why, original.mission.why),
      ownership = _resolveEditOwnership(
        input.ownership,
        original.mission.ownership,
      ),
      scheduledDate = input.scheduledDate,
      plannedDurationMinutes = input.plannedDurationMinutes,
      timePolicy = input.timePolicy,
      fixedStartAt = input.fixedStartAt?.toUtc(),
      timeZone = original.schedule.timeZone;

  final String title;
  final String objective;
  final List<String> steps;
  final String? notes;
  final VerificationPolicy verificationPolicy;
  final String? verificationCriteria;
  final String? description;
  final String? location;
  final String? why;
  final MissionOwnership ownership;
  final String scheduledDate;
  final int plannedDurationMinutes;
  final TimePolicy timePolicy;
  final DateTime? fixedStartAt;
  final String timeZone;

  bool matches(MissionDetail detail) =>
      detail.mission.title == title &&
      detail.executionPlan.objective == objective &&
      _sameStrings(detail.executionPlan.steps, steps) &&
      detail.executionPlan.notes == notes &&
      detail.mission.description == description &&
      detail.mission.location == location &&
      detail.mission.why == why &&
      detail.mission.verificationPolicy == verificationPolicy &&
      detail.executionPlan.verificationCriteria == verificationCriteria &&
      detail.mission.ownership == ownership &&
      detail.schedule.scheduledDate == scheduledDate &&
      detail.schedule.plannedDurationMinutes == plannedDurationMinutes &&
      detail.schedule.timePolicy == timePolicy &&
      _sameInstant(detail.schedule.fixedStartAt, fixedStartAt) &&
      detail.schedule.timeZone == timeZone;
}
