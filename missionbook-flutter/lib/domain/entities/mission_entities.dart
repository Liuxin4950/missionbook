export '../calendar_date.dart' show validateScheduledDate;
import '../rules/execution_event_rules.dart';
import '../rules/mission_history_summary_rules.dart';
import 'execution_entities.dart';
import 'goal_entities.dart';
import 'record_entities.dart';

/// MissionPhase 意为“任务阶段”，是根据事实计算出的结果，不保存为表字段。
///
/// 完整阶段由 deriveMissionPhase 推导（生产入口：MissionDetail.phase 与
/// 仓储 findDetail），需要执行事件、失败记录、正式材料和最新排期全部事实。
/// derivePreEndMissionPhase 只计算用户报告前阶段，是测试/教学用的限定入口，
/// 不能用于完整任务查询；结束后的两个阶段要结合报告、正式材料及失败记录判断。
enum MissionPhase {
  notStarted, // 待开始：没有执行事件，也没有取消。
  running, // 执行中：最近一次开始或继续之后没有暂停、结束。
  paused, // 已暂停：最近一次执行切换为暂停；延长额度不会恢复执行。
  reportPending, // 已到点停止计时，尚未确认完成情况。
  evidencePending, // 待补材料：执行已结束并需材料，尚无提交、跳过或超时事实。
  closed, // 已结束：直接结束，或材料流程已按规则处理完；不表示AI验证通过。
  cancelled; // 已取消：开始前记录了取消事实，不能同时有执行事件。

  bool get opensExecution =>
      this == running || this == paused || this == reportPending;
}

/// 用枚举列出合法策略，避免在业务代码中随意拼写字符串。
enum VerificationPolicy {
  selfReport('SELF_REPORT'),
  optionalEvidence('OPTIONAL_EVIDENCE'),
  requiredEvidence('REQUIRED_EVIDENCE');

  const VerificationPolicy(this.code);
  final String code;

  static VerificationPolicy fromCode(Object? code) => values.firstWhere(
    (policy) => policy.code == code,
    orElse: () => throw FormatException('未知材料策略：$code'),
  );
}

/// 当前只开放“再次尝试”：新任务关联来源，原任务的执行历史保持不变。
enum MissionRelationType { retry }

/// 【业务实体】一个任务的基本信息，由 missions 表保存。
///
/// 本类表达业务含义，不定义数据库列；例如策略用枚举，时间用 DateTime。
/// 表结构在 data/local/tables/missions.dart，存储类型由仓储负责转换。
class Mission {
  // 构造函数
  const Mission({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.location,
    this.why,
    this.cancelledAt,
    this.evidenceWaivedAt,
    this.sourceMissionId,
    this.relationType,
    this.goalId,
    this.goalNodeId,
    this.verificationPolicy = VerificationPolicy.selfReport,
  });

  /// 任务的唯一身份；排期和执行方案通过 missionId 引用它。
  // final 固定对象创建后的字段值；业务修改需要构造新对象并经过写入入口。
  final String id;

  /// 去除首尾空白后的行动名称，由创建入口校验为非空。
  final String title;

  /// 可选的任务说明，未填写时为 null。
  final String? description;

  /// 本次行动约定的地点；未记录为 null，不代表已验证实际到场。
  final String? location;

  /// 为什么安排本次行动，未填写时为 null。
  final String? why;

  /// 完成报告后的材料要求，不表示材料已经提交或通过验证。
  final VerificationPolicy verificationPolicy;

  /// 任务创建的 UTC 时刻，数据库统一保存为毫秒时间戳。
  final DateTime createdAt;

  /// 最近业务修改的 UTC 时刻，创建时与 createdAt 相同。
  final DateTime updatedAt;

  /// null 表示没有取消；有值表示实际取消时刻。
  final DateTime? cancelledAt;

  /// 先选择补交、后来主动放弃可选材料的真实时刻；未放弃为 null。
  final DateTime? evidenceWaivedAt;

  /// 来自哪次已结束或已取消的任务；普通新建为 null，创建后不可修改。
  final String? sourceMissionId;
  final MissionRelationType? relationType;

  final String? goalId; // 可空的目标编号；没有关联目标时为 null。
  final String? goalNodeId; // 可空的直接关联节点；不要求每个任务都绑定节点。
  MissionOwnership get ownership =>
      MissionOwnership(goalId: goalId, goalNodeId: goalNodeId);
}

/// 表单保存的一整份创建请求，失败重试时复用编号和内容，避免重复创建任务。
class MissionCreation {
  // 三条创建路径共用任务归属、首版排期和创建时刻。
  MissionCreation({
    required this.mission,
    required String scheduleId,
    required String planId,
    required String scheduledDate,
    required String timeZone,
    required int plannedDurationMinutes,
    TimePolicy timePolicy = TimePolicy.flexible,
    DateTime? fixedStartAt,
    DateTime? evidenceDeadlineAt,
    required String objective,
    required List<String> steps,
    String? verificationCriteria,
    String? notes,
  }) : schedule = MissionScheduleRevision(
         id: scheduleId,
         missionId: mission.id,
         revisionNumber: 1,
         scheduledDate: scheduledDate,
         timeZone: timeZone,
         timePolicy: timePolicy,
         fixedStartAt: fixedStartAt?.toUtc(),
         evidenceDeadlineAt: evidenceDeadlineAt?.toUtc(),
         plannedDurationMinutes: plannedDurationMinutes,
         changedAt: mission.createdAt,
       ),
       plan = ExecutionPlan(
         id: planId,
         missionId: mission.id,
         objective: objective,
         steps: steps,
         verificationCriteria: verificationCriteria,
         notes: notes,
         createdAt: mission.createdAt,
         updatedAt: mission.createdAt,
       );

  final Mission mission;
  final MissionScheduleRevision schedule;
  final ExecutionPlan plan;
}

/// 一次任务的归属选择；两个编号都为空时就是独立任务。
class MissionOwnership {
  const MissionOwnership({this.goalId, this.goalNodeId});
  final String? goalId; // 只选目标时，节点编号仍可为空。
  final String? goalNodeId; // 选择节点时，必须同时提供它所属的目标编号。

  void validate() {
    if ((goalId != null &&
            (goalId!.trim().isEmpty || goalId != goalId!.trim())) ||
        (goalNodeId != null &&
            (goalNodeId!.trim().isEmpty || goalNodeId != goalNodeId!.trim())) ||
        (goalNodeId != null && goalId == null)) {
      throw ArgumentError('任务归属无效：选择节点时必须同时选择所属目标');
    }
  }

  // 重写 ==，让两个归属对象按编号比较；不要求它们是同一个对象实例。
  @override
  bool operator ==(Object other) =>
      other is MissionOwnership &&
      other.goalId == goalId &&
      other.goalNodeId == goalNodeId;
  @override
  int get hashCode => Object.hash(goalId, goalNodeId);
}

/// 选择器读取的一个目标及其全部节点，不对应新的数据库表。
class MissionGoalChoices {
  const MissionGoalChoices({required this.goal, required this.nodes});
  final Goal goal;
  final List<GoalNode> nodes; // 包含归档项，已有任务仍需要显示原来的路径。

  MissionOwnershipInfo resolve(MissionOwnership ownership) {
    if (ownership.goalId != goal.id) throw StateError('任务与目标归属不一致');
    final byId = {for (final node in nodes) node.id: node};
    final reversed = <GoalNode>[];
    final visited = <String>{};
    var id = ownership.goalNodeId;
    while (id != null) {
      final node = byId[id];
      if (node == null || !visited.add(id)) throw StateError('任务关联的节点路径不完整');
      reversed.add(node);
      id = node.parentNodeId; // 从所选节点向上找父节点，最后反转为从根到叶的阅读顺序。
    }
    return MissionOwnershipInfo(goal: goal, path: reversed.reversed.toList());
  }
}

/// 任务详情读取到的目标名称和节点路径；名称变化不会改变任务保存的归属编号。
class MissionOwnershipInfo {
  const MissionOwnershipInfo({required this.goal, this.path = const []});
  final Goal goal;
  final List<GoalNode> path;
  bool get available =>
      goal.status == GoalStatus.active &&
      path.every((node) => node.archivedAt == null);
  String get label =>
      [goal.title, ...path.map((node) => node.title)].join(' / ');
}

/// 产品默认排期时区；表单、今天页、时间轴和助手上下文共用，避免各自写字面量。
const defaultScheduleTimeZone = 'Asia/Shanghai';

/// 单次计划时长与单次 EXTEND 的统一上限（分钟）；所有创建/编辑/批量入口共用。
const maxPlannedDurationMinutes = 1440;

/// 时间安排策略，决定任务是否指定固定开始时刻。
enum TimePolicy {
  flexible, // 自选时间：只安排日期，由用户决定当天何时开始
  fixed, // 固定时间：安排日期，同时指定开始时刻
}

/// 【业务实体】任务的一次完整排期，由 mission_schedule_revisions 表保存。
///
/// 修改时新增版本，保留旧版本。本类不是“任务＋排期”的查询组合；
/// 它只表达一条排期的业务内容，数据库列定义仍位于 data/local/tables/。
class MissionScheduleRevision {
  const MissionScheduleRevision({
    required this.id,
    required this.missionId,
    required this.revisionNumber,
    required this.scheduledDate,
    required this.timeZone,
    required this.plannedDurationMinutes,
    required this.changedAt,
    this.timePolicy = TimePolicy.flexible,
    this.fixedStartAt,
    this.evidenceDeadlineAt,
    this.changeReason,
  });

  /// 排期记录自身的唯一编号。
  /// 同一个任务的不同排期版本，各有不同的 id。
  final String id;

  /// 所属任务的编号，对应 Mission.id。
  /// 通过它知道这条排期属于哪个任务。
  final String missionId;

  /// 排期版本号：第一次为 1，每次有效修改后加 1。
  /// 同一任务中，版本号最大的记录就是当前排期。
  final int revisionNumber;

  /// 计划在哪一天做，格式为 YYYY-MM-DD，例如 2026-10-19。
  /// 表示下面 timeZone 所在时区的日期，不包含几点几分。
  final String scheduledDate;

  /// 这次排期采用的时区，例如 Asia/Shanghai（上海时区）。
  /// 用来解释计划日期，以及判断固定开始时间是否属于这一天。
  final String timeZone;

  /// 时间安排方式，默认是 flexible（自选时间）。
  final TimePolicy timePolicy;

  /// 固定开始时刻，约定使用 UTC DateTime。
  /// fixed 策略必须提供；flexible 策略必须为空。
  /// 这是计划开始时刻，实际开始时刻由执行事件记录。
  final DateTime? fixedStartAt;

  /// 计划投入多少分钟，例如 45 表示计划做 45 分钟。
  /// 必须是正整数；它不是已经执行的实际时长。
  final int plannedDurationMinutes;

  /// 强制提交材料的截止时刻，约定使用 UTC DateTime。
  /// 任务采用强制材料策略时必须提供；其他策略必须为空。
  /// 它限制材料提交，不会在到点时自动停止任务执行。
  final DateTime? evidenceDeadlineAt;

  /// 用户填写的改期原因，例如“下午有课，改到晚上”。
  /// 可以不填写；第一次创建排期时通常为空。
  final String? changeReason;

  /// 这条排期版本产生的时刻，约定使用 UTC DateTime。
  /// 第一次创建记录创建时刻，后续版本记录改期时刻。
  /// 它不是任务计划开始的时刻。
  final DateTime changedAt;
}

class PlannedMissionPoint {
  const PlannedMissionPoint({required this.start, required this.end});
  final DateTime start;
  final DateTime end;
}

/// 调度只读取最邻近候选窗口及真实运行占用，不装配所有未来任务的方案和材料。
class PlannedMissionSnapshot {
  const PlannedMissionSnapshot({
    required this.hasRunning,
    required this.candidates,
    this.refreshAfterExpiredCandidate = false,
    this.nextEndAt,
  });
  final bool hasRunning;
  final List<PlannedMissionPoint> candidates;
  final bool refreshAfterExpiredCandidate;
  final DateTime? nextEndAt; // 已开始固定日程的下一次停止时刻，包含加时。
}

/// 【查询组合】任务、当前排期及执行投影，供日期列表和实时标签读取。
///
/// 仓储查询 missions 与 mission_schedule_revisions 后，组合两个已有业务实体。
/// 它没有对应的独立数据库表，不额外保存一份任务；也不包含 Drift 行类型。
class ScheduledMission {
  const ScheduledMission({
    required this.mission,
    required this.schedule,
    this.phase = MissionPhase.notStarted,
    this.events = const [],
  });

  final Mission mission;
  final MissionScheduleRevision schedule;
  // 查询时从事件计算的投影，不是可写数据库状态。
  final MissionPhase phase;

  /// 同一次查询的执行事实，供列表实时显示 Focus；页面时钟不会写回事件。
  final List<ExecutionEvent> events;
}

/// 编辑期间原任务已变化；保留当前草稿，由用户重新读取后决定怎样修改。
class MissionEditConflict implements Exception {
  const MissionEditConflict(this.message);
  final String message;
}

/// 三态编辑值：保留原值、清空，或写入新值。
///
/// [KeepValue] 表示该字段本次不写库；[ClearValue] 写 null；[SetValue] 写具体值。
/// 文本字段的 [SetValue] 会先 trim，trim 后为空按清空处理。
sealed class EditValue<T> {
  const EditValue();
  factory EditValue.replace(T? value) =>
      value == null ? ClearValue<T>() : SetValue(value);

  T? resolve(T? original) => switch (this) {
    KeepValue<T>() => original,
    ClearValue<T>() => null,
    SetValue<T>(:final value) => value,
  };
  const factory EditValue.keep() = KeepValue<T>;
  const factory EditValue.clear() = ClearValue<T>;
  const factory EditValue.set(T value) = SetValue<T>;
}

final class KeepValue<T> extends EditValue<T> {
  const KeepValue();
}

final class ClearValue<T> extends EditValue<T> {
  const ClearValue();
}

final class SetValue<T> extends EditValue<T> {
  const SetValue(this.value);
  final T value;
}

/// 一份任务编辑请求：所有创建、表单、助手与同步的编辑都收敛到这一个请求。
///
/// [title]、[objective]、[scheduledDate]、[plannedDurationMinutes] 与 [timePolicy]
/// 为必填的完整值；其余字段用三态 [EditValue] 表达“保留/清空/写入”。
/// [content] 为 null 表示保留原执行方案；[verificationPolicy] 为 null 表示保留
/// 原策略与原材料截止，此时 [evidenceDeadlineAt] 必须为 [KeepValue]。
class MissionEditInput {
  const MissionEditInput({
    required this.title,
    required this.objective,
    required this.scheduledDate,
    required this.plannedDurationMinutes,
    required this.timePolicy,
    this.fixedStartAt,
    this.content,
    this.verificationPolicy,
    this.verificationCriteria = const KeepValue<String>(),
    this.ownership = const KeepValue<MissionOwnership>(),
    this.description = const KeepValue<String>(),
    this.location = const KeepValue<String>(),
    this.why = const KeepValue<String>(),
    this.evidenceDeadlineAt = const KeepValue<DateTime>(),
    this.operationId,
    this.requestDigest,
  });

  final String title;
  final String objective;
  final String scheduledDate;
  final int plannedDurationMinutes;
  final TimePolicy timePolicy;
  final DateTime? fixedStartAt; // flexible 时必须为 null
  final ExecutionPlanContent? content; // null = 保留原执行方案
  final VerificationPolicy? verificationPolicy; // null = 保留原策略与截止
  final EditValue<String> verificationCriteria;
  final EditValue<MissionOwnership> ownership;
  final EditValue<String> description;
  final EditValue<String> location;
  final EditValue<String> why;
  final EditValue<DateTime> evidenceDeadlineAt;
  final String? operationId;

  /// 外部工具的授权请求摘要。恢复时只能取得日志里的输入，不再持有旧任务。
  final String? requestDigest;
}

/// 【查询组合】一次任务详情查询的结果，供详情、执行和记录页共用。
/// 仓储在同一读事务中组装，没有对应的独立数据库表。
class MissionDetail implements ScheduledMission {
  MissionDetail({
    required this.mission, // 任务本身：编号、标题、取消时刻和验证策略。
    required this.schedule, // 最新排期：安排哪天、几点、计划多久。
    required this.executionPlan, // 行动方案：具体目标和步骤。
    List<ExecutionEvent> events = const [], // 完整执行记录：开始、暂停等；无记录时为空列表。
    List<FailureRecord> failures = const [], // 失败事实；没有失败记录时为空列表。
    List<Evidence> evidence = const [], // 同一快照内的全部正式材料；页面草稿不参与阶段计算。
    this.ownershipInfo, // 同次查询读取的目标名称与路径，独立任务为 null。
    List<UserExecutionReport> userReports = const [],
  }) : events = List.unmodifiable(events),
       failures = List.unmodifiable(failures),
       evidence = List.unmodifiable(evidence),
       userReports = List.unmodifiable(userReports),
       phase = deriveMissionPhase(
         mission,
         events,
         failures,
         evidence,
         schedule,
       );

  @override
  final Mission mission;
  @override
  final MissionScheduleRevision schedule;
  final ExecutionPlan executionPlan;
  // 仓储从同一次读事务取得完整时间线，不是某天或某页的片段。
  @override
  final List<ExecutionEvent> events;
  final List<FailureRecord> failures;
  final List<Evidence> evidence;
  final List<UserExecutionReport> userReports;
  late final UserExecutionReport? effectiveUserReport = effectiveUserReportOf(
    userReports,
  );

  late final String? effectiveOccurrenceDate = effectiveOccurrenceDateOf(
    schedule: schedule,
    events: events,
    report: effectiveUserReport,
  );

  // 默认只展示未被后续修正替代的材料；完整 evidence 保留供历史展开。
  late final List<Evidence> effectiveEvidence = _findEffectiveEvidence();

  List<Evidence> _findEffectiveEvidence() {
    final replaced = {
      for (final item in evidence)
        if (item.supersedesEvidenceId != null) item.supersedesEvidenceId!,
    };
    return List.unmodifiable(
      evidence.where((item) => !replaced.contains(item.id)),
    );
  }

  final MissionOwnershipInfo? ownershipInfo;
  // 没有事件时为0；开始命令用它检查页面是否过期，仓储再分配新序号1。
  int get lastSequence => events.isEmpty ? 0 : events.last.sequence;

  /// 由本次查询的排期和事件派生，当快照被替换时一并释放。
  late final ExecutionTimes Function(DateTime) timesAt = executionTimeAt(
    events,
    schedule,
  );

  // 时间线已在构造时校验。纯补记可只有 END，不能凭结束事实推断应用计时。
  bool get hasStarted => events.firstOrNull?.type == ExecutionEventType.start;
  ExecutionEvent? get endEvent =>
      events.lastOrNull?.type == ExecutionEventType.end ? events.last : null;

  /// 用户自报完成不代表已提交材料或验证通过。
  bool get endReportedCompleted =>
      endEvent?.userReportedResult == UserReportedResult.completed;
  ExecutionEvent? get completionReport =>
      endReportedCompleted ? endEvent : null;

  // 每份不可变快照只经唯一核心推导一次；查询到新事实时创建新快照，阶段不写回库。
  @override
  final MissionPhase phase;
}

/// “我的”页累计统计：只由已结束任务的轻量事实汇总，不保存为可写派生状态。
typedef MissionStatistics = ({
  int endedCount,
  int focusMinutes,
  int reportedMinutes,
  MissionActivityWeek week,
  List<RecentMission> recent,
});

typedef RecentMission = ({
  String id,
  String title,
  String date,
  DateTime endedAt,
  int focusMinutes,
});

/// 逾期待重新安排入口摘要：总数与最早三个去重的原计划日期。
class OverdueMissionSummary {
  const OverdueMissionSummary({
    required this.total,
    this.dates = const [],
    this.hasMoreDates = false,
  });

  final int total;
  final List<String> dates;
  final bool hasMoreDates;
}

/// 逾期待重新安排的自选任务一页；按原计划日期升序、编号升序稳定分页。
class OverdueMissionPage {
  const OverdueMissionPage({
    required this.items,
    required this.total,
    required this.offset,
  });

  final List<MissionDetail> items;
  final int total;
  final int offset;

  bool get hasMore => offset + items.length < total;
  int? get nextOffset => hasMore ? offset + items.length : null;
}

/// 历史或取消记录的一页；[total] 是同一筛选下的总数，用于页脚与“加载更多”边界。
class MissionPageData {
  const MissionPageData({
    required this.items,
    required this.total,
    required this.offset,
  });

  final List<MissionDetail> items;
  final int total;
  final int offset;

  bool get hasMore => offset + items.length < total;

  int? get nextOffset => hasMore ? offset + items.length : null;
}

enum MissionMaintenanceAction { cancel, delete, reset }

/// 用户看到的操作范围及固定快照；提交时仓储重新核对整个范围。
class MissionMaintenanceProposal {
  const MissionMaintenanceProposal({
    required this.action,
    required this.items,
    required this.fingerprint,
    this.ids,
    this.goalId,
    this.beforeDate,
    this.phase,
  });
  final MissionMaintenanceAction action;
  final List<MissionDetail> items;
  final String fingerprint;
  final List<String>? ids;
  final String? goalId;
  final String? beforeDate;
  final String? phase;
}

/// 用户明确补报历史任务完成；固定预览中的任务集合，提交时整批核对。
class HistoricalCompletion {
  HistoricalCompletion({
    required this.id,
    required this.goalId,
    required this.beforeDate,
    required this.statement,
    required List<MissionDetail> originals,
    required List<MissionDetail> excluded,
    this.afterDate,
  }) : originals = List.unmodifiable(originals),
       excluded = List.unmodifiable(excluded);

  final String id;
  final String goalId;
  final String beforeDate; // 不含这一天。
  final String? afterDate; // 可选起始日期，含这一天；缩小补记范围。
  final String statement; // 用户的补记依据，随事件保存。
  final List<MissionDetail> originals;

  /// 预览时不符合补记条件的同范围任务，提交时也必须重新核对。
  final List<MissionDetail> excluded;
}

/// 近七个上海日历日的活跃汇总；日期使用 UTC 零点表示纯日期。
class MissionActivityDay {
  const MissionActivityDay({
    required this.date,
    required this.focusMinutes,
    required this.endedCount,
  });

  final DateTime date;
  final int focusMinutes;
  final int endedCount;
}

class MissionActivityWeek {
  const MissionActivityWeek({
    required this.days,
    required this.totalFocusMinutes,
    required this.activeDays,
  });

  final List<MissionActivityDay> days;
  final int totalFocusMinutes;
  final int activeDays;
}

enum ScheduleProposalItemKind { create, reschedule, update, skip }

/// 规划只采用准备时可用且版本相符的评价。其余任务仍须属于当前范围且已结束。
class PlanningBasis {
  PlanningBasis(
    this.goalId,
    this.nodeId,
    List<String> ids,
    Map<String, int> versions,
    List<String> missing,
    List<String> stale,
  ) : reviewIds = List.unmodifiable(ids),
      versions = Map.unmodifiable(versions),
      missing = List.unmodifiable(missing),
      stale = List.unmodifiable(stale);

  final String goalId;
  final String? nodeId;
  final List<String> reviewIds;
  final Map<String, int> versions;
  final List<String> missing;
  final List<String> stale;
}

class PlanningBasisConflict extends MissionEditConflict {
  const PlanningBasisConflict(super.message);
}

/// 一份待保存的安排；任务创建、改期、内容调整与跳过在同一事务内一起提交。
class ScheduleProposal {
  ScheduleProposal({
    required this.id,
    required List<ScheduleProposalItem> items,
    this.basis,
    this.callId,
  }) : items = List.unmodifiable(items) {
    if (id.trim().isEmpty || items.isEmpty || items.length > 100) {
      throw ArgumentError('一份计划需要 1–100 项安排和固定操作编号');
    }
    if (items.map((item) => item.id).toSet().length != items.length ||
        items.map((item) => item.missionId).toSet().length != items.length) {
      throw ArgumentError('一份计划不能重复安排同一个条目或任务');
    }
  }

  final String id; // 同一次保存和结果核对共用的身份。
  final List<ScheduleProposalItem> items;
  final PlanningBasis? basis;
  final String? callId; // 同一目标计划可由不同助手调用重试。
}

/// 条目保留原任务快照；用户修改预览时不能换成另一个任务。
class ScheduleProposalItem {
  const ScheduleProposalItem.create({
    required this.id,
    required MissionCreation value,
  }) : kind = ScheduleProposalItemKind.create,
       creation = value,
       original = null,
       _schedule = null,
       updatedTitle = null,
       updatedObjective = null,
       updatedContent = null,
       updatedDescription = const KeepValue<String>(),
       skipReason = null;

  const ScheduleProposalItem.reschedule({
    required this.id,
    required MissionDetail before,
    required MissionScheduleRevision schedule,
  }) : kind = ScheduleProposalItemKind.reschedule,
       original = before,
       _schedule = schedule,
       creation = null,
       updatedTitle = null,
       updatedObjective = null,
       updatedContent = null,
       updatedDescription = const KeepValue<String>(),
       skipReason = null;

  const ScheduleProposalItem.update({
    required this.id,
    required MissionDetail before,
    required MissionScheduleRevision schedule,
    this.updatedTitle,
    this.updatedObjective,
    this.updatedContent,
    this.updatedDescription = const KeepValue<String>(),
  }) : kind = ScheduleProposalItemKind.update,
       original = before,
       _schedule = schedule,
       creation = null,
       skipReason = null;

  const ScheduleProposalItem.skip({
    required this.id,
    required MissionDetail before,
    this.skipReason,
  }) : kind = ScheduleProposalItemKind.skip,
       original = before,
       _schedule = null,
       creation = null,
       updatedTitle = null,
       updatedObjective = null,
       updatedContent = null,
       updatedDescription = const KeepValue<String>();

  final String id; // 预览中稳定的条目编号，删除或排序后仍保持不变。
  final ScheduleProposalItemKind kind;
  final MissionCreation? creation;
  final MissionDetail? original;
  final MissionScheduleRevision? _schedule;
  final String? updatedTitle;
  final String? updatedObjective;
  final ExecutionPlanContent? updatedContent;
  final EditValue<String> updatedDescription;
  final String? skipReason;

  bool get isCreation => kind == ScheduleProposalItemKind.create;
  bool get isUpdate => kind == ScheduleProposalItemKind.update;
  bool get isSkip => kind == ScheduleProposalItemKind.skip;
  String get missionId => creation?.mission.id ?? original!.mission.id;
  String get title =>
      creation?.mission.title ?? updatedTitle ?? original!.mission.title;
  MissionScheduleRevision get schedule =>
      creation?.schedule ?? _schedule ?? original!.schedule;
}

/// 冲突来自实际排期或同份计划，按条目展示；不把建议当成已保存结果。
class ScheduleConflict {
  const ScheduleConflict({
    required this.itemId,
    required this.otherMissionId,
    required this.message,
    this.otherItemId,
  });

  final String itemId;
  final String otherMissionId;
  final String message;

  /// 计划内冲突时，对方在同份计划中的稳定条目编号。
  final String? otherItemId;
}

/// 一次已提交写操作的幂等回执。
///
/// [kind] 与 [fingerprint] 识别同一业务请求，[resultJson] 保存可重放的结果；
/// 回执和业务事实在同一事务内提交，响应丢失后先按稳定调用身份核对。
class OperationReceiptInfo {
  const OperationReceiptInfo({
    required this.id,
    required this.kind,
    required this.fingerprint,
    required this.entityId,
    required this.resultJson,
    required this.createdAt,
  });

  final String id;
  final String kind;
  final String fingerprint;
  final String entityId;
  final String resultJson;
  final DateTime createdAt;
}
