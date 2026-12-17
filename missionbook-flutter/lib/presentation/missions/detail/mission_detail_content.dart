import '../../../domain/calendar_date.dart';
import 'package:flutter/material.dart';
import '../../widgets/app_chrome.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../shared/mission_execution_display.dart';
import '../../widgets/app_expansion.dart';

class MissionDetailContent extends StatelessWidget {
  const MissionDetailContent({
    super.key,
    required this.detail, // 页面查询得到的完整任务详情。
    required this.actionFeedback, // 页面准备好的执行反馈区域。
    required this.footer, // 页面决定当前允许显示哪些操作。
    required this.isCancelling, // 取消期间显示等待提示。
    this.cancelError, // 页面取消失败后的提示文字。
    this.materialSection,
    this.analysisSection, // 页面确认已结束后传入的任务评价区。
  });

  final MissionDetail detail;
  final Widget actionFeedback;
  final Widget? footer;
  final bool isCancelling;
  final String? cancelError;
  final Widget? materialSection;
  final Widget? analysisSection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mission = detail.mission;
    final plan = detail.executionPlan;
    final cancelledAt = mission.cancelledAt;
    final showMaterialRequirements =
        mission.verificationPolicy != VerificationPolicy.selfReport ||
        _hasText(plan.verificationCriteria);
    final showNotes = _hasText(plan.notes);
    final showDescription = _hasText(mission.description);
    final showWhy = _hasText(mission.why);
    final showActions =
        plan.steps.isNotEmpty || plan.objective.trim() != mission.title.trim();
    // 网格只放四张完整分区卡：宽屏两行两列（任务说明|为什么做、行动方案|补充说明），
    // 窄屏按此顺序单列。材料/评价等附属区块整宽放到网格之后，避免被挤进半宽列。
    final sectionGrid = <Widget>[
      if (showDescription)
        _DetailSection(title: '任务说明', child: Text(mission.description!)),
      if (showWhy) _WhySection(why: mission.why!),
      if (showActions)
        _DetailSection(
          title: '行动方案',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                plan.objective,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
              if (plan.steps.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceXl),
                for (var index = 0; index < plan.steps.length; index++)
                  _ActionStep(
                    number: index + 1,
                    text: plan.steps[index],
                    last: index == plan.steps.length - 1,
                  ),
              ],
            ],
          ),
        ),
      if (showNotes)
        _DetailSection(title: '补充说明', child: Text(plan.notes!)),
    ];
    final supplementarySections = <Widget>[
      if (showMaterialRequirements) _MaterialRequirementsCard(detail: detail),
      ?materialSection,
      ?analysisSection,
    ];

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          // 与执行/报告/记录页同宽，宽屏由 MissionSectionGrid 自适应多列。
          maxWidth: pageContentMaxWidth(context, AppLayout.formMaxWidth),
        ),
        child: SelectionArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                Expanded(
                  child: ListView(
                    key: const Key('mission-detail-list'),
                    padding: materialSection != null && footer != null
                        ? AppLayout.pagePadding(
                            context,
                          ).copyWith(bottom: AppMetrics.spaceXs)
                        : AppLayout.pagePadding(context),
                    children: [
                      if (detail.ownershipInfo == null)
                        Text(
                          '独立任务',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: context.appColors.textSecondary,
                          ),
                        ),
                      const SizedBox(height: AppMetrics.spaceMd),
                      MissionHeading(detail: detail),
                      const SizedBox(height: AppMetrics.sectionGap),
                      _ScheduleCard(schedule: detail.schedule),
                      const SizedBox(height: AppMetrics.sectionGap),
                      if (_hasText(mission.location))
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppMetrics.sectionGap,
                          ),
                          child: _DetailSection(
                            title: '地点',
                            child: Text(mission.location!),
                          ),
                        ),
                      if (cancelledAt != null)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppMetrics.sectionGap,
                          ),
                          child: Text(
                            '没有执行记录',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      if (cancelledAt != null)
                        _DetailSection(
                          title: '取消时间',
                          child: Text(
                            _localTimeLabel(
                              cancelledAt,
                              detail.schedule.timeZone,
                            ),
                          ),
                        ),
                      actionFeedback,
                      if (isCancelling)
                        const Padding(
                          padding: EdgeInsets.only(bottom: AppMetrics.spaceLg),
                          child: Text('正在取消…'),
                        ),
                      if (cancelError != null)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppMetrics.spaceLg,
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              cancelError!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: context.appColors.error,
                              ),
                            ),
                          ),
                        ),
                      if (sectionGrid.isNotEmpty)
                        MissionSectionGrid(
                          key: const Key('mission-detail-sections'),
                          children: sectionGrid,
                        ),
                      // 附属区块整宽排在网格之后，保持「行动方案→材料→评价」的业务顺序。
                      for (
                        var index = 0;
                        index < supplementarySections.length;
                        index++
                      ) ...[
                        if (sectionGrid.isNotEmpty || index > 0)
                          const SizedBox(height: AppMetrics.sectionGap),
                        supplementarySections[index],
                      ],
                    ],
                  ),
                ),
                if (footer != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * .5,
                    ),
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        SafeArea(
                          top: false,
                          child: PageFooterBar(
                            // 外层 ConstrainedBox 已与正文同宽，页脚不再二次限宽。
                            maxContentWidth: double.infinity,
                            topPadding: materialSection != null
                                ? AppMetrics.spaceXs
                                : AppMetrics.spaceSm,
                            child: footer!,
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

// 步骤圆点和连线只表达顺序，不能解释为已完成状态。
class _ActionStep extends StatelessWidget {
  const _ActionStep({
    required this.number,
    required this.text,
    required this.last,
  });
  final int number;
  final String text;
  final bool last;
  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 32,
          child: Column(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.appColors.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$number',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: AppMetrics.strokeThin,
                    color: context.appColors.hairline,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: AppMetrics.spaceXl),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(
              top: AppMetrics.spaceXs,
              bottom: last ? 0 : AppMetrics.spaceMd,
            ),
            child: Text(text, style: Theme.of(context).textTheme.titleSmall),
          ),
        ),
      ],
    ),
  );
}

class _MaterialRequirementsCard extends StatelessWidget {
  const _MaterialRequirementsCard({required this.detail});
  final MissionDetail detail;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final policy = detail.mission.verificationPolicy;
    final label = switch (policy) {
      VerificationPolicy.selfReport => '用户自报',
      VerificationPolicy.optionalEvidence => '报告完成后可选',
      VerificationPolicy.requiredEvidence => '报告完成后必交',
    };
    final criteria = detail.executionPlan.verificationCriteria;
    final deadline = detail.schedule.evidenceDeadlineAt;
    return Container(
      key: const Key('mission-material-card'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceXl,
        vertical: AppMetrics.spaceLg,
      ),
      decoration: BoxDecoration(
        color: context.appColors.primarySoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: AppMetrics.spaceMd),
            child: Icon(
              Icons.attach_file_rounded,
              size: AppMetrics.iconLg,
              color: context.appColors.primary,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceLg),
          Expanded(
            child: AppExpansionTile(
              insetHeader: false,
              headerPadding: const EdgeInsets.symmetric(
                vertical: AppMetrics.spaceXs,
              ),
              childrenPadding: const EdgeInsets.only(
                bottom: AppMetrics.spaceXs,
              ),
              initiallyExpanded: true,
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              title: Wrap(
                spacing: AppMetrics.spaceMd,
                runSpacing: AppMetrics.spaceSm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('材料要求', style: theme.textTheme.titleMedium),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceMd,
                      vertical: AppMetrics.spaceXs,
                    ),
                    decoration: BoxDecoration(
                      color: context.appColors.accent.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
                    ),
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: context.appColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              children: [
                if (_hasText(criteria))
                  Text(
                    criteria!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  )
                else if (policy == VerificationPolicy.selfReport)
                  Text(
                    '报告完成即可结束，无需提交材料',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                if (policy == VerificationPolicy.requiredEvidence &&
                    deadline != null) ...[
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
                    child: Divider(
                      height: 1,
                      color: context.appColors.hairline,
                    ),
                  ),
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceXs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        Icons.access_time,
                        size: AppMetrics.iconMd,
                        color: context.appColors.textSecondary,
                      ),
                      Text(
                        '截止',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                      Text(
                        _localTimeLabel(deadline, detail.schedule.timeZone),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.bodyMedium,
            child: child,
          ),
        ],
      ),
    );
  }
}

/// 「为什么做」也使用标准分区卡；展开行放进卡片内，与其余分区视觉一致。
class _WhySection extends StatelessWidget {
  const _WhySection({required this.why});

  final String why;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSectionCard(
      child: AppExpansionTile(
        insetHeader: false,
        headerPadding: const EdgeInsets.symmetric(
          vertical: AppMetrics.spaceXs,
        ),
        childrenPadding: const EdgeInsets.only(bottom: AppMetrics.spaceXl),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: Text('为什么做', style: theme.textTheme.titleMedium),
        children: [
          Text(why, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

bool _hasText(String? text) => text != null && text.trim().isNotEmpty;

String _localTimeLabel(DateTime instant, String timeZone) {
  final local = tz.TZDateTime.from(instant, tz.getLocation(timeZone));
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${calendarDate(local)} ${twoDigits(local.hour)}:${twoDigits(local.minute)}';
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedule});

  final MissionScheduleRevision schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = _ScheduleFact(
      icon: Icons.calendar_today_outlined,
      label: schedule.timePolicy == TimePolicy.fixed ? '固定时间' : '自选时间',
      value: _scheduleTimeLabel(schedule),
    );
    final duration = _ScheduleFact(
      icon: Icons.access_time,
      label: '计划',
      value: '${schedule.plannedDurationMinutes} 分',
    );

    return AppSectionCard(
      key: const Key('mission-schedule-card'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(18) / 18;
          final stacked = constraints.maxWidth < 280 * textScale;
          final divider = ColoredBox(
            color: theme.colorScheme.onSecondaryContainer.withValues(
              alpha: 0.2,
            ),
            child: SizedBox(width: stacked ? double.infinity : 1, height: 1),
          );
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                time,
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppMetrics.spaceLg,
                  ),
                  child: divider,
                ),
                duration,
              ],
            );
          }

          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: time),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceMd,
                  ),
                  child: divider,
                ),
                Expanded(child: duration),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ScheduleFact extends StatelessWidget {
  const _ScheduleFact({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSecondaryContainer;
    return Row(
      children: [
        ExcludeSemantics(
          child: Icon(icon, size: AppMetrics.iconLg, color: foreground),
        ),
        const SizedBox(width: AppMetrics.spaceMd),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _scheduleTimeLabel(MissionScheduleRevision schedule) {
  final fixedStartAt = schedule.fixedStartAt;
  if (schedule.timePolicy == TimePolicy.fixed && fixedStartAt != null) {
    // 固定时刻先转成记录的时区，再取月日和时分，不能使用设备本地时间。
    final local = tz.TZDateTime.from(
      fixedStartAt,
      tz.getLocation(schedule.timeZone),
    );
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.month}月${local.day}日 $hour:$minute';
  }
  final parts = schedule.scheduledDate.split('-');
  return '${int.parse(parts[1])}月${int.parse(parts[2])}日';
}
