import 'package:flutter/material.dart';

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
  });

  final IconData icon;
  final String title;
  final String summary;
  final String help;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppSectionCard(
    padding: EdgeInsets.zero,
    child: AppExpansionTile(
      insetHeader: false,
      headerVerticalPadding: AppMetrics.spaceXs,
      leading: Icon(
        icon,
        size: AppMetrics.iconMd,
        color: context.appColors.textSecondary,
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            flex: 3,
            child: AppHelpLabel(
              label: title,
              style: Theme.of(context).textTheme.titleSmall,
              message: help,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Flexible(
            flex: 2,
            child: Text(
              summary,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
      children: children,
    ),
  );
}
