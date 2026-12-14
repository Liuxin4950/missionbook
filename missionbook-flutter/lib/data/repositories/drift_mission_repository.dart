import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../../domain/rules/mission_misc_rules.dart';
import '../../domain/rules/record_rules.dart';
import '../local/app_database.dart';
import 'drift_goal_repository.dart';
import 'drift_mappers.dart';
import 'drift_repository_support.dart';
part 'mission_mapping.dart';
part 'mission_queries.dart';
part 'mission_commands.dart';
part 'mission_scheduling.dart';
part 'mission_evidence.dart';
part 'mission_execution.dart';
part 'mission_maintenance.dart';
/// 使用同一数据库连接完成原子创建、列表查询与详情读取。
class DriftMissionRepository
    implements
        MissionRepository,
        MissionQueryRepository,
        HistoricalCompletionRepository,
        MissionMakeupRepository,
        MissionMaintenanceRepository,
        ScheduleProposalRepository {
  /// 接收应用持有的连接；本仓储不自行创建或关闭数据库。
  DriftMissionRepository(this.database, {this.clock = DateTime.now}) {
    tzdata.initializeTimeZones();
  }
  final AppDatabase database;
  // 只用于捕获实际操作时刻；测试注入可控时钟，不允许命令指定 occurredAt。
  final DateTime Function() clock;
  static const _unstartedFixed = '''
FROM missions m JOIN mission_schedule_revisions r ON r.mission_id=m.id
WHERE m.cancelled_at IS NULL AND r.time_policy='FIXED'
 AND NOT EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=m.id AND e.type IN ('START','END'))
 AND NOT EXISTS(SELECT 1 FROM mission_schedule_revisions newer
   WHERE newer.mission_id=m.id AND newer.revision_number>r.revision_number)
''';
  late final _maintenance = _MissionMaintenance(this);
  late final _support = DriftRepositorySupport(database, clock: clock);
  late final _queries = _MissionQueries(this);
  late final _commands = _MissionCommands(this);
  late final _scheduling = _MissionScheduling(this);
  late final _evidence = _MissionEvidence(this);
  late final _execution = _MissionExecution(this);
  @override
  Future<MissionMaintenanceProposal> prepareMaintenance({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  }) => _maintenance.prepare(action: action, ids: ids, goalId: goalId, beforeDate: beforeDate, phase: phase);
  @override
  Future<Map<String, Object?>> applyMaintenance(MissionMaintenanceProposal proposal, String operationId) =>
      _maintenance.apply(proposal, operationId);
  @override
  Future<List<Map<String, Object?>>> executionArchives(String missionId) => _maintenance.archives(missionId);
  /// 改为今天自选并开始，同一事务保留旧排期，避免过期固定任务立刻再次STOP。
  @override
  Future<ExecutionEvent> startMakeup(MissionDetail original, String commandId, {DateTime? evidenceDeadlineAt}) =>
      _execution.startMakeup(original, commandId, evidenceDeadlineAt: evidenceDeadlineAt);
  @override
  Future<void> reportExecution(
    UserExecutionReport report, {
    required int expectedSequence,
    required String scheduleId,
    UserReportedResult? result,
    bool? submitOptionalEvidence,
  }) => _execution.reportExecution(
    report,
    expectedSequence: expectedSequence,
    scheduleId: scheduleId,
    result: result,
    submitOptionalEvidence: submitOptionalEvidence,
  );
  @override
  Future<EvidenceSubmissionResult> attachRecordEvidence(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
    String? operationId,
  }) => _evidence.attachRecordEvidence(recordId, missionId, expected: expected, operationId: operationId);
  Future<void> _acquireWrite(String missionId) async {
    // 显式在读取事实前执行写语句，字段值不变；同库连接受 SQLite 写锁约束。
    await database.customStatement('UPDATE missions SET updated_at = updated_at WHERE id = ? AND 0', [missionId]);
  }
  /// 补算等“作用于全部任务”的入口用空编号的空更新取得全局写锁。
  Future<void> _acquireGlobalWrite() => _acquireWrite('');
  Future<void> _insertEvidenceDeadline(MissionDetail detail, ExecutionEvent end, DateTime now) =>
      _evidence._insertEvidenceDeadline(detail, end, now);
  /// 调度在同一事务中提供计划 START/STOP 的生效时刻；普通操作使用事务时钟。
  Future<ExecutionEvent> _execute(ExecutionCommand command, {DateTime? occurredAt}) =>
      _execution._execute(command, occurredAt: occurredAt);
  Future<void> _writeOperationReceipt({
    required String? operationId,
    required String missionId,
    required String? fingerprint,
    String kind = 'mission_edit',
  }) async {
    if (operationId == null) return;
    await database.into(database.operationReceipts).insert(
      OperationReceiptsCompanion.insert(
        id: operationId,
        kind: kind,
        fingerprint: fingerprint!,
        entityId: missionId,
        resultJson: jsonEncode({'missionId': missionId}),
        createdAt: _now().millisecondsSinceEpoch,
      ),
    );
  }
  DateTime _now() => DateTime.fromMillisecondsSinceEpoch(clock().toUtc().millisecondsSinceEpoch, isUtc: true);
  /// 云端已提交的取消仍通过同一份执行事实校验，保留另一设备记录的取消时刻。
  Future<void> applySyncedCancellation(String missionId, DateTime occurredAt) =>
      _commands.cancel(missionId, syncedCancellation: occurredAt);
  @override
  Future<PlannedMissionSnapshot> findPlannedSnapshot() => _queries.findPlannedSnapshot();
  @override
  Future<List<MissionDetail>> findReminderCandidates() => _queries.findReminderCandidates();
  @override
  Future<Set<String>> findFullyCompletedGoalNodeIds(String goalId) => _queries.findFullyCompletedGoalNodeIds(goalId);
  @override
  Future<List<MissionGoalChoices>> findGoalChoices() => _queries.findGoalChoices();
  @override
  Future<MissionOwnershipInfo?> findOwnershipInfo(MissionOwnership ownership) => _queries.findOwnershipInfo(ownership);
  @override
  Future<List<MissionDetail>> findForGoal(String goalId) => _queries.findForGoal(goalId);
  @override
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids) => _queries.findDetailsByIds(ids);
  @override
  Future<List<MissionDetail>> findHistoryScope(String goalId, String beforeDate, {String? afterDate}) =>
      _queries.findHistoryScope(goalId, beforeDate, afterDate: afterDate);
  @override
  Future<List<ScheduleConflict>> checkPlan(ScheduleProposal plan) => _scheduling.checkPlan(plan);
  @override
  Future<OperationReceiptInfo> applyPlan(ScheduleProposal plan) => _scheduling.applyPlan(plan);
  @override
  Future<EvidenceSubmissionResult> submitEvidence(EvidenceSubmission submission) => _evidence.submitEvidence(submission);
  @override
  Future<Evidence> correctEvidence(EvidenceCorrection correction) => _evidence.correctEvidence(correction);
  @override
  Future<void> skipOptionalEvidence(String missionId) => _evidence.skipOptionalEvidence(missionId);
  @override
  Future<int> reconcileEvidenceDeadlines() => _evidence.reconcileEvidenceDeadlines();
  @override
  Future<List<MissionDetail>> findPendingEvidence() => _evidence.findPendingEvidence();
  @override
  Future<Set<String>> referencedAttachmentKeys() => _evidence.referencedAttachmentKeys();
  @override
  Future<List<String>> reconcileScheduledMissions() => _scheduling.reconcileScheduledMissions();
  @override
  Future<List<String>> reconcileScheduledEnds() => _scheduling.reconcileScheduledEnds();
  @override
  Future<ExecutionEvent> execute(ExecutionCommand command) => _execution.execute(command);
  @override
  Future<OperationReceiptInfo> completeHistory(HistoricalCompletion request) => _execution.completeHistory(request);
  @override
  Future<List<MissionDetail>> findActive() => _queries.findActive();
  @override
  Future<List<MissionDetail>> findFinished() => _queries.findFinished();
  @override
  Future<List<MissionHistoryFacts>> findFinishedFacts() => _queries.findFinishedFacts();
  @override
  Future<List<MissionHistoryFacts>> findActivityWeekFacts({required DateTime now}) =>
      _queries.findActivityWeekFacts(now: now);
  @override
  Future<MissionPageData> findFinishedPage({required int limit, required int offset}) =>
      _queries.findFinishedPage(limit: limit, offset: offset);
  @override
  Future<MissionPageData> findCancelledPage({required int limit, required int offset}) =>
      _queries.findCancelledPage(limit: limit, offset: offset);
  @override
  Future<List<MissionDetail>> findCancelled() => _queries.findCancelled();
  @override
  Future<List<MissionDetail>> findAllDetails() => _queries.findAllDetails();
  @override
  Future<void> edit({required MissionDetail original, required MissionEditInput input}) =>
      _commands.edit(original: original, input: input);
  @override
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId) => _queries.findOperationReceipt(operationId);
  @override
  Future<void> cancel(String missionId, {String? operationId}) => _commands.cancel(missionId, operationId: operationId);
  @override
  Future<MissionDetail?> findDetail(String missionId) => _queries.findDetail(missionId);
  @override
  Future<List<ScheduledMission>> findScheduledOn(String scheduledDate) => _queries.findScheduledOn(scheduledDate);
  @override
  Future<void> create({
    required Mission mission,
    required MissionScheduleRevision initialSchedule,
    required ExecutionPlan executionPlan,
  }) => _commands.create(mission: mission, initialSchedule: initialSchedule, executionPlan: executionPlan);
}
String _planFingerprint(ScheduleProposal plan) {
  final values = [
    for (final item in plan.items)
      {
        'itemId': item.id,
        'missionId': item.missionId,
        'kind': item.kind.name.toUpperCase(),
        'title': item.title,
        if (item.isUpdate) ...{
          'updatedObjective': item.updatedObjective,
          'updatedSteps': item.updatedContent?.steps,
          'updatedNotes': item.updatedContent?.notes,
        },
        if (item.isSkip) 'skipReason': item.skipReason,
        'date': item.schedule.scheduledDate,
        'timeZone': item.schedule.timeZone,
        'timePolicy': item.schedule.timePolicy.name,
        'minutes': item.schedule.plannedDurationMinutes,
        'start': item.schedule.fixedStartAt?.millisecondsSinceEpoch,
        'deadline': item.schedule.evidenceDeadlineAt?.millisecondsSinceEpoch,
        if (item.creation != null) ...{
          'objective': item.creation!.plan.objective,
          'steps': item.creation!.plan.steps,
          'notes': item.creation!.plan.notes,
          'policy': item.creation!.mission.verificationPolicy.name,
          'criteria': item.creation!.plan.verificationCriteria,
          'goalId': item.creation!.mission.goalId,
          'goalNodeId': item.creation!.mission.goalNodeId,
          'description': item.creation!.mission.description,
          'location': item.creation!.mission.location,
          'why': item.creation!.mission.why,
        },
        if (item.original != null) ...{
          'beforeSchedule': item.original!.schedule.id,
          'beforeLocation': item.original!.mission.location,
          'beforeMissionUpdatedAt': item.original!.mission.updatedAt.millisecondsSinceEpoch,
          'beforePlanUpdatedAt': item.original!.executionPlan.updatedAt.millisecondsSinceEpoch,
        },
      },
  ];
  return sha256.convert(utf8.encode(jsonEncode(values))).toString();
}
/// 文本三态解析：保留原值、清空，或写入 trim 后的非空值（空串按清空）。
String? _resolveEditText(EditValue<String> editValue, String? originalValue) => switch (editValue) {
  KeepValue<String>() => originalValue,
  ClearValue<String>() => null,
  SetValue<String>(:final value) => _trimmedOrNull(value),
};
String? _trimmedOrNull(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}
/// 归属三态解析：清空即独立任务（两个编号都为 null）。
MissionOwnership _resolveEditOwnership(EditValue<MissionOwnership> editValue, MissionOwnership originalValue) =>
    switch (editValue) {
      KeepValue<MissionOwnership>() => originalValue,
      ClearValue<MissionOwnership>() => const MissionOwnership(),
      SetValue<MissionOwnership>(:final value) => value,
    };
/// 地点三态解析：写入时统一走 normalizeMissionLocation，空白视为清空。
String? _resolveEditLocation(EditValue<String> editValue, String? originalValue) => switch (editValue) {
  KeepValue<String>() => originalValue,
  ClearValue<String>() => null,
  SetValue<String>(:final value) => normalizeMissionLocation(value),
};
/// 材料截止三态解析：统一转为 UTC；自选/可选策略通常为 null。
DateTime? _resolveEditDeadline(EditValue<DateTime> editValue, DateTime? originalValue) => switch (editValue) {
  KeepValue<DateTime>() => originalValue,
  ClearValue<DateTime>() => null,
  SetValue<DateTime>(:final value) => value.toUtc(),
};
/// 一次编辑实际会写入的业务值，是标准化（trim、文本三态、内容三态）的唯一出口。
class _ResolvedMissionEdit {
  const _ResolvedMissionEdit({
    required this.title,
    required this.objective,
    required this.steps,
    required this.notes,
    required this.verificationPolicy,
    required this.verificationCriteria,
    required this.ownership,
    required this.description,
    required this.location,
    required this.why,
  });
  final String title;
  final String objective;
  final List<String> steps;
  final String? notes;
  final VerificationPolicy verificationPolicy;
  final String? verificationCriteria;
  final MissionOwnership ownership;
  final String? description;
  final String? location;
  final String? why;
}

/// 内容三态：content 为 null 表示保留原方案；提交了新内容时 notes 的 null 就是清空。
_ResolvedMissionEdit _resolveMissionEdit(MissionDetail original, MissionEditInput input) => _ResolvedMissionEdit(
  title: input.title.trim(),
  objective: input.objective.trim(),
  steps: input.content == null ? original.executionPlan.steps : input.content!.steps,
  notes: input.content == null ? original.executionPlan.notes : _trimmedOrNull(input.content!.notes),
  verificationPolicy: input.verificationPolicy ?? original.mission.verificationPolicy,
  verificationCriteria: _resolveEditText(input.verificationCriteria, original.executionPlan.verificationCriteria),
  ownership: _resolveEditOwnership(input.ownership, original.mission.ownership),
  description: _resolveEditText(input.description, original.mission.description),
  location: _resolveEditLocation(input.location, original.mission.location),
  why: _resolveEditText(input.why, original.mission.why),
);

/// 编辑请求的唯一幂等指纹；与写入共用 [_resolveMissionEdit]，避免指纹和落库对“清空备注”理解不一致。
String _editFingerprint(MissionDetail original, MissionEditInput input, MissionScheduleRevision schedule) {
  final resolved = _resolveMissionEdit(original, input);
  final values = {
    'missionId': original.mission.id,
    'originalScheduleId': original.schedule.id,
    'originalMissionUpdatedAt': original.mission.updatedAt.toUtc().toIso8601String(),
    'originalPlanUpdatedAt': original.executionPlan.updatedAt.toUtc().toIso8601String(),
    'title': resolved.title,
    'objective': resolved.objective,
    'schedule': {
      'date': schedule.scheduledDate,
      'timeZone': schedule.timeZone,
      'minutes': schedule.plannedDurationMinutes,
      'timePolicy': schedule.timePolicy.name,
      'fixedStartAt': schedule.fixedStartAt?.toUtc().toIso8601String(),
      'evidenceDeadlineAt': schedule.evidenceDeadlineAt?.toUtc().toIso8601String(),
    },
    'steps': resolved.steps,
    'notes': resolved.notes,
    'verificationPolicy': resolved.verificationPolicy.name,
    'verificationCriteria': resolved.verificationCriteria,
    'ownership': {'goalId': resolved.ownership.goalId, 'goalNodeId': resolved.ownership.goalNodeId},
    'description': resolved.description,
    'location': resolved.location,
    'why': resolved.why,
  };
  return sha256.convert(utf8.encode(jsonEncode(values))).toString();
}
UserExecutionReport userReportFromRow(UserExecutionReportRow r) => UserExecutionReport(
  id: r.id,
  missionId: r.missionId,
  occurrenceDate: r.occurrenceDate,
  timeZoneId: r.timeZoneId,
  basis: r.basis,
  actualStart: r.actualStart == null ? null : DateTime.fromMillisecondsSinceEpoch(r.actualStart!, isUtc: true),
  actualEnd: r.actualEnd == null ? null : DateTime.fromMillisecondsSinceEpoch(r.actualEnd!, isUtc: true),
  reportedAt: DateTime.fromMillisecondsSinceEpoch(r.reportedAt, isUtc: true),
  supersedesId: r.supersedesId,
);