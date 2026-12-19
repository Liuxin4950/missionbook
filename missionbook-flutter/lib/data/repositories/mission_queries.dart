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

  /// 在一个一致快照内分块读取关联事实；归属按目标复用，避免逐任务查库。
  Future<List<MissionDetail>> _detailsForRows(
    List<MissionRow> rows, {
    Map<String, MissionScheduleRevisionRow>? schedules,
    Map<String, ExecutionPlanRow>? plans,
  }) async {
    final result = <MissionDetail>[];
    final ownership = <String, MissionGoalChoices>{};
    final paths = <MissionOwnership, MissionOwnershipInfo>{};
    final goals = DriftGoalRepository(database);
    for (final page in _pages(rows)) {
      final ids = page.map((row) => row.id).toList();
      final scheduleByMission =
          schedules ??
          {for (final row in await _latestSchedules(ids)) row.missionId: row};
      final planByMission =
          plans ??
          {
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
        final owner = mission.ownership..validate();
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
                    owner,
                    () => ownership[goalId]!.resolve(owner),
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
  Future<Map<String, ({int total, int completed})>> findGoalCoverage(
    List<String> goalIds,
  ) async {
    final result = <String, ({int total, int completed})>{};
    for (var start = 0; start < goalIds.length; start += 500) {
      final ids = goalIds.skip(start).take(500);
      // 每个有效节点只计一次。没有直接任务或任一任务缺少完成报告时不计入分子。
      final rows = await database
          .customSelect(
            '''
SELECT goal_id, COUNT(*) AS total, SUM(done) AS completed
FROM (
  SELECT n.goal_id, n.id,
    MIN(EXISTS (
      SELECT 1 FROM execution_events e
      WHERE e.mission_id=m.id AND e.type='END'
        AND e.user_reported_result='COMPLETED'
    )) AS done
  FROM goal_nodes n
  LEFT JOIN missions m ON m.goal_id=n.goal_id AND m.goal_node_id=n.id
  WHERE n.archived_at IS NULL AND n.goal_id IN (${ids.map((_) => '?').join(',')})
  GROUP BY n.goal_id, n.id
)
GROUP BY goal_id
''',
            variables: [for (final id in ids) Variable<String>(id)],
          )
          .get();
      for (final row in rows) {
        result[row.read<String>('goal_id')] = (
          total: row.read<int>('total'),
          completed: row.read<int>('completed'),
        );
      }
    }
    return result;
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
  SELECT mission_id, occurrence_date,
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
    int limit = 30,
    int offset = 0,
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
    int limit = 30,
    int offset = 0,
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

  @override
  Future<MissionStatistics> findActivitySummary(
    DateTime now,
  ) => database.transaction(() async {
    final summary = MissionActivitySummary(now);
    String? after;
    // 按主键续读，避免把全部历史、材料或记录正文留在内存。
    const limit = 200;
    while (true) {
      final rows = await database
          .customSelect(
            'SELECT m.id, m.title FROM missions m WHERE '
            '${after == null ? "" : "m.id > ? AND "}'
            "EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id = m.id AND e.type = 'END') "
            'ORDER BY m.id LIMIT $limit',
            variables: [if (after != null) Variable.withString(after)],
          )
          .get();
      if (rows.isEmpty) break;
      final ids = rows.map((row) => row.read<String>('id')).toList();
      final schedules = {
        for (final row in await _latestSchedules(ids)) row.missionId: row,
      };
      final events = await _eventsByMission(ids);
      final reports = await _reportsByMission(ids);
      for (final row in rows) {
        final id = row.read<String>('id');
        final schedule = schedules[id];
        if (schedule == null) throw const FormatException('任务缺少排期');
        summary.add(
          id,
          row.read<String>('title'),
          scheduleFromRow(schedule),
          events[id]!,
          reports[id] ?? const [],
        );
      }
      if (rows.length < limit) break;
      after = ids.last;
    }
    return summary.finish();
  });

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

  /// 逾期自选任务的共同 SQL：最新排期、未取消、自选、无 START/END，
  /// 再按每个排期时区的当地日历比较计划日期。阶段由加载后的详情复核。
  Future<({String where, List<Variable> variables})> _overdueFilter(
    DateTime now,
  ) async {
    final rows = await database
        .customSelect(
          'SELECT DISTINCT time_zone FROM mission_schedule_revisions ORDER BY time_zone',
          readsFrom: {database.missionScheduleRevisions},
        )
        .get();
    final zones = <String>[];
    for (final row in rows) {
      final zone = row.readNullable<String>('time_zone');
      if (zone != null && zone.isNotEmpty) zones.add(zone);
    }
    String cutoffFor(String zone) {
      try {
        return calendarDate(
          tz.TZDateTime.from(now.toUtc(), tz.getLocation(zone)),
        );
      } on tz.LocationNotFoundException {
        return calendarDate(
          tz.TZDateTime.from(
            now.toUtc(),
            tz.getLocation(defaultScheduleTimeZone),
          ),
        );
      }
    }

    final defaultCutoff = cutoffFor(defaultScheduleTimeZone);
    final cases = zones
        .where((zone) => zone != defaultScheduleTimeZone)
        .toList();
    final caseSql = cases.isEmpty
        ? '?'
        : 'CASE r.time_zone ${cases.map((_) => 'WHEN ? THEN ?').join(' ')} ELSE ? END';
    final variables = <Variable>[
      for (final zone in cases) ...[
        Variable.withString(zone),
        Variable.withString(cutoffFor(zone)),
      ],
      Variable.withString(defaultCutoff),
    ];
    final where = '''
m.cancelled_at IS NULL
AND r.revision_number = (
  SELECT MAX(history.revision_number) FROM mission_schedule_revisions history
  WHERE history.mission_id = m.id
)
AND r.time_policy = 'FLEXIBLE'
AND NOT EXISTS (
  SELECT 1 FROM execution_events e
  WHERE e.mission_id = m.id AND e.type IN ('START','END')
)
AND r.scheduled_date < $caseSql''';
    return (where: where, variables: variables);
  }

  static const _overdueFrom =
      'FROM missions m JOIN mission_schedule_revisions r ON r.mission_id = m.id';

  @override
  Future<OverdueMissionSummary> findOverdueSummary({required DateTime now}) =>
      database.transaction(() async {
        final filter = await _overdueFilter(now);
        final countRow = await database
            .customSelect(
              'SELECT COUNT(*) AS n $_overdueFrom WHERE ${filter.where}',
              variables: filter.variables,
              readsFrom: {
                database.missions,
                database.missionScheduleRevisions,
                database.executionEvents,
              },
            )
            .getSingle();
        final dateRows = await database
            .customSelect(
              'SELECT DISTINCT r.scheduled_date AS scheduled_date '
              '$_overdueFrom WHERE ${filter.where} '
              'ORDER BY r.scheduled_date ASC LIMIT 4',
              variables: filter.variables,
              readsFrom: {
                database.missions,
                database.missionScheduleRevisions,
                database.executionEvents,
              },
            )
            .get();
        final groupedDates = [
          for (final row in dateRows) row.read<String>('scheduled_date'),
        ];
        final total = countRow.read<int>('n');
        return OverdueMissionSummary(
          total: total,
          dates: List.unmodifiable(groupedDates.take(3)),
          hasMoreDates: groupedDates.length > 3,
        );
      });

  @override
  Future<OverdueMissionPage> findOverdueFlexible({
    required DateTime now,
    int limit = 30,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 100) throw ArgumentError('每页数量必须在 1 到 100 之间');
    if (offset < 0) throw ArgumentError('分页位置无效');
    return database.transaction(() async {
      final filter = await _overdueFilter(now);
      final countRow = await database
          .customSelect(
            'SELECT COUNT(*) AS n $_overdueFrom WHERE ${filter.where}',
            variables: filter.variables,
            readsFrom: {
              database.missions,
              database.missionScheduleRevisions,
              database.executionEvents,
            },
          )
          .getSingle();
      final total = countRow.read<int>('n');
      if (total == 0 || offset >= total) {
        return OverdueMissionPage(
          items: const [],
          total: total,
          offset: offset,
        );
      }
      final result = <MissionDetail>[];
      var cursor = offset;
      while (result.length < limit && cursor < total) {
        final rows = await database
            .customSelect(
              'SELECT m.* $_overdueFrom WHERE ${filter.where} '
              'ORDER BY r.scheduled_date ASC, m.id ASC LIMIT ? OFFSET ?',
              variables: [
                ...filter.variables,
                Variable.withInt(limit - result.length),
                Variable.withInt(cursor),
              ],
              readsFrom: {
                database.missions,
                database.missionScheduleRevisions,
                database.executionEvents,
              },
            )
            .get();
        if (rows.isEmpty) break;
        cursor += rows.length;
        final details = await _detailsForRows([
          for (final row in rows) database.missions.map(row.data),
        ]);
        for (final detail in details) {
          final attention = missionAttention(
            detail.phase,
            detail.schedule,
            now,
          );
          if (detail.phase != MissionPhase.notStarted ||
              detail.mission.cancelledAt != null ||
              detail.events.any(
                (event) =>
                    event.type == ExecutionEventType.start ||
                    event.type == ExecutionEventType.end,
              ) ||
              attention != MissionAttention.overdue) {
            continue;
          }
          result.add(detail);
          if (result.length == limit) break;
        }
        if (rows.length < limit - result.length && result.length < limit) break;
      }
      return OverdueMissionPage(
        items: List.unmodifiable(result),
        total: total,
        offset: offset,
      );
    });
  }

  @override
  Future<List<MissionDetail>> findActive() => database.transaction(() async {
    final rows = await database
        .customSelect(
          "SELECT DISTINCT mission_id FROM execution_events WHERE type = 'START' AND mission_id NOT IN (SELECT mission_id FROM execution_events WHERE type = 'END')",
          readsFrom: {database.executionEvents},
        )
        .get();
    final ids = rows.map((row) => row.read<String>('mission_id')).toList();
    final details = await _detailsForRows(await _missionsByIds(ids));
    if (details.length != ids.length) {
      throw const FormatException('执行事件所属任务缺失');
    }
    details.sort((a, b) {
      if (a.phase != b.phase) {
        int priority(MissionPhase phase) => switch (phase) {
          MissionPhase.running => 0,
          MissionPhase.paused => 1,
          _ => 2,
        };
        return priority(a.phase).compareTo(priority(b.phase));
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
  Future<String?> findPlanCallId(
    String sessionId,
    OperationReceiptInfo plan,
  ) async {
    final row = await database
        .customSelect(
          """
      SELECT id FROM operation_receipts
      WHERE kind = ? AND entity_id = ? AND fingerprint = ?
        AND instr(id, ?) = 1
      ORDER BY created_at DESC, id
      LIMIT 1
      """,
          variables: [
            const Variable<String>('planCall'),
            Variable(plan.id),
            Variable(plan.fingerprint),
            Variable('$sessionId:'),
          ],
          readsFrom: {database.operationReceipts},
        )
        .getSingleOrNull();
    return row?.read<String>('id');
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
        final details = await _detailsForRows(
          [joinedRow.readTable(missions)],
          schedules: {missionId: scheduleRow},
          plans: {missionId: planRow},
        );
        return details.single;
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
        final details = await _detailsForRows(
          [for (final row in rows) row.readTable(missions)],
          schedules: {
            for (final row in rows)
              row.readTable(missions).id: row.readTable(schedules),
          },
        );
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
