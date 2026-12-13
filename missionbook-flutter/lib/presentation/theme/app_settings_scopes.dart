import 'package:flutter/material.dart';

import '../../application/settings/appearance_settings.dart';

/// 当前外观选择作用于完整导航树，设置页通过它读取并保存同一份偏好。
class ThemeSettingsScope extends InheritedNotifier<ThemeSettings> {
  const ThemeSettingsScope({
    super.key,
    required ThemeSettings settings,
    required super.child,
  }) : super(notifier: settings);

  ThemeSettings get settings => notifier!;

  static ThemeSettingsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeSettingsScope>();
}

extension ThemePreferenceMode on ThemePreference {
  /// 把本机选择映射为 Flutter 的 ThemeMode，应用层不做额外枚举转换。
  ThemeMode get themeMode => switch (this) {
    ThemePreference.system => ThemeMode.system,
    ThemePreference.light => ThemeMode.light,
    ThemePreference.dark => ThemeMode.dark,
  };
}

/// 界面比例选择作用于完整导航树，设置页通过它读取并保存同一份偏好。
class UiScaleSettingsScope extends InheritedNotifier<UiScaleSettings> {
  const UiScaleSettingsScope({
    super.key,
    required UiScaleSettings settings,
    required super.child,
  }) : super(notifier: settings);

  UiScaleSettings get settings => notifier!;

  static UiScaleSettingsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UiScaleSettingsScope>();
}
