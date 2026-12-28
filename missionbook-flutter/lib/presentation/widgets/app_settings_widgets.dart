import 'package:flutter/material.dart';

import '../../application/settings/app_settings_index.dart';
import '../../core/layout/app_layout.dart';
import '../../core/layout/ui_scale_scope.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'adaptive_columns.dart';
import 'app_chrome.dart';
import 'app_common_widgets.dart';
import 'app_help_label.dart';
import 'detail_pane.dart';

/// 设置页卡片内统一使用的行分隔线。
const appSettingsRowDivider = Divider(
  height: 1,
  indent: AppMetrics.spaceLg,
  endIndent: AppMetrics.spaceLg,
);

/// 自动在设置项之间插入 [appSettingsRowDivider] 的列容器。
class AppSettingsCardColumn extends StatelessWidget {
  const AppSettingsCardColumn({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) items.add(appSettingsRowDivider);
      items.add(children[i]);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    );
  }
}

/// 设置类页面的统一行：56 高、单行标题（可选问号说明）、右侧当前值与尾部动作。
/// 行的留白和反馈圆角由 [AppInteractiveSurface] 提供。
class AppSettingsRow extends StatelessWidget {
  const AppSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.help,
    this.value,
    this.wrapValue = false,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  /// 整行和开关使用同一个动作；保存或不可用时两处同步禁用。
  factory AppSettingsRow.toggle({
    Key? key,
    Key? switchKey,
    required IconData icon,
    required String title,
    required bool checked,
    required ValueChanged<bool>? onChanged,
    String? help,
    String? value,
    bool wrapValue = false,
  }) {
    final toggle = onChanged == null ? null : () => onChanged(!checked);
    return AppSettingsRow(
      key: key,
      icon: icon,
      title: title,
      help: help,
      value: value,
      wrapValue: wrapValue,
      enabled: onChanged != null,
      trailing: Semantics(
        container: true,
        label: title,
        toggled: checked,
        enabled: onChanged != null,
        excludeSemantics: true,
        onTap: toggle,
        child: Switch(key: switchKey, value: checked, onChanged: onChanged),
      ),
      onTap: toggle,
    );
  }

  /// 目录和搜索复用同一行，标题与详情页导航使用同一份定义。
  factory AppSettingsRow.link(
    BuildContext context,
    AppSettingEntryId id, {
    Key? key,
    required IconData icon,
    required WidgetBuilder builder,
    String? value,
    String? help,
    bool enabled = true,
    double? maxWidth,
  }) => AppSettingsRow(
    key: key,
    icon: icon,
    title: id.entry.title,
    value: value,
    help: help ?? id.entry.subtitle,
    enabled: enabled,
    onTap: enabled
        ? () => openDetailPane<void>(
            context,
            label: id.entry.title,
            builder: builder,
            maxWidth: maxWidth,
          )
        : null,
  );

  final IconData icon;
  final String title;
  final String? help;
  final String? value;

  /// 完整显示版本、路径等不可截断的信息。窄屏或大字号时移到标题下方。
  final bool wrapValue;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final active = enabled && onTap != null;
    // 比例只调整行密度；触控高度仍保留项目统一的 48dp 下限。
    final factor = UiScaleScope.factorOf(context);
    final minHeight = (56 * factor).clamp(
      AppMetrics.touchTargetMin,
      double.infinity,
    );
    final iconSize = (AppMetrics.iconMd * factor).clamp(16.0, 24.0);
    final trimmedHelp = help?.trim();
    final hasHelp = trimmedHelp != null && trimmedHelp.isNotEmpty;
    final trimmedValue = value?.trim();
    final hasValue = trimmedValue != null && trimmedValue.isNotEmpty;
    final titleStyle = text.titleSmall?.copyWith(
      color: enabled ? colors.textPrimary : colors.onDisabled,
    );
    return AppInteractiveSurface(
      enabled: enabled,
      onTap: active ? onTap : null,
      minHeight: minHeight,
      padding: EdgeInsets.symmetric(
        horizontal: AppMetrics.rowHorizontalInset,
        vertical: AppMetrics.spaceSm * factor,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxValueWidth = (constraints.maxWidth * 0.42).clamp(
            80.0,
            240.0,
          );
          final stacked =
              hasValue &&
              (wrapValue ||
                  trailing != null ||
                  MediaQuery.textScalerOf(context).scale(1) > 1.3) &&
              constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(360);
          final valueStyle = text.bodyMedium?.copyWith(
            color: enabled ? colors.textSecondary : colors.onDisabled,
          );
          final heading = hasHelp
              ? AppHelpLabel(
                  label: title,
                  message: trimmedHelp,
                  enabled: enabled,
                  style: titleStyle,
                )
              : Text(
                  title,
                  maxLines: wrapValue ? null : 2,
                  overflow: wrapValue ? null : TextOverflow.ellipsis,
                  style: titleStyle,
                );
          return Row(
            children: [
              Icon(
                icon,
                size: iconSize,
                color: enabled ? colors.textSecondary : colors.onDisabled,
              ),
              SizedBox(width: AppMetrics.spaceMd * factor),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            heading,
                            const SizedBox(height: AppMetrics.spaceXs),
                            Text(
                              trimmedValue,
                              maxLines: wrapValue ? null : 2,
                              overflow: wrapValue
                                  ? null
                                  : TextOverflow.ellipsis,
                              style: valueStyle,
                            ),
                          ],
                        )
                      : heading,
                ),
              ),
              if (hasValue && !stacked) ...[
                SizedBox(width: AppMetrics.spaceSm * factor),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: wrapValue
                        ? constraints.maxWidth * 0.56
                        : maxValueWidth,
                  ),
                  child: Text(
                    trimmedValue,
                    maxLines: wrapValue ? null : 1,
                    overflow: wrapValue ? null : TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: valueStyle,
                  ),
                ),
              ],
              if (trailing != null) ...[
                SizedBox(width: AppMetrics.spaceSm * factor),
                trailing!,
              ] else if (active) ...[
                SizedBox(
                  width: hasValue
                      ? AppMetrics.spaceXs
                      : AppMetrics.spaceSm * factor,
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: iconSize,
                  color: colors.textSecondary,
                ),
              ],
            ],
          );
        },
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
    this.help,
    this.padding = const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
  });

  AppSettingsSection.rows({
    super.key,
    required this.title,
    required List<Widget> children,
    this.help,
  }) : padding = EdgeInsets.zero,
       child = AppSettingsCardColumn(children: children);

  final String title;
  final Widget child;
  final String? help;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final subtleStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    final trimmedHelp = help?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (trimmedHelp != null && trimmedHelp.isNotEmpty)
          AppHelpLabel(
            label: title,
            message: trimmedHelp,
            style: subtleStyle,
            maxLines: 1,
          )
        else
          AppSectionHeader(title, subtle: true),
        const SizedBox(height: AppMetrics.spaceSm),
        AppSectionCard(padding: padding, child: child),
      ],
    );
  }
}

/// 按目录中的分组显示当前可用的行，保持调用方给出的顺序。
List<Widget> groupedSettingRows(Map<AppSettingEntryId, Widget> rows) {
  final groups = <String, List<Widget>>{};
  for (final row in rows.entries) {
    (groups[row.key.entry.group] ??= []).add(row.value);
  }
  return [
    for (final group in groups.entries)
      AppSettingsSection.rows(title: group.key, children: group.value),
  ];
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
