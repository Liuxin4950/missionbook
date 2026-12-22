part of 'drift_mission_repository.dart';

/// 同一连接与事务中的任务持久化职责。
mixin _MissionScheduling on _MissionStore, _MissionCommands, _MissionExecution {
  @override
  Future<List<ScheduleConflict>> checkPlan(ScheduleProposal plan) =>
      database.transaction(() => _planConflicts(plan));
  Future<List<ScheduleConflict>> _planConflicts(ScheduleProposal plan) async {
    final occupied = <ExistingScheduleSlot>[];
    final replacedIds = plan.items.map((item) => item.missionId).toList();
    final placeholders = List.filled(replacedIds.length, '?').join(',');
    final fixed = plan.items
        .where((item) => !item.isSkip && item.schedule.fixedStartAt != null)
        .toList();
    if (fixed.isEmpty) return scheduleProposalConflicts(plan, occupied);
    // 占用窗口与 fixedTimeSlotEnd 同口径：已保存的 EXTEND 会顺延结束时刻，
    // 只按计划时长比较会把正在延长的固定任务时段当成空闲。
    const extension =
        "COALESCE((SELECT SUM(e.granted_duration_minutes) FROM execution_events e "
        "WHERE e.mission_id = m.id AND e.type = 'EXTEND'), 0)";
    // 一次读取与任一提案时段相交的当前安排；不能静默隐藏第四项及后续冲突。
    final windows = List.filled(
      fixed.length,
      '(s.fixed_start_at < ? AND s.fixed_start_at + '
      '(s.planned_duration_minutes + $extension) * 60000 > ?)',
    ).join(' OR ');
    final rows = await database
        .customSelect(
          '''
        SELECT m.id, substr(m.title, 1, 120) AS title, s.fixed_start_at AS conflict_start,
          s.planned_duration_minutes + $extension AS conflict_minutes
        FROM missions m JOIN mission_schedule_revisions s ON s.mission_id = m.id
        WHERE m.cancelled_at IS NULL AND s.fixed_start_at IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM mission_schedule_revisions newer
            WHERE newer.mission_id = m.id AND newer.revision_number > s.revision_number)
          AND NOT EXISTS (SELECT 1 FROM execution_events e
            WHERE e.mission_id = m.id AND e.type = 'END')
          AND m.id NOT IN ($placeholders)
          AND ($windows)
        ORDER BY s.fixed_start_at, m.id
      ''',
          variables: [
            for (final id in replacedIds) Variable<String>(id),
            for (final item in fixed) ...[
              Variable<int>(
                item.schedule.fixedStartAt!
                    .add(
                      Duration(minutes: item.schedule.plannedDurationMinutes),
                    )
                    .millisecondsSinceEpoch,
              ),
              Variable<int>(item.schedule.fixedStartAt!.millisecondsSinceEpoch),
            ],
          ],
        )
        .get();
    for (final row in rows) {
      occupied.add(
        ExistingScheduleSlot(
          missionId: row.read<String>('id'),
          title: row.read<String>('title'),
          start: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('conflict_start'),
            isUtc: true,
          ),
          minutes: row.read<int>('conflict_minutes'),
        ),
      );
    }
    return scheduleProposalConflicts(plan, occupied);
  }

  /// 按复盘范围读取结束事实和最新评价版本，无需任务详情、材料或评价正文。
  @override
  Future<PlanningBasis> readPlanningBasis(
    String goalId,
    String? nodeId,
    List<String> reviewIds,
    Map<String, int> versions,
  ) async {
    final ids = reviewIds.isEmpty
        ? ''
        : "AND m.id IN (${List.filled(reviewIds.length, '?').join(',')})";
    final rows = await _support.rows(
      """
      SELECT m.id, j.status, j.source_version AS expected,
        (SELECT MAX(v.source_version) FROM analysis_versions v
         WHERE v.scope='mission' AND v.target_id=m.id) AS version
      FROM missions m
      LEFT JOIN analysis_jobs j ON j.scope='mission' AND j.target_id=m.id
      WHERE m.goal_id=? ${nodeId == null ? '' : 'AND m.goal_node_id=?'} $ids
        AND EXISTS (SELECT 1 FROM execution_events e WHERE e.mission_id=m.id AND e.type='END')
      ${reviewIds.isEmpty ? 'LIMIT 1' : ''}
    """,
      [goalId, ?nodeId, ...reviewIds],
    );
    if (reviewIds.isEmpty && rows.isNotEmpty) {
      throw const PlanningBasisConflict(
        '目标下已有结束任务，请先通过 getPlanningReview 读取评价并填写 reviewMissionIds',
      );
    }
    final byId = {for (final row in rows) row['id']: row};
    final used = <String, int>{};
    final missing = <String>[];
    final stale = <String>[];
    for (final id in reviewIds) {
      final row = byId[id];
      if (row == null) {
        throw PlanningBasisConflict(
          '任务 $id 不存在、尚未结束或不属于当前规划范围，请重新调用 getPlanningReview',
        );
      }
      final version = row['version'];
      if ((row['status'] != 'ready' && row['status'] != 'manual_ready') ||
          version is! int) {
        missing.add(id);
      } else if (version != row['expected'] || version != versions[id]) {
        stale.add(id);
      } else {
        used[id] = version;
      }
    }
    return PlanningBasis(goalId, nodeId, reviewIds, used, missing, stale);
  }

  @override
  Future<OperationReceiptInfo> applyPlan(ScheduleProposal plan) =>
      database.transaction(() async {
        await _acquireGlobalWrite();
        final fingerprint = _planFingerprint(plan);
        // 目标计划按内容去重，助手重启后只知道会话调用编号。索引随事务一起提交或回滚。
        if (plan.callId case final callId?) {
          final link = await findOperationReceipt(callId);
          if (link == null) {
            await _insertPlanReceipt(
              callId,
              'planCall',
              plan.id,
              fingerprint,
              '{}',
            );
          } else if (link.kind != 'planCall' ||
              link.entityId != plan.id ||
              link.fingerprint != fingerprint) {
            throw const MissionEditConflict('本次调用已经提交过其他计划');
          }
        }
        final previous = await findOperationReceipt(plan.id);
        if (previous != null) {
          if (previous.kind != 'planMissions' ||
              previous.fingerprint != fingerprint) {
            throw StateError('这份计划已经保存为其他内容，请核对结果后重新提出');
          }
          return previous;
        }
        // 先返回已经提交的回执。新写入必须在持锁后复查，避免预览后评价变化。
        if (plan.basis case final basis?) {
          final current = await readPlanningBasis(
            basis.goalId,
            basis.nodeId,
            basis.reviewIds,
            basis.versions,
          );
          for (final id in basis.versions.keys) {
            if (!current.versions.containsKey(id)) {
              throw PlanningBasisConflict(
                '任务 $id 的评价已变化，计划未保存，请重新调用 getPlanningReview',
              );
            }
          }
        }
        final conflicts = await _planConflicts(plan);
        if (conflicts.isNotEmpty) {
          final result = jsonEncode({
            'status': 'blocked',
            'operationId': plan.id,
            'planId': plan.id,
            'counts': {
              'requested': plan.items.length,
              'changed': 0,
              'rejected': plan.items.length,
            },
            'issues': [
              for (final conflict in conflicts)
                {
                  'code': conflict.otherItemId == null
                      ? 'existing_overlap'
                      : 'plan_overlap',
                  'itemId': conflict.itemId,
                  'otherMissionId': conflict.otherMissionId,
                  'otherItemId': ?conflict.otherItemId,
                  'message': conflict.message,
                },
              for (final item in plan.items)
                if (!conflicts.any((conflict) => conflict.itemId == item.id))
                  {
                    'code': 'batch_blocked',
                    'itemId': item.id,
                    'message': '同批次存在时间冲突，整份计划未保存',
                  },
            ],
          });
          return _insertPlanReceipt(
            plan.id,
            'planMissions',
            plan.id,
            fingerprint,
            result,
          );
        }
        // 跳过也属于提案的一部分，不能取消预览后被用户改过的任务。
        final skips = [
          for (final item in plan.items)
            if (item.isSkip) item.missionId,
        ];
        if (skips.isNotEmpty) {
          final current = {
            for (final d in await findDetailsByIds(skips)) d.mission.id: d,
          };
          for (final item in plan.items.where((item) => item.isSkip)) {
            final saved = current[item.missionId];
            if (saved == null ||
                saved.mission.cancelledAt != null ||
                saved.events.isNotEmpty ||
                saved.editBase != item.original!.editBase ||
                saved.editable != item.original!.editable) {
              throw const MissionEditConflict('跳过的任务已变化，请重新核对计划');
            }
          }
          await _cancelPending(skips);
        }
        for (final item in plan.items) {
          if (item.isSkip) continue;
          final creation = item.creation;
          if (creation != null) {
            // 复用创建和编辑的业务校验；嵌套事务处于本次外层事务中。
            await create(creation);
          } else {
            await _applyEdit(item.original!, item.plannedValues, item.schedule);
          }
        }
        final result = jsonEncode({
          'ok': true,
          'operation': 'planMissions',
          'planId': plan.id,
          'savedCount': plan.items.length,
          'items': [
            for (final item in plan.items)
              {
                'itemId': item.id,
                'kind': item.kind.name.toUpperCase(),
                'missionId': item.missionId,
                'title': item.title,
                'scheduledDate': item.schedule.scheduledDate,
                'plannedMinutes': item.schedule.plannedDurationMinutes,
                'fixedStartAt': item.schedule.fixedStartAt
                    ?.toUtc()
                    .toIso8601String(),
                if (item.skipReason != null) 'reason': item.skipReason,
              },
          ],
          'references': [
            for (final item in plan.items)
              {'type': 'mission', 'id': item.missionId, 'title': item.title},
          ],
        });
        return _insertPlanReceipt(
          plan.id,
          'planMissions',
          plan.id,
          fingerprint,
          result,
        );
      });

  Future<OperationReceiptInfo> _insertPlanReceipt(
    String id,
    String kind,
    String entityId,
    String fingerprint,
    String result,
  ) async {
    final now = _now();
    await database
        .into(database.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: id,
            kind: kind,
            fingerprint: fingerprint,
            entityId: entityId,
            resultJson: result,
            createdAt: now.millisecondsSinceEpoch,
          ),
        );
    return OperationReceiptInfo(
      id: id,
      kind: kind,
      fingerprint: fingerprint,
      entityId: entityId,
      resultJson: result,
      createdAt: now,
    );
  }

  @override
  Future<List<String>> reconcileScheduledMissions() async {
    // 到期事实先独立提交；后面的自动开始失败不能撤销已完成的停止。
    final stopped = await reconcileScheduledEnds();
    final started = await database.transaction(() async {
      await _acquireGlobalWrite();
      final changed = <String>[];
      if ((await findActive()).any(
        (detail) => detail.phase == MissionPhase.running,
      )) {
        return changed;
      }
      final skipped = <String>{};
      for (var attempt = 0; attempt < 64; attempt++) {
        final checkedAt = _now().millisecondsSinceEpoch;
        final row = await database
            .customSelect(
              '''
SELECT m.id $_unstartedFixed
 AND r.fixed_start_at <= ? AND r.fixed_start_at+r.planned_duration_minutes*60000 > ?
 ${skipped.isEmpty ? '' : 'AND m.id NOT IN (${List.filled(skipped.length, '?').join(',')})'}
ORDER BY r.fixed_start_at,m.id LIMIT 1
''',
              variables: [
                Variable<int>(checkedAt),
                Variable<int>(checkedAt),
                for (final id in skipped) Variable<String>(id),
              ],
            )
            .getSingleOrNull();
        if (row == null) return changed;
        final detail = await findDetail(row.read<String>('id'));
        if (detail == null) throw const FormatException('到点任务缺失');
        if (detail.phase != MissionPhase.notStarted) {
          skipped.add(detail.mission.id);
          continue;
        }
        final startedAt = _now();
        final end = detail.schedule.fixedStartAt!.add(
          Duration(minutes: detail.schedule.plannedDurationMinutes),
        );
        if (startedAt.isBefore(detail.schedule.fixedStartAt!) ||
            !startedAt.isBefore(end)) {
          skipped.add(detail.mission.id);
          continue;
        }
        try {
          await _execute(
            ExecutionCommand(
              id: _scheduledEventId(
                detail.mission.id,
                detail.schedule.id,
                'START',
              ),
              missionId: detail.mission.id,
              expectedSequence: 0,
              type: ExecutionEventType.start,
              scheduleRevisionId: detail.schedule.id,
            ),
            occurredAt: detail.schedule.fixedStartAt,
          );
        } on ExecutionConflict {
          // 异步重读期间可能刚好跨过结束时刻；跳过该候选，保留前面已到期的 STOP。
          if (!_now().isBefore(end)) continue;
          rethrow;
        }
        return [...changed, detail.mission.id];
      }
      return changed;
    });
    return [...stopped, ...started];
  }

  /// 调度唤醒和普通动作共用：先停止过期执行，再接受新的用户操作。
  /// 调度延迟不延长计时；只追加 STOP，不虚构用户完成报告。
  Future<List<String>> _stopDueScheduledMissions() async {
    final changed = <String>[];
    for (final detail in await findActive()) {
      final end = scheduledExecutionEnd(detail.schedule, detail.events);
      if (end == null || end.isAfter(_now())) continue;
      // 旧版本可能在整个时段之后才写 START；保留日志顺序，计时仍由计划边界封顶。
      final stopAt = end.isBefore(detail.events.last.occurredAt)
          ? detail.events.last.occurredAt
          : end;
      await _execute(
        ExecutionCommand(
          id: _scheduledEventId(detail.mission.id, detail.schedule.id, 'STOP'),
          missionId: detail.mission.id,
          expectedSequence: detail.lastSequence,
          type: ExecutionEventType.stop,
        ),
        occurredAt: stopAt,
      );
      changed.add(detail.mission.id);
    }
    return changed;
  }

  @override
  Future<List<String>> reconcileScheduledEnds() =>
      database.transaction(() async {
        await _acquireGlobalWrite();
        return _stopDueScheduledMissions();
      });
}
