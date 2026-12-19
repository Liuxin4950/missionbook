import '../errors/user_error_message.dart';
import 'dart:async';
import 'notification_ports.dart';
import '../lifecycle/close_resources.dart';
import 'package:flutter/foundation.dart';

import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/notifications/notification_models.dart';
import '../missions/mission_service.dart';

/// 通知动作的执行结论：事实类动作的成败、以及需要 UI 接手的部分。
enum NotificationActionResult {
  /// 动作已通过 MissionService 工作流完成。
  handled,

  /// 前置条件过期（旧 sequence/阶段已变）：提示刷新，不允许旧按钮改后来状态。
  stale,

  /// 停止动作在 PAUSE 后需要打开 END 确认（取消确认保持 PAUSED）。
  openEndConfirm,

  /// 保存提醒偏好失败：必须提示，不能假装延后成功（§7.1）。
  preferenceSaveFailed,

  // 点击通知正文只进入任务，不代替用户按事实动作按钮。
  openMission,

  actionFailed,
}

/// 需要 UI 接手的通知动作：外壳订阅后打开 END 确认或提示刷新（§7.2）。
class NotificationUiAction {
  const NotificationUiAction(this.missionId, this.result, {this.message});
  final String missionId;
  final NotificationActionResult result;
  final String? message;
}

/// 提醒调度编排：订阅任务变更、启动对账、延后偏好、执行通知刷新。
///
/// 业务事实一律经 MissionService 工作流写入（与前台按钮同一路径），
/// 本服务只整理提醒投影与本地偏好，不写数据库（§7.2）。
class AppNotificationService {
  AppNotificationService({
    required MissionService missions,
    required ReminderStorePort store,
    required NotificationDispatcher dispatcher,
    required DateTime Function() now,
  }) : _missions = missions,
       _store = store,
       _dispatcher = dispatcher,
       _now = now;

  final MissionService _missions;
  final ReminderStorePort _store;
  final NotificationDispatcher _dispatcher;

  // 与仓储同款的可控时钟；测试注入假时钟，业务时刻不散落 DateTime.now()。
  final DateTime Function() _now;
  StreamSubscription<void>? _changes;
  Future<void>? _refreshing;
  bool _refreshAgain = false;
  bool _disposed = false;
  Future<void>? _closing;
  Future<void> _actions = Future<void>.value();
  // 记录已派发的执行通知签名，避免其他任务变更或刷新时重复覆盖运行中的通知与小米焦点岛。
  final Map<String, String> _lastExecutionSignatures = {};
  final _settingsChanges = StreamController<void>.broadcast();
  Stream<void> get settingsChanges => _settingsChanges.stream;
  int get reminderLeadMinutes => _store.reminderLeadMinutes;
  bool get supportsScheduling => _dispatcher.supportsScheduling;

  Future<void> setReminderLeadMinutes(int minutes) async {
    if (_disposed) throw StateError('提醒服务已关闭');
    await _store.setReminderLeadMinutes(minutes);
    if (_disposed) return;
    _settingsChanges.add(null);
    try {
      await refresh();
    } catch (error) {
      reportFailure(
        userErrorMessage(error, fallback: '提醒设置已保存，但系统提醒更新失败，请刷新重试'),
      );
    }
  }

  final _pendingUiActions = <NotificationUiAction>[];
  bool _uiQueueOverflowed = false;

  // UI 意图广播：事实动作在服务里完成，需要界面接手的部分交回外壳。
  final _uiActions = StreamController<NotificationUiAction>.broadcast();
  Stream<NotificationUiAction> get uiActions => _uiActions.stream;

  /// 队列满后是否丢弃过旧动作；消费一次后清除，保证提示不重复。
  bool get uiQueueOverflowed => _uiQueueOverflowed;

  List<NotificationUiAction> takePendingUiActions() {
    final actions = List<NotificationUiAction>.of(_pendingUiActions);
    _pendingUiActions.clear();
    return actions;
  }

  /// 队列丢弃旧动作后返回一次提示；读取即清标志，消费端不会重复提示。
  String? consumeUiQueueOverflowNotice() {
    if (!_uiQueueOverflowed) return null;
    _uiQueueOverflowed = false;
    return '部分旧通知操作已丢弃，请核对当前任务';
  }

  void _emit(NotificationUiAction action) {
    if (_disposed || _uiActions.isClosed) return;
    if (_pendingUiActions.length >= 64) {
      _pendingUiActions.removeAt(0);
      _uiQueueOverflowed = true;
    }
    _pendingUiActions.add(action);
    _uiActions.add(action);
  }

  /// 挂接变更流并做一次启动对账；App 启动/回前台都调用它。
  Future<void> start() async {
    if (_disposed) return;
    _lastExecutionSignatures.clear();
    await _store.load();
    if (_disposed) return;
    _settingsChanges.add(null);
    _changes ??= _missions.changes.listen((_) {
      unawaited(
        refresh().catchError((Object error) {
          reportFailure(userErrorMessage(error, fallback: '提醒更新失败，请稍后重试'));
        }),
      );
    });
    await refresh();
  }

  /// 对账 + 全量重排（幂等，重启安全）。只整理提醒，不写任何业务事实。
  Future<void> refresh() {
    if (_disposed) return Future.value();
    _refreshAgain = true;
    return _refreshing ??= _runRefresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _runRefresh() async {
    do {
      _refreshAgain = false;
      final missions = await _missions.reader.findReminderCandidates();
      final current = missions.map((detail) => detail.mission.id).toSet();
      final hasRunning = missions.any(
        (item) => item.phase == MissionPhase.running,
      );
      // 候选查询有条数上限，落榜不等于任务消失：按编号重读真实事实，
      // 只有确实已删除的才清理，其余继续同步，避免远期固定任务被撤销提醒。
      // 旧版没有跟踪弹性任务，仍可从持久化的执行通知编号恢复。
      final dropped = {
        ..._store.synchronizedMissions,
        for (final key in _store.notificationIds.keys)
          if (key.startsWith('mission-') &&
              key.endsWith('-execution') &&
              key.length > 18)
            key.substring('mission-'.length, key.length - '-execution'.length),
      }.difference(current);
      final revived = dropped.isEmpty
          ? const <MissionDetail>[]
          : await _missions.reader.findDetailsByIds(dropped.toList());
      final found = {for (final detail in revived) detail.mission.id};
      for (final id in dropped.difference(found)) {
        await _cancelStartReminders(id);
        final execution = _store.notificationIds[_executionKey(id)];
        if (execution != null) await _dispatcher.cancel(execution);
        _lastExecutionSignatures.remove(id);
        await _store.discard(id);
        await _store.forgetNotificationIds(
          _store.notificationIds.keys.where(
            (key) => key.startsWith('mission-$id-'),
          ),
        );
      }
      final tracked = <String>{
        for (final detail in [...missions, ...revived])
          if (_needsReminderTracking(detail)) detail.mission.id,
      };
      for (final detail in [...missions, ...revived]) {
        await _syncOne(detail, hasRunning: hasRunning);
      }
      // 只记录之后仍可能需要提醒的任务；已结束、已取消或没有固定排期的任务
      // 再留在集合里，重启后会不断被 findDetailsByIds 重新读取，集合无界增长。
      await _store.rememberSynchronizedMissions(tracked);
    } while (_refreshAgain && !_disposed);
  }

  static bool _needsReminderTracking(MissionDetail detail) {
    final started = detail.events.isNotEmpty;
    final ended = started && detail.events.last.type == ExecutionEventType.end;
    return !ended &&
        detail.phase != MissionPhase.cancelled &&
        (started || detail.schedule.fixedStartAt != null);
  }

  void reportFailure(String message) {
    _emit(
      NotificationUiAction(
        '',
        NotificationActionResult.actionFailed,
        message: message,
      ),
    );
  }

  Future<void> _cancelStartReminders(
    String missionId, {
    String? keepKey,
    Set<String> retainedKeys = const {},
  }) async {
    final prefix = 'mission-$missionId-startReminder-';
    final removed = <String>[];
    for (final entry in _store.notificationIds.entries) {
      if (entry.key.startsWith(prefix) && entry.key != keepKey) {
        await _dispatcher.cancel(entry.value);
        if (!retainedKeys.contains(entry.key)) removed.add(entry.key);
      }
    }
    await _store.forgetNotificationIds(removed);
  }

  Future<void> _syncOne(
    MissionDetail detail, {
    required bool hasRunning,
  }) async {
    final missionId = detail.mission.id;
    final started = detail.events.isNotEmpty;
    final ended = started && detail.events.last.type == ExecutionEventType.end;
    final cancelled = detail.phase == MissionPhase.cancelled;
    final scheduled = detail.schedule.fixedStartAt;
    final minutes = _store.reminderLeadMinutes;
    final remindAt = scheduled?.subtract(
      Duration(minutes: minutes < 0 ? 0 : minutes),
    );
    final waiting =
        !started &&
        !cancelled &&
        scheduled != null &&
        !scheduled.isAfter(_now()) &&
        scheduled
            .add(Duration(minutes: detail.schedule.plannedDurationMinutes))
            .isAfter(_now()) &&
        hasRunning;
    final waitingKey = '${_key(missionId, detail.schedule.id)}-waiting';
    String? keepReminderKey;
    if (waiting) {
      keepReminderKey = waitingKey;
    } else if (!started && !cancelled && scheduled != null && minutes >= 0) {
      keepReminderKey = _key(missionId, detail.schedule.id);
    }
    await _cancelStartReminders(
      missionId,
      keepKey: keepReminderKey,
      retainedKeys: !started && !cancelled && scheduled != null
          ? {_key(missionId, detail.schedule.id), waitingKey}
          : const {},
    );
    if (cancelled || ended) {
      // 已结束/已取消：开始提醒与执行通知一并清理（§7.2：END 后清理执行通知）。
      final executionId = _store.notificationIds[_executionKey(missionId)];
      if (executionId != null) await _dispatcher.cancel(executionId);
      _lastExecutionSignatures.remove(missionId);
      await _store.discard(missionId);
      await _store.forgetNotificationIds([_executionKey(missionId)]);
      return;
    }
    if (started) {
      // 执行通知：仅在执行状态/内容确实变化时重发，避免其他任务刷新时打断小米焦点通知。
      await _store.discard(missionId);
      final request = await _executionNotification(detail);
      final signature = _executionSignature(request);
      if (_lastExecutionSignatures[missionId] != signature) {
        await _dispatcher.show(request);
        _lastExecutionSignatures[missionId] = signature;
      }
      return;
    }
    // 未开始（含 reset 回未开始）：撤销任何残留的执行通知。
    final staleExecutionId = _store.notificationIds[_executionKey(missionId)];
    if (staleExecutionId != null) {
      if (scheduled == null || _lastExecutionSignatures.containsKey(missionId)) {
        await _dispatcher.cancel(staleExecutionId);
      }
      _lastExecutionSignatures.remove(missionId);
    }
    if (scheduled != null && !cancelled) {
      await _store.notificationIdOf(_executionKey(missionId));
      await _store.notificationIdOf(waitingKey);
    }
    // FLEXIBLE 不安排开始提醒（§7.1），同时清理固定转弹性遗留的执行通知编号，防止永久重查。
    if (scheduled == null) {
      await _store.discard(missionId);
      await _store.forgetNotificationIds([_executionKey(missionId)]);
      return;
    }
    // 版本变化时旧延后与送达状态一并作废，杜绝旧延后用在新版本上。
    await _store.register(
      missionId: missionId,
      scheduleRevisionId: detail.schedule.id,
    );
    final pref = _store.preferenceOf(missionId);
    if (waiting) {
      if (pref?.waitingDelivered != true) {
        await _dispatcher.show(
          ReminderRequest(
            idempotencyKey: waitingKey,
            notificationId: await _store.notificationIdOf(waitingKey),
            missionId: missionId,
            scheduleRevisionId: detail.schedule.id,
            kind: ReminderKind.upcomingReminder,
            title: detail.mission.title,
            body: '待开始 · 其他任务执行中',
            expectedSequence: detail.lastSequence,
            candidateEventIds: const {},
          ),
        );
        await _store.markWaitingDelivered(missionId);
      }
      return;
    }
    if (minutes < 0) return;

    // 提前提醒与自动开始独立；历史延后偏好不再覆盖任务计划。
    final effective = remindAt!;
    final request = await _startReminder(detail, effective);
    if (effective.isAfter(_now())) {
      // 未来提醒：同幂等键覆盖调度；送达标记只影响补发，不影响重排。
      await _dispatcher.schedule(request);
      return;
    }
    // 过期：未送达补发一次并标记；已送达不反复弹出（§7.1）。
    if (pref?.delivered != true) {
      // cancel在Android也会删除可见通知，必须先撤旧调度再显示补发。
      await _dispatcher.cancel(request.notificationId);
      await _dispatcher.show(request);
      await _store.markDelivered(missionId);
    }
  }

  /// 通知按钮与前台按钮走同一工作流，空动作只打开任务。
  ///
  /// 写事实前校验 expectedSequence；停止写 PAUSE 后交回 UI 打开 END 确认。
  Future<NotificationActionResult> handleAction(
    ReminderRequest request, {
    required String actionId,
  }) {
    if (_disposed) return Future.value(NotificationActionResult.stale);
    final result = _actions.then(
      (_) => _handleAction(request, actionId: actionId),
    );
    _actions = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<NotificationActionResult> _handleAction(
    ReminderRequest request, {
    required String actionId,
  }) async {
    NotificationActionResult result;
    String? message;
    try {
      result = await _act(request, actionId: actionId);
    } on ExecutionConflict catch (error) {
      result = NotificationActionResult.stale;
      message = error.message;
    } on Object catch (error) {
      result = NotificationActionResult.actionFailed;
      message = userErrorMessage(error, fallback: '通知操作未完成，请刷新后重试');
    }
    // 旧按钮提示刷新、停止后打开 END 确认：都由 UI 接手，服务不直接导航。
    if (result == NotificationActionResult.stale) {
      unawaited(
        refresh().catchError((Object error) {
          reportFailure(userErrorMessage(error, fallback: '提醒更新失败，请稍后重试'));
        }),
      );
    }
    if (result == NotificationActionResult.stale ||
        result == NotificationActionResult.openEndConfirm ||
        result == NotificationActionResult.openMission ||
        result == NotificationActionResult.preferenceSaveFailed ||
        result == NotificationActionResult.actionFailed) {
      _emit(
        NotificationUiAction(
          request.missionId,
          result,
          message:
              message ??
              (result == NotificationActionResult.preferenceSaveFailed
                  ? '延后提醒保存失败，请重试'
                  : null),
        ),
      );
    }
    return result;
  }

  Future<NotificationActionResult> _act(
    ReminderRequest request, {
    required String actionId,
  }) async {
    final detail = await _missions.findDetailAndReconcile(
      missionId: request.missionId,
    );
    if (detail == null) {
      // 任务已不存在时立即撤销前台点击到的残留通知。
      await _dispatcher.cancel(request.notificationId);
      _lastExecutionSignatures.remove(request.missionId);
      return NotificationActionResult.stale;
    }
    final action = actionId;
    if (action.isEmpty) return NotificationActionResult.openMission;
    final type = switch (action) {
      'stop' => ExecutionEventType.pause,
      'resume' => ExecutionEventType.resume,
      _ => null,
    };
    final candidate =
        request.candidateEventIds[action == 'stop' ? 'pause' : action];
    // 已提交的同一候选动作直接结束，不再次打开END确认或提示过期。
    if (candidate != null &&
        detail.events.any(
          (event) =>
              event.id == candidate &&
              event.type == type &&
              event.sequence == request.expectedSequence + 1,
        )) {
      return NotificationActionResult.handled;
    }
    if (request.scheduleRevisionId != detail.schedule.id ||
        detail.phase == MissionPhase.cancelled) {
      return NotificationActionResult.stale;
    }
    if (request.expectedSequence != detail.lastSequence) {
      return NotificationActionResult.stale;
    }
    switch (action) {
      case 'resume':
        if (request.kind != ReminderKind.executionPaused ||
            detail.phase != MissionPhase.paused) {
          return NotificationActionResult.stale;
        }
        await _missions.execute(
          _missions.prepareExecution(
            detail: detail,
            type: ExecutionEventType.resume,
            commandId: request.candidateEventIds['resume'],
          ),
        );
        return NotificationActionResult.handled;
      case 'stop':
        if (request.kind != ReminderKind.executionRunning ||
            (detail.phase != MissionPhase.running &&
                detail.phase != MissionPhase.paused)) {
          return NotificationActionResult.stale;
        }
        // “停止”只在 RUNNING 时写 PAUSE；随后打开 END 确认由 UI 接手。
        if (detail.phase == MissionPhase.running) {
          await _missions.execute(
            _missions.prepareExecution(
              detail: detail,
              type: ExecutionEventType.pause,
              commandId: request.candidateEventIds['pause'],
            ),
          );
        }
        return NotificationActionResult.openEndConfirm;
      default:
        return NotificationActionResult.stale;
    }
  }

  Future<ReminderRequest> _startReminder(
    MissionDetail detail,
    DateTime at,
  ) async {
    final missionId = detail.mission.id;
    final key = _key(missionId, detail.schedule.id);
    final local = detail.schedule.fixedStartAt!.toLocal();
    return ReminderRequest(
      idempotencyKey: key,
      notificationId: await _store.notificationIdOf(key),
      missionId: missionId,
      scheduleRevisionId: detail.schedule.id,
      kind: ReminderKind.upcomingReminder,
      title: detail.mission.title,
      body:
          '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')} · ${detail.schedule.fixedStartAt!.isAfter(_now()) ? '即将开始' : '待开始'}',
      expectedSequence: detail.lastSequence,
      candidateEventIds: {
        'start': 'notif-start-$missionId-${detail.schedule.id}',
      },
      scheduledFor: at,
    );
  }

  /// 执行通知：RUNNING 显示「停止」、PAUSED 显示「继续」（§7.2）。
  /// 稳定候选事件 id 绑定当前 sequence：重复回调幂等，旧按钮被拒绝。
  Future<ReminderRequest> _executionNotification(MissionDetail detail) async {
    return executionReminder(
      detail,
      await _store.notificationIdOf(_executionKey(detail.mission.id)),
      now: _now(),
    );
  }

  String _executionSignature(ReminderRequest request) {
    final anchor = request.kind == ReminderKind.executionRunning &&
            request.projectedAt != null &&
            request.focusMilliseconds != null &&
            !request.clockBehind
        ? request.projectedAt!.millisecondsSinceEpoch - request.focusMilliseconds!
        : request.focusMilliseconds;
    return '${request.notificationId}|${request.scheduleRevisionId}|'
        '${request.expectedSequence}|${request.kind.name}|${request.title}|'
        '${request.body}|${request.budgetMinutes}|${request.clockBehind}|$anchor';
  }

  String _key(String missionId, String scheduleRevisionId) =>
      'mission-$missionId-startReminder-$scheduleRevisionId';

  String _executionKey(String missionId) => 'mission-$missionId-execution';

  Future<void> dispose() => _closing ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    await closeResources(
      [
        (name: 'changes', close: () async => _changes?.cancel()),
        (name: 'actions', close: () => _actions),
        (name: 'refresh', close: () async => _refreshing),
        (name: 'settings', close: _settingsChanges.close),
        (name: 'ui', close: _uiActions.close),
      ],
      onError: (name, error, stack) {
        debugPrint('提醒资源释放失败 [$name]：${error.runtimeType}\n$stack');
      },
    );
    _changes = null;
    _lastExecutionSignatures.clear();
    _pendingUiActions.clear();
  }
}
