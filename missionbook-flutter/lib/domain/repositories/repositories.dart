import '../entities/app_usage.dart';
import '../entities/execution_entities.dart';
import '../entities/goal_entities.dart';
import '../entities/mission_entities.dart';
import '../entities/record_entities.dart';

/// 本机应用使用日志的只读聚合入口；原始明细不进入业务数据库。
abstract interface class AppUsageRepository {
  bool get supported;

  Future<AppUsageResult> query(AppUsageQuery query);

  Future<void> clear();
}

/// 约定目标及其节点需要哪些存取操作；业务层不需要认识 SQL 或 Drift 的类型。
abstract interface class GoalRepository {
  Future<void> create(Goal goal); // 保存准备好的目标；相同编号和内容重试不重复插入。
  Future<List<Goal>> findAll(); // 默认不含放弃的目标，按创建时间从新到旧排列。
  Future<List<Goal>> findDropped(); // 放弃目标只从明确的筛选入口读取。
  Future<Goal?> findById(String id); // 查不到时返回 null，由页面显示明确提示。
  Future<void> updateGoal(
    Goal expected, {
    required String title,
    String? description,
    String? why,
    int? desireLevel,
    bool updateDesire = false,
    String? operationId,
  });
  Future<void> setGoalStatus(Goal expected, GoalStatus status);
  Future<void> importOutline(GoalOutlineCreation request); // 目标与完整节点树一次提交。

  // 目标与它的大纲由同一个仓储维护，页面通过 GoalService 调用这些操作。
  Future<List<GoalNode>> findNodes(String goalId); // 包含归档项，供树展示、恢复和同级调序使用。
  Future<GoalNode?> findNodeById(String id); // 用固定编号确认上次创建是否已保存。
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

/// 记忆维护独立于生活记录，页面与 AI 通过 MemoryService 共用此事务入口。
abstract interface class MemoryRepository {
  /// 更正、墓碑与已到期条目的事实版本；使用统计与新增不会使旧回答失效。
  Future<String> contextRevision();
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

/// 批量存储提供的候选查询；简单测试仓储可继续使用原有详情接口。
abstract interface class MissionQueryRepository {
  /// 按编号批量装配任务事实，缺失对象不返回。
  Future<List<MissionDetail>> findDetailsByIds(List<String> ids);

  /// 累计统计的轻量事实：只返回任务、最新排期、执行事件与用户报告。
  Future<List<MissionHistoryFacts>> findFinishedFacts();

  /// 近七个上海日历日可能产生结束事实的轻量事实；有界于活跃窗口。
  Future<List<MissionHistoryFacts>> findActivityWeekFacts({
    required DateTime now,
  });

  /// 已结束记录的一页，按有效发生日期、最后事件时刻和编号排序。
  Future<MissionPageData> findFinishedPage({
    required int limit,
    required int offset,
  });

  /// 取消记录的一页，按取消时刻倒序；与执行历史分开。
  Future<MissionPageData> findCancelledPage({
    required int limit,
    required int offset,
  });
  Future<PlannedMissionSnapshot> findPlannedSnapshot();
  Future<List<MissionDetail>> findReminderCandidates();

  /// 有直接任务且全部直接任务都报告完成的目标节点。
  Future<Set<String>> findFullyCompletedGoalNodeIds(String goalId);
  Future<OperationReceiptInfo?> findOperationReceipt(String operationId);
}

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

/// 独立记录的内容与归属入口；任务材料保存自己的快照。
/// 执行报告由任务命令保存，长期记忆由 MemoryRepository 保存。
abstract interface class RecordRepository {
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

  /// 页面和助手共用有界记录投影，正文可按需分段。
  Future<RecordPage> readRecords({
    String? id,
    String? goalId,
    String? nodeId,
    String? missionId,
    String? date,
    int offset = 0,
    bool content = false,
    int contentOffset = 0,
  });

  Future<RecordDraft> readDraft(String id);

  /// 对照编辑时读取的正文更正；并发变化拒绝覆盖。
  Future<void> updateRecordContent(
    String id,
    String? expectedContent,
    String? content,
  );
  Future<Map<String, Object?>> analysis(AnalysisScope scope, String id);
  Future<Map<String, Object?>> associationChoices(
    String kind, {
    String search = '',
    int offset = 0,
  });
}
