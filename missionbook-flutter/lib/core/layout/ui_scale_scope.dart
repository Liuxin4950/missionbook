import 'package:flutter/widgets.dart';

/// 界面比例系数只向布局层提供数值，不依赖应用或页面模块。
class UiScaleScope extends InheritedWidget {
  const UiScaleScope({super.key, this.factor = 1.0, required super.child});

  /// 相对默认尺寸的缩放系数；默认 1.0 与既有视觉完全一致。
  final double factor;

  /// 没有作用域（独立预览或测试）时按默认比例处理。
  static double factorOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UiScaleScope>()?.factor ?? 1.0;

  @override
  bool updateShouldNotify(UiScaleScope oldWidget) => factor != oldWidget.factor;
}

/// 在保留系统（如 Android 14+）非线性字号曲线的前提下叠加界面比例系数。
final class AppScaledTextScaler extends TextScaler {
  const AppScaledTextScaler({required this.base, required this.factor});

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => base.scale(14) / 14 * factor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppScaledTextScaler &&
          base == other.base &&
          factor == other.factor;

  @override
  int get hashCode => Object.hash(base, factor);

  @override
  String toString() => 'AppScaledTextScaler($base * $factor)';
}
