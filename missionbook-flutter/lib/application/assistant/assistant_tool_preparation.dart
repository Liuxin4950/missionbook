part of 'assistant_tools.dart';

/// 模型工具的参数准备或执行职责。
extension _AssistantToolPreparation on AssistantTools {
  Future<PreparedToolCall> _prepare(
    String rawToolName,
    Map<String, Object?> rawInput, {
    String? sessionId,
    required bool awaitingUserStatement,
    AssistantPlanningScope? planningScope,
  }) async {
    final resolved = resolveToolCall(rawToolName, rawInput);
    final result = await _prepareResolved(
      resolved.legacyName,
      resolved.input,
      sessionId: sessionId,
      awaitingUserStatement: awaitingUserStatement,
      planningScope: planningScope,
      readOnly: resolved.readOnly,
    );
    if (!routedToolNames.contains(rawToolName)) return result;
    final merged = Map<String, Object?>.of(rawInput);
    for (final key in merged.keys.toList()) {
      if (key == 'action' ||
          key == 'method' ||
          key == 'scope' ||
          key == 'mode') {
        continue;
      }
      if (resolved.input.containsKey(key) && !result.input.containsKey(key)) {
        // 准备器显式移除的字段（如切换 FLEXIBLE 时清空 fixedStartLocal）不能从原始参数残留。
        merged.remove(key);
      }
    }
    for (final entry in result.input.entries) {
      if (entry.key == 'action' ||
          entry.key == 'method' ||
          entry.key == 'scope' ||
          entry.key == 'mode') {
        continue;
      }
      if (entry.value != null || entry.key == 'desireLevel') {
        merged[entry.key] = entry.value;
      } else {
        merged.remove(entry.key);
      }
    }
    return PreparedToolCall(
      merged,
      snapshot: result.snapshot,
      scope: result.scope,
      basis: result.basis,
    );
  }

  Future<PreparedToolCall> _prepareResolved(
    String toolName,
    Map<String, Object?> input, {
    String? sessionId,
    required bool awaitingUserStatement,
    AssistantPlanningScope? planningScope,
    required bool readOnly,
  }) async {
    if (toolName == 'updateAssistantPersona') {
      final old = persona!();
      final next = _buildUpdatedPersona(old, input);
      final labels = <String>[
        if (input.containsKey('name')) '名称「${next.name}」',
        if (input.containsKey('userAddress'))
          next.userAddress.isEmpty ? '清除称呼' : '称呼「${next.userAddress}」',
        if (input.containsKey('rolePreset') || input.containsKey('rolePrompt'))
          '角色定位「${next.roleLabel}」',
        if (input.containsKey('replyStylePreset') ||
            input.containsKey('replyStylePrompt'))
          '回答风格「${next.replyStyleLabel}」',
      ];
      return PreparedToolCall(
        input,
        snapshot: {
          'persona': old,
          'nextPersona': next,
          'targetTitle': '修改助手设定 · ${labels.join('、')}',
        },
      );
    }
    if (toolName == 'rollbackAssistantPersona') {
      final revisionId = (input['revisionId'] as String?)?.trim() ?? '';
      if (revisionId.isEmpty) {
        throw const ToolRejected('invalid_input', '请先提供要回滚的版本编号 revisionId');
      }
      final history =
          await (readPersonaHistory?.call() ??
              Future.value(const <AssistantPersonaRevision>[]));
      final match = history.where((item) => item.id == revisionId).firstOrNull;
      if (match == null) {
        throw ToolRejected(
          'not_found',
          '未找到版本「$revisionId」，请先调用 persona(method="get", includeHistory=true) 查看可用版本。',
        );
      }
      final old = persona!();
      return PreparedToolCall(
        input,
        snapshot: {
          'persona': old,
          'revision': match,
          'nextPersona': match.persona,
          'targetTitle': '回滚助手设定至「${match.persona.name}」(${match.id})',
        },
      );
    }
    if (toolName == 'createPlanningFile') {
      final name = input['name'] as String? ?? '';
      return PreparedToolCall(
        input,
        snapshot: {'targetTitle': '在个人资料库保存「$name」'},
      );
    }
    if (toolName == 'appendPlanningFile' || toolName == 'replacePlanningFile') {
      final Map<String, Object?> file;
      try {
        file = await library!.describe(input['fileId'] as String);
      } on FormatException catch (error) {
        throw ToolRejected('invalid_file', error.message);
      }
      final name = file['name'];
      final title = toolName == 'appendPlanningFile'
          ? '向「$name」追加 ${(input['content'] as String? ?? '').runes.length} 字'
          : '编辑「$name」内容';
      return PreparedToolCall(input, snapshot: {'targetTitle': title});
    }
    if (const {
      'inspectPlanningPage',
      'delegatePlanningFile',
      'deletePlanningFile',
    }.contains(toolName)) {
      final Map<String, Object?> file;
      try {
        file = await library!.describe(input['fileId'] as String);
      } on FormatException catch (error) {
        throw ToolRejected('invalid_file', error.message);
      }
      final name = file['name'] as String;
      var nextInput = input;
      if (toolName == 'deletePlanningFile') {
        final providedName = (input['name'] as String?)?.trim();
        if (providedName == null || providedName.isEmpty) {
          nextInput = {...input, 'name': name};
        } else if (providedName != name) {
          throw ToolRejected('invalid_file', '资料名称不符，请先核对文件（当前名称：$name）');
        }
      }
      final title = switch (toolName) {
        'inspectPlanningPage' =>
          '将「$name」第 ${input['page']} 页及本地文字发送给视觉模型，可能产生调用费用',
        'delegatePlanningFile' =>
          '将「$name」位置 ${input['offset']} 的一段正文发送至当前连接的开发环境',
        _ => '删除「$name」的资料库副本和处理结果',
      };
      return PreparedToolCall(nextInput, snapshot: {'targetTitle': title});
    }
    if (toolName == 'manageMissions') {
      if (input['missionIds'] == null &&
          input['goalId'] == null &&
          input['beforeDate'] == null &&
          input['phase'] == null &&
          input['all'] != true) {
        throw const ToolRejected(
          'scope_required',
          '请明确任务编号或筛选范围；只有用户明确要求所有任务时才可设置 all=true',
        );
      }
      try {
        final proposal = await _missions.reader.prepareMaintenance(
          action: MissionMaintenanceAction.values.byName(
            input['action'] as String,
          ),
          ids: (input['missionIds'] as List?)?.cast<String>(),
          goalId: input['goalId'] as String?,
          beforeDate: input['beforeDate'] as String?,
          phase: input['phase'] as String?,
        );
        return PreparedToolCall(
          input,
          snapshot: {
            'maintenance': proposal,
            'targetTitle':
                '${switch (proposal.action) {
                  MissionMaintenanceAction.cancel => '取消',
                  MissionMaintenanceAction.delete => '永久删除',
                  MissionMaintenanceAction.reset => '撤销执行结果',
                }} · ${proposal.items.length} 项任务；${proposal.items.take(5).map((d) => d.mission.title).join('、')}${proposal.items.length > 5 ? '等' : ''}${proposal.action == MissionMaintenanceAction.delete ? '；永久删除，不能恢复' : ''}',
          },
        );
      } on ArgumentError catch (error) {
        throw ToolRejected(
          'invalid_input',
          error.message?.toString() ?? '无效范围',
        );
      } on MissionEditConflict catch (error) {
        throw ToolRejected('conflict', error.message);
      }
    }
    if (readOnly) {
      return PreparedToolCall(input);
    }
    if ([
      'reportExecution',
      'correctExecutionTime',
      'startMakeup',
      'cancelMission',
    ].contains(toolName)) {
      final detail = await _missions.findDetail(
        missionId: input['missionId'] as String,
      );
      if (detail == null) {
        throw ToolRejected(
          'not_found',
          '任务 ${jsonEncode(input['missionId'])} 不存在或已删除，请重新查询',
        );
      }
      return PreparedToolCall(
        input,
        snapshot: {'detail': detail, 'targetTitle': detail.mission.title},
      );
    }
    if (toolName == 'writeNote' && _knowledge != null) {
      final title = input['title'] as String? ?? '';
      return PreparedToolCall(input, snapshot: {'targetTitle': '写入笔记「$title」'});
    }
    if (toolName == 'forgetNote' && _knowledge != null) {
      final targetGoal = await resolveKnowledgeGoal(
        input,
        defaultGoalId?.call(),
        _goals.reader,
      );
      final scope = input['scope'] == 'goal' || input['goalId'] != null
          ? KnowledgeScopeKind.goal
          : KnowledgeScopeKind.personal;
      final note = input['id'] is String
          ? await _knowledge.findNoteById(input['id'] as String)
          : await _knowledge.findNote(
              scopeKind: scope,
              goalId: scope == KnowledgeScopeKind.goal ? targetGoal : null,
              title: input['title'] as String,
            );
      if (note == null ||
          note.forgotten ||
          (note.goalId != null && note.goalId != targetGoal) ||
          ((input['scope'] != null || input['goalId'] != null) &&
              note.scopeKind != scope) ||
          (input['title'] != null &&
              normalizeNoteTitle(input['title'] as String) !=
                  normalizeNoteTitle(note.title))) {
        throw const ToolRejected('not_found', '当前范围内没有该笔记');
      }
      final label = note.goalId == null ? '个人笔记' : '目标笔记';
      return PreparedToolCall(
        {...input, 'title': note.title},
        snapshot: {
          'targetTitle': '忘记$label「${note.title}」',
          'forgetNoteId': note.id,
          'revision': note.revision,
        },
      );
    }
    if ((toolName == 'saveSkill' || toolName == 'manageSkill') &&
        _knowledge != null) {
      final rawName = (input['name'] as String?)?.trim();
      final rawId = (input['id'] as String?)?.trim();
      final displayName = rawName != null && rawName.isNotEmpty
          ? rawName
          : (rawId != null && rawId.isNotEmpty
                ? ((await _knowledge.findSkillById(rawId))?.name ?? rawId)
                : '');
      final verb = toolName == 'saveSkill'
          ? '保存'
          : input['mode'] == 'delete'
          ? '删除'
          : '停用';
      return PreparedToolCall(
        input,
        snapshot: {'targetTitle': '$verb技能「$displayName」'},
      );
    }
    if (toolName == 'evaluateSkillOutcome' && _knowledge != null) {
      return PreparedToolCall(input, snapshot: {'targetTitle': '记录技能验证结果'});
    }

    if (toolName == 'completeHistory') {
      final date = input['beforeDate'] as String;
      try {
        validateScheduledDate(date);
        if (input['afterDate'] != null) {
          validateScheduledDate(input['afterDate'] as String);
          if ((input['afterDate'] as String).compareTo(date) >= 0) {
            throw ArgumentError('起始日期必须早于截止日期');
          }
        }
      } on ArgumentError {
        throw const ToolRejected('invalid_date', '请使用有效的截止日期；起始日期需早于截止日期');
      }
      if (date.compareTo(_today()) > 0 ||
          (input['statement'] as String).trim().isEmpty) {
        throw const ToolRejected('invalid_history', '只能补记今天以前的任务，且需用户明确提供完成依据');
      }
      final goal = await _goals.reader.findById(input['goalId'] as String);
      if (goal == null) {
        throw ToolRejected(
          'not_found',
          '目标 ${jsonEncode(input['goalId'])} 不存在，请重新查询',
        );
      }
      final List<MissionDetail> past;
      try {
        past = await _missions.reader.findHistoryScope(
          goal.id,
          date,
          afterDate: input['afterDate'] as String?,
        );
      } on ArgumentError catch (error) {
        throw ToolRejected('too_many', error.message?.toString() ?? '请缩小日期范围');
      }
      if (past.length > 10000) {
        throw const ToolRejected('too_many', '请缩小日期范围，每批最多10000项');
      }
      final eligible = <MissionDetail>[];
      final excluded = <MissionDetail>[];
      for (final detail in past) {
        (isHistoricalCompletionCandidate(
                  detail,
                  beforeDate: date,
                  goalId: goal.id,
                )
                ? eligible
                : excluded)
            .add(detail);
      }
      eligible.sort((a, b) => a.mission.id.compareTo(b.mission.id));
      excluded.sort((a, b) => a.mission.id.compareTo(b.mission.id));
      return PreparedToolCall(
        input,
        snapshot: {
          'targetTitle': goal.title,
          'historyMissions': eligible,
          'historyExcluded': excluded,
        },
      );
    }
    if (toolName == 'planMissions') {
      final required =
          AssistantScheduleService.schema['required'] as List<String>;
      final missing = required
          .where(
            (key) =>
                input[key] == null ||
                input[key] is String && (input[key] as String).trim().isEmpty,
          )
          .toList();
      if (missing.isNotEmpty) {
        throw ToolRejected(
          'invalid_plan',
          '缺少顶层参数 ${missing.join('、')}${missing.contains('title') ? '，请填写计划名称' : ''}',
          details: {
            'missingFields': missing,
            'requiredFields': required,
            'correctable': true,
          },
        );
      }
      try {
        final draft = await _plans.prepare(input, scope: planningScope);
        final checkedGoals = <String, Goal>{};
        final checkedNodes = <String, Map<String, GoalNode>>{};
        for (final item in AssistantScheduleService.rows(draft.input)) {
          if (item['kind'] != 'CREATE') continue;
          await _validateGoalOwnership(
            owner: item['goalId'] as String?,
            nodeId: item['goalNodeId'] as String?,
            label: '条目 ${item['itemId']}「${item['title']}」',
            checkedGoals: checkedGoals,
            checkedNodes: checkedNodes,
          );
        }
        PlanningBasis? basis;
        if (planningScope != null) {
          final rawBasis = draft.input['basis'];
          if (rawBasis is Map) {
            basis = await _missions.reader.readPlanningBasis(
              planningScope.goalId,
              planningScope.nodeId,
              (rawBasis['reviewMissionIds'] as List).cast<String>(),
              Map<String, int>.from(rawBasis['analysisVersions'] as Map),
            );
          } else if (planningScope.mode != AssistantPlanningMode.initial) {
            throw const ToolRejected(
              'planning_basis_stale',
              '缺少有效的规划依据，请先调用 goal(method="get", scope="review") 读取后重试。',
            );
          }
        }
        final appliedSkill = await _resolvePlanAppliedSkill(
          input['appliedSkill'],
          items: AssistantScheduleService.rows(draft.input),
          originals: draft.originals,
          sessionId: sessionId,
        );
        final prepared = PreparedToolCall(
          draft.input,
          scope: planningScope,
          basis: basis,
          snapshot: {
            'planOriginals': draft.originals,
            'appliedSkill': ?appliedSkill,
          },
        );
        prepared.snapshot['planConflicts'] = await previewPlan(prepared);
        return prepared;
      } on PlanningBasisConflict catch (error) {
        throw ToolRejected('planning_basis_stale', error.message);
      } on ArgumentError catch (error) {
        throw ToolRejected(
          'invalid_plan',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      } on StateError catch (error) {
        throw ToolRejected(
          'invalid_plan',
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
    }
    if (toolName == 'createGoalOutline' && input['goalId'] is String) {
      final goal = await _goals.reader.findById(input['goalId'] as String);
      if (goal == null || goal.status == GoalStatus.archived) {
        throw ToolRejected(
          'not_found',
          '目标 ${jsonEncode(input['goalId'])} 不存在或已归档，请重新查询',
        );
      }
      final count = AssistantGoalOutline.rows(input).length;
      return PreparedToolCall(
        input,
        snapshot: {
          'goal': goal,
          'targetTitle': '向「${goal.title}」导入大纲（$count 个节点）',
        },
      );
    }
    if (toolName == 'manageGoalNode') {
      final goalId = input['goalId'] as String?;
      final nodeId = input['nodeId'] as String?;
      if (goalId == null || nodeId == null) {
        throw const ToolRejected('invalid_input', '需要提供 goalId 和 nodeId');
      }
      final nodes = await _goals.reader.findNodes(goalId);
      final target = nodes.where((n) => n.id == nodeId).firstOrNull;
      if (target == null) {
        throw ToolRejected('not_found', '目标 $goalId 中未找到节点 $nodeId');
      }
      final actionLabel = switch (input['action']) {
        'archive' => '归档节点',
        'restore' => '恢复节点',
        'moveUp' => '上移节点',
        'moveDown' => '下移节点',
        _ => '管理节点',
      };
      return PreparedToolCall(
        input,
        snapshot: {
          'goalNode': target,
          'goalNodes': nodes,
          'targetTitle': '$actionLabel「${target.title}」',
        },
      );
    }
    if (toolName == 'updateGoal' || toolName == 'manageGoal') {
      final goal = await _goals.reader.findById(input['goalId'] as String);
      if (goal == null) {
        throw ToolRejected(
          'not_found',
          '目标 ${jsonEncode(input['goalId'])} 不存在，请重新查询',
        );
      }
      if (toolName == 'manageGoal') {
        final action = goalMaintenanceAction(input['action']);
        if (action != null) {
          final proposal = await _goals.prepareMaintenance(
            goal.id,
            action,
            _clock(),
          );
          return PreparedToolCall(
            input,
            snapshot: {
              'goal': goal,
              'goalMaintenance': proposal,
              'targetTitle': goalMaintenanceDescription(proposal),
            },
          );
        }
      }
      return PreparedToolCall(
        input,
        snapshot: {'goal': goal, 'targetTitle': goal.title},
      );
    }
    if (toolName == 'updateGoalNode') {
      final node = await _goals.reader.findNodeById(input['nodeId'] as String);
      if (node == null) throw const ToolRejected('not_found', '节点不存在');
      return PreparedToolCall(
        input,
        snapshot: {'node': node, 'targetTitle': node.title},
      );
    }
    if (toolName == 'createMission') {
      final values = Map<String, Object?>.from(input);
      await _validateGoalOwnership(
        owner: values['goalId'] as String?,
        nodeId: values['goalNodeId'] as String?,
        label: '任务「${values['title'] ?? ''}」',
        checkedGoals: {},
        checkedNodes: {},
      );
      final error = _singleTaskScopeError(
        toolName,
        values,
        planningScope: planningScope,
      );
      if (error != null) throw ToolRejected('planning_scope', error);
      return PreparedToolCall(values, scope: planningScope);
    }
    if (toolName == 'rescheduleMission' ||
        toolName == 'updateMission' ||
        toolName == 'executeMission' ||
        toolName == 'retryMission') {
      final detail = await _missions.findDetail(
        missionId: input['missionId'] as String,
      );
      if (detail == null) throw const ToolRejected('not_found', '任务不存在，请刷新后重试');
      void checkScope() {
        final error = _singleTaskScopeError(
          toolName,
          input,
          planningScope: planningScope,
          originals: {detail.mission.id: detail},
        );
        if (error != null) throw ToolRejected('planning_scope', error);
      }

      if (toolName == 'retryMission') {
        if (detail.phase != MissionPhase.closed &&
            detail.phase != MissionPhase.cancelled) {
          throw const ToolRejected('retry_rejected', '只能从已结束或已取消任务创建新尝试');
        }
        if (detail.mission.verificationPolicy ==
                VerificationPolicy.requiredEvidence &&
            input['evidenceDeadlineLocal'] == null) {
          throw const ToolRejected(
            'deadline_required',
            '请先询问用户本次尝试的新材料截止时间，不沿用旧截止',
          );
        }
        checkScope();
        return PreparedToolCall(
          AssistantScheduleService.retryValues(input, detail),
          scope: planningScope,
          snapshot: {'detail': detail},
        );
      }
      if (toolName == 'rescheduleMission' || toolName == 'updateMission') {
        checkScope();
        final values = {...input};
        AssistantScheduleService.fillTiming(values, detail.schedule);
        return PreparedToolCall(
          values,
          scope: planningScope,
          snapshot: {'detail': detail},
        );
      }
      // 开发模式先固定任务快照，用户在本机核实陈述后由 validate 和执行器再次校验。
      final basisError = awaitingUserStatement && input['type'] == 'END'
          ? null
          : endBasisError(input);
      if (basisError != null) {
        throw ToolRejected('user_basis_required', basisError);
      }
      return PreparedToolCall(input, snapshot: {'detail': detail});
    }
    return PreparedToolCall(input);
  }

  /// 仅当本次计划明确声明了本会话已实际读取且未改动的技能版本时，才绑定采纳元数据；
  /// 在保存计划前核实技能版本及条目，让模型有机会纠正。
  Future<Map<String, Object?>?> _resolvePlanAppliedSkill(
    Object? raw, {
    required List<Map<String, Object?>> items,
    required Map<String, MissionDetail> originals,
    required String? sessionId,
  }) async {
    final knowledge = _knowledge;
    if (raw is! Map) return null;
    if (knowledge == null) {
      throw const ToolRejected(
        'skill_unavailable',
        '未保存计划，当前无法登记技能，请移除 appliedSkill。',
      );
    }
    final name = raw['name'];
    final rawItemIds = raw['itemIds'];
    if (name is! String ||
        name.trim().isEmpty ||
        rawItemIds is! List ||
        rawItemIds.isEmpty) {
      return null;
    }
    final skill = await knowledge.findSkillByName(name.trim());
    if (skill == null || !skill.status.isSelectable) {
      throw const ToolRejected(
        'skill_unavailable',
        '未保存计划，请核对独立技能名称与状态，或移除 appliedSkill。',
      );
    }
    if (_loadedSkillRevision?.call(sessionId, skill.id) != skill.revision) {
      throw const ToolRejected(
        'skill_read_required',
        '未保存计划。请先用 skill(method="get", name=...) 读取该技能最新正文，核对后再排期，或移除 appliedSkill。',
      );
    }
    final requested = {
      for (final id in rawItemIds.whereType<String>())
        if (id.trim().isNotEmpty) id.trim(),
    };
    final validItemIds = <String>[];
    for (final item in items) {
      final itemId = item['itemId'];
      if (itemId is! String || !requested.contains(itemId)) continue;
      if (item['kind'] == 'SKIP') continue;
      final itemGoalId = item['kind'] == 'CREATE'
          ? item['goalId'] as String?
          : originals[itemId]?.mission.goalId;
      if (!skill.isAvailableFor(itemGoalId)) continue;
      validItemIds.add(itemId);
    }
    if (validItemIds.length != requested.length) {
      throw const ToolRejected(
        'invalid_skill_items',
        '未保存计划。appliedSkill.itemIds 只能引用技能适用范围内且未跳过的条目。',
      );
    }
    final expectedOutcome =
        raw['expectedOutcome'] is String &&
            (raw['expectedOutcome'] as String).trim().isNotEmpty
        ? (raw['expectedOutcome'] as String).trim()
        : skill.expectedOutcome;
    return <String, Object?>{
      'skillId': skill.id,
      'revision': skill.revision,
      'itemIds': validItemIds,
      if (expectedOutcome != null && expectedOutcome.isNotEmpty)
        'expectedOutcome': expectedOutcome,
    };
  }

  /// END 依据的早期检查；执行器仍做权威校验，提案编辑后不能绕过。
  String? endBasisError(Map<String, Object?> input) {
    if (input['type'] != 'END') {
      return input['basis'] != null ? '只有 END 可以携带完成依据' : null;
    }
    final basis = (input['basis'] as String?)?.trim() ?? '';
    if (basis.isEmpty) return '结束任务必须提供用户完成依据的原话';
    if (!_userStatement().contains(basis)) {
      return '完成依据必须逐字引用当前用户消息（本轮最后一条用户消息）中的连续原文，不能拼接或改写';
    }
    return null;
  }

  String? _validate(
    String rawToolName,
    Map<String, Object?> rawInput, {
    AssistantPlanningScope? planningScope,
    Map<String, MissionDetail> originals = const {},
  }) {
    final tool = _toolsByName[rawToolName];
    if (tool == null) return '未知工具：$rawToolName';
    final schemaError = tool.validateInput(rawInput);
    if (schemaError != null) return schemaError;
    final ResolvedToolCall resolved;
    try {
      resolved = resolveToolCall(rawToolName, rawInput);
    } on ToolRejected catch (error) {
      return error.message;
    }
    final toolName = resolved.legacyName;
    final input = resolved.input;
    if (toolName == 'planMissions') {
      return AssistantScheduleService.validate(
        input,
        scope: planningScope,
        originals: originals,
      );
    }
    if (toolName == 'createMission' ||
        toolName == 'rescheduleMission' ||
        toolName == 'updateMission' ||
        toolName == 'retryMission') {
      final error = _singleTaskScopeError(
        toolName,
        input,
        planningScope: planningScope,
        originals: originals,
      );
      if (error != null) return error;
    }
    if (toolName == 'createGoalOutline') {
      return AssistantGoalOutline.validate(
        input,
        existingGoal: input['goalId'] is String,
      );
    }
    try {
      if (toolName == 'completeHistory') {
        validateScheduledDate(input['beforeDate'] as String);
        if (input['afterDate'] != null) {
          validateScheduledDate(input['afterDate'] as String);
          if ((input['afterDate'] as String).compareTo(
                input['beforeDate'] as String,
              ) >=
              0) {
            return '起始日期必须早于截止日期';
          }
        }
        if ((input['beforeDate'] as String).compareTo(_today()) > 0 ||
            (input['statement'] as String).trim().isEmpty) {
          return '请提供有效的历史日期范围和补记依据';
        }
      }
      if (input['scheduledDate'] is String) {
        validateScheduledDate(input['scheduledDate'] as String);
      }
      for (final field in ['title', 'objective']) {
        if (input[field] is String && (input[field] as String).trim().isEmpty) {
          return field == 'title' ? '名称不能为空' : '具体目标不能为空';
        }
      }
      if (input['fixedStartLocal'] case final String time) {
        final previous =
            (toolName == 'updateMission' || toolName == 'rescheduleMission')
            ? originals[input['missionId']]?.schedule
            : null;
        final date =
            input['scheduledDate'] as String? ?? previous?.scheduledDate;
        if (!AssistantScheduleService.validClock(time)) {
          return '开始时间请使用 HH:mm，例如 09:30';
        }
        if (date != null &&
            (previous != null ||
                toolName == 'createMission' ||
                toolName == 'retryMission')) {
          _plans.instant(date, time, previous: previous);
        }
      }
      if (input['evidenceDeadlineLocal'] case final String deadline) {
        _plans.deadline(deadline);
      }
      if (input['timePolicy'] == 'FIXED' && input['fixedStartLocal'] == null) {
        return '固定时间需要填写开始时刻';
      }
      if (input['type'] == 'EXTEND' && input['minutes'] == null) {
        return '延长需要填写增加的分钟数';
      }
      if (toolName == 'executeMission') {
        final basisError = endBasisError(input);
        if (basisError != null) return basisError;
      }
    } on ArgumentError catch (error) {
      return userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置');
    }
    return null;
  }

  /// 单任务工具的窗口与归属早期校验：返回错误文案或 null。
  String? _singleTaskScopeError(
    String toolName,
    Map<String, Object?> input, {
    AssistantPlanningScope? planningScope,
    Map<String, MissionDetail> originals = const {},
  }) {
    if (planningScope == null) return null;
    if (toolName == 'createMission') {
      final date = input['scheduledDate'] as String?;
      if (date != null) {
        final error = AssistantScheduleService.planningDateError(
          date,
          planningScope,
        );
        if (error != null) return error;
      }
      final owner = input['goalId'] as String?;
      if (owner != null && owner.isNotEmpty && owner != planningScope.goalId) {
        return '新任务不属于当前规划目标，请重新读取后再提出';
      }
      if (planningScope.nodeId != null) {
        final node = input['goalNodeId'] as String?;
        if (node != null && node.isNotEmpty && node != planningScope.nodeId) {
          return '新任务不属于当前规划节点，请重新读取后再提出';
        }
      }
      // 编辑提案时清空 goalId/goalNodeId 也要写回当前目标/节点，避免提交写 null。
      AssistantScheduleService.fillCreateMissionScope(input, planningScope);
      return null;
    }
    final missionId = input['missionId'] as String?;
    final original = missionId == null ? null : originals[missionId];
    if (original == null) return null;
    if (original.mission.goalId != planningScope.goalId) {
      return '任务不属于当前规划目标，请重新读取后再提出';
    }
    if (planningScope.nodeId != null &&
        original.mission.goalNodeId != planningScope.nodeId) {
      return '任务不属于当前规划节点，请重新读取后再提出';
    }
    final date =
        input['scheduledDate'] as String? ??
        (toolName == 'retryMission' ? null : original.schedule.scheduledDate);
    return date == null
        ? null
        : AssistantScheduleService.planningDateError(date, planningScope);
  }

  Future<List<ScheduleConflict>> _previewPlan(PreparedToolCall prepared) =>
      _plans.preview(
        prepared.input,
        prepared.snapshot['planOriginals'] as Map<String, MissionDetail>,
      );

  Future<void> _validateGoalOwnership({
    required String? owner,
    required String? nodeId,
    required String label,
    required Map<String, Goal> checkedGoals,
    required Map<String, Map<String, GoalNode>> checkedNodes,
  }) async {
    if (owner == null || owner.isEmpty) {
      if (nodeId != null && nodeId.isNotEmpty) {
        throw ToolRejected(
          'invalid_goal_node',
          '$label 指定节点时需要 goalId，请先用 goal(method="get") 核对归属。',
        );
      }
      return;
    }
    var goal = checkedGoals[owner];
    if (goal == null) {
      final loaded = await _goals.reader.findById(owner);
      if (loaded == null) {
        throw ToolRejected(
          'invalid_goal',
          '$label 的目标 $owner 不存在，请用 goal(method="get") 核对可用目标。',
        );
      }
      if (loaded.status != GoalStatus.active) {
        final stateLabel = switch (loaded.status) {
          GoalStatus.archived => '已归档',
          GoalStatus.paused => '已搁置',
          GoalStatus.achieved => '已达成',
          GoalStatus.dropped => '已放弃',
          GoalStatus.active => '进行中',
        };
        throw ToolRejected(
          'invalid_goal',
          '$label 的目标「${loaded.title}」（$owner）当前$stateLabel，请先恢复推进或改选其他进行中的目标。',
        );
      }
      goal = checkedGoals[owner] = loaded;
    }
    if (nodeId == null || nodeId.isEmpty) return;
    final nodes = checkedNodes[owner] ??= {
      for (final n in await _goals.reader.findNodes(owner)) n.id: n,
    };
    final target = nodes[nodeId];
    if (target == null) {
      final available = nodes.values
          .where((n) => n.archivedAt == null)
          .take(20)
          .map((n) => '${n.id}(${n.title})')
          .join('、');
      throw ToolRejected(
        'invalid_goal_node',
        '$label 的节点「$nodeId」不属于目标「${goal.title}」（$owner），请使用真实 goalNodeId 而非大纲临时 key。'
            '${available.isEmpty ? '请用 goal(method="get") 查询。' : '可用节点：$available。'}修正该条目后保留其他条目。',
      );
    }
    GoalNode? cursor = target;
    final visited = <String>{};
    while (cursor != null) {
      if (!visited.add(cursor.id)) {
        throw ToolRejected(
          'invalid_goal_node',
          '$label 的节点路径存在循环，请用 goal(method="get") 核对目标「${goal.title}」的大纲。',
        );
      }
      if (cursor.archivedAt != null) {
        throw ToolRejected(
          'invalid_goal_node',
          '$label 的节点「${cursor.title}」（${cursor.id}）已归档，请改选未归档的节点或先恢复该节点。',
        );
      }
      final parentId = cursor.parentNodeId;
      if (parentId == null) break;
      final parent = nodes[parentId];
      if (parent == null) {
        throw ToolRejected(
          'invalid_goal_node',
          '$label 的节点「${cursor.title}」缺少父节点 $parentId，请用 goal(method="get") 核对目标「${goal.title}」的大纲。',
        );
      }
      cursor = parent;
    }
  }

  T _prepareWithoutWrite<T>(T Function() prepare) {
    try {
      return prepare();
    } on ArgumentError catch (error) {
      throw ToolRejected(
        'invalid_arguments',
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    } on StateError catch (error) {
      throw ToolRejected(
        'invalid_arguments',
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    }
  }
}
