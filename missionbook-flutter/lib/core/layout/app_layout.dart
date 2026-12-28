import 'package:flutter/material.dart';

import 'ui_scale_scope.dart';

/// 窗口宽度分档：只决定导航形态与弹层样式。
/// 是否双栏与表单是否两列由内容区/面板自身宽度决定，不与档位绑死。
enum WindowClass {
  /// 手机形态：底部胶囊导航、单列、底部弹层。
  compact,

  /// 平板竖屏/小窗：侧栏导航、单列居中、弹层居中对话框。
  medium,

  /// 平板横屏/桌面：侧栏导航；内容区够宽时启用双栏。
  expanded,
}

/// 全局窗口分档、内容区宽度约束和响应式布局规则。
abstract final class AppLayout {
  static const maxPageWidth = 792.0; // 并排右栏中详情与阅读表面的限宽。
  static const dashboardMaxWidth = double.infinity; // 默认全屏/整窗模式铺满 100% 可用宽度。
  static const assistantPaneMaxWidth = 1180.0;
  static const formMaxWidth = 1080.0;

  /// 并排右栏中设置首页与多栏设置页的居中最大宽度。
  static const settingsMaxWidth = 1160.0;

  /// 并排右栏中单栏表单与明细设置子页的最大阅读/编辑宽度。
  static const settingsFormMaxWidth = 760.0;

  /// 小组件外观编辑器等双栏预览设置页的最大宽度。
  static const widgetSettingsMaxWidth = 960.0;
  static const dashboardSplitWidth = 840.0; // 已扣除侧栏和页面边距。

  // 断点（语义化常量）：compact < mediumBreakpoint ≤ medium < expandedBreakpoint。
  static const mediumBreakpoint = 600.0;
  static const expandedBreakpoint = 840.0;
  static const extendedRailBreakpoint = 1200.0; // 平板优先把空间留给正文。

  /// 高度不足视为手机横屏：常驻侧栏和双栏都应让位给单列阅读。
  static const compactHeight = 480.0;

  /// 开发会话最终回复的阅读上限；比整页窄，长文本按行宽换行。
  static const assistantReadingMaxWidth = 820.0;

  /// 开发工作区常驻侧栏的内容宽度门槛；与字号放大后的实际宽度比较。
  static const workbenchSplitMinWidth = 1000.0;

  static bool useExtendedRail(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= extendedRailBreakpoint;

  // 统一分页宽度：工作区最小宽 + 分隔槽 + 右栏最小宽。
  // 只有内容区凑齐三者才并排，否则右栏占满窗口。
  static const paneLeftMin = 480.0;
  static const paneGap = 24.0;
  static const paneRightMin = 360.0;
  static const paneMinContentWidth = paneLeftMin + paneGap + paneRightMin;

  // 分隔槽总占宽 24，中间 8 宽门轨；详情与助手共用相同几何。
  static const splitDoorWidth = paneGap;
  static const splitDoorTrackWidth = 8.0;

  // 侧栏实际占位（含 1dp 边线）：常规 88+1、扩展 176+1。
  // 外壳与助手顶栏共用同一换算，窗口宽度决定助手分屏是否可用。
  static const railWidthCompact = 89.0;
  static const railWidthExtended = 177.0;

  static double railWidthForWindow(double windowWidth) =>
      windowWidth >= extendedRailBreakpoint
      ? railWidthExtended
      : railWidthCompact;

  /// 按窗口宽度推断是否能显示共用分页门；手机宽度恒为 false。
  static bool canShowSplitPaneForWindow(double windowWidth) =>
      canSplitPane(windowWidth - railWidthForWindow(windowWidth));

  /// 同时按宽度和高度判断是否可并排分屏；横屏手机（高度 < [compactHeight]）保持单列。
  static bool canShowSplitPaneForSize(Size size) =>
      size.height >= compactHeight && canShowSplitPaneForWindow(size.width);

  // 表单字段并排成两列所需的面板宽度；表单在哪个面板就按哪个面板的宽度判定。
  static const formTwoColumnMinWidth = 560.0;

  // 右栏/对话框弹层的阅读限宽。
  static const detailPaneMaxWidth = 640.0;

  // 助手在宽屏右栏中容纳会话侧栏和正文；宽度不足时页面自行收起侧栏。
  static const assistantSidebarBreakpoint = 1000.0;

  static WindowClass windowClassOf(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return windowClassForSize(size.width, size.height);
  }

  /// 纯函数分档：布局测试直接按宽度断言，不必构造 BuildContext。
  static WindowClass windowClassForWidth(double width) {
    if (width < mediumBreakpoint) return WindowClass.compact;
    if (width < expandedBreakpoint) return WindowClass.medium;
    return WindowClass.expanded;
  }

  /// 同时按宽度和高度分档：手机横屏（高度 < [compactHeight]）归为 compact。
  ///
  /// 与 [windowClassForWidth] 分开保留，避免既有页面只看宽度的行为被改变。
  static WindowClass windowClassForSize(double width, double height) =>
      height < compactHeight ? WindowClass.compact : windowClassForWidth(width);

  /// 开发会话是否保留常驻侧栏：只有 expanded 且宽度、高度都满足门槛。
  ///
  /// [textScale] 放大字号后，1000dp 的正文门槛按比例提高；不够时退回抽屉。
  static bool showsPersistentAssistantSidebar({
    required double width,
    required double height,
    required double textScale,
  }) =>
      windowClassForSize(width, height) == WindowClass.expanded &&
      height >= compactHeight &&
      width >= workbenchSplitMinWidth * textScale;

  /// 开发聊天的水平边距：窄屏或横屏手机用 16，其余 24。
  /// 界面比例只缩放这一段留白，不改变阅读限宽。
  static double assistantReadingPadding(BuildContext context) {
    final factor = UiScaleScope.factorOf(context);
    final size = MediaQuery.sizeOf(context);
    final base = size.width < mediumBreakpoint || size.height < compactHeight
        ? 16.0
        : 24.0;
    return base * factor;
  }

  /// 内容区（已扣除侧栏）能否容纳左右两栏的最小宽度。
  static bool canSplitPane(double contentWidth) =>
      contentWidth >= paneMinContentWidth;

  static double horizontalPadding(BuildContext context) {
    final factor = UiScaleScope.factorOf(context);
    final base = MediaQuery.sizeOf(context).width < 360 ? 16.0 : 24.0;
    return base * factor;
  }

  static EdgeInsets pagePadding(BuildContext context) =>
      EdgeInsets.all(horizontalPadding(context));

  static EdgeInsets scrollablePagePadding(BuildContext context) {
    final base = pagePadding(context);
    return base.copyWith(
      bottom: base.bottom + MediaQuery.paddingOf(context).bottom,
    );
  }
}
