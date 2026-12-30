part of 'assistant_tools.dart';

/// 模型工具的参数准备或执行职责。
extension _AssistantToolExecution on AssistantTools {
  Future<OperationReceiptInfo?> _receipt(String id) =>
      _missions.reader.findOperationReceipt(id);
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

  // 原始参数来自授权日志。按键排序，避免 JSON 键序影响恢复。
  String _editDigest(String operation, Map<String, Object?> input) =>
      missionDigest([
        operation,
        {
          for (final key in input.keys.toList()..sort())
            key: switch (key) {
              'location' => normalizeMissionLocation(input[key] as String?),
              'notes' ||
              'description' ||
              'why' ||
              'title' ||
              'objective' => missionText(input[key] as String?),
              _ => input[key],
            },
        },
      ]);

  Future<ToolOutput?> _receiptDetail(
    OperationReceiptInfo? receipt,
    Map<String, Object?> input,
    String operation, {
    MissionDetail? original,
  }) async {
    final missionId = input['missionId'];
    if (receipt == null) return null;
    if (missionId is! String ||
        receipt.entityId != missionId ||
        receipt.kind != 'mission_edit') {
      return null;
    }
    final base = _receiptMap(receipt)['base'];
    if (base is! String || original != null && base != original.editBase) {
      return null;
    }
    final saved = await _missions.findDetail(missionId: missionId);
    if (saved == null) return null;
    final proof = editFingerprint(
      missionId,
      base,
      _editDigest(operation, input),
      saved.editable,
      saved.schedule,
    );
    return proof == receipt.fingerprint
        ? _missionResult(operation, saved)
        : null;
  }

  Future<bool> _cancelled(String id, String missionId) async {
    final receipt = await _receipt(id);
    return receipt?.kind == 'cancelMission' &&
        receipt?.entityId == missionId &&
        receipt?.fingerprint == cancellationFingerprint(missionId) &&
        (await _missions.findDetail(
              missionId: missionId,
            ))?.mission.cancelledAt !=
            null;
  }

  Future<ToolOutput?> _recoverOutcome({
    required String toolName,
    required String idempotencyKey,
    required Map<String, Object?> input,
  }) async {
    final resolved = tryResolveToolCall(toolName, input);
    if (resolved != null) {
      toolName = resolved.legacyName;
      input = resolved.input;
    }
    const uuid = Uuid();
    final action = toolName == 'manageGoal'
        ? goalMaintenanceAction(input['action'])
        : null;
    if (action != null) {
      return _receiptPage(
        idempotencyKey,
        'goal_${action.name}',
        (result) => result..remove('attachmentKeys'),
        entityId: input['goalId'],
      );
    }
    if (toolName == 'manageMissions') {
      return _receiptPage(
        idempotencyKey,
        'missions_${input['action']}',
        (result) => maintenanceOperationPage(result, 0),
      );
    }
    final commandId = uuid.v5(Namespace.url.value, idempotencyKey);
    if (toolName == 'startMakeup') {
      final detail = await _missions.findDetail(
        missionId: input['missionId'] as String,
      );
      final raw = input['evidenceDeadlineAt'] as String?;
      final deadline = raw == null ? null : parseZonedInstant(raw, '材料截止时刻');
      if (detail == null || savedMakeup(detail, commandId, deadline) == null) {
        return null;
      }
      return ToolOutput.success(
        jsonEncode({'saved': true, 'missionId': detail.mission.id}),
      );
    }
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
        if (result['evidenceId'] is String &&
            result['deadlineStatus'] is String) {
          return ToolOutput.success(receipt.resultJson);
        }
        final detail = await _missions.findDetail(
          missionId: input['missionId'] as String,
        );
        if (detail == null) return null;
        final savedEvidence = detail.evidence
            .where((item) => item.sourceRecordId == input['recordId'])
            .firstOrNull;
        if (savedEvidence == null) return null;
        final submittedAt = savedEvidence.submittedAt;
        final deadline = detail.schedule.evidenceDeadlineAt;
        final missed =
            detail.failures.any(
              (failure) => failure.trigger == evidenceDeadlineMissedTrigger,
            ) ||
            (deadline != null && !submittedAt.isBefore(deadline));
        final deadlineResult = deadline == null
            ? EvidenceSubmissionResult.noDeadline
            : missed
            ? EvidenceSubmissionResult.deadlineMissed
            : EvidenceSubmissionResult.submitted;
        return ToolOutput.success(
          jsonEncode({
            ...Map<String, Object?>.from(result),
            'evidenceId': savedEvidence.id,
            'deadlineStatus': evidenceDeadlineStatus(deadlineResult),
          }),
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
        final receipt = await resolvePlanReceipt(
          await _receipt(idempotencyKey),
          _receipt,
        );
        if (receipt == null) return null;
        return AssistantTools._success(
          planOperationPage(
            _receiptMap(receipt),
            0,
            operationId: idempotencyKey,
          ),
        );
      case 'updateGoal':
      case 'updateGoalNode':
        return _goalReceiptOutcome(idempotencyKey, toolName, input);
      case 'createMission':
      case 'retryMission':
        MissionDetail? source;
        if (toolName == 'retryMission') {
          final sourceId = input['missionId'];
          if (sourceId is! String) return null;
          source = await _missions.findDetail(missionId: sourceId);
          if (source == null) return null;
        }
        // 重建的是业务值，提交时间以首次写入为准。无法重建时保留未知结果。
        final MissionCreation expected;
        try {
          final values = source == null
              ? input
              : AssistantScheduleService.retryValues(input, source);
          expected = _plans.creation(values, idempotencyKey, retry: source);
        } on ArgumentError {
          return null;
        } on TypeError {
          return null;
        }
        final saved = await _missions.findDetail(
          missionId: expected.mission.id,
        );
        return saved != null && saved.matchesCreation(expected)
            ? _missionResult(toolName, saved)
            : null;
      case 'rescheduleMission':
      case 'updateMission':
        return _receiptDetail(await _receipt(idempotencyKey), input, toolName);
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
        final detail = await _missions.findDetail(missionId: missionId);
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
        final missionId = input['missionId'];
        if (missionId is! String ||
            !await _cancelled(idempotencyKey, missionId)) {
          return null;
        }
        return AssistantTools._success(_cancelResult(missionId));
      case 'createGoal':
      case 'createGoalOutline':
      case 'createGoalNode':
        try {
          final request = _goalRequest(toolName, input, idempotencyKey);
          return await _savedGoal(request) ? _goalResult(request) : null;
        } on ArgumentError {
          return null;
        } on TypeError {
          return null;
        }
      default:
        return null;
    }
  }

  Future<ToolOutput> _applyPlan(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final result = await _commitPlan(
      _call(context, input),
      context.idempotencyKey,
    );
    return result.output;
  }

  Future<({ScheduleProposal plan, ToolOutput output, bool blocked})>
  _commitPlan(
    PreparedToolCall prepared,
    String fallbackId, {
    String? operationId,
    bool associateSession = false,
  }) async {
    final originals = prepared.snapshot['planOriginals'];
    if (originals is! Map<String, MissionDetail>) {
      // 应用重启或超时恢复后可能没有原任务快照；宁可要求重新提案，也不能用空快照写入。
      throw const ToolRejected('plan_rejected', '计划提案上下文已丢失，请重新查询任务并提出计划');
    }
    try {
      final scope = prepared.scope;
      final basis = prepared.basis;
      if (scope != null &&
          basis == null &&
          scope.mode != AssistantPlanningMode.initial) {
        throw const ToolRejected('planning_basis_stale', '规划依据已丢失，请重新读取');
      }
      // 在提交时从最终编辑内容派生身份，避免另存一份需要手动刷新的编号；
      // 主动决策等跨入口提交可显式传入稳定操作身份。
      final resolvedOperationId =
          operationId ??
          (scope == null
              ? fallbackId
              : AssistantScheduleService.planningOperationId(
                  goalId: scope.goalId,
                  windowStartDate: scope.windowStartDate,
                  windowEndDate: scope.windowEndDate,
                  input: prepared.input,
                  analysisVersions: basis?.versions ?? const {},
                ));
      final plan = _plans.build(
        prepared.input,
        originals,
        resolvedOperationId,
        basis: basis,
        callId:
            resolvedOperationId != fallbackId &&
                (operationId == null || associateSession)
            ? fallbackId
            : null,
      );
      final receipt = await _missions.applyPlan(plan);
      final page = planOperationPage(
        _receiptMap(receipt),
        0,
        operationId: plan.callId ?? resolvedOperationId,
      );
      if (page['status'] != 'blocked') {
        await _recordAdoptedSkill(prepared, plan, page);
      }
      final rawAdjustments = prepared.snapshot['userAdjustmentsByItemId'];
      final adjustments = rawAdjustments is Map && rawAdjustments.isNotEmpty
          ? Map<String, Object?>.from(rawAdjustments)
          : null;
      final output = ToolOutput.success(
        jsonEncode({
          ...page,
          'intent': prepared.input['intent'] ?? 'PLAN',
          'planningBasis': ?prepared.planningBasis,
          'userAdjustments': ?adjustments,
          if (scope != null)
            'planningWindow': {
              'startDate': scope.windowStartDate,
              'endDate': scope.windowEndDate,
              'timeZone': scope.timeZone,
            },
        }),
      );
      return (plan: plan, output: output, blocked: page['status'] == 'blocked');
    } on PlanningBasisConflict catch (error) {
      throw ToolRejected('planning_basis_stale', error.message);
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

  /// 普通规划会话与主动规划共用同一采纳记录落库入口：
  /// 只有实际保存且未跳过的计划条目，才绑定其明确采用的技能版本。
  Future<void> _recordAdoptedSkill(
    PreparedToolCall prepared,
    ScheduleProposal plan,
    Map<String, Object?> page,
  ) async {
    final rawApplied = prepared.snapshot['appliedSkill'];
    if (rawApplied is! Map) return;
    final knowledge = _knowledge;
    final applications = <Map<String, Object?>>[];
    page['skillApplications'] = applications;
    if (knowledge == null) {
      page['skillWarning'] = '计划已保存，当前无法登记技能。请勿重复排期。';
      return;
    }
    try {
      final skillId = rawApplied['skillId'] as String;
      final revision = rawApplied['revision'] as int;
      final itemIds = rawApplied['itemIds'] as List;
      final expectedOutcome = rawApplied['expectedOutcome'] as String?;
      final adjustmentsByItem =
          prepared.snapshot['userAdjustmentsByItemId'] as Map?;

      if (!await knowledge.isAutoLearningEnabled()) {
        page['skillWarning'] = '计划已保存，自动学习已关闭，未登记技能。请勿重复排期。';
        return;
      }
      for (final entry in plan.items) {
        if (entry.isSkip || !itemIds.contains(entry.id)) continue;
        final goalId = entry.isCreation
            ? entry.creation!.mission.goalId
            : entry.original?.mission.goalId;
        final itemAdjustments = adjustmentsByItem?[entry.id];
        final record = await knowledge.recordSkillApplication(
          skillId: skillId,
          skillRevision: revision,
          missionId: entry.missionId,
          goalId: goalId,
          expectedOutcome: expectedOutcome,
          userAdjustments: itemAdjustments is Map
              ? Map<String, Object?>.from(itemAdjustments)
              : null,
        );
        applications.add({
          'itemId': entry.id,
          'missionId': record.missionId,
          'goalId': ?record.goalId,
          'applicationId': record.id,
        });
        _onSkillApplicationRecorded?.call();
      }
    } catch (_) {
      page['skillWarning'] = '计划已保存，技能登记未全部完成。仅使用已返回的 applicationId，请勿重复排期。';
    }
  }

  Future<ToolOutput> _completeHistory(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final prepared = _call(context, input);
    try {
      final receipt = await _missions.completeHistory(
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
        final saved = await _goals.reader.findById(goal.id);
        return saved != null &&
            saved.title == expectedTitle &&
            saved.description == expectedDescription &&
            saved.why == expectedWhy &&
            saved.desireLevel == expectedDesire;
      },
      write: () => _goals.updateGoal(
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
        final saved = await _goals.reader.findNodeById(node.id);
        return saved != null &&
            saved.title == expectedTitle &&
            saved.description == expectedDescription;
      },
      write: () => _goals.updateNode(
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
  Future<ToolOutput> _createMission(
    Map<String, Object?> input,
    ToolContext context, {
    bool retry = false,
  }) async {
    final prepared = _call(context, input);
    final operation = retry ? 'retryMission' : 'createMission';
    final rejectedCode = retry ? 'retry_rejected' : 'create_rejected';
    final request = _prepareWithoutWrite(
      () => _plans.creation(
        prepared.input,
        context.idempotencyKey,
        retry: retry ? prepared.snapshot['detail'] as MissionDetail : null,
      ),
    );
    try {
      await _missions.createPrepared(request);
    } catch (error) {
      final saved = await _missions.findDetail(missionId: request.mission.id);
      if (saved != null) {
        if (saved.matchesCreation(request)) {
          return _missionResult(operation, saved);
        }
        throw ToolRejected(rejectedCode, '同一操作编号已保存为其他内容，或任务已被再次修改，请核对任务记录');
      }
      if (error is ArgumentError || error is StateError) {
        throw ToolRejected(
          rejectedCode,
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    final saved = await _missions.findDetail(missionId: request.mission.id);
    if (saved == null) {
      throw StateError(retry ? '新尝试保存后未能读取，请核对结果' : '创建提交后未能读取任务');
    }
    return _missionResult(operation, saved);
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
          ? _prepareWithoutWrite(
              () => _plans.instant(
                values['scheduledDate'] as String,
                values['fixedStartLocal'] as String,
                previous: original.schedule,
              ),
            )
          : null,
      content: AssistantScheduleService.contentEdit(
        values,
        original.executionPlan,
      ),
      description: _textEdit(values, 'description'),
      location: _textEdit(values, 'location'),
      why: _textEdit(values, 'why'),
      operationId: context.idempotencyKey,
      requestDigest: _editDigest(operation, values),
    );
    try {
      await _missions.edit(original: original, input: editInput);
    } catch (error) {
      final receipt = await _receipt(context.idempotencyKey);
      final result = await _receiptDetail(
        receipt,
        values,
        operation,
        original: original,
      );
      if (result != null) {
        _missions.refreshAfterExternalCommit();
        return result;
      }
      if (error is ArgumentError ||
          error is MissionEditConflict ||
          receipt != null) {
        throw ToolRejected(
          'edit_rejected',
          userErrorMessage(error, fallback: '未能确认本次修改，请核对最新任务'),
        );
      }
      rethrow;
    }
    final saved = await _missions.findDetail(missionId: original.mission.id);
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
      if (!_userStatement().contains(basis)) {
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
    final command = _prepareWithoutWrite(
      () => _missions.prepareExecution(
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
      final event = await _missions.execute(command);
      return _eventResult(event, detail.mission.id);
    } catch (error) {
      final current = await _missions.findDetail(missionId: detail.mission.id);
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
      await _missions.cancel(
        missionId: missionId,
        operationId: context.idempotencyKey,
      );
    } catch (error) {
      if (await _cancelled(context.idempotencyKey, missionId)) {
        _missions.refreshAfterExternalCommit();
        return AssistantTools._success(_cancelResult(missionId));
      }
      if (error is ExecutionConflict ||
          error is ArgumentError ||
          error is StateError) {
        throw ToolRejected(
          'cancel_rejected',
          error is ExecutionConflict
              ? '${userErrorMessage(error, fallback: '任务已经开始，不能直接取消')}；如需撤销误标完成请用 mission(method="delete", missionId="$missionId", mode="reset")，如需彻底删除请用 mode="delete"'
              : userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
      rethrow;
    }
    return AssistantTools._success(_cancelResult(missionId));
  }

  // 首次提交与结果恢复使用同一份规范化、稳定编号和成功输出。
  GoalCreation _goalRequest(
    String tool,
    Map<String, Object?> input,
    String id,
  ) => switch (tool) {
    'createGoalOutline' => _goals.prepareOutlineImport(
      AssistantGoalOutline.parse(input),
      requestId: id,
    ),
    'createGoalNode' => _goals.prepareNodeCreation(
      goalId: input['goalId'] as String,
      title: input['title'] as String,
      parentNodeId: input['parentNodeId'] as String?,
      description: input['description'] as String?,
      requestId: id,
    ),
    'createGoal' => _goals.prepareCreation(
      title: input['title'] as String,
      description: input['description'] as String?,
      why: input['why'] as String?,
      desireLevel: input['desireLevel'] as int?,
      requestId: id,
    ),
    _ => throw ArgumentError('未知目标操作'),
  };

  Future<bool> _savedGoal(GoalCreation request) async => switch (request) {
    GoalOutlineCreation() => await _goals.reader.matchesOutline(request),
    GoalNodeCreation() =>
      (await _goals.reader.findNodeById(request.id))?.matchesRequest(request) ??
          false,
    Goal() =>
      (await _goals.reader.findById(request.id))?.matchesRequest(request) ??
          false,
  };

  ToolOutput _goalResult(GoalCreation request) {
    if (request is GoalNodeCreation) {
      return AssistantTools._success({
        'ok': true,
        'operation': 'createGoalNode',
        'goalId': request.goalId,
        'nodeId': request.id,
      });
    }
    final goal = request is GoalOutlineCreation
        ? request.goal
        : request as Goal;
    return AssistantTools._success({
      'ok': true,
      'operation': request is GoalOutlineCreation
          ? 'createGoalOutline'
          : 'createGoal',
      'goalId': goal.id,
      'title': goal.title,
      if (request is GoalOutlineCreation) ...{
        if (request.existingGoal) 'appended': true,
        'nodeCount': request.nodes.length,
        'nodes': [
          for (final node in request.nodes)
            {
              'goalNodeId': node.id,
              'title': node.title,
              'parentNodeId': node.parentNodeId,
              if (request.outlineKeysByNodeId[node.id] case final mapping?) ...{
                'key': mapping.key,
                'parentKey': mapping.parentKey,
              },
            },
        ],
        'usage': '排期使用这里返回的 goalNodeId，不要用大纲 key 或节点名称。items 必须是 JSON 数组。',
        'nextStep': AssistantGoalOutline.nextStep,
      },
      'references': [
        {'type': 'goal', 'id': goal.id, 'title': goal.title},
      ],
    });
  }

  Future<ToolOutput> _createGoal(
    String tool,
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final callInput = _call(context, input).input;
    final GoalCreation request;
    if (tool == 'createGoalOutline' && callInput['goalId'] is String) {
      final parsed = _prepareWithoutWrite(
        () => AssistantGoalOutline.parse(callInput, existingGoal: true),
      );
      try {
        request = await _goals.prepareOutlineAppend(
          goalId: callInput['goalId'] as String,
          outline: parsed,
          parentNodeId: callInput['parentNodeId'] as String?,
          requestId: context.idempotencyKey,
        );
      } catch (error) {
        if (error is ArgumentError || error is StateError) {
          throw ToolRejected(
            'outline_rejected',
            userErrorMessage(error, fallback: '未能保存，请核对目标和大纲'),
          );
        }
        rethrow;
      }
    } else {
      request = _prepareWithoutWrite(
        () => _goalRequest(tool, callInput, context.idempotencyKey),
      );
    }
    if (request is GoalOutlineCreation && await _savedGoal(request)) {
      return _goalResult(request);
    }
    try {
      switch (request) {
        case GoalOutlineCreation():
          await _goals.importOutline(request);
        case GoalNodeCreation():
          await _goals.createNode(request);
        case Goal():
          await _goals.create(request);
      }
    } catch (error) {
      if (await _savedGoal(request)) return _goalResult(request);
      if (error is ArgumentError || error is StateError) {
        final code = switch (request) {
          GoalOutlineCreation() => 'outline_rejected',
          GoalNodeCreation() => 'node_create_rejected',
          _ => 'createGoal_rejected',
        };
        throw ToolRejected(
          code,
          userErrorMessage(error, fallback: '未能保存，请核对目标和大纲'),
        );
      }
      rethrow;
    }
    if (request is GoalOutlineCreation && !request.existingGoal) {
      onGoalOutlineCreated?.call(request.goal.id);
    }
    return _goalResult(request);
  }

  PreparedToolCall _call(ToolContext context, Map<String, Object?> input) {
    try {
      return _resolveCall(context.callId);
    } catch (_) {
      return PreparedToolCall(input);
    }
  }

  EditValue<String> _textEdit(Map<String, Object?> input, String key) =>
      input.containsKey(key)
      ? EditValue.replace(input[key] as String?)
      : const KeepValue();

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
      final goal = await _goals.reader.findById(entityId);
      if (goal == null || !_goalUpdateApplied(goal, input)) return null;
    } else {
      final node = await _goals.reader.findNodeById(entityId);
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
    if (input.containsKey('why') && goal.why != _trimmedText(input['why'])) {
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
        'mission': _detailSummary(detail),
        'references': [_reference(detail.mission.id, detail.mission.title)],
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
        'references': [_reference(missionId, '查看任务')],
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
