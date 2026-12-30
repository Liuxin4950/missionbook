import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

/// 可复用的交互行表面，统一选中、悬停和键盘聚焦的颜色与内边距。
class AppInteractiveSurface extends StatefulWidget {
  const AppInteractiveSurface({
    super.key,
    required this.child,
    this.inkWellKey,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.enabled = true,
    this.baseColor = Colors.transparent,
    this.selectedColor,
    this.padding = AppMetrics.textButtonPadding,
    this.minHeight = AppMetrics.touchTargetMin,
    this.borderRadius = AppMetrics.radiusMd,
    this.shape,
    this.showHoverWhenSelected = true,
    this.semanticLabel,
    this.semanticValue,
    this.semanticExpanded,
  });

  final Widget child;
  final Key? inkWellKey;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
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
  final String? semanticLabel;
  final String? semanticValue;
  final bool? semanticExpanded;

  @override
  State<AppInteractiveSurface> createState() => _AppInteractiveSurfaceState();
}

class _AppInteractiveSurfaceState extends State<AppInteractiveSurface> {
  bool _focused = false;

  void _setFocused(bool value) {
    if (_focused == value || !mounted) return;
    setState(() => _focused = value);
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.selected
        ? widget.selectedColor ?? context.appColors.primarySoft
        : widget.baseColor;
    final baseShape =
        widget.shape ??
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.borderRadius),
        );
    final effectiveShape = _focused && widget.enabled
        ? baseShape.copyWith(side: BorderSide(color: context.appColors.primary))
        : baseShape;

    return Semantics(
      label: widget.semanticLabel,
      value: widget.semanticValue,
      expanded: widget.semanticExpanded,
      button: widget.onTap != null || widget.onLongPress != null,
      enabled: widget.enabled,
      selected: widget.selected,
      child: Material(
        animationDuration: AppMotion.resolve(context, AppMotion.quick),
        color: background,
        shape: effectiveShape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: widget.inkWellKey,
          onTap: widget.enabled ? widget.onTap : null,
          onLongPress: widget.enabled ? widget.onLongPress : null,
          onFocusChange: _setFocused,
          hoverColor: widget.selected && !widget.showHoverWhenSelected
              ? Colors.transparent
              : null,
          customBorder: baseShape,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.minHeight),
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// 点击区域可以大于药丸。底色、悬停、按下和焦点描边都绘制在内容的同一个轮廓上。
class AppPillButton extends StatelessWidget {
  const AppPillButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.background = Colors.transparent,
    this.foreground,
    this.highlightForeground,
    this.textStyle,
    this.hitPadding = EdgeInsets.zero,
    this.surfaceKey,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final Color background;
  final Color? foreground;
  // 分段控件共用一个选中底色时，用图标和文字反馈鼠标交互。
  final Color? highlightForeground;
  final TextStyle? textStyle;
  final EdgeInsetsGeometry hitPadding;
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final palette = context.appColors;
    final highlight = highlightForeground;
    final foregroundStates = highlight == null
        ? null
        : WidgetStateProperty<Color>.fromMap({
            WidgetState.disabled: palette.onDisabled,
            WidgetState.pressed: palette.primary,
            WidgetState.hovered | WidgetState.focused: highlight,
            WidgetState.any: foreground ?? palette.textPrimary,
          });
    return TextButton(
      onPressed: onPressed,
      clipBehavior: Clip.none,
      style:
          TextButton.styleFrom(
            foregroundColor: foreground ?? palette.textPrimary,
            disabledForegroundColor: palette.onDisabled,
            minimumSize: const Size.square(AppMetrics.touchTargetMin),
            padding: hitPadding,
            visualDensity: VisualDensity.standard,
            shape: const StadiumBorder(),
            textStyle: textStyle,
            // TextButton 负责命中、焦点与键盘。状态反馈由下方内容层绘制。
            overlayColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
          ).copyWith(
            foregroundColor: foregroundStates,
            iconColor: foregroundStates,
            foregroundBuilder: (context, states, content) {
              return AnimatedContainer(
                key: surfaceKey,
                duration: AppMotion.resolve(context, AppMotion.quick),
                curve: AppMotion.curveOf(context),
                decoration: AppTheme.compactFeedbackDecoration(
                  states,
                  tint: palette.primary,
                  background: background,
                  highlightBackground: highlight == null,
                ),
                child: content,
              );
            },
          ),
      child: child,
    );
  }
}

/// 空态插画在首次可见时轻轻进入；不循环，也不代表正在保存或执行。
class AppIllustration extends StatefulWidget {
  const AppIllustration({
    super.key,
    required this.asset,
    required this.width,
    required this.height,
  });

  final String asset;
  final double width;
  final double height;

  @override
  State<AppIllustration> createState() => _AppIllustrationState();
}

class _AppIllustrationState extends State<AppIllustration>
    with SingleTickerProviderStateMixin {
  late final _entrance = AnimationController(
    vsync: this,
    duration: AppMotion.entrance,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = AppMotion.resolve(context, AppMotion.entrance);
    _entrance.duration = duration;
    if (duration == Duration.zero) {
      _started = true;
      _entrance.value = 1; // 系统要求减少动态效果时，直接展示最终状态。
    } else if (!_started && TickerMode.valuesOf(context).enabled) {
      _started = true;
      _entrance.forward(); // IndexedStack 中隐藏的页面不提前播放入场。
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _entrance,
    child: Image.asset(
      widget.asset,
      width: widget.width,
      height: widget.height,
      cacheWidth: (widget.width * 3).round(),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    ),
    builder: (context, child) {
      final progress = AppMotion.spatialCurveOf(
        context,
      ).transform(_entrance.value);
      final fade = AppMotion.curveOf(
        context,
      ).transform(_entrance.value).clamp(0.0, 1.0);
      return Opacity(
        opacity: fade,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - progress)),
          child: child,
        ),
      );
    },
  );
}

/// 统一的状态与能力标签，全部使用语义色板与文字角色。
enum AppBadgeTone { neutral, primary, warning, error, accent }

class AppStatusBadge extends StatelessWidget {
  const AppStatusBadge({
    super.key,
    required this.label,
    this.icon,
    this.tone = AppBadgeTone.neutral,
    this.pill = false,
    this.emphasized = false,
    this.padding,
  });

  final String label;
  final IconData? icon;
  final AppBadgeTone tone;
  final bool pill;
  final bool emphasized;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.appColors;
    final (background, foreground) = switch (tone) {
      AppBadgeTone.primary => (palette.primarySoft, palette.primary),
      AppBadgeTone.warning => (palette.warningSoft, palette.warning),
      AppBadgeTone.error => (palette.errorSoft, palette.error),
      AppBadgeTone.accent => (palette.accent, palette.onAccent),
      AppBadgeTone.neutral => (palette.surfaceMuted, palette.textSecondary),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(
          pill ? AppMetrics.radiusPill : AppMetrics.radiusSm,
        ),
      ),
      child: Padding(
        padding:
            padding ??
            EdgeInsets.symmetric(
              horizontal: pill ? AppMetrics.spaceMd : AppMetrics.spaceSm,
              vertical: AppMetrics.spaceXs,
            ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: AppMetrics.iconXs, color: foreground),
              const SizedBox(width: AppMetrics.spaceXs),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: emphasized ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空态共用插画尺寸、文字层级与间距；各页提供自己的真实说明和操作。
class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    super.key,
    required this.title,
    this.asset,
    this.illustrationKey,
    this.details,
    this.actions,
    this.illustrationGap = AppMetrics.spaceLg,
    this.horizontalWhenWide = false,
  });

  final String title;
  final String? asset;
  final Key? illustrationKey;
  final Widget? details;
  final Widget? actions;

  /// 插画与说明之间的距离；空卡需要紧凑时可单独收短。
  final double illustrationGap;
  final bool horizontalWhenWide;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide =
          horizontalWhenWide &&
          box.maxWidth >= 640 * MediaQuery.textScalerOf(context).scale(1);
      final words = Column(
        crossAxisAlignment: wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: wide ? TextAlign.start : TextAlign.center,
          ),
          if (details != null) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            DefaultTextStyle.merge(
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
              child: details!,
            ),
          ],
          if (actions != null) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            actions!,
          ],
        ],
      );
      final picture = asset == null
          ? null
          : AppIllustration(
              key: illustrationKey,
              asset: asset!,
              width: wide ? 240 : 192,
              height: wide ? 160 : 128,
            );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXxl),
        child: wide
            ? Row(
                children: [
                  if (picture != null) ...[
                    picture,
                    const SizedBox(width: AppMetrics.space3Xl),
                  ],
                  Expanded(child: words),
                ],
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (picture != null) ...[
                        picture,
                        SizedBox(height: illustrationGap),
                      ],
                      words,
                    ],
                  ),
                ),
              ),
      );
    },
  );
}
