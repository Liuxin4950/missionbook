import '../../domain/rules/mission_misc_rules.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/execution_entities.dart';
import '../missions/shared/mission_display_widgets.dart';

// 今天页专用的显示工具。不依赖 Flutter，不访问数据库。
// 页面通过这里取得日期文字；一次查询成功后通过 groupMissionsForDisplay 整理整份结果。
const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/// 取得默认排期时区中的当前时间，供默认日期和“回到今天”使用。
DateTime todayInScheduleTimeZone() =>
    tz.TZDateTime.now(tz.getLocation(defaultScheduleTimeZone));

/// 将所选日历日期转换为查询和新建表单共用的 YYYY-MM-DD 日期键。
String scheduleDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 将所选日历日期转换为页头的月日和星期文字。
String scheduleDateLabel(DateTime date) =>
    '${date.month}月${date.day}日 · ${_weekdays[date.weekday - 1]}';

/// 窄屏页头只保留月日；所选星期的完整信息仍在下方周日期栏显示。
String scheduleDateLabelCompact(DateTime date) => '${date.month}月${date.day}日';

/// 为业务查询结果准备显示文字；自选任务先放未开始，再放执行中、待补和已结束。
///
/// 由 TodayPage._loadMissions 在查询成功后调用一次；不查询或写入数据库。
TodayMissionGroups groupMissionsForDisplay(
  List<ScheduledMission> missions, {
  DateTime? now,
}) {
  final fixed = <TodayMissionItem>[];
  final flexible = <TodayMissionItem>[];
  final activeFlexible = <TodayMissionItem>[];
  final pendingFlexible = <TodayMissionItem>[];
  final closedFlexible = <TodayMissionItem>[];
  final cancelled = <TodayMissionItem>[];
  for (final mission in missions) {
    final item = _missionItem(mission, now);
    if (item.isCancelled) {
      cancelled.add(item);
    } else if (item.isFixed) {
      fixed.add(item);
    } else {
      // 只调整显示顺序，同阶段仍沿用仓储的创建顺序；不把排序写成业务状态。
      switch (item.phase) {
        case MissionPhase.notStarted:
          flexible.add(item);
        case MissionPhase.running:
        case MissionPhase.paused:
          activeFlexible.add(item);
        case MissionPhase.evidencePending:
        case MissionPhase.reportPending:
          pendingFlexible.add(item);
        case MissionPhase.closed:
        case MissionPhase.cancelled:
          closedFlexible.add(item);
      }
    }
  }
  return TodayMissionGroups(
    fixed: List.unmodifiable(fixed),
    flexible: List.unmodifiable([
      ...flexible,
      ...activeFlexible,
      ...pendingFlexible,
      ...closedFlexible,
    ]),
    cancelled: List.unmodifiable(cancelled),
  );
}

// 一项任务的展示文字集中在这里准备。Widget 只读取字段，不重复转换。
TodayMissionItem _missionItem(ScheduledMission item, DateTime? now) {
  final schedule = item.schedule;
  final isFixed = schedule.timePolicy == TimePolicy.fixed;
  final isCancelled = item.mission.cancelledAt != null;
  // 状态与计划时长分开，行内可分别用主文字色和次级说明色呈现。
  final String? statusLabel = isCancelled
      ? '已取消'
      : missionAttention(item.phase, schedule, now ?? DateTime.now()) ==
            MissionAttention.overdue
      ? '待处理'
      : item.phase == MissionPhase.notStarted
      ? null
      : phaseLabel(item.phase);
  var startTime = '';
  if (isFixed) {
    final startAt = schedule.fixedStartAt;
    if (startAt == null) {
      throw const FormatException('固定任务缺少开始时刻');
    }
    final local = tz.TZDateTime.from(
      startAt,
      tz.getLocation(schedule.timeZone),
    );
    startTime =
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
  return TodayMissionItem(
    schedule: schedule,
    phase: item.phase,
    events: item.events,
    id: item.mission.id,
    title: item.mission.title,
    location: item.mission.location,
    isFixed: isFixed,
    isCancelled: isCancelled,
    startTime: startTime,
    fixedStartAt: schedule.fixedStartAt,
    plannedDurationMinutes: schedule.plannedDurationMinutes,
    plannedDurationLabel: '${schedule.plannedDurationMinutes} 分钟',
    statusLabel: statusLabel,
    durationLabel: statusLabel == null
        ? '计划 ${schedule.plannedDurationMinutes} 分钟'
        : '$statusLabel · 计划 ${schedule.plannedDurationMinutes} 分钟',
    timeZoneLabel: schedule.timeZone == defaultScheduleTimeZone
        ? null
        : schedule.timeZone,
  );
}

/// 今天页整理后的三个显示分区，不拥有数据库或页面交互。
// 页面只保存整理后的这一份结果。三个区域共用同一批数据，没有额外查询。
class TodayMissionGroups {
  const TodayMissionGroups({
    required this.fixed,
    required this.flexible,
    required this.cancelled,
  });

  const TodayMissionGroups.empty()
    : fixed = const [],
      flexible = const [],
      cancelled = const [];

  final List<TodayMissionItem> fixed;
  final List<TodayMissionItem> flexible;
  final List<TodayMissionItem> cancelled;

  bool get isEmpty => fixed.isEmpty && flexible.isEmpty && cancelled.isEmpty;
}

class TodayNextAction {
  const TodayNextAction({
    required this.missionId,
    required this.title,
    required this.detail,
  });

  final String missionId;
  final String title;
  final MissionDetail detail;
}

/// 只把未出现在所选日期内的待补材料提升为直达入口。
/// 所选日期的任务及阶段已经在日程行中呈现，不重复复制到另一张卡片。
TodayNextAction? selectTodayNextAction(
  TodayMissionGroups missions,
  List<MissionDetail> pendingEvidence,
) {
  final selectedDayIds = <String>{
    for (final item in missions.fixed) item.id,
    for (final item in missions.flexible) item.id,
  };
  final detail = pendingEvidence
      .where((item) => !selectedDayIds.contains(item.mission.id))
      .firstOrNull;
  if (detail == null) return null;
  return TodayNextAction(
    missionId: detail.mission.id,
    title: detail.mission.title,
    detail: detail,
  );
}

/// 一项任务的显示投影，不替代业务事实，也不写回数据库。
// id 用于稳定的列表 Key，也在点击任务时传给详情查询入口。
class TodayMissionItem {
  const TodayMissionItem({
    this.schedule,
    required this.id,
    required this.title,
    this.location,
    required this.isFixed,
    required this.isCancelled,
    required this.startTime,
    required this.fixedStartAt,
    required this.plannedDurationMinutes,
    required this.plannedDurationLabel,
    this.statusLabel,
    required this.durationLabel,
    required this.timeZoneLabel,
    this.phase = MissionPhase.notStarted,
    this.events = const [],
  });

  final String id;
  final MissionScheduleRevision? schedule;
  final String title;
  final String? location;
  final bool isFixed;
  final bool isCancelled;
  final String startTime;
  final DateTime? fixedStartAt;
  final int plannedDurationMinutes;
  final String plannedDurationLabel;

  /// 真实阶段或待处理提示；未开始的普通任务没有状态前缀。
  final String? statusLabel;
  final String durationLabel;
  final String? timeZoneLabel;
  final MissionPhase phase;
  final List<ExecutionEvent> events;
}

DateTime? plannedTimeSlotEnd(TodayMissionItem item) {
  final start = item.fixedStartAt;
  return start == null
      ? null
      : fixedTimeSlotEnd(start, item.plannedDurationMinutes, item.events);
}

/// 固定日程用起止时刻呈现计划区间；跨日时明确标注结束日期。
/// 时长和已提交 EXTEND 都来自同一排期时间规则，不读取本地系统时区。
String scheduleTimeRangeLabel(TodayMissionItem item) {
  final start = item.fixedStartAt;
  final end = plannedTimeSlotEnd(item);
  final schedule = item.schedule;
  if (start == null || end == null || schedule == null) {
    return item.plannedDurationLabel;
  }
  final location = tz.getLocation(schedule.timeZone);
  final localStart = tz.TZDateTime.from(start, location);
  final localEnd = tz.TZDateTime.from(end, location);
  String clock(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';

  final startDate = scheduleDateKey(localStart);
  final endDate = scheduleDateKey(localEnd);
  final nextDate = scheduleDateKey(
    DateTime.utc(localStart.year, localStart.month, localStart.day + 1),
  );
  final endLabel = endDate == startDate
      ? clock(localEnd)
      : endDate == nextDate
      ? '次日${clock(localEnd)}'
      : '${localEnd.month}/${localEnd.day} ${clock(localEnd)}';
  return '${clock(localStart)}–$endLabel';
}

/// 一行日程显示的状态值：未开始固定任务显示计划时段状态，有执行事实后优先真实阶段。
///
/// 计划时段与执行阶段是两件事：STOP 后的待确认、已结束都不会显示成“执行中”。
String scheduleRowStatus(TodayMissionItem item, DateTime now) {
  if (item.phase != MissionPhase.notStarted) {
    return phaseLabel(item.phase);
  }
  if (item.isCancelled) return '已取消';
  if (isInPlannedTimeSlot(item, now)) return '当前时段';
  final end = plannedTimeSlotEnd(item);
  if (item.fixedStartAt != null && end != null && !now.isBefore(end)) {
    return '时段已过';
  }
  return '待到时';
}

/// 当前计划时段剩余分钟，向上取整；不在当前时段时为 0。
int plannedTimeSlotRemainingMinutes(TodayMissionItem item, DateTime now) {
  final end = plannedTimeSlotEnd(item);
  if (end == null || !isInPlannedTimeSlot(item, now)) return 0;
  return (end.difference(now).inMilliseconds / 60000).ceil();
}

/// 当前是否处于固定时间段（含明确加时）。仅用于视觉强调。
/// 不表示用户已开始执行，也不生成执行、完成或取消事实。
bool isInPlannedTimeSlot(TodayMissionItem item, DateTime now) {
  final start = item.fixedStartAt;
  if (!item.isFixed || item.isCancelled || start == null) return false;
  final end = plannedTimeSlotEnd(item)!;
  return !now.isBefore(start) && now.isBefore(end);
}

/// 一条任务自身计划时段的经过比例，供与卡片等高的轨道段使用。
double plannedTimeSlotProgress(TodayMissionItem item, DateTime now) {
  final start = item.fixedStartAt;
  if (!item.isFixed ||
      item.isCancelled ||
      start == null ||
      item.plannedDurationMinutes <= 0) {
    return 0;
  }
  return timelineSegmentProgress(start, plannedTimeSlotEnd(item)!, now);
}

/// 将真实时刻投影到两个相邻开始节点之间；节点间距仍沿用紧凑排版。
/// 同一时刻的多个节点一起到达，不进行除零运算。
double timelineSegmentProgress(DateTime start, DateTime end, DateTime now) {
  if (now.isBefore(start)) return 0;
  if (!now.isBefore(end)) return 1;
  final interval = end.difference(start).inMicroseconds;
  if (interval <= 0) return 1;
  return now.difference(start).inMicroseconds / interval;
}

/// 首页展示当前时段（否则下一项）附近的连续窗口，保留一项前情。
/// 列表已按开始时间排序；全部结束时展示末尾，空列表直接返回。
List<TodayMissionItem> schedulePreview(
  List<TodayMissionItem> items,
  DateTime now, {
  int limit = 4,
}) {
  assert(limit > 0);
  if (items.length <= limit) return items;
  var focus = items.indexWhere((item) => isInPlannedTimeSlot(item, now));
  if (focus < 0) {
    focus = items.indexWhere((item) => item.fixedStartAt!.isAfter(now));
  }
  if (focus < 0) focus = items.length - 1;
  final start = (focus - 1).clamp(0, items.length - limit);
  return items.sublist(start, start + limit);
}
