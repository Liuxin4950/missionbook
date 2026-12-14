import 'dart:async';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../../domain/rules/mission_misc_rules.dart';
import 'mission_service.dart';

/// 列表中的判断依据：身份、当前阶段、时间安排和材料要求。
Map<String, Object?> missionIndexProjection(MissionDetail d, DateTime now) => {
  'id': d.mission.id,
  'title': String.fromCharCodes(d.mission.title.runes.take(120)),
  'location': d.mission.location,
  'titleLength': d.mission.title.runes.length,
  'goalId': d.mission.goalId,
  'nodeId': d.mission.goalNodeId,
  'phase': d.phase.name,
  'attention': missionAttention(d.phase, d.schedule, now).name,
  'scheduledDate': d.schedule.scheduledDate,
  'timeZone': d.schedule.timeZone,
  'timePolicy': d.schedule.timePolicy.name.toUpperCase(),
  'fixedStartAt': d.schedule.fixedStartAt?.toIso8601String(),
  'plannedMinutes': d.schedule.plannedDurationMinutes,
  'verificationPolicy': d.mission.verificationPolicy.name,
  'evidenceDeadlineAt': d.schedule.evidenceDeadlineAt?.toIso8601String(),
  'effectiveOccurrenceDate': d.effectiveOccurrenceDate,
  'userReportedCompleted': d.endReportedCompleted,
  'materialCount': d.effectiveEvidence.length,
};

/// 工具的有界任务读模型；领域只提供事实与派生值，裁剪和 JSON 字段属于应用层。
Map<String, Object?> missionProjection(MissionDetail d, DateTime now) {
  String? short(String? v) =>
      v == null ? null : String.fromCharCodes(v.runes.take(500));
  final times = calculateExecutionTimes(d.events, now, schedule: d.schedule);
  return {
    ...missionIndexProjection(d, now),
    'title': short(d.mission.title),
    'titleLength': d.mission.title.runes.length,
    'createdAt': d.mission.createdAt.toIso8601String(),
    'scheduleId': d.schedule.id,
    'objective': short(d.executionPlan.objective),
    'objectiveLength': d.executionPlan.objective.length,
    'description': short(d.mission.description),
    'location': short(d.mission.location),
    'why': short(d.mission.why),
    'criteria': short(d.executionPlan.verificationCriteria),
    'lastSequence': d.lastSequence,
    'measuredFocusSeconds':
        d.events.any((e) => e.type == ExecutionEventType.start)
        ? times.focus.inSeconds
        : null,
    'completion': d.completionReport == null
        ? null
        : {
            'occurrenceDate': d.effectiveOccurrenceDate,
            'reportedAt': d.completionReport!.isRetrospective
                ? d.completionReport!.occurredAt.toIso8601String()
                : null,
            'retrospective': d.completionReport!.isRetrospective,
          },
    'userReportedTime': d.effectiveUserReport == null
        ? null
        : {
            'id': d.effectiveUserReport!.id,
            'date': d.effectiveUserReport!.occurrenceDate,
            'timeZone': d.effectiveUserReport!.timeZoneId,
            'start': d.effectiveUserReport!.actualStart?.toIso8601String(),
            'end': d.effectiveUserReport!.actualEnd?.toIso8601String(),
            'durationSeconds': d.effectiveUserReport!.duration?.inSeconds,
            'basis': short(d.effectiveUserReport!.basis),
          },
    'materials': d.effectiveEvidence
        .take(20)
        .map(
          (e) => {
            'id': e.id,
            'type': e.type.name,
            'submittedAt': e.submittedAt.toIso8601String(),
            'fileName': e.attachmentFileName,
          },
        )
        .toList(),
    'materialsTruncated': d.effectiveEvidence.length > 20,
  };
}

/// 前台自动执行与系统唤醒共用的调度流程；Timer 只负责唤醒，事实由仓储写入。
class PlannedMissionScheduler {
  PlannedMissionScheduler({
    required this.missions,
    required this.now,
    this.scheduleInSystem,
    this.beforeRefresh,
    this.onError,
  });

  final MissionService missions;
  final DateTime Function() now;
  final Future<void> Function(DateTime? next)? scheduleInSystem;
  final Future<void> Function()? beforeRefresh;
  final void Function(Object error)? onError;
  StreamSubscription<void>? _changes;
  Timer? _timer;
  Timer? _retryTimer;
  Future<void>? _refreshing;
  bool _again = false;
  bool _disposed = false;

  Future<void> start() async {
    _changes ??= missions.changes.listen((_) => unawaited(refreshSafely()));
    await refresh();
  }

  Future<void> refreshSafely() async {
    try {
      await refresh();
    } catch (error) {
      onError?.call(error);
      if (!_disposed) {
        // 系统调度失败也保留已经算出的本地到点计时，另设一次恢复重试。
        _retryTimer?.cancel();
        _retryTimer = Timer(
          const Duration(seconds: 30),
          () => unawaited(refreshSafely()),
        );
      }
    }
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    _again = true;
    return _refreshing ??= _run().whenComplete(() => _refreshing = null);
  }

  Future<void> _run() async {
    do {
      _again = false;
      _timer?.cancel();
      _retryTimer?.cancel();
      await beforeRefresh?.call();
      await missions.reconcileScheduledMissions();
      final snapshot = await missions.reader.findPlannedSnapshot();
      final checkedAt = now();
      final hasRunning = snapshot.hasRunning;
      DateTime? next = snapshot.nextEndAt;
      if (next != null && !next.isAfter(checkedAt)) _again = true;
      for (final candidate in snapshot.candidates) {
        final at = candidate.start;
        // 已到点但被当前 RUNNING 阻塞时，等待下一次任务变化，避免零时长忙循环。
        if (!at.isAfter(checkedAt)) {
          final end = candidate.end;
          if (!hasRunning && end.isAfter(checkedAt)) {
            // 查询期间刚好跨过开始时刻时，再执行一次事务，不能漏掉这次唤醒。
            _again = true;
          }
          if (!hasRunning &&
              !end.isAfter(checkedAt) &&
              snapshot.refreshAfterExpiredCandidate) {
            // 查询过程中跨过整个时段：下一次候选查询会排除它，再寻找后续计划。
            _again = true;
          }
          continue;
        }
        if (next == null || at.isBefore(next)) next = at;
      }
      if (_again && next == null) next = checkedAt;
      if (!_disposed && next != null) {
        final delay = next.difference(now());
        _timer = Timer(
          delay.isNegative ? Duration.zero : delay,
          () => unawaited(refreshSafely()),
        );
      }
      // 先保住应用内到点唤醒；外部调度失败不能使本地计划随之失效。
      await scheduleInSystem?.call(next);
    } while (_again && !_disposed);
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _retryTimer?.cancel();
    await _changes?.cancel();
    try {
      await _refreshing;
    } catch (_) {
      // 刷新错误由调用者或 refreshSafely 处理；释放继续，不能阻断数据库关闭。
    }
  }
}

/// 前台材料截止调度：先经业务服务补算，再读取最近期限；不自行写任务事实。
class EvidenceDeadlineScheduler {
  EvidenceDeadlineScheduler({
    required this.missions,
    required this.now,
    this.onError,
    this.onNearDeadline,
    this.retryDelay = const Duration(seconds: 30),
  }) {
    if (retryDelay <= Duration.zero) throw ArgumentError('截止维护重试间隔必须大于零');
  }

  final MissionService missions;
  final DateTime Function() now;
  final void Function(Object error)? onError;
  /// 材料截止进入临近窗口时回调一次；不修改任务事实。
  final void Function(String missionId, DateTime deadlineAt)? onNearDeadline;
  final Duration retryDelay; // 失败及异常快照的恢复间隔。
  static const nearDeadlineWindow = Duration(minutes: 30);
  StreamSubscription<void>? _changes;
  Timer? _timer;
  Future<void>? _refreshing;
  final Set<String> _nearNotified = {};
  bool _again = false;
  bool _foreground = true;
  bool _disposed = false;

  /// App 启动时挂接一次；后台不设置计时，回前台补算停留期间到期的任务。
  Future<void> start() async {
    if (_disposed) return;
    _changes ??= missions.changes.listen((_) => unawaited(refreshSafely()));
    await refreshSafely();
  }

  void setForeground(bool value) {
    if (_disposed) return;
    _foreground = value;
    if (value) {
      unawaited(refreshSafely());
    } else {
      _timer?.cancel();
    }
  }

  Future<void> refreshSafely() async {
    try {
      await refresh();
    } catch (error) {
      onError?.call(error);
      _schedule(retryDelay);
    }
  }

  /// 合并并发通知；补算引起的 changes 最多要求重读，不启动第二条并行写链。
  Future<void> refresh() {
    if (_disposed || !_foreground) return Future.value();
    _again = true;
    return _refreshing ??= _run().whenComplete(() => _refreshing = null);
  }

  Future<void> _run() async {
    var retriedOverdueSnapshot = false;
    do {
      _again = false;
      _timer?.cancel();
      await missions.reconcileEvidenceDeadlines();
      if (_disposed || !_foreground) return;
      final pending = await missions.reader.findPendingEvidence();
      if (_disposed || !_foreground) return;
      DateTime? nearest;
      DateTime? wakeAtWindow;
      final current = now().toUtc();
      for (final detail in pending) {
        if (detail.mission.verificationPolicy !=
            VerificationPolicy.requiredEvidence) {
          continue;
        }
        final deadline = detail.schedule.evidenceDeadlineAt;
        if (deadline == null) continue;
        if (nearest == null || deadline.isBefore(nearest)) nearest = deadline;
        final remaining = deadline.difference(current);
        if (remaining > Duration.zero && remaining <= nearDeadlineWindow) {
          final key =
              '${detail.mission.id}:${deadline.millisecondsSinceEpoch}';
          if (_nearNotified.add(key)) _notifyNearDeadline(detail.mission.id, deadline);
        } else if (remaining > nearDeadlineWindow) {
          final wake = deadline.subtract(nearDeadlineWindow);
          if (wakeAtWindow == null || wake.isBefore(wakeAtWindow)) {
            wakeAtWindow = wake;
          }
        }
      }
      if (nearest != null) {
        final remaining = nearest.difference(now().toUtc());
        if (remaining <= Duration.zero) {
          // 查询期间跨过截止时立即补算一次；持续过期的异常快照按恢复间隔重试，避免零延时循环。
          if (!retriedOverdueSnapshot) {
            retriedOverdueSnapshot = true;
            _again = true;
          } else {
            _again = false;
            _schedule(retryDelay);
          }
        } else {
          _schedule(remaining);
        }
      } else if (wakeAtWindow != null) {
        _schedule(wakeAtWindow.difference(now().toUtc()));
      }
    } while (_again && !_disposed && _foreground);
  }

  void _notifyNearDeadline(String missionId, DateTime deadlineAt) {
    try {
      onNearDeadline?.call(missionId, deadlineAt);
    } catch (error) {
      onError?.call(error);
    }
  }

  void _schedule(Duration delay) {
    if (_disposed || !_foreground) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(refreshSafely()));
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _changes?.cancel();
    final pending = _refreshing;
    if (pending == null) return;
    try {
      await pending;
    } catch (_) {
      // 自动刷新已由 refreshSafely 报告；释放资源不再次抛出同一错误。
    }
  }
}
