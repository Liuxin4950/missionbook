part of 'drift_mission_repository.dart';
/// 同一连接与事务中的任务持久化职责。
class _MissionCommands {
  _MissionCommands(this._repository);
  final DriftMissionRepository _repository;
  Future<void> _validateNewOwnership(MissionOwnership ownership) async {
    final info = await _repository.findOwnershipInfo(ownership);
    if (info != null && !info.available) {
      throw ArgumentError('目标暂未推进或节点已归档，请重新选择有效归属，或改为独立任务');
    }
  }
  Future<void> edit({required MissionDetail original, required MissionEditInput input}) =>
      _applyEdit(original: original, input: input, schedule: _scheduleForEdit(original, input));
  /// 计划保存与补做需要自带完整排期快照（含 id 与改期原因），仍复用同一编辑事务。
  Future<void> editWithSchedule({
    required MissionDetail original,
    required MissionEditInput input,
    required MissionScheduleRevision schedule,
  }) => _applyEdit(original: original, input: input, schedule: schedule);
  MissionScheduleRevision _scheduleForEdit(MissionDetail original, MissionEditInput input) =>
      MissionScheduleRevision(
        id: const Uuid().v4(),
        missionId: original.mission.id,
        revisionNumber: original.schedule.revisionNumber + 1,
        scheduledDate: input.scheduledDate,
        timeZone: original.schedule.timeZone,
        plannedDurationMinutes: input.plannedDurationMinutes,
        timePolicy: input.timePolicy,
        fixedStartAt: input.fixedStartAt?.toUtc(),
        evidenceDeadlineAt: _resolveEditDeadline(input.evidenceDeadlineAt, original.schedule.evidenceDeadlineAt),
        changedAt: _repository._now(),
      );
  Future<void> _applyEdit({
    required MissionDetail original,
    required MissionEditInput input,
    required MissionScheduleRevision schedule,
  }) async {
    final missionId = original.mission.id;
    final resolved = _resolveMissionEdit(original, input);
    validateMissionSchedule(schedule);
    if (missionId.trim().isEmpty ||
        resolved.title.isEmpty ||
        resolved.objective.isEmpty ||
        schedule.missionId != missionId) {
      throw ArgumentError('任务编号、名称、具体目标或排期关联无效');
    }
    // 保留原策略时不能单独改动材料截止，避免出现“策略未知却改了截止”的歧义。
    if (input.verificationPolicy == null && input.evidenceDeadlineAt is! KeepValue<DateTime>) {
      throw ArgumentError('保留原验证策略时不能单独修改材料截止时间');
    }
    final operationId = input.operationId;
    final fingerprint = operationId == null ? null : _editFingerprint(original, input, schedule);
    await _repository.database.transaction(() async {
      await _repository._acquireWrite(missionId);
      if (operationId != null) {
        final receipt = await _repository.findOperationReceipt(operationId);
        if (receipt != null) {
          if (receipt.kind != 'mission_edit' ||
              receipt.entityId != missionId ||
              receipt.fingerprint != fingerprint) {
            throw StateError('同一编辑身份已用于其他内容，请重新核对任务');
          }
          return;
        }
      }
      // 事务内必须重读最新快照，不能依靠编辑页打开时的状态放行。
      final current = await _repository.findDetail(missionId);
      if (current == null) throw const MissionEditConflict('任务已不存在，请返回列表刷新');
      if (current.mission.cancelledAt != null) {
        throw const MissionEditConflict('任务已取消，不能再编辑，请返回详情刷新');
      }
      validateMissionScheduleForWrite(
        schedule,
        unchangedExistingDurationMinutes: current.schedule.plannedDurationMinutes,
      );
      if (current.events.isNotEmpty) throw const MissionEditConflict('任务已经开始，不能再修改任务与排期');
validateExecutionPlanContent(resolved.steps, resolved.notes);
      final currentSteps = jsonEncode(current.executionPlan.steps);
      final oldSteps = jsonEncode(original.executionPlan.steps);
      final newPolicy = resolved.verificationPolicy;
      final newCriteria = resolved.verificationCriteria;
      // 材料配置规则只有一份（domain/rules/evidence_rules.dart），事务内复查同一口径。
      validateEvidenceRequirement(policy: newPolicy, criteria: newCriteria, schedule: schedule);
      final newOwnership = resolved.ownership;
      newOwnership.validate();
      final scheduleChanged = !_sameSchedule(current.schedule, schedule);
      final contentChanged = jsonEncode(resolved.steps) != currentSteps || resolved.notes != current.executionPlan.notes;
      final contextChanged = resolved.description != current.mission.description || resolved.why != current.mission.why;
      // 无改动、双击或重试同一份已成功的内容都不制造新版本或修改时间。
      if (!scheduleChanged &&
          current.mission.title == resolved.title &&
          current.executionPlan.objective == resolved.objective &&
          !contentChanged &&
          current.mission.verificationPolicy == newPolicy &&
          current.executionPlan.verificationCriteria == newCriteria &&
          current.mission.ownership == newOwnership &&
          !contextChanged &&
          current.mission.location == resolved.location) {
        await _repository._writeOperationReceipt(
          operationId: operationId,
          missionId: missionId,
          fingerprint: fingerprint,
        );
        return;
      }
      final oldMission = original.mission;
      final oldPlan = original.executionPlan;
      if (current.schedule.id != original.schedule.id ||
          current.mission.updatedAt != oldMission.updatedAt ||
          current.mission.title != oldMission.title ||
          current.executionPlan.id != oldPlan.id ||
          current.executionPlan.updatedAt != oldPlan.updatedAt ||
          current.executionPlan.objective != oldPlan.objective ||
          currentSteps != oldSteps ||
          current.executionPlan.notes != oldPlan.notes ||
          current.mission.verificationPolicy != oldMission.verificationPolicy ||
          current.mission.ownership != oldMission.ownership ||
          current.mission.description != oldMission.description ||
          current.mission.location != oldMission.location ||
          current.mission.why != oldMission.why ||
          current.executionPlan.verificationCriteria != oldPlan.verificationCriteria) {
        throw const MissionEditConflict('任务已被修改，输入已保留；请返回详情刷新后重新编辑');
      }
      if (scheduleChanged &&
          (schedule.revisionNumber != current.schedule.revisionNumber + 1 ||
              schedule.timeZone != current.schedule.timeZone ||
              schedule.plannedDurationMinutes <= 0 ||
              (schedule.timePolicy == TimePolicy.fixed) != (schedule.fixedStartAt != null))) {
        throw ArgumentError('排期提案与当前任务不一致');
      }
      final capturedNow = _repository._now().millisecondsSinceEpoch;
      final previousUpdate = current.mission.updatedAt.millisecondsSinceEpoch;
      // 版本时间来自取得写锁后的时钟；回拨时也不倒退到已提交版本之前。
      final now = capturedNow < previousUpdate ? previousUpdate : capturedNow;
      // 只在改归属时要求新目标/节点有效；原节点归档后仍允许保留原归属编辑标题。
      if (current.mission.ownership != newOwnership) await _validateNewOwnership(newOwnership);
      if (scheduleChanged &&
          newPolicy == VerificationPolicy.requiredEvidence &&
          !schedule.evidenceDeadlineAt!.isAfter(_repository._now())) {
        throw ArgumentError('新的材料截止时间必须晚于当前时刻');
      }
      // 只写本次开放的名称与材料策略；说明、Why 和身份不被表单旧值覆盖。
      await (_repository.database.update(_repository.database.missions)
            ..where((table) => table.id.equals(missionId)))
          .write(
            MissionsCompanion(
              title: Value(resolved.title),
              goalId: Value(newOwnership.goalId),
              goalNodeId: Value(newOwnership.goalNodeId),
              description: Value(resolved.description),
              location: Value(resolved.location),
              why: Value(resolved.why),
              updatedAt: Value(now),
              verificationPolicy: Value(switch (newPolicy) {
                VerificationPolicy.selfReport => 'SELF_REPORT',
                VerificationPolicy.optionalEvidence => 'OPTIONAL_EVIDENCE',
                VerificationPolicy.requiredEvidence => 'REQUIRED_EVIDENCE',
              }),
            ),
          );
      if (current.executionPlan.objective != resolved.objective ||
          current.executionPlan.verificationCriteria != newCriteria ||
          contentChanged) {
        await (_repository.database.update(_repository.database.executionPlans)
              ..where((table) => table.id.equals(current.executionPlan.id)))
            .write(
              ExecutionPlansCompanion(
                objective: Value(resolved.objective),
                steps: Value(jsonEncode(resolved.steps)),
                notes: Value(resolved.notes),
                verificationCriteria: Value(newCriteria),
                updatedAt: Value(now),
              ),
            );
      }
      if (scheduleChanged) {
        // insert 追加完整快照，绝不 update 旧排期；任一步失败会回滚上面的修改。
        await _repository.database
            .into(_repository.database.missionScheduleRevisions)
            .insert(scheduleToCompanion(schedule));
      }
      await _repository._writeOperationReceipt(
        operationId: operationId,
        missionId: missionId,
        fingerprint: fingerprint,
      );
    });
  }
  // 比较日期、时区、策略、时刻、时长与截止；身份和生成信息不代表内容变化。
  bool _sameSchedule(MissionScheduleRevision a, MissionScheduleRevision b) =>
      a.scheduledDate == b.scheduledDate &&
      a.timeZone == b.timeZone &&
      a.timePolicy == b.timePolicy &&
      a.fixedStartAt == b.fixedStartAt &&
      a.plannedDurationMinutes == b.plannedDurationMinutes &&
      a.evidenceDeadlineAt == b.evidenceDeadlineAt;
  Future<void> cancel(String missionId, {String? operationId, DateTime? syncedCancellation}) async {
    if (missionId.trim().isEmpty) throw ArgumentError('任务编号不能为空');
    // 页面展示的是旧快照；在同一写事务内重读，再决定是否修改。
    await _repository.database.transaction(() async {
      await _repository._acquireWrite(missionId);
      final fingerprint = sha256.convert(utf8.encode('cancelMission:$missionId')).toString();
      if (operationId != null) {
        final receipt = await _repository.findOperationReceipt(operationId);
        if (receipt != null) {
          if (receipt.kind != 'cancelMission' ||
              receipt.entityId != missionId ||
              receipt.fingerprint != fingerprint) {
            throw StateError('操作编号已用于其他请求');
          }
          return;
        }
      }
      Future<void> recordReceipt() => _repository._writeOperationReceipt(
        operationId: operationId,
        missionId: missionId,
        fingerprint: fingerprint,
        kind: 'cancelMission',
      );
      final missions = _repository.database.missions;
      final row = await (_repository.database.select(missions)..where((table) => table.id.equals(missionId)))
          .getSingleOrNull();
      if (row == null) throw StateError('任务不存在，无法取消');
      // 重复请求不覆盖第一次取消的时间，也不更新 updatedAt。
      if (row.cancelledAt != null) {
        await recordReceipt();
        return;
      }
      final events = await (_repository.database.select(_repository.database.executionEvents)
            ..where((table) => table.missionId.equals(missionId))
            ..limit(1))
          .get();
      if (events.isNotEmpty) throw const ExecutionConflict('任务已经开始，请通过结束报告选择未完成');
      final now = _repository._now().millisecondsSinceEpoch;
      final changed =
          await (_repository.database.update(missions)
                ..where((table) => table.id.equals(missionId) & table.cancelledAt.isNull()))
              .write(
                MissionsCompanion(
                  cancelledAt: Value(syncedCancellation?.millisecondsSinceEpoch ?? now),
                  updatedAt: Value(syncedCancellation != null && row.updatedAt > now ? row.updatedAt : now),
                ),
              );
      if (changed != 1) throw StateError('任务状态已变化，请刷新后重试');
      await recordReceipt();
    });
  }
  Future<void> create({
    required Mission mission,
    required MissionScheduleRevision initialSchedule,
    required ExecutionPlan executionPlan,
  }) async {
    validateMissionCreation(MissionCreation(mission: mission, schedule: initialSchedule, plan: executionPlan));
    if (initialSchedule.missionId != mission.id || executionPlan.missionId != mission.id) {
      throw ArgumentError('排期和执行方案必须属于当前任务');
    }
    if (initialSchedule.revisionNumber != 1) throw ArgumentError('首次排期版本号必须为 1');
    if (mission.cancelledAt != null || mission.evidenceWaivedAt != null) {
      throw ArgumentError('新任务不能已经取消');
    }
    validateEvidenceRequirement(
      policy: mission.verificationPolicy,
      criteria: executionPlan.verificationCriteria,
      schedule: initialSchedule,
    );
    if ((mission.sourceMissionId == null) != (mission.relationType == null) ||
        mission.sourceMissionId == mission.id) {
      throw ArgumentError('再次尝试必须关联另一个来源任务');
    }
    // 三表写入全部成功才提交；任意一次失败就一起回滚。
    await _repository.database.transaction(() async {
      // 先取得写锁，再核对归属和任务身份，防止与归档并发穿透。
      await _repository._acquireWrite(mission.id);
      final existing = await (_repository.database.select(_repository.database.missions)
            ..where((table) => table.id.equals(mission.id)))
          .getSingleOrNull();
      if (existing != null) {
        final saved = (await _repository.findDetail(mission.id))!;
        // 先识别原请求是否已提交，之后才判断目标归档和截止变化；成功重试不再创建。
        if (!_sameCreation(saved, mission, initialSchedule, executionPlan)) {
          throw StateError('这个创建请求已保存为其他内容，请先检查任务记录');
        }
        return;
      }
      await _validateNewOwnership(mission.ownership);
      // 创建强制任务也在事务中重查实际时刻，避免编辑期间截止已经过去。
      if (mission.verificationPolicy == VerificationPolicy.requiredEvidence &&
          !initialSchedule.evidenceDeadlineAt!.isAfter(_repository._now())) {
        throw ArgumentError('材料截止时间必须晚于当前时刻');
      }
      if (mission.sourceMissionId != null) {
        final source = await _repository.findDetail(mission.sourceMissionId!);
        if (source == null ||
            (source.phase != MissionPhase.closed && source.phase != MissionPhase.cancelled)) {
          throw ArgumentError('只能从已结束或已取消任务创建再次尝试');
        }
      }
      await _repository.database.into(_repository.database.missions).insert(missionToCompanion(mission));
      await _repository.database
          .into(_repository.database.missionScheduleRevisions)
          .insert(scheduleToCompanion(initialSchedule));
      await _repository.database.into(_repository.database.executionPlans).insert(executionPlanToCompanion(executionPlan));
    });
  }
  bool _sameCreation(
    MissionDetail saved,
    Mission mission,
    MissionScheduleRevision schedule,
    ExecutionPlan plan,
  ) {
    bool sameTime(DateTime a, DateTime b) => a.millisecondsSinceEpoch == b.millisecondsSinceEpoch;
    final old = saved.mission;
    final oldPlan = saved.executionPlan;
    return old.title == mission.title &&
        old.description == mission.description &&
        old.location == mission.location &&
        old.why == mission.why &&
        old.ownership == mission.ownership &&
        old.sourceMissionId == mission.sourceMissionId &&
        old.relationType == mission.relationType &&
        old.verificationPolicy == mission.verificationPolicy &&
        sameTime(old.createdAt, mission.createdAt) &&
        sameTime(old.updatedAt, mission.updatedAt) &&
        old.cancelledAt == mission.cancelledAt &&
        old.evidenceWaivedAt == mission.evidenceWaivedAt &&
        saved.schedule.id == schedule.id &&
        saved.schedule.revisionNumber == schedule.revisionNumber &&
        _sameSchedule(saved.schedule, schedule) &&
        sameTime(saved.schedule.changedAt, schedule.changedAt) &&
        saved.schedule.changeReason == schedule.changeReason &&
        oldPlan.id == plan.id &&
        oldPlan.objective == plan.objective &&
        jsonEncode(oldPlan.steps) == jsonEncode(plan.steps) &&
        oldPlan.verificationCriteria == plan.verificationCriteria &&
        oldPlan.notes == plan.notes &&
        sameTime(oldPlan.createdAt, plan.createdAt) &&
        sameTime(oldPlan.updatedAt, plan.updatedAt);
  }
}
