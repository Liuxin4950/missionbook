import 'package:timezone/timezone.dart' as tz;

import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';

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
  final today =
      '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  return schedule.scheduledDate.compareTo(today) < 0
      ? MissionAttention.overdue
      : MissionAttention.none;
}

/// 固定日程按墙上时钟结束；暂停不顺延，已保存的加时才顺延。
DateTime fixedTimeSlotEnd(
  DateTime fixedStartAt,
  int plannedDurationMinutes,
  List<ExecutionEvent> events,
) {
  final extra = events
      .where((event) => event.type == ExecutionEventType.extend)
      .fold<int>(0, (sum, event) => sum + event.grantedDurationMinutes!);
  return fixedStartAt.add(Duration(minutes: plannedDurationMinutes + extra));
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
    events,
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
