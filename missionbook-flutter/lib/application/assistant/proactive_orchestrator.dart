import 'dart:async';
import 'dart:convert';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/entities/proactive_inbox.dart';
import '../analysis/analysis_service.dart';
import '../errors/user_error_message.dart';
import '../goals/goal_service.dart';
import '../missions/mission_service.dart';
import 'assistant_ports.dart';
import 'proactive_planner.dart';

/// 让路信号：主会话需要资源时主动停止本次生成，不记为失败。
final class ProactivePaused implements Exception {
  const ProactivePaused([this.message = '主动建议生成已暂停，稍后恢复']);

  final String message;

  @override
  String toString() => message;
}

/// 进程内主动编排：入箱、串行消费、让路、退避与孤儿清理。
class ProactiveOrchestrator {
  ProactiveOrchestrator({
    required ProactiveInboxStore store,
    required MissionService missions,
    required GoalService goals,
    required ProactivePlanner planner,
    required bool Function() mainBusy,
    Future<Map<String, Object?>?> Function(
      ProactiveInboxItem item,
      String draftPlanJson,
    )?
    tryAutoApply,
    DateTime Function()? clock,
    Duration consumeInterval = const Duration(seconds: 2),
    Duration maintenanceInterval = const Duration(minutes: 5),
  }) : _store = store,
       _missions = missions,
       _goals = goals,
       _planner = planner,
       _mainBusy = mainBusy,
       _tryAutoApply = tryAutoApply,
       _clock = clock ?? DateTime.now,
       _consumeInterval = consumeInterval,
       _maintenanceInterval = maintenanceInterval;

  /// 第 1/2/3 次失败后的等待时间；`attempts >= 3` 停留在 failed。
  static const _backoff = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];
  static const _maxAttempts = 3;
  static const _reconcileDebounce = Duration(milliseconds: 400);
  static const _activeStatuses = {
    ProactiveInboxStatus.pending,
    ProactiveInboxStatus.generating,
    ProactiveInboxStatus.ready,
    ProactiveInboxStatus.seen,
    ProactiveInboxStatus.failed,
  };

  final ProactiveInboxStore _store;
  final MissionService _missions;
  final GoalService _goals;
  final ProactivePlanner _planner;
  final bool Function() _mainBusy;
  final Future<Map<String, Object?>?> Function(
    ProactiveInboxItem item,
    String draftPlanJson,
  )?
  _tryAutoApply;
  final DateTime Function() _clock;
  final Duration _consumeInterval;
  final Duration _maintenanceInterval;

  StreamSubscription<void>? _missionSubscription;
  StreamSubscription<void>? _goalSubscription;
  Timer? _consumeTimer;
  Timer? _maintenanceTimer;
  Timer? _reconcileTimer;
  Timer? _kickTimer;
  Future<void>? _active;
  bool _started = false;
  bool _maintaining = false;
  final _pending = <Future<void>>{};
  final _autoApplyingIds = <String>{};
  Future<void>? _closing;

  // 关闭时一并等完启动、定时维护和外部信号，避免恢复后旧工作区再写入。
  Future<void> _track(Future<void> work) {
    _pending.add(work);
    return work.whenComplete(() => _pending.remove(work));
  }

  bool _disposed = false;

  /// 启动恢复、订阅与计时器安装；重复调用无副作用。
  Future<void> start() => _track(_start());

  Future<void> _start() async {
    if (_started || _disposed) return;
    _started = true;
    final now = _now();
    await _store.recoverGenerating(now: now);
    if (_disposed) return;
    await _store.expireDue(now: now);
    if (_disposed) return;
    _missionSubscription = _missions.changes.listen(
      (_) => _scheduleReconcile(),
    );
    _goalSubscription = _goals.changes.listen((_) => _scheduleReconcile());
    _maintenanceTimer = Timer.periodic(
      _maintenanceInterval,
      (_) => unawaited(_track(_maintain())),
    );
    await _maintain();
    if (!_disposed) unawaited(kick());
  }

  /// 应用回到前台时立即重读任务事实，不等待下一次维护定时器。
  Future<void> onForegroundResumed() => _track(_resumeAndReconcile());

  Future<void> _resumeAndReconcile() async {
    if (!_started || _disposed) return;
    await _maintain();
    if (!_disposed) await kick();
  }

  /// 评价发布后按 `missionId:analysisVersion` 幂等入箱。
  Future<void> onAnalysisPublished(AnalysisWork work) =>
      _track(_published(work));

  Future<void> _published(AnalysisWork work) async {
    if (_disposed || work.scope.name != 'mission') return;
    try {
      final detail = await _missions.findDetail(missionId: work.id);
      if (_disposed || detail == null) return;
      final end = detail.events
          .where((e) => e.type == ExecutionEventType.end)
          .lastOrNull;
      if (end == null) return;
      final blocked =
          detail.failures.isNotEmpty ||
          end.userReportedResult == UserReportedResult.notCompleted;
      final kind = blocked
          ? ProactiveInboxKind.recover
          : (detail.mission.goalId != null
                ? ProactiveInboxKind.plan
                : ProactiveInboxKind.review);
      await _store.upsert(
        ProactiveInboxDraft(
          id: '${work.id}:${work.version}:${kind.name}',
          kind: kind,
          missionId: work.id,
          goalId: detail.mission.goalId,
          analysisVersion: work.version,
          dedupeKey: '${work.id}:${work.version}',
        ),
        now: _now(),
      );
      await kick();
    } catch (_) {
      // 发布回调不能影响分析服务；下一轮维护会重新对账。
    }
  }

  /// 单独通知才读详情，批量维护直接使用已取到的快照。
  Future<void> onExecutionChanged(String missionId) =>
      _track(_signal(missionId, _checkExecution));

  Future<void> _signal(
    String id,
    Future<void> Function(MissionDetail) publish,
  ) async {
    if (_disposed) return;
    try {
      final detail = await _missions.findDetail(missionId: id);
      if (!_disposed && detail != null) await publish(detail);
    } catch (_) {
      // 主动建议失败不阻塞任务写入。
    }
  }

  Future<void> _checkExecution(MissionDetail detail) async {
    final missionId = detail.mission.id;
    final events = detail.events;
    if (events.isEmpty) return;
    if (detail.failures.isNotEmpty) await _publishFailure(detail);
    if (_disposed || events.last.type == ExecutionEventType.end) return;
    final startIndex = events.lastIndexWhere(
      (e) => e.type == ExecutionEventType.start,
    );
    if (startIndex < 0) return;
    final start = events[startIndex];
    final cycle = events.skip(startIndex);
    if (!_isStuck(cycle)) return;
    final now = _now();
    await _store.upsert(
      ProactiveInboxDraft(
        id: '$missionId:stuck:${start.id}',
        kind: ProactiveInboxKind.recover,
        missionId: missionId,
        goalId: detail.mission.goalId,
        analysisVersion: detail.lastSequence,
        dedupeKey: '$missionId:stuck:${start.id}',
        expiresAt: now + 2 * 60 * 60 * 1000,
      ),
      now: now,
    );
    await kick();
  }

  /// 材料截止临近：每任务+截止时刻只入箱一次，统一经 ProactivePlanner 按当前角色评估。
  Future<void> onEvidenceNearDeadline(String missionId, DateTime deadlineAt) =>
      _track(
        _signal(missionId, (detail) async {
          final now = _now();
          final key =
              '$missionId:evidence:${deadlineAt.millisecondsSinceEpoch}';
          await _store.upsert(
            ProactiveInboxDraft(
              id: key,
              kind: ProactiveInboxKind.recover,
              missionId: missionId,
              goalId: detail.mission.goalId,
              analysisVersion: detail.lastSequence,
              dedupeKey: key,
            ),
            now: now,
          );
          await kick();
        }),
      );

  /// 失败事实（含材料超时）按任务和最后事件序号去重，统一经 ProactivePlanner 按当前角色评估。
  Future<void> onEvidenceFailed(String missionId) =>
      _track(_signal(missionId, _publishFailure));

  Future<void> _publishFailure(MissionDetail detail) async {
    if (detail.failures.isEmpty) return;
    final missionId = detail.mission.id;
    final sequence = detail.lastSequence;
    final now = _now();
    final key = '$missionId:evidence-failed:$sequence';
    await _store.upsert(
      ProactiveInboxDraft(
        id: key,
        kind: ProactiveInboxKind.recover,
        missionId: missionId,
        goalId: detail.mission.goalId,
        analysisVersion: sequence,
        dedupeKey: key,
      ),
      now: now,
    );
    await kick();
  }

  /// 单次串行消费；空闲时不轮询，主会话忙时仅挂单次退避唤醒。
  Future<void> kick() {
    if (_disposed || !_started || _active != null) {
      return Future.value();
    }
    if (_mainBusy()) {
      _armConsumeRetry();
      return Future.value();
    }
    _consumeTimer?.cancel();
    _consumeTimer = null;
    final future = _consumeOnce();
    _active = future;
    return future.whenComplete(() {
      if (identical(_active, future)) _active = null;
    });
  }

  void _armConsumeRetry([Duration? delay]) {
    if (_disposed || _consumeTimer?.isActive == true) return;
    _consumeTimer = Timer(delay ?? _consumeInterval, () {
      _consumeTimer = null;
      unawaited(kick());
    });
  }

  Future<void> _consumeOnce() async {
    var consumed = false;
    try {
      final item = await _store.claimNext(now: _now());
      if (item == null) return;
      if (_disposed) {
        await _safeRelease(item.id, _now());
        return;
      }
      consumed = true;
      await _generate(item);
    } finally {
      if (consumed && !_disposed) {
        if (_mainBusy()) {
          _armConsumeRetry();
        } else {
          _scheduleKick();
        }
      }
    }
  }

  Future<void> _generate(ProactiveInboxItem item) async {
    var now = _now();
    try {
      final result = await _planner.generate(item);
      if (_disposed) {
        await _safeRelease(item.id, _now());
        return;
      }
      now = _now();
      if (!await _isCurrentGeneration(item, now: now)) return;
      if (result.isNoAction) {
        await _store.expireById(item.id, now: now);
        return;
      }
      var question = result.question;
      var quickReplies = result.quickReplies;
      var draftPlanJson = result.draftPlanJson;
      var appliedReceipt = false;
      if (result.decision == ProactiveDecision.directPlan &&
          draftPlanJson != null &&
          _tryAutoApply != null) {
        _autoApplyingIds.add(item.id);
        final Map<String, Object?>? receipt;
        try {
          receipt = await _tryAutoApply(item, draftPlanJson);
        } finally {
          _autoApplyingIds.remove(item.id);
        }
        if (receipt != null) {
          appliedReceipt = true;
          question = '已自动调整后续排期：$question';
          quickReplies = const ['撤销本次调整'];
          draftPlanJson = jsonEncode(receipt);
        }
      }
      now = _now();
      if (!appliedReceipt && !await _isCurrentGeneration(item, now: now)) {
        return;
      }
      await _store.completeGeneration(
        item.id,
        question: question,
        quickRepliesJson: jsonEncode(quickReplies),
        draftPlanJson: draftPlanJson,
        now: now,
      );
    } on AnalysisInterrupted {
      await _safeRelease(item.id, now);
    } on ProactivePaused {
      await _safeRelease(item.id, now);
    } catch (error) {
      now = _now();
      final current = await _store.findById(item.id);
      if (current?.status != ProactiveInboxStatus.generating) return;
      final attempts = item.attempts;
      final index = (attempts - 1).clamp(0, _backoff.length - 1);
      await _safeFail(
        item.id,
        error: userErrorMessage(error, fallback: '主动建议生成失败，稍后自动重试'),
        availableAt: now + _backoff[index].inMilliseconds,
        now: now,
      );
    }
  }

  Future<void> _safeRelease(String id, int now) async {
    try {
      await _store.releaseGenerating(id, now: now);
    } catch (_) {
      // 已被用户处理或过期时不再写；下一轮维护清理。
    }
  }

  Future<void> _safeFail(
    String id, {
    required String error,
    required int availableAt,
    required int now,
  }) async {
    try {
      await _store.failGeneration(
        id,
        error: error,
        availableAt: availableAt,
        now: now,
      );
    } catch (_) {
      // 状态已被并发变更时保持原状。
    }
  }

  /// 过期清理、孤儿任务/目标失效与失败重试。
  Future<void> _maintain() async {
    if (_disposed || _maintaining) return;
    _maintaining = true;
    try {
      final now = _now();
      final instant = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      await _store.expireDue(now: now);
      final followUps = await _findFlexibleFollowUps(instant);
      if (_disposed) return;
      // 执行中的任务由事实驱动受阻信号；去重键保证重复对账不重复入箱。
      final active = await _missions.reader.findActive();
      if (_disposed) return;
      for (final detail in active) {
        await _checkExecution(detail);
        if (_disposed) return;
      }
      final items = await _store.list(statuses: _activeStatuses);
      if (_disposed) return;
      final detailByMission = <String, ScheduledMission>{
        for (final detail in active) detail.mission.id: detail,
      };
      for (final candidate in followUps.values) {
        detailByMission[candidate.detail.mission.id] = candidate.detail;
      }
      final goalExists = <String, bool>{};
      for (final item in items) {
        var detail = detailByMission[item.missionId];
        detail ??= await _missions.findDetail(missionId: item.missionId);
        if (detail == null) {
          if (!_hasUndoReceipt(item)) {
            await _store.expireById(item.id, now: now);
          }
          continue;
        }
        detailByMission[item.missionId] = detail;
        final followUp = FlexibleFollowUpIdentity.fromItem(item);
        if (followUp != null &&
            !_autoApplyingIds.contains(item.id) &&
            !_hasUndoReceipt(item) &&
            !followUp.isCurrent(detail, instant)) {
          await _store.expireById(item.id, now: now);
          continue;
        }
        final goalId = item.goalId;
        if (goalId == null) continue;
        var goalAlive = goalExists[goalId];
        if (goalAlive == null) {
          goalAlive = await _goals.reader.findById(goalId) != null;
          goalExists[goalId] = goalAlive;
        }
        if (!goalAlive) {
          if (!_hasUndoReceipt(item)) {
            await _store.expireById(item.id, now: now);
          }
        }
      }
      if (_disposed) return;
      for (final candidate in followUps.values) {
        final detail = candidate.detail;
        await _store.upsert(
          ProactiveInboxDraft(
            id: candidate.identity.id,
            kind: ProactiveInboxKind.recover,
            missionId: detail.mission.id,
            goalId: detail.mission.goalId,
            analysisVersion: detail.schedule.revisionNumber,
            dedupeKey: candidate.identity.id,
          ),
          now: now,
        );
      }
      final retryable = items.where(
        (item) =>
            item.status == ProactiveInboxStatus.failed &&
            item.attempts < _maxAttempts &&
            item.availableAt <= now,
      );
      var retried = false;
      for (final item in retryable) {
        try {
          await _store.retryFailed(item.id, now: now);
          retried = true;
        } catch (_) {
          // 已被并发处理，跳过。
        }
      }
      if ((retried || followUps.isNotEmpty) && !_disposed) unawaited(kick());
    } catch (_) {
      // 维护失败不影响后续计时器轮次。
    } finally {
      _maintaining = false;
    }
  }

  Future<bool> _isCurrentGeneration(
    ProactiveInboxItem item, {
    required int now,
  }) async {
    final current = await _store.findById(item.id);
    if (current?.status != ProactiveInboxStatus.generating) return false;
    final followUp = FlexibleFollowUpIdentity.fromItem(item);
    if (followUp == null) return true;
    final detail = await _missions.findDetail(missionId: item.missionId);
    final instant = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
    if (detail != null && followUp.isCurrent(detail, instant)) return true;
    await _store.expireById(item.id, now: now);
    return false;
  }

  bool _hasUndoReceipt(ProactiveInboxItem item) =>
      item.draftPlanJson != null &&
      item.question?.startsWith('已自动调整后续排期：') == true &&
      item.quickReplies.length == 1 &&
      item.quickReplies.single == '撤销本次调整';

  Future<Map<String, _FlexibleFollowUpCandidate>> _findFlexibleFollowUps(
    DateTime instant,
  ) async {
    final byIdentity = <String, _FlexibleFollowUpCandidate>{};
    final byMission = <String, ScheduledMission>{};
    for (final date in _utcDateNeighborhood(instant)) {
      final scheduled = await _missions.findScheduledOn(scheduledDate: date);
      for (final detail in scheduled) {
        if (detail.schedule.timePolicy != TimePolicy.flexible) continue;
        final identity = FlexibleFollowUpIdentity(
          missionId: detail.mission.id,
          scheduleId: detail.schedule.id,
          stage: FlexibleFollowUpStage.evening,
        );
        if (!identity.isCurrent(detail, instant)) continue;
        byIdentity[identity.id] = _FlexibleFollowUpCandidate(
          identity: identity,
          detail: detail,
        );
        byMission[detail.mission.id] = detail;
      }
    }

    var offset = 0;
    while (true) {
      final page = await _missions.findOverdueFlexible(
        limit: 100,
        offset: offset,
      );
      for (final detail in page.items) {
        final identity = FlexibleFollowUpIdentity(
          missionId: detail.mission.id,
          scheduleId: detail.schedule.id,
          stage: FlexibleFollowUpStage.morning,
        );
        if (!identity.isCurrent(detail, instant)) continue;
        byIdentity[identity.id] = _FlexibleFollowUpCandidate(
          identity: identity,
          detail: detail,
        );
        byMission[detail.mission.id] = detail;
      }
      final nextOffset = page.nextOffset;
      if (nextOffset == null || nextOffset <= offset) break;
      offset = nextOffset;
    }

    final existing = await _store.list(statuses: _activeStatuses);
    for (final item in existing) {
      final identity = FlexibleFollowUpIdentity.fromItem(item);
      if (identity == null || _autoApplyingIds.contains(item.id)) continue;
      final detail =
          byMission[item.missionId] ??
          await _missions.findDetail(missionId: item.missionId);
      if (_hasUndoReceipt(item) ||
          (detail != null && identity.isCurrent(detail, instant))) {
        continue;
      }
      await _store.expireById(item.id, now: instant.millisecondsSinceEpoch);
    }
    return byIdentity;
  }

  List<String> _utcDateNeighborhood(DateTime instant) {
    final date = DateTime.utc(instant.year, instant.month, instant.day);
    return [
      for (var dayOffset = -1; dayOffset <= 1; dayOffset++)
        _formatDate(date.add(Duration(days: dayOffset))),
    ];
  }

  String _formatDate(DateTime date) => FlexibleFollowUpIdentity.dateKey(date);

  void _scheduleReconcile() {
    if (_disposed) return;
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(
      _reconcileDebounce,
      () => unawaited(_track(_maintain())),
    );
  }

  void _scheduleKick() {
    if (_disposed) return;
    _kickTimer?.cancel();
    _kickTimer = Timer(Duration.zero, () => unawaited(kick()));
  }

  /// 停止计时器与订阅；数据库与 Store 由装配方关闭。
  Future<void> dispose() => _closing ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _started = false;
    _kickTimer?.cancel();
    _consumeTimer?.cancel();
    _maintenanceTimer?.cancel();
    _reconcileTimer?.cancel();
    await _missionSubscription?.cancel();
    await _goalSubscription?.cancel();
    await Future.wait([..._pending, ?_active]);
  }

  int _now() => _clock().millisecondsSinceEpoch;

  /// 两次暂停、两次延长或一次超过 15 分钟的暂停均提示受阻。
  bool _isStuck(Iterable<ExecutionEvent> cycle) {
    var extensions = 0;
    DateTime? pausedAt;
    var pauses = 0;
    for (final event in cycle) {
      switch (event.type) {
        case ExecutionEventType.pause:
          if (++pauses >= 2) return true;
          pausedAt = event.occurredAt;
        case ExecutionEventType.extend:
          if (++extensions >= 2) return true;
        case ExecutionEventType.resume ||
            ExecutionEventType.end ||
            ExecutionEventType.stop:
          if (pausedAt != null &&
              event.occurredAt.difference(pausedAt) >
                  const Duration(minutes: 15)) {
            return true;
          }
          pausedAt = null;
        default:
          break;
      }
    }
    return pausedAt != null &&
        _clock().difference(pausedAt) > const Duration(minutes: 15);
  }
}

class _FlexibleFollowUpCandidate {
  const _FlexibleFollowUpCandidate({
    required this.identity,
    required this.detail,
  });

  final FlexibleFollowUpIdentity identity;
  final ScheduledMission detail;
}
