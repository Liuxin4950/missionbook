part of 'drift_mission_repository.dart';

/// 同一连接与事务中的任务持久化职责。
mixin _MissionCommands on _MissionStore {
  Future<void> _validateNewOwnership(MissionOwnership ownership) async {
    final info = await findOwnershipInfo(ownership);
    if (info != null && !info.available) {
      throw ArgumentError('目标暂未推进或节点已归档，请重新选择有效归属，或改为独立任务');
    }
  }

  @override
  Future<void> edit({
    required MissionDetail original,
    required MissionEditInput input,
  }) => _applyEdit(
    original,
    input.resolve(original),
    input.scheduleFor(original, _now()),
    operationId: input.operationId,
    request: input.requestDigest,
  );

  /// 写锁内只复核可变化的事实。同一身份先认回执，避免重试追加排期。
  Future<void> _applyEdit(
    MissionDetail original,
    MissionValuesSnapshot values,
    MissionScheduleRevision schedule, {
    String? operationId,
    String? request,
  }) async {
    validateEdit(original, values, schedule);
    final id = original.mission.id;
    final db = database;
    final base = operationId == null ? null : original.editBase;
    final fingerprint = base == null
        ? null
        : editFingerprint(id, base, request, values, schedule);
    await db.transaction(() async {
      await _acquireWrite(id);
      if (operationId != null) {
        final receipt = await findOperationReceipt(operationId);
        if (receipt != null) {
          if (receipt.kind != 'mission_edit' ||
              receipt.entityId != id ||
              receipt.fingerprint != fingerprint) {
            throw StateError('同一编辑身份已用于其他内容，请重新核对任务');
          }
          return;
        }
      }
      final current = await findDetail(id);
      if (current == null) throw const MissionEditConflict('任务已不存在，请返回列表刷新');
      if (current.mission.cancelledAt != null) {
        throw const MissionEditConflict('任务已取消，不能再编辑，请返回详情刷新');
      }
      if (current.events.isNotEmpty) {
        throw const MissionEditConflict('任务已经开始，不能再修改任务与排期');
      }
      final previous = current.editable;
      final moved = !schedule.sameTiming(current.schedule);
      if (moved || previous != values) {
        // 两次编辑可以发生在同一毫秒，版本时间不能替代实际字段比较。
        if (current.schedule.id != original.schedule.id ||
            current.mission.updatedAt != original.mission.updatedAt ||
            current.executionPlan.id != original.executionPlan.id ||
            current.executionPlan.updatedAt !=
                original.executionPlan.updatedAt ||
            previous != original.editable) {
          throw const MissionEditConflict('任务已被修改，输入已保留；请返回详情刷新后重新编辑');
        }
        if (moved &&
            (schedule.revisionNumber != current.schedule.revisionNumber + 1 ||
                schedule.timeZone != current.schedule.timeZone)) {
          throw ArgumentError('排期提案与当前任务不一致');
        }
        if (values.ownership != previous.ownership) {
          await _validateNewOwnership(values.ownership);
        }
        final now = _now();
        if (moved &&
            values.policy == VerificationPolicy.requiredEvidence &&
            !schedule.evidenceDeadlineAt!.isAfter(now)) {
          throw ArgumentError('新的材料截止时间必须晚于当前时刻');
        }
        final updated = now.isBefore(current.mission.updatedAt)
            ? current.mission.updatedAt
            : now;
        await (db.update(db.missions)..where((m) => m.id.equals(id))).write(
          MissionsCompanion(
            title: Value(values.title),
            goalId: Value(values.ownership.goalId),
            goalNodeId: Value(values.ownership.goalNodeId),
            description: Value(values.description),
            location: Value(values.location),
            why: Value(values.why),
            updatedAt: Value(updated.millisecondsSinceEpoch),
            verificationPolicy: Value(values.policy.code),
          ),
        );
        if (previous.objective != values.objective ||
            previous.content != values.content ||
            previous.criteria != values.criteria) {
          await (db.update(
            db.executionPlans,
          )..where((p) => p.id.equals(current.executionPlan.id))).write(
            ExecutionPlansCompanion(
              objective: Value(values.objective),
              steps: Value(jsonEncode(values.content.steps)),
              notes: Value(values.content.notes),
              verificationCriteria: Value(values.criteria),
              updatedAt: Value(updated.millisecondsSinceEpoch),
            ),
          );
        }
        if (moved) {
          await db
              .into(db.missionScheduleRevisions)
              .insert(scheduleToCompanion(schedule));
        }
      }
      await _writeOperationReceipt(
        operationId: operationId,
        missionId: id,
        fingerprint: fingerprint,
        base: base,
      );
    });
  }

  Future<void> _writeOperationReceipt({
    required String? operationId,
    required String missionId,
    required String? fingerprint,
    String kind = 'mission_edit',
    String? base,
  }) async {
    if (operationId == null) return;
    await database
        .into(database.operationReceipts)
        .insert(
          OperationReceiptsCompanion.insert(
            id: operationId,
            kind: kind,
            fingerprint: fingerprint!,
            entityId: missionId,
            resultJson: jsonEncode({'missionId': missionId, 'base': ?base}),
            createdAt: _now().millisecondsSinceEpoch,
          ),
        );
  }

  /// 保留云端取消时刻，其余约束与本机取消一致。
  Future<void> applySyncedCancellation(String missionId, DateTime occurredAt) =>
      _cancel(missionId, syncedCancellation: occurredAt);

  @override
  Future<void> cancel(String missionId, {String? operationId}) =>
      _cancel(missionId, operationId: operationId);

  Future<void> _cancel(
    String missionId, {
    String? operationId,
    DateTime? syncedCancellation,
  }) async {
    if (missionId.trim().isEmpty) {
      throw ArgumentError('任务编号不能为空');
    }
    // 页面展示的是旧快照；在同一写事务内重读，再决定是否修改。
    await database.transaction(() async {
      await _acquireWrite(missionId);
      final fingerprint = operationId == null
          ? null
          : cancellationFingerprint(missionId);
      if (operationId != null) {
        final receipt = await findOperationReceipt(operationId);
        if (receipt != null) {
          if (receipt.kind != 'cancelMission' ||
              receipt.entityId != missionId ||
              receipt.fingerprint != fingerprint) {
            throw StateError('操作编号已用于其他请求');
          }
          return;
        }
      }
      final row = await database
          .customSelect(
            'SELECT cancelled_at, updated_at, EXISTS(SELECT 1 FROM execution_events '
            'WHERE mission_id = missions.id) AS started FROM missions WHERE id = ?',
            variables: [Variable.withString(missionId)],
          )
          .getSingleOrNull();
      if (row == null) throw StateError('任务不存在，无法取消');
      if (row.readNullable<int>('cancelled_at') == null) {
        if (row.read<bool>('started')) {
          throw const ExecutionConflict('任务已经开始，请通过结束报告选择未完成');
        }
        await _cancelPending(
          [missionId],
          sync: syncedCancellation == null
              ? null
              : (at: syncedCancellation, updated: row.read<int>('updated_at')),
        );
      }
      await _writeOperationReceipt(
        operationId: operationId,
        missionId: missionId,
        fingerprint: fingerprint,
        kind: 'cancelMission',
      );
    });
  }

  /// 调用方已在写锁内确认未开始。同步保留来源取消时间和较新的本机版本。
  Future<void> _cancelPending(
    List<String> ids, {
    ({DateTime at, int updated})? sync,
  }) async {
    final now = _now().millisecondsSinceEpoch;
    final update = MissionsCompanion(
      cancelledAt: Value(sync?.at.millisecondsSinceEpoch ?? now),
      updatedAt: Value(sync != null && sync.updated > now ? sync.updated : now),
    );
    for (final page in _pages(ids)) {
      final changed = await (database.update(
        database.missions,
      )..where((t) => t.id.isIn(page) & t.cancelledAt.isNull())).write(update);
      if (changed != page.length) throw StateError('任务状态已变化，请刷新后重试');
    }
  }

  @override
  Future<void> create(MissionCreation request) async {
    validateMissionCreation(request);
    final MissionCreation(:mission, :schedule, :plan) = request;
    // 任务、首版排期和方案必须共同提交。
    await database.transaction(() async {
      await _acquireWrite(mission.id); // 先取得写锁，再核对归属和任务身份，防止与归档并发穿透。
      final existing = await (database.select(
        database.missions,
      )..where((table) => table.id.equals(mission.id))).getSingleOrNull();
      if (existing != null) {
        final saved = (await findDetail(mission.id))!;
        // 先识别原请求是否已提交，之后才判断目标归档和截止变化；成功重试不再创建。
        if (!saved.matchesSavedCreation(request)) {
          throw StateError('这个创建请求已保存为其他内容，请先检查任务记录');
        }
        return;
      }
      await _validateNewOwnership(mission.ownership);
      // 创建强制任务也在事务中重查实际时刻，避免编辑期间截止已经过去。
      if (mission.verificationPolicy == VerificationPolicy.requiredEvidence &&
          !schedule.evidenceDeadlineAt!.isAfter(_now())) {
        throw ArgumentError('材料截止时间必须晚于当前时刻');
      }
      if (mission.sourceMissionId != null) {
        final source = await findDetail(mission.sourceMissionId!);
        if (source == null ||
            (source.phase != MissionPhase.closed &&
                source.phase != MissionPhase.cancelled)) {
          throw ArgumentError('只能从已结束或已取消任务创建再次尝试');
        }
      }
      await database
          .into(database.missions)
          .insert(missionToCompanion(mission));
      // 保存同一任务的第一条排期。
      await database
          .into(database.missionScheduleRevisions)
          .insert(scheduleToCompanion(schedule));
      // 保存同一任务的执行方案。
      await database
          .into(database.executionPlans)
          .insert(executionPlanToCompanion(plan));
    });
  }
}
