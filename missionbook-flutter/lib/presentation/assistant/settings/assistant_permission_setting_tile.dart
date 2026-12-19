import 'package:flutter/material.dart';

import '../../../core/layout/ui_scale_scope.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_help_label.dart';

class AssistantPermissionSettingTile extends StatelessWidget {
  const AssistantPermissionSettingTile({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.help,
    required this.children,
    this.card = false,
  });

  final IconData icon;
  final String title;
  final String summary;
  final String help;
  final List<Widget> children;
  final bool card;

  @override
  Widget build(BuildContext context) {
    final factor = UiScaleScope.factorOf(context);
    final minHeight = (56 * factor).clamp(
      AppMetrics.touchTargetMin,
      double.infinity,
    );
    final iconSize = (AppMetrics.iconMd * factor).clamp(16.0, 24.0);
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final tile = AppExpansionTile(
      insetHeader: false,
      headerMinHeight: minHeight,
      headerVerticalPadding: AppMetrics.spaceSm * factor,
      leadingSpacing: AppMetrics.spaceMd * factor,
      trailingIconSize: iconSize,
      leading: Icon(icon, size: iconSize, color: colors.textSecondary),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            flex: 3,
            child: AppHelpLabel(
              label: title,
              style: text.titleSmall?.copyWith(color: colors.textPrimary),
              message: help,
            ),
          ),
          SizedBox(width: AppMetrics.spaceSm * factor),
          Flexible(
            flex: 2,
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: text.bodyMedium?.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
      ),
      children: children,
    );
    if (!card) return tile;
    return AppSectionCard(padding: EdgeInsets.zero, child: tile);
  }
}
