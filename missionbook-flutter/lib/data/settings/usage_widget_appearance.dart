import 'dart:typed_data';

import '../notifications/android_widget_bridges.dart';
import 'today_widget_appearance.dart'
    show
        TodayWidgetSizeClass,
        TodayWidgetSizeSource,
        TodayWidgetTheme,
        TodayWidgetWidgetsState,
        TodayWidgetWireValue;

/// 使用统计小组件外观的线格式版本；原生与 Dart 都只接受这个版本。
const int usageWidgetAppearanceVersion = 1;

/// 使用统计可调范围；设置页直接引用，避免控件与原生取值域分叉。
abstract final class UsageWidgetAppearanceLimits {
  static const topCountMin = 1;
  static const topCountMax = 5;
  static const refreshMinutesOptions = <int>[15, 30, 60];
  static const radiusOptions = <int>[8, 12, 16];
}

/// 一份设备级的使用统计小组件外观。原生负责默认值、持久化和最终回执；
/// 这里的实例是编辑草稿与预览输入，不直接读写原生文件。
class UsageWidgetAppearance {
  const UsageWidgetAppearance({
    this.version = currentVersion,
    required this.theme,
    required this.topCount,
    required this.showChart,
    required this.showScreenOn,
    required this.refreshMinutes,
    required this.radiusDp,
  });

  static const currentVersion = usageWidgetAppearanceVersion;

  /// 契约默认值；仅在原生没有返回 defaults 时兜底。
  static const defaults = UsageWidgetAppearance(
    theme: TodayWidgetTheme.system,
    topCount: 5,
    showChart: true,
    showScreenOn: true,
    refreshMinutes: 30,
    radiusDp: 16,
  );

  final int version;
  final TodayWidgetTheme theme;
  final int topCount;
  final bool showChart;
  final bool showScreenOn;
  final int refreshMinutes;
  final int radiusDp;

  /// 严格解析原生结构：版本必须为 1；未知枚举、非整数、越界都拒绝。
  factory UsageWidgetAppearance.fromMap(Map<Object?, Object?> map) {
    final version = _readInt(map, 'version');
    if (version != currentVersion) {
      throw FormatException('不支持的使用统计外观版本：$version');
    }
    const fallback = defaults;
    return UsageWidgetAppearance(
      version: version,
      theme: _readEnum(map, 'theme', TodayWidgetTheme.values, fallback.theme),
      topCount: _readInt(
        map,
        'topCount',
        fallback: fallback.topCount,
        min: UsageWidgetAppearanceLimits.topCountMin,
        max: UsageWidgetAppearanceLimits.topCountMax,
      ),
      showChart: _readBool(map, 'showChart', fallback: fallback.showChart),
      showScreenOn: _readBool(
        map,
        'showScreenOn',
        fallback: fallback.showScreenOn,
      ),
      refreshMinutes: _readInt(
        map,
        'refreshMinutes',
        fallback: fallback.refreshMinutes,
        allowed: UsageWidgetAppearanceLimits.refreshMinutesOptions,
      ),
      radiusDp: _readInt(
        map,
        'radiusDp',
        fallback: fallback.radiusDp,
        allowed: UsageWidgetAppearanceLimits.radiusOptions,
      ),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    'version': version,
    'theme': theme.wire,
    'topCount': topCount,
    'showChart': showChart,
    'showScreenOn': showScreenOn,
    'refreshMinutes': refreshMinutes,
    'radiusDp': radiusDp,
  };

  UsageWidgetAppearance copyWith({
    int? version,
    TodayWidgetTheme? theme,
    int? topCount,
    bool? showChart,
    bool? showScreenOn,
    int? refreshMinutes,
    int? radiusDp,
  }) => UsageWidgetAppearance(
    version: version ?? this.version,
    theme: theme ?? this.theme,
    topCount: topCount ?? this.topCount,
    showChart: showChart ?? this.showChart,
    showScreenOn: showScreenOn ?? this.showScreenOn,
    refreshMinutes: refreshMinutes ?? this.refreshMinutes,
    radiusDp: radiusDp ?? this.radiusDp,
  );

  static Future<UsageWidgetAppearanceRead> load() async {
    final response = await UsageWidgetBridge.getAppearance();
    final version = _readInt(response, 'version');
    if (version != currentVersion) {
      throw FormatException('不支持的使用统计外观版本：$version');
    }
    return UsageWidgetAppearanceRead(
      appearance: UsageWidgetAppearance.fromMap(
        _readMap(response, 'appearance'),
      ),
      defaults: UsageWidgetAppearance.fromMap(_readMap(response, 'defaults')),
    );
  }

  Future<UsageWidgetAppearanceSaveResult> save() async {
    final response = await UsageWidgetBridge.setAppearance(toMap());
    return UsageWidgetAppearanceSaveResult(
      appearance: UsageWidgetAppearance.fromMap(
        _readMap(response, 'appearance'),
      ),
      widgets: _readEnum(
        response,
        'widgets',
        TodayWidgetWidgetsState.values,
        TodayWidgetWidgetsState.failed,
      ),
    );
  }

  static Future<TodayWidgetWidgetsState> redrawWidgets() async {
    final response = await UsageWidgetBridge.redrawWidgets();
    return _readEnum(
      response,
      'widgets',
      TodayWidgetWidgetsState.values,
      TodayWidgetWidgetsState.failed,
    );
  }

  static Future<UsageWidgetPreview> preview({
    required UsageWidgetAppearance appearance,
    required TodayWidgetSizeClass sizeClass,
    required TodayWidgetTheme theme,
  }) async {
    final response = await UsageWidgetBridge.previewAppearance(
      appearance: appearance.toMap(),
      sizeClass: sizeClass.wire,
      theme: theme.wire,
    );
    return UsageWidgetPreview.fromMap(response);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UsageWidgetAppearance &&
          version == other.version &&
          theme == other.theme &&
          topCount == other.topCount &&
          showChart == other.showChart &&
          showScreenOn == other.showScreenOn &&
          refreshMinutes == other.refreshMinutes &&
          radiusDp == other.radiusDp;

  @override
  int get hashCode => Object.hash(
    version,
    theme,
    topCount,
    showChart,
    showScreenOn,
    refreshMinutes,
    radiusDp,
  );
}

class UsageWidgetAppearanceRead {
  const UsageWidgetAppearanceRead({
    required this.appearance,
    required this.defaults,
  });

  final UsageWidgetAppearance appearance;
  final UsageWidgetAppearance defaults;
}

class UsageWidgetAppearanceSaveResult {
  const UsageWidgetAppearanceSaveResult({
    required this.appearance,
    required this.widgets,
  });

  final UsageWidgetAppearance appearance;
  final TodayWidgetWidgetsState widgets;
}

/// 使用统计预览回执：设置页只展示原生渲染的 PNG 与尺寸来源。
class UsageWidgetPreview {
  const UsageWidgetPreview({
    required this.version,
    required this.sizeClass,
    required this.sizeSource,
    required this.widthDp,
    required this.heightDp,
    required this.theme,
    required this.sample,
    required this.renderedPng,
  });

  final int version;
  final TodayWidgetSizeClass sizeClass;
  final TodayWidgetSizeSource sizeSource;
  final int widthDp;
  final int heightDp;
  final TodayWidgetTheme theme;
  final bool sample;
  final Uint8List renderedPng;

  factory UsageWidgetPreview.fromMap(Map<Object?, Object?> map) {
    final version = _readInt(map, 'version');
    if (version != UsageWidgetAppearance.currentVersion) {
      throw FormatException('不支持的使用统计预览版本：$version');
    }
    final theme = _readEnum(
      map,
      'theme',
      TodayWidgetTheme.values,
      TodayWidgetTheme.light,
    );
    if (theme == TodayWidgetTheme.system) {
      throw const FormatException('预览主题必须已解析为 light 或 dark');
    }
    final rawImage = map['renderedPng'];
    if (rawImage is! Uint8List || rawImage.isEmpty) {
      throw FormatException('使用统计预览 renderedPng 缺失或无效：$rawImage');
    }
    return UsageWidgetPreview(
      version: version,
      sizeClass: _readEnum(
        map,
        'sizeClass',
        TodayWidgetSizeClass.values,
        TodayWidgetSizeClass.medium,
      ),
      sizeSource: _readEnum(
        map,
        'sizeSource',
        TodayWidgetSizeSource.values,
        TodayWidgetSizeSource.reference,
      ),
      widthDp: _readInt(map, 'widthDp', fallback: 220, min: 1),
      heightDp: _readInt(map, 'heightDp', fallback: 109, min: 1),
      theme: theme,
      sample: _readBool(map, 'sample', fallback: true),
      renderedPng: rawImage,
    );
  }
}

int _readInt(
  Map<Object?, Object?> map,
  String key, {
  int? fallback,
  int? min,
  int? max,
  List<int>? allowed,
}) {
  if (!map.containsKey(key)) {
    if (fallback != null) return fallback;
    throw FormatException('使用统计外观缺少 $key');
  }
  final value = map[key];
  if (value is! int) throw FormatException('使用统计外观字段 $key 不是整数：$value');
  if (min != null && value < min) {
    throw FormatException('使用统计外观字段 $key 小于 $min：$value');
  }
  if (max != null && value > max) {
    throw FormatException('使用统计外观字段 $key 大于 $max：$value');
  }
  if (allowed != null && !allowed.contains(value)) {
    throw FormatException('使用统计外观字段 $key 不在允许范围：$value');
  }
  return value;
}

bool _readBool(
  Map<Object?, Object?> map,
  String key, {
  required bool fallback,
}) {
  if (!map.containsKey(key)) return fallback;
  final value = map[key];
  if (value is! bool) throw FormatException('使用统计外观字段 $key 不是布尔值：$value');
  return value;
}

T _readEnum<T extends TodayWidgetWireValue>(
  Map<Object?, Object?> map,
  String key,
  List<T> values,
  T fallback,
) {
  if (!map.containsKey(key)) return fallback;
  final raw = map[key];
  if (raw is String) {
    for (final value in values) {
      if (value.wire == raw) return value;
    }
  }
  throw FormatException('使用统计外观字段 $key 无效：$raw');
}

Map<Object?, Object?> _readMap(Map<Object?, Object?> map, String key) {
  if (!map.containsKey(key)) throw FormatException('使用统计外观缺少 $key');
  final value = map[key];
  if (value is Map<Object?, Object?>) return value;
  throw FormatException('使用统计外观字段 $key 不是对象：$value');
}
