part of 'widget_appearance_editor.dart';

class TodayWidgetSettingsPage extends StatefulWidget {
  const TodayWidgetSettingsPage({super.key});

  @override
  State<TodayWidgetSettingsPage> createState() => _TodayAppearanceState();
}

class _TodayAppearanceState
    extends _AppearanceState<TodayWidgetSettingsPage, TodayWidgetAppearance> {
  @override
  WidgetAppearanceStore<TodayWidgetAppearance> _store(PlatformPorts ports) =>
      ports.todayWidgetAppearance;

  @override
  String get _keyPrefix => 'today-widget';

  @override
  String get _title => '今日任务小组件';

  @override
  Widget _form(BuildContext context, TodayWidgetAppearance draft) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WidgetFormSection(
          title: '样式与颜色',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WidgetFieldLabel('预设'),
              _presetGrid(context, draft),
              const SizedBox(height: AppMetrics.spaceMd),
              const WidgetFieldLabel('版式'),
              _styleSelector(draft),
              const SizedBox(height: AppMetrics.spaceMd),
              const WidgetFieldLabel('色彩'),
              AppSegmentedControl<TodayWidgetTheme>(
                options: const {
                  TodayWidgetTheme.system: '跟随系统',
                  TodayWidgetTheme.light: '浅色',
                  TodayWidgetTheme.dark: '深色',
                },
                selected: draft.theme,
                onSelected: (value) =>
                    _apply((current) => current.copyWith(theme: value)),
                optionKey: (value) =>
                    ValueKey('today-widget-theme-${value.name}'),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              const WidgetFieldLabel('外框圆角'),
              AppSegmentedControl<int>(
                options: {
                  for (final value in TodayWidgetAppearanceLimits.radiusOptions)
                    value: '$value dp',
                },
                selected: draft.radiusDp,
                onSelected: (value) =>
                    _apply((current) => current.copyWith(radiusDp: value)),
                optionKey: (value) => ValueKey('today-widget-radius-$value'),
              ),
            ],
          ),
        ),
        WidgetFormSection(
          title: '显示内容',
          flush: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WidgetSettingsSwitch(
                switchKey: const Key('today-widget-showDetails'),
                icon: Icons.subject_outlined,
                title: '显示详细信息',
                value: draft.showDetails,
                enabled: _canEdit,
                onChanged: (value) =>
                    _apply((current) => current.copyWith(showDetails: value)),
              ),
              widgetRowDivider,
              AnimatedOpacity(
                duration: AppMotion.resolve(context, AppMotion.quick),
                curve: AppMotion.curveOf(context),
                opacity: draft.showDetails ? 1 : .5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    WidgetFlushField(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const WidgetFieldLabel('时间显示'),
                          AppSegmentedControl<TodayWidgetTimeMode>(
                            options: const {
                              TodayWidgetTimeMode.none: '不显示',
                              TodayWidgetTimeMode.start: '开始时间',
                              TodayWidgetTimeMode.range: '开始–结束',
                            },
                            selected: draft.timeMode,
                            onSelected: (value) => _apply(
                              (current) => current.copyWith(timeMode: value),
                            ),
                            optionKey: (value) =>
                                ValueKey('today-widget-time-${value.name}'),
                          ),
                        ],
                      ),
                    ),
                    widgetRowDivider,
                    WidgetSettingsSwitch(
                      switchKey: const Key('today-widget-showStatus'),
                      icon: Icons.flag_outlined,
                      title: '显示阶段状态',
                      value: draft.showStatus,
                      enabled: _canEdit,
                      onChanged: (value) => _apply(
                        (current) => current.copyWith(showStatus: value),
                      ),
                    ),
                  ],
                ),
              ),
              widgetRowDivider,
              WidgetSettingsSwitch(
                switchKey: const Key('today-widget-showDate'),
                icon: Icons.calendar_today_outlined,
                title: '显示日期',
                value: draft.showDate,
                enabled: _canEdit,
                onChanged: (value) =>
                    _apply((current) => current.copyWith(showDate: value)),
              ),
              widgetRowDivider,
              WidgetSettingsSwitch(
                switchKey: const Key('today-widget-showMore'),
                icon: Icons.more_horiz_rounded,
                title: '显示「另有 N 项」',
                value: draft.showMore,
                enabled: _canEdit,
                onChanged: (value) =>
                    _apply((current) => current.copyWith(showMore: value)),
              ),
              widgetRowDivider,
              WidgetFlushField(
                child: _numberRow(
                  label: '任务行数上限',
                  fieldKey: 'rowLimit',
                  value: draft.rowLimit,
                  min: TodayWidgetAppearanceLimits.rowLimitMin,
                  max: TodayWidgetAppearanceLimits.rowLimitMax,
                  unit: ' 项',
                ),
              ),
            ],
          ),
        ),
        WidgetFormSection(
          title: '字号',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _numberRow(
                label: '卡片标题',
                fieldKey: 'headerSp',
                value: draft.headerSp,
                min: TodayWidgetAppearanceLimits.headerSpMin,
                max: TodayWidgetAppearanceLimits.headerSpMax,
                unit: 'sp',
              ),
              _numberRow(
                label: '任务名',
                fieldKey: 'taskSp',
                value: draft.taskSp,
                min: TodayWidgetAppearanceLimits.taskSpMin,
                max: TodayWidgetAppearanceLimits.taskSpMax,
                unit: 'sp',
              ),
              _numberRow(
                label: '日期、时间与状态',
                fieldKey: 'metaSp',
                value: draft.metaSp,
                min: TodayWidgetAppearanceLimits.metaSpMin,
                max: TodayWidgetAppearanceLimits.metaSpMax,
                unit: 'sp',
              ),
            ],
          ),
        ),
        WidgetFormSection(
          title: '间距',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _numberRow(
                label: '外侧左右',
                fieldKey: 'horizontalPaddingDp',
                value: draft.horizontalPaddingDp,
                min: TodayWidgetAppearanceLimits.horizontalPaddingDpMin,
                max: TodayWidgetAppearanceLimits.horizontalPaddingDpMax,
                unit: 'dp',
              ),
              _numberRow(
                label: '外侧上下',
                fieldKey: 'verticalPaddingDp',
                value: draft.verticalPaddingDp,
                min: TodayWidgetAppearanceLimits.verticalPaddingDpMin,
                max: TodayWidgetAppearanceLimits.verticalPaddingDpMax,
                unit: 'dp',
              ),
              _numberRow(
                label: '行内上下',
                fieldKey: 'rowPaddingDp',
                value: draft.rowPaddingDp,
                min: TodayWidgetAppearanceLimits.rowPaddingDpMin,
                max: TodayWidgetAppearanceLimits.rowPaddingDpMax,
                unit: 'dp',
              ),
              _numberRow(
                label: '行间隔',
                fieldKey: 'rowGapDp',
                value: draft.rowGapDp,
                min: TodayWidgetAppearanceLimits.rowGapDpMin,
                max: TodayWidgetAppearanceLimits.rowGapDpMax,
                unit: 'dp',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _styleSelector(TodayWidgetAppearance draft) => LayoutBuilder(
    builder: (context, constraints) {
      const options = [
        (TodayWidgetStyle.paper, '纸页清单'),
        (TodayWidgetStyle.indexCard, '课程卡片'),
        (TodayWidgetStyle.timeline, '时间轴'),
        (TodayWidgetStyle.minimal, '极简'),
      ];
      if (constraints.maxWidth >= 320) {
        return AppSegmentedControl<TodayWidgetStyle>(
          options: {for (final (style, label) in options) style: label},
          selected: draft.style,
          onSelected: (value) =>
              _apply((current) => current.copyWith(style: value)),
          optionKey: (value) => ValueKey('today-widget-style-${value.name}'),
        );
      }
      return Wrap(
        spacing: AppMetrics.spaceXs,
        runSpacing: AppMetrics.spaceXs,
        children: [
          for (final (style, label) in options)
            ChoiceChip(
              key: ValueKey('today-widget-style-${style.name}'),
              label: Text(label),
              selected: draft.style == style,
              onSelected: _canEdit
                  ? (_) => _apply((current) => current.copyWith(style: style))
                  : null,
            ),
        ],
      );
    },
  );

  Widget _presetGrid(BuildContext context, TodayWidgetAppearance draft) {
    final selected = draft.matchingPreset;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = AppMetrics.spaceSm;
        final columns = constraints.maxWidth >= 520 ? 3 : 2;
        final tileWidth =
            ((constraints.maxWidth - gap * (columns - 1)) / columns)
                .floorToDouble()
                .clamp(120.0, 260.0);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final preset in TodayWidgetPreset.values)
              SizedBox(
                width: tileWidth,
                child: _PresetTile(
                  preset: preset,
                  selected: selected == preset,
                  onTap: _canEdit
                      ? () => _apply((current) => preset.applyTo(current))
                      : null,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _numberRow({
    required String label,
    required String fieldKey,
    required int value,
    required int min,
    required int max,
    required String unit,
  }) => WidgetNumberRow(
    keyPrefix: 'today-widget',
    label: label,
    fieldKey: fieldKey,
    value: value,
    min: min,
    max: max,
    unit: unit,
    enabled: _canEdit,
    onChanged: (next) => _setNumber(fieldKey, next),
    onDelta: (delta) => _apply((current) {
      final existing = switch (fieldKey) {
        'headerSp' => current.headerSp,
        'taskSp' => current.taskSp,
        'metaSp' => current.metaSp,
        'horizontalPaddingDp' => current.horizontalPaddingDp,
        'verticalPaddingDp' => current.verticalPaddingDp,
        'rowPaddingDp' => current.rowPaddingDp,
        'rowGapDp' => current.rowGapDp,
        'rowLimit' => current.rowLimit,
        _ => value,
      };
      return _withNumber(current, fieldKey, (existing + delta).clamp(min, max));
    }),
  );

  void _setNumber(String key, int value) =>
      _apply((current) => _withNumber(current, key, value));

  TodayWidgetAppearance _withNumber(
    TodayWidgetAppearance current,
    String key,
    int value,
  ) => switch (key) {
    'headerSp' => current.copyWith(headerSp: value),
    'taskSp' => current.copyWith(taskSp: value),
    'metaSp' => current.copyWith(metaSp: value),
    'horizontalPaddingDp' => current.copyWith(horizontalPaddingDp: value),
    'verticalPaddingDp' => current.copyWith(verticalPaddingDp: value),
    'rowPaddingDp' => current.copyWith(rowPaddingDp: value),
    'rowGapDp' => current.copyWith(rowGapDp: value),
    'rowLimit' => current.copyWith(rowLimit: value),
    _ => current,
  };
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final TodayWidgetPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  static ({Color surface, Color row, Color accent}) _palette(
    TodayWidgetPreset preset,
  ) => switch (preset) {
    TodayWidgetPreset.balanced => (
      surface: const Color(0xFFF7F8F5),
      row: const Color(0xFFE7EDE5),
      accent: const Color(0xFF244D3D),
    ),
    TodayWidgetPreset.courseCards => (
      surface: const Color(0xFFFFFFFF),
      row: const Color(0xFFEDF2EC),
      accent: const Color(0xFF2E6650),
    ),
    TodayWidgetPreset.timeline => (
      surface: const Color(0xFFF5F7F3),
      row: const Color(0xFFE2EAE0),
      accent: const Color(0xFF3E7A5F),
    ),
    TodayWidgetPreset.compact => (
      surface: const Color(0xFFF6F6F4),
      row: const Color(0xFFE5E8E3),
      accent: const Color(0xFF4B6459),
    ),
    TodayWidgetPreset.darkForest => (
      surface: const Color(0xFF17221C),
      row: const Color(0xFF24342B),
      accent: const Color(0xFF78AC8B),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final palette = _palette(preset);
    return Semantics(
      button: true,
      selected: selected,
      label: '${preset.label}，${preset.description}',
      child: Material(
        key: ValueKey('today-widget-preset-${preset.name}'),
        color: selected ? colors.primarySoft : colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(
            color: selected ? colors.primary : colors.hairline,
            width: selected ? 1.5 : AppMetrics.strokeThin,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceSm),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                    border: Border.all(
                      color: colors.hairline,
                      width: AppMetrics.strokeThin,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXs,
                          ),
                        ),
                      ),
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: palette.row,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXs,
                          ),
                        ),
                      ),
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: palette.row,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXs,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        preset.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: selected ? colors.primary : colors.textPrimary,
                        ),
                      ),
                      Text(
                        preset.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class UsageWidgetSettingsPage extends StatefulWidget {
  const UsageWidgetSettingsPage({super.key});

  @override
  State<UsageWidgetSettingsPage> createState() => _UsageAppearanceState();
}

class _UsageAppearanceState
    extends _AppearanceState<UsageWidgetSettingsPage, UsageWidgetAppearance> {
  @override
  WidgetAppearanceStore<UsageWidgetAppearance> _store(PlatformPorts ports) =>
      ports.usageWidgetAppearance;

  @override
  String get _keyPrefix => 'usage-widget';

  @override
  String get _title => '使用统计小组件';

  @override
  Widget _form(BuildContext context, UsageWidgetAppearance draft) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WidgetFormSection(
          title: '外观',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WidgetFieldLabel('色彩'),
              AppSegmentedControl<TodayWidgetTheme>(
                options: const {
                  TodayWidgetTheme.system: '跟随系统',
                  TodayWidgetTheme.light: '浅色',
                  TodayWidgetTheme.dark: '深色',
                },
                selected: draft.theme,
                onSelected: (value) =>
                    _apply((current) => current.copyWith(theme: value)),
                optionKey: (value) =>
                    ValueKey('usage-widget-theme-${value.name}'),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              const WidgetFieldLabel('外框圆角'),
              AppSegmentedControl<int>(
                options: {
                  for (final value in UsageWidgetAppearanceLimits.radiusOptions)
                    value: '$value dp',
                },
                selected: draft.radiusDp,
                onSelected: (value) =>
                    _apply((current) => current.copyWith(radiusDp: value)),
                optionKey: (value) => ValueKey('usage-widget-radius-$value'),
              ),
            ],
          ),
        ),
        WidgetFormSection(
          title: '显示内容',
          flush: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WidgetFlushField(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const WidgetFieldLabel('Top 应用数量'),
                    AppSegmentedControl<int>(
                      options: {
                        for (
                          var value = UsageWidgetAppearanceLimits.topCountMin;
                          value <= UsageWidgetAppearanceLimits.topCountMax;
                          value++
                        )
                          value: '$value 个',
                      },
                      selected: draft.topCount,
                      onSelected: (value) => _apply(
                        (current) => current.copyWith(topCount: value),
                      ),
                      optionKey: (value) => ValueKey('usage-widget-top-$value'),
                    ),
                  ],
                ),
              ),
              widgetRowDivider,
              WidgetSettingsSwitch(
                switchKey: const Key('usage-widget-showScreenOn'),
                icon: Icons.timelapse_outlined,
                title: '显示前台与息屏时长',
                value: draft.showScreenOn,
                enabled: _canEdit,
                onChanged: (value) =>
                    _apply((current) => current.copyWith(showScreenOn: value)),
              ),
              widgetRowDivider,
              WidgetSettingsSwitch(
                switchKey: const Key('usage-widget-showChart'),
                icon: Icons.bar_chart_outlined,
                title: '显示 24 小时分布',
                value: draft.showChart,
                enabled: _canEdit,
                onChanged: (value) =>
                    _apply((current) => current.copyWith(showChart: value)),
              ),
            ],
          ),
        ),
        WidgetFormSection(
          title: '刷新频率',
          child: AppSegmentedControl<int>(
            options: const {15: '15 分钟', 30: '30 分钟', 60: '60 分钟'},
            selected: draft.refreshMinutes,
            onSelected: (value) =>
                _apply((current) => current.copyWith(refreshMinutes: value)),
            optionKey: (value) => ValueKey('usage-widget-refresh-$value'),
          ),
        ),
      ],
    );
  }
}
