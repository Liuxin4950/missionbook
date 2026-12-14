import '../../application/platform/today_widget_appearance.dart';
import '../notifications/today_widget_bridge.dart';

export '../../application/platform/today_widget_appearance.dart';

TodayWidgetAppearanceStore createTodayWidgetAppearanceStore() =>
    const PlatformTodayWidgetAppearanceStore();

/// 经原生 `TodayWidgetBridge` 读写今日小组件外观；模型与校验在 application 层。
class PlatformTodayWidgetAppearanceStore
    implements TodayWidgetAppearanceStore {
  const PlatformTodayWidgetAppearanceStore();

  @override
  Future<TodayWidgetAppearanceRead> load() async {
    final response = await TodayWidgetBridge.getAppearance();
    final version = _readInt(response, 'version');
    if (version != TodayWidgetAppearance.currentVersion) {
      throw FormatException('不支持的小组件外观版本：$version');
    }
    return TodayWidgetAppearanceRead(
      appearance: TodayWidgetAppearance.fromMap(_readMap(response, 'appearance')),
      defaults: TodayWidgetAppearance.fromMap(_readMap(response, 'defaults')),
      recovered: _readBool(response, 'recovered', fallback: false),
      source: _readEnum(response, 'source', TodayWidgetAppearanceSource.values),
    );
  }

  @override
  Future<TodayWidgetAppearanceSaveResult> save(
    TodayWidgetAppearance appearance,
  ) async {
    final response = await TodayWidgetBridge.setAppearance(appearance.toMap());
    return TodayWidgetAppearanceSaveResult(
      appearance: TodayWidgetAppearance.fromMap(_readMap(response, 'appearance')),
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
    final response = await TodayWidgetBridge.redrawWidgets();
    return _readEnum(
      response,
      'widgets',
      TodayWidgetWidgetsState.values,
      TodayWidgetWidgetsState.failed,
    );
  }

  @override
  Future<TodayWidgetPreview> preview({
    required TodayWidgetAppearance appearance,
    required TodayWidgetSizeClass sizeClass,
    required TodayWidgetTheme theme,
  }) async {
    final response = await TodayWidgetBridge.previewAppearance(
      appearance: appearance.toMap(),
      sizeClass: sizeClass.wire,
      theme: theme.wire,
    );
    return TodayWidgetPreview.fromMap(response);
  }
}

int _readInt(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is! int) throw FormatException('小组件外观字段 $key 不是整数：$value');
  return value;
}

bool _readBool(
  Map<Object?, Object?> map,
  String key, {
  required bool fallback,
}) {
  if (!map.containsKey(key)) return fallback;
  final value = map[key];
  if (value is! bool) throw FormatException('小组件外观字段 $key 不是布尔值：$value');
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
    throw FormatException('小组件外观缺少 $key');
  }
  final raw = map[key];
  if (raw is String) {
    for (final value in values) {
      if (value.wire == raw) return value;
    }
  }
  throw FormatException('小组件外观字段 $key 无效：$raw');
}

Map<Object?, Object?> _readMap(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is Map<Object?, Object?>) return value;
  throw FormatException('小组件外观字段 $key 不是对象：$value');
}
