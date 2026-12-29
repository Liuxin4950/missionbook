import 'dart:async';

import '../../domain/entities/proactive_inbox.dart';
import '../../domain/rules/interaction_rules.dart';
import '../assistant/assistant_ports.dart';

/// 主动助手提醒的本机偏好；只控制提示渠道与频率，不影响任务事实。
class ProactivePreferences {
  const ProactivePreferences({
    this.proactiveContactEnabled = true,
    this.systemNotificationsEnabled = true,
    this.quietStartHour = 23,
    this.quietEndHour = 7,
    this.cooldownMinutes = 30,
    this.hourlyLimit = 2,
    this.dailyLimit = 6,
    this.supervisionEnabled = true,
    this.supervisionModelEnabled = false,
    this.supervisionThresholdSeconds = 90,
    this.supervisionFrequency = 1,
    this.exemptApps = const {},
  });

  /// 独立控制 Astra 是否主动发起新跟进与打扰；关闭后保留用户完成报告和手工规划。
  final bool proactiveContactEnabled;
  final bool systemNotificationsEnabled;
  final int quietStartHour;
  final int quietEndHour;
  final int cooldownMinutes;
  final int hourlyLimit;
  final int dailyLimit;
  final bool supervisionEnabled;
  final bool supervisionModelEnabled;
  final int supervisionThresholdSeconds;

  /// 0 低频、1 适中、2 高频；只映射为监督提醒的最小间隔与每小时上限。
  final int supervisionFrequency;
  final Map<String, String> exemptApps;

  int get supervisionCooldownMinutes => switch (supervisionFrequency) {
    0 => 20,
    2 => 5,
    _ => 10,
  };

  int get supervisionHourlyLimit => switch (supervisionFrequency) {
    0 => 1,
    2 => 4,
    _ => 2,
  };

  bool isQuietAt(DateTime at) {
    final start = quietStartHour;
    final end = quietEndHour;
    if (start == end) return false;
    return start < end
        ? at.hour >= start && at.hour < end
        : at.hour >= start || at.hour < end;
  }

  ProactivePreferences copyWith({
    bool? proactiveContactEnabled,
    bool? systemNotificationsEnabled,
    int? quietStartHour,
    int? quietEndHour,
    int? cooldownMinutes,
    int? hourlyLimit,
    int? dailyLimit,
    bool? supervisionEnabled,
    bool? supervisionModelEnabled,
    int? supervisionThresholdSeconds,
    int? supervisionFrequency,
    Map<String, String>? exemptApps,
  }) => ProactivePreferences(
    proactiveContactEnabled:
        proactiveContactEnabled ?? this.proactiveContactEnabled,
    systemNotificationsEnabled:
        systemNotificationsEnabled ?? this.systemNotificationsEnabled,
    quietStartHour: quietStartHour ?? this.quietStartHour,
    quietEndHour: quietEndHour ?? this.quietEndHour,
    cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
    hourlyLimit: hourlyLimit ?? this.hourlyLimit,
    dailyLimit: dailyLimit ?? this.dailyLimit,
    supervisionEnabled: supervisionEnabled ?? this.supervisionEnabled,
    supervisionModelEnabled:
        supervisionModelEnabled ?? this.supervisionModelEnabled,
    supervisionThresholdSeconds:
        supervisionThresholdSeconds ?? this.supervisionThresholdSeconds,
    supervisionFrequency: supervisionFrequency ?? this.supervisionFrequency,
    exemptApps: Map.unmodifiable(exemptApps ?? this.exemptApps),
  );

  Map<String, Object?> toJson() => {
    'proactiveContactEnabled': proactiveContactEnabled,
    'systemNotificationsEnabled': systemNotificationsEnabled,
    'quietStartHour': quietStartHour,
    'quietEndHour': quietEndHour,
    'cooldownMinutes': cooldownMinutes,
    'hourlyLimit': hourlyLimit,
    'dailyLimit': dailyLimit,
    'supervisionEnabled': supervisionEnabled,
    'supervisionModelEnabled': supervisionModelEnabled,
    'supervisionThresholdSeconds': supervisionThresholdSeconds,
    'supervisionFrequency': supervisionFrequency,
    'exemptApps': exemptApps,
  };

  static ProactivePreferences fromJson(Map<String, Object?> json) {
    const fallback = ProactivePreferences();
    return ProactivePreferences(
      proactiveContactEnabled: json['proactiveContactEnabled'] != false,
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
      supervisionEnabled: json['supervisionEnabled'] != false,
      supervisionModelEnabled: json['supervisionModelEnabled'] == true,
      supervisionThresholdSeconds: _int(
        json['supervisionThresholdSeconds'],
        60,
        300,
        90,
      ),
      supervisionFrequency: _int(json['supervisionFrequency'], 0, 2, 1),
      exemptApps: {
        if (json['exemptApps'] case final Map<Object?, Object?> values)
          for (final entry in values.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
      },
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
    if (supervisionThresholdSeconds < 60 ||
        supervisionThresholdSeconds > 300 ||
        supervisionFrequency < 0 ||
        supervisionFrequency > 2 ||
        exemptApps.keys.any((key) => key.trim().isEmpty)) {
      throw ArgumentError('主动监督设置无效');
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
    bool allowSystem = false,
  }) async {
    final value = preferences.value;
    if (!value.proactiveContactEnabled) {
      return ProactiveDeliveryDecision.suppressed;
    }
    final at = now();
    if ((!allowSystem && !value.systemNotificationsEnabled) ||
        value.isQuietAt(at)) {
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
