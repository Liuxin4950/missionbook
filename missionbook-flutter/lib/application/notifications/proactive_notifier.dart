import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/entities/proactive_inbox.dart';
import '../../domain/notifications/proactive_notification.dart';
import '../assistant/proactive_inbox_store.dart';
import 'proactive_delivery_policy.dart';
import 'proactive_notification_port.dart';

/// 把主动待办队列的 `ready` 项转成系统通知。
///
/// 投递判断全部交给 [ProactiveDeliveryPolicy]；本类只负责订阅、内存去重和
/// 端口调用。前台时不发系统通知，退后台时对尚未系统通知的 ready 项重新评估。
class ProactiveNotifier {
  ProactiveNotifier({
    required ProactiveInboxStore inbox,
    required ProactiveDeliveryPolicy policy,
    required ProactiveNotificationPort port,
    required bool Function() appForeground,
  }) : _inbox = inbox,
       _policy = policy,
       _port = port,
       _appForeground = appForeground;

  final ProactiveInboxStore _inbox;
  final ProactiveDeliveryPolicy _policy;
  final ProactiveNotificationPort _port;
  final bool Function() _appForeground;

  final Set<String> _notified = <String>{};
  StreamSubscription<void>? _changes;
  bool _started = false;
  bool _closed = false;
  bool _draining = false;
  bool _drainAgain = false;

  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    _changes = _inbox.changes.listen((_) => unawaited(_scheduleDrain()));
    await _scheduleDrain();
  }

  Future<void> onForegroundChanged(bool foreground) async {
    if (_closed) return;
    // 退后台后原本只应用内展示的 ready 项需要重新走一次投递判断。
    if (!foreground) await _scheduleDrain();
  }

  Future<void> dispose() async {
    _closed = true;
    await _changes?.cancel();
    _changes = null;
  }

  Future<void> _scheduleDrain() async {
    if (_closed || !_started) return;
    if (_draining) {
      _drainAgain = true;
      return;
    }
    _draining = true;
    try {
      do {
        _drainAgain = false;
        await _drainOnce();
      } while (_drainAgain && !_closed);
    } on Object catch (error) {
      debugPrint('主动通知投递失败：$error');
    } finally {
      _draining = false;
    }
  }

  Future<void> _drainOnce() async {
    final ready = await _inbox.list(
      statuses: const {ProactiveInboxStatus.ready},
    );
    final readyIds = {for (final item in ready) item.id};
    // 已消费/忽略的待办不再保留通知，内存记录同步清理。
    for (final inboxId in _notified.toList()) {
      if (readyIds.contains(inboxId)) continue;
      _notified.remove(inboxId);
      try {
        await _port.cancel(inboxId);
      } on Object catch (error) {
        debugPrint('撤销主动通知失败：$error');
      }
    }
    if (!_port.supported) return;
    for (final item in ready) {
      if (_closed) return;
      if (_notified.contains(item.id)) continue;
      final decision = await _policy.decide(
        item,
        appForeground: _appForeground(),
      );
      if (decision != ProactiveDeliveryDecision.systemNotification) continue;
      final notice = _noticeFor(item);
      try {
        await _port.show(notice);
        await _policy.confirmDelivered(item);
        _notified.add(item.id);
      } on Object catch (error) {
        debugPrint('显示主动通知失败：$error');
      }
    }
  }

  ProactiveNotification _noticeFor(ProactiveInboxItem item) {
    final kind = switch (item.kind) {
      ProactiveInboxKind.review => ProactiveNotificationKind.review,
      ProactiveInboxKind.recover => ProactiveNotificationKind.recover,
      ProactiveInboxKind.plan => ProactiveNotificationKind.plan,
    };
    var autoApplied = false;
    var canApply = false;
    final rawDraft = item.draftPlanJson?.trim() ?? '';
    if (rawDraft.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawDraft);
        if (decoded is Map) {
          autoApplied = decoded['autoApplied'] == true;
          canApply = !autoApplied;
        }
      } catch (_) {
        // 草案格式异常时退回普通打开查看。
      }
    }
    final title = autoApplied
        ? '已自动调整排期'
        : canApply
        ? '新排期建议'
        : switch (kind) {
            ProactiveNotificationKind.review => '回顾建议',
            ProactiveNotificationKind.recover => '主动助手',
            ProactiveNotificationKind.plan => '计划建议',
          };
    final question = item.question?.trim() ?? '';
    return ProactiveNotification(
      inboxId: item.id,
      kind: kind,
      title: title,
      body: question.isEmpty ? '助手有新的建议，点击查看' : question,
      notificationId: ProactiveNotification.notificationIdFor(item.id),
      missionId: item.missionId.isEmpty ? null : item.missionId,
      goalId: item.goalId,
      quickReplies: item.quickReplies,
      canApplyPlan: canApply,
      autoApplied: autoApplied,
    );
  }
}