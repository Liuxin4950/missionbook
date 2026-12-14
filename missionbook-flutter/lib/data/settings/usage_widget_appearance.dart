import '../../application/platform/today_widget_appearance.dart';
import '../../application/platform/usage_widget_appearance.dart';
import '../notifications/android_widget_bridges.dart';

export '../../application/platform/usage_widget_appearance.dart';

UsageWidgetAppearanceStore createUsageWidgetAppearanceStore() =>
    const PlatformUsageWidgetAppearanceStore();

/// 经原生 `UsageWidgetBridge` 读写使用统计小组件外观；模型与校验在 application 层。
class PlatformUsageWidgetAppearanceStore implements UsageWidgetAppearanceStore {
  const PlatformUsageWidgetAppearanceStore();

  @override
  Future<UsageWidgetAppearanceRead> load() async {
    final response = await UsageWidgetBridge.getAppearance();
    final version = _readInt(response, 'version');
    if (version != UsageWidgetAppearance.currentVersion) {
      throw FormatException('不支持的使用统计外观版本：$version');
    }
    return UsageWidgetAppearanceRead(
      appearance: UsageWidgetAppearance.fromMap(_readMap(response, 'appearance')),
      defaults: UsageWidgetAppearance.fromMap(_readMap(response, 'defaults')),
    );
  }

  @override
  Future<UsageWidgetAppearanceSaveResult> save(
    UsageWidgetAppearance appearance,
  ) async {
    final response = await UsageWidgetBridge.setAppearance(appearance.toMap());
    return UsageWidgetAppearanceSaveResult(
      appearance: UsageWidgetAppearance.fromMap(_readMap(response, 'appearance')),
      widgets: _readEnum(
        response,
        'widgets',
        TodayWidgetWidgetsState.values,
        TodayWidgetWidgetsState.failed,
      ),
    );
  }

  @override
  Future<TodayWidgetWidgetsState> redrawWidgets() async {
    final response = await UsageWidgetBridge.redrawWidgets();
    return _readEnum(
      response,
      'widgets',
      TodayWidgetWidgetsState.values,
      TodayWidgetWidgetsState.failed,
    );
  }

  @override
  Future<UsageWidgetPreview> preview({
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
}

int _readInt(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is! int) throw FormatException('使用统计外观字段 $key 不是整数：$value');
  return value;
}

T _readEnum<T extends TodayWidgetWireValue>(
  Map<Object?, Object?> map,
  String key,
  List<T> values, [
  T? fallback,
]) {
  if (!map.containsKey(key)) {
    if (fallback != null) return fallback;
    throw FormatException('使用统计外观缺少 $key');
  }
  final raw = map[key];
  if (raw is String) {
    for (final value in values) {
      if (value.wire == raw) return value;
    }
  }
  throw FormatException('使用统计外观字段 $key 无效：$raw');
}

Map<Object?, Object?> _readMap(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is Map<Object?, Object?>) return value;
  throw FormatException('使用统计外观字段 $key 不是对象：$value');
}
