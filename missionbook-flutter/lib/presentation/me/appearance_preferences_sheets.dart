import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/settings/appearance_settings.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../motion/app_motion_widgets.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_expansion.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_sheets.dart';

/// 动效强度、曲线和页面风格共用的预览、选择与错误反馈布局。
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
      padding: const EdgeInsets.only(bottom: AppMetrics.dialogBottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppDialogHeader(
            title: Text(title, style: Theme.of(context).textTheme.titleMedium),
            trailing: TextButton.icon(
              key: replayKey,
              onPressed: onReplay,
              icon: const Icon(Icons.replay, size: AppMetrics.iconSm),
              label: const Text('重播'),
            ),
            bottomGap: AppMetrics.spaceSm,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.dialogHorizontalPadding,
            ),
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
          const SizedBox(height: AppMetrics.spaceSm),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.dialogHorizontalPadding,
            ),
            child: AdaptiveColumns(
              minColumnWidth: 156,
              maxColumns: maxOptionColumns,
              spacing: AppMetrics.spaceXs,
              children: options,
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.dialogHorizontalPadding,
                AppMetrics.spaceMd,
                AppMetrics.dialogHorizontalPadding,
                0,
              ),
              child: Text(
                error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 共用弹层，搜索可以直接打开对应选项，也可在预览中切换。
enum MotionTab { intensity, curve, transition }

class MotionOptionsSheet extends StatefulWidget {
  const MotionOptionsSheet({
    super.key,
    required this.settings,
    this.initialTab = MotionTab.intensity,
  });

  final MotionSettings settings;
  final MotionTab initialTab;

  @override
  State<MotionOptionsSheet> createState() => _MotionOptionsSheetState();
}

class _MotionOptionsSheetState extends State<MotionOptionsSheet> {
  late MotionTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
            AppMetrics.spaceLg,
            AppMetrics.spaceXs,
          ),
          child: AppSegmentedControl<MotionTab>(
            options: const {
              MotionTab.intensity: '强度',
              MotionTab.curve: '曲线',
              MotionTab.transition: '切换',
            },
            optionKey: (tab) => ValueKey('motion-tab-${tab.name}'),
            selected: _tab,
            onSelected: (tab) => setState(() => _tab = tab),
          ),
        ),
        Flexible(
          child: switch (_tab) {
            MotionTab.intensity => MotionPreferencesSheet(
              settings: widget.settings,
            ),
            MotionTab.curve => MotionCurveSheet(settings: widget.settings),
            MotionTab.transition => MotionStyleSheet(settings: widget.settings),
          },
        ),
      ],
    ),
  );
}

class _AppearanceChoices extends StatelessWidget {
  const _AppearanceChoices({
    required this.title,
    required this.options,
    this.error,
    this.value,
  });

  final String title;
  final String? value;
  final String? error;
  final List<Widget> options;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppDialogHeader(
            title: Text(title),
            trailing: value == null
                ? null
                : Text(value!, style: Theme.of(context).textTheme.bodyMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.dialogHorizontalPadding,
              0,
              AppMetrics.dialogHorizontalPadding,
              AppMetrics.dialogBottomPadding,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < options.length; i++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: i == options.length - 1 ? 0 : AppMetrics.spaceXs,
                    ),
                    child: options[i],
                  ),
                if (error case final message?) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(
                    message,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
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
    builder: (context, _) => _AppearanceChoices(
      title: '外观',
      value: Theme.of(context).brightness == Brightness.dark ? '当前深色' : '当前浅色',
      error: settings.error,
      options: [
        for (final preference in ThemePreference.values)
          AppSelectionTile(
            key: ValueKey('theme-option-${preference.name}'),
            label: label(preference),
            icon: switch (preference) {
              ThemePreference.system => Icons.brightness_auto_outlined,
              ThemePreference.light => Icons.light_mode_outlined,
              ThemePreference.dark => Icons.dark_mode_outlined,
            },
            selected: settings.preference == preference,
            enabled: !settings.saving,
            onTap: () => settings.select(preference),
          ),
      ],
    ),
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
    builder: (context, _) => _AppearanceChoices(
      title: '界面比例',
      error: settings.error,
      options: [
        for (final preference in UiScalePreference.values)
          AppSelectionTile(
            key: ValueKey('ui-scale-option-${preference.name}'),
            label: label(preference),
            description: description(preference),
            icon: switch (preference) {
              UiScalePreference.small => Icons.compress_outlined,
              UiScalePreference.medium => Icons.aspect_ratio_outlined,
              UiScalePreference.high => Icons.zoom_in_outlined,
            },
            selected: settings.preference == preference,
            enabled: !settings.saving,
            onTap: () => settings.select(preference),
          ),
      ],
    ),
  );
}

/// 强度选择与可操作的共享组件预览，预览使用当前实际生效的偏好与曲线。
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
      final curve = AppMotion.curveOf(context);
      final spatialCurve = AppMotion.spatialCurveOf(context);
      final curveLabel = MotionCurveSheet.label(widget.settings.curveStyle);
      return MotionSettingsPanel(
        title: '动效',
        onReplay: () => setState(() => _selected = 1 - _selected),
        replayKey: const Key('motion-preview-replay'),
        preview: AppExpansionTile(
          title: const Text('组件预览'),
          subtitle: Text('当前曲线：$curveLabel'),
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
              curve: curve,
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              decoration: BoxDecoration(
                color: _selected == 0
                    ? colors.surfaceContainer
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Row(
                children: [
                  AnimatedScale(
                    scale: _selected == 0 ? .96 : 1.04,
                    duration: duration,
                    curve: spatialCurve,
                    child: AppAnimatedSwitcher(
                      child: Icon(
                        _selected == 0
                            ? Icons.radio_button_unchecked
                            : Icons.check_circle_outline,
                        color: colors.primary,
                        size: AppMetrics.iconLg,
                        key: ValueKey(_selected),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceMd),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: .25, end: _selected == 0 ? .25 : 1),
                      duration: duration,
                      curve: curve,
                      builder: (_, value, _) => LinearProgressIndicator(
                        key: const Key('motion-preview-progress'),
                        value: value,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusPill,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Switch(
                    value: _selected == 1,
                    onChanged: (value) =>
                        setState(() => _selected = value ? 1 : 0),
                  ),
                ],
              ),
            ),
          ],
        ),
        options: [
          for (final preference in MotionPreference.values)
            AppSelectionTile(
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

/// 动画曲线与节奏选择：实时绘制函数曲线图，并同步演示位移与缩放手感。
class MotionCurveSheet extends StatefulWidget {
  const MotionCurveSheet({super.key, required this.settings});
  final MotionSettings settings;

  static String label(MotionCurveStyle style) => switch (style) {
    MotionCurveStyle.standard => '柔和顺滑',
    MotionCurveStyle.snappy => '轻快利落',
    MotionCurveStyle.expressive => '弹性灵动',
    MotionCurveStyle.gentle => '舒缓沉稳',
  };

  static String description(MotionCurveStyle style) => switch (style) {
    MotionCurveStyle.standard => '平衡自然的默认节奏',
    MotionCurveStyle.snappy => '更短时长，干脆即时',
    MotionCurveStyle.expressive => '空间微弹，触感饱满',
    MotionCurveStyle.gentle => '稍缓过渡，柔和沉浸',
  };

  static IconData icon(MotionCurveStyle style) => switch (style) {
    MotionCurveStyle.standard => Icons.show_chart_rounded,
    MotionCurveStyle.snappy => Icons.bolt_rounded,
    MotionCurveStyle.expressive => Icons.waves_rounded,
    MotionCurveStyle.gentle => Icons.air_rounded,
  };

  @override
  State<MotionCurveSheet> createState() => _MotionCurveSheetState();
}

class _MotionCurveSheetState extends State<MotionCurveSheet>
    with SingleTickerProviderStateMixin {
  late final _demo = AnimationController(vsync: this, value: 1);

  @override
  void dispose() {
    _demo.dispose();
    super.dispose();
  }

  void _replay([MotionCurveStyle? style]) {
    final spec = (style ?? widget.settings.curveStyle).spec;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _demo.stop();
      _demo.value = 1;
      return;
    }
    _demo.duration = spec.scaleDuration(AppMotion.entrance);
    unawaited(_demo.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final style = widget.settings.curveStyle;
      final spec = style.spec;
      final palette = context.appColors;
      final text = Theme.of(context).textTheme;
      final demoDurationMs = spec
          .scaleDuration(AppMotion.standard)
          .inMilliseconds;
      return MotionSettingsPanel(
        title: '动画曲线',
        replayKey: const Key('motion-curve-replay'),
        onReplay: _replay,
        maxOptionColumns: 2,
        preview: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          child: AnimatedBuilder(
            animation: _demo,
            builder: (context, _) {
              final raw = _demo.value.clamp(0.0, 1.0);
              final spatial = spec.spatialCurve.transform(raw);
              final eased = spec.curve.transform(raw).clamp(0.0, 1.0);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 112,
                        height: 84,
                        child: CustomPaint(
                          painter: _MotionCurvePainter(
                            curve: spec.spatialCurve,
                            progress: raw,
                            primary: palette.primary,
                            track: palette.hairline,
                            accent: palette.accent,
                            dotBorder: palette.card,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppMetrics.spaceMd),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              MotionCurveSheet.label(style),
                              style: text.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            Text(
                              '${MotionCurveSheet.description(style)} · 基准 ${demoDurationMs}ms',
                              style: text.bodySmall,
                            ),
                            const SizedBox(height: AppMetrics.spaceMd),
                            LayoutBuilder(
                              builder: (context, box) {
                                final thumb = 24.0;
                                final travel = (box.maxWidth - thumb).clamp(
                                  0.0,
                                  double.infinity,
                                );
                                return SizedBox(
                                  height: 32,
                                  child: Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      Container(
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: palette.hairline,
                                          borderRadius: BorderRadius.circular(
                                            AppMetrics.radiusPill,
                                          ),
                                        ),
                                      ),
                                      Transform.translate(
                                        offset: Offset(travel * spatial, 0),
                                        child: Transform.scale(
                                          scale: .84 + .22 * spatial,
                                          child: Container(
                                            width: thumb,
                                            height: thumb,
                                            decoration: BoxDecoration(
                                              color: Color.lerp(
                                                palette.primarySoft,
                                                palette.primary,
                                                eased,
                                              ),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: palette.primary,
                                                width: AppMetrics.strokeFocus,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        options: [
          for (final item in MotionCurveStyle.values)
            AppSelectionTile(
              key: ValueKey('motion-curve-${item.name}'),
              label: MotionCurveSheet.label(item),
              description: MotionCurveSheet.description(item),
              icon: MotionCurveSheet.icon(item),
              selected: style == item,
              enabled: !widget.settings.saving,
              onTap: () async {
                await widget.settings.selectCurveStyle(item);
                if (mounted && widget.settings.error == null) _replay(item);
              },
            ),
        ],
        error: widget.settings.error,
      );
    },
  );
}

class _MotionCurvePainter extends CustomPainter {
  const _MotionCurvePainter({
    required this.curve,
    required this.progress,
    required this.primary,
    required this.track,
    required this.accent,
    required this.dotBorder,
  });

  final Curve curve;
  final double progress;
  final Color primary;
  final Color track;
  final Color accent;
  final Color dotBorder;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 10.0;
    final left = pad;
    final right = size.width - pad;
    final top = pad + 4;
    final bottom = size.height - pad;
    final width = right - left;
    final height = bottom - top;

    final gridPaint = Paint()
      ..color = track
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    // 坐标框与 y = x 线性参考线（虚线感短段）。
    canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), gridPaint);
    for (var i = 0; i < 6; i++) {
      final t0 = i / 6;
      final t1 = (i + 0.5) / 6;
      canvas.drawLine(
        Offset(left + width * t0, bottom - height * t0),
        Offset(left + width * t1, bottom - height * t1),
        gridPaint,
      );
    }

    final path = Path();
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final y = curve.transform(t);
      final point = Offset(left + width * t, bottom - height * y);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = primary
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final dotY = curve.transform(progress);
    final dot = Offset(left + width * progress, bottom - height * dotY);
    canvas.drawCircle(dot, 5.5, Paint()..color = dotBorder);
    canvas.drawCircle(dot, 4, Paint()..color = primary);
    canvas.drawCircle(
      Offset(left + width * progress, bottom),
      2.5,
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(covariant _MotionCurvePainter oldDelegate) =>
      oldDelegate.curve != curve ||
      oldDelegate.progress != progress ||
      oldDelegate.primary != primary ||
      oldDelegate.track != track ||
      oldDelegate.accent != accent ||
      oldDelegate.dotBorder != dotBorder;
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
    PageMotionStyle.sharedAxisX => '横向共轴',
    PageMotionStyle.sharedAxisY => '纵向共轴',
    PageMotionStyle.depth => '景深叠层',
    PageMotionStyle.sheetRise => '幕布上浮',
    PageMotionStyle.bloom => '聚焦绽放',
  };

  static String description(PageMotionStyle style) => switch (style) {
    PageMotionStyle.platform => '沿用系统默认转场',
    PageMotionStyle.fade => '安静平滑地交替显现',
    PageMotionStyle.slide => '短距侧滑叠加渐显',
    PageMotionStyle.zoom => '轻量缩放拉近重心',
    PageMotionStyle.lift => '自下而上轻盈抬升',
    PageMotionStyle.push => '整页横向衔接推移',
    PageMotionStyle.fadeThrough => '先淡出再居中浮现',
    PageMotionStyle.sharedAxisX => '同层页面横向切换',
    PageMotionStyle.sharedAxisY => '上下层级纵向推进',
    PageMotionStyle.depth => '旧页后退、新页叠入',
    PageMotionStyle.sheetRise => '如同抽屉卡片升起',
    PageMotionStyle.bloom => '从中央柔和绽放展开',
  };

  static IconData icon(PageMotionStyle style) => switch (style) {
    PageMotionStyle.platform => Icons.devices_outlined,
    PageMotionStyle.fade => Icons.gradient_outlined,
    PageMotionStyle.slide => Icons.swipe_outlined,
    PageMotionStyle.zoom => Icons.zoom_out_map_rounded,
    PageMotionStyle.lift => Icons.vertical_align_top_rounded,
    PageMotionStyle.push => Icons.view_carousel_outlined,
    PageMotionStyle.fadeThrough => Icons.layers_outlined,
    PageMotionStyle.sharedAxisX => Icons.compare_arrows_rounded,
    PageMotionStyle.sharedAxisY => Icons.swap_vert_rounded,
    PageMotionStyle.depth => Icons.filter_none_rounded,
    PageMotionStyle.sheetRise => Icons.vertical_align_bottom_rounded,
    PageMotionStyle.bloom => Icons.flare_rounded,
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
                    const Icon(
                      Icons.radio_button_unchecked,
                      size: AppMetrics.iconSm,
                    ),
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
            icon: Icon(
              opened ? Icons.arrow_back : Icons.play_arrow_outlined,
              size: AppMetrics.iconSm,
            ),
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
          AppSelectionTile(
            key: ValueKey('page-style-${style.name}'),
            label: MotionStyleSheet.label(style),
            description: MotionStyleSheet.description(style),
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
