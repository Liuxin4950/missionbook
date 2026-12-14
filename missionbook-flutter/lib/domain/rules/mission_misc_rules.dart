import 'package:uuid/uuid.dart';
import '../calendar_date.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import 'record_rules.dart';

/// 后台隔离区有自己的时区库，同一隔离区内的服务和仓储复用它。
void ensureMissionTimeZones() {
  if (!tz.timeZoneDatabase.isInitialized) tzdata.initializeTimeZones();
}

// 与数据库中的原时刻相同时保留秒、毫秒和夏令时回拨时的原偏移。
DateTime missionInstant(
  String timeZone,
  DateTime date,
  ({String hour, String minute}) time,
  DateTime? previous,
  String label,
) {
  final hour = int.tryParse(time.hour);
  final minute = int.tryParse(time.minute);
  if (hour == null ||
      minute == null ||
      hour < 0 ||
      hour > 23 ||
      minute < 0 ||
      minute > 59) {
    throw ArgumentError('请填写有效的$label：小时 00–23，分钟 00–59');
  }
  final zone = tz.getLocation(timeZone);
  bool matches(DateTime v) =>
      v.year == date.year &&
      v.month == date.month &&
      v.day == date.day &&
      v.hour == hour &&
      v.minute == minute;
  if (previous != null && matches(tz.TZDateTime.from(previous, zone))) {
    return previous;
  }
  final local = tz.TZDateTime(
    zone,
    date.year,
    date.month,
    date.day,
    hour,
    minute,
  );
  if (!matches(local)) throw ArgumentError('所选$label在任务时区不存在，请重新填写');
  return local.toUtc();
}

String makeupScheduleId(String commandId) =>
    const Uuid().v5(Namespace.url.value, 'makeup:$commandId');

/// 只有绑定补做排期的 START 才能证明原请求已提交。
ExecutionEvent? savedMakeup(
  MissionDetail detail,
  String commandId,
  DateTime? deadline,
) {
  final start = detail.events.firstOrNull;
  if (start?.id != commandId ||
      !detail.hasStarted ||
      start!.scheduleRevisionId != makeupScheduleId(commandId) ||
      (deadline != null &&
          detail.schedule.evidenceDeadlineAt?.millisecondsSinceEpoch !=
              deadline.millisecondsSinceEpoch)) {
    return null;
  }
  return start;
}

/// 地点是任务的可选单行文字，和固定/自选时间策略相互独立。
const maxMissionLocationLength = 200;

/// 统一手工、助手和导入的地点输入；空白表示没有记录地点。
String? normalizeMissionLocation(String? value) {
  final text = value?.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text == null || text.isEmpty) return null;
  if (text.runes.length > maxMissionLocationLength) {
    throw ArgumentError('地点不能超过 $maxMissionLocationLength 个字符');
  }
  return text;
}

/// 仓储直接创建也检查相同规则，不让旁路入口保存不同格式。
void validateMissionLocation(String? value) {
  if (value != normalizeMissionLocation(value)) {
    throw ArgumentError('地点需去除首尾空白并使用单行文字；未填写时为 null');
  }
}

enum MissionAttention { none, overdue, reportPending }

/// 需要处理是时刻相关的查询标记，不增加另一套可写阶段。
MissionAttention missionAttention(
  MissionPhase phase,
  MissionScheduleRevision schedule,
  DateTime now,
) {
  if (phase == MissionPhase.reportPending) {
    return MissionAttention.reportPending;
  }
  if (phase != MissionPhase.notStarted) return MissionAttention.none;
  if (schedule.fixedStartAt != null) {
    return !now.isBefore(
          schedule.fixedStartAt!.add(
            Duration(minutes: schedule.plannedDurationMinutes),
          ),
        )
        ? MissionAttention.overdue
        : MissionAttention.none;
  }
  final local = tz.TZDateTime.from(now, tz.getLocation(schedule.timeZone));
  final today = calendarDate(local);
  return schedule.scheduledDate.compareTo(today) < 0
      ? MissionAttention.overdue
      : MissionAttention.none;
}

int extensionMinutesOf(List<ExecutionEvent> events) => events
    .where((event) => event.type == ExecutionEventType.extend)
    .fold<int>(0, (sum, event) => sum + event.grantedDurationMinutes!);

/// 固定日程按墙上时钟结束；暂停不顺延，已保存的加时才顺延。
DateTime fixedTimeSlotEnd(
  DateTime fixedStartAt,
  int plannedDurationMinutes,
  int extensionMinutes,
) => fixedStartAt.add(
  Duration(minutes: plannedDurationMinutes + extensionMinutes),
);

extension FixedScheduleWindow on ScheduledMission {
  DateTime? get fixedEnd {
    final start = schedule.fixedStartAt;
    return start == null
        ? null
        : fixedTimeSlotEnd(
            start,
            schedule.plannedDurationMinutes,
            extensionMinutesOf(events),
          );
  }
}

/// 正在执行的固定任务应停止的时刻；调度延迟和暂停不改变该边界。
DateTime? scheduledExecutionEnd(
  MissionScheduleRevision schedule,
  List<ExecutionEvent> events,
) {
  if (schedule.timePolicy != TimePolicy.fixed ||
      events.isEmpty ||
      events.first.type != ExecutionEventType.start ||
      events.any(
        (event) =>
            event.type == ExecutionEventType.stop ||
            event.type == ExecutionEventType.end,
      )) {
    return null;
  }
  return fixedTimeSlotEnd(
    schedule.fixedStartAt!,
    schedule.plannedDurationMinutes,
    extensionMinutesOf(events),
  );
}

/// 补记只处理尚未锁定的自报任务：未开始、执行中、已暂停或待确认。
const historicalCompletionPhases = {
  MissionPhase.notStarted,
  MissionPhase.running,
  MissionPhase.paused,
  MissionPhase.reportPending,
};

/// 用户补记历史完成前的候选判断；仓储写入前和助手预览共用同一规则。
bool isHistoricalCompletionCandidate(
  MissionDetail detail, {
  required String beforeDate,
  String? goalId,
}) =>
    (goalId == null || detail.mission.goalId == goalId) &&
    detail.mission.verificationPolicy == VerificationPolicy.selfReport &&
    detail.schedule.scheduledDate.compareTo(beforeDate) < 0 &&
    historicalCompletionPhases.contains(detail.phase);

/// 同一范围内不补记的稳定原因；null 表示符合补记条件。
String? historicalCompletionSkipReason(MissionDetail detail) {
  if (detail.phase == MissionPhase.cancelled) return 'cancelled';
  if (detail.phase == MissionPhase.closed ||
      detail.phase == MissionPhase.evidencePending) {
    return 'already_ended';
  }
  if (detail.mission.verificationPolicy ==
      VerificationPolicy.requiredEvidence) {
    return 'required_evidence';
  }
  if (detail.mission.verificationPolicy ==
      VerificationPolicy.optionalEvidence) {
    return 'optional_evidence';
  }
  if (!historicalCompletionPhases.contains(detail.phase)) {
    return 'ineligible_phase';
  }
  return null;
}

/// 仓储读取的占用时段；只是事实输入，不包含数据库或 UI 行为。
class ExistingScheduleSlot {
  const ExistingScheduleSlot({
    required this.missionId,
    required this.title,
    required this.start,
    required this.minutes,
  });
  final String missionId;
  final String title;
  final DateTime start;
  final int minutes;
}

/// 半开时段 [start, end)：首尾相接可安排，交叉或包含才算重叠。
bool scheduleWindowsOverlap(
  DateTime start,
  int minutes,
  DateTime otherStart,
  int otherMinutes,
) =>
    start.isBefore(otherStart.add(Duration(minutes: otherMinutes))) &&
    otherStart.isBefore(start.add(Duration(minutes: minutes)));

/// 预览和事务重读共用的冲突规则；仓储的 SQL 只负责筛选候选。
List<ScheduleConflict> scheduleProposalConflicts(
  ScheduleProposal plan,
  Iterable<ExistingScheduleSlot> occupied,
) {
  final conflicts = <ScheduleConflict>[];
  final replaced = plan.items.map((item) => item.missionId).toSet();
  final unique = {for (final slot in occupied) slot.missionId: slot};
  for (var index = 0; index < plan.items.length; index++) {
    final item = plan.items[index];
    if (item.isSkip) continue;
    final schedule = item.schedule;
    final start = schedule.fixedStartAt;
    if (schedule.timePolicy != TimePolicy.fixed || start == null) continue;
    for (final other in unique.values) {
      if (replaced.contains(other.missionId)) continue;
      if (scheduleWindowsOverlap(
        start,
        schedule.plannedDurationMinutes,
        other.start,
        other.minutes,
      )) {
        conflicts.add(
          ScheduleConflict(
            itemId: item.id,
            otherMissionId: other.missionId,
            message: '与已有安排“${other.title}”时间重叠，请调整',
          ),
        );
      }
    }
    for (final other in plan.items.take(index)) {
      if (other.isSkip) continue;
      final otherStart = other.schedule.fixedStartAt;
      if (otherStart == null ||
          !scheduleWindowsOverlap(
            start,
            schedule.plannedDurationMinutes,
            otherStart,
            other.schedule.plannedDurationMinutes,
          )) {
        continue;
      }
      conflicts.add(
        ScheduleConflict(
          itemId: item.id,
          otherMissionId: other.missionId,
          otherItemId: other.id,
          message: '与计划内“${other.title}”时间重叠，请调整',
        ),
      );
      conflicts.add(
        ScheduleConflict(
          itemId: other.id,
          otherMissionId: item.missionId,
          otherItemId: item.id,
          message: '与计划内“${item.title}”时间重叠，请调整',
        ),
      );
    }
  }
  return List.unmodifiable(conflicts);
}

/// 手工创建、导入和仓储共用同一份创建校验，避免只在表单保护输入。
void validateMissionCreation(MissionCreation request) {
  final mission = request.mission;
  final schedule = request.schedule;
  final plan = request.plan;
  if ((mission.sourceMissionId == null) != (mission.relationType == null) ||
      mission.sourceMissionId == mission.id) {
    throw ArgumentError('再次尝试必须关联另一个来源任务');
  }
  validateMissionLocation(mission.location);
  for (final id in [mission.id, schedule.id, plan.id]) {
    if (id.isEmpty || id != id.trim()) throw ArgumentError('创建编号无效');
  }
  if (schedule.missionId != mission.id ||
      plan.missionId != mission.id ||
      schedule.revisionNumber != 1) {
    throw ArgumentError('新任务必须有自己的首版排期和唯一方案');
  }
  if (mission.title.trim().isEmpty || plan.objective.trim().isEmpty) {
    throw ArgumentError('任务名称和具体目标不能为空');
  }
  if (mission.cancelledAt != null || mission.evidenceWaivedAt != null) {
    throw ArgumentError('新任务不能包含取消或材料放弃事实');
  }
  mission.ownership.validate();
  validateMissionScheduleForWrite(schedule);
  validateExecutionPlanContent(plan.steps, plan.notes);
  validateEvidenceRequirement(
    policy: mission.verificationPolicy,
    criteria: plan.verificationCriteria,
    schedule: schedule,
  );
}

/// 校验已保存排期的结构事实；不把新产品上限追溯应用到旧数据读取。
void validateMissionSchedule(MissionScheduleRevision schedule) =>
    validateMissionScheduleFields(
      scheduledDate: schedule.scheduledDate,
      timeZone: schedule.timeZone,
      plannedDurationMinutes: schedule.plannedDurationMinutes,
      timePolicy: schedule.timePolicy,
      fixedStartAt: schedule.fixedStartAt,
    );

/// 校验新建或改动排期的时长上限。既有超限排期只有在原值不变时可被保留，
/// 避免一条新规则使同一 schema 中原本可读的任务无法打开或编辑其他字段。
void validateMissionScheduleForWrite(
  MissionScheduleRevision schedule, {
  int? unchangedExistingDurationMinutes,
}) {
  validateMissionSchedule(schedule);
  validatePlannedDurationForWrite(
    schedule.plannedDurationMinutes,
    unchangedExistingDurationMinutes: unchangedExistingDurationMinutes,
  );
}

/// 计划分钟数是正整数；新值最多24小时，唯一例外是原有值完全不变。
void validatePlannedDurationForWrite(
  int plannedDurationMinutes, {
  int? unchangedExistingDurationMinutes,
}) {
  if (plannedDurationMinutes <= 0 ||
      (plannedDurationMinutes > maxPlannedDurationMinutes &&
          plannedDurationMinutes != unchangedExistingDurationMinutes)) {
    throw ArgumentError('计划时长必须在 1–$maxPlannedDurationMinutes 分钟之间');
  }
}

/// 表单在构造完整排期前也使用同一规则，避免页面与仓储各写一套校验。
/// fixedStartAt 必须是 UTC 绝对时刻；本地输入由调用方先转换。
void validateMissionScheduleFields({
  required String scheduledDate,
  required String timeZone,
  required int plannedDurationMinutes,
  required TimePolicy timePolicy,
  required DateTime? fixedStartAt,
}) {
  validateScheduledDate(scheduledDate);
  if (plannedDurationMinutes <= 0) {
    throw ArgumentError('计划时长必须大于 0 分钟');
  }
  final tz.Location zone;
  try {
    zone = tz.getLocation(timeZone);
  } on tz.LocationNotFoundException {
    throw ArgumentError('时区名称无效');
  }
  if (timePolicy == TimePolicy.fixed) {
    if (fixedStartAt == null || !fixedStartAt.isUtc) {
      throw ArgumentError('固定任务必须填写 UTC 开始时刻');
    }
    final local = tz.TZDateTime.from(fixedStartAt, zone);
    final date = calendarDate(local);
    if (date != scheduledDate) throw ArgumentError('固定开始时刻必须属于所选计划日期');
  } else if (fixedStartAt != null) {
    throw ArgumentError('自选任务不能包含固定开始时刻');
  }
}

void validateExecutionPlanContent(List<String> steps, String? notes) {
  if (steps.length > 100 ||
      steps.any(
        (step) =>
            step.trim().isEmpty ||
            step != step.trim() ||
            step.runes.length > 2000,
      )) {
    throw ArgumentError('步骤最多 100 条，每条应为不超过 2000 字的非空内容');
  }
  if (notes != null &&
      (notes.isEmpty || notes != notes.trim() || notes.runes.length > 20000)) {
    throw ArgumentError('备注需去除首尾空白，最多 20000 字');
  }
}
