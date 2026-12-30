import '../calendar_date.dart';
import 'package:timezone/timezone.dart' as tz;

/// 一次执行动作的“意图”，不是已保存事件。
/// 页面先固定 id 和看到的序号，失败重试沿用同一个对象；时间和新序号由仓储决定。
class ExecutionCommand {
  const ExecutionCommand({
    required this.id,
    required this.missionId,
    required this.expectedSequence,
    required this.type,
    this.scheduleRevisionId,
    this.grantedDurationMinutes,
    this.reason,
    this.userReportedResult,
    this.submitOptionalEvidence,
    this.userReasonCategory,
    this.userReasonText,
    this.isRetrospective = false,
  });

  final String id; // 这次操作的编号，结果未确认时重试复用。
  final String missionId; // 操作哪一个任务，来自 detail.mission.id。
  final int expectedSequence; // 页面读到的最新事件序号；尚未开始时为0。
  final ExecutionEventType type; // 本次动作，例如 start（开始）。
  final String? scheduleRevisionId; // 仅开始携带 detail.schedule.id，防止使用旧计划。
  final int? grantedDurationMinutes;
  // PAUSE 是暂停原因；END 是用户完成依据原话（补记/助手 END），页面按钮结束可为空。
  final String? reason;
  final UserReportedResult? userReportedResult;
  final bool? submitOptionalEvidence; // 仅可选材料且报告完成时，明确选择交或不交。
  // 未完成的用户原因保存在 FailureRecord，不混进 END.reason。
  final String? userReasonCategory;
  final String? userReasonText;
  final bool isRetrospective;
}

/// 冲突需先刷新事实，不能给旧命令换个序号后盲目重试。
class ExecutionConflict implements Exception {
  const ExecutionConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 一条执行记录所表达的动作。
enum ExecutionEventType {
  start, // 开始，同时绑定当时采用的排期版本。
  pause, // 暂停，可以填写原因。
  resume, // 从暂停恢复执行。
  extend, // 增加投入额度，不改变执行或暂停状态。
  stop, // 固定日程到点停止计时，等待用户确认结果。
  end, // 结束执行，同时记录用户报告。
}

/// 用户在结束执行时报告的结果。
/// 没有 END 时就没有报告，用 null 表达，不增加“待报告”枚举。
enum UserReportedResult { completed, notCompleted }

/// 【业务实体】一条已经发生的执行动作。
/// 合法性由事件规则及写入事务校验；对象构造本身不代表已经入库。
class ExecutionEvent {
  const ExecutionEvent({
    required this.id,
    required this.missionId,
    required this.sequence,
    required this.type,
    required this.occurredAt,
    this.scheduleRevisionId,
    this.grantedDurationMinutes,
    this.reason,
    this.userReportedResult,
    this.submitOptionalEvidence,
    this.isRetrospective = false,
  });

  /// 本条事件的唯一编号。
  final String id;

  /// 所属任务编号，对应 Mission.id。
  final String missionId;

  /// 同一任务内从1开始连续递增；不是所有任务共用一个序号。
  final int sequence;

  /// 本条记录表达的动作。
  final ExecutionEventType type;

  /// 动作生效时刻，统一使用 UTC；固定任务的 START 绑定计划开始时刻。
  final DateTime occurredAt;

  /// START或历史补报必填；引用同一任务当时最新的排期版本。
  /// 其他事件为空。
  final String? scheduleRevisionId;

  /// 仅 EXTEND 必填，单位为分钟，必须是正整数。
  /// 表示本次增加多少分钟，其他事件为空。
  final int? grantedDurationMinutes;

  /// PAUSE的可选原因，或历史补报必须保存的用户依据；其他事件为空。
  /// 结束时的未完成原因保存在 FailureRecord，不塞进 END 事件。
  final String? reason;

  /// 仅 END 必填，其他事件为空。
  final UserReportedResult? userReportedResult;

  /// 仅可选材料策略下、END报告完成时必填。
  /// true表示稍后提交材料，false表示直接结束；
  /// 其他情况为空，不能用false代替“不适用”。
  final bool? submitOptionalEvidence;
  // 独立的历史完成自报：没有 START，也不产生专注时长；reason 保存补记依据。
  final bool isRetrospective;
}

/// 【业务实体】一个任务的执行方案，由 execution_plans 表保存。
///
/// 每个任务恰好有一个方案；任务开始后不再直接修改。
/// 本类的 steps 是文字列表，存储时才由仓储转换为 JSON；表结构在 data/local/tables/。
class ExecutionPlanContent {
  ExecutionPlanContent({required List<String> steps, String? notes})
    : steps = List.unmodifiable(steps),
      notes = notes == null || notes.trim().isEmpty ? null : notes.trim();

  final List<String> steps;
  final String? notes;

  @override
  bool operator ==(Object other) {
    if (other is! ExecutionPlanContent ||
        notes != other.notes ||
        steps.length != other.steps.length) {
      return false;
    }
    for (var i = 0; i < steps.length; i++) {
      if (steps[i] != other.steps[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(notes, Object.hashAll(steps));
}

class ExecutionPlan {
  ExecutionPlan({
    required this.id,
    required this.missionId,
    required this.objective,
    required this.createdAt,
    required this.updatedAt,
    List<String> steps = const [],
    this.verificationCriteria,
    this.notes,
  }) : steps = List<String>.unmodifiable(steps);

  /// 执行方案自身的唯一编号。
  final String id;

  /// 所属任务的编号，对应 Mission.id。
  /// 同一个任务只允许有一个执行方案。
  final String missionId;

  /// 本次任务希望达到的具体目标，必须为去除首尾空白后的非空内容。
  /// 用户没有单独填写时，创建流程使用任务标题。
  final String objective;

  /// 有顺序的执行步骤，每个字符串表示一步。
  /// 未填写时使用空列表，表示没有列出步骤。
  final List<String> steps;

  /// 验收方向：用户准备用什么标准或材料说明任务结果。
  /// 自报策略允许为空；可选或强制材料策略要求非空。
  /// 它是一段用户填写的说明，不代表系统已经执行验证。
  final String? verificationCriteria;

  /// 其他补充说明，可以不填写。
  final String? notes;

  /// 方案首次创建的时刻，约定使用 UTC DateTime。
  final DateTime createdAt;

  /// 方案最近一次修改的时刻，约定使用 UTC DateTime。
  /// 首次创建时与 createdAt 相同。
  final DateTime updatedAt;
}

/// 已提交的未完成/材料超时事实。
///
/// 两类 trigger 都已接通生产写入：用户报告未完成与 END 事件同事务写入，
/// 材料超时由截止补算或“提交时已过期”分支写入；两类都不伪造 END 事件。
class FailureRecord {
  const FailureRecord({
    required this.id,
    required this.missionId,
    required this.trigger,
    required this.occurredAt,
    required this.createdAt,
    this.userReasonCategory,
    this.userReasonText,
  });

  final String id;
  final String missionId;
  final String trigger;
  final DateTime occurredAt;
  final DateTime createdAt;
  final String? userReasonCategory;
  final String? userReasonText;
}

/// 失败记录 trigger 的持久化取值。
///
/// 这两个字符串会写进数据库，并被 failure_records 表的 CHECK 约束认可
/// （见 lib/data/local/tables/failure_records.dart）；改动取值等于改变
/// 持久化语义，必须同步表约束。业务代码一律引用这两个常量，
/// 不再各自手写字符串，避免拼写不一致导致静默的数据分歧。
const userMarkedNotCompletedTrigger = 'USER_MARKED_NOT_COMPLETED';
const evidenceDeadlineMissedTrigger = 'EVIDENCE_DEADLINE_MISSED';

/// 失败记录编号由同一次 END 事件编号派生。
///
/// 一次 END 的每一类事实只有一个编号，配合 (mission_id, trigger) 唯一约束
/// 实现幂等：重复补算或重试不会写出第二条同类记录。
String userMarkedFailureId(String endEventId) => '$endEventId:failure';
String evidenceDeadlineFailureId(String endEventId) =>
    '$endEventId:evidence-deadline';

const failureReasonLabels = <String, String>{
  'TIME_INSUFFICIENT': '时间不足',
  'TOO_DIFFICULT': '难度较大',
  'URGENT_EVENT': '临时有事',
  'BAD_STATE': '状态不佳',
  'DO_NOT_WANT_CONTINUE': '不想继续',
  'ENVIRONMENT_PROBLEM': '环境影响',
  'OTHER': '其他',
};

/// 追加式的用户时间声明；不把自报时间伪装成应用计时。
class UserExecutionReport {
  const UserExecutionReport({
    required this.id,
    required this.missionId,
    required this.occurrenceDate,
    required this.timeZoneId,
    required this.basis,
    this.actualStart,
    this.actualEnd,
    this.supersedesId,
    this.reportedAt,
  });
  final String id, missionId, occurrenceDate, timeZoneId, basis;
  final DateTime? actualStart, actualEnd, reportedAt;
  final String? supersedesId;
  Duration? get duration =>
      actualStart == null ? null : actualEnd!.difference(actualStart!);

  bool get crossesMidnight =>
      actualEnd != null &&
      calendarDate(
            tz.TZDateTime.from(actualEnd!, tz.getLocation(timeZoneId)),
          ) !=
          occurrenceDate;

  void validate(DateTime now) {
    validateScheduledDate(occurrenceDate);
    final location = tz.getLocation(timeZoneId);
    if (id.trim().isEmpty || missionId.trim().isEmpty || basis.trim().isEmpty) {
      throw ArgumentError('请填写补记依据');
    }
    if ((actualStart == null) != (actualEnd == null)) {
      throw ArgumentError('实际开始和结束时刻须成对提供');
    }
    if (actualEnd != null && actualEnd!.isBefore(actualStart!)) {
      throw ArgumentError('实际结束时刻不能早于开始时刻');
    }
    if (actualEnd != null && actualEnd!.isAfter(now)) {
      throw ArgumentError('实际结束时刻尚未到来，不能填未来时间');
    }
    if (occurrenceDate.compareTo(
              calendarDate(tz.TZDateTime.from(now, location)),
            ) >
            0 ||
        (actualStart != null &&
            calendarDate(tz.TZDateTime.from(actualStart!, location)) !=
                occurrenceDate)) {
      throw ArgumentError('发生日期须已到来，并与实际开始时刻一致');
    }
  }
}
