import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 本机外观选择：跟随系统或固定浅色/深色。
enum ThemePreference { system, light, dark }

/// 本机外观偏好；保存成功后才切换到新选择，读取失败保持跟随系统。
class ThemeSettings extends ChangeNotifier {
  ThemeSettings({required this.read, required this.write});

  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  ThemePreference preference = ThemePreference.system;
  bool saving = false;
  String? error;
  bool _disposed = false;
  int _generation = 0;

  Future<void> load() async {
    final generation = ++_generation;
    try {
      final value = await read();
      if (_disposed || generation != _generation) return;
      final saved = value?.trim().toLowerCase();
      preference = ThemePreference.values.firstWhere(
        (item) => item.name == saved,
        orElse: () => ThemePreference.system,
      );
      error = null;
    } catch (exception, stack) {
      debugPrint('读取外观偏好失败：$exception\n$stack');
      if (_disposed || generation != _generation) return;
      error = '无法读取外观设置，当前跟随系统';
    }
    notifyListeners();
  }

  Future<void> select(ThemePreference value) async {
    if (saving || preference == value) return;
    _generation++;
    saving = true;
    error = null;
    notifyListeners();
    try {
      await write(value.name);
      if (_disposed) return;
      preference = value;
    } catch (exception, stack) {
      debugPrint('保存外观偏好失败：$exception\n$stack');
      if (_disposed) return;
      error = '外观设置未保存，请重试';
    } finally {
      if (!_disposed) {
        saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 界面比例三档：同时缩放文字、页面边距和关键组件密度。
enum UiScalePreference {
  small(.9),
  medium(1),
  high(1.1);

  const UiScalePreference(this.factor);

  /// 相对默认尺寸的缩放系数；中档必须保持现有视觉不变。
  final double factor;

  /// 读取保存值；旧版、空值和未知值都回退默认中档。
  static UiScalePreference parse(String? value) {
    final saved = value?.trim().toLowerCase();
    return values.firstWhere(
      (item) => item.name == saved,
      orElse: () => UiScalePreference.medium,
    );
  }
}

/// 本机界面比例偏好；保存成功后才切换，读取失败保持默认中档。
class UiScaleSettings extends ChangeNotifier {
  UiScaleSettings({required this.read, required this.write});

  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  UiScalePreference preference = UiScalePreference.medium;
  bool saving = false;
  String? error;
  bool _disposed = false;
  int _generation = 0;

  /// 当前生效的比例系数，布局和文字缩放统一从这里读取。
  double get factor => preference.factor;

  Future<void> load() async {
    final generation = ++_generation;
    try {
      final value = await read();
      if (_disposed || generation != _generation) return;
      preference = UiScalePreference.parse(value);
      error = null;
    } catch (exception, stack) {
      debugPrint('读取界面比例失败：$exception\n$stack');
      if (_disposed || generation != _generation) return;
      error = '无法读取界面比例设置，当前使用默认比例';
    }
    notifyListeners();
  }

  Future<void> select(UiScalePreference value) async {
    if (saving || preference == value) return;
    _generation++;
    saving = true;
    error = null;
    notifyListeners();
    try {
      await write(value.name);
      if (_disposed) return;
      preference = value;
    } catch (exception, stack) {
      debugPrint('保存界面比例失败：$exception\n$stack');
      if (_disposed) return;
      error = '界面比例设置未保存，请重试';
    } finally {
      if (!_disposed) {
        saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

enum MotionPreference { system, full, reduced }

/// 全站统一的动画曲线与节奏预设。
enum MotionCurveStyle { standard, snappy, expressive, gentle }

/// 本机页面切换风格，自定义风格也用于主导航内容进入。
enum PageMotionStyle {
  platform,
  fade,
  slide,
  zoom,
  lift,
  push,
  fadeThrough,
  sharedAxisX,
  sharedAxisY,
  depth,
  sheetRise,
  bloom,
}

/// 本机动效选择；保存成功后才通知页面，不改变操作系统的辅助功能设置。
class MotionSettings extends ChangeNotifier {
  MotionSettings({required this.read, required this.write});

  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  MotionPreference preference = MotionPreference.system;
  MotionCurveStyle curveStyle = MotionCurveStyle.standard;
  PageMotionStyle pageStyle = PageMotionStyle.platform;
  bool openSubpagesInPane = true;
  bool saving = false;
  String? error;
  bool _disposed = false;
  int _generation = 0;

  bool reduceMotion(bool systemReduced) => switch (preference) {
    MotionPreference.system => systemReduced,
    MotionPreference.full => false,
    MotionPreference.reduced => true,
  };

  Future<void> load() async {
    final generation = ++_generation;
    try {
      final value = await read();
      if (_disposed || generation != _generation) return;
      // 旧版本只保存一个枚举名，新版本同时保存强度、曲线风格和页面风格。
      final decoded = value?.trimLeft().startsWith('{') == true
          ? jsonDecode(value!) as Map<String, dynamic>
          : <String, dynamic>{'preference': value};
      preference = MotionPreference.values.firstWhere(
        (item) => item.name == decoded['preference'],
        orElse: () => MotionPreference.system,
      );
      curveStyle = MotionCurveStyle.values.firstWhere(
        (item) => item.name == decoded['curveStyle'],
        orElse: () => MotionCurveStyle.standard,
      );
      pageStyle = PageMotionStyle.values.firstWhere(
        (item) => item.name == decoded['pageStyle'],
        orElse: () => PageMotionStyle.platform,
      );
      openSubpagesInPane = decoded['openSubpagesInPane'] is bool
          ? decoded['openSubpagesInPane'] as bool
          : true;
      error = null;
    } catch (exception, stack) {
      debugPrint('读取动效偏好失败：$exception\n$stack');
      if (_disposed || generation != _generation) return;
      error = '无法读取页面动效设置，当前跟随系统';
    }
    notifyListeners();
  }

  Future<void> select(MotionPreference value) async {
    if (saving || preference == value) return;
    await _save(value, curveStyle, pageStyle, openSubpagesInPane);
  }

  Future<void> selectCurveStyle(MotionCurveStyle value) async {
    if (saving || curveStyle == value) return;
    await _save(preference, value, pageStyle, openSubpagesInPane);
  }

  Future<void> selectPageStyle(PageMotionStyle value) async {
    if (saving || pageStyle == value) return;
    await _save(preference, curveStyle, value, openSubpagesInPane);
  }

  Future<void> selectOpenSubpagesInPane(bool value) async {
    if (saving || openSubpagesInPane == value) return;
    await _save(preference, curveStyle, pageStyle, value);
  }

  Future<void> _save(
    MotionPreference next,
    MotionCurveStyle curve,
    PageMotionStyle style,
    bool usePane,
  ) async {
    _generation++;
    saving = true;
    error = null;
    notifyListeners();
    try {
      await write(
        jsonEncode({
          'preference': next.name,
          'curveStyle': curve.name,
          'pageStyle': style.name,
          'openSubpagesInPane': usePane,
        }),
      );
      if (_disposed) return;
      preference = next;
      curveStyle = curve;
      pageStyle = style;
      openSubpagesInPane = usePane;
    } catch (exception, stack) {
      debugPrint('保存动效偏好失败：$exception\n$stack');
      if (_disposed) return;
      error = '页面动效设置未保存，请重试';
    } finally {
      if (!_disposed) {
        saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
