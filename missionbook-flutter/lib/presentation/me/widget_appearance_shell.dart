import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../application/platform/today_widget_appearance.dart'
    show TodayWidgetSizeClass;
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';

/// 桌面小组件外观编辑器的统一外壳。
///
/// - 宽屏（`>= 620dp` 且高度 `>= 460dp`）：左预览固定、右表单独立滚动，总宽按设置页上限放行。
/// - 窄屏 / 横屏短屏：单页统一滚动（预览可折叠且随页面滚走），彻底释放表单操作空间。
class WidgetAppearanceEditorScaffold extends StatelessWidget {
  const WidgetAppearanceEditorScaffold({
    super.key,
    required this.keyPrefix,
    required this.title,
    required this.canGoBack,
    required this.canEdit,
    required this.dirty,
    required this.saving,
    required this.loading,
    required this.loadError,
    required this.loadNotice,
    required this.previewCollapsed,
    required this.onTogglePreview,
    required this.onBack,
    required this.onReset,
    required this.onSave,
    required this.onRetryLoad,
    required this.previewBuilder,
    required this.formBuilder,
    required this.saveFooter,
  });

  final String keyPrefix;
  final String title;
  final bool canGoBack;
  final bool canEdit;
  final bool dirty;
  final bool saving;
  final bool loading;
  final String? loadError;
  final String? loadNotice;
  final bool previewCollapsed;
  final VoidCallback onTogglePreview;
  final VoidCallback onBack;
  final VoidCallback onReset;
  final VoidCallback onSave;
  final VoidCallback onRetryLoad;
  final WidgetBuilder previewBuilder;
  final WidgetBuilder formBuilder;
  final Widget saveFooter;


  static const _twoColumnMinWidth = 620.0;
  static const _twoColumnMinHeight = 460.0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppTopBar(
        title: title,
        maxContentWidth: AppLayout.settingsMaxWidth,
        useDashboardWidthWhenFullScreen: false,
        onBack: onBack,
        canGoBack: canGoBack,
        backButtonKey: Key('$keyPrefix-close'),
        actions: [
          IconButton(
            key: Key('$keyPrefix-reset-top'),
            tooltip: '恢复默认外观',
            onPressed: canEdit ? onReset : null,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
          IconButton(
            key: Key('$keyPrefix-save-top'),
            tooltip: '保存外观',
            onPressed: canEdit && dirty ? onSave : null,
            icon: const Icon(Icons.check_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: pageContentMaxWidth(
                context,
                AppLayout.settingsMaxWidth,
                useDashboardWidthWhenFullScreen: false,
              ),
            ),
            child: _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final padding = AppLayout.pagePadding(context);
    if (loadError case final error?) {
      return Padding(
        padding: padding,
        child: SingleChildScrollView(
          child: AppSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    key: Key('$keyPrefix-load-error'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: Key('$keyPrefix-retry'),
                    onPressed: onRetryLoad,
                    child: const Text('重试'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (loading) {
      return Center(
        child: Padding(
          padding: padding,
          child: LinearProgressIndicator(
            key: Key('$keyPrefix-loading'),
            semanticsLabel: '正在读取小组件外观',
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = (MediaQuery.textScalerOf(context).scale(100) / 100)
            .clamp(1.0, 1.3);
        final twoColumn =
            constraints.maxWidth >= _twoColumnMinWidth + (textScale - 1) * 50 &&
            constraints.maxHeight >= _twoColumnMinHeight;
        final formWithFooter = IgnorePointer(
          ignoring: saving,
          child: AnimatedOpacity(
            duration: AppMotion.resolve(context, AppMotion.quick),
            curve: AppMotion.curve,
            opacity: saving ? .6 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                formBuilder(context),
                AppSectionCard(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  child: saveFooter,
                ),
                const SizedBox(height: AppMetrics.spaceXl),
              ],
            ),
          ),
        );
        if (!twoColumn) {
          return SingleChildScrollView(
            padding: padding.copyWith(
              top: AppMetrics.spaceSm,
              bottom: AppMetrics.spaceXl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (loadNotice case final notice?) ...[
                  WidgetLoadNotice(keyPrefix: keyPrefix, text: notice),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                Row(
                  children: [
                    const Expanded(child: AppSectionHeader('预览', subtle: true)),
                    IconButton(
                      key: Key('$keyPrefix-preview-toggle'),
                      tooltip: previewCollapsed ? '展开预览' : '收起预览',
                      visualDensity: VisualDensity.compact,
                      onPressed: onTogglePreview,
                      icon: Icon(
                        previewCollapsed
                            ? Icons.expand_more_rounded
                            : Icons.expand_less_rounded,
                      ),
                    ),
                  ],
                ),
                if (!previewCollapsed) ...[
                  AppSectionCard(
                    padding: const EdgeInsets.all(AppMetrics.spaceMd),
                    child: previewBuilder(context),
                  ),
                  const SizedBox(height: AppMetrics.spaceLg),
                ],
                formWithFooter,
              ],
            ),
          );
        }
        return Padding(
          padding: padding.copyWith(top: AppMetrics.spaceMd, bottom: 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (loadNotice case final notice?) ...[
                WidgetLoadNotice(keyPrefix: keyPrefix, text: notice),
                const SizedBox(height: AppMetrics.spaceSm),
              ],
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceLg,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const AppSectionHeader('预览', subtle: true),
                            const SizedBox(height: AppMetrics.spaceSm),
                            AppSectionCard(
                              padding: const EdgeInsets.all(AppMetrics.spaceMd),
                              child: previewBuilder(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppMetrics.spaceLg),
                    Expanded(
                      flex: 6,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceXl,
                        ),
                        child: formWithFooter,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class WidgetLoadNotice extends StatelessWidget {
  const WidgetLoadNotice({
    super.key,
    required this.keyPrefix,
    required this.text,
  });

  final String keyPrefix;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      key: Key('$keyPrefix-load-notice'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      decoration: BoxDecoration(
        color: context.appColors.primarySoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.appColors.primary),
      ),
    ),
  );
}

class WidgetFormSection extends StatelessWidget {
  const WidgetFormSection({
    super.key,
    required this.title,
    required this.child,
    this.flush = false,
  });

  final String title;
  final Widget child;
  final bool flush;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(title, subtle: true),
        const SizedBox(height: AppMetrics.spaceXs),
        AppSectionCard(
          padding: flush
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceMd,
                  vertical: AppMetrics.spaceMd,
                ),
          child: child,
        ),
      ],
    ),
  );
}

class WidgetFlushField extends StatelessWidget {
  const WidgetFlushField({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceMd,
      vertical: AppMetrics.spaceSm,
    ),
    child: child,
  );
}

const widgetRowDivider = Divider(
  height: 1,
  indent: AppMetrics.spaceMd,
  endIndent: AppMetrics.spaceMd,
);

class WidgetFieldLabel extends StatelessWidget {
  const WidgetFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: AppMetrics.spaceXs,
      bottom: AppMetrics.spaceXs,
    ),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: context.appColors.textSecondary),
    ),
  );
}

class WidgetSettingsSwitch extends StatelessWidget {
  const WidgetSettingsSwitch({
    super.key,
    required this.switchKey,
    required this.icon,
    required this.title,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.subtitle,
  });

  final Key switchKey;
  final IconData icon;
  final String title;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => AppSettingsRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    enabled: enabled,
    onTap: enabled ? () => onChanged(!value) : null,
    trailing: Switch(
      key: switchKey,
      value: value,
      onChanged: enabled ? onChanged : null,
    ),
  );
}

class WidgetNumberRow extends StatelessWidget {
  const WidgetNumberRow({
    super.key,
    required this.keyPrefix,
    required this.label,
    required this.fieldKey,
    required this.value,
    required this.min,
    required this.max,
    required this.unit,
    required this.enabled,
    required this.onChanged,
    required this.onDelta,
  });

  final String keyPrefix;
  final String label;
  final String fieldKey;
  final int value;
  final int min;
  final int max;
  final String unit;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canDecrease = enabled && value > min;
    final canIncrease = enabled && value < max;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
              IconButton(
                key: Key('$keyPrefix-$fieldKey-minus'),
                tooltip: '减小$label',
                onPressed: canDecrease ? () => onDelta(-1) : null,
                icon: const Icon(Icons.remove_rounded),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  '$value$unit',
                  key: Key('$keyPrefix-$fieldKey-value'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                key: Key('$keyPrefix-$fieldKey-plus'),
                tooltip: '增大$label',
                onPressed: canIncrease ? () => onDelta(1) : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          Slider(
            key: Key('$keyPrefix-$fieldKey-slider'),
            value: value.clamp(min, max).toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max > min ? max - min : null,
            label: '$value$unit',
            onChanged: enabled
                ? (next) => onChanged(next.round().clamp(min, max))
                : null,
          ),
        ],
      ),
    );
  }
}

class WidgetSaveFooter extends StatelessWidget {
  const WidgetSaveFooter({
    super.key,
    required this.keyPrefix,
    required this.statusText,
    required this.canEdit,
    required this.dirty,
    required this.saving,
    required this.saveError,
    required this.widgetsWarning,
    required this.redrawing,
    required this.onReset,
    required this.onSave,
    required this.onRedraw,
  });

  final String keyPrefix;
  final String statusText;
  final bool canEdit;
  final bool dirty;
  final bool saving;
  final String? saveError;
  final bool widgetsWarning;
  final bool redrawing;
  final VoidCallback onReset;
  final VoidCallback onSave;
  final VoidCallback onRedraw;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (saveError case final error?) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              key: Key('$keyPrefix-save-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: context.appColors.error,
              ),
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
        ],
        if (widgetsWarning) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '已保存，桌面暂未更新',
                  key: Key('$keyPrefix-widgets-warning'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ),
              TextButton(
                key: Key('$keyPrefix-redraw'),
                onPressed: redrawing || saving ? null : onRedraw,
                child: Text(redrawing ? '正在重绘…' : '重新绘制'),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
        ],
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: Key('$keyPrefix-reset'),
                onPressed: canEdit ? onReset : null,
                child: const Text('恢复默认'),
              ),
            ),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: FilledButton(
                key: Key('$keyPrefix-save'),
                onPressed: canEdit && dirty ? onSave : null,
                child: Text(saving ? '保存中…' : '保存'),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        Semantics(
          liveRegion: true,
          child: Text(
            statusText,
            key: Key('$keyPrefix-status'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: saveError != null
                  ? context.appColors.error
                  : context.appColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 统一的原生小组件预览卡片：尺寸切换 + 原生渲染 PNG + 状态徽标。
class WidgetPreviewPaneShell extends StatelessWidget {
  const WidgetPreviewPaneShell({
    super.key,
    required this.keyPrefix,
    required this.sizeClass,
    required this.loading,
    required this.loadingLabel,
    required this.error,
    required this.onSizeClassChanged,
    required this.onRetry,
    required this.canvas,
    required this.sizeLabel,
    this.overflowLabel,
  });

  final String keyPrefix;
  final TodayWidgetSizeClass sizeClass;
  final bool loading;
  final String loadingLabel;
  final String? error;
  final ValueChanged<TodayWidgetSizeClass> onSizeClassChanged;
  final VoidCallback onRetry;
  final Widget? canvas;
  final String? sizeLabel;
  final String? overflowLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSegmentedControl<TodayWidgetSizeClass>(
          options: const {
            TodayWidgetSizeClass.bar: '2×1',
            TodayWidgetSizeClass.small: '2×2',
            TodayWidgetSizeClass.medium: '4×2',
          },
          selected: sizeClass,
          onSelected: onSizeClassChanged,
          optionKey: (value) => ValueKey('$keyPrefix-preview-size-${value.name}'),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Container(
          key: Key('$keyPrefix-preview-frame'),
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          decoration: BoxDecoration(
            color: context.appColors.surfaceMuted,
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          ),
          child: _body(context),
        ),
        if (sizeLabel != null && error == null) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              Text(
                '示例数据',
                key: Key('$keyPrefix-preview-sample-label'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.appColors.primary,
                ),
              ),
              Text(
                sizeLabel!,
                key: Key('$keyPrefix-preview-size-label'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
              if (overflowLabel != null)
                Text(
                  overflowLabel!,
                  key: Key('$keyPrefix-preview-overflow'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _body(BuildContext context) {
    if (loading) {
      return SizedBox(
        height: 112,
        child: Center(
          child: LinearProgressIndicator(semanticsLabel: loadingLabel),
        ),
      );
    }
    if (error case final message?) {
      return SizedBox(
        height: 112,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              message,
              key: Key('$keyPrefix-preview-error'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            TextButton(
              key: Key('$keyPrefix-preview-retry'),
              onPressed: onRetry,
              child: const Text('重试预览'),
            ),
          ],
        ),
      );
    }
    return canvas ?? const SizedBox(height: 112);
  }
}

/// 按原生小组件宽高比等比缩放展示 RemoteViews 渲染图。
class WidgetRenderedImage extends StatelessWidget {
  const WidgetRenderedImage({
    super.key,
    required this.surfaceKey,
    required this.widthDp,
    required this.heightDp,
    required this.renderedPng,
    required this.semanticsLabel,
    this.maxHeight = 240.0,
  });

  final Key surfaceKey;
  final int widthDp;
  final int heightDp;
  final Uint8List renderedPng;
  final String semanticsLabel;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final ratio = widthDp / heightDp;
    return LayoutBuilder(
      builder: (context, constraints) {
        var width = constraints.maxWidth;
        var height = width / ratio;
        if (height > maxHeight) {
          height = maxHeight;
          width = height * ratio;
        }
        return Center(
          child: Semantics(
            container: true,
            image: true,
            label: semanticsLabel,
            child: ExcludeSemantics(
              child: SizedBox(
                key: surfaceKey,
                width: width,
                height: height,
                child: Image.memory(
                  renderedPng,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
