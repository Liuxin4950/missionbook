part of 'drift_mission_repository.dart';

typedef _MissionSnapshot = Map<String, List<Map<String, Object?>>>;

/// 写锁内核对范围及全部事实，整批提交；已撤销执行留在独立历史回执中。
mixin _MissionMaintenance on _MissionStore {
  static const _facts = [
    'execution_events',
    'failure_records',
    'user_execution_reports',
    'evidence_records',
  ];

  // 按原有指纹顺序创建快照。每批每表只读一次，各任务内部仍按行 id 排序。
  Future<Map<String, _MissionSnapshot>> _snapshots(
    List<MissionDetail> items,
  ) async {
    final tables = {
      'mission': 'missions',
      'plans': 'execution_plans',
      'schedules': 'mission_schedule_revisions',
      for (final table in _facts) table: table,
    };
    final result = <String, _MissionSnapshot>{
      for (final item in items)
        item.mission.id: {for (final name in tables.keys) name: []},
    };
    for (final ids in _pages(result.keys.toList())) {
      final variables = ids.map(Variable.withString).toList();
      final slots = List.filled(ids.length, '?').join(',');
      for (final table in tables.entries) {
        final column = table.key == 'mission' ? 'id' : 'mission_id';
        final rows = await database
            .customSelect(
              'SELECT * FROM ${table.value} WHERE $column IN ($slots) ORDER BY id',
              variables: variables,
            )
            .get();
        for (final row in rows) {
          result[row.read<String>(column)]![table.key]!.add(row.data);
        }
      }
    }
    return result;
  }

  @override
  Future<MissionMaintenanceProposal> prepareMaintenance({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  }) => database.transaction(() async {
    final preview = await _preview(
      action: action,
      ids: ids,
      goalId: goalId,
      beforeDate: beforeDate,
      phase: phase,
    );
    return preview.proposal;
  });

  Future<
    ({
      MissionMaintenanceProposal proposal,
      Map<String, _MissionSnapshot> snapshots,
    })
  >
  _preview({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  }) async {
    if (ids != null &&
        (ids.isEmpty ||
            ids.length > 10000 ||
            ids.toSet().length != ids.length)) {
      throw ArgumentError('任务编号需为 1–10000 个且不能重复');
    }
    if (beforeDate != null) validateScheduledDate(beforeDate);
    if (phase != null && !MissionPhase.values.any((p) => p.name == phase)) {
      throw ArgumentError('无效任务阶段');
    }
    final all = ids == null
        ? await findAllDetails()
        : await findDetailsByIds(ids);
    if (ids != null && all.length != ids.length) {
      final found = {for (final d in all) d.mission.id};
      final missing = ids.where((id) => !found.contains(id)).toList();
      throw MissionEditConflict(
        '有任务不存在或已删除：${missing.take(20).join('、')}${missing.length > 20 ? ' 等' : ''}，请刷新',
      );
    }
    final items =
        all
            .where(
              (d) =>
                  (goalId == null || d.mission.goalId == goalId) &&
                  (beforeDate == null ||
                      d.schedule.scheduledDate.compareTo(beforeDate) < 0) &&
                  (phase == null || d.phase.name == phase),
            )
            .toList()
          ..sort((a, b) => a.mission.id.compareTo(b.mission.id));
    if (items.length > 10000) throw ArgumentError('单次操作最多 10000 项，请缩小范围');
    if (action == MissionMaintenanceAction.reset) {
      final unfinished = items
          .where((d) => !d.events.any((e) => e.type == ExecutionEventType.end))
          .toList();
      if (unfinished.isNotEmpty) {
        throw ArgumentError(
          '只有已结束任务可以撤销执行；以下任务尚未结束：${unfinished.take(20).map((d) => '${d.mission.id}（${d.mission.title}）').join('、')}${unfinished.length > 20 ? ' 等' : ''}',
        );
      }
    }
    final snapshots = await _snapshots(items);
    final fingerprint = sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'action': action.name,
              'ids': ids,
              'goalId': goalId,
              'beforeDate': beforeDate,
              'phase': phase,
              'state': snapshots.values.toList(),
            }),
          ),
        )
        .toString();
    final proposal = MissionMaintenanceProposal(
      action: action,
      items: items,
      fingerprint: fingerprint,
      ids: ids,
      goalId: goalId,
      beforeDate: beforeDate,
      phase: phase,
    );
    return (proposal: proposal, snapshots: snapshots);
  }

  @override
  Future<List<Map<String, Object?>>> executionArchives(String id) async {
    final records =
        await (database.select(database.operationReceipts)
              ..where(
                (t) =>
                    t.kind.equals('missionExecutionArchive') &
                    t.entityId.equals(id),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .get();
    return [
      for (final r in records)
        Map<String, Object?>.from(jsonDecode(r.resultJson) as Map),
    ];
  }

  @override
  Future<Map<String, Object?>> applyMaintenance(
    MissionMaintenanceProposal proposal,
    String operationId,
  ) => database.transaction(() async {
    if (operationId.trim().isEmpty) throw ArgumentError('缺少操作编号');
    await _acquireGlobalWrite();
    final kind = 'missions_${proposal.action.name}';
    final receipt = await findOperationReceipt(operationId);
    if (receipt != null) {
      if (receipt.kind != kind || receipt.fingerprint != proposal.fingerprint) {
        throw const MissionEditConflict('操作编号已用于其他请求');
      }
      return Map<String, Object?>.from(jsonDecode(receipt.resultJson) as Map);
    }
    final current = await _preview(
      action: proposal.action,
      ids: proposal.ids,
      goalId: proposal.goalId,
      beforeDate: proposal.beforeDate,
      phase: proposal.phase,
    );
    if (current.proposal.fingerprint != proposal.fingerprint) {
      throw const MissionEditConflict('任务范围或内容已变化，本批次未执行，请重新预览');
    }
    final changed = <String>[];
    final skipped = <String>[];
    final now = _now().millisecondsSinceEpoch;
    for (final d in current.proposal.items) {
      final id = d.mission.id;
      if (proposal.action == MissionMaintenanceAction.cancel) {
        if (d.phase != MissionPhase.notStarted) {
          skipped.add(id);
          continue;
        }
        await cancel(id);
      } else {
        if (proposal.action == MissionMaintenanceAction.reset) {
          final original = current.snapshots[id]!;
          final revoked = {
            for (final evidence in d.evidence)
              'revoked-evidence:${evidence.submissionId}': 'revokedEvidence',
            for (final event in d.events)
              'revoked:${event.id}': 'revokedExecution',
          };
          await database.batch((batch) {
            batch.insertAll(database.operationReceipts, [
              for (final entry in revoked.entries)
                OperationReceiptsCompanion.insert(
                  id: entry.key,
                  kind: entry.value,
                  fingerprint: proposal.fingerprint,
                  entityId: id,
                  resultJson: '{}',
                  createdAt: now,
                ),
              OperationReceiptsCompanion.insert(
                id: '$operationId:archive:$id',
                kind: 'missionExecutionArchive',
                fingerprint: proposal.fingerprint,
                entityId: id,
                resultJson: jsonEncode({'archivedAt': now, ...original}),
                createdAt: now,
              ),
            ]);
          });
        }
        // 同批删除自引用链；其他任务的再次尝试保留，只解除来源外键。
        for (final table in _facts) {
          await database.customStatement(
            'DELETE FROM $table WHERE mission_id=?',
            [id],
          );
        }
        if (proposal.action == MissionMaintenanceAction.delete) {
          // 复用任务更新触发器使目标/祖先摘要失效；随后清理被删除任务自身的队列。
          await database.customStatement(
            'UPDATE missions SET updated_at=updated_at WHERE id=?',
            [id],
          );
          await database.customStatement(
            'UPDATE missions SET source_mission_id=NULL, relation_type=NULL WHERE source_mission_id=?',
            [id],
          );
          await database.customStatement(
            'DELETE FROM execution_plans WHERE mission_id=?',
            [id],
          );
          await database.customStatement(
            'DELETE FROM mission_schedule_revisions WHERE mission_id=?',
            [id],
          );
          await database.customStatement(
            'DELETE FROM operation_receipts WHERE entity_id=?',
            [id],
          );
          await database.customStatement(
            'UPDATE assistant_sessions SET mission_id=NULL WHERE mission_id=?',
            [id],
          );
          await database.customStatement('DELETE FROM missions WHERE id=?', [
            id,
          ]);
        } else {
          // 追加自选排期，原固定窗口保留在历史里，避免撤销后被定时器立即开始。
          await database.customStatement(
            '''INSERT INTO mission_schedule_revisions
            (id,mission_id,revision_number,scheduled_date,time_zone,time_policy,fixed_start_at,planned_duration_minutes,evidence_deadline_at,change_reason,changed_at)
            VALUES (?,?,?,?,?,'FLEXIBLE',NULL,?,?,?,?)''',
            [
              '$operationId:schedule:$id',
              id,
              d.schedule.revisionNumber + 1,
              d.schedule.scheduledDate,
              d.schedule.timeZone,
              d.schedule.plannedDurationMinutes,
              d.schedule.evidenceDeadlineAt?.millisecondsSinceEpoch,
              '撤销误标执行，待重新安排',
              now,
            ],
          );
          await database.customStatement(
            'UPDATE missions SET cancelled_at=NULL, evidence_waived_at=NULL, updated_at=? WHERE id=?',
            [now, id],
          );
        }
        for (final table in ['analysis_jobs', 'analysis_versions']) {
          await database.customStatement(
            "DELETE FROM $table WHERE scope='mission' AND target_id=?",
            [id],
          );
        }
      }
      changed.add(id);
    }
    final result = <String, Object?>{
      'status': 'succeeded',
      'action': proposal.action.name,
      'count': changed.length,
      'missionIds': changed,
      'skippedIds': skipped,
      'operationId': operationId,
    };
    await database
        .into(database.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: operationId,
            kind: kind,
            fingerprint: proposal.fingerprint,
            entityId: operationId,
            resultJson: jsonEncode(result),
            createdAt: now,
          ),
        );
    return result;
  });
}
