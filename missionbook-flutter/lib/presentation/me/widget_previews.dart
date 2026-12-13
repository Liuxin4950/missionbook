import 'package:flutter/material.dart';

import '../../application/platform/today_widget_appearance.dart';
import '../../application/platform/usage_widget_appearance.dart';
import 'widget_appearance_shell.dart';

/// 今日任务小组件预览面板。
class TodayWidgetPreviewPane extends StatelessWidget {
  const TodayWidgetPreviewPane({
    super.key,
    required this.preview,
    required this.sizeClass,
    required this.loading,
    required this.error,
    required this.onSizeClassChanged,
    required this.onRetry,
  });

  final TodayWidgetPreview? preview;
  final TodayWidgetSizeClass sizeClass;
  final bool loading;
  final String? error;
  final ValueChanged<TodayWidgetSizeClass> onSizeClassChanged;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final current = preview;
    final overflowLabel = switch (current?.overflow) {
      TodayWidgetPreviewOverflow.tight => '空间偏紧，已压缩排版',
      TodayWidgetPreviewOverflow.headerOnly => '空间不足，仅保留题头入口',
      _ => null,
    };
    return WidgetPreviewPaneShell(
      keyPrefix: 'today-widget',
      sizeClass: sizeClass,
      loading: loading,
      loadingLabel: '正在生成小组件预览',
      error: error,
      onSizeClassChanged: onSizeClassChanged,
      onRetry: onRetry,
      canvas: current == null ? null : TodayWidgetPreviewCanvas(preview: current),
      sizeLabel: current == null
          ? null
          : '${current.sizeSource.label} ${current.widthDp} × ${current.heightDp} dp',
      overflowLabel: overflowLabel,
    );
  }
}

/// 直接显示 Android 用桌面同一份 RemoteViews 渲染出的图像。
class TodayWidgetPreviewCanvas extends StatelessWidget {
  const TodayWidgetPreviewCanvas({super.key, required this.preview});

  final TodayWidgetPreview preview;

  @override
  Widget build(BuildContext context) => WidgetRenderedImage(
    surfaceKey: const Key('today-widget-preview-surface'),
    widthDp: preview.widthDp,
    heightDp: preview.heightDp,
    renderedPng: preview.renderedPng,
    semanticsLabel: [
      '小组件预览',
      '示例数据',
      preview.sizeClass.label,
      '${preview.sizeSource.label} ${preview.widthDp} × ${preview.heightDp} dp',
      preview.theme.label,
      preview.style.label,
      if (preview.overflow == TodayWidgetPreviewOverflow.tight) '空间偏紧',
      if (preview.overflow == TodayWidgetPreviewOverflow.headerOnly) '仅保留题头入口',
      if (preview.empty == TodayWidgetPreviewEmpty.waiting) '等待同步',
      if (preview.empty == TodayWidgetPreviewEmpty.empty) '今日暂无任务',
    ].join('，'),
  );
}

extension TodayWidgetStyleLabel on TodayWidgetStyle {
  String get label => switch (this) {
    TodayWidgetStyle.paper => '纸页清单',
    TodayWidgetStyle.indexCard => '课程卡片',
    TodayWidgetStyle.minimal => '极简',
    TodayWidgetStyle.timeline => '任务时间轴',
  };
}

extension TodayWidgetThemeLabel on TodayWidgetTheme {
  String get label => switch (this) {
    TodayWidgetTheme.system => '跟随系统',
    TodayWidgetTheme.light => '浅色',
    TodayWidgetTheme.dark => '深色',
  };
}

extension TodayWidgetTimeModeLabel on TodayWidgetTimeMode {
  String get label => switch (this) {
    TodayWidgetTimeMode.none => '不显示',
    TodayWidgetTimeMode.start => '开始时间',
    TodayWidgetTimeMode.range => '开始–结束',
  };
}

extension TodayWidgetSizeClassLabel on TodayWidgetSizeClass {
  String get label => switch (this) {
    TodayWidgetSizeClass.bar => '2×1 摘要条',
    TodayWidgetSizeClass.small => '2×2 小方形',
    TodayWidgetSizeClass.medium => '4×2 横向宽卡',
    TodayWidgetSizeClass.large => '4×4 大方形',
  };
}

extension TodayWidgetSizeSourceLabel on TodayWidgetSizeSource {
  String get label => switch (this) {
    TodayWidgetSizeSource.widget => '真实组件尺寸',
    TodayWidgetSizeSource.reference => '参考尺寸',
  };
}

/// 使用统计小组件预览面板。
class UsageWidgetPreviewPane extends StatelessWidget {
  const UsageWidgetPreviewPane({
    super.key,
    required this.preview,
    required this.sizeClass,
    required this.loading,
    required this.error,
    required this.onSizeClassChanged,
    required this.onRetry,
  });

  final UsageWidgetPreview? preview;
  final TodayWidgetSizeClass sizeClass;
  final bool loading;
  final String? error;
  final ValueChanged<TodayWidgetSizeClass> onSizeClassChanged;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final current = preview;
    return WidgetPreviewPaneShell(
      keyPrefix: 'usage-widget',
      sizeClass: sizeClass,
      loading: loading,
      loadingLabel: '正在生成使用统计预览',
      error: error,
      onSizeClassChanged: onSizeClassChanged,
      onRetry: onRetry,
      canvas: current == null ? null : UsageWidgetPreviewCanvas(preview: current),
      sizeLabel: current == null
          ? null
          : '${current.sizeSource.label} ${current.widthDp} × ${current.heightDp} dp',
    );
  }
}

/// 直接显示原生渲染的 PNG。
class UsageWidgetPreviewCanvas extends StatelessWidget {
  const UsageWidgetPreviewCanvas({super.key, required this.preview});

  final UsageWidgetPreview preview;

  @override
  Widget build(BuildContext context) => WidgetRenderedImage(
    surfaceKey: const Key('usage-widget-preview-surface'),
    widthDp: preview.widthDp,
    heightDp: preview.heightDp,
    renderedPng: preview.renderedPng,
    semanticsLabel: [
      '使用统计小组件预览',
      '示例数据',
      preview.sizeClass.label,
      '${preview.sizeSource.label} ${preview.widthDp} × ${preview.heightDp} dp',
      preview.theme.label,
    ].join('，'),
  );
}
