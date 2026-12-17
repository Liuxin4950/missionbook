import 'package:flutter/material.dart';

import '../../application/usage/app_usage_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/app_usage.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/usage_chart.dart';
import 'schedule_section.dart' show todaySectionInset;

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
  late Future<AppUsageResult?> _usage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(covariant TodayUsageCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        !DateUtils.isSameDay(oldWidget.date, widget.date)) {
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _load() {
    final usage = widget.service.daily(widget.date);
    setState(() {
      _usage = usage;
    });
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
                      AppInteractiveSurface(
                        key: const Key('today-usage-open'),
                        onTap: widget.onOpen!,
                        minHeight: 32,
                        child: Text(
                          '详情',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                FutureBuilder(
                  future: _usage,
                  builder: (context, snapshot) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _body(context, snapshot),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _body(
    BuildContext context,
    AsyncSnapshot<AppUsageResult?> snapshot,
  ) {
    final theme = Theme.of(context);
    if (snapshot.connectionState != ConnectionState.done) {
      return [_hint('正在读取使用记录…')];
    }
    final error = snapshot.error;
    if (error != null) {
      return [
        Row(
          children: [
            Expanded(
              child: _hint(
                error is AppUsageException ? error.message : '使用记录读取失败',
              ),
            ),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      ];
    }
    final result = snapshot.data;
    if (result == null) return [_hint('开启应用感知后可查看亮屏与应用前台')];
    if (!result.hasData) {
      return [_hint('这一天还没有使用记录')];
    }
    final off = result.screenOffSeconds;
    return [
      Text(
        '亮屏 ${usageDuration(result.screenOnSeconds)} · '
        '应用前台 ${usageDuration(result.totalSeconds)}'
        '${off == null ? '' : ' · 关闭 ${usageDuration(off)}'}',
        key: const Key('today-usage-total'),
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: AppMetrics.spaceMd),
      SizedBox(
        key: const Key('today-usage-chart'),
        child: UsageChart(result, height: 88),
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
