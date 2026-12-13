import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/layout/ui_scale_scope.dart';
import '../../core/theme/app_metrics.dart';
import '../../core/theme/colors.dart';

/// 设置类页面的统一行：56 高、图标、标题、短说明与尾部动作。
/// 行所在卡片负责圆角与裁剪，按压反馈不再使用原生长条底。
class AppSettingsRow extends StatelessWidget {
  const AppSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final active = enabled && onTap != null;
    // 比例只调整行密度；触控高度仍保留项目统一的 48dp 下限。
    final factor = UiScaleScope.factorOf(context);
    final minHeight = (56 * factor).clamp(
      AppMetrics.touchTargetMin,
      double.infinity,
    );
    final iconSize = (AppMetrics.iconMd * factor).clamp(16.0, 24.0);
    return Semantics(
      button: active,
      enabled: enabled,
      child: InkWell(
        onTap: active ? onTap : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceLg * factor,
              vertical: AppMetrics.spaceSm * factor,
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: iconSize,
                  color: enabled
                      ? context.appColors.textSecondary
                      : context.appColors.onDisabled,
                ),
                SizedBox(width: AppMetrics.spaceMd * factor),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          color: enabled
                              ? context.appColors.textPrimary
                              : context.appColors.onDisabled,
                        ),
                      ),
                      if (subtitle != null) ...[
                        SizedBox(height: 2 * factor),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: enabled
                                ? context.appColors.textSecondary
                                : context.appColors.onDisabled,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  SizedBox(width: AppMetrics.spaceSm * factor),
                  trailing!,
                ] else if (active)
                  Icon(
                    Icons.chevron_right,
                    size: iconSize,
                    color: context.appColors.textSecondary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 设置页主操作在窄窗口占满一行，在较宽内容区靠右显示为紧凑按钮。
class AppSettingsFooterAction extends StatelessWidget {
  const AppSettingsFooterAction({super.key, required this.child});

  /// 需要响应窗口宽度调整的主操作控件。
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fullWidth = constraints.maxWidth < AppLayout.mediumBreakpoint;
      return Align(
        heightFactor: 1,
        alignment: fullWidth ? Alignment.center : Alignment.centerRight,
        child: SizedBox(
          width: fullWidth ? constraints.maxWidth : 240,
          child: child,
        ),
      );
    },
  );
}
