import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/usage/app_usage_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/app_usage.dart';
import 'schedule_section.dart' show todaySectionInset;

/// 平板右栏的屏幕使用摘要：只读本机使用记录，按所选日期读取 24 小时分布。
///
/// 卡片刻意不进入执行事实或数据库；未开启感知、读取失败和空数据都有独立提示，
/// 不把读取失败当成零使用。
class TodayUsageCard extends StatefulWidget {
  const TodayUsageCard({
    super.key,
    required this.service,
    required this.date,
    this.onOpen,
  });

  final AppUsageService service;
  final DateTime date;
  final VoidCallback? onOpen;

  @override
  State<TodayUsageCard> createState() => _TodayUsageCardState();
}

class _TodayUsageCardState extends State<TodayUsageCard>
    with WidgetsBindingObserver {
  AppUsageResult? _result;
  bool _loading = true;
  bool _disabled = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant TodayUsageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        !DateUtils.isSameDay(oldWidget.date, widget.date)) {
      unawaited(_load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 在其它应用停留后回到本页时，今天的时长和当前段都已变化。
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
      final available =
          widget.service.supported &&
          status['enabled'] == true &&
          status['granted'] == true &&
          status['paused'] != true;
      if (!available) {
        setState(() {
          _loading = false;
          _disabled = true;
          _result = null;
        });
        return;
      }
      final dateKey = _dateKey(widget.date);
      final result = await widget.service.query(
        range: 'custom',
        start: dateKey,
        end: dateKey,
        groupBy: 'hour',
        limit: 24,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _disabled = false;
        _result = result;
      });
    } on AppUsageException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _disabled = false;
        _result = null;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _disabled = false;
        _result = null;
        _error = '使用记录读取失败';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final inset = todaySectionInset(box.maxWidth);
        return Material(
          key: const Key('today-usage-card'),
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              inset,
              AppMetrics.spaceMd,
              inset,
              AppMetrics.spaceMd,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          '屏幕使用 · ${widget.date.month}月${widget.date.day}日',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                    ),
                    if (widget.onOpen != null)
                      TextButton(
                        key: const Key('today-usage-open'),
                        onPressed: widget.onOpen,
                        style: TextButton.styleFrom(
                          textStyle: theme.textTheme.labelSmall,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppMetrics.spaceSm,
                          ),
                        ),
                        child: const Text('详情'),
                      ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                ..._body(context),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) return [_hint('正在读取使用记录…')];
    if (_error != null) {
      return [
        Row(
          children: [
            Expanded(child: _hint(_error!)),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      ];
    }
    if (_disabled) return [_hint('开启应用感知后可查看亮屏与应用前台')];
    final result = _result;
    if (result == null || !result.hasData) {
      return [_hint('这一天还没有使用记录')];
    }
    final off = result.screenOffSeconds;
    return [
      Text(
        '亮屏 ${_duration(result.screenOnSeconds)} · '
        '应用前台 ${_duration(result.totalSeconds)}'
        '${off == null ? '' : ' · 关闭 ${_duration(off)}'}',
        key: const Key('today-usage-total'),
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: AppMetrics.spaceMd),
      SizedBox(
        key: const Key('today-usage-chart'),
        child: _HourlyUsageBars(
          items: result.items,
          screenOnByHour: result.screenOnByHour ?? const <int>[],
        ),
      ),
      if (result.screenCoverage != AppUsageScreenCoverage.full)
        Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
          child: _hint(
            result.screenCoverage == AppUsageScreenCoverage.missing
                ? '没有亮屏记录，应用前台按原始采集'
                : '部分时段缺少亮屏记录，应用前台已裁剪',
          ),
        ),
    ];
  }

  Widget _hint(String message) => Text(
    message,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.appColors.textSecondary),
  );
}

/// 24 小时应用使用柱；没有记录的小时保留浅色轨道，图表不虚构时长。
class _HourlyUsageBars extends StatelessWidget {
  const _HourlyUsageBars({
    required this.items,
    required this.screenOnByHour,
  });

  final List<AppUsageItem> items;
  final List<int> screenOnByHour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seconds = List<int>.filled(24, 0);
    for (final item in items) {
      final hour = item.hour;
      if (hour != null && hour >= 0 && hour < 24) {
        seconds[hour] = item.seconds;
      }
    }
    final maximum = seconds.fold<int>(1, math.max);
    final screenMaximum = 3600;
    return Semantics(
      label: '24 小时应用使用分布',
      container: true,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 88,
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
                            Container(
                              height: hour < screenOnByHour.length
                                  ? math.max(
                                      0,
                                      screenOnByHour[hour] /
                                          screenMaximum *
                                          88,
                                    )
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
                            Container(
                              height: math.max(2, seconds[hour] / maximum * 84),
                              decoration: BoxDecoration(
                                color: seconds[hour] == 0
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final hour in [0, 6, 12, 18, 23])
                  Text(
                    '${hour.toString().padLeft(2, '0')}:00',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String _duration(int seconds) {
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours > 0) return '$hours 小时 $rest 分钟';
  return '$minutes 分钟';
}
