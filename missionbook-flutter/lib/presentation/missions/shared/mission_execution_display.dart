import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../application/notifications/proactive_notifications.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../../application/usage/app_usage_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/app_usage.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../assistant/entry/assistant_scope.dart';
import '../../widgets/adaptive_columns.dart';
import 'mission_display_widgets.dart';
import '../../widgets/app_chrome.dart';

String executionDuration(Duration duration) {
  final seconds = math.max(0, duration.inSeconds);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}

/// 一小时内用 分:秒，超过一小时保留小时；计时值来自事实，不按重绘次数累加。
String focusDuration(Duration duration) => duration.inHours > 0
    ? executionDuration(duration)
    : executionDuration(duration).substring(3);

String missionLocalTime(
  DateTime time,
  String timeZone, {
  bool includeDate = true,
}) {
  final local = tz.TZDateTime.from(time, tz.getLocation(timeZone));
  String two(int value) => value.toString().padLeft(2, '0');
  final clock = '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  return includeDate
      ? '${local.year}年${local.month}月${local.day}日 $clock'
      : clock;
}

/// 三页共用任务身份的字号与真实阶段。没有目标归属就不伪造面包屑。
class MissionHeading extends StatelessWidget {
  const MissionHeading({
    super.key,
    required this.detail,
    this.showPhase = true,
  });
  final MissionDetail detail;
  final bool showPhase;

  @override
  Widget build(BuildContext context) {
    final title = Semantics(
      header: true,
      child: Text(
        detail.mission.title,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
    );
    final badge = Container(
      key: const Key('mission-phase'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      decoration: BoxDecoration(
        color: detail.phase == MissionPhase.running
            ? context.appColors.accent
            : context.appColors.primarySoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
      ),
      child: Text(
        phaseLabel(detail.phase, schedule: detail.schedule),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: detail.phase == MissionPhase.running
              ? context.appColors.onAccent
              : context.appColors.textPrimary,
        ),
      ),
    );
    // 标题先占自然宽度；放不下阶段徽标时徽标换到下一行，避免只剩一个字被挤到第二行。
    final heading = !showPhase
        ? title
        : Wrap(
            spacing: AppMetrics.spaceLg,
            runSpacing: AppMetrics.spaceMd,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [title, badge],
          );
    if (detail.ownershipInfo == null) return heading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          detail.ownershipInfo!.label,
          key: const Key('mission-ownership-path'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        heading,
      ],
    );
  }
}

/// 正文滚动、操作固定在安全区域内；键盘和大字体下正文仍可到达。
class MissionPageBody extends StatelessWidget {
  const MissionPageBody({
    super.key,
    required this.children,
    this.listKey,
    this.centerWhenShort = false,
  });
  final List<Widget> children;
  final Key? listKey;
  final bool centerWhenShort;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // 任务工作区（执行/报告/记录）与顶栏同宽并整体居中，宽屏不再铺满整个窗口。
            maxWidth: AppLayout.formMaxWidth,
          ),
          child: LayoutBuilder(
            builder: (context, bodyConstraints) {
              final padding = AppLayout.pagePadding(context);
              final content = centerWhenShort
                  ? [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight:
                              (bodyConstraints.maxHeight - padding.vertical)
                                  .clamp(0.0, double.infinity),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: children,
                        ),
                      ),
                    ]
                  : children;
              return ListView(
                key: listKey,
                padding: padding,
                children: content,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 任务页共用的自适应业务分区；同一组件实例在宽窄屏间迁移，保留输入与展开状态。
class MissionSectionGrid extends StatelessWidget {
  const MissionSectionGrid({
    super.key,
    required this.children,
    this.flow = AdaptiveColumnsFlow.rows,
  });

  final List<Widget> children;
  final AdaptiveColumnsFlow flow;

  @override
  Widget build(BuildContext context) => AdaptiveColumns(
    minColumnWidth: 360,
    maxColumns: 2,
    flow: flow,
    children: children,
  );
}

class MissionActionFeedback extends StatelessWidget {
  const MissionActionFeedback({
    super.key,
    required this.controller,
    required this.onRefresh,
    required this.onSubmit,
  });
  final MissionActionController controller;
  final VoidCallback onRefresh;
  final ValueChanged<ExecutionCommand> onSubmit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (controller.error != null) ...[
        const SizedBox(height: AppMetrics.spaceLg),
        Semantics(
          liveRegion: true,
          child: Text(
            controller.error!,
            style: TextStyle(color: context.appColors.error),
          ),
        ),
        Wrap(
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceSm,
          children: [
            if (controller.pending case final pending?)
              FilledButton(
                key: const Key('execution-retry'),
                onPressed: controller.busy ? null : () => onSubmit(pending),
                child: const Text('重试原操作'),
              ),
            TextButton(
              onPressed: controller.busy ? null : onRefresh,
              child: const Text('刷新状态（保留输入）'),
            ),
          ],
        ),
      ],
      if (controller.conflict != null) ...[
        Text('正在执行：${controller.conflict!.mission.title}'),
        OutlinedButton(
          onPressed: controller.busy
              ? null
              : () {
                  final other = controller.conflict;
                  if (other != null) {
                    onSubmit(
                      controller.service.prepareExecution(
                        detail: other,
                        type: ExecutionEventType.pause,
                      ),
                    );
                  }
                },
          child: const Text('先暂停此任务'),
        ),
      ],
      if (controller.busy)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
          child: Text('正在保存，请稍候…'),
        ),
    ],
  );
}

/// 事件明细仅展示已保存的事实，时间按任务排期时区显示，包含跨日日期。
/// 每个实际执行段附带本机应用使用摘要；只读本机日志，不写入任务事实。
class MissionEventTimeline extends StatefulWidget {
  const MissionEventTimeline({super.key, required this.detail, this.usage});

  final MissionDetail detail;
  final AppUsageService? usage;

  @override
  State<MissionEventTimeline> createState() => _MissionEventTimelineState();
}

class _MissionEventTimelineState extends State<MissionEventTimeline> {
  AppUsageService? _usage;
  List<ExecutionAppUsage>? _segments;
  String? _usageError;
  bool _loading = true;
  int _generation = 0;
  final _expanded = <String>{};
  ProactivePreferencesStore? _preferences;
  StreamSubscription<void>? _preferencesChanges;

  @override
  void initState() {
    super.initState();
    ObservationController.instance.addListener(_observationChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AssistantScope.maybeOf(context);
    final usage = widget.usage ?? scope?.usage;
    final preferences = widget.usage == null
        ? scope?.controller.proactivePolicy?.preferences
        : null;
    var changed = false;
    if (!identical(usage, _usage)) {
      _usage = usage;
      changed = true;
    }
    if (!identical(preferences, _preferences)) {
      unawaited(_preferencesChanges?.cancel());
      _preferences = preferences;
      _preferencesChanges = preferences?.changes.listen((_) {
        if (mounted) setState(() {});
      });
    }
    if (changed) unawaited(_load());
  }

  @override
  void didUpdateWidget(MissionEventTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.detail.events.map((event) => event.id).join(',');
    final after = widget.detail.events.map((event) => event.id).join(',');
    if (oldWidget.detail.mission.id != widget.detail.mission.id ||
        oldWidget.detail.schedule.timePolicy !=
            widget.detail.schedule.timePolicy ||
        before != after) {
      _segments = null;
      unawaited(_load());
    }
  }

  void _observationChanged() {
    if (mounted) unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final usage = _usage;
    if (usage == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _segments = const [];
          _usageError = null;
        });
      }
      return;
    }
    try {
      final result = await usage.executionUsage(widget.detail);
      if (!mounted || generation != _generation) return;
      setState(() {
        _segments = result;
        _usageError = null;
        _loading = false;
      });
    } on AppUsageException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _segments = const [];
        _usageError = error.message;
        _loading = false;
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() {
        _segments = const [];
        _usageError = '本机应用使用记录读取失败';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    ObservationController.instance.removeListener(_observationChanged);
    unawaited(_preferencesChanges?.cancel());
    super.dispose();
  }

  String _clock(DateTime time) => missionLocalTime(
    time,
    widget.detail.schedule.timeZone,
    includeDate: false,
  ).substring(0, 5);

  String _range(DateTime start, DateTime end) {
    final left = missionLocalTime(start, widget.detail.schedule.timeZone);
    final right = _clock(end);
    return '$left–$right';
  }

  String _shortDuration(int seconds) {
    if (seconds <= 0) return '0 分钟';
    if (seconds < 60) return '$seconds 秒';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '$minutes 分钟';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分钟';
  }

  Widget _eventRow(BuildContext context, ExecutionEvent event) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(switch (event.type) {
          ExecutionEventType.start => Icons.play_circle_outline,
          ExecutionEventType.pause => Icons.pause_circle_outline,
          ExecutionEventType.resume => Icons.play_circle_outline,
          ExecutionEventType.extend => Icons.more_time,
          ExecutionEventType.end => Icons.stop_circle_outlined,
          ExecutionEventType.stop => Icons.timer_off_outlined,
        }, color: context.appColors.primary),
        const SizedBox(width: AppMetrics.spaceLg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(switch (event.type) {
                ExecutionEventType.start => '开始执行',
                ExecutionEventType.pause => '暂停执行',
                ExecutionEventType.stop => '到点停止计时',
                ExecutionEventType.resume => '继续执行',
                ExecutionEventType.extend =>
                  '增加 ${event.grantedDurationMinutes} 分钟',
                ExecutionEventType.end =>
                  event.isRetrospective
                      ? (widget.detail.endReportedCompleted ? '补记已完成' : '补记未完成')
                      : widget.detail.events.any(
                          (e) => e.type == ExecutionEventType.stop,
                        )
                      ? '确认完成情况'
                      : '结束执行',
              }, style: Theme.of(context).textTheme.titleSmall),
              Text(
                event.isRetrospective
                    ? '原计划 ${widget.detail.schedule.scheduledDate} · ${missionLocalTime(event.occurredAt, widget.detail.schedule.timeZone)} 补记'
                    : missionLocalTime(
                        event.occurredAt,
                        widget.detail.schedule.timeZone,
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (event.reason?.trim().isNotEmpty == true) Text(event.reason!),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _usageSection(BuildContext context, ExecutionAppUsage segment) {
    final expanded = _expanded.contains(segment.eventId);
    final theme = Theme.of(context);
    final usage = segment.usage;
    final apps = _aggregateApps(usage);
    final totalSeconds = usage.totalSeconds;
    final exempt = _preferences?.value.exemptApps ?? const <String, String>{};
    final estimated = segment.estimated;
    final emptyNote = _usageError != null
        ? _usageError!
        : !usage.hasData
        ? '暂无本机应用使用记录'
        : apps.isEmpty
        ? '本段没有其他应用使用记录'
        : null;
    return Padding(
      padding: const EdgeInsets.only(left: 40, bottom: AppMetrics.spaceLg),
      child: AppSectionCard(
        key: ValueKey('execution-usage-${segment.eventId}'),
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          side: BorderSide(color: context.appColors.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
              onTap: apps.isEmpty
                  ? null
                  : () => setState(() {
                      if (expanded) {
                        _expanded.remove(segment.eventId);
                      } else {
                        _expanded.add(segment.eventId);
                      }
                    }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceMd,
                  vertical: AppMetrics.spaceSm,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.apps_rounded,
                      size: AppMetrics.iconSm,
                      color: context.appColors.primary,
                    ),
                    const SizedBox(width: AppMetrics.spaceSm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('本机应用使用', style: theme.textTheme.titleSmall),
                          if (emptyNote != null)
                            Text(
                              emptyNote,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: context.appColors.textSecondary,
                              ),
                            )
                          else if (estimated)
                            Text(
                              '估算：缺少本机真实开始时刻，按既有执行区间统计',
                              key: ValueKey(
                                'execution-usage-estimated-${segment.eventId}',
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: context.appColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (apps.isNotEmpty) ...[
                      Text(
                        _shortDuration(totalSeconds),
                        key: ValueKey(
                          'execution-usage-total-${segment.eventId}',
                        ),
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(width: AppMetrics.spaceXs),
                      Icon(
                        expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: AppMetrics.iconSm,
                        color: context.appColors.textSecondary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (expanded && apps.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.spaceMd,
                  0,
                  AppMetrics.spaceMd,
                  AppMetrics.spaceMd,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(height: 1),
                    for (final app in apps)
                      Padding(
                        padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            InkWell(
                              key: ValueKey(
                                'execution-usage-app-${segment.eventId}-${app.key}',
                              ),
                              borderRadius: BorderRadius.circular(
                                AppMetrics.radiusSm,
                              ),
                              onTap: _preferences == null
                                  ? null
                                  : () =>
                                        _toggleUsageExempt(app.key, app.label),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      app.label,
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ),
                                  if (_preferences != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: AppMetrics.spaceSm,
                                      ),
                                      child: Text(
                                        exempt.containsKey(app.key)
                                            ? '免提醒'
                                            : '设为免提醒',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: exempt.containsKey(app.key)
                                                  ? context.appColors.primary
                                                  : context
                                                        .appColors
                                                        .textSecondary,
                                            ),
                                      ),
                                    ),
                                  Text(
                                    _shortDuration(app.seconds),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            for (final interval in app.intervals)
                              Text(
                                _range(interval.start, interval.end),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: context.appColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleUsageExempt(String key, String label) async {
    final store = _preferences;
    if (store == null) return;
    final current = store.value;
    final next = Map<String, String>.of(current.exemptApps);
    if (next.containsKey(key)) {
      next.remove(key);
    } else {
      next[key] = label;
    }
    try {
      await store.save(current.copyWith(exemptApps: next));
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('免提醒设置未保存，请重试')));
      }
    }
  }

  List<_ExecutionAppAggregate> _aggregateApps(AppUsageResult usage) {
    final grouped = <String, _ExecutionAppAggregate>{};
    for (final item in usage.items) {
      if (item.start == null || item.end == null) continue;
      final aggregate = grouped.putIfAbsent(
        item.key,
        () => _ExecutionAppAggregate(item.key, item.label),
      );
      aggregate.seconds += item.seconds;
      aggregate.intervals.add((start: item.start!, end: item.end!));
    }
    final apps = grouped.values.toList()
      ..sort((a, b) => b.seconds.compareTo(a.seconds));
    for (final app in apps) {
      app.intervals.sort((a, b) => a.start.compareTo(b.start));
    }
    return apps;
  }

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      Text('本次时间线', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: AppMetrics.spaceLg),
    ];
    if (_usageError case final error?) {
      children.add(
        Padding(
          key: const Key('execution-usage-error'),
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
          child: Text(
            error,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
      );
    } else if (_segments != null &&
        _segments!.isEmpty &&
        _usage != null &&
        widget.detail.events.any((event) => event.isRetrospective)) {
      children.add(
        Padding(
          key: const Key('execution-usage-retrospective'),
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
          child: Text(
            '该任务为补记记录，暂无本机应用使用明细',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
      );
    }
    final segments = {
      for (final segment in _segments ?? const <ExecutionAppUsage>[])
        segment.eventId: segment,
    };
    for (final event in widget.detail.events) {
      children.add(_eventRow(context, event));
      if ((event.type == ExecutionEventType.start ||
              event.type == ExecutionEventType.resume) &&
          !event.isRetrospective) {
        final segment = segments[event.id];
        if (segment != null) {
          children.add(_usageSection(context, segment));
        }
      }
    }
    if (_loading && _segments == null && _usage != null) {
      children.add(
        const Padding(
          padding: EdgeInsets.only(bottom: AppMetrics.spaceLg),
          child: LinearProgressIndicator(),
        ),
      );
    }
    return Column(
      key: const Key('execution-events'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _ExecutionAppAggregate {
  _ExecutionAppAggregate(this.key, this.label);

  final String key, label;
  int seconds = 0;
  final intervals = <({DateTime start, DateTime end})>[];
}
