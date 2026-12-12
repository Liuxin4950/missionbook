part of 'assistant_tools.dart';

/// 模型工具的参数准备或执行职责。
class _AssistantToolQueries {
  _AssistantToolQueries(this._tools);
  final AssistantTools _tools;
  List<AgentTool> get tools => _tools.tools;

  ToolOutput _readResult(Map<String, Object?> result) {
    if (result['ok'] == false) {
      return ToolOutput.failure(
        result['code'] as String? ?? 'read_failed',
        result['message'] as String? ?? '读取失败',
      );
    }
    return ToolOutput.success(jsonEncode(result));
  }

  Future<ToolOutput> _scheduleQuery(Map<String, Object?> input, _) async {
    if (input['startAt'] != null || input['endAt'] != null) {
      DateTime? instant(Object? value) =>
          value is String && RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(value)
          ? DateTime.tryParse(value)
          : null;
      final start = instant(input['startAt']);
      final end = instant(input['endAt']);
      if (start == null ||
          end == null ||
          start.second != 0 ||
          end.second != 0 ||
          start.microsecond != 0 ||
          end.microsecond != 0 ||
          start.millisecond != 0 ||
          end.millisecond != 0 ||
          !end.isAfter(start) ||
          end.difference(start) > const Duration(days: 1)) {
        return ToolOutput.failure('invalid_window', '请提供明确的起止时间及其时区，时间窗不超过一天');
      }
      final day = tz.TZDateTime.from(
        start,
        tz.getLocation(defaultScheduleTimeZone),
      );
      final probe = _tools._missions.prepareCreation(
        title: '可用时段查询',
        scheduledDate: day.toIso8601String().substring(0, 10),
        timeZone: defaultScheduleTimeZone,
        plannedDurationMinutes: end.difference(start).inMinutes,
        timePolicy: TimePolicy.fixed,
        fixedStartAt: start,
      );
      final conflicts = await _tools._missions.checkPlan(
        ScheduleProposal(
          id: probe.mission.id,
          items: [ScheduleProposalItem.create(id: 'window', value: probe)],
        ),
      );
      return _readResult({
        'startAt': start.toIso8601String(),
        'endAt': end.toIso8601String(),
        'timeZone': defaultScheduleTimeZone,
        'conflictCount': conflicts.length,
        'conflicts': [
          for (final item in conflicts.take(8))
            {'missionId': item.otherMissionId, 'message': item.message},
        ],
      });
    }
    return _readResult(
      await _tools._unifiedReader.getSchedule(
        date: input['date'] as String?,
        offset: input['offset'] as int? ?? 0,
      ),
    );
  }

  Future<ToolOutput> _missionQuery(Map<String, Object?> input, _) async =>
      _readResult(
        await _tools._unifiedReader.getMission(
          mission: input['mission'] as String?,
          search: input['search'] as String?,
          goalId: input['goalId'] as String?,
          nodeId: input['nodeId'] as String?,
          date: input['date'] as String?,
          beforeDate: input['beforeDate'] as String?,
          phase: input['phase'] as String?,
          summaryOnly: input['summaryOnly'] == true,
          offset: input['offset'] as int? ?? 0,
        ),
      );
  Future<ToolOutput> _goalQuery(Map<String, Object?> input, _) async =>
      _readResult(
        await _tools._unifiedReader.getGoal(
          goal: input['goal'] as String?,
          node: input['node'] as String?,
          mission: input['mission'] as String?,
          offset: input['offset'] as int? ?? 0,
        ),
      );
  Future<ToolOutput> _planningReview(Map<String, Object?> input, _) async {
    final scope = _tools._resolvePlanningScope?.call() ?? _tools._planningScope;
    final goalId = input['goalId'] as String;
    final matchesScope = scope != null && scope.goalId == goalId;
    final result = await _tools._unifiedReader.planningReview(
      goalId: goalId,
      nodeId:
          (input['nodeId'] as String?) ??
          (matchesScope ? scope.nodeId : null),
      windowStartDate:
          (input['windowStartDate'] as String?) ??
          (matchesScope ? scope.windowStartDate : null),
      windowEndDate:
          (input['windowEndDate'] as String?) ??
          (matchesScope ? scope.windowEndDate : null),
      offset: input['offset'] as int? ?? 0,
      limit: input['limit'] as int? ?? 10,
    );
    if (result['goal'] == null) {
      // 与其它读工具一致：目标或节点不存在是拒绝而不是“空事实”。
      throw ToolRejected(
        'not_found',
        input['nodeId'] == null
            ? '目标 ${jsonEncode(input['goalId'])} 不存在，请重新查询'
            : '节点 ${jsonEncode(input['nodeId'])} 不存在或不属于该目标，请重新查询',
      );
    }
    return _readResult(result);
  }

  Future<ToolOutput> _missionContent(Map<String, Object?> input, _) async =>
      _readResult(
        await _tools._unifiedReader.content(
          input['missionId'] as String,
          input['field'] as String,
          offset: input['offset'] as int? ?? 0,
        ),
      );

  Map<String, Object?> _detailSummary(
    MissionDetail detail, {
    bool includeEvents = false,
  }) => {
    'id': detail.mission.id,
    'goalId': detail.mission.goalId,
    'nodeId': detail.mission.goalNodeId,
    'sourceMissionId': detail.mission.sourceMissionId,
    'verificationPolicy': detail.mission.verificationPolicy.name,
    'verificationCriteria': AssistantTools._preview(
      detail.executionPlan.verificationCriteria,
      500,
    ),
    'verificationCriteriaLength':
        detail.executionPlan.verificationCriteria?.length ?? 0,
    'evidenceDeadlineAt': detail.schedule.evidenceDeadlineAt
        ?.toUtc()
        .toIso8601String(),
    'timeZone': detail.schedule.timeZone,
    'title': AssistantTools._preview(detail.mission.title, 120),
    'objective': AssistantTools._preview(detail.executionPlan.objective, 500),
    'objectiveLength': detail.executionPlan.objective.length,
    'phase': detail.phase.name,
    'scheduledDate': detail.schedule.scheduledDate,
    'scheduleRevisionId': detail.schedule.id,
    'plannedMinutes': detail.schedule.plannedDurationMinutes,
    'timePolicy': detail.schedule.timePolicy.name,
    'location': AssistantTools._preview(detail.mission.location, 200),
    'fixedStartAt': detail.schedule.fixedStartAt?.toUtc().toIso8601String(),
    'stepCount': detail.executionPlan.steps.length,
    'notesPreview': AssistantTools._preview(detail.executionPlan.notes, 500),
    'notesLength': detail.executionPlan.notes?.length ?? 0,
    'ownership': AssistantTools._preview(detail.ownershipInfo?.label, 500),
    'cancelledAt': detail.mission.cancelledAt?.toUtc().toIso8601String(),
    if (includeEvents)
      'events': [
        for (final event in detail.events)
          {
            'id': event.id,
            'sequence': event.sequence,
            'type': event.type.name,
            'occurredAt': event.occurredAt.toUtc().toIso8601String(),
            'report': event.userReportedResult?.name,
          },
      ],
  };

  Map<String, Object?> _reference(
    String id,
    String title, {
    String type = 'mission',
  }) => {'type': type, 'id': id, 'title': AssistantTools._preview(title, 120)};
}
