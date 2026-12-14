import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/platform/usage_widget_appearance.dart';
import '../../application/platform/today_widget_appearance.dart';
import '../../application/platform/platform_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../core/layout/app_layout.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_inputs.dart';
import '../widgets/detail_pane.dart';
import 'widget_previews.dart';
import 'widget_appearance_shell.dart';

part 'widget_appearance_forms.dart';

/// 同一份草稿驱动保存、预览和离开确认。子页只负责选择端口和绘制专有字段。
abstract class _AppearanceState<
  W extends StatefulWidget,
  A extends DesktopAppearance
>
    extends State<W>
    with AutomaticKeepAliveClientMixin {
  WidgetAppearanceStore<A> _store(PlatformPorts ports);
  String get _keyPrefix;
  String get _title;
  Widget _form(BuildContext context, A draft);
  WidgetAppearanceStore<A>? _port;

  WidgetAppearanceRead<A>? _initial;
  static const _previewDebounceDelay = Duration(milliseconds: 120);

  A? _saved;
  A? _draft;
  String? _loadError;
  bool _saving = false;
  bool _closing = false;
  String? _saveError;
  String? _saveNote;
  TodayWidgetWidgetsState? _widgets;
  bool get _widgetsWarning =>
      _widgets == TodayWidgetWidgetsState.partialFailure ||
      _widgets == TodayWidgetWidgetsState.failed;
  bool _redrawing = false;
  DesktopPreview? _preview;

  String? _previewError;
  TodayWidgetSizeClass _previewSize = TodayWidgetSizeClass.medium;
  bool _previewCollapsed = false;
  Timer? _previewDebounce;
  int _previewGeneration = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_port == null) {
      _port = _store(PlatformPortsScope.of(context));
      unawaited(_load());
    }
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
  bool get _canEdit => !_saving && _draft != null;
  bool get _canSave => _canEdit && _dirty && !_redrawing;

  String get _statusText {
    if (_saving) return '保存中…';
    if (_dirty) return '有未保存的修改';
    return _saveNote ?? '已是最新';
  }

  Future<void> _load() async {
    if (_loadError != null) setState(() => _loadError = null);
    try {
      final result = await _port!.load();
      if (!mounted) return;
      setState(() {
        _initial = result;
        _saved = _draft = result.appearance;
      });
      _schedulePreview(immediate: true);
    } catch (_) {
      if (mounted) setState(() => _loadError = '暂时无法读取$_title外观，请重试。');
    }
  }

  void _apply(A Function(A current) change, {bool immediate = false}) {
    final current = _draft;
    if (!_canEdit || current == null) return;
    setState(() {
      _draft = change(current);
      _saveError = null;
      _saveNote = null;
    });
    _schedulePreview(immediate: immediate);
  }

  void _resetToDefaults() => _apply((_) => _initial!.defaults, immediate: true);

  Future<void> _save() async {
    final draft = _draft;
    if (!_canSave || draft == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
      _saveNote = null;
    });
    try {
      final result = await _port!.save(draft);
      if (!mounted) return;
      setState(() {
        _saved = result.appearance;
        _draft = result.appearance;
        _saving = false;
        _saveNote = switch (result.widgets) {
          TodayWidgetWidgetsState.noInstances => '已保存，尚未添加$_title',
          _ => '已保存',
        };
        _widgets = result.widgets;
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
      final state = await _port!.redrawWidgets();
      if (!mounted) return;
      setState(() {
        _redrawing = false;
        _widgets = state;
        _saveNote = switch (state) {
          TodayWidgetWidgetsState.noInstances => '尚未添加$_title',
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
    if (_previewError != null) setState(() => _previewError = null);
    try {
      final preview = await _port!.preview(
        appearance: draft,
        sizeClass: sizeClass,
        theme: draft.theme,
      );
      if (!mounted || generation != _previewGeneration) return;
      setState(() => _preview = preview);
    } catch (_) {
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _previewError = '暂时无法生成预览，请重试。';
      });
    }
  }

  void _changePreviewSize(TodayWidgetSizeClass value) {
    if (_previewSize == value) return;
    setState(() => _previewSize = value);
    _schedulePreview(immediate: true);
  }

  Future<bool> confirmLeave() async {
    if (_saving || _closing) return false;
    if (!_dirty) return true;
    _closing = true;
    try {
      return await AppConfirmDialog.show(
        context: context,
        title: '放弃$_title外观修改？',
        message: '未保存的修改将被丢弃。',
        cancelText: '继续编辑',
        confirmText: '放弃修改',
      );
    } finally {
      _closing = false;
    }
  }

  Future<void> _handlePageBack() async {
    if (await confirmLeave() && mounted) Navigator.of(context).pop();
  }

  String? _loadNotice() {
    final notices = <String>[
      if (_initial?.source == TodayWidgetAppearanceSource.migrated)
        '已从旧版颜色和文字大小迁移。',
      if (_initial?.recovered == true) '小组件设置曾损坏，已恢复为默认外观。',
    ];
    return notices.isEmpty ? null : notices.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PopScope<void>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handlePageBack());
      },
      child: _scaffold(context),
    );
  }

  Widget _previewPane() => DesktopPreviewPane(
    keyPrefix: _keyPrefix,
    preview: _preview,
    sizeClass: _previewSize,
    loading: _previewError == null && _preview == null,
    error: _previewError,
    onSizeClassChanged: _changePreviewSize,
    onRetry: () => _schedulePreview(immediate: true),
  );

  static const _twoColumnMinWidth = 620.0;
  static const _twoColumnMinHeight = 460.0;

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: AppTopBar(
        title: _title,
        maxContentWidth: AppLayout.settingsMaxWidth,
        useDashboardWidthWhenFullScreen: false,
        onBack: _handlePageBack,
        canGoBack: !_saving,
        backButtonKey: Key('$_keyPrefix-close'),
        actions: [
          IconButton(
            key: Key('$_keyPrefix-reset-top'),
            tooltip: '恢复默认外观',
            onPressed: _canEdit ? _resetToDefaults : null,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
          IconButton(
            key: Key('$_keyPrefix-save-top'),
            tooltip: '保存外观',
            onPressed: _canSave ? _save : null,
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
    if (_loadError case final error?) {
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
                    key: Key('$_keyPrefix-load-error'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: Key('$_keyPrefix-retry'),
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_draft == null) {
      return Center(
        child: Padding(
          padding: padding,
          child: LinearProgressIndicator(
            key: Key('$_keyPrefix-loading'),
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
          ignoring: _saving,
          child: AnimatedOpacity(
            duration: AppMotion.resolve(context, AppMotion.quick),
            curve: AppMotion.curve,
            opacity: _saving ? .6 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _form(context, _draft!),
                AppSectionCard(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  child: _saveFooter(context),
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
                if (_loadNotice() case final notice?) ...[
                  WidgetLoadNotice(keyPrefix: _keyPrefix, text: notice),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                Row(
                  children: [
                    const Expanded(child: AppSectionHeader('预览', subtle: true)),
                    IconButton(
                      key: Key('$_keyPrefix-preview-toggle'),
                      tooltip: _previewCollapsed ? '展开预览' : '收起预览',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(
                        () => _previewCollapsed = !_previewCollapsed,
                      ),
                      icon: Icon(
                        _previewCollapsed
                            ? Icons.expand_more_rounded
                            : Icons.expand_less_rounded,
                      ),
                    ),
                  ],
                ),
                if (!_previewCollapsed) ...[
                  AppSectionCard(
                    padding: const EdgeInsets.all(AppMetrics.spaceMd),
                    child: _previewPane(),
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
              if (_loadNotice() case final notice?) ...[
                WidgetLoadNotice(keyPrefix: _keyPrefix, text: notice),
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
                              child: _previewPane(),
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

  Widget _saveFooter(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_saveError case final error?) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              key: Key('$_keyPrefix-save-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: context.appColors.error,
              ),
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
        ],
        if (_widgetsWarning) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '已保存，桌面暂未更新',
                  key: Key('$_keyPrefix-widgets-warning'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ),
              TextButton(
                key: Key('$_keyPrefix-redraw'),
                onPressed: _redrawing || _saving ? null : _redraw,
                child: Text(_redrawing ? '正在重绘…' : '重新绘制'),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
        ],
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: Key('$_keyPrefix-reset'),
                onPressed: _canEdit ? _resetToDefaults : null,
                child: const Text('恢复默认'),
              ),
            ),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: FilledButton(
                key: Key('$_keyPrefix-save'),
                onPressed: _canSave ? _save : null,
                child: Text(_saving ? '保存中…' : '保存'),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        Semantics(
          liveRegion: true,
          child: Text(
            _statusText,
            key: Key('$_keyPrefix-status'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: _saveError != null
                  ? context.appColors.error
                  : context.appColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
