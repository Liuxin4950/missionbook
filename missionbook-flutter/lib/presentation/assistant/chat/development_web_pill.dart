import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

class DevelopmentWebPill extends StatefulWidget {
  const DevelopmentWebPill({
    super.key,
    required this.onSwitchToNative,
    required this.onReload,
    required this.onOpenExternal,
    required this.onOpenSettings,
    this.onBack,
    this.modeMenu,
  });

  final VoidCallback? onBack;
  final VoidCallback onSwitchToNative;
  final VoidCallback onReload;
  final VoidCallback onOpenExternal;
  final VoidCallback onOpenSettings;
  final Widget? modeMenu;

  @override
  State<DevelopmentWebPill> createState() => _DevelopmentWebPillState();
}

class _DevelopmentWebPillState extends State<DevelopmentWebPill> {
  bool _expanded = false;

  Widget _action(Key key, String tooltip, IconData icon, VoidCallback? onTap) =>
      IconButton(
        key: key,
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon),
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.appColors;
    return Material(
      key: const Key('development-web-pill'),
      color: palette.card,
      elevation: 4,
      shadowColor: palette.shadow,
      shape: StadiumBorder(side: BorderSide(color: palette.hairline)),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: AppMotion.resolve(context, AppMotion.quick),
        curve: AppMotion.curve,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceXs),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.onBack != null)
                _action(
                  const Key('development-web-back'),
                  '返回',
                  Icons.arrow_back_rounded,
                  widget.onBack,
                ),
              _action(
                const Key('development-view-mode-toggle'),
                '切回精简视图',
                Icons.view_compact_alt_outlined,
                widget.onSwitchToNative,
              ),
              if (_expanded) ...[
                _action(
                  const Key('development-web-reload'),
                  '刷新完整 DSH',
                  Icons.refresh_rounded,
                  widget.onReload,
                ),
                _action(
                  const Key('development-web-open-external'),
                  '在外部浏览器打开',
                  Icons.open_in_new_rounded,
                  widget.onOpenExternal,
                ),
                if (widget.modeMenu != null) widget.modeMenu!,
                _action(
                  const Key('assistant-settings'),
                  '开发模式设置',
                  Icons.tune_outlined,
                  widget.onOpenSettings,
                ),
              ],
              _action(
                const Key('development-web-pill-toggle'),
                _expanded ? '收起操作' : '展开操作',
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                () => setState(() => _expanded = !_expanded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
