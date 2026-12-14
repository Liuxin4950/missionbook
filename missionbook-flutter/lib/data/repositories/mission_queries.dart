part of 'drift_mission_repository.dart';
/// 同一连接与事务中的任务持久化职责。
class _MissionQueries {
  _MissionQueries(this._repository);
  final DriftMissionRepository _repository;
  AppDatabase get _db => _repository.database;
  Future<List<MissionScheduleRevisionRow>> _latestSchedules(List<String> ids, String alias) async {
    final schedules = _db.missionScheduleRevisions;
    final history = _db.alias(schedules, alias);
    final latest = _db.selectOnly(history)
      ..addColumns([history.revisionNumber.max()])
      ..where(history.missionId.equalsExp(schedules.missionId));
    return (_db.select(schedules)..where(
          (row) => row.missionId.isIn(ids) & row.revisionNumber.equalsExp(subqueryExpression<int>(latest)),
        ))
        .get();
  }
  Future<Map<String, List<ExecutionEvent>>> _eventsByMission(List<String> ids) async {
    final rows = await (_db.select(_db.executionEvents)
          ..where((row) => row.missionId.isIn(ids))
          ..orderBy([(row) => OrderingTerm.asc(row.sequence)]))
        .get();
    final result = <String, List<ExecutionEvent>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(eventFromRow(row));
    }
    return result;
  }
  Future<Map<String, List<FailureRecord>>> _failuresByMission(List<String> ids) async {
    final rows = await (_db.select(_db.failureRecords)..where((row) => row.missionId.isIn(ids))).get();
    final result = <String, List<FailureRecord>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(failureFromRow(row));
    }
    return result;
  }
  Future<Map<String, List<Evidence>>> _evidenceByMission(List<String> ids) async {
    final rows = await (_db.select(_db.evidenceRecords)
          ..where((row) => row.missionId.isIn(ids))
          ..orderBy([(row) => OrderingTerm.asc(row.submittedAt), (row) => OrderingTerm.asc(row.id)]))
        .get();
    final result = <String, List<Evidence>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(evidenceFromRow(row));
    }
    return result;
  }
  Future<Map<String, List<UserExecutionReport>>> _reportsByMission(List<String> ids) async {
    final rows = await (_db.select(_db.userExecutionReports)
          ..where((row) => row.missionId.isIn(ids))
          ..orderBy([(row) => OrderingTerm.asc(row.reportedAt), (row) => OrderingTerm.asc(row.id)]))
        .get();
    final result = <String, List<UserExecutionReport>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(userReportFromRow(row));
    }
    return result;
  }
  Iterable<List<MissionRow>> _pages(List<MissionRow> rows) sync* {
    for (var offset = 0; offset < rows.length; offset += 200) {
      yield rows.sublist(offset, (offset + 200).clamp(0, rows.length));
    }
  }
  /// 在一个一致快照内分块读取关联事实；归属按目标复用，避免逐任务查库。
  Future<List<MissionDetail>> _detailsForRows(List<MissionRow> rows) async {
    final result = <MissionDetail>[];
    final ownership = <String, MissionGoalChoices>{};
    final paths = <MissionOwnership, MissionOwnershipInfo>{};
    final goals = DriftGoalRepository(_db);
    for (final page in _pages(rows)) {
      final ids = page.map((row) => row.id).toList();
      final scheduleByMission = {
        for (final row in await _latestSchedules(ids, 'batch_schedule_history')) row.missionId: row,
      };
      final planByMission = {
        for (final row in await (_db.select(_db.executionPlans)..where((row) => row.missionId.isIn(ids))).get())
          row.missionId: row,
      };
      final events = await _eventsByMission(ids);
      final failures = await _failuresByMission(ids);
      final evidence = await _evidenceByMission(ids);
      final userByMission = await _reportsByMission(ids);
      for (final row in page) {
        final goalId = row.goalId;
        if (goalId != null && !ownership.containsKey(goalId)) {
          final goal = await goals.findById(goalId);
          if (goal == null) throw const FormatException('任务所属目标缺失');
          ownership[goalId] = MissionGoalChoices(goal: goal, nodes: await goals.findNodes(goalId));
        }
        final scheduleRow = scheduleByMission[row.id];
        final planRow = planByMission[row.id];
        if (scheduleRow == null || planRow == null) throw const FormatException('任务缺少排期或执行方案');
        final mission = missionFromRow(row);
        final schedule = scheduleFromRow(scheduleRow);
        final plan = executionPlanFromRow(planRow);
        validateEvidenceRequirement(
          policy: mission.verificationPolicy,
          criteria: plan.verificationCriteria,
          schedule: schedule,
        );
        result.add(
          MissionDetail(
            userReports: userByMission[row.id] ?? const [],
            mission: mission,
            schedule: schedule,
            executionPlan: plan,
            events: List.unmodifiable(events[row.id] ?? const <ExecutionEvent>[]),
            failures: List.unmodifiable(failures[row.id] ?? const <FailureRecord>[]),
            evidence: List.unmodifiable(evidence[row.id] ?? const <Evidence>[]),
            ownershipInfo: goalId == null
                ? null
                : paths.putIfAbsent(
                    mission.ownership,
                    () => ownership[goalId]!.resolve(mission.ownership),
                  ),
          ),
        );
      }
    }
    return result;
  }
  Future<PlannedMissionSnapshot> findPlannedSnapshot() => _db.transaction(() async {
    final checkedAt = _repository._now().millisecondsSinceEpoch;
    final active = await findActive();
    final row = await _db
        .customSelect(
          '''
SELECT r.fixed_start_at, r.planned_duration_minutes
${DriftMissionRepository._unstartedFixed}
 AND (r.fixed_start_at > ? OR r.fixed_start_at + r.planned_duration_minutes*60000 > ?)
ORDER BY r.fixed_start_at,m.id LIMIT 1
''',
          variables: [Variable<int>(checkedAt), Variable<int>(checkedAt)],
        )
        .getSingleOrNull();
    return PlannedMissionSnapshot(
      hasRunning: active.any((detail) => detail.phase == MissionPhase.running),
      nextEndAt: _nextScheduledEnd(active),
      refreshAfterExpiredCandidate: true,
      candidates: row == null
          ? []
          : [
              PlannedMissionPoint(
                start: DateTime.fromMillisecondsSinceEpoch(row.read<int>('fixed_start_at'), isUtc: true),
                end: DateTime.fromMillisecondsSinceEpoch(
                  row.read<int>('fixed_start_at') + row.read<int>('planned_duration_minutes') * 60000,
                  isUtc: true,
                ),
              ),
            ],
    );
  });
  DateTime? _nextScheduledEnd(List<MissionDetail> active) {
    DateTime? next;
    for (final detail in active) {
      final end = scheduledExecutionEnd(detail.schedule, detail.events);
      if (end != null && (next == null || end.isBefore(next))) next = end;
    }
    return next;
  }
  Future<List<MissionDetail>> findReminderCandidates() => _db.transaction(() async {
    final checkedAt = _repository._now().millisecondsSinceEpoch;
    final active = await findActive();
    final rows = await _db
        .customSelect(
          '''
SELECT m.* ${DriftMissionRepository._unstartedFixed}
ORDER BY CASE WHEN r.fixed_start_at+r.planned_duration_minutes*60000 > ? THEN 0 ELSE 1 END,
 CASE WHEN r.fixed_start_at+r.planned_duration_minutes*60000 > ?
   THEN r.fixed_start_at ELSE -r.fixed_start_at END, m.id
LIMIT 64
''',
          variables: [Variable<int>(checkedAt), Variable<int>(checkedAt)],
        )
        .get();
    return [
      ...active,
      ...await _detailsForRows([for (final row in rows) _db.missions.map(row.data)]),
    ];
  });
  Future<Set<String>> findFullyCompletedGoalNodeIds(String goalId) async {
    final rows = await _db
        .customSelect(
          '''
SELECT DISTINCT m.goal_node_id FROM missions m
WHERE m.goal_id=? AND m.goal_node_id IS NOT NULL
AND NOT EXISTS (
  SELECT 1 FROM missions pending
  WHERE pending.goal_id=m.goal_id AND pending.goal_node_id=m.goal_node_id
  AND NOT EXISTS (
    SELECT 1 FROM execution_events e
    WHERE e.mission_id=pending.id AND e.type='END'
      AND e.user_reported_result='COMPLETED'
  )
)
''',
          variables: [Variable<String>(goalId)],
        )
        .get();
    return {for (final row in rows) row.read<String>('goal_node_id')};
  }
  Future<List<MissionGoalChoices>> findGoalChoices() => _db.transaction(() async {
    final rows = await (_db.select(_db.goals)
          ..where((table) => table.status.equals('ACTIVE'))
          ..orderBy([(table) => OrderingTerm.desc(table.createdAt), (table) => OrderingTerm.asc(table.id)]))
        .get();
    final goals = DriftGoalRepository(_db);
    return [
      for (final row in rows)
        MissionGoalChoices(goal: (await goals.findById(row.id))!, nodes: await goals.findNodes(row.id)),
    ];
  });
  Future<MissionOwnershipInfo?> findOwnershipInfo(MissionOwnership ownership) => _db.transaction(() async {
    ownership.validate();
    if (ownership.goalId == null) return null;
    final goals = DriftGoalRepository(_db);
    final goal = await goals.findById(ownership.goalId!);
    if (goal == null) throw StateError('关联的目标不存在，请重新选择归属');
    final choices = MissionGoalChoices(goal: goal, nodes: await goals.findNodes(goal.id));
    return choices.resolve(ownership);
  });
  Future<List<MissionDetail>> findForGoal(String goalId) => _db.transaction(() async {
    final rows = await (_db.select(_db.missions)
          ..where((table) => table.goalId.equals(goalId))
          ..orderBy([(table) => OrderingTerm.desc(table.createdAt), (table) => OrderingTerm.asc(table.id)]))
        .get();
    return _detailsForRows(rows);
  });
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids) => _db.transaction(() async {
    if (ids.length > 10000 || ids.toSet().length != ids.length) {
      throw ArgumentError('任务编号重复或超过查询上限');
    }
    final rows = <MissionRow>[];
    for (var offset = 0; offset < ids.length; offset += 200) {
      final page = ids.sublist(offset, (offset + 200).clamp(0, ids.length));
      rows.addAll(await (_db.select(_db.missions)..where((row) => row.id.isIn(page))).get());
    }
    return _detailsForRows(rows);
  });
  Future<List<MissionDetail>> findHistoryScope(String goalId, String beforeDate, {String? afterDate}) =>
      _db.transaction(() async {
        validateScheduledDate(beforeDate);
        if (afterDate != null) {
          validateScheduledDate(afterDate);
          if (afterDate.compareTo(beforeDate) >= 0) throw ArgumentError('起始日期必须早于截止日期');
        }
        const latestDate = '''COALESCE(
            (SELECT scheduled_date FROM mission_schedule_revisions r
             WHERE r.mission_id=m.id ORDER BY r.revision_number DESC LIMIT 1), ''
          )''';
        final rows = await _db
            .customSelect(
              '''SELECT m.* FROM missions m WHERE m.goal_id=? AND $latestDate < ?${afterDate == null ? '' : ' AND $latestDate >= ?'} ORDER BY m.id LIMIT 10001''',
              variables: [
                Variable.withString(goalId),
                Variable.withString(beforeDate),
                if (afterDate != null) Variable.withString(afterDate),
              ],
              readsFrom: {_db.missions, _db.missionScheduleRevisions},
            )
            .get();
        if (rows.length > 10000) throw ArgumentError('请缩小日期范围，每批最多10000项');
        return _detailsForRows(rows.map((row) => _db.missions.map(row.data)).toList());
      });
  Future<List<MissionDetail>> findActive() => _findByExecution(ended: false);
  Future<List<MissionDetail>> findFinished() => _findByExecution(ended: true);
  /// 历史排序所需的公共 CTE：只聚合必要字段，不读取材料、记录或方案。
  /// 行顺序与 [MissionDetail.effectiveOccurrenceDate] 保持同一口径。
  static const _historyCtes = '''
WITH event_bounds AS (
  SELECT mission_id,
         MAX(sequence) AS last_sequence,
         MIN(CASE WHEN type = 'STOP' THEN sequence END) AS stop_sequence,
         MAX(CASE WHEN type = 'END' THEN 1 ELSE 0 END) AS has_end,
         MAX(CASE WHEN type = 'END' AND is_retrospective = 1 THEN 1 ELSE 0 END)
           AS has_retro_end
  FROM execution_events
  GROUP BY mission_id
),
effective_reports AS (
  SELECT mission_id, occurrence_date, actual_start,
         ROW_NUMBER() OVER (
           PARTITION BY mission_id ORDER BY reported_at ASC, id ASC
         ) AS rn
  FROM user_execution_reports r
  WHERE NOT EXISTS (
    SELECT 1 FROM user_execution_reports s WHERE s.supersedes_id = r.id
  )
),
latest_schedule AS (
  SELECT mission_id, scheduled_date FROM (
    SELECT mission_id, scheduled_date,
           ROW_NUMBER() OVER (
             PARTITION BY mission_id ORDER BY revision_number DESC
           ) AS rn
    FROM mission_schedule_revisions
  ) WHERE rn = 1
)
''';
  static const _occurrenceDateSql = '''COALESCE(
  er.occurrence_date,
  CASE WHEN eb.has_retro_end = 1 THEN ls.scheduled_date
       ELSE date(
         COALESCE(stop_event.occurred_at, last_event.occurred_at) / 1000,
         'unixepoch',
         'localtime'
       )
  END
)''';
  static const _historyJoins = '''
JOIN event_bounds eb ON eb.mission_id = m.id AND eb.has_end = 1
LEFT JOIN effective_reports er ON er.mission_id = m.id AND er.rn = 1
LEFT JOIN latest_schedule ls ON ls.mission_id = m.id
LEFT JOIN execution_events last_event
  ON last_event.mission_id = m.id AND last_event.sequence = eb.last_sequence
LEFT JOIN execution_events stop_event
  ON stop_event.mission_id = m.id AND stop_event.sequence = eb.stop_sequence
''';
  void _validatePage(int limit, int offset) {
    if (limit < 1 || limit > 100) throw ArgumentError('每页数量必须在 1 到 100 之间');
    if (offset < 0) throw ArgumentError('分页位置无效');
  }
  Future<MissionPageData> findFinishedPage({required int limit, required int offset}) async {
    _validatePage(limit, offset);
    return _db.transaction(() async {
      final total = (await _db
              .customSelect(
                "SELECT COUNT(*) n FROM missions m WHERE EXISTS ("
                "SELECT 1 FROM execution_events e WHERE e.mission_id = m.id AND e.type = 'END')",
                readsFrom: {_db.missions, _db.executionEvents},
              )
              .getSingle())
          .read<int>('n');
      final rows = await _db
          .customSelect(
            '$_historyCtes'
            ' SELECT m.* FROM missions m $_historyJoins'
            ' ORDER BY $_occurrenceDateSql DESC, last_event.occurred_at DESC, m.id ASC'
            ' LIMIT ? OFFSET ?',
            variables: [Variable.withInt(limit), Variable.withInt(offset)],
            readsFrom: {_db.missions, _db.executionEvents, _db.userExecutionReports, _db.missionScheduleRevisions},
          )
          .get();
      return MissionPageData(
        items: await _detailsForRows(rows.map((row) => _db.missions.map(row.data)).toList()),
        total: total,
        offset: offset,
      );
    });
  }
  Future<MissionPageData> findCancelledPage({required int limit, required int offset}) async {
    _validatePage(limit, offset);
    return _db.transaction(() async {
      final total = (await _db
              .customSelect(
                'SELECT COUNT(*) n FROM missions WHERE cancelled_at IS NOT NULL',
                readsFrom: {_db.missions},
              )
              .getSingle())
          .read<int>('n');
      final rows = await (_db.select(_db.missions)
            ..where((row) => row.cancelledAt.isNotNull())
            ..orderBy([(row) => OrderingTerm.desc(row.cancelledAt), (row) => OrderingTerm.asc(row.id)])
            ..limit(limit, offset: offset))
          .get();
      return MissionPageData(items: await _detailsForRows(rows), total: total, offset: offset);
    });
  }
  /// 累计统计只读取任务、最新排期、事件与用户报告；不分页装配完整详情。
  Future<List<MissionHistoryFacts>> findFinishedFacts() => _db.transaction(() async {
    final rows = await _db
        .customSelect(
          "SELECT m.* FROM missions m WHERE EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id = m.id AND e.type = 'END')",
          readsFrom: {_db.missions, _db.executionEvents},
        )
        .get();
    return _factsForRows(rows.map((row) => _db.missions.map(row.data)).toList());
  });
  /// 近七日活跃度单独读取；先用时间窗口筛选编号，再补少量事实。
  Future<List<MissionHistoryFacts>> findActivityWeekFacts({required DateTime now}) =>
      _db.transaction(() async {
        final location = tz.getLocation(defaultScheduleTimeZone);
        final localNow = tz.TZDateTime.from(now, location);
        final firstDay = tz.TZDateTime(location, localNow.year, localNow.month, localNow.day - 6);
        final nextDay = tz.TZDateTime(location, localNow.year, localNow.month, localNow.day + 1);
        String date(tz.TZDateTime value) => '${value.year.toString().padLeft(4, '0')}-'
            '${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
        final rows = await _db
            .customSelect(
              '$_historyCtes'
              ' SELECT m.* FROM missions m $_historyJoins'
              ' WHERE (er.actual_start IS NOT NULL AND er.actual_start >= ? AND er.actual_start < ?)'
              '    OR (eb.has_retro_end = 1 AND ls.scheduled_date IS NOT NULL'
              '        AND ls.scheduled_date BETWEEN ? AND ?)'
              '    OR (last_event.occurred_at >= ? AND last_event.occurred_at < ?)'
              '    OR (stop_event.occurred_at >= ? AND stop_event.occurred_at < ?)',
              variables: [
                Variable.withInt(firstDay.millisecondsSinceEpoch),
                Variable.withInt(nextDay.millisecondsSinceEpoch),
                Variable.withString(date(firstDay)),
                Variable.withString(date(localNow)),
                Variable.withInt(firstDay.millisecondsSinceEpoch),
                Variable.withInt(nextDay.millisecondsSinceEpoch),
                Variable.withInt(firstDay.millisecondsSinceEpoch),
                Variable.withInt(nextDay.millisecondsSinceEpoch),
              ],
              readsFrom: {
                _db.missions,
                _db.executionEvents,
                _db.userExecutionReports,
                _db.missionScheduleRevisions,
              },
            )
            .get();
        return _factsForRows(rows.map((row) => _db.missions.map(row.data)).toList());
      });
  /// 轻量事实装配：按 200 个编号分块，避免变量上限与全量详情。
  Future<List<MissionHistoryFacts>> _factsForRows(List<MissionRow> rows) async {
    final result = <MissionHistoryFacts>[];
    for (final page in _pages(rows)) {
      final ids = page.map((row) => row.id).toList();
      final scheduleByMission = {
        for (final row in await _latestSchedules(ids, 'facts_schedule_history')) row.missionId: row,
      };
      final events = await _eventsByMission(ids);
      final reports = await _reportsByMission(ids);
      for (final row in page) {
        final scheduleRow = scheduleByMission[row.id];
        if (scheduleRow == null) throw const FormatException('任务缺少排期');
        result.add(
          MissionHistoryFacts(
            mission: missionFromRow(row),
            schedule: scheduleFromRow(scheduleRow),
            events: events[row.id] ?? const [],
            userReports: reports[row.id] ?? const [],
          ),
        );
      }
    }
    return result;
  }
  /// 先用必要事实缩小候选，再以完整详情和唯一阶段推演确认待补状态。
  Future<List<MissionDetail>> findPendingEvidence() => _db.transaction(() async {
    final rows = await _db
        .customSelect(
          '''SELECT m.* FROM missions m
             JOIN execution_events e ON e.mission_id = m.id AND e.type = 'END'
             JOIN execution_events s ON s.mission_id = m.id AND s.sequence = 1
             JOIN mission_schedule_revisions r ON r.id = s.schedule_revision_id
             WHERE m.cancelled_at IS NULL
               AND m.evidence_waived_at IS NULL
               AND e.user_reported_result = 'COMPLETED'
               AND (m.verification_policy = 'REQUIRED_EVIDENCE'
                 OR (m.verification_policy = 'OPTIONAL_EVIDENCE'
                   AND e.submit_optional_evidence = 1))
               AND NOT EXISTS (SELECT 1 FROM failure_records f WHERE f.mission_id = m.id)
               AND NOT EXISTS (
                 SELECT 1 FROM evidence_records v
                 WHERE v.mission_id = m.id
                   AND v.supersedes_evidence_id IS NULL
                   AND (r.evidence_deadline_at IS NULL OR v.submitted_at < r.evidence_deadline_at)
               )
             ORDER BY e.occurred_at DESC, m.id ASC''',
          readsFrom: {
            _db.missions,
            _db.executionEvents,
            _db.missionScheduleRevisions,
            _db.failureRecords,
            _db.evidenceRecords,
          },
        )
        .get();
    final candidates = await _detailsForRows(rows.map((row) => _db.missions.map(row.data)).toList());
    return candidates.where((detail) => detail.phase == MissionPhase.evidencePending).toList();
  });
  Future<List<MissionDetail>> findCancelled() => _db.transaction(() async {
    final rows = await (_db.select(_db.missions)
          ..where((row) => row.cancelledAt.isNotNull())
          ..orderBy([(row) => OrderingTerm.desc(row.cancelledAt), (row) => OrderingTerm.asc(row.id)]))
        .get();
    return _detailsForRows(rows);
  });
  Future<List<MissionDetail>> findAllDetails() => _db.transaction(() async {
    final rows = await (_db.select(_db.missions)
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt), (row) => OrderingTerm.asc(row.id)]))
        .get();
    return _detailsForRows(rows);
  });
  Future<List<MissionDetail>> _findByExecution({required bool ended}) => _db.transaction(() async {
    final rows = await _db
        .customSelect(
          ended
              ? "SELECT DISTINCT mission_id FROM execution_events WHERE type = 'END'"
              : "SELECT DISTINCT mission_id FROM execution_events WHERE type = 'START' AND mission_id NOT IN (SELECT mission_id FROM execution_events WHERE type = 'END')",
          readsFrom: {_db.executionEvents},
        )
        .get();
    final missionRows = <MissionRow>[];
    final ids = rows.map((row) => row.read<String>('mission_id')).toList();
    for (var offset = 0; offset < ids.length; offset += 200) {
      final page = ids.sublist(offset, (offset + 200).clamp(0, ids.length));
      missionRows.addAll(await (_db.select(_db.missions)..where((row) => row.id.isIn(page))).get());
    }
    if (missionRows.length != ids.length) throw const FormatException('执行事件所属任务缺失');
    final details = await _detailsForRows(missionRows);
    details.sort((a, b) {
      if (!ended && a.phase != b.phase) {
        int priority(MissionPhase phase) => switch (phase) {
          MissionPhase.running => 0,
          MissionPhase.paused => 1,
          _ => 2,
        };
        return priority(a.phase).compareTo(priority(b.phase));
      }
      if (ended) {
        final dateOrder = (b.effectiveOccurrenceDate ?? '').compareTo(a.effectiveOccurrenceDate ?? '');
        if (dateOrder != 0) return dateOrder;
      }
      final timeOrder = b.events.last.occurredAt.compareTo(a.events.last.occurredAt);
      return timeOrder != 0 ? timeOrder : a.mission.id.compareTo(b.mission.id);
    });
    return details;
  });
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId) async {
    final row = await (_db.select(_db.operationReceipts)..where((table) => table.id.equals(operationId)))
        .getSingleOrNull();
    if (row == null) return null;
    return OperationReceiptInfo(
      id: row.id,
      kind: row.kind,
      fingerprint: row.fingerprint,
      entityId: row.entityId,
      resultJson: row.resultJson,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt, isUtc: true),
    );
  }
  Future<MissionDetail?> findDetail(String missionId) => _db.transaction(() async {
    final missions = _db.missions;
    final schedules = _db.missionScheduleRevisions;
    final plans = _db.executionPlans;
    final query = _db.select(missions).join([
      leftOuterJoin(schedules, schedules.missionId.equalsExp(missions.id)),
      leftOuterJoin(plans, plans.missionId.equalsExp(missions.id)),
    ]);
    query
      ..where(missions.id.equals(missionId))
      ..orderBy([OrderingTerm.desc(schedules.revisionNumber)])
      ..limit(1);
    final joinedRow = await query.getSingleOrNull();
    if (joinedRow == null) return null;
    final scheduleRow = joinedRow.readTableOrNull(schedules);
    final planRow = joinedRow.readTableOrNull(plans);
    if (scheduleRow == null || planRow == null) throw const FormatException('任务缺少排期或执行方案');
    final mission = missionFromRow(joinedRow.readTable(missions));
    final schedule = scheduleFromRow(scheduleRow);
    final executionPlan = executionPlanFromRow(planRow);
    final events = List<ExecutionEvent>.unmodifiable(
      (await (_db.select(_db.executionEvents)
                ..where((table) => table.missionId.equals(missionId))
                ..orderBy([(table) => OrderingTerm.asc(table.sequence)]))
              .get())
          .map(eventFromRow),
    );
    final failures = List<FailureRecord>.unmodifiable(
      (await (_db.select(_db.failureRecords)..where((table) => table.missionId.equals(missionId))).get())
          .map(failureFromRow),
    );
    final evidence = List<Evidence>.unmodifiable(
      (await (_db.select(_db.evidenceRecords)
                ..where((table) => table.missionId.equals(missionId))
                ..orderBy([(table) => OrderingTerm.asc(table.submittedAt), (table) => OrderingTerm.asc(table.id)]))
              .get())
          .map(evidenceFromRow),
    );
    validateEvidenceRequirement(
      policy: mission.verificationPolicy,
      criteria: executionPlan.verificationCriteria,
      schedule: schedule,
    );
    final reports = await (_db.select(_db.userExecutionReports)
          ..where((table) => table.missionId.equals(missionId))
          ..orderBy([(table) => OrderingTerm.asc(table.reportedAt), (table) => OrderingTerm.asc(table.id)]))
        .get();
    return MissionDetail(
      userReports: reports.map(userReportFromRow).toList(),
      mission: mission,
      schedule: schedule,
      executionPlan: executionPlan,
      events: events,
      failures: failures,
      evidence: evidence,
      ownershipInfo: await findOwnershipInfo(mission.ownership),
    );
  });
  Future<List<ScheduledMission>> findScheduledOn(String scheduledDate) => _db.transaction(() async {
    final missions = _db.missions;
    final schedules = _db.missionScheduleRevisions;
    final history = _db.alias(schedules, 'schedule_history');
    final latest = _db.selectOnly(history)
      ..addColumns([history.revisionNumber.max()])
      ..where(history.missionId.equalsExp(missions.id));
    final fixedBeforeFlexible = schedules.timePolicy.caseMatch<int>(
      when: {const Constant('FIXED'): const Constant(0)},
      orElse: const Constant(1),
    );
    final timeWithinGroup = schedules.timePolicy.caseMatch<int>(
      when: {const Constant('FIXED'): schedules.fixedStartAt},
      orElse: missions.createdAt,
    );
    final query = _db.select(missions).join([
      innerJoin(schedules, schedules.missionId.equalsExp(missions.id)),
    ]);
    query
      ..where(
        schedules.revisionNumber.equalsExp(subqueryExpression<int>(latest)) &
            schedules.scheduledDate.equals(scheduledDate),
      )
      ..orderBy([
        OrderingTerm.asc(fixedBeforeFlexible),
        OrderingTerm.asc(timeWithinGroup),
        OrderingTerm.asc(missions.id),
      ]);
    final rows = await query.get();
    final details = await _detailsForRows([for (final row in rows) row.readTable(missions)]);
    return [
      for (final detail in details)
        ScheduledMission(
          mission: detail.mission,
          schedule: detail.schedule,
          phase: detail.phase,
          events: detail.events,
        ),
    ];
  });
}