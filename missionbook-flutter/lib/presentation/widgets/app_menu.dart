import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

bool get usesDesktopMenus => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  _ => false,
};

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
                ListTile(
                  key: action.key,
                  enabled: action.enabled,
                  title: action.content,
                  onTap: action.enabled
                      ? () => Navigator.pop(context, action.value)
                      : null,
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
        PopupMenuItem<T>(
          key: action.key,
          value: action.value,
          enabled: action.enabled,
          child: action.content,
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
