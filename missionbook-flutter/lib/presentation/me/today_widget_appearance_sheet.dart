import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/platform/today_widget_appearance.dart';
import '../../application/platform/platform_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_inputs.dart';
import '../widgets/detail_pane.dart';
import 'widget_previews.dart';
import 'widget_appearance_shell.dart';

/// 「设置 → 界面 → 今日任务小组件」外观编辑器。
class TodayWidgetAppearanceEditor extends StatefulWidget {
  const TodayWidgetAppearanceEditor({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  State<TodayWidgetAppearanceEditor> createState() =>
      TodayWidgetAppearanceEditorState();
}

class TodayWidgetAppearanceEditorState
    extends State<TodayWidgetAppearanceEditor>
    with AutomaticKeepAliveClientMixin {
  static const _previewDebounceDelay = Duration(milliseconds: 120);

  TodayWidgetAppearance? _saved;
  TodayWidgetAppearance? _draft;
  TodayWidgetAppearance? _defaults;
  TodayWidgetAppearanceSource? _source;
  bool _recovered = false;
  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  bool _closing = false;
  String? _saveError;
  String? _saveNote;
  bool _widgetsWarning = false;
  bool _redrawing = false;
  TodayWidgetPreview? _preview;
  bool _previewLoading = false;
  String? _previewError;
  TodayWidgetSizeClass _previewSize = TodayWidgetSizeClass.medium;
  bool _previewCollapsed = false;
  Timer? _previewDebounce;
  int _previewGeneration = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load(initial: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    DetailPaneScope.maybeOf(
      context,
    )?.registerTopGuard(confirmLeave, route: ModalRoute.of(context));
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    super.dispose();
  }

  bool get _dirty => _saved != null && _draft != _saved;
  bool get _canEdit => !_saving && !_loading && _draft != null;

  String get _statusText {
    if (_saving) return '保存中…';
    if (_dirty) return '有未保存的修改';
    return _saveNote ?? '已是最新';
  }

  Future<void> _load({bool initial = false}) async {
    if (!initial) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final result = await PlatformPortsScope.of(
        context,
      ).todayWidgetAppearance.load();
      if (!mounted) return;
      setState(() {
        _defaults = result.defaults;
        _saved = result.appearance;
        _draft = result.appearance;
        _source = result.source;
        _recovered = result.recovered;
        _loading = false;
        _loadError = null;
        _saveError = null;
        _saveNote = null;
        _widgetsWarning = false;
        _preview = null;
        _previewError = null;
      });
      _schedulePreview(immediate: true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '暂时无法读取小组件外观，请重试。';
      });
    }
  }

  void _apply(
    TodayWidgetAppearance Function(TodayWidgetAppearance current) change,
  ) {
    final current = _draft;
    if (!_canEdit || current == null) return;
    setState(() {
      _draft = change(current);
      _saveError = null;
      _saveNote = null;
    });
    _schedulePreview();
  }

  void _resetToDefaults() {
    if (!_canEdit) return;
    setState(() {
      _draft = _defaults ?? TodayWidgetAppearance.defaults;
      _saveError = null;
      _saveNote = null;
    });
    _schedulePreview(immediate: true);
  }

  Future<void> _save() async {
    final draft = _draft;
    if (_saving || _loading || draft == null || !_dirty) return;
    setState(() {
      _saving = true;
      _saveError = null;
      _saveNote = null;
    });
    try {
      final result = await PlatformPortsScope.of(
        context,
      ).todayWidgetAppearance.save(draft);
      if (!mounted) return;
      setState(() {
        _saved = result.appearance;
        _draft = result.appearance;
        _saving = false;
        _saveNote = switch (result.widgets) {
          TodayWidgetWidgetsState.noInstances => '已保存，尚未添加桌面小组件',
          _ => '已保存',
        };
        _widgetsWarning = switch (result.widgets) {
          TodayWidgetWidgetsState.partialFailure ||
          TodayWidgetWidgetsState.failed => true,
          _ => false,
        };
      });
      _schedulePreview(immediate: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = _describeSaveError(error);
      });
    }
  }

  Future<void> _redraw() async {
    if (_redrawing || _saving) return;
    setState(() {
      _redrawing = true;
      _saveError = null;
    });
    try {
      final state = await PlatformPortsScope.of(
        context,
      ).todayWidgetAppearance.redrawWidgets();
      if (!mounted) return;
      setState(() {
        _redrawing = false;
        _widgetsWarning = switch (state) {
          TodayWidgetWidgetsState.partialFailure ||
          TodayWidgetWidgetsState.failed => true,
          _ => false,
        };
        _saveNote = switch (state) {
          TodayWidgetWidgetsState.noInstances => '尚未添加桌面小组件',
          TodayWidgetWidgetsState.requested => '已请求桌面更新',
          _ => _saveNote,
        };
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _redrawing = false;
        _saveError = '重新绘制失败，请稍后重试。';
      });
    }
  }

  String _describeSaveError(Object error) {
    if (error is PlatformException) {
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) {
        return '保存失败：$message 草稿已保留。';
      }
    }
    return '保存失败，草稿已保留，请重试。';
  }

  void _schedulePreview({bool immediate = false}) {
    if (_draft == null) return;
    _previewDebounce?.cancel();
    final generation = ++_previewGeneration;
    if (immediate) {
      unawaited(_fetchPreview(generation));
      return;
    }
    _previewDebounce = Timer(
      _previewDebounceDelay,
      () => unawaited(_fetchPreview(generation)),
    );
  }

  Future<void> _fetchPreview(int generation) async {
    if (!mounted) return;
    final draft = _draft;
    if (draft == null) return;
    final sizeClass = _previewSize;
    setState(() {
      _previewLoading = _preview == null;
      _previewError = null;
    });
    try {
      final preview = await PlatformPortsScope.of(
        context,
      ).todayWidgetAppearance.preview(
        appearance: draft,
        sizeClass: sizeClass,
        theme: draft.theme,
      );
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _preview = preview;
        _previewLoading = false;
        _previewError = null;
      });
    } catch (_) {
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _previewLoading = false;
        _previewError = '暂时无法生成预览，请重试。';
      });
    }
  }

  void _changePreviewSize(TodayWidgetSizeClass value) {
    if (_previewSize == value) return;
    setState(() => _previewSize = value);
    _schedulePreview(immediate: true);
  }

  Future<bool> _confirmDiscard() async {
    if (_closing) return false;
    _closing = true;
    try {
      return await AppConfirmDialog.show(
        context: context,
        title: '放弃小组件外观修改？',
        message: '未保存的修改将被丢弃。',
        cancelText: '继续编辑',
        confirmText: '放弃修改',
      );
    } finally {
      _closing = false;
    }
  }

  Future<bool> confirmLeave() async {
    if (_saving || _closing) return false;
    if (!_dirty) return true;
    return _confirmDiscard();
  }

  Future<void> requestClose() async {
    if (!await confirmLeave()) return;
    if (mounted) widget.onClose();
  }

  Future<void> _handlePageBack() async {
    if (_saving || _closing) return;
    if (!_dirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (await _confirmDiscard() && mounted) {
      Navigator.of(context).pop();
    }
  }

  String? _loadNotice() {
    final notices = <String>[
      if (_source == TodayWidgetAppearanceSource.migrated) '已从旧版颜色和文字大小迁移。',
      if (_recovered) '小组件设置曾损坏，已恢复为默认外观。',
    ];
    return notices.isEmpty ? null : notices.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final draft = _draft;
    return PopScope<void>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handlePageBack());
      },
      child: WidgetAppearanceEditorScaffold(
        keyPrefix: 'today-widget',
        title: '今日任务小组件',
        canGoBack: !_saving,
        canEdit: _canEdit,
        dirty: _dirty,
        saving: _saving,
        loading: draft == null && _loadError == null,
        loadError: _loadError,
        loadNotice: _loadNotice(),
        previewCollapsed: _previewCollapsed,
        onTogglePreview: () =>
            setState(() => _previewCollapsed = !_previewCollapsed),
        onBack: () => unawaited(_handlePageBack()),
        onReset: _resetToDefaults,
        onSave: () => unawaited(_save()),
        onRetryLoad: () => unawaited(_load()),
        previewBuilder: (_) => TodayWidgetPreviewPane(
          preview: _preview,
          sizeClass: _previewSize,
          loading: _previewLoading && _preview == null,
          error: _previewError,
          onSizeClassChanged: _changePreviewSize,
          onRetry: () => _schedulePreview(immediate: true),
        ),
        formBuilder: (context) => _form(context, draft!),
        saveFooter: WidgetSaveFooter(
          keyPrefix: 'today-widget',
          statusText: _statusText,
          canEdit: _canEdit,
          dirty: _dirty,
          saving: _saving,
          saveError: _saveError,
          widgetsWarning: _widgetsWarning,
          redrawing: _redrawing,
          onReset: _resetToDefaults,
          onSave: () => unawaited(_save()),
          onRedraw: () => unawaited(_redraw()),
        ),
      ),
    );
  }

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

/// 设置页推入的独立编辑页；关闭时走同一份未保存确认。
class TodayWidgetSettingsPage extends StatelessWidget {
  const TodayWidgetSettingsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      TodayWidgetAppearanceEditor(onClose: () => Navigator.of(context).pop());
}
