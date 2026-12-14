import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/platform/today_widget_appearance.dart'
    show TodayWidgetSizeClass, TodayWidgetTheme, TodayWidgetWidgetsState;
import '../../application/platform/usage_widget_appearance.dart';
import '../../application/platform/platform_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_inputs.dart';
import '../widgets/detail_pane.dart';
import 'widget_previews.dart';
import 'widget_appearance_shell.dart';

/// 「设置 → 界面 → 使用统计小组件」外观编辑器。
class UsageWidgetAppearanceEditor extends StatefulWidget {
  const UsageWidgetAppearanceEditor({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  State<UsageWidgetAppearanceEditor> createState() =>
      UsageWidgetAppearanceEditorState();
}

class UsageWidgetAppearanceEditorState
    extends State<UsageWidgetAppearanceEditor>
    with AutomaticKeepAliveClientMixin {
  static const _previewDebounceDelay = Duration(milliseconds: 120);

  UsageWidgetAppearance? _saved;
  UsageWidgetAppearance? _draft;
  UsageWidgetAppearance? _defaults;
  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  bool _closing = false;
  String? _saveError;
  String? _saveNote;
  bool _widgetsWarning = false;
  bool _redrawing = false;
  UsageWidgetPreview? _preview;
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
      ).usageWidgetAppearance.load();
      if (!mounted) return;
      setState(() {
        _defaults = result.defaults;
        _saved = result.appearance;
        _draft = result.appearance;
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
        _loadError = '暂时无法读取使用统计小组件外观，请重试。';
      });
    }
  }

  void _apply(
    UsageWidgetAppearance Function(UsageWidgetAppearance current) change,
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
      _draft = _defaults ?? UsageWidgetAppearance.defaults;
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
      ).usageWidgetAppearance.save(draft);
      if (!mounted) return;
      setState(() {
        _saved = result.appearance;
        _draft = result.appearance;
        _saving = false;
        _saveNote = switch (result.widgets) {
          TodayWidgetWidgetsState.noInstances => '已保存，尚未添加使用统计组件',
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
      ).usageWidgetAppearance.redrawWidgets();
      if (!mounted) return;
      setState(() {
        _redrawing = false;
        _widgetsWarning = switch (state) {
          TodayWidgetWidgetsState.partialFailure ||
          TodayWidgetWidgetsState.failed => true,
          _ => false,
        };
        _saveNote = switch (state) {
          TodayWidgetWidgetsState.noInstances => '尚未添加使用统计小组件',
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
      ).usageWidgetAppearance.preview(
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
        title: '放弃使用统计外观修改？',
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
        keyPrefix: 'usage-widget',
        title: '使用统计小组件',
        canGoBack: !_saving,
        canEdit: _canEdit,
        dirty: _dirty,
        saving: _saving,
        loading: draft == null && _loadError == null,
        loadError: _loadError,
        loadNotice: null,
        previewCollapsed: _previewCollapsed,
        onTogglePreview: () =>
            setState(() => _previewCollapsed = !_previewCollapsed),
        onBack: () => unawaited(_handlePageBack()),
        onReset: _resetToDefaults,
        onSave: () => unawaited(_save()),
        onRetryLoad: () => unawaited(_load()),
        previewBuilder: (_) => UsageWidgetPreviewPane(
          preview: _preview,
          sizeClass: _previewSize,
          loading: _previewLoading && _preview == null,
          error: _previewError,
          onSizeClassChanged: _changePreviewSize,
          onRetry: () => _schedulePreview(immediate: true),
        ),
        formBuilder: (context) => _form(context, draft!),
        saveFooter: WidgetSaveFooter(
          keyPrefix: 'usage-widget',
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
                      onSelected: (value) =>
                          _apply((current) => current.copyWith(topCount: value)),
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

/// 设置页推入的独立编辑页；关闭时走同一份未保存确认。
class UsageWidgetSettingsPage extends StatelessWidget {
  const UsageWidgetSettingsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      UsageWidgetAppearanceEditor(onClose: () => Navigator.of(context).pop());
}
