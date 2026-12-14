part of 'drift_mission_repository.dart';

typedef _MissionSnapshot = Map<String, List<Map<String, Object?>>>;

/// 写锁内核对范围及全部事实，整批提交；已撤销执行留在独立历史回执中。
mixin _MissionMaintenance on _MissionStore, _MissionCommands {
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
  Future<MaintenanceCommit> undoPlan(
    String operationId,
    String fingerprint,
    List<String> ids,
    PlanUndo Function(Map<String, MissionDetail> current) prepare,
  ) => _commit(operationId, 'undoPlan', fingerprint, (keys) async {
    final undo = prepare({
      for (final d in await findDetailsByIds(ids)) d.mission.id: d,
    });
    var partial = undo.partial;
    // 兼容曾分步提交的撤销。新操作由整批回执识别重试。
    final existing = {
      if (undo.restore.isNotEmpty)
        for (final d in await findDetailsByIds([
          for (final r in undo.restore) r.mission.id,
        ]))
          d.mission.id: d,
    };
    await _deleteMissions(undo.remove, keys);
    for (final entry in undo.edits.entries) {
      await edit(original: entry.key, input: entry.value);
    }
    for (final creation in undo.restore) {
      final saved = existing[creation.mission.id];
      if (saved == null) {
        await create(creation);
      } else if (!saved.matchesCreation(creation)) {
        partial = true;
      }
    }
    return {'partial': partial, 'operationId': operationId};
  });

  @override
  Future<MaintenanceCommit> applyMaintenance(
    MissionMaintenanceProposal proposal,
    String operationId,
  ) => _commit(
    operationId,
    'missions_${proposal.action.name}',
    proposal.fingerprint,
    (keys) async {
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
      if (proposal.action == MissionMaintenanceAction.delete) {
        await _deleteMissions(current.proposal.items, keys);
      }
      final changed = <String>[];
      final skipped = <String>[];
      final now = _now().millisecondsSinceEpoch;
      for (final d in current.proposal.items) {
        final id = d.mission.id;
        if (proposal.action == MissionMaintenanceAction.cancel &&
            d.phase != MissionPhase.notStarted) {
          skipped.add(id);
          continue;
        }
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
          for (final table in _facts) {
            await database.customStatement(
              'DELETE FROM $table WHERE mission_id=?',
              [id],
            );
          }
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
          for (final table in ['analysis_jobs', 'analysis_versions']) {
            await database.customStatement(
              "DELETE FROM $table WHERE scope='mission' AND target_id=?",
              [id],
            );
          }
        }
        changed.add(id);
      }
      if (proposal.action == MissionMaintenanceAction.cancel) {
        await _cancelPending(changed);
      }
      return <String, Object?>{
        'status': 'succeeded',
        'action': proposal.action.name,
        'count': changed.length,
        'missionIds': changed,
        'skippedIds': skipped,
        'operationId': operationId,
      };
    },
  );

  Future<MaintenanceCommit> _commit(
    String operationId,
    String kind,
    String fingerprint,
    Future<Map<String, Object?>> Function(Set<String> keys) write,
  ) => database.transaction(() async {
    if (operationId.trim().isEmpty) throw ArgumentError('缺少操作编号');
    await _acquireGlobalWrite();
    final receipt = await findOperationReceipt(operationId);
    if (receipt != null) {
      if (receipt.kind != kind || receipt.fingerprint != fingerprint) {
        throw const MissionEditConflict('操作编号已用于其他请求');
      }
      return (
        result: jsonDecode(receipt.resultJson) as Map<String, Object?>,
        attachmentKeys: <String>{},
        replayed: true,
      );
    }
    final keys = <String>{};
    final result = await write(keys);
    await database
        .into(database.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: operationId,
            kind: kind,
            fingerprint: fingerprint,
            entityId: operationId,
            resultJson: jsonEncode(result),
            createdAt: _now().millisecondsSinceEpoch,
          ),
        );
    return (result: result, attachmentKeys: keys, replayed: false);
  });

  /// 在删除归档前只提取附件键。提交后由附件协调器复查共享引用。
  Future<void> _deleteMissions(
    List<MissionDetail> items,
    Set<String> keys,
  ) async {
    for (final d in items) {
      keys.addAll(
        d.evidence.map((e) => e.attachmentStorageKey).whereType<String>(),
      );
    }
    for (final ids in _pages([for (final d in items) d.mission.id])) {
      final slots = List.filled(ids.length, '?').join(',');
      final archived = await database
          .customSelect(
            "SELECT json_extract(e.value, '\$.attachment_storage_key') AS k "
            "FROM operation_receipts r, json_each(r.result_json, '\$.evidence_records') e "
            "WHERE r.kind = 'missionExecutionArchive' AND r.entity_id IN ($slots)",
            variables: ids.map(Variable.withString).toList(),
          )
          .get();
      keys.addAll(
        archived.map((r) => r.readNullable<String>('k')).whereType<String>(),
      );
      // 先使目标摘要失效，再解除重试来源和会话关联，最后删除任务本身。
      for (final sql in [
        for (final table in _facts) 'DELETE FROM $table WHERE mission_id',
        'UPDATE missions SET updated_at=updated_at WHERE id',
        'UPDATE missions SET source_mission_id=NULL, relation_type=NULL WHERE source_mission_id',
        'DELETE FROM execution_plans WHERE mission_id',
        'DELETE FROM mission_schedule_revisions WHERE mission_id',
        'DELETE FROM operation_receipts WHERE entity_id',
        'UPDATE assistant_sessions SET mission_id=NULL WHERE mission_id',
        'DELETE FROM missions WHERE id',
        for (final table in ['analysis_jobs', 'analysis_versions'])
          "DELETE FROM $table WHERE scope='mission' AND target_id",
      ]) {
        await database.customStatement('$sql IN ($slots)', ids);
      }
    }
  }
}
