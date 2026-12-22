import '../entities/app_usage.dart';
import '../entities/execution_entities.dart';
import '../entities/goal_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/record_entities.dart';

/// 只在任务事务内生成，重放回执不会再次产生附件清理或刷新。
typedef MaintenanceCommit = ({
  Map<String, Object?> result,
  Set<String> attachmentKeys,
  bool replayed,
});

typedef PlanUndo = ({
  List<MissionDetail> remove,
  Map<MissionDetail, MissionEditInput> edits,
  List<MissionCreation> restore,
  bool partial,
});

/// 本机应用使用日志的只读聚合入口；原始明细不进入业务数据库。
abstract interface class AppUsageRepository {
  bool get supported;

  Future<AppUsageResult> query(AppUsageQuery query);

  Future<void> clear();
}

/// 约定目标及其节点需要哪些存取操作；业务层不需要认识 SQL 或 Drift 的类型。
abstract interface class GoalReader {
  Future<List<Goal>> findGoals({GoalFilter filter = GoalFilter.current});
  Future<Goal?> findById(String id);
  Future<bool> matchesOutline(GoalOutlineCreation request);
  Future<List<GoalNode>> findNodes(String goalId);
  Future<GoalNode?> findNodeById(String id);
}

abstract interface class GoalRepository implements GoalReader {
  Future<void> create(Goal goal); // 保存准备好的目标；相同编号和内容重试不重复插入。
  Future<void> updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    bool updateDesire = false,
    String? operationId,
  });
  Future<void> deleteGoal(Goal expected);
  Future<GoalMaintenanceProposal> prepareGoalMaintenance(
    String goalId,
    GoalMaintenanceAction action,
    DateTime now,
  );
  Future<MaintenanceCommit> applyGoalMaintenance(
    GoalMaintenanceProposal proposal,
    String operationId,
    DateTime now,
  );
  Future<void> setGoalStatus(Goal expected, GoalStatus status);
  Future<void> importOutline(GoalOutlineCreation request); // 目标与完整节点树一次提交。

  Future<void> createNode(GoalNodeCreation request); // 事务内校验父节点并分配同级顺序。
  Future<void> updateNode(
    GoalNode expected, { // 页面读到的原记录，用来发现其他入口已经修改的内容。
    required String title,
    String? description,
    String? operationId,
  });
  Future<void> reorderNodes({
    required String goalId,
    required String? parentNodeId,
    required List<String> expectedIds, // 页面操作前的全部同级编号，包含归档项。
    required List<String> orderedIds, // 希望保存的新顺序，成员必须与原顺序相同。
  });
  Future<void> setNodeArchived(
    String id, {
    required bool archived,
  }); // 整棵子树一起归档或恢复。
}

/// 独立暂存存储的边界；正式业务查询不会读取这里的数据。
abstract interface class GoalImportStage {
  Future<void> begin(String jobId, String goalId);
  Future<void> append(String jobId, List<GoalImportEntry> entries);
  Future<void> setRoot(String jobId, Map<String, Object?> root);
  Future<Map<String, Object?>?> pending();
  Future<List<GoalImportEntry>> entries(
    String jobId,
    String kind, {
    int offset = 0,
    int limit = 50,
  });
  Future<void> resolveBatch(String jobId, List<GoalImportEntry> entries);
  Future<void> seal(String jobId, Map<String, Object?> summary);
  Future<void> assertReady(String jobId, String hash);
  Future<void> discard(String jobId);
  Future<void> close();
}

abstract interface class GoalPackageRepository {
  Future<GoalImportResult?> receipt(
    String schema,
    String packageId,
    String hash,
  );
  Future<String?> duplicateContent(String schema, String hash);
  Future<void> review(
    GoalImportStage stage,
    GoalImportPreview preview,
    GoalImportOptions options,
  );
  Future<GoalImportResult> importPackage(
    GoalImportStage stage,
    GoalImportPreview preview,
    GoalImportOptions options,
    GoalImportCancellation cancellation,
  );
}

const memoryVersionFields = [
  'id',
  'layer',
  'topic_id',
  'content',
  'certainty',
  'importance',
  'created_at',
  'updated_at',
  'expires_at',
  'forgotten',
  'user_edited',
  'source_kind',
  'source_ref',
  'goal_id',
];

/// 应用内直接确认的一次清理，绑定本次操作及完整选择。不会生成虚假的规划聊天消息。
typedef MemoryReview = ({
  String sessionId,
  String operationId,
  String selectionId,
  List<String> itemIds,
});

/// 记忆维护独立于生活记录，页面与 AI 共用此事务入口。
abstract interface class MemoryRepository {
  /// 更正、墓碑与已到期条目的事实版本；使用统计与新增不会使旧回答失效。
  Future<String> contextRevision();

  /// 查询快照还需要感知新增条目，避免将旧空结果当成当前事实。
  Future<String> selectionRevision();
  Future<Map<String, Object?>> queryMemory({
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool includeSourceText = true,
    bool includeExpired = false,
    String? layer,
    String? certainty,
    int? candidateLimit,
  });
  Future<Map<String, Object?>> saveMemory(
    Map<String, Object?> entry, {
    bool userEdited = false,
    bool explicitCorrection = false,
    String? operationId,
  });
  Future<void> forgetMemory(String id, {String? operationId});
  Future<Map<String, Object?>> selectMemory({
    required String sessionId,
    required String selectionId,
    String? goalId,
    String? search,
    int offset = 0,
    int limit = 20,
    bool fullContent = false,
    String? layer,
  });
  Future<Map<String, Object?>> previewForget({
    required String sessionId,
    required String selectionId,
    required List<String> itemIds,
  });

  /// 读取选择清单固定的条目版本快照；清单不存在、不属于当前会话或编号无效时返回 null。
  Future<Map<String, Object?>?> selectionItemVersion({
    required String sessionId,
    required String selectionId,
    required String itemId,
  });
  Future<Map<String, Object?>> forgetSelection({
    required String sessionId,
    required String sourceMessageId,
    MemoryReview? review,
    required String selectionId,
    required List<String> itemIds,
    required String operationId,
  });
  Future<Map<String, Object?>> memoryOperation({
    required String sessionId,
    required String operationId,
    int offset = 0,
  });
  Future<Map<String, Object?>> reflectionInput();
  Future<Map<String, Object?>> applyReflection(
    List<Map<String, Object?>> actions, {
    String? operationId,
  });
  Future<void> recordUsage({required List<String> ids, required bool injected});
  Future<List<Map<String, Object?>>> memoryEpisodes({
    String? goalId,
    String? search,
    int limit = 20,
  });
  Future<List<Map<String, Object?>>> memoryProcedures({
    String? goalId,
    String? search,
    int limit = 20,
  });
}

/// 任务查询只读取已提交事实，补算由应用服务显式触发。
abstract interface class MissionReader {
  /// 按编号批量装配任务事实，缺失对象不返回。
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids);

  /// 同一只读快照中的累计、近七日和最近记录。
  Future<MissionStatistics> findActivitySummary(DateTime now);

  /// 已结束记录的一页，按有效发生日期、最后事件时刻和编号排序。
  Future<MissionPageData> findFinishedPage({int limit = 30, int offset = 0});

  /// 取消记录的一页，按取消时刻倒序；与执行历史分开。
  Future<MissionPageData> findCancelledPage({int limit = 30, int offset = 0});
  Future<PlannedMissionSnapshot> findPlannedSnapshot();
  Future<List<MissionDetail>> findReminderCandidates();

  /// 各目标有效节点总数，以及有直接任务且全部报告完成的节点数。
  Future<Map<String, ({int total, int completed})>> findGoalCoverage(
    List<String> goalIds,
  );
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId);

  /// 已知稳定计划编号时，仅在指定会话下查找它的调用回执。
  Future<String?> findPlanCallId(String sessionId, OperationReceiptInfo plan);

  Future<List<MissionGoalChoices>> findGoalChoices();

  Future<MissionOwnershipInfo?> findOwnershipInfo(MissionOwnership ownership);

  Future<PlanningBasis> readPlanningBasis(
    String goalId,
    String? nodeId,
    List<String> reviewIds,
    Map<String, int> versions,
  );

  Future<List<MissionDetail>> findForGoal(String goalId);

  /// 跨日的执行中/暂停/待确认任务，供当前任务入口恢复；执行中优先。
  Future<List<MissionDetail>> findActive();

  /// 已过当地计划日、仍未开始的自选任务数量与去重原日期；不写库。
  Future<OverdueMissionSummary> findOverdueSummary({required DateTime now});

  /// 分批读取逾期待重新安排的自选任务，按原计划日期升序、编号升序稳定排序。
  Future<OverdueMissionPage> findOverdueFlexible({
    required DateTime now,
    int limit = 30,
    int offset = 0,
  });

  Future<List<MissionDetail>> findAllDetails();

  /// 按唯一编号读取任务、最大版本号的排期和执行方案；包含已取消任务。
  Future<MissionDetail?> findDetail(String missionId);

  /// 查询所选计划日期的任务，每个任务只返回最大版本号的当前排期。
  Future<List<ScheduledMission>> findScheduledOn(String scheduledDate);

  /// 单条与批量取消、物理删除、撤销执行共用的事务入口。
  Future<MissionMaintenanceProposal> prepareMaintenance({
    required MissionMaintenanceAction action,
    List<String>? ids,
    String? goalId,
    String? beforeDate,
    String? phase,
  });
  Future<List<Map<String, Object?>>> executionArchives(String missionId);

  /// 在一致快照内读取截止日期之前（可选起始日期起）的目标任务，超过上限时拒绝。
  Future<List<MissionDetail>> findHistoryScope(
    String goalId,
    String beforeDate, {
    String? afterDate,
  });
  Future<List<MissionDetail>> findPendingEvidence();
}

abstract interface class MissionRepository
    implements MissionReader, MissionEvidenceRepository {
  /// 固定身份的动作意图；取得写权限后重读、校验并原子追加必要事实。
  Future<ExecutionEvent> execute(ExecutionCommand command);

  /// 在同一事务中重读并检查可编辑性、旧快照，再按 [MissionEditInput] 更新任务、方案与排期。
  Future<void> edit({
    required MissionDetail original,
    required MissionEditInput input,
  });

  /// 在写事务中重读任务并取消，只修改 cancelledAt 和 updatedAt。
  Future<void> cancel(String missionId, {String? operationId});

  /// 在同一个事务中创建任务、初始排期与执行方案。
  Future<void> create(MissionCreation request);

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

  /// 用户现在补做的原子命令：保留旧排期，改为今天自选并真实 START。
  /// 事务重读快照并校验新截止；重复 commandId 确认原事件，不重复改期。
  Future<ExecutionEvent> startMakeup(
    MissionDetail original,
    String commandId, {
    DateTime? evidenceDeadlineAt,
  });

  Future<MaintenanceCommit> undoPlan(
    String operationId,
    String fingerprint,
    List<String> ids,
    PlanUndo Function(Map<String, MissionDetail> current) prepare,
  );

  Future<MaintenanceCommit> applyMaintenance(
    MissionMaintenanceProposal proposal,
    String operationId,
  );

  /// 计划预览只读；提交必须在写事务内复查冲突并原子保存所有条目和回执。
  Future<List<ScheduleConflict>> checkPlan(ScheduleProposal plan);
  Future<OperationReceiptInfo> applyPlan(ScheduleProposal plan);

  Future<OperationReceiptInfo> completeHistory(HistoricalCompletion request);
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

  Future<Set<String>> referencedAttachmentKeys();

  /// 关联既有记录也复用材料提交规则；任何阶段可保留材料，超时事实不被覆盖。
  Future<EvidenceSubmissionResult> attachRecordEvidence(
    String recordId,
    String missionId, {
    EvidenceDraft? expected,
    String? operationId,
  });
}

/// 独立记录的内容与归属入口；任务材料保存自己的快照。
/// 执行报告由任务命令保存，长期记忆由 MemoryRepository 保存。
abstract interface class RecordRepository implements RecordReader {
  /// 删除来源记录；已经提交的任务材料继续保留。
  Future<void> deleteRecord(String id);

  /// 同一草稿编号幂等保存；关联任务时与材料引用在同一事务提交。
  Future<void> saveRecord(
    RecordDraft draft, {
    String? goalId,
    String? nodeId,
    String? missionId,
  });

  /// 显式修改记录归属，不涉及任务引用。
  Future<void> updateOwnership(
    String id, {
    String? goalId,
    String? nodeId,
    String? operationId,
  });

  /// 对照编辑时读取的正文更正；并发变化拒绝覆盖。
  Future<void> updateRecordContent(
    String id,
    String? expectedContent,
    String? content,
  );
}

/// 页面和助手只能通过此接口查询记录，写入由 RecordService 协调。
abstract interface class RecordReader {
  /// 页面和助手共用有界记录投影，正文可按需分段。
  Future<RecordPage> readRecords({
    String? id,
    String? goalId,
    String? nodeId,
    String? missionId,
    String? date,
    int offset = 0,
    int limit = 20,
    bool content = false,
    int contentOffset = 0,
  });

  Future<RecordDraft> readDraft(String id);

  Future<Map<String, Object?>> analysis(AnalysisScope scope, String id);
  Future<Map<String, Object?>> associationChoices(
    String kind, {
    String search = '',
    int offset = 0,
  });
}
