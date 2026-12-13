import 'package:flutter/material.dart';
import '../../widgets/app_chrome.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../shared/mission_execution_display.dart';
import '../../widgets/app_expansion.dart';

/// 详情正文和底部操作布局；只展示页面传入的事实与操作反馈。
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

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: pageContentMaxWidth(context, AppLayout.maxPageWidth),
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
                      // 路径名称来自详情查询；没有归属时真实显示独立任务。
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
                        _DetailSection(
                          title: '地点',
                          child: Text(mission.location!),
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
                      // 这里只展示动作提交反馈；计时、报告和结果由各自页面承担。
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
                      if (_hasText(mission.description))
                        _DetailSection(
                          title: '任务说明',
                          child: Text(mission.description!),
                        ),
                      if (_hasText(mission.why)) ...[
                        Column(
                          children: [
                            AppExpansionTile(
                              childrenPadding: const EdgeInsets.only(
                                top: AppMetrics.spaceSm,
                                bottom: AppMetrics.spaceXl,
                              ),
                              expandedCrossAxisAlignment:
                                  CrossAxisAlignment.stretch,
                              title: Text(
                                '为什么做',
                                style: theme.textTheme.titleMedium,
                              ),
                              children: [
                                Text(
                                  mission.why!,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                            const Divider(height: 1),
                          ],
                        ),
                        const SizedBox(height: AppMetrics.sectionGap),
                      ],
                      if (plan.steps.isNotEmpty ||
                          plan.objective.trim() != mission.title.trim())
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
                                for (
                                  var index = 0;
                                  index < plan.steps.length;
                                  index++
                                )
                                  _ActionStep(
                                    number: index + 1,
                                    text: plan.steps[index],
                                    last: index == plan.steps.length - 1,
                                  ),
                              ],
                            ],
                          ),
                        ),
                      if (showMaterialRequirements) ...[
                        Divider(height: 1, color: context.appColors.hairline),
                        const SizedBox(height: AppMetrics.spaceXl),
                        _MaterialRequirementsCard(detail: detail),
                      ],
                      if (materialSection != null) ...[
                        if (showMaterialRequirements)
                          const SizedBox(height: AppMetrics.sectionGap),
                        materialSection!,
                      ],
                      if (analysisSection != null) ...[
                        const SizedBox(height: AppMetrics.sectionGap),
                        analysisSection!,
                      ],
                      if (showNotes) ...[
                        if (showMaterialRequirements ||
                            materialSection != null ||
                            analysisSection != null)
                          const SizedBox(height: AppMetrics.sectionGap),
                        _DetailSection(title: '补充说明', child: Text(plan.notes!)),
                      ],
                    ],
                  ),
                ),
                // 主按钮在滚动区外，始终可见。
                // 小窗或大字时底栏限高并可滚动，避免挤爆正文。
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
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.sectionGap),
      child: AppSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodyMedium,
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

// 空白可选文字也不显示空标题；! 的使用位置均已由此判断检查过非空。
bool _hasText(String? text) => text != null && text.trim().isNotEmpty;

String _localTimeLabel(DateTime instant, String timeZone) {
  // instant 是数据库还原的 UTC 时刻；使用记录的时区，不用设备的 toLocal()。
  final local = tz.TZDateTime.from(instant, tz.getLocation(timeZone));
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-'
      '${twoDigits(local.month)}-${twoDigits(local.day)} '
      '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
}

/// 展示排期日期、固定时刻和计划时长；只读数据，不发起查询。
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
          // constraints 是卡内可用宽度；系统放大文字后也需要更多横向空间。
          // 普通手机左右并排，窄屏/大字体才上下排列，不压缩字号或截掉时间。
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

          // IntrinsicHeight 让分隔线跟随实际文字高度，卡片不设置固定高度。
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

// 每栏接收上面根据真实排期准备的图标、标签与数值，统一文字层级。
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
        // 图标是文字的视觉提示，不单独重复朗读。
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
  // 自选日期是经过业务入口校验的 YYYY-MM-DD 日历值，不转换时区。
  final parts = schedule.scheduledDate.split('-');
  return '${int.parse(parts[1])}月${int.parse(parts[2])}日';
}
