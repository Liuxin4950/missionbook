/// 亮屏数据覆盖程度：missing 表示没有 screen 段，partial 表示只覆盖部分区间。
enum AppUsageScreenCoverage {
  full('full'),
  partial('partial'),
  missing('missing');

  const AppUsageScreenCoverage(this.wire);

  final String wire;
}

/// 本机应用使用明细的只读查询模型；原始日志不进入数据库或备份。
class AppUsageQuery {
  const AppUsageQuery({
    required this.start,
    required this.end,
    required this.groupBy,
    this.packageName,
    this.limit = 10,
  });

  final DateTime start;
  final DateTime end;
  final String groupBy;
  final String? packageName;
  final int limit;
}

class AppUsageItem {
  const AppUsageItem({
    required this.key,
    required this.label,
    required this.seconds,
    this.share,
    this.start,
    this.end,
    this.hour,
  });

  final String key;
  final String label;
  final int seconds;
  final double? share;
  final DateTime? start;
  final DateTime? end;
  final int? hour;

  Map<String, Object?> toJson() => {
    'key': key,
    'label': label,
    'seconds': seconds,
    if (share != null) 'share': double.parse(share!.toStringAsFixed(4)),
    if (start != null) 'start': start!.toUtc().toIso8601String(),
    if (end != null) 'end': end!.toUtc().toIso8601String(),
    if (hour != null) 'hour': hour,
  };
}

class AppUsageDay {
  const AppUsageDay({
    required this.date,
    required this.appSeconds,
    required this.screenSeconds,
  });

  final DateTime date;
  final int appSeconds;
  final int screenSeconds;

  Map<String, Object?> toJson() => {
    'date':
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}',
    'total_seconds': appSeconds,
    'screen_on_seconds': screenSeconds,
  };
}

class CurrentAppUsage {
  const CurrentAppUsage({
    required this.packageName,
    required this.label,
    required this.seconds,
    required this.self,
  });

  final String packageName;
  final String label;
  final int seconds;
  final bool self;

  Map<String, Object?> toJson() => {
    'package': packageName,
    'label': self ? '$label（本应用）' : label,
    'seconds': seconds,
    'self': self,
  };
}

class AppUsageResult {
  const AppUsageResult({
    required this.groupBy,
    required this.start,
    required this.end,
    required this.totalSeconds,
    required this.screenOnSeconds,
    this.items = const [],
    this.days = const [],
    this.sessions = const [],
    this.current,
    this.truncated = false,
    this.hasData = false,
    this.note,
    this.source = 'jsonl',
    this.partial = false,
    this.coverage = const {},
    this.screenOffSeconds,
    this.screenCoverage = AppUsageScreenCoverage.full,
    this.screenOnByHour,
    this.elapsedSeconds,
  });

  final String groupBy;
  final DateTime start;
  final DateTime end;
  /// 应用前台时长（亮屏且解锁期间的前台应用）。
  final int totalSeconds;

  /// 亮屏时长（SCREEN_INTERACTIVE，含锁屏亮屏/常亮）。
  final int screenOnSeconds;

  /// 屏幕关闭时长；仅当 screenCoverage 不是 missing 时可信。
  final int? screenOffSeconds;

  /// 亮屏段覆盖率；missing 时应用前台未与亮屏求交。
  final AppUsageScreenCoverage screenCoverage;

  /// 本地 24 小时亮屏时长（秒），用于页面/组件时间线。
  final List<int>? screenOnByHour;

  /// 查询范围已过时长（今天按 now 截止，历史日按整日）。
  final int? elapsedSeconds;
  final List<AppUsageItem> items;
  final List<AppUsageDay> days;
  final List<AppUsageItem> sessions;
  final CurrentAppUsage? current;
  final bool truncated;
  final bool hasData;
  final String? note;

  /// 当前结果来源；现阶段固定为 jsonl，保留字段兼容旧调用方。
  final String source;

  /// 亮屏覆盖不完整时为 true（等价于 screenCoverage != full）。
  final bool partial;

  /// 本机记录天数、亮屏记录天数与查询范围天数。
  final Map<String, int> coverage;

  Map<String, Object?> toJson() => {
    'group_by': groupBy,
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
    'timezone': start.timeZoneName,
    'total_seconds': totalSeconds,
    'screen_on_seconds': screenOnSeconds,
    if (screenOffSeconds != null) 'screen_off_seconds': screenOffSeconds,
    'screen_coverage': screenCoverage.wire,
    if (screenOnByHour != null) 'screen_on_by_hour': screenOnByHour,
    if (elapsedSeconds != null) 'elapsed_seconds': elapsedSeconds,
    'current': current?.toJson(),
    'items': [for (final item in items) item.toJson()],
    if (days.isNotEmpty) 'days': [for (final day in days) day.toJson()],
    if (sessions.isNotEmpty)
      'sessions': [for (final session in sessions) session.toJson()],
    'truncated': truncated,
    'has_data': hasData,
    'source': source,
    'partial': partial,
    'coverage': coverage,
    if (note != null) 'note': note,
  };
}

class SystemUsageApp {
  const SystemUsageApp({
    required this.packageName,
    required this.label,
    required this.foregroundSeconds,
    required this.lastUsedAt,
  });

  final String packageName;
  final String label;
  final int foregroundSeconds;
  final int lastUsedAt;
}

class SystemUsageAggregate {
  const SystemUsageAggregate({
    required this.apps,
    required this.screenOnSeconds,
  });

  final List<SystemUsageApp> apps;
  final int? screenOnSeconds;
}

class AppUsageException implements Exception {
  const AppUsageException(this.reason, this.message);
  final String reason;
  final String message;
}

/// 系统界面/桌面/权限与文件选择器等非用户应用；应用前台总量与排行统一排除。
///
/// Kotlin 侧 `UsagePackages.EXCLUDED` 保持同一集合；两端各自常量，Android 数据
/// 在写入、系统聚合和 Dart 历史读取三处都过滤，避免旧日志绕过。
const Set<String> excludedUsagePackages = {
  'com.android.systemui',
  'android',
  'com.android.intentresolver',
  'com.android.launcher3',
  'com.miui.home',
  'com.android.permissioncontroller',
  'com.google.android.permissioncontroller',
};
