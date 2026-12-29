import '../../domain/calendar_date.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/notifications/proactive_notifications.dart';
import '../../application/usage/app_usage_service.dart';
import '../assistant/entry/assistant_scope.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/app_usage.dart';
import '../widgets/usage_chart.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_help_label.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_top_bar.dart';

/// 本机应用前台/亮屏：只读日/周/月聚合，不接触第三方应用内容。
class AppUsagePage extends StatefulWidget {
  const AppUsagePage({
    super.key,
    required this.service,
    this.clock = DateTime.now,
    this.preferences,
  });

  final AppUsageService service;
  final DateTime Function() clock;
  final ProactivePreferencesStore? preferences;

  @override
  State<AppUsagePage> createState() => _AppUsagePageState();
}

class _AppUsagePageState extends State<AppUsagePage>
    with WidgetsBindingObserver {
  String _range = 'day';
  Map<String, Object?>? _status;
  AppUsageResult? _trend;
  int? _previous;
  AppUsageItem? _selected;
  List<AppUsageItem>? _sessions;
  String? _error;
  bool _loading = true;
  int _generation = 0;
  bool _showAllApps = false;
  ProactivePreferencesStore? _preferences;
  StreamSubscription<void>? _preferenceChanges;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store =
        widget.preferences ??
        AssistantScope.maybeOf(
          context,
        )?.controller.proactivePolicy?.preferences;
    if (store == _preferences) return;
    unawaited(_preferenceChanges?.cancel());
    _preferences = store;
    _preferenceChanges = store?.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _toggleExempt(AppUsageItem item) async {
    final store = _preferences;
    if (store == null) return;
    final current = store.value;
    final next = Map<String, String>.of(current.exemptApps);
    if (next.containsKey(item.key)) {
      next.remove(item.key);
    } else {
      next[item.key] = item.label;
    }
    try {
      await store.save(current.copyWith(exemptApps: next));
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = '免提醒设置未保存，请重试');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_preferenceChanges?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _sessions = null;
    });
    try {
      final result = await widget.service.overview(widget.clock(), _range);
      if (!mounted || generation != _generation) return;
      setState(() {
        _status = result.status;
        _trend = result.trend;
        _previous = result.previous;
        if (_trend == null) _selected = null;
        _loading = false;
      });
      if (_selected != null) await _loadSessions();
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error is AppUsageException ? error.message : '使用记录读取失败，请稍后重试';
      });
    }
  }

  Future<void> _loadSessions() async {
    final generation = ++_generation;
    final trend = _trend!;
    try {
      final result = await widget.service.query(
        range: 'custom',
        start: calendarDate(trend.start),
        end: calendarDate(trend.end.subtract(const Duration(microseconds: 1))),
        groupBy: 'session',
        packageName: _selected!.key,
        limit: 50,
      );
      if (mounted && generation == _generation) {
        setState(() => _sessions = result.items);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _error = error is AppUsageException
              ? error.message
              : '使用记录读取失败，请稍后重试',
        );
      }
    }
  }

  Future<void> _apply({
    bool? enabled,
    bool? paused,
    bool authorize = false,
  }) async {
    try {
      if (enabled != null || paused != null) {
        await widget.service.configure(enabled: enabled, paused: paused);
      }
      final status = _status;
      if (authorize || (enabled == true && status?['granted'] != true)) {
        await widget.service.requestUsageAccess();
      }
      await _load();
    } on Exception {
      if (mounted) setState(() => _error = '应用感知设置未生效');
    }
  }

  Future<void> _clear() async {
    final yes = await AppConfirmDialog.show(
      context: context,
      title: '清除应用使用记录？',
      message: '本机保存的应用与屏幕使用明细将删除，无法恢复；之后的记录会重新开始。',
      cancelText: '保留',
      confirmText: '清除',
    );
    if (!yes || !mounted) return;
    try {
      await widget.service.clear();
      await _load();
    } on AppUsageException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  void _selectPackage(AppUsageItem? item) {
    setState(() {
      ++_generation;
      _selected = _selected?.key == item?.key ? null : item;
      _sessions = null;
    });
    if (_selected != null) unawaited(_loadSessions());
  }

  bool get _healthy {
    final status = _status;
    return widget.service.supported &&
        status != null &&
        status['enabled'] == true &&
        status['granted'] == true &&
        status['paused'] != true &&
        status['running'] == true &&
        status['error'] == null;
  }

  List<Widget> _topActions() {
    if (!widget.service.supported) return const [];
    final status = _status;
    return [
      if (_healthy)
        IconButton(
          key: const Key('usage-pause-button'),
          tooltip: '暂停采集',
          onPressed: () => _apply(paused: true),
          icon: const Icon(Icons.pause_circle_outline),
        ),
      IconButton(
        tooltip: '清除使用记录',
        onPressed: status == null ? null : _clear,
        icon: Icon(
          Icons.delete_outline_rounded,
          color: status == null ? null : context.appColors.error,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(
      title: '应用使用',
      maxContentWidth: AppLayout.settingsMaxWidth,
      actions: _topActions(),
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, AppLayout.settingsMaxWidth),
          ),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                if (!_healthy && _status != null) ...[
                  _statusCard(context),
                  const SizedBox(height: AppMetrics.spaceLg),
                ],
                AppSegmentedControl<String>(
                  options: const {'day': '日', 'week': '周', 'month': '月'},
                  selected: _range,
                  optionKey: (value) => ValueKey('usage-range-$value'),
                  onSelected: (value) {
                    if (value == _range) return;
                    setState(() => _range = value);
                    unawaited(_load());
                  },
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                if (_error != null)
                  AppSectionCard(
                    child: Text(
                      _error!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  )
                else if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(AppMetrics.space3Xl),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (!widget.service.supported)
                  const AppSectionCard(
                    child: AppEmptyState(
                      title: '当前平台不支持应用前台记录',
                      details: Text('本机不读取应用使用明细。'),
                    ),
                  )
                else if (_status?['paused'] == true)
                  const AppSectionCard(child: AppEmptyState(title: '应用感知已暂停'))
                else if (_trend == null)
                  const AppSectionCard(
                    child: AppEmptyState(
                      title: '开启应用感知后查看使用记录',
                      details: Text('应用前台=亮屏且解锁期间的前台应用；另记录亮屏/屏幕关闭时长。'),
                    ),
                  )
                else ...[
                  _summaryCard(context),
                  const SizedBox(height: AppMetrics.spaceLg),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth <
                          AppLayout.dashboardSplitWidth) {
                        return Column(
                          children: [
                            _chartCard(context),
                            const SizedBox(height: AppMetrics.spaceLg),
                            _appsCard(context),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _chartCard(context, wide: true)),
                          const SizedBox(width: AppMetrics.spaceLg),
                          Expanded(child: _appsCard(context)),
                        ],
                      );
                    },
                  ),
                  if (_selected != null) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    _sessionsCard(context),
                  ],
                  const SizedBox(height: AppMetrics.spaceLg),
                  AppSectionCard(
                    child: Text(
                      Theme.of(context).platform == TargetPlatform.windows
                          ? '本机仅记录前台窗口进程名称、标签与使用时长，不读取屏幕内容或应用内操作。'
                                '原始明细仅保存在本机，不进入备份或云同步；询问 AI 时汇总会发送给当前模型，对话引用会作为会话记录保存并随备份导出。'
                          : '第三方只能拿到前台包名、标签和时长，看不到屏幕内容或应用内操作。'
                                '原始明细仅保存在本机，不进入备份或云同步；询问 AI 时汇总会发送给当前模型，对话引用会作为会话记录保存并随备份导出。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _statusCard(BuildContext context) {
    final theme = Theme.of(context);
    final status = _status;
    final enabled = status?['enabled'] == true;
    final granted = status?['granted'] == true;
    final paused = status?['paused'] == true;
    final running = status?['running'] == true;
    final error = status?['error'];
    final text = !widget.service.supported
        ? '当前平台不支持应用使用记录'
        : status == null
        ? '正在读取状态…'
        : !enabled
        ? '应用感知未开启'
        : !granted
        ? '等待系统授权'
        : paused
        ? '应用感知已暂停'
        : running
        ? '正在采集本机使用记录'
        : '采集服务未运行';
    return AppSectionCard(
      child: Row(
        children: [
          Icon(
            running && enabled && granted && !paused
                ? Icons.circle
                : Icons.pause_circle_outline,
            size: AppMetrics.iconSm,
            color: running && enabled && granted && !paused
                ? context.appColors.primary
                : context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: theme.textTheme.bodyMedium),
                if (error != null)
                  Text(
                    '启动失败：$error',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          if (widget.service.supported) ...[
            if (!enabled)
              TextButton(
                onPressed: () => _apply(enabled: true, authorize: true),
                child: const Text('开启'),
              )
            else if (!granted)
              TextButton(
                onPressed: () => _apply(authorize: true),
                child: const Text('授权'),
              )
            else if (paused)
              TextButton(
                onPressed: () => _apply(paused: false),
                child: const Text('恢复'),
              )
            else if (!running)
              TextButton(
                onPressed: () => _apply(paused: false),
                child: const Text('重试'),
              )
            else
              TextButton(
                onPressed: () => _apply(paused: true),
                child: const Text('暂停'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _summaryCard(BuildContext context) {
    final trend = _trend;
    final previous = _previous;
    final theme = Theme.of(context);
    final total = trend?.totalSeconds ?? 0;
    final screen = trend?.screenOnSeconds ?? 0;
    final prior = previous ?? 0;
    final diff = total - prior;
    final label = switch (_range) {
      'week' => '上周',
      'month' => '上月',
      _ => '昨日',
    };
    final hasPrevious = previous != null && prior > 0;
    final comparison = !hasPrevious
        ? '暂无$label应用前台记录'
        : diff == 0
        ? '应用前台与$label持平'
        : '应用前台较$label${diff > 0 ? '多' : '少'} ${usageDuration(diff.abs())}';
    final comparisonIcon = !hasPrevious || diff == 0
        ? Icons.remove
        : diff > 0
        ? Icons.trending_up_rounded
        : Icons.trending_down_rounded;
    final coverage = trend?.coverage ?? const <String, int>{};
    final coveredDays = (coverage['jsonl_days'] as num?)?.toInt() ?? 0;
    final rangeDays = (coverage['days'] as num?)?.toInt() ?? 0;
    final gapNote = _range != 'day' && rangeDays > 0 && coveredDays < rangeDays;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHelpLabel(
            label: switch (_range) {
              'week' => '近 7 天',
              'month' => '近 30 天',
              _ => '今天',
            },
            message:
                '应用前台=亮屏且解锁期间的前台应用，包含亮屏常亮但无人操作；'
                '已排除系统界面、桌面、权限控制器与文件选择器，设置/安全中心仍计入。'
                '亮屏含锁屏亮屏与常亮；息屏为屏幕关闭时长。',
            style: theme.textTheme.titleMedium,
            maxLines: 1,
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _metric(
                  context,
                  '亮屏',
                  usageDuration(screen),
                  key: 'usage-screen',
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: _metric(
                  context,
                  '应用前台',
                  usageDuration(total),
                  key: 'usage-total',
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: _metric(
                  context,
                  '息屏',
                  trend?.screenOffSeconds == null
                      ? '—'
                      : usageDuration(trend!.screenOffSeconds!),
                  key: 'usage-screen-off',
                ),
              ),
            ],
          ),
          if (_compositionBar(context, trend, screen, total) case final bar?)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
              child: bar,
            ),
          const SizedBox(height: AppMetrics.spaceSm),
          Row(
            children: [
              Icon(
                comparisonIcon,
                size: AppMetrics.iconXs,
                color: context.appColors.textSecondary,
              ),
              const SizedBox(width: AppMetrics.spaceXs),
              Expanded(
                child: Text(
                  comparison,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (_coverageNote(trend) case final coverage?)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Text(
                coverage,
                key: const Key('usage-screen-coverage'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.appColors.warning,
                ),
              ),
            ),
          if (gapNote)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Text(
                '本机记录 $coveredDays/$rangeDays 天；更早日期没有本地明细',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 用一条比例带把应用前台、其他亮屏与息屏压缩成图形，详细口径放在标题问号里。
  Widget? _compositionBar(
    BuildContext context,
    AppUsageResult? trend,
    int screen,
    int total,
  ) {
    if (trend == null ||
        trend.screenCoverage == AppUsageScreenCoverage.missing) {
      return null;
    }
    final off = trend.screenOffSeconds ?? 0;
    final elapsed = trend.elapsedSeconds ?? 0;
    final span = elapsed > 0 ? elapsed : screen + off;
    if (span <= 0) return null;
    final foreground = (total / span).clamp(0.0, 1.0).toDouble();
    final lit = (screen / span).clamp(foreground, 1.0).toDouble();
    final primary = Theme.of(context).colorScheme.primary;
    final theme = Theme.of(context);
    return Semantics(
      label: '应用前台占已记录时间 ${(foreground * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
        child: SizedBox(
          height: 8,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: lit,
                child: ColoredBox(color: primary.withValues(alpha: .22)),
              ),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: foreground,
                child: ColoredBox(color: primary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _legend(BuildContext context, String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
        ),
      ),
      const SizedBox(width: AppMetrics.spaceXs),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  String? _coverageNote(AppUsageResult? trend) =>
      switch (trend?.screenCoverage) {
        AppUsageScreenCoverage.missing => '没有亮屏记录，应用前台按原始采集，可能包含无法核实的时段',
        AppUsageScreenCoverage.partial => '部分时段缺少亮屏记录；应用前台已在有记录区间与亮屏求交',
        _ => null,
      };

  Widget _metric(
    BuildContext context,
    String label,
    String value, {
    required String key,
  }) {
    final (icon, color) = switch (key) {
      'usage-screen' => (
        Icons.light_mode_outlined,
        Theme.of(context).colorScheme.primary,
      ),
      'usage-total' => (Icons.apps_rounded, context.appColors.primary),
      _ => (Icons.dark_mode_outlined, context.appColors.textSecondary),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppMetrics.iconSm, color: color),
            const SizedBox(width: AppMetrics.spaceXs),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: Text(
            value,
            key: ValueKey(key),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: color,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ),
      ],
    );
  }

  Widget _chartCard(BuildContext context, {bool wide = false}) {
    final trend = _trend;
    final theme = Theme.of(context);
    if (trend == null || !trend.hasData) {
      return const AppSectionCard(child: AppEmptyState(title: '这一周期还没有使用记录'));
    }
    if (_range == 'day') {
      return AppSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSectionHeader('24 小时应用前台与亮屏'),
            const SizedBox(height: AppMetrics.spaceMd),
            UsageChart(trend, height: wide ? 220 : 120),
            const SizedBox(height: AppMetrics.spaceSm),
            Wrap(
              spacing: AppMetrics.spaceMd,
              children: [
                _legend(
                  context,
                  '亮屏底纹',
                  theme.colorScheme.primary.withValues(alpha: .18),
                ),
                _legend(context, '应用前台', theme.colorScheme.primary),
              ],
            ),
          ],
        ),
      );
    }
    final days = trend.days;
    final maximum = days.fold<int>(
      1,
      (value, day) => math.max(value, day.appSeconds),
    );
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('每日应用前台', style: theme.textTheme.titleSmall),
          const SizedBox(height: AppMetrics.spaceSm),
          for (final day in days)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${day.date.month}/${day.date.day}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                      child: LinearProgressIndicator(
                        value: day.appSeconds / maximum,
                        minHeight: 8,
                        backgroundColor:
                            theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  SizedBox(
                    width: 72,
                    child: Text(
                      usageDuration(day.appSeconds),
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _appsCard(BuildContext context) {
    final apps = _trend;
    final theme = Theme.of(context);
    final items = apps?.ranking ?? const <AppUsageItem>[];
    if (items.isEmpty) {
      return const AppSectionCard(child: AppEmptyState(title: '这一周期还没有应用前台记录'));
    }
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('应用前台排行', style: theme.textTheme.titleSmall),
              ),
              if (apps?.truncated == true)
                Text('仅显示前 10', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          for (final item in _showAllApps ? items : items.take(5))
            AppInteractiveSurface(
              key: ValueKey('usage-app-${item.key}'),
              onTap: () => _selectPackage(item),
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.rowHorizontalInset,
                vertical: 6,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: _selected?.key == item.key
                                                ? theme.colorScheme.primary
                                                : null,
                                          ),
                                    ),
                                  ),
                                  if (_preferences?.value.exemptApps
                                          .containsKey(item.key) ==
                                      true) ...[
                                    const SizedBox(width: AppMetrics.spaceXs),
                                    Text(
                                      '免提醒',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Text(
                              usageDuration(item.seconds),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXxs,
                          ),
                          child: LinearProgressIndicator(
                            value: item.share ?? 0,
                            minHeight: 4,
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Text(
                    '${((item.share ?? 0) * 100).round()}%',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          if (items.length > 5) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _showAllApps = !_showAllApps),
                child: Text(_showAllApps ? '收起' : '展开全部 ${items.length} 项'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sessionsCard(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = _sessions;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_selected!.label} 的时段',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: () => _selectPackage(null),
                child: const Text('全部应用'),
              ),
            ],
          ),
          if (_preferences != null) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            SwitchListTile(
              key: ValueKey('usage-exempt-${_selected!.key}'),
              title: const Text('执行期间免提醒'),
              subtitle: const Text('仍保留使用统计与时间线'),
              value: _preferences!.value.exemptApps.containsKey(_selected!.key),
              onChanged: (_) => unawaited(_toggleExempt(_selected!)),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
          ],
          if (sessions == null)
            const LinearProgressIndicator()
          else if (sessions.isEmpty)
            Text('这一周期没有该应用的时段记录', style: theme.textTheme.bodySmall)
          else
            for (final session in sessions)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppMetrics.spaceXs,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_date(session.start!)} '
                        '${_clock(session.start!)}–${_clock(session.end!)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      usageDuration(session.seconds),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

String _date(DateTime value) => '${value.month}/${value.day}';

String _clock(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';
