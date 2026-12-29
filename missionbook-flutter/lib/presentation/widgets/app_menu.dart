import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

bool get usesDesktopMenus => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  _ => false,
};

/// PopupMenuButton 会把图标颜色转换成额外的悬停层。显式传入应用按钮样式，
/// 让图标菜单与相邻按钮共用一个反馈面，文字菜单按内容裁剪。
class AppMenuButton<T> extends StatelessWidget {
  const AppMenuButton({
    super.key,
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
    this.enabled = true,
    this.icon,
    this.child,
    this.style,
    this.compact = false,
  }) : assert(icon == null || child == null);

  final String tooltip;
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final bool enabled;
  final Widget? icon;
  final Widget? child;
  final ButtonStyle? style;
  final bool compact;

  ButtonStyle _compactStyle(BuildContext context) {
    final colors = context.appColors;
    return IconButton.styleFrom(
      minimumSize: const Size.square(AppMetrics.inlineHelpSize),
      maximumSize: const Size.square(AppMetrics.inlineHelpSize),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      iconSize: AppMetrics.iconSm,
      foregroundColor: colors.textSecondary,
      disabledForegroundColor: colors.onDisabled,
      overlayColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
    ).copyWith(
      foregroundBuilder: (context, states, child) =>
          AppTheme.compactIconButtonFeedback(
            context,
            states,
            child,
            tint: colors.primary,
            diameter: AppMetrics.inlineHelpSize,
          ),
    );
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: tooltip,
    enabled: enabled,
    onSelected: onSelected,
    itemBuilder: itemBuilder,
    popUpAnimationStyle: AppMotion.overlayStyle(context),
    padding: compact && child == null
        ? EdgeInsets.zero
        : const EdgeInsets.all(8.0),
    iconSize: compact && child == null ? AppMetrics.iconSm : null,
    style:
        style ??
        (compact && child == null
            ? _compactStyle(context)
            : IconButtonTheme.of(context).style),
    borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    icon: child == null ? icon ?? const Icon(Icons.more_horiz) : null,
    child: child == null
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppMetrics.touchTargetMin,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
                vertical: AppMetrics.spaceXs,
              ),
              child: child,
            ),
          ),
  );
}

/// 保留 Material 菜单的焦点、键盘选择和返回值，反馈裁在每一行的圆角内。
class AppMenuItem<T> extends PopupMenuItem<T> {
  const AppMenuItem({
    super.key,
    required super.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.destructive = false,
    super.enabled,
    this.selected,
  }) : super(
         height: AppMetrics.touchTargetMin,
         padding: AppMetrics.textButtonPadding,
         child: null, // 由 buildChild 按菜单项本身的选中和禁用状态构建。
       );

  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool destructive;
  final bool? selected;

  @override
  PopupMenuItemState<T, AppMenuItem<T>> createState() => _AppMenuItemState<T>();
}

class _AppMenuItemState<T> extends PopupMenuItemState<T, AppMenuItem<T>> {
  @override
  Widget buildChild() => AppMenuLabel(
    label: widget.label,
    icon: widget.icon,
    subtitle: widget.subtitle,
    destructive: widget.destructive,
    selected: widget.selected,
    enabled: widget.enabled,
  );

  @override
  Widget build(BuildContext context) => Semantics(
    selected: widget.selected,
    inMutuallyExclusiveGroup: widget.selected != null,
    child: Padding(
      padding: AppMetrics.menuItemMargin,
      child: Material(
        color: widget.selected == true
            ? context.appColors.primarySoft
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        clipBehavior: Clip.antiAlias,
        child: super.build(context),
      ),
    ),
  );
}

/// 多项操作共用一份内容。桌面按按钮的实际位置弹出，手机在底部展示。
class AppMenuAction<T> {
  const AppMenuAction(
    this.value,
    this.label,
    this.icon, {
    this.key,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
  });
  final T value;
  final String label;
  final IconData icon;
  final Key? key;
  final String? subtitle;
  final bool destructive;
  final bool enabled;

  Widget get content => AppMenuLabel(
    label: label,
    icon: icon,
    subtitle: subtitle,
    destructive: destructive,
    enabled: enabled,
  );
}

Future<T?> showAppActions<T>(
  BuildContext anchor,
  List<AppMenuAction<T>> actions,
) {
  assert(actions.isNotEmpty);
  if (!usesDesktopMenus) {
    return showModalBottomSheet<T>(
      context: anchor,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: AppMotion.overlayStyle(anchor),
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceSm,
            0,
            AppMetrics.spaceSm,
            AppMetrics.spaceMd,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final action in actions)
                Padding(
                  padding: AppMetrics.menuItemMargin,
                  child: ListTile(
                    key: action.key,
                    enabled: action.enabled,
                    title: action.content,
                    onTap: action.enabled
                        ? () => Navigator.pop(context, action.value)
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
  final button = anchor.findRenderObject()! as RenderBox;
  RelativeRect position() => RelativeRect.fromRect(
    button.localToGlobal(Offset(0, button.size.height), ancestor: overlay) &
        Size(button.size.width, 0),
    Offset.zero & overlay.size,
  );
  var last = position();
  return showMenu<T>(
    context: anchor,
    positionBuilder: (_, _) {
      if (button.attached && button.hasSize && overlay.attached) {
        last = position();
      }
      return last;
    },
    requestFocus: true,
    popUpAnimationStyle: AppMotion.overlayStyle(anchor),
    items: [
      for (final action in actions)
        AppMenuItem<T>(
          key: action.key,
          value: action.value,
          enabled: action.enabled,
          label: action.label,
          icon: action.icon,
          subtitle: action.subtitle,
          destructive: action.destructive,
        ),
    ],
  );
}

class AppMenuLabel extends StatelessWidget {
  const AppMenuLabel({
    super.key,
    required this.label,
    this.icon,
    this.subtitle,
    this.selected,
    this.destructive = false,
    this.enabled = true,
  });
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool? selected;
  final bool destructive;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final color = !enabled
        ? colors.onDisabled
        : destructive
        ? colors.error
        : selected == true
        ? colors.primary
        : colors.textPrimary;
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: AppMetrics.iconSm, color: color),
          const SizedBox(width: AppMetrics.spaceSm),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: selected == true
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
            ],
          ),
        ),
        if (selected != null) ...[
          const SizedBox(width: AppMetrics.spaceSm),
          SizedBox.square(
            dimension: AppMetrics.iconSm,
            child: selected == true
                ? Icon(
                    Icons.check_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.primary,
                  )
                : null,
          ),
        ],
      ],
    );
  }
}
