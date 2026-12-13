import 'app_chrome.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_metrics.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/colors.dart';

/// 全站展开行：标题只占内缩圆角反馈面，展开内容回到所在卡片的内容边界。
class AppExpansionTile extends StatefulWidget {
  const AppExpansionTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.children = const [],
    this.initiallyExpanded = false,
    this.onExpansionChanged,
    this.headerPadding = const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceMd,
      vertical: AppMetrics.spaceSm,
    ),
    this.childrenPadding = const EdgeInsets.fromLTRB(
      AppMetrics.spaceLg,
      AppMetrics.spaceSm,
      AppMetrics.spaceLg,
      AppMetrics.spaceLg,
    ),
    this.insetHeader = true,
    this.iconColor,
    this.expandedCrossAxisAlignment = CrossAxisAlignment.stretch,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final List<Widget> children;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;
  final EdgeInsetsGeometry headerPadding;
  final EdgeInsetsGeometry childrenPadding;
  final bool insetHeader;
  final Color? iconColor;
  final CrossAxisAlignment expandedCrossAxisAlignment;

  @override
  State<AppExpansionTile> createState() => _AppExpansionTileState();
}

class _AppExpansionTileState extends State<AppExpansionTile> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.key is PageStorageKey) {
      _expanded =
          PageStorage.maybeOf(
                context,
              )?.readState(context, identifier: widget.key)
              as bool? ??
          _expanded;
    }
  }

  @override
  void didUpdateWidget(covariant AppExpansionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyExpanded && !oldWidget.initiallyExpanded) {
      _expanded = true;
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (widget.key is PageStorageKey) {
      PageStorage.maybeOf(
        context,
      )?.writeState(context, _expanded, identifier: widget.key);
    }
    widget.onExpansionChanged?.call(_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final duration = AppMotion.resolve(context, AppMotion.quick);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widget.insetHeader ? AppMetrics.spaceSm : 0,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                onTap: _toggle,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AppMetrics.touchTargetMin,
                  ),
                  child: Padding(
                    padding: widget.headerPadding,
                    child: Row(
                      children: [
                        if (widget.leading != null) ...[
                          widget.leading!,
                          const SizedBox(width: AppMetrics.spaceMd),
                        ],
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              DefaultTextStyle.merge(
                                style: text.titleMedium,
                                child: widget.title,
                              ),
                              if (widget.subtitle != null) ...[
                                const SizedBox(height: 2),
                                DefaultTextStyle.merge(
                                  style: text.bodyMedium,
                                  child: widget.subtitle!,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: AppMetrics.spaceSm),
                        widget.trailing ??
                            AnimatedRotation(
                              turns: _expanded ? .5 : 0,
                              duration: duration,
                              curve: AppMotion.curve,
                              child: Icon(
                                Icons.expand_more,
                                size: AppMetrics.iconLg,
                                color:
                                    widget.iconColor ?? context.appColors.textSecondary,
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        AppAnimatedSize(
          duration: duration,
          curve: AppMotion.curve,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Padding(
                  padding: widget.childrenPadding,
                  child: Column(
                    crossAxisAlignment: widget.expandedCrossAxisAlignment,
                    children: widget.children,
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
