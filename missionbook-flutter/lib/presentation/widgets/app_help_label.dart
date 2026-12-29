import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

/// A label with contextual help that also works on touch and with a keyboard.
class AppHelpLabel extends StatefulWidget {
  const AppHelpLabel({
    super.key,
    required this.label,
    required this.message,
    this.style,
    this.enabled = true,
    this.maxLines = 2,
  });

  final String label;
  final String message;
  final TextStyle? style;
  final bool enabled;
  final int maxLines;

  @override
  State<AppHelpLabel> createState() => _AppHelpLabelState();
}

class _AppHelpLabelState extends State<AppHelpLabel> {
  final _tooltip = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            widget.label,
            maxLines: widget.maxLines,
            overflow: TextOverflow.ellipsis,
            style: widget.style,
          ),
        ),
        const SizedBox(width: AppMetrics.spaceXs),
        Tooltip(
          key: _tooltip,
          message: widget.message,
          textAlign: TextAlign.start,
          textStyle: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: colors.textPrimary),
          decoration: BoxDecoration(
            color: colors.card,
            border: Border.all(color: colors.hairline),
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            boxShadow: [BoxShadow(color: colors.shadow, blurRadius: 8)],
          ),
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          triggerMode: TooltipTriggerMode.longPress,
          constraints: const BoxConstraints(maxWidth: 320),
          margin: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd),
          showDuration: const Duration(seconds: 10),
          child: IconButton(
            key: ValueKey('help-${widget.label}'),
            icon: Icon(
              Icons.help_outline_rounded,
              color: widget.enabled ? colors.textSecondary : colors.onDisabled,
            ),
            iconSize: AppMetrics.iconSm,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: AppMetrics.inlineHelpSize,
              minHeight: AppMetrics.inlineHelpSize,
            ),
            style:
                IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ).copyWith(
                  foregroundBuilder: (context, states, child) =>
                      AppTheme.compactIconButtonFeedback(
                        context,
                        states,
                        child,
                        tint: colors.primary,
                        diameter: AppMetrics.inlineHelpSize,
                      ),
                ),
            onPressed: () => _tooltip.currentState?.ensureTooltipVisible(),
          ),
        ),
      ],
    );
  }
}
