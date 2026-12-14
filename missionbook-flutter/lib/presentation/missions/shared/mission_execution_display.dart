import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_chrome.dart';
import 'mission_display_widgets.dart';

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
    this.footer,
    this.listKey,
    this.centerWhenShort = false,
  });
  final List<Widget> children;
  final Widget? footer;
  final Key? listKey;
  final bool centerWhenShort;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, AppLayout.maxPageWidth),
          ),
          child: LayoutBuilder(
            builder: (context, available) => Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bodyConstraints) {
                      final padding = AppLayout.pagePadding(context);
                      final content = centerWhenShort
                          ? [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight:
                                      (bodyConstraints.maxHeight -
                                              padding.vertical)
                                          .clamp(0.0, double.infinity),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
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
                if (footer != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: available.maxHeight * .5,
                    ),
                    child: SingleChildScrollView(
                      child: PageFooterBar(child: footer!),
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
class MissionEventTimeline extends StatelessWidget {
  const MissionEventTimeline({super.key, required this.detail});
  final MissionDetail detail;
  @override
  Widget build(BuildContext context) => Column(
    key: const Key('execution-events'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('本次时间线', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: AppMetrics.spaceLg),
      for (final event in detail.events)
        Padding(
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
                            ? (detail.endReportedCompleted ? '补记已完成' : '补记未完成')
                            : detail.events.any(
                                (e) => e.type == ExecutionEventType.stop,
                              )
                            ? '确认完成情况'
                            : '结束执行',
                    }, style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      event.isRetrospective
                          ? '原计划 ${detail.schedule.scheduledDate} · ${missionLocalTime(event.occurredAt, detail.schedule.timeZone)} 补记'
                          : missionLocalTime(
                              event.occurredAt,
                              detail.schedule.timeZone,
                            ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (event.reason?.trim().isNotEmpty == true)
                      Text(event.reason!),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
