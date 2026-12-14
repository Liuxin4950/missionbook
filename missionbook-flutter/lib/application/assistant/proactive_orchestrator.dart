import 'dart:async';
import 'dart:convert';

import '../../domain/entities/execution_entities.dart';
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
  bool _running = false;
  bool _disposed = false;

  /// 启动恢复、订阅与计时器安装；重复调用无副作用。
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    final now = _now();
    await _store.recoverGenerating(now: now);
    await _store.expireDue(now: now);
    _missionSubscription = _missions.changes.listen(
      (_) => _scheduleReconcile(),
    );
    _goalSubscription = _goals.changes.listen((_) => _scheduleReconcile());
    _consumeTimer = Timer.periodic(_consumeInterval, (_) => unawaited(kick()));
    _maintenanceTimer = Timer.periodic(
      _maintenanceInterval,
      (_) => unawaited(_maintain()),
    );
    unawaited(kick());
  }

  /// 评价发布后按 `missionId:analysisVersion` 幂等入箱。
  Future<void> onAnalysisPublished(AnalysisWork work) async {
    if (_disposed || work.scope.name != 'mission') return;
    try {
      final detail = await _missions.findDetail(missionId: work.id);
      if (detail == null) return;
      final hasEnd = detail.events.any((e) => e.type == ExecutionEventType.end);
      if (!hasEnd) return;
      final blocked =
          detail.failures.isNotEmpty ||
          detail.completionReport?.userReportedResult ==
              UserReportedResult.notCompleted;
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

  /// 执行事实变化后的受阻信号：同一执行周期去重，只入箱一次。
  Future<void> onExecutionChanged(String missionId) async {
    if (_disposed) return;
    try {
      final detail = await _missions.findDetail(missionId: missionId);
      if (detail == null || detail.events.isEmpty) return;
      if (detail.failures.isNotEmpty) await onEvidenceFailed(missionId);
      if (detail.events.last.type == ExecutionEventType.end) return;
      final events = detail.events;
      var startIndex = -1;
      for (var index = events.length - 1; index >= 0; index--) {
        if (events[index].type == ExecutionEventType.start) {
          startIndex = index;
          break;
        }
      }
      if (startIndex < 0) return;
      final start = events[startIndex];
      final cycle = events.sublist(startIndex);
      var pauses = 0;
      var extensions = 0;
      for (final event in cycle) {
        if (event.type == ExecutionEventType.pause) pauses++;
        if (event.type == ExecutionEventType.extend) extensions++;
      }
      if (pauses < 2 && extensions < 2 && !_hasLongPause(cycle)) return;
      final now = _now();
      await _store.publishReady(
        ProactiveInboxDraft(
          id: '$missionId:stuck:${start.id}',
          kind: ProactiveInboxKind.recover,
          missionId: missionId,
          goalId: detail.mission.goalId,
          analysisVersion: detail.lastSequence,
          dedupeKey: '$missionId:stuck:${start.id}',
          expiresAt: now + 2 * 60 * 60 * 1000,
        ),
        question: '这个任务已暂停/延长多次，似乎遇到卡点。要拆小当前步骤吗？',
        quickRepliesJson: _encodeQuickReplies(const [
          '拆成 15 分钟第一步',
          '顺延到明天并减量',
          '调整验收标准',
        ]),
        now: now,
      );
      await kick();
    } catch (_) {
      // 信号失败不阻塞任务写入；下一轮 mission changes 会再对账。
    }
  }

  /// 材料截止临近：每任务+截止时刻只入箱一次。
  Future<void> onEvidenceNearDeadline(
    String missionId,
    DateTime deadlineAt,
  ) async {
    if (_disposed) return;
    try {
      final detail = await _missions.findDetail(missionId: missionId);
      if (detail == null) return;
      final now = _now();
      final key = '$missionId:evidence:${deadlineAt.millisecondsSinceEpoch}';
      await _store.publishReady(
        ProactiveInboxDraft(
          id: key,
          kind: ProactiveInboxKind.recover,
          missionId: missionId,
          goalId: detail.mission.goalId,
          analysisVersion: detail.lastSequence,
          dedupeKey: key,
        ),
        question: '材料截止还剩不到 30 分钟，要现在补交还是让 AI 帮你整理记录？',
        quickRepliesJson: _encodeQuickReplies(const ['去补交材料', '让 AI 整理记录']),
        now: now,
      );
      await kick();
    } catch (_) {
      // 同上：调度器下一轮会再次尝试。
    }
  }

  /// 失败事实（含材料超时）：按任务+最后事件序号只入箱一次。
  Future<void> onEvidenceFailed(String missionId) async {
    if (_disposed) return;
    try {
      final detail = await _missions.findDetail(missionId: missionId);
      if (detail == null || detail.failures.isEmpty) return;
      final sequence = detail.lastSequence;
      final now = _now();
      final key = '$missionId:evidence-failed:$sequence';
      await _store.publishReady(
        ProactiveInboxDraft(
          id: key,
          kind: ProactiveInboxKind.recover,
          missionId: missionId,
          goalId: detail.mission.goalId,
          analysisVersion: sequence,
          dedupeKey: key,
        ),
        question: '材料举证超时了，先补交记录还是调整验收标准？',
        quickRepliesJson: _encodeQuickReplies(const [
          '重试材料任务',
          '让 AI 整理已有记录',
          '调整验收标准',
        ]),
        now: now,
      );
      await kick();
    } catch (_) {
      // 失败信号同样不阻塞任务写入。
    }
  }

  /// 单次串行消费；空闲或主会话忙时不 claim。
  Future<void> kick() {
    if (_disposed || !_started || _running || _mainBusy()) {
      return Future.value();
    }
    final future = _consumeOnce();
    _active = future;
    return future.whenComplete(() {
      if (identical(_active, future)) _active = null;
    });
  }

  Future<void> _consumeOnce() async {
    _running = true;
    var consumed = false;
    try {
      final item = await _store.claimNext(now: _now());
      if (item == null) return;
      consumed = true;
      await _generate(item);
    } finally {
      _running = false;
      if (consumed && !_disposed && !_mainBusy()) _scheduleKick();
    }
  }

  Future<void> _generate(ProactiveInboxItem item) async {
    var now = _now();
    try {
      final result = await _planner.generate(item);
      if (result.isNoAction) {
        await _store.expireById(item.id, now: now);
        return;
      }
      var question = result.question;
      var quickReplies = result.quickReplies;
      var draftPlanJson = result.draftPlanJson;
      if (result.decision == ProactiveDecision.directPlan &&
          draftPlanJson != null &&
          _tryAutoApply != null) {
        final receipt = await _tryAutoApply(item, draftPlanJson);
        if (receipt != null) {
          question = '已自动调整后续排期：$question';
          quickReplies = const ['撤销本次调整'];
          draftPlanJson = jsonEncode(receipt);
        }
      }
      await _store.completeGeneration(
        item.id,
        question: question,
        quickRepliesJson: _encodeQuickReplies(quickReplies),
        draftPlanJson: draftPlanJson,
        now: now,
      );
    } on AnalysisInterrupted {
      await _safeRelease(item.id, now);
    } on ProactivePaused {
      await _safeRelease(item.id, now);
    } catch (error) {
      now = _now();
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
    if (_disposed) return;
    try {
      final now = _now();
      await _store.expireDue(now: now);
      // 执行中的任务由事实驱动受阻信号；去重键保证重复对账不重复入箱。
      final active = await _missions.findActive();
      if (_disposed) return;
      for (final detail in active) {
        await onExecutionChanged(detail.mission.id);
        if (_disposed) return;
      }
      final items = await _store.list(statuses: _activeStatuses);
      if (_disposed || items.isEmpty) return;
      final missionExists = <String, bool>{};
      final goalExists = <String, bool>{};
      for (final item in items) {
        var exists = missionExists[item.missionId];
        if (exists == null) {
          exists =
              await _missions.findDetail(missionId: item.missionId) != null;
          missionExists[item.missionId] = exists;
        }
        if (!exists) {
          await _store.expireForMission(item.missionId, now: now);
          continue;
        }
        final goalId = item.goalId;
        if (goalId == null) continue;
        var goalAlive = goalExists[goalId];
        if (goalAlive == null) {
          goalAlive = await _goals.findById(goalId) != null;
          goalExists[goalId] = goalAlive;
        }
        if (!goalAlive) {
          await _store.expireForGoal(goalId, now: now);
        }
      }
      if (_disposed) return;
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
      if (retried && !_disposed) unawaited(kick());
    } catch (_) {
      // 维护失败不影响后续计时器轮次。
    }
  }

  void _scheduleReconcile() {
    if (_disposed) return;
    _reconcileTimer?.cancel();
    _reconcileTimer = Timer(_reconcileDebounce, () => unawaited(_maintain()));
  }

  void _scheduleKick() {
    if (_disposed) return;
    _kickTimer?.cancel();
    _kickTimer = Timer(Duration.zero, () => unawaited(kick()));
  }

  /// 停止计时器与订阅；数据库与 Store 由装配方关闭。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _started = false;
    _kickTimer?.cancel();
    _consumeTimer?.cancel();
    _maintenanceTimer?.cancel();
    _reconcileTimer?.cancel();
    await _missionSubscription?.cancel();
    await _goalSubscription?.cancel();
    final active = _active;
    if (active != null) await active;
  }

  int _now() => _clock().millisecondsSinceEpoch;

  /// 一次执行周期内存在超过 15 分钟的暂停（含仍未 resume 的当前暂停）。
  bool _hasLongPause(List<ExecutionEvent> cycle) {
    final now = _clock();
    for (var index = 0; index < cycle.length; index++) {
      final pause = cycle[index];
      if (pause.type != ExecutionEventType.pause) continue;
      DateTime? until;
      for (var next = index + 1; next < cycle.length; next++) {
        final type = cycle[next].type;
        if (type == ExecutionEventType.resume ||
            type == ExecutionEventType.end ||
            type == ExecutionEventType.stop) {
          until = cycle[next].occurredAt;
          break;
        }
      }
      final end = until ?? now;
      if (end.isAfter(pause.occurredAt) &&
          end.difference(pause.occurredAt) > const Duration(minutes: 15)) {
        return true;
      }
    }
    return false;
  }

  String _encodeQuickReplies(List<String> replies) => jsonEncode(replies);
}
