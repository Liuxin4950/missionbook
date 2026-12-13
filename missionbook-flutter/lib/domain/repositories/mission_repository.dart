import '../entities/record_entities.dart';
import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/operation_receipt.dart';

/// 应用持有的任务仓储：统一任务查询、命令、材料与调度维护契约，查询不隐含维护写入。
abstract interface class MissionRepository
    implements MissionEvidenceRepository {
  Future<List<MissionGoalChoices>> findGoalChoices();

  Future<MissionOwnershipInfo?> findOwnershipInfo(MissionOwnership ownership);

  Future<List<MissionDetail>> findForGoal(String goalId);

  /// 跨日的执行中/暂停/待确认任务，供当前任务入口恢复；执行中优先。
  Future<List<MissionDetail>> findActive();

  /// 所有已结束记录，按 END 时间倒序，复用相同事实查询。
  Future<List<MissionDetail>> findFinished();

  /// 取消记录单独列出，不冒充执行历史；按取消时刻倒序。
  Future<List<MissionDetail>> findCancelled();

  Future<List<MissionDetail>> findAllDetails();

  /// 按唯一编号读取任务、最大版本号的排期和执行方案；包含已取消任务。
  Future<MissionDetail?> findDetail(String missionId);

  /// 查询所选计划日期的任务，每个任务只返回最大版本号的当前排期。
  Future<List<ScheduledMission>> findScheduledOn(String scheduledDate);

  /// 固定身份的动作意图；取得写权限后重读、校验并原子追加必要事实。
  Future<ExecutionEvent> execute(ExecutionCommand command);

  /// 在同一事务中重读并检查可编辑性、旧快照，再更新任务信息与排期。
  Future<void> edit({
    required MissionDetail original,
    required String title,
    required String objective,
    required MissionScheduleRevision schedule,
    ExecutionPlanContent? content,
    VerificationPolicy? verificationPolicy,
    String? verificationCriteria,
    MissionOwnership? ownership,
    String? description,
    String? why,
    bool updateContext = false,
    String? location,
    bool updateLocation = false,
    String? operationId,
  });

  /// 在写事务中重读任务并取消，只修改 cancelledAt 和 updatedAt。
  Future<void> cancel(String missionId, {String? operationId});

  /// 在同一个事务中创建任务、初始排期与执行方案。
  Future<void> create({
    required Mission mission,
    required MissionScheduleRevision initialSchedule,
    required ExecutionPlan executionPlan,
  });

  /// 原子追加用户时间声明和必要的 END；重复编号只确认同一请求。
  Future<void> reportExecution(
    UserExecutionReport report, {
    required int expectedSequence,
    required String scheduleId,
    UserReportedResult? result,
    bool? submitOptionalEvidence,
  });

  /// 重读固定日程，先停止到期执行，再开始到点任务；已有 RUNNING 时保留它。
  Future<List<String>> reconcileScheduledMissions();

  /// 用户动作前单独结算到期执行；成功停止的事实不随旧命令失败回滚。
  Future<List<String>> reconcileScheduledEnds();
}

/// 任务仓储的材料命令与查询契约。
abstract interface class MissionEvidenceRepository {
  /// 稳定批次身份、事务重读、整批原子保存；已超时返回已提交的超时结果。
  Future<EvidenceSubmissionResult> submitEvidence(
    EvidenceSubmission submission,
  );

  Future<Evidence> correctEvidence(EvidenceCorrection correction);

  Future<void> skipOptionalEvidence(String missionId);

  Future<int> reconcileEvidenceDeadlines();

  Future<List<MissionDetail>> findPendingEvidence();

  Future<Set<String>> referencedAttachmentKeys();

  /// 关联既有记录也复用材料提交规则；任何阶段可保留材料，超时事实不被覆盖。
  Future<EvidenceSubmissionResult> attachRecordEvidence(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
    String? operationId,
  });
}

/// 用户现在补做的原子命令：保留旧排期，改为今天自选并真实 START。
abstract interface class MissionMakeupRepository {
  /// 事务重读快照并校验新截止；重复 commandId 确认原事件，不重复改期。
  Future<ExecutionEvent> startMakeup(
    MissionDetail original,
    String commandId, {
    DateTime? evidenceDeadlineAt,
  });
}

/// 单条与批量取消、物理删除、撤销执行共用的事务入口。
abstract interface class MissionMaintenanceRepository {
  Future<MissionMaintenanceProposal> prepareMaintenance({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  });
  Future<Map<String, Object?>> applyMaintenance(
    MissionMaintenanceProposal proposal,
    String operationId,
  );
  Future<List<Map<String, Object?>>> executionArchives(String missionId);
}

/// 计划预览只读；提交必须在写事务内复查冲突并原子保存所有条目和回执。
abstract interface class ScheduleProposalRepository {
  Future<List<ScheduleConflict>> checkPlan(ScheduleProposal plan);
  Future<OperationReceiptInfo> applyPlan(ScheduleProposal plan);
}

/// 用户补记历史完成的写入能力；与任务通用仓储分开，避免查询接口承担批量补记。
abstract interface class HistoricalCompletionRepository {
  /// 在一致快照内读取截止日期之前（可选起始日期起）的目标任务，超过上限时拒绝。
  Future<List<MissionDetail>> findHistoryScope(
    String goalId,
    String beforeDate, {
    String? afterDate,
  });
  Future<OperationReceiptInfo> completeHistory(HistoricalCompletion request);
}
