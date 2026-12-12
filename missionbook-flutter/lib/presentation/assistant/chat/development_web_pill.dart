import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/colors.dart';

/// 完整 DSH 内嵌视图的悬浮操作药丸。
///
/// 取代整条顶栏：默认折叠为悬浮在页面顶部中间的紧凑胶囊，只保留
/// 「切回精简视图」与展开入口；展开后提供刷新、外部浏览器打开、
/// 模式切换与开发模式设置。离开完整 DSH 视图后药丸随之卸载，
/// 下次进入时恢复折叠态。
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

  /// 页面返回；为空时不显示返回按钮。
  final VoidCallback? onBack;
  final VoidCallback onSwitchToNative;
  final VoidCallback onReload;
  final VoidCallback onOpenExternal;
  final VoidCallback onOpenSettings;

  /// 规划/开发模式切换入口，由页面注入既有菜单实现。
  final Widget? modeMenu;

  @override
  State<DevelopmentWebPill> createState() => _DevelopmentWebPillState();
}

class _DevelopmentWebPillState extends State<DevelopmentWebPill> {
  bool _expanded = false;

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
          // 窄屏或大字号下展开的操作自动折行，避免药丸横向溢出。
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.onBack != null)
                IconButton(
                  key: const Key('development-web-back'),
                  tooltip: '返回',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              // 与两侧操作统一为纯图标按钮，文案收进 tooltip，
              // 避免一排图标中唯一带文字的按钮显得突兀。
              IconButton(
                key: const Key('development-view-mode-toggle'),
                tooltip: '切回精简视图',
                onPressed: widget.onSwitchToNative,
                icon: const Icon(Icons.view_compact_alt_outlined),
              ),
              if (_expanded) ...[
                IconButton(
                  key: const Key('development-web-reload'),
                  tooltip: '刷新完整 DSH',
                  onPressed: widget.onReload,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  key: const Key('development-web-open-external'),
                  tooltip: '在外部浏览器打开',
                  onPressed: widget.onOpenExternal,
                  icon: const Icon(Icons.open_in_new_rounded),
                ),
                if (widget.modeMenu != null) widget.modeMenu!,
                IconButton(
                  key: const Key('assistant-settings'),
                  tooltip: '开发模式设置',
                  onPressed: widget.onOpenSettings,
                  icon: const Icon(Icons.tune_outlined),
                ),
              ],
              IconButton(
                key: const Key('development-web-pill-toggle'),
                tooltip: _expanded ? '收起操作' : '展开操作',
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
