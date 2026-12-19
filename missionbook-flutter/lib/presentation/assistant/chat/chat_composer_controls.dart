import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_common_widgets.dart';

ButtonStyle chatComposerToolStyle(
  BuildContext context, {
  bool active = false,
  bool labeled = false,
  bool send = false,
  Color? feedback,
}) {
  final colors = context.appColors;
  final tint = feedback ?? colors.primary;
  final diameter = send ? 36.0 : 30.0;
  return IconButton.styleFrom(
    minimumSize: const Size.square(AppMetrics.touchTargetMin),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    iconSize: AppMetrics.iconMd,
    foregroundColor: active ? colors.primary : colors.textSecondary,
    disabledForegroundColor: colors.onDisabled,
    overlayColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
  ).copyWith(
    textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelMedium),
    // 命中区保留 48，状态底色只包住图标或文字。
    foregroundBuilder: (context, states, child) {
      final focused = states.contains(WidgetState.focused);
      final opacity = states.contains(WidgetState.pressed)
          ? .16
          : focused || states.contains(WidgetState.hovered)
          ? .09
          : .0;
      return AnimatedContainer(
        duration: AppMotion.resolve(context, AppMotion.quick),
        curve: AppMotion.curve,
        constraints: BoxConstraints(minWidth: diameter, minHeight: diameter),
        padding: EdgeInsets.symmetric(horizontal: labeled ? 9 : 0),
        decoration: ShapeDecoration(
          color: Color.alphaBlend(
            tint.withValues(alpha: opacity),
            active ? colors.primarySoft : Colors.transparent,
          ),
          shape: StadiumBorder(
            side: BorderSide(
              color: focused ? tint : Colors.transparent,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
        ),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      );
    },
  );
}

class ChatComposerMenu<T> extends StatelessWidget {
  const ChatComposerMenu({
    super.key,
    this.controller,
    required this.tooltip,
    required this.icon,
    this.label,
    this.enabled = true,
    this.menuWidth,
    this.alignRight = false,
    required this.onSelected,
    required this.items,
  });

  final MenuController? controller;
  final String tooltip;
  final Widget icon;
  final String? label;
  final bool enabled;
  final double? menuWidth;
  final bool alignRight;
  final ValueChanged<T> onSelected;
  final List<ChatComposerMenuItem<T>> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final caption = label;
    final width =
        menuWidth ??
        (items.any((item) => item.subtitle != null) ? 264.0 : 192.0);
    final available =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        40;
    final resolvedWidth = available.clamp(0.0, width).toDouble();
    final totalMenuWidth = resolvedWidth + AppMetrics.spaceSm * 2;
    final alignmentOffset = alignRight
        ? Offset(-(totalMenuWidth - AppMetrics.touchTargetMin).clamp(0.0, totalMenuWidth), 4)
        : Offset.zero;

    return MenuAnchor(
      controller: controller,
      consumeOutsideTap: true,
      alignmentOffset: alignmentOffset,
      animated: !MediaQuery.disableAnimationsOf(context),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colors.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(colors.shadow),
        elevation: const WidgetStatePropertyAll(4),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            side: BorderSide(color: colors.hairline),
          ),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.all(AppMetrics.spaceSm),
        ),
      ),
      menuChildren: [
        for (final item in items)
          Builder(
            builder: (context) => SizedBox(
              width: resolvedWidth,
              child: ChatComposerOption(
                key: item.key,
                selected: item.selected,
                enabled: enabled && item.enabled,
                onTap: () {
                  MenuController.maybeOf(context)!.close();
                  onSelected(item.value);
                },
                child: ChatComposerOptionLabel(
                  label: item.label,
                  icon: item.icon,
                  subtitle: item.subtitle,
                  selected: item.selected,
                  enabled: enabled && item.enabled,
                ),
              ),
            ),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: tooltip,
        onPressed: !enabled
            ? null
            : menu.isOpen
            ? menu.close
            : () => menu.open(),
        style: chatComposerToolStyle(
          context,
          active: menu.isOpen,
          labeled: caption != null,
        ),
        icon: caption == null
            ? icon
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: !enabled
                            ? colors.onDisabled
                            : menu.isOpen
                            ? colors.primary
                            : colors.textSecondary,
                      ),
                    ),
                  ),
                  const Icon(Icons.expand_more, size: 14),
                ],
              ),
      ),
    );
  }
}

class ChatComposerMenuItem<T> {
  const ChatComposerMenuItem({
    this.key,
    required this.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.selected = false,
    this.enabled = true,
  });
  final Key? key;
  final T value;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool selected;
  final bool enabled;
}

class ChatComposerOption extends StatelessWidget {
  const ChatComposerOption({
    super.key,
    this.selected = false,
    this.enabled = true,
    required this.onTap,
    required this.child,
  });
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppInteractiveSurface(
    selected: selected,
    enabled: enabled,
    minHeight: 40,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    onTap: onTap,
    child: child,
  );
}

class ChatComposerOptionLabel extends StatelessWidget {
  const ChatComposerOptionLabel({
    super.key,
    required this.label,
    this.icon,
    this.subtitle,
    required this.selected,
    this.enabled = true,
  });
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final color = !enabled
        ? colors.onDisabled
        : selected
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
        if (selected) ...[
          const SizedBox(width: AppMetrics.spaceSm),
          Icon(
            Icons.check_rounded,
            size: AppMetrics.iconSm,
            color: colors.primary,
          ),
        ],
      ],
    );
  }
}
