import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'detail_pane.dart';
import 'app_chrome.dart';

/// 二级页面共用的顶栏：浅绿圆形返回、森林绿箭头和靠左标题。
///
/// 这里只统一外观。表单丢弃确认等业务由页面提供的 onBack 处理；
/// 没有自定义处理时，使用 Navigator.maybePop 返回上一页。
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    super.key,
    required this.title,
    this.titleWidget,
    this.onBack,
    this.canGoBack = true,
    this.actions,
    this.maxContentWidth = AppLayout.maxPageWidth,
    this.backButtonKey,
    this.showBackButton = true,
  });

  /// 页面提供的标题，例如“新建任务”或“任务详情”。
  final String title;
  final Widget? titleWidget;

  /// 点击返回时调用的方法；为空时采用普通路由返回。
  final VoidCallback? onBack;

  /// 保存期间可设为 false，按钮保留位置但不能触发返回。
  final bool canGoBack;
  // 详情页可提供“更多”菜单；未提供时保持原有顶栏。
  final List<Widget>? actions;
  final double maxContentWidth; // 与所在页面的正文外框限宽一致。
  final Key? backButtonKey; // 需要稳定定位返回按钮的页面使用。
  final bool showBackButton;

  // Scaffold.appBar 要求 PreferredSizeWidget，以便在布局前取得顶栏高度。
  // 64 只包含工具栏，系统状态栏的安全区域仍由内部 AppBar 处理。
  @override
  Size get preferredSize => const Size.fromHeight(AppMetrics.topBarHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pane = DetailPaneScope.maybeOf(context);
    final restorePane = pane?.canRestorePaneSplit == true;
    final handleBack =
        onBack ??
        () {
          // maybePop 会尊重所在页面的 PopScope，不直接绕过页面的返回保护。
          Navigator.of(context).maybePop();
        };

    return LayoutBuilder(
      builder: (context, box) {
        final contentWidth = pageContentMaxWidth(context, maxContentWidth);
        final inset =
            AppLayout.horizontalPadding(context) +
            ((box.maxWidth - contentWidth) / 2).clamp(0.0, double.infinity);
        return AppBar(
          toolbarHeight: preferredSize.height,
          centerTitle: false,
          automaticallyImplyLeading: false,
          titleSpacing: showBackButton
              ? (titleWidget == null ? AppMetrics.spaceMd : AppMetrics.spaceXs)
              : inset,
          title:
              titleWidget ??
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          titleTextStyle: theme.textTheme.titleMedium,
          actions: [
            // M3 AppBar 会用 IconButton.styleFrom 给操作按钮补 48dp 悬停圆，
            // 与全局 32dp 反馈叠成双环；这里只撤掉该叠加层，保留顶栏前景色。
            Builder(
              builder: (context) => IconButtonTheme(
                data: IconButtonThemeData(
                  style:
                      (IconButtonTheme.of(context).style ?? const ButtonStyle())
                          .copyWith(
                            overlayColor: const WidgetStatePropertyAll(
                              Colors.transparent,
                            ),
                          ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (restorePane)
                      IconButton(
                        key: const Key('pane-restore-split'),
                        tooltip: '还原并排分页',
                        onPressed: pane!.restorePaneSplit,
                        icon: const Icon(Icons.splitscreen_rounded),
                      ),
                    ...?actions,
                  ],
                ),
              ),
            ),
          ],
          actionsPadding: EdgeInsets.only(right: inset),
          // 返回按钮与正文共用左右边距；标准24、窄屏16，加上最小触控宽度。
          leadingWidth: showBackButton
              ? inset + AppMetrics.touchTargetMin
              : null,
          leading: showBackButton
              ? Padding(
                  padding: EdgeInsets.only(left: inset),
                  child: Center(
                    child: AppBackButton(
                      buttonKey: backButtonKey,
                      onPressed: handleBack,
                      canGoBack: canGoBack,
                    ),
                  ),
                )
              : null,
        );
      },
    );
  }
}

/// 全项目共用的返回按钮外观，供顶栏与助手侧栏保持一致。
class AppBackButton extends StatelessWidget {
  const AppBackButton({
    super.key,
    required this.onPressed,
    this.canGoBack = true,
    this.buttonKey,
  });

  final VoidCallback onPressed;
  final bool canGoBack;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      key: buttonKey,
      onPressed: canGoBack ? onPressed : null,
      tooltip: '返回',
      style: AppTheme.surfaceIconButtonStyle(
        context,
        overlayTint: context.appColors.primary,
        fixedSize: const Size(
          AppMetrics.touchTargetMin,
          AppMetrics.touchTargetMin,
        ),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
        backgroundColor: colors.primaryContainer,
        disabledBackgroundColor: colors.primaryContainer,
      ),
      icon: Icon(
        Icons.arrow_back,
        size: AppMetrics.iconLg,
        color: canGoBack ? colors.primary : colors.onSurfaceVariant,
      ),
    );
  }
}
