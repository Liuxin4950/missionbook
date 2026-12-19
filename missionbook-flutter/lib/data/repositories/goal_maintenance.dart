part of 'drift_goal_repository.dart';

const _archivePrefix = 'goal.archive.';

extension _GoalMaintenance on DriftGoalRepository {
  Future<bool> _isArchived(String id) async =>
      await (database.select(database.appSettings)
            ..where((row) => row.key.equals('$_archivePrefix$id')))
          .getSingleOrNull() !=
      null;

  Future<Set<String>> _archivedGoals() async => {
    for (final row in await (database.select(
      database.appSettings,
    )..where((row) => row.key.like('$_archivePrefix%'))).get())
      row.key.substring(_archivePrefix.length),
  };

  Future<
    ({
      GoalMaintenanceProposal proposal,
      MissionMaintenanceProposal? missions,
      List<QueryRow> records,
    })
  >
  _maintenance(String id, GoalMaintenanceAction action, DateTime now) async {
    final goal = await findById(id);
    if (goal == null) throw StateError('目标已删除，请刷新');
    if (action == GoalMaintenanceAction.archive &&
        goal.status == GoalStatus.archived) {
      throw StateError('目标已经归档，无需重复归档');
    }
    if (action == GoalMaintenanceAction.restore &&
        goal.status != GoalStatus.archived) {
      throw StateError('目标尚未归档，无需恢复');
    }
    final nodes = await findNodes(id);
    final repository = DriftMissionRepository(database);
    final missionIds = await database
        .customSelect(
          'SELECT id FROM missions WHERE goal_id = ? ORDER BY id',
          variables: [Variable.withString(id)],
        )
        .map((row) => row.read<String>('id'))
        .get();
    final tasks = missionIds.isEmpty
        ? null
        : await repository.prepareMaintenance(
            action: MissionMaintenanceAction.delete,
            ids: missionIds,
          );
    final items = tasks?.items ?? const <MissionDetail>[];
    bool future(MissionDetail item) {
      if (item.phase != MissionPhase.notStarted || item.events.isNotEmpty) {
        return false;
      }
      final schedule = item.schedule;
      final start = schedule.fixedStartAt;
      if (start != null) return start.isAfter(now);
      final day = tz.TZDateTime.from(now, tz.getLocation(schedule.timeZone));
      return schedule.scheduledDate.compareTo(
            day.toIso8601String().substring(0, 10),
          ) >
          0;
    }

    bool overdue(MissionDetail item) {
      if (item.phase != MissionPhase.notStarted || item.events.isNotEmpty) {
        return false;
      }
      final schedule = item.schedule;
      final start = schedule.fixedStartAt;
      if (start != null) return !start.isAfter(now);
      final day = tz.TZDateTime.from(now, tz.getLocation(schedule.timeZone));
      return schedule.scheduledDate.compareTo(
            day.toIso8601String().substring(0, 10),
          ) <
          0;
    }

    final futureIds = [for (final item in items.where(future)) item.mission.id];
    final overdueCount = items.where(overdue).length;
    final notStartedOther =
        items.where((m) => m.phase == MissionPhase.notStarted).length -
        futureIds.length;
    final deletion = switch (action) {
      GoalMaintenanceAction.purge => tasks,
      GoalMaintenanceAction.deleteFuture when futureIds.isNotEmpty =>
        await repository.prepareMaintenance(
          action: MissionMaintenanceAction.delete,
          ids: futureIds,
        ),
      _ => null,
    };
    final records = await database
        .customSelect(
          '''
      SELECT r.*, EXISTS (
        SELECT 1 FROM evidence_records e JOIN missions m ON m.id=e.mission_id
        WHERE (e.record_id=r.id OR e.attachment_storage_key=r.attachment_storage_key)
          AND m.goal_id IS NOT r.goal_id
      ) AS shared
      FROM records r WHERE r.goal_id=? ORDER BY r.id
      ''',
          variables: [Variable.withString(id)],
        )
        .get();
    final recordDeletes = action == GoalMaintenanceAction.purge
        ? records.where((r) => r.read<int>('shared') == 0).toList()
        : const <QueryRow>[];
    final counts = Map<String, int>.unmodifiable({
      'nodes': nodes.length,
      'tasksDeleted': deletion?.items.length ?? 0,
      'tasksKept': items.length - (deletion?.items.length ?? 0),
      'running': items.where((m) => m.phase.name == 'running').length,
      'paused': items.where((m) => m.phase.name == 'paused').length,
      'future': futureIds.length,
      'overdue': overdueCount,
      'todayOther': (notStartedOther - overdueCount).clamp(0, notStartedOther),
      'notStartedOther': notStartedOther,
      'recordsDeleted': recordDeletes.length,
      'recordsKept': records.length - recordDeletes.length,
    });
    final fingerprint = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              id,
              action.name,
              goal.updatedAt.millisecondsSinceEpoch,
              goal.status.name,
              for (final node in nodes)
                [node.id, node.updatedAt.millisecondsSinceEpoch],
              tasks?.fingerprint,
              deletion?.fingerprint,
              for (final record in records) record.data,
            ]),
          ),
        )
        .toString();
    return (
      proposal: GoalMaintenanceProposal(
        goal: goal,
        action: action,
        fingerprint: fingerprint,
        counts: counts,
      ),
      missions: deletion,
      records: recordDeletes,
    );
  }

  Future<MaintenanceCommit> _applyGoalMaintenance(
    GoalMaintenanceProposal expected,
    String operationId,
    DateTime now,
  ) => database.transaction(() async {
    await _lockGoals();
    final id = expected.goal.id;
    final action = expected.action;
    final kind = 'goal_${action.name}';
    final repository = DriftMissionRepository(database);
    final receipt = await repository.findOperationReceipt(operationId);
    if (receipt != null) {
      if (receipt.kind != kind ||
          receipt.entityId != id ||
          receipt.fingerprint != expected.fingerprint) {
        throw StateError('操作编号已被使用');
      }
      final saved = Map<String, Object?>.from(
        jsonDecode(receipt.resultJson) as Map,
      );
      final keys = (saved.remove('attachmentKeys') as List)
          .cast<String>()
          .toSet();
      return (result: saved, attachmentKeys: keys, replayed: true);
    }
    final current = await _maintenance(id, action, now);
    if (current.proposal.fingerprint != expected.fingerprint) {
      throw StateError('目标或关联数据已变化，请重新预览后提交');
    }
    final stamp = _nextGoalEditTime(current.proposal.goal);
    final keys = <String>{};
    if (action == GoalMaintenanceAction.archive ||
        action == GoalMaintenanceAction.restore) {
      if (action == GoalMaintenanceAction.archive) {
        await database
            .into(database.appSettings)
            .insertOnConflictUpdate(
              AppSettingsCompanion.insert(
                key: '$_archivePrefix$id',
                value: '1',
                updatedAt: stamp,
              ),
            );
      } else {
        await _clearArchive(id);
      }
      await database.customStatement(
        'UPDATE goals SET updated_at=? WHERE id=?',
        [stamp, id],
      );
      if (action == GoalMaintenanceAction.archive) {
        await database.customStatement(
          'DELETE FROM proactive_inbox WHERE goal_id=?',
          [id],
        );
        await (database.delete(database.analysisJobs)..where(
              (r) =>
                  r.targetId.equals(id) &
                  r.scope.equals('goal') &
                  r.status.equals('pending'),
            ))
            .go();
      }
    } else {
      if (current.missions case final batch?) {
        final deleted = await repository.applyMaintenance(
          batch,
          '$operationId:tasks',
        );
        keys.addAll(deleted.attachmentKeys);
      }
      for (final row in current.records) {
        final recordId = row.read<String>('id');
        if (row.readNullable<String>('attachment_storage_key')
            case final key?) {
          keys.add(key);
        }
        await database.customStatement('DELETE FROM records WHERE id=?', [
          recordId,
        ]);
        await database.customStatement(
          'DELETE FROM operation_receipts WHERE entity_id=?',
          [recordId],
        );
        await database.customStatement(
          "DELETE FROM analysis_jobs WHERE scope='record' AND target_id=?",
          [recordId],
        );
        await database.customStatement(
          "DELETE FROM analysis_versions WHERE scope='record' AND target_id=?",
          [recordId],
        );
      }
      await _removeGoal(id);
    }
    final result = <String, Object?>{
      'goalId': id,
      'title': expected.goal.title,
      'action': action.name,
      'counts': current.proposal.counts,
    };
    await database
        .into(database.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: operationId,
            kind: kind,
            fingerprint: expected.fingerprint,
            entityId: id,
            resultJson: jsonEncode({
              ...result,
              'attachmentKeys': keys.toList(),
            }),
            createdAt: stamp,
          ),
        );
    return (result: result, attachmentKeys: keys, replayed: false);
  });

  Future<void> _clearArchive(String id) => (database.delete(
    database.appSettings,
  )..where((row) => row.key.equals('$_archivePrefix$id'))).go();
}
