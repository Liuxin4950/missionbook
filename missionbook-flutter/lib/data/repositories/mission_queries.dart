part of 'drift_mission_repository.dart';

/// 同一连接与事务中的任务持久化职责。
mixin _MissionQueries on _MissionStore {
  Future<List<MissionScheduleRevisionRow>> _latestSchedules(
    List<String> ids,
  ) async {
    final schedules = database.missionScheduleRevisions;
    final history = database.alias(schedules, 'schedule_history');
    final latest = database.selectOnly(history)
      ..addColumns([history.revisionNumber.max()])
      ..where(history.missionId.equalsExp(schedules.missionId));
    return (database.select(schedules)..where(
          (row) =>
              row.missionId.isIn(ids) &
              row.revisionNumber.equalsExp(subqueryExpression<int>(latest)),
        ))
        .get();
  }

  Future<Map<String, List<ExecutionEvent>>> _eventsByMission(
    List<String> ids,
  ) async {
    final rows =
        await (database.select(database.executionEvents)
              ..where((row) => row.missionId.isIn(ids))
              ..orderBy([(row) => OrderingTerm.asc(row.sequence)]))
            .get();
    final result = <String, List<ExecutionEvent>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(eventFromRow(row));
    }
    return result;
  }

  Future<Map<String, List<FailureRecord>>> _failuresByMission(
    List<String> ids,
  ) async {
    final rows = await (database.select(
      database.failureRecords,
    )..where((row) => row.missionId.isIn(ids))).get();
    final result = <String, List<FailureRecord>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(failureFromRow(row));
    }
    return result;
  }

  Future<Map<String, List<Evidence>>> _evidenceByMission(
    List<String> ids,
  ) async {
    final rows =
        await (database.select(database.evidenceRecords)
              ..where((row) => row.missionId.isIn(ids))
              ..orderBy([
                (row) => OrderingTerm.asc(row.submittedAt),
                (row) => OrderingTerm.asc(row.id),
              ]))
            .get();
    final result = <String, List<Evidence>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(evidenceFromRow(row));
    }
    return result;
  }

  Future<Map<String, List<UserExecutionReport>>> _reportsByMission(
    List<String> ids,
  ) async {
    final rows =
        await (database.select(database.userExecutionReports)
              ..where((row) => row.missionId.isIn(ids))
              ..orderBy([
                (row) => OrderingTerm.asc(row.reportedAt),
                (row) => OrderingTerm.asc(row.id),
              ]))
            .get();
    final result = <String, List<UserExecutionReport>>{};
    for (final row in rows) {
      (result[row.missionId] ??= []).add(userReportFromRow(row));
    }
    return result;
  }

  Iterable<List<T>> _pages<T>(List<T> rows) sync* {
    for (var offset = 0; offset < rows.length; offset += 200) {
      yield rows.sublist(offset, (offset + 200).clamp(0, rows.length));
    }
  }

  /// 在一个一致快照内分块读取关联事实；归属按目标复用，避免逐任务查库。
  Future<List<MissionDetail>> _detailsForRows(List<MissionRow> rows) async {
    final result = <MissionDetail>[];
    final ownership = <String, MissionGoalChoices>{};
    final paths = <MissionOwnership, MissionOwnershipInfo>{};
    final goals = DriftGoalRepository(database);
    for (final page in _pages(rows)) {
      final ids = page.map((row) => row.id).toList();
      final scheduleByMission = {
        for (final row in await _latestSchedules(ids)) row.missionId: row,
      };
      final planByMission = {
        for (final row in await (database.select(
          database.executionPlans,
        )..where((row) => row.missionId.isIn(ids))).get())
          row.missionId: row,
      };
      final events = await _eventsByMission(ids);
      final failures = await _failuresByMission(ids);
      final evidence = await _evidenceByMission(ids);
      final userByMission = await _reportsByMission(ids);
      final missing = page.map((m) => m.goalId).whereType<String>().toSet()
        ..removeAll(ownership.keys);
      if (missing.isNotEmpty) {
        final found = await goals.missionChoices(ids: missing);
        if (found.length != missing.length) {
          throw const FormatException('任务所属目标缺失');
        }
        ownership.addAll(found);
      }
      for (final row in page) {
        final goalId = row.goalId;
        final scheduleRow = scheduleByMission[row.id];
        final planRow = planByMission[row.id];
        if (scheduleRow == null || planRow == null) {
          throw const FormatException('任务缺少排期或执行方案');
        }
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
            events: events[row.id] ?? const [],
            failures: failures[row.id] ?? const [],
            evidence: evidence[row.id] ?? const [],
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

  @override
  Future<PlannedMissionSnapshot> findPlannedSnapshot() =>
      database.transaction(() async {
        final checkedAt = _now().millisecondsSinceEpoch;
        final active = await findActive();
        final row = await database
            .customSelect(
              '''
SELECT r.fixed_start_at, r.planned_duration_minutes
$_unstartedFixed
 AND (r.fixed_start_at > ? OR r.fixed_start_at + r.planned_duration_minutes*60000 > ?)
ORDER BY r.fixed_start_at,m.id LIMIT 1
''',
              variables: [Variable<int>(checkedAt), Variable<int>(checkedAt)],
            )
            .getSingleOrNull();
        return PlannedMissionSnapshot(
          hasRunning: active.any(
            (detail) => detail.phase == MissionPhase.running,
          ),
          nextEndAt: _nextScheduledEnd(active),
          refreshAfterExpiredCandidate: true,
          candidates: row == null
              ? []
              : [
                  PlannedMissionPoint(
                    start: DateTime.fromMillisecondsSinceEpoch(
                      row.read<int>('fixed_start_at'),
                      isUtc: true,
                    ),
                    end: DateTime.fromMillisecondsSinceEpoch(
                      row.read<int>('fixed_start_at') +
                          row.read<int>('planned_duration_minutes') * 60000,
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

  @override
  Future<List<MissionDetail>> findReminderCandidates() =>
      database.transaction(() async {
        final checkedAt = _now().millisecondsSinceEpoch;
        final active = await findActive();
        final rows = await database
            .customSelect(
              '''
SELECT m.* $_unstartedFixed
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
          ...await _detailsForRows([
            for (final row in rows) database.missions.map(row.data),
          ]),
        ];
      });

  @override
  Future<Set<String>> findFullyCompletedGoalNodeIds(String goalId) async {
    final rows = await database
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

  @override
  Future<List<MissionGoalChoices>> findGoalChoices() async =>
      (await DriftGoalRepository(database).missionChoices()).values.toList();

  @override
  Future<MissionOwnershipInfo?> findOwnershipInfo(
    MissionOwnership ownership,
  ) async {
    ownership.validate();
    final id = ownership.goalId;
    if (id == null) return null;
    final choices = await DriftGoalRepository(
      database,
    ).missionChoices(ids: {id});
    final goal = choices[id];
    if (goal == null) throw StateError('关联的目标不存在，请重新选择归属');
    return goal.resolve(ownership);
  }

  @override
  Future<List<MissionDetail>> findForGoal(String goalId) =>
      database.transaction(() async {
        final rows =
            await (database.select(database.missions)
                  ..where((table) => table.goalId.equals(goalId))
                  ..orderBy([
                    (table) => OrderingTerm.desc(table.createdAt),
                    (table) => OrderingTerm.asc(table.id),
                  ]))
                .get();
        return _detailsForRows(rows);
      });

  @override
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids) =>
      database.transaction(() async {
        if (ids.length > 10000 || ids.toSet().length != ids.length) {
          throw ArgumentError('任务编号重复或超过查询上限');
        }
        return _detailsForRows(await _missionsByIds(ids));
      });

  Future<List<MissionRow>> _missionsByIds(List<String> ids) async {
    final rows = <MissionRow>[];
    for (final page in _pages(ids)) {
      rows.addAll(
        await (database.select(
          database.missions,
        )..where((row) => row.id.isIn(page))).get(),
      );
    }
    return rows;
  }

  @override
  Future<List<MissionDetail>> findHistoryScope(
    String goalId,
    String beforeDate, {
    String? afterDate,
  }) => database.transaction(() async {
    validateScheduledDate(beforeDate);
    if (afterDate != null) {
      validateScheduledDate(afterDate);
      if (afterDate.compareTo(beforeDate) >= 0) {
        throw ArgumentError('起始日期必须早于截止日期');
      }
    }
    const latestDate = '''COALESCE(
            (SELECT scheduled_date FROM mission_schedule_revisions r
             WHERE r.mission_id=m.id ORDER BY r.revision_number DESC LIMIT 1), ''
          )''';
    final rows = await database
        .customSelect(
          '''SELECT m.* FROM missions m WHERE m.goal_id=? AND $latestDate < ?${afterDate == null ? '' : ' AND $latestDate >= ?'} ORDER BY m.id LIMIT 10001''',
          variables: [
            Variable.withString(goalId),
            Variable.withString(beforeDate),
            if (afterDate != null) Variable.withString(afterDate),
          ],
          readsFrom: {database.missions, database.missionScheduleRevisions},
        )
        .get();
    if (rows.length > 10000) throw ArgumentError('请缩小日期范围，每批最多10000项');
    return _detailsForRows(
      rows.map((row) => database.missions.map(row.data)).toList(),
    );
  });

  @override
  Future<List<MissionDetail>> findActive() => _findByExecution(ended: false);
  @override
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

  @override
  Future<MissionPageData> findFinishedPage({
    required int limit,
    required int offset,
  }) async {
    _validatePage(limit, offset);
    return database.transaction(() async {
      final total =
          (await database
                  .customSelect(
                    "SELECT COUNT(*) n FROM missions m WHERE EXISTS ("
                    "SELECT 1 FROM execution_events e WHERE e.mission_id = m.id AND e.type = 'END')",
                    readsFrom: {database.missions, database.executionEvents},
                  )
                  .getSingle())
              .read<int>('n');
      final rows = await database
          .customSelect(
            '$_historyCtes'
            ' SELECT m.* FROM missions m $_historyJoins'
            ' ORDER BY $_occurrenceDateSql DESC, last_event.occurred_at DESC, m.id ASC'
            ' LIMIT ? OFFSET ?',
            variables: [Variable.withInt(limit), Variable.withInt(offset)],
            readsFrom: {
              database.missions,
              database.executionEvents,
              database.userExecutionReports,
              database.missionScheduleRevisions,
            },
          )
          .get();
      return MissionPageData(
        items: await _detailsForRows(
          rows.map((row) => database.missions.map(row.data)).toList(),
        ),
        total: total,
        offset: offset,
      );
    });
  }

  @override
  Future<MissionPageData> findCancelledPage({
    required int limit,
    required int offset,
  }) async {
    _validatePage(limit, offset);
    return database.transaction(() async {
      final total =
          (await database
                  .customSelect(
                    'SELECT COUNT(*) n FROM missions WHERE cancelled_at IS NOT NULL',
                    readsFrom: {database.missions},
                  )
                  .getSingle())
              .read<int>('n');
      final rows =
          await (database.select(database.missions)
                ..where((row) => row.cancelledAt.isNotNull())
                ..orderBy([
                  (row) => OrderingTerm.desc(row.cancelledAt),
                  (row) => OrderingTerm.asc(row.id),
                ])
                ..limit(limit, offset: offset))
              .get();
      return MissionPageData(
        items: await _detailsForRows(rows),
        total: total,
        offset: offset,
      );
    });
  }

  /// 累计统计只读取任务、最新排期、事件与用户报告；不分页装配完整详情。
  @override
  Future<List<MissionHistoryFacts>>
  findFinishedFacts() => database.transaction(() async {
    final rows = await database
        .customSelect(
          "SELECT m.* FROM missions m WHERE EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id = m.id AND e.type = 'END')",
          readsFrom: {database.missions, database.executionEvents},
        )
        .get();
    return _factsForRows(
      rows.map((row) => database.missions.map(row.data)).toList(),
    );
  });

  /// 近七日活跃度单独读取；先用时间窗口筛选编号，再补少量事实。
  @override
  Future<List<MissionHistoryFacts>> findActivityWeekFacts({
    required DateTime now,
  }) => database.transaction(() async {
    final location = tz.getLocation(defaultScheduleTimeZone);
    final localNow = tz.TZDateTime.from(now, location);
    final firstDay = tz.TZDateTime(
      location,
      localNow.year,
      localNow.month,
      localNow.day - 6,
    );
    final nextDay = tz.TZDateTime(
      location,
      localNow.year,
      localNow.month,
      localNow.day + 1,
    );
    String date(tz.TZDateTime value) =>
        '${value.year.toString().padLeft(4, '0')}-'
        '${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
    final rows = await database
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
            database.missions,
            database.executionEvents,
            database.userExecutionReports,
            database.missionScheduleRevisions,
          },
        )
        .get();
    return _factsForRows(
      rows.map((row) => database.missions.map(row.data)).toList(),
    );
  });

  /// 轻量事实装配：按 200 个编号分块，避免变量上限与全量详情。
  Future<List<MissionHistoryFacts>> _factsForRows(List<MissionRow> rows) async {
    final result = <MissionHistoryFacts>[];
    for (final page in _pages(rows)) {
      final ids = page.map((row) => row.id).toList();
      final scheduleByMission = {
        for (final row in await _latestSchedules(ids)) row.missionId: row,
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
  @override
  Future<List<MissionDetail>> findPendingEvidence() =>
      database.transaction(() async {
        final rows = await database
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
                database.missions,
                database.executionEvents,
                database.missionScheduleRevisions,
                database.failureRecords,
                database.evidenceRecords,
              },
            )
            .get();
        final candidates = await _detailsForRows(
          rows.map((row) => database.missions.map(row.data)).toList(),
        );
        return candidates
            .where((detail) => detail.phase == MissionPhase.evidencePending)
            .toList();
      });

  @override
  Future<List<MissionDetail>> findCancelled() => database.transaction(() async {
    final rows =
        await (database.select(database.missions)
              ..where((row) => row.cancelledAt.isNotNull())
              ..orderBy([
                (row) => OrderingTerm.desc(row.cancelledAt),
                (row) => OrderingTerm.asc(row.id),
              ]))
            .get();
    return _detailsForRows(rows);
  });

  @override
  Future<List<MissionDetail>> findAllDetails() =>
      database.transaction(() async {
        final rows =
            await (database.select(database.missions)..orderBy([
                  (row) => OrderingTerm.desc(row.createdAt),
                  (row) => OrderingTerm.asc(row.id),
                ]))
                .get();
        return _detailsForRows(rows);
      });
  Future<List<MissionDetail>> _findByExecution({
    required bool ended,
  }) => database.transaction(() async {
    final rows = await database
        .customSelect(
          ended
              ? "SELECT DISTINCT mission_id FROM execution_events WHERE type = 'END'"
              : "SELECT DISTINCT mission_id FROM execution_events WHERE type = 'START' AND mission_id NOT IN (SELECT mission_id FROM execution_events WHERE type = 'END')",
          readsFrom: {database.executionEvents},
        )
        .get();
    final ids = rows.map((row) => row.read<String>('mission_id')).toList();
    final details = await _detailsForRows(await _missionsByIds(ids));
    if (details.length != ids.length) {
      throw const FormatException('执行事件所属任务缺失');
    }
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
        final dateOrder = (b.effectiveOccurrenceDate ?? '').compareTo(
          a.effectiveOccurrenceDate ?? '',
        );
        if (dateOrder != 0) return dateOrder;
      }
      final timeOrder = b.events.last.occurredAt.compareTo(
        a.events.last.occurredAt,
      );
      return timeOrder != 0 ? timeOrder : a.mission.id.compareTo(b.mission.id);
    });
    return details;
  });

  @override
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId) async {
    final row = await (database.select(
      database.operationReceipts,
    )..where((table) => table.id.equals(operationId))).getSingleOrNull();
    if (row == null) return null;
    return OperationReceiptInfo(
      id: row.id,
      kind: row.kind,
      fingerprint: row.fingerprint,
      entityId: row.entityId,
      resultJson: row.resultJson,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.createdAt,
        isUtc: true,
      ),
    );
  }

  @override
  Future<MissionDetail?> findDetail(String missionId) =>
      database.transaction(() async {
        final missions = database.missions;
        final schedules = database.missionScheduleRevisions;
        final plans = database.executionPlans;
        final query = database.select(missions).join([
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
        if (scheduleRow == null || planRow == null) {
          throw const FormatException('任务缺少排期或执行方案');
        }
        final mission = missionFromRow(joinedRow.readTable(missions));
        final schedule = scheduleFromRow(scheduleRow);
        final executionPlan = executionPlanFromRow(planRow);
        // 单任务和批量读取共享事件、失败、材料、报告的排序及映射。
        final ids = [missionId];
        validateEvidenceRequirement(
          policy: mission.verificationPolicy,
          criteria: executionPlan.verificationCriteria,
          schedule: schedule,
        );
        return MissionDetail(
          userReports: (await _reportsByMission(ids))[missionId] ?? const [],
          mission: mission,
          schedule: schedule,
          executionPlan: executionPlan,
          events: (await _eventsByMission(ids))[missionId] ?? const [],
          failures: (await _failuresByMission(ids))[missionId] ?? const [],
          evidence: (await _evidenceByMission(ids))[missionId] ?? const [],
          ownershipInfo: await findOwnershipInfo(mission.ownership),
        );
      });

  @override
  Future<List<ScheduledMission>> findScheduledOn(String scheduledDate) =>
      database.transaction(() async {
        final missions = database.missions;
        final schedules = database.missionScheduleRevisions;
        final history = database.alias(schedules, 'schedule_history');
        final latest = database.selectOnly(history)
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
        final query = database.select(missions).join([
          innerJoin(schedules, schedules.missionId.equalsExp(missions.id)),
        ]);
        query
          ..where(
            schedules.revisionNumber.equalsExp(
                  subqueryExpression<int>(latest),
                ) &
                schedules.scheduledDate.equals(scheduledDate),
          )
          ..orderBy([
            OrderingTerm.asc(fixedBeforeFlexible),
            OrderingTerm.asc(timeWithinGroup),
            OrderingTerm.asc(missions.id),
          ]);
        final rows = await query.get();
        final details = await _detailsForRows([
          for (final row in rows) row.readTable(missions),
        ]);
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
