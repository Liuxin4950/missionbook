import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/settings/appearance_settings.dart';
import '../../core/theme/app_metrics.dart';
import '../../core/theme/app_motion.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_expansion.dart';
import '../widgets/app_segmented_control.dart';

/// 动效强度和页面风格共用的预览、选择与错误反馈布局。
class MotionSettingsPanel extends StatelessWidget {
  const MotionSettingsPanel({
    super.key,
    required this.title,
    required this.onReplay,
    required this.replayKey,
    required this.preview,
    required this.options,
    this.maxOptionColumns = 1,
    this.error,
  });

  final String title;
  final VoidCallback onReplay;
  final Key replayKey;
  final Widget preview;
  final List<Widget> options;
  final int maxOptionColumns;
  final String? error;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceLg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  key: replayKey,
                  onPressed: onReplay,
                  icon: const Icon(Icons.replay),
                  label: const Text('重播'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceLg),
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              clipBehavior: Clip.antiAlias,
              child: preview,
            ),
          ),
          if (MediaQuery.disableAnimationsOf(context))
            const Padding(
              padding: EdgeInsets.all(AppMetrics.spaceSm),
              child: Text('减少动效已生效'),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceLg),
            child: AdaptiveColumns(
              minColumnWidth: 156,
              maxColumns: maxOptionColumns,
              spacing: AppMetrics.spaceXs,
              children: options,
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 动效设置选项共用圆角底色、图标和勾选过渡。
class MotionSettingsOption extends StatelessWidget {
  const MotionSettingsOption({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.description,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  /// 可选的第二行说明；界面比例据此交代各档差异。
  final String? description;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = AppMotion.resolve(context, AppMotion.quick);
    return Material(
      animationDuration: duration,
      color: selected ? colors.primaryContainer : colors.surface,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      child: ListTile(
        minTileHeight: AppMetrics.actionMinHeight,
        minLeadingWidth: AppMetrics.iconMd,
        horizontalTitleGap: AppMetrics.spaceSm,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        leading: Icon(icon, size: AppMetrics.iconMd),
        title: Text(label),
        subtitle: description == null
            ? null
            : Text(description!, style: Theme.of(context).textTheme.bodySmall),
        selected: selected,
        enabled: enabled,
        trailing: AnimatedScale(
          scale: selected ? 1 : .6,
          duration: duration,
          curve: AppMotion.curve,
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: duration,
            child: const ExcludeSemantics(
              child: Icon(Icons.check, size: AppMetrics.iconSm),
            ),
          ),
        ),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}

/// 设置页「外观」弹层：跟随系统、浅色、深色三选一，保存成功才生效。
class ThemePreferencesSheet extends StatelessWidget {
  const ThemePreferencesSheet({super.key, required this.settings});
  final ThemeSettings settings;

  static String label(ThemePreference preference) => switch (preference) {
    ThemePreference.system => '跟随系统',
    ThemePreference.light => '浅色',
    ThemePreference.dark => '深色',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final dark = Theme.of(context).brightness == Brightness.dark;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.spaceLg,
                  AppMetrics.spaceXs,
                  AppMetrics.spaceLg,
                  AppMetrics.spaceSm,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text('外观', style: text.titleMedium)),
                    Text('当前${dark ? '深色' : '浅色'}', style: text.bodyMedium),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceLg,
                ),
                child: Column(
                  children: [
                    for (final preference in ThemePreference.values)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceXs,
                        ),
                        child: MotionSettingsOption(
                          key: ValueKey('theme-option-${preference.name}'),
                          label: label(preference),
                          icon: switch (preference) {
                            ThemePreference.system =>
                              Icons.brightness_auto_outlined,
                            ThemePreference.light => Icons.light_mode_outlined,
                            ThemePreference.dark => Icons.dark_mode_outlined,
                          },
                          selected: settings.preference == preference,
                          enabled: !settings.saving,
                          onTap: () => settings.select(preference),
                        ),
                      ),
                  ],
                ),
              ),
              if (settings.error case final error?)
                Padding(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// 设置页「界面比例」弹层：小、中、高三选一，保存成功才生效。
class UiScalePreferencesSheet extends StatelessWidget {
  const UiScalePreferencesSheet({super.key, required this.settings});
  final UiScaleSettings settings;

  static String label(UiScalePreference preference) => switch (preference) {
    UiScalePreference.small => '小',
    UiScalePreference.medium => '中',
    UiScalePreference.high => '高',
  };

  static String description(UiScalePreference preference) =>
      switch (preference) {
        UiScalePreference.small => '更紧凑，单屏显示更多内容',
        UiScalePreference.medium => '默认比例',
        UiScalePreference.high => '更大的字号与间距',
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceLg,
                AppMetrics.spaceXs,
                AppMetrics.spaceLg,
                AppMetrics.spaceSm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '界面比例',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceLg,
              ),
              child: Column(
                children: [
                  for (final preference in UiScalePreference.values)
                    Padding(
                      padding: const EdgeInsets.only(
                        bottom: AppMetrics.spaceXs,
                      ),
                      child: MotionSettingsOption(
                        key: ValueKey('ui-scale-option-${preference.name}'),
                        label: label(preference),
                        description: description(preference),
                        icon: switch (preference) {
                          UiScalePreference.small => Icons.compress_outlined,
                          UiScalePreference.medium =>
                            Icons.aspect_ratio_outlined,
                          UiScalePreference.high => Icons.zoom_out_outlined,
                        },
                        selected: settings.preference == preference,
                        enabled: !settings.saving,
                        onTap: () => settings.select(preference),
                      ),
                    ),
                ],
              ),
            ),
            if (settings.error case final error?)
              Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// 强度选择与可操作的共享组件预览，预览使用当前实际生效的偏好。
class MotionPreferencesSheet extends StatefulWidget {
  const MotionPreferencesSheet({super.key, required this.settings});
  final MotionSettings settings;

  static String label(MotionPreference preference) => switch (preference) {
    MotionPreference.system => '跟随系统',
    MotionPreference.full => '开启动效',
    MotionPreference.reduced => '减少动效',
  };

  @override
  State<MotionPreferencesSheet> createState() => _MotionPreferencesSheetState();
}

class _MotionPreferencesSheetState extends State<MotionPreferencesSheet> {
  var _selected = 0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final duration = AppMotion.resolve(context, AppMotion.standard);
      return MotionSettingsPanel(
        title: '动效',
        onReplay: () => setState(() => _selected = 1 - _selected),
        replayKey: const Key('motion-preview-replay'),
        preview: AppExpansionTile(
          title: const Text('组件预览'),
          initiallyExpanded: true,
          childrenPadding: const EdgeInsets.all(AppMetrics.spaceMd),
          children: [
            AppSegmentedControl<int>(
              options: const {0: '待办', 1: '完成'},
              selected: _selected,
              onSelected: (value) => setState(() => _selected = value),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            AnimatedContainer(
              key: const Key('motion-component-preview'),
              duration: duration,
              curve: AppMotion.curve,
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              decoration: BoxDecoration(
                color: _selected == 0
                    ? colors.surfaceContainer
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: AppMotion.curve,
                    child: Icon(
                      _selected == 0
                          ? Icons.radio_button_unchecked
                          : Icons.check_circle_outline,
                      color: colors.primary,
                      key: ValueKey(_selected),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceMd),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: .25, end: _selected == 0 ? .25 : 1),
                      duration: duration,
                      curve: AppMotion.curve,
                      builder: (_, value, _) => LinearProgressIndicator(
                        key: const Key('motion-preview-progress'),
                        value: value,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusPill,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        options: [
          for (final preference in MotionPreference.values)
            MotionSettingsOption(
              key: ValueKey('motion-option-${preference.name}'),
              label: MotionPreferencesSheet.label(preference),
              icon: switch (preference) {
                MotionPreference.system => Icons.settings_suggest_outlined,
                MotionPreference.full => Icons.animation_outlined,
                MotionPreference.reduced => Icons.motion_photos_off_outlined,
              },
              selected: widget.settings.preference == preference,
              enabled: !widget.settings.saving,
              onTap: () async {
                await widget.settings.select(preference);
                if (mounted && widget.settings.error == null) {
                  setState(() => _selected = 1 - _selected);
                }
              },
            ),
        ],
        error: widget.settings.error,
      );
    },
  );
}

/// 页面风格即时保存，内嵌真实路由供用户预览进入与返回。
class MotionStyleSheet extends StatefulWidget {
  const MotionStyleSheet({super.key, required this.settings});
  final MotionSettings settings;

  static String label(PageMotionStyle style) => switch (style) {
    PageMotionStyle.platform => '跟随平台',
    PageMotionStyle.fade => '淡入',
    PageMotionStyle.slide => '轻滑动',
    PageMotionStyle.zoom => '柔和缩放',
    PageMotionStyle.lift => '上移进入',
    PageMotionStyle.push => '横向推入',
    PageMotionStyle.fadeThrough => '淡出穿入',
  };

  static IconData icon(PageMotionStyle style) => switch (style) {
    PageMotionStyle.platform => Icons.devices_outlined,
    PageMotionStyle.fade => Icons.gradient_outlined,
    PageMotionStyle.slide => Icons.swipe_outlined,
    PageMotionStyle.zoom => Icons.zoom_out_map_rounded,
    PageMotionStyle.lift => Icons.vertical_align_top_rounded,
    PageMotionStyle.push => Icons.view_carousel_outlined,
    PageMotionStyle.fadeThrough => Icons.layers_outlined,
  };

  @override
  State<MotionStyleSheet> createState() => _MotionStyleSheetState();
}

class _MotionStyleSheetState extends State<MotionStyleSheet> {
  final _preview = GlobalKey<NavigatorState>();
  MaterialPageRoute<void>? _previewRoute;
  bool _changing = false;

  Future<void> _play() async {
    final navigator = _preview.currentState;
    if (_changing || navigator == null) return;
    _changing = true;
    try {
      if (navigator.canPop()) {
        final route = _previewRoute;
        navigator.pop();
        await route?.completed;
      }
      if (!mounted || !navigator.mounted) return;
      final route = MaterialPageRoute<void>(
        builder: (_) => _previewPage(opened: true),
      );
      _previewRoute = route;
      unawaited(navigator.push(route));
    } finally {
      _changing = false;
    }
  }

  Widget _previewPage({bool opened = false}) => Material(
    key: ValueKey(opened ? 'motion-preview-detail' : 'motion-preview-list'),
    color: opened
        ? Theme.of(context).colorScheme.primaryContainer
        : Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!opened)
            for (var index = 0; index < 2; index++)
              Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceXs),
                child: Row(
                  children: [
                    Icon(Icons.radio_button_unchecked, size: AppMetrics.iconSm),
                    const SizedBox(width: AppMetrics.spaceSm),
                    Expanded(
                      child: LinearProgressIndicator(
                        value: index == 0 ? .65 : .35,
                      ),
                    ),
                  ],
                ),
              ),
          if (opened)
            Icon(
              Icons.task_alt,
              color: Theme.of(context).colorScheme.primary,
              size: AppMetrics.iconLg,
            ),
          TextButton.icon(
            icon: Icon(opened ? Icons.arrow_back : Icons.play_arrow_outlined),
            label: Text(opened ? '返回' : '预览'),
            onPressed: () {
              if (opened) {
                _preview.currentState!.pop();
              } else {
                unawaited(_play());
              }
            },
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) => MotionSettingsPanel(
      title: '页面切换',
      onReplay: _play,
      replayKey: const Key('page-motion-replay'),
      maxOptionColumns: 2,
      preview: SizedBox(
        height: 120 + MediaQuery.textScalerOf(context).scale(14),
        child: Navigator(
          key: _preview,
          requestFocus: false,
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => _previewPage()),
        ),
      ),
      options: [
        for (final style in PageMotionStyle.values)
          MotionSettingsOption(
            key: ValueKey('page-style-${style.name}'),
            label: MotionStyleSheet.label(style),
            icon: MotionStyleSheet.icon(style),
            selected: widget.settings.pageStyle == style,
            enabled: !widget.settings.saving,
            onTap: () async {
              await widget.settings.selectPageStyle(style);
              if (mounted && widget.settings.error == null) await _play();
            },
          ),
      ],
      error: widget.settings.error,
    ),
  );
}
