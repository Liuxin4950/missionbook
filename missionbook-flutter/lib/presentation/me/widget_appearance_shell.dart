import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../application/platform/today_widget_appearance.dart'
    show TodayWidgetSizeClass;
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_settings_widgets.dart';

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
          optionKey: (value) =>
              ValueKey('$keyPrefix-preview-size-${value.name}'),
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
