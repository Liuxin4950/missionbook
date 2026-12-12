import 'package:flutter/material.dart';

import '../../core/theme/app_metrics.dart';
import '../../core/theme/colors.dart';

/// 可复用的交互行表面，统一选中、悬停和键盘聚焦的颜色与内边距。
class AppInteractiveSurface extends StatefulWidget {
  const AppInteractiveSurface({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    this.baseColor = Colors.transparent,
    this.selectedColor,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceMd,
      vertical: AppMetrics.spaceSm,
    ),
    this.minHeight = AppMetrics.touchTargetMin,
    this.borderRadius = AppMetrics.radiusMd,
    this.shape,
    this.showHoverWhenSelected = true,
    this.semanticsLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final bool enabled;
  final Color baseColor;

  /// 可让外层动画绘制选中底色，同时保留本组件的悬停与聚焦反馈。
  /// 为空时使用当前主题的品牌浅底。
  final Color? selectedColor;
  final EdgeInsetsGeometry padding;
  final double minHeight;
  final double borderRadius;
  final OutlinedBorder? shape;
  final bool showHoverWhenSelected;
  final String? semanticsLabel;

  @override
  State<AppInteractiveSurface> createState() => _AppInteractiveSurfaceState();
}

class _AppInteractiveSurfaceState extends State<AppInteractiveSurface> {
  bool _hovered = false;
  bool _focused = false;

  void _setHovered(bool value) {
    if (_hovered == value || !mounted) return;
    setState(() => _hovered = value);
  }

  void _setFocused(bool value) {
    if (_focused == value || !mounted) return;
    setState(() => _focused = value);
  }

  @override
  Widget build(BuildContext context) {
    final highlighted =
        widget.enabled &&
        (_focused ||
            (_hovered && (widget.showHoverWhenSelected || !widget.selected)));
    final background = highlighted
        ? context.appColors.surfaceMuted
        : widget.selected
        ? widget.selectedColor ?? context.appColors.primarySoft
        : widget.baseColor;
    final border = _focused && widget.enabled
        ? context.appColors.primary
        : Colors.transparent;
    final baseShape =
        widget.shape ??
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.borderRadius),
        );
    final effectiveShape = baseShape.copyWith(
      side: BorderSide(color: border),
    );

    return Semantics(
      label: widget.semanticsLabel,
      button: widget.onTap != null,
      enabled: widget.enabled,
      selected: widget.selected,
      child: FocusableActionDetector(
        enabled: widget.enabled,
        onShowHoverHighlight: _setHovered,
        onShowFocusHighlight: _setFocused,
        child: Material(
          color: background,
          shape: effectiveShape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.enabled ? widget.onTap : null,
            customBorder: baseShape,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.minHeight),
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}
