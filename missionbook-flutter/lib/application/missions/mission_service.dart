import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/rules/mission_history_summary_rules.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../../domain/rules/record_rules.dart';
import '../attachments/attachment_coordinator.dart';
/// 任务的应用业务入口：组织创建、查询、编辑、取消和执行。
class MissionService {
  MissionService(this.repository, {AttachmentCoordinator? attachments, DateTime Function() clock = DateTime.now})
    : attachments = attachments ?? AttachmentCoordinator(referencedKeys: repository.referencedAttachmentKeys),
      _clock = clock {
    tzdata.initializeTimeZones();
  }
  final MissionRepository repository;
  final AttachmentCoordinator attachments;
  final DateTime Function() _clock;
  DateTime get currentTime => _clock();
  final Uuid uuid = const Uuid();
  final _changes = StreamController<void>.broadcast();
  int _changeRevision = 0;
  int get changeRevision => _changeRevision;
  Stream<void> get changes => _changes.stream;
  Future<void> dispose() => _changes.close();
  void _notify() {
    if (!_changes.isClosed) {
      _changeRevision++;
      _changes.add(null); // void 通知用 null 触发，不代表任务数据为空。
    }
  }
  T _require<T extends Object>(String message) {
    final Object source = repository;
    if (source is T) return source;
    throw StateError(message);
  }
  MissionMaintenanceRepository get _maintenance =>
      _require<MissionMaintenanceRepository>('当前存储不支持任务维护');
  MissionQueryRepository get _queryRepository =>
      _require<MissionQueryRepository>('当前存储不支持历史分页与统计查询');
  Future<MissionMaintenanceProposal> prepareMaintenance({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  }) => _maintenance.prepareMaintenance(
    action: action,
    ids: ids,
    goalId: goalId,
    beforeDate: beforeDate,
    phase: phase,
  );
  Future<Map<String, Object?>> applyMaintenance(MissionMaintenanceProposal proposal, {String? operationId}) async {
    final result = await attachments.synchronized(() async {
      final keys = <String>{};
      if (proposal.action == MissionMaintenanceAction.delete) {
        for (final d in proposal.items) {
          keys.addAll(d.evidence.map((e) => e.attachmentStorageKey).whereType<String>());
          for (final archive in await _maintenance.executionArchives(d.mission.id)) {
            for (final raw in archive['evidence_records'] as List) {
              final key = (raw as Map)['attachment_storage_key'];
              if (key is String) keys.add(key);
            }
          }
        }
      }
      final result = await _maintenance.applyMaintenance(proposal, operationId ?? uuid.v4());
      try {
        await attachments.removeDeletedReferences(keys);
      } catch (_) {
        // 数据库已经提交，不把文件清理失败误报为删除失败；下次启动继续清理。
        return {...result, 'attachmentCleanupPending': true};
      }
      return result;
    });
    _notify();
    return result;
  }
  Future<List<Map<String, Object?>>> executionArchives(String missionId) =>
      _maintenance.executionArchives(missionId);
  /// 用页面读到的详情固定本次动作身份与旧序号；这里只准备意图，不写数据库。
  ExecutionCommand prepareExecution({
    required MissionDetail detail,
    required ExecutionEventType type,
    int? minutes,
    String? reason,
    UserReportedResult? report,
    String? userReasonCategory,
    String? userReasonText,
    bool? submitOptionalEvidence,
    String? commandId,
  }) => ExecutionCommand(
    id: commandId ?? uuid.v4(),
    missionId: detail.mission.id,
    expectedSequence: detail.lastSequence,
    type: type,
    // 开始时绑定页面读到的排期编号；后续动作沿用已保存 START 的计划。
    scheduleRevisionId: type == ExecutionEventType.start ? detail.schedule.id : null,
    grantedDurationMinutes: minutes,
    reason: reason,
    userReportedResult: report,
    userReasonCategory: userReasonCategory,
    userReasonText: userReasonText,
    submitOptionalEvidence: submitOptionalEvidence,
  );
  Future<ExecutionEvent> execute(ExecutionCommand command) async {
    final stopped = await repository.reconcileScheduledEnds();
    if (stopped.isNotEmpty) _notify();
    final event = await repository.execute(command);
    _notify();
    return event;
  }
  /// 用户补记/时间更正也由任务命令保存；STOP 先独立结算，避免旧快照回滚到期事实。
  Future<void> reportExecution(
    UserExecutionReport report, {
    required int expectedSequence,
    required String scheduleId,
    UserReportedResult? result,
    bool? submitOptionalEvidence,
  }) async {
    final stopped = await repository.reconcileScheduledEnds();
    if (stopped.isNotEmpty) _notify();
    await repository.reportExecution(
      report,
      expectedSequence: expectedSequence,
      scheduleId: scheduleId,
      result: result,
      submitOptionalEvidence: submitOptionalEvidence,
    );
    _notify();
  }
  Future<void> startMakeup(MissionDetail original, String commandId, {DateTime? evidenceDeadlineAt}) async {
    final Object store = repository;
    if (store is! MissionMakeupRepository) throw UnsupportedError('当前仓储不支持现在补做');
    await store.startMakeup(original, commandId, evidenceDeadlineAt: evidenceDeadlineAt);
    _notify();
  }
  Future<OperationReceiptInfo> completeHistory(HistoricalCompletion request) async {
    final receipt = await _require<HistoricalCompletionRepository>('当前存储不支持历史补记').completeHistory(request);
    _notify();
    return receipt;
  }
  Future<List<MissionDetail>> findHistoryScope(String goalId, String beforeDate, {String? afterDate}) =>
      _require<HistoricalCompletionRepository>('当前存储不支持历史补记')
          .findHistoryScope(goalId, beforeDate, afterDate: afterDate);
  Future<List<MissionDetail>> findActive() => repository.findActive();
  Future<List<MissionGoalChoices>> findGoalChoices() => repository.findGoalChoices();
  Future<MissionOwnershipInfo?> findOwnershipInfo(MissionOwnership ownership) =>
      repository.findOwnershipInfo(ownership);
  /// 读取目标下任务前先补算材料截止；可能写入超时失败事实。
  Future<List<MissionDetail>> findForGoalAndReconcile(String goalId) async {
    await reconcileEvidenceDeadlines();
    return repository.findForGoal(goalId);
  }
  /// Agent 快照只读取事实，不触发截止补算或其他维护写入。
  Future<List<MissionDetail>> findForGoal(String goalId) => repository.findForGoal(goalId);
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids) =>
      _require<MissionQueryRepository>('当前存储不支持批量查询任务').findDetailsByIds(ids);
  Future<List<MissionDetail>> findFinished() => repository.findFinished();
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId) {
    final Object source = repository;
    return source is MissionQueryRepository ? source.findOperationReceipt(operationId) : Future.value(null);
  }
  /// 累计统计只读取轻量事实并在应用层汇总；不装配完整详情、不触发维护写入。
  Future<MissionStatistics> findFinishedStatistics() async =>
      summarizeFinishedMissions(await _queryRepository.findFinishedFacts());
  /// 近七日活跃度单独读取；窗口筛选在仓储完成，汇总口径与历史一致。
  Future<MissionActivityWeek> findActivityWeek({DateTime? now}) async {
    final current = now ?? _clock();
    return summarizeActivityWeek(await _queryRepository.findActivityWeekFacts(now: current), now: current);
  }
  Future<MissionPageData> findFinishedPage({int limit = 30, int offset = 0}) =>
      _queryRepository.findFinishedPage(limit: limit, offset: offset);
  Future<MissionPageData> findCancelledPage({int limit = 30, int offset = 0}) =>
      _queryRepository.findCancelledPage(limit: limit, offset: offset);
  Future<List<MissionDetail>> findCancelled() => repository.findCancelled();
  /// 自动执行也从本服务进入仓储；提交后通知各页面重读。
  Future<List<String>> reconcileScheduledMissions() async {
    late List<String> changed;
    try {
      changed = await repository.reconcileScheduledMissions();
    } catch (_) {
      // 仓储已独立提交到期 STOP；即使后续 START 失败，也让界面重读已提交事实。
      _notify();
      rethrow;
    }
    if (changed.isNotEmpty) _notify();
    return changed;
  }
  /// Android 后台引擎已提交事实后，让当前界面重新查询数据库。
  void refreshAfterExternalCommit() => _notify();
  /// “全部任务”复用详情事实及截止补算，不建立第二套阶段判断。
  Future<List<MissionDetail>> findAllDetailsAndReconcile() async {
    await reconcileEvidenceDeadlines();
    return repository.findAllDetails();
  }
  Future<List<MissionDetail>> findAllDetails() => repository.findAllDetails();
  Future<List<MissionDetail>> findPendingEvidence() => repository.findPendingEvidence();
  Future<PlannedMissionSnapshot> findPlannedSnapshot() async {
    final Object source = repository;
    if (source is MissionQueryRepository) return source.findPlannedSnapshot();
    final all = await findAllDetails();
    final ends = [
      for (final detail in all) scheduledExecutionEnd(detail.schedule, detail.events),
    ].whereType<DateTime>().toList()..sort();
    return PlannedMissionSnapshot(
      hasRunning: all.any((detail) => detail.phase == MissionPhase.running),
      nextEndAt: ends.firstOrNull,
      candidates: [
        for (final detail in all)
          if (detail.phase == MissionPhase.notStarted && detail.schedule.fixedStartAt != null)
            PlannedMissionPoint(
              start: detail.schedule.fixedStartAt!,
              end: detail.schedule.fixedStartAt!.add(Duration(minutes: detail.schedule.plannedDurationMinutes)),
            ),
      ],
    );
  }
  Future<List<MissionDetail>> findReminderCandidates() async {
    final Object source = repository;
    return source is MissionQueryRepository ? source.findReminderCandidates() : findAllDetails();
  }
  Future<({int total, int completed})> findGoalCoverage(String goalId, List<GoalNode> nodes) async {
    final Object source = repository;
    return source is MissionQueryRepository
        ? goalNodeCoverageFromIds(nodes, await source.findFullyCompletedGoalNodeIds(goalId))
        : goalNodeCoverage(nodes, await findForGoal(goalId));
  }
  /// 查询前/恢复前台补算，不在纯阶段函数或 Focus 重绘中写事实。
  Future<int> reconcileEvidenceDeadlines() async {
    final count = await repository.reconcileEvidenceDeadlines();
    if (count > 0) _notify();
    return count;
  }
  Future<List<MissionDetail>> findPendingEvidenceAndReconcile() async {
    await reconcileEvidenceDeadlines();
    return repository.findPendingEvidence();
  }
  EvidenceDraft createTextEvidence(
    String content, {
    ContentType type = ContentType.text,
    String? supersedesEvidenceId,
  }) {
    if (type != ContentType.text && type != ContentType.code && type != ContentType.manualRecord) {
      throw ArgumentError('该入口只创建文字、代码或手动记录');
    }
    return EvidenceDraft(
      id: uuid.v4(),
      type: type,
      source: ContentSource.user,
      content: content,
      supersedesEvidenceId: supersedesEvidenceId,
    );
  }
  /// 从记录提交材料快照；附件清理与提交互斥，事务内复核预览内容。
  Future<EvidenceSubmissionResult> useRecordAsMaterial(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
    String? operationId,
  }) => attachments.synchronized(() async {
    final result = await repository.attachRecordEvidence(
      recordId,
      missionId,
      expected: expected,
      operationId: operationId,
    );
    refreshAfterExternalCommit();
    return result;
  });
  Future<void> initializeEvidenceImages() => attachments.initialize();
  Future<EvidenceDraft?> _pickEvidence(
    Future<ContentDraft?> Function(String ownerId) pick,
    String missionId,
    String? supersedesEvidenceId,
  ) async {
    final content = await pick(missionId);
    return content == null ? null : EvidenceDraft.fromContent(content, supersedesEvidenceId: supersedesEvidenceId);
  }
  Future<EvidenceDraft?> pickEvidenceImage(String missionId, {String? supersedesEvidenceId}) =>
      _pickEvidence(attachments.pickImage, missionId, supersedesEvidenceId);
  Future<EvidenceDraft?> pickEvidenceFile(String missionId, {String? supersedesEvidenceId}) =>
      _pickEvidence(attachments.pickFile, missionId, supersedesEvidenceId);
  Future<EvidenceDraft> prepareEvidenceCameraImage(String missionId, Uint8List bytes, {required DateTime capturedAt}) async =>
      EvidenceDraft.fromContent(await attachments.captureImage(missionId, bytes, capturedAt: capturedAt));
  Future<Uint8List> readEvidenceImage(String key) => attachments.read(key);
  Future<void> discardEvidenceDrafts(List<EvidenceDraft> items) => attachments.discard(items);
  EvidenceSubmission prepareEvidenceSubmission({required MissionDetail detail, required List<EvidenceDraft> items}) {
    if (items.isEmpty) throw ArgumentError('请至少添加一份有效材料');
    for (final item in items) {
      validateContentDraft(item);
      if (item.supersedesEvidenceId != null) throw ArgumentError('首次提交不能修正已有材料');
    }
    return EvidenceSubmission(id: uuid.v4(), missionId: detail.mission.id, items: items);
  }
  Future<EvidenceSubmissionResult> submitEvidence(EvidenceSubmission submission) =>
      attachments.synchronized(() async {
        // 文件校验在事务前完成，SQLite 不等待系统选择器或复制文件。
        final current = await repository.findDetail(submission.missionId);
        final alreadySaved =
            current?.evidence.any((item) => item.submissionId == submission.id) ?? false;
        if (!alreadySaved) {
          for (final item in submission.items) {
            validateContentDraft(item);
            if (item.attachmentStorageKey != null) await attachments.read(item.attachmentStorageKey!);
          }
        }
        final result = await repository.submitEvidence(submission);
        attachments.markCommitted(submission.items);
        _notify();
        return result;
      });
  /// 从已提交的正式材料准备修正草稿：沿用原附件与说明，只改说明时不复制文件。
  EvidenceDraft draftCorrection(Evidence original) => EvidenceDraft(
    id: uuid.v4(),
    type: original.type,
    source: original.source,
    content: original.content,
    attachmentStorageKey: original.attachmentStorageKey,
    attachmentFileName: original.attachmentFileName,
    attachmentMimeType: original.attachmentMimeType,
    capturedAt: original.capturedAt,
    supersedesEvidenceId: original.id,
  );
  EvidenceCorrection prepareEvidenceCorrection({
    required MissionDetail detail,
    required Evidence original,
    required EvidenceDraft draft,
  }) {
    if (!detail.effectiveEvidence.any((item) => item.id == original.id) ||
        draft.supersedesEvidenceId != original.id ||
        draft.type != original.type) {
      throw const EvidenceConflict('只能修正当前有效的同类材料');
    }
    validateContentDraft(draft);
    return EvidenceCorrection(missionId: detail.mission.id, item: draft);
  }
  Future<Evidence> correctEvidence(EvidenceCorrection correction) => attachments.synchronized(() async {
    final current = await repository.findDetail(correction.missionId);
    final saved = current?.evidence.any((item) => item.id == correction.item.id) ?? false;
    if (!saved) {
      validateContentDraft(correction.item);
      final key = correction.item.attachmentStorageKey;
      if (key != null) await attachments.read(key);
    }
    final result = await repository.correctEvidence(correction);
    attachments.markCommitted([correction.item]);
    _notify();
    return result;
  });
  Future<void> skipOptionalEvidence(String missionId) async {
    await repository.skipOptionalEvidence(missionId);
    _notify();
  }
  /// 开始前编辑任务、材料要求和排期；原快照用于事务内的冲突检查。
  /// 标准化只在仓储编辑边界完成一次，这里校验后原样下传，避免逐字段重组产生分叉语义。
  Future<void> edit({required MissionDetail original, required MissionEditInput input}) async {
    if (original.mission.id.trim().isEmpty || input.title.trim().isEmpty) throw ArgumentError('任务编号和任务名称不能为空');
    if (input.objective.trim().isEmpty) throw ArgumentError('具体目标不能为空');
    if (input.verificationPolicy == null && input.evidenceDeadlineAt is! KeepValue<DateTime>) {
      throw ArgumentError('保留原验证策略时不能单独修改材料截止时间');
    }
    _validateSchedule(
      scheduledDate: input.scheduledDate,
      timeZone: original.schedule.timeZone,
      plannedDurationMinutes: input.plannedDurationMinutes,
      timePolicy: input.timePolicy,
      fixedStartAt: input.fixedStartAt,
      unchangedExistingDurationMinutes: original.schedule.plannedDurationMinutes,
    );
    if (input.content != null) validateExecutionPlanContent(input.content!.steps, input.content!.notes);
    await repository.edit(original: original, input: input);
    _notify();
  }
  // 创建和编辑共用领域规则；时区与固定时刻只在规则文件维护一次。
  void _validateSchedule({
    required String scheduledDate,
    required String timeZone,
    required int plannedDurationMinutes,
    required TimePolicy timePolicy,
    required DateTime? fixedStartAt,
    int? unchangedExistingDurationMinutes,
  }) {
    validateMissionScheduleFields(
      scheduledDate: scheduledDate,
      timeZone: timeZone,
      plannedDurationMinutes: plannedDurationMinutes,
      timePolicy: timePolicy,
      fixedStartAt: fixedStartAt?.toUtc(),
    );
    validatePlannedDurationForWrite(
      plannedDurationMinutes,
      unchangedExistingDurationMinutes: unchangedExistingDurationMinutes,
    );
  }
  Future<void> cancel({required String missionId, String? operationId}) async {
    if (missionId.trim().isEmpty) throw ArgumentError('任务编号不能为空');
    await repository.cancel(missionId, operationId: operationId);
    _notify();
  }
  Future<void> create({
    required String title,
    required String scheduledDate,
    required String timeZone,
    required int plannedDurationMinutes,
    TimePolicy timePolicy = TimePolicy.flexible,
    DateTime? fixedStartAt,
    MissionDetail? retrySource,
    String? objective,
    List<String>? steps,
    String? notes,
    VerificationPolicy verificationPolicy = VerificationPolicy.selfReport,
    String? verificationCriteria,
    DateTime? evidenceDeadlineAt,
    MissionOwnership ownership = const MissionOwnership(),
    String? description,
    String? location,
    String? why,
  }) async {
    await createPrepared(
      prepareCreation(
        title: title,
        scheduledDate: scheduledDate,
        timeZone: timeZone,
        plannedDurationMinutes: plannedDurationMinutes,
        timePolicy: timePolicy,
        fixedStartAt: fixedStartAt,
        retrySource: retrySource,
        objective: objective,
        steps: steps,
        notes: notes,
        verificationPolicy: verificationPolicy,
        verificationCriteria: verificationCriteria,
        evidenceDeadlineAt: evidenceDeadlineAt,
        ownership: ownership,
        description: description,
        location: location,
        why: why,
      ),
    );
  }
  /// 把表单值准备成一整份固定请求，交回表单保留；这里还没有写数据库。
  MissionCreation prepareCreation({
    required String title,
    required String scheduledDate,
    required String timeZone,
    required int plannedDurationMinutes,
    TimePolicy timePolicy = TimePolicy.flexible,
    DateTime? fixedStartAt,
    MissionDetail? retrySource,
    String? objective,
    List<String>? steps,
    String? notes,
    VerificationPolicy verificationPolicy = VerificationPolicy.selfReport,
    String? verificationCriteria,
    DateTime? evidenceDeadlineAt,
    MissionOwnership ownership = const MissionOwnership(),
    String? description,
    String? location,
    String? why,
    String? requestId,
  }) {
    ownership.validate();
    final cleanTitle = title.trim();
    final cleanObjective = (objective ?? cleanTitle).trim();
    if (cleanTitle.isEmpty) throw ArgumentError('任务标题不能为空');
    if (cleanObjective.isEmpty) throw ArgumentError('具体目标不能为空');
    _validateSchedule(
      scheduledDate: scheduledDate,
      timeZone: timeZone,
      plannedDurationMinutes: plannedDurationMinutes,
      timePolicy: timePolicy,
      fixedStartAt: fixedStartAt,
    );
    // 外部固定请求用确定性编号核对未知结果；普通表单仍使用随机 UUID。
    final missionId = requestId == null ? uuid.v4() : uuid.v5(Namespace.url.value, '$requestId:mission');
    final scheduleId = requestId == null ? uuid.v4() : uuid.v5(Namespace.url.value, '$requestId:schedule');
    final planId = requestId == null ? uuid.v4() : uuid.v5(Namespace.url.value, '$requestId:plan');
    // 同一次创建只取一次 now，让三个对象的创建时间一致；统一到毫秒精度。
    final now = DateTime.fromMillisecondsSinceEpoch(_clock().toUtc().millisecondsSinceEpoch, isUtc: true);
    final mission = Mission(
      id: missionId,
      title: cleanTitle,
      description: _clean(description ?? retrySource?.mission.description),
      location: normalizeMissionLocation(location ?? retrySource?.mission.location),
      why: _clean(why ?? retrySource?.mission.why),
      goalId: ownership.goalId,
      goalNodeId: ownership.goalNodeId,
      sourceMissionId: retrySource?.mission.id,
      relationType: retrySource == null ? null : MissionRelationType.retry,
      verificationPolicy: verificationPolicy,
      createdAt: now,
      updatedAt: now,
    );
    final schedule = MissionScheduleRevision(
      id: scheduleId,
      missionId: missionId,
      revisionNumber: 1,
      scheduledDate: scheduledDate,
      timeZone: timeZone,
      timePolicy: timePolicy,
      fixedStartAt: fixedStartAt?.toUtc(),
      evidenceDeadlineAt: evidenceDeadlineAt?.toUtc(),
      plannedDurationMinutes: plannedDurationMinutes,
      changedAt: now,
    );
    final plan = ExecutionPlan(
      id: planId,
      missionId: missionId,
      objective: cleanObjective, // 普通创建默认标题；再次尝试允许调整具体目标。
      steps: (steps ?? retrySource?.executionPlan.steps ?? const []).map((step) => step.trim()).toList(),
      verificationCriteria: _clean(verificationCriteria),
      notes: _clean(notes ?? retrySource?.executionPlan.notes),
      createdAt: now,
      updatedAt: now,
    );
    validateEvidenceRequirement(policy: verificationPolicy, criteria: plan.verificationCriteria, schedule: schedule);
    final request = MissionCreation(mission: mission, schedule: schedule, plan: plan);
    validateMissionCreation(request);
    return request;
  }
  /// 使用表单保留的请求保存；重复提交同一请求由仓储识别，成功后通知页面重读。
  Future<void> createPrepared(MissionCreation request) async {
    validateMissionCreation(request);
    await repository.create(mission: request.mission, initialSchedule: request.schedule, executionPlan: request.plan);
    _notify();
  }
  /// 计划卡传入完整提案，只检查排期；最终保存仍会在事务内重新检查。
  Future<List<ScheduleConflict>> checkPlan(ScheduleProposal plan) {
    _validatePlan(plan);
    return _require<ScheduleProposalRepository>('当前任务存储不支持整份计划保存').checkPlan(plan);
  }
  /// 一次提交只发一次页面刷新；事务失败时不产生部分任务或排期版本。
  Future<OperationReceiptInfo> applyPlan(ScheduleProposal plan) async {
    final source = _require<ScheduleProposalRepository>('当前任务存储不支持整份计划保存');
    _validatePlan(plan);
    final receipt = await source.applyPlan(plan);
    if ((jsonDecode(receipt.resultJson) as Map)['status'] != 'blocked') _notify();
    return receipt;
  }
  void _validatePlan(ScheduleProposal plan) {
    for (final item in plan.items) {
      if (item.isSkip) continue;
      validateMissionScheduleForWrite(
        item.schedule,
        unchangedExistingDurationMinutes: item.original?.schedule.plannedDurationMinutes,
      );
      final creation = item.creation;
      if (creation != null) validateMissionCreation(creation);
      final original = item.original;
      if (original != null) {
        validateEvidenceRequirement(
          policy: original.mission.verificationPolicy,
          criteria: original.executionPlan.verificationCriteria,
          schedule: item.schedule,
        );
      }
    }
  }
  /// 读取某日任务前先补算材料截止；可能写入超时失败事实。
  Future<List<ScheduledMission>> findScheduledOnAndReconcile({required String scheduledDate}) async {
    validateScheduledDate(scheduledDate);
    await reconcileEvidenceDeadlines();
    return repository.findScheduledOn(scheduledDate);
  }
  Future<List<ScheduledMission>> findScheduledOn({required String scheduledDate}) async {
    validateScheduledDate(scheduledDate);
    return repository.findScheduledOn(scheduledDate);
  }
  Future<MissionDetail?> findDetailAndReconcile({required String missionId}) async {
    if (missionId.trim().isEmpty) throw ArgumentError('任务编号不能为空');
    await reconcileEvidenceDeadlines();
    final detail = await repository.findDetail(missionId);
    // 无效时区在 Future 中报错，走页面的重试状态，避免 Widget 排版时崩溃。
    if (detail != null) tz.getLocation(detail.schedule.timeZone);
    return detail;
  }
  Future<MissionDetail?> findDetail({required String missionId}) async {
    if (missionId.trim().isEmpty) throw ArgumentError('任务编号不能为空');
    return repository.findDetail(missionId);
  }
  String? _clean(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }
}