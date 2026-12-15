import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/entities/proactive_inbox.dart';
import '../../domain/notifications/notification_models.dart';
import '../../domain/rules/interaction_rules.dart';
import '../assistant/assistant_ports.dart';
import 'notification_ports.dart';

/// 主动助手提醒的本机偏好；只控制提示渠道与频率，不影响任务事实。
class ProactivePreferences {
  const ProactivePreferences({
    this.systemNotificationsEnabled = true,
    this.quietStartHour = 23,
    this.quietEndHour = 7,
    this.cooldownMinutes = 30,
    this.hourlyLimit = 2,
    this.dailyLimit = 6,
  });

  final bool systemNotificationsEnabled;
  final int quietStartHour;
  final int quietEndHour;
  final int cooldownMinutes;
  final int hourlyLimit;
  final int dailyLimit;

  ProactivePreferences copyWith({
    bool? systemNotificationsEnabled,
    int? quietStartHour,
    int? quietEndHour,
    int? cooldownMinutes,
    int? hourlyLimit,
    int? dailyLimit,
  }) => ProactivePreferences(
    systemNotificationsEnabled:
        systemNotificationsEnabled ?? this.systemNotificationsEnabled,
    quietStartHour: quietStartHour ?? this.quietStartHour,
    quietEndHour: quietEndHour ?? this.quietEndHour,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    hourlyLimit: hourlyLimit ?? this.hourlyLimit,
    dailyLimit: dailyLimit ?? this.dailyLimit,
  );

  Map<String, Object?> toJson() => {
    'systemNotificationsEnabled': systemNotificationsEnabled,
    'quietStartHour': quietStartHour,
    'quietEndHour': quietEndHour,
    'cooldownMinutes': cooldownMinutes,
    'hourlyLimit': hourlyLimit,
    'dailyLimit': dailyLimit,
  };

  static ProactivePreferences fromJson(Map<String, Object?> json) {
    const fallback = ProactivePreferences();
    return ProactivePreferences(
      systemNotificationsEnabled: json['systemNotificationsEnabled'] is bool
          ? json['systemNotificationsEnabled'] as bool
          : fallback.systemNotificationsEnabled,
      quietStartHour: _int(
        json['quietStartHour'],
        0,
        23,
        fallback.quietStartHour,
      ),
      quietEndHour: _int(json['quietEndHour'], 0, 23, fallback.quietEndHour),
      cooldownMinutes: _int(
        json['cooldownMinutes'],
        0,
        1440,
        fallback.cooldownMinutes,
      ),
      hourlyLimit: _int(json['hourlyLimit'], 0, 100, fallback.hourlyLimit),
      dailyLimit: _int(json['dailyLimit'], 0, 1000, fallback.dailyLimit),
    );
  }

  static int _int(Object? value, int min, int max, int fallback) =>
      value is int && value >= min && value <= max ? value : fallback;

  void validate() {
    if (quietStartHour < 0 ||
        quietStartHour > 23 ||
        quietEndHour < 0 ||
        quietEndHour > 23) {
      throw ArgumentError('安静时段必须是 0–23 之间的整点');
    }
    if (cooldownMinutes < 0 ||
        cooldownMinutes > 1440 ||
        hourlyLimit < 0 ||
        hourlyLimit > 100 ||
        dailyLimit < 0 ||
        dailyLimit > 1000) {
      throw ArgumentError('主动提醒频率设置超出允许范围');
    }
  }
}

/// 应用层端口：设置页与策略只依赖该接口，JSON 文件实现放在 data 层。
abstract class ProactivePreferencesStore {
  ProactivePreferences get value;
  Stream<void> get changes;
  Future<void> load();
  Future<void> save(ProactivePreferences value);
}

enum ProactiveDeliveryDecision { inAppOnly, systemNotification, suppressed }

/// 决定主动待办只进应用内、发系统通知还是暂缓；不写业务事实。
class ProactiveDeliveryPolicy {
  ProactiveDeliveryPolicy({
    required this.preferences,
    required this.inbox,
    required this.now,
  });

  final ProactivePreferencesStore preferences;
  final ProactiveInboxStore inbox;
  final DateTime Function() now;

  int? _lastDeliveredAt;
  final List<int> _deliveredAt = [];
  final Set<String> _deliveredIds = {};

  Future<ProactiveDeliveryDecision> decide(
    ProactiveInboxItem item, {
    required bool appForeground,
  }) async {
    final value = preferences.value;
    final at = now();
    if (!value.systemNotificationsEnabled || _quietAt(at, value)) {
      return ProactiveDeliveryDecision.inAppOnly;
    }
    if (await _ignoredStreak(item)) {
      return ProactiveDeliveryDecision.inAppOnly;
    }
    if (_coolingDown(at, value)) {
      return ProactiveDeliveryDecision.suppressed;
    }
    _pruneDelivered(at);
    if (_limitReached(at, value)) {
      return ProactiveDeliveryDecision.suppressed;
    }
    if (appForeground) return ProactiveDeliveryDecision.inAppOnly;
    return ProactiveDeliveryDecision.systemNotification;
  }

  /// 系统通知已成功展示后记账；同一待办重复确认不重复累计。
  Future<void> confirmDelivered(ProactiveInboxItem item) async {
    final request = proactiveInteractionRequest(item);
    final deliveryKey = '${item.id}:${request.version}';
    if (!_deliveredIds.add(deliveryKey)) return;
    final at = now();
    final milliseconds = at.millisecondsSinceEpoch;
    _lastDeliveredAt = milliseconds;
    _deliveredAt.add(milliseconds);
    _pruneDelivered(at);
  }

  bool _quietAt(DateTime at, ProactivePreferences value) {
    final start = value.quietStartHour;
    final end = value.quietEndHour;
    if (start == end) return false;
    if (start < end) return at.hour >= start && at.hour < end;
    // 安静时段跨午夜，例如 23–7。
    return at.hour >= start || at.hour < end;
  }

  Future<bool> _ignoredStreak(ProactiveInboxItem item) async {
    final related = await inbox.list(
      statuses: const {
        ProactiveInboxStatus.dismissed,
        ProactiveInboxStatus.consumed,
      },
    );
    final recent =
        related
            .where(
              (candidate) =>
                  candidate.missionId == item.missionId ||
                  (item.goalId != null && candidate.goalId == item.goalId),
            )
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (recent.length < 3) return false;
    // 最新的三条全部被忽略才降频；中间有一次 consumed 即恢复系统通知。
    return recent
        .take(3)
        .every(
          (candidate) => candidate.status == ProactiveInboxStatus.dismissed,
        );
  }

  bool _coolingDown(DateTime at, ProactivePreferences value) {
    if (value.cooldownMinutes <= 0 || _lastDeliveredAt == null) return false;
    final elapsed = at.millisecondsSinceEpoch - _lastDeliveredAt!;
    return elapsed < value.cooldownMinutes * Duration.millisecondsPerMinute;
  }

  bool _limitReached(DateTime at, ProactivePreferences value) {
    final hourly = _deliveredAt.where((timestamp) {
      final delivered = DateTime.fromMillisecondsSinceEpoch(timestamp);
      return at.difference(delivered) < const Duration(hours: 1);
    }).length;
    if (value.hourlyLimit > 0 && hourly >= value.hourlyLimit) return true;
    final today = _localDay(at);
    final daily = _deliveredAt.where((timestamp) {
      return _localDay(DateTime.fromMillisecondsSinceEpoch(timestamp)) == today;
    }).length;
    return value.dailyLimit > 0 && daily >= value.dailyLimit;
  }

  void _pruneDelivered(DateTime at) {
    final cutoff = at
        .subtract(const Duration(hours: 24))
        .millisecondsSinceEpoch;
    _deliveredAt.removeWhere((timestamp) => timestamp < cutoff);
  }

  String _localDay(DateTime value) =>
      '${value.year}-${value.month}-${value.day}';
}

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

  final Map<String, String> _notifiedVersions = <String, String>{};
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
    final readyById = {for (final item in ready) item.id: item};
    // 已完成或内容已更新的待办撤销旧版本通知，避免继续展示过期动作。
    for (final entry in _notifiedVersions.entries.toList()) {
      final current = readyById[entry.key];
      final currentVersion = current == null
          ? null
          : proactiveInteractionRequest(current).version;
      if (currentVersion == entry.value) continue;
      try {
        await _port.cancel(entry.key);
        _notifiedVersions.remove(entry.key);
      } on Object catch (error) {
        debugPrint('撤销主动通知失败：$error');
      }
    }
    if (!_port.supported) return;
    for (final item in ready) {
      if (_closed) return;
      final notice = _noticeFor(item);
      if (_notifiedVersions[item.id] == notice.requestVersion) continue;
      final decision = await _policy.decide(
        item,
        appForeground: _appForeground(),
      );
      if (decision != ProactiveDeliveryDecision.systemNotification) continue;
      try {
        await _port.show(notice);
        await _policy.confirmDelivered(item);
        _notifiedVersions[item.id] = notice.requestVersion!;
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
    final draft = item.plan;
    final autoApplied = draft?['autoApplied'] == true;
    final canApply = draft != null && !autoApplied;
    final request = proactiveInteractionRequest(item);
    final title = autoApplied
        ? '已自动调整排期'
        : canApply
        ? '新排期建议'
        : switch (kind) {
            ProactiveNotificationKind.review => '回顾建议',
            ProactiveNotificationKind.recover => '主动助手',
            ProactiveNotificationKind.plan => '计划建议',
          };
    return ProactiveNotification(
      inboxId: item.id,
      kind: kind,
      title: title,
      body: '有一个待处理的任务建议，点击查看',
      notificationId: ProactiveNotification.notificationIdFor(item.id),
      requestId: request.id,
      requestVersion: request.version,
      missionId: item.missionId.isEmpty ? null : item.missionId,
      goalId: item.goalId,
      options: request.options,
      canApplyPlan: canApply,
      autoApplied: autoApplied,
    );
  }
}
