import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/layout/ui_scale_scope.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'adaptive_columns.dart';
import 'app_chrome.dart';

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

/// 带有轻标题的设置分区卡片；宽屏下作为网格单元自适应分栏。
class AppSettingsSection extends StatelessWidget {
  const AppSettingsSection({
    super.key,
    required this.title,
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
  });

  final String title;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      AppSectionHeader(title, subtle: true),
      const SizedBox(height: AppMetrics.spaceSm),
      AppSectionCard(padding: padding, child: child),
    ],
  );
}

/// 响应式设置分区网格：手机端单列纵向排布，平板/桌面宽屏自动双列瀑布流分栏。
class AppSettingsGrid extends StatelessWidget {
  const AppSettingsGrid({
    super.key,
    required this.children,
    this.maxColumns = 2,
    this.minColumnWidth = 380,
    this.spacing = AppMetrics.sectionGap,
  });

  final List<Widget> children;
  final int maxColumns;
  final double minColumnWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) => AdaptiveColumns(
    minColumnWidth: minColumnWidth,
    maxColumns: maxColumns,
    spacing: spacing,
    flow: AdaptiveColumnsFlow.masonry,
    children: children,
  );
}
