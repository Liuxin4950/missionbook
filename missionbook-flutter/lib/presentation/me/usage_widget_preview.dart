import 'package:flutter/material.dart';

import '../../application/platform/today_widget_appearance.dart'
    show TodayWidgetSizeClass;
import '../../application/platform/usage_widget_appearance.dart';
import 'today_widget_preview.dart'
    show
        TodayWidgetSizeClassLabel,
        TodayWidgetSizeSourceLabel,
        TodayWidgetThemeLabel;
import 'widget_appearance_shell.dart';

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
