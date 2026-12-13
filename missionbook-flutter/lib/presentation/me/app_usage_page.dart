import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/usage/app_usage_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/app_usage.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_top_bar.dart';


/// 本机应用前台/亮屏：只读日/周/月聚合，不接触第三方应用内容。
class AppUsagePage extends StatefulWidget {
  const AppUsagePage({
    super.key,
    required this.service,
    this.clock = DateTime.now,
  });

  final AppUsageService service;
  final DateTime Function() clock;

  @override
  State<AppUsagePage> createState() => _AppUsagePageState();
}

class _AppUsagePageState extends State<AppUsagePage>
    with WidgetsBindingObserver {
  String _range = 'day';
  Map<String, Object?>? _status;
  AppUsageResult? _trend;
  AppUsageResult? _apps;
  AppUsageResult? _previous;
  AppUsageResult? _sessions;
  String? _selectedPackage;
  String? _selectedLabel;
  String? _error;
  bool _loading = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  (String, String?, String?) _rangeArgs(String range) {
    switch (range) {
      case 'week':
        return ('last7days', null, null);
      case 'month':
        return ('last30days', null, null);
      default:
        return ('today', null, null);
    }
  }

  (String, String?, String?) _previousArgs() {
    final now = widget.clock();
    final today = DateTime(now.year, now.month, now.day);
    String date(DateTime value) =>
        '${value.year.toString().padLeft(4, '0')}-'
        '${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')}';
    switch (_range) {
      case 'week':
        return (
          'custom',
          date(today.subtract(const Duration(days: 13))),
          date(today.subtract(const Duration(days: 7))),
        );
      case 'month':
        return (
          'custom',
          date(today.subtract(const Duration(days: 59))),
          date(today.subtract(const Duration(days: 30))),
        );
      default:
        return ('yesterday', null, null);
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await widget.service.status();
      if (!mounted || generation != _generation) return;
      _status = status;
      if (!widget.service.supported) {
        setState(() => _loading = false);
        return;
      }
      if (status['enabled'] != true || status['granted'] != true) {
        setState(() => _loading = false);
        return;
      }
      final current = _rangeArgs(_range);
      final trend = await widget.service.query(
        range: current.$1,
        groupBy: _range == 'day' ? 'hour' : 'day',
        limit: 31,
      );
      final apps = await widget.service.query(
        range: current.$1,
        groupBy: 'app',
        limit: 10,
      );
      AppUsageResult? previous;
      try {
        final prior = _previousArgs();
        previous = await widget.service.query(
          range: prior.$1,
          start: prior.$2,
          end: prior.$3,
          groupBy: 'app',
          limit: 1,
        );
      } on AppUsageException {
        previous = null;
      }
      AppUsageResult? sessions;
      if (_selectedPackage != null) {
        sessions = await widget.service.query(
          range: current.$1,
          groupBy: 'session',
          packageName: _selectedPackage,
          limit: 50,
        );
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _trend = trend;
        _apps = apps;
        _previous = previous;
        _sessions = sessions;
        _loading = false;
      });
    } on AppUsageException catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = '使用记录读取失败，请稍后重试';
        });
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

  void _selectPackage(AppUsageItem item) {
    setState(() {
      if (_selectedPackage == item.key) {
        _selectedPackage = null;
        _selectedLabel = null;
        _sessions = null;
      } else {
        _selectedPackage = item.key;
        _selectedLabel = item.label;
      }
    });
    if (_selectedPackage != null) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '应用使用',
      maxContentWidth: AppLayout.settingsFormMaxWidth,
      useDashboardWidthWhenFullScreen: false,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.settingsFormMaxWidth,
          ),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                _statusCard(context),
                const SizedBox(height: AppMetrics.spaceLg),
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
                      style: TextStyle(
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
                else if (_status?['enabled'] != true ||
                    _status?['granted'] != true)
                  const AppSectionCard(
                    child: AppEmptyState(
                      title: '开启应用感知后查看使用记录',
                      details: Text('应用前台=亮屏且解锁期间的前台应用；另记录亮屏/屏幕关闭时长。'),
                    ),
                  )
                else ...[
                  _summaryCard(context),
                  const SizedBox(height: AppMetrics.spaceLg),
                  _chartCard(context),
                  const SizedBox(height: AppMetrics.spaceLg),
                  _appsCard(context),
                  if (_selectedPackage != null) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    _sessionsCard(context),
                  ],
                  const SizedBox(height: AppMetrics.spaceLg),
                  AppSectionCard(
                    child: Text(
                      '第三方只能拿到前台包名、标签和时长，看不到 Termux 内部、屏幕内容或应用内操作。'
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
            IconButton(
              tooltip: '清除使用记录',
              onPressed: _clear,
              icon: const Icon(Icons.delete_outline),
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
    final prior = previous?.totalSeconds ?? 0;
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
        : '应用前台较$label${diff > 0 ? '多' : '少'} ${_duration(diff.abs())}';
    final coverage = trend?.coverage ?? const <String, int>{};
    final coveredDays = (coverage['jsonl_days'] as num?)?.toInt() ?? 0;
    final rangeDays = (coverage['days'] as num?)?.toInt() ?? 0;
    final gapNote = _range != 'day' && rangeDays > 0 && coveredDays < rangeDays;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (_range) {
            'week' => '近 7 天',
            'month' => '近 30 天',
            _ => '今天',
          }, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppMetrics.spaceMd),
          Row(
            children: [
              Expanded(
                child: _metric(
                  context,
                  '亮屏（含锁屏/常亮）',
                  _duration(screen),
                  key: 'usage-screen',
                ),
              ),
              Expanded(
                child: _metric(
                  context,
                  '应用前台',
                  _duration(total),
                  key: 'usage-total',
                ),
              ),
              Expanded(
                child: _metric(
                  context,
                  '屏幕关闭',
                  trend?.screenOffSeconds == null
                      ? '—'
                      : _duration(trend!.screenOffSeconds!),
                  key: 'usage-screen-off',
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            comparison,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Text(
              '应用前台=亮屏且解锁期间的前台应用，包含亮屏常亮但无人操作；'
              '已排除系统界面、桌面、权限控制器与文件选择器，设置/安全中心仍计入。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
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
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: AppMetrics.spaceXs),
      Text(
        value,
        key: ValueKey(key),
        style: Theme.of(context).textTheme.titleMedium,
      ),
    ],
  );

  Widget _chartCard(BuildContext context) {
    final trend = _trend;
    final theme = Theme.of(context);
    if (trend == null || !trend.hasData) {
      return const AppSectionCard(child: AppEmptyState(title: '这一周期还没有使用记录'));
    }
    if (_range == 'day') {
      final values = trend.items;
      final screenHours = trend.screenOnByHour ?? const <int>[];
      final maximum = values.fold<int>(
        1,
        (value, item) => math.max(value, item.seconds),
      );
      return AppSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('24 小时应用前台与亮屏', style: theme.textTheme.titleSmall),
            const SizedBox(height: AppMetrics.spaceMd),
            SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var hour = 0; hour < 24; hour++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            // 亮屏时间线：每小时按亮屏秒数占本小时比例铺浅色底纹。
                            Container(
                              height: hour < screenHours.length
                                  ? math.max(0, screenHours[hour] / 3600 * 100)
                                  : 0,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary.withValues(
                                  alpha: .18,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppMetrics.radiusXxs,
                                ),
                              ),
                            ),
                            if (hour < values.length)
                              Container(
                                height: math.max(
                                  2,
                                  values[hour].seconds / maximum * 88,
                                ),
                                decoration: BoxDecoration(
                                  color: values[hour].seconds == 0
                                      ? Colors.transparent
                                      : theme.colorScheme.primary,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusXxs,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            LayoutBuilder(
              builder: (context, axis) {
                final hours = axis.maxWidth < _axisLabelsMinWidth
                    ? const [0, 12, 23]
                    : const [0, 6, 12, 18, 23];
                return Row(
                  children: [
                    for (var index = 0; index < hours.length; index++)
                      Expanded(
                        child: Align(
                          alignment: index == 0
                              ? Alignment.centerLeft
                              : index == hours.length - 1
                              ? Alignment.centerRight
                              : Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${hours[index].toString().padLeft(2, '0')}:00',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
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
                      _duration(day.appSeconds),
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
    final apps = _apps;
    final theme = Theme.of(context);
    final items = apps?.items ?? const <AppUsageItem>[];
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
          for (final item in items)
            InkWell(
              key: ValueKey('usage-app-${item.key}'),
              onTap: () => _selectPackage(item),
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: _selectedPackage == item.key
                                        ? theme.colorScheme.primary
                                        : null,
                                  ),
                                ),
                              ),
                              Text(
                                _duration(item.seconds),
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
            ),
        ],
      ),
    );
  }

  Widget _sessionsCard(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = _sessions?.items ?? const <AppUsageItem>[];
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_selectedLabel ?? _selectedPackage} 的时段',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    _selectedPackage = null;
                    _selectedLabel = null;
                    _sessions = null;
                  });
                },
                child: const Text('全部应用'),
              ),
            ],
          ),
          if (sessions.isEmpty)
            Text('这一周期没有该应用的时段记录', style: theme.textTheme.bodySmall)
          else
            for (final session in sessions)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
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
                      _duration(session.seconds),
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

/// 24 小时图表横轴在窄面板减少标签，避免 320 宽溢出。
const _axisLabelsMinWidth = 360.0;

String _duration(int seconds) {
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours > 0) return '$hours 小时 $rest 分钟';
  return '$rest 分钟';
}

String _date(DateTime value) => '${value.month}/${value.day}';

String _clock(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:'
    '${value.minute.toString().padLeft(2, '0')}';
