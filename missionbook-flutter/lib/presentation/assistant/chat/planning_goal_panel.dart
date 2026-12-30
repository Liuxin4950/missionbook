import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_sheets.dart';

/// 解析规划输入框里的 `/goal` 或 `/目标` 指令；不匹配返回 null。
class PlanningGoalCommand {
  const PlanningGoalCommand(this.objective);

  final String objective;
}

PlanningGoalCommand? parsePlanningGoalCommand(String raw) {
  final match = RegExp(
    r'^\s*/(?:goal|目标)(?:\s+([\s\S]*))?$',
    caseSensitive: false,
  ).firstMatch(raw);
  if (match == null) return null;
  return PlanningGoalCommand((match.group(1) ?? '').trim());
}

/// 输入框以单个 `/` 开头且未输入空格时返回过滤词，用于呼出目标指令菜单。
String? planningSlashQuery(TextEditingValue value) {
  if (!value.composing.isCollapsed) return null;
  final match = RegExp(r'^/([^\s]*)$').firstMatch(value.text);
  if (match == null) return null;
  final query = match.group(1)!.toLowerCase();
  if ('goal'.startsWith(query) || '目标'.startsWith(query)) return query;
  return null;
}

/// 持续目标进度卡片（移动端可折叠置于输入框上方，桌面/平板可置于右侧栏展开展示）。
class PlanningGoalCard extends StatefulWidget {
  const PlanningGoalCard({
    super.key,
    required this.controller,
    required this.onEditGoal,
    this.collapsible = true,
  });

  final AssistantController controller;
  final VoidCallback onEditGoal;
  final bool collapsible;

  @override
  State<PlanningGoalCard> createState() => _PlanningGoalCardState();
}

class _PlanningGoalCardState extends State<PlanningGoalCard> {
  bool _expanded = false;
  bool _showAllVerification = false;

  @override
  Widget build(BuildContext context) {
    final goal = widget.controller.activePlanningGoal;
    if (goal == null) return const SizedBox.shrink();

    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final armed = widget.controller.activePlanningGoalArmed;
    final selfPlan = !goal.autoContinue;
    final needsRearm =
        goal.autoContinue && goal.phase == PlanningGoalPhase.active && !armed;
    final expanded = !widget.collapsible || _expanded || needsRearm;

    final (statusLabel, statusColor, statusTone) = switch (goal.phase) {
      PlanningGoalPhase.active when armed || selfPlan => (
        '进行中',
        colors.primary,
        AppBadgeTone.primary,
      ),
      PlanningGoalPhase.active => (
        '待核对恢复',
        colors.warning,
        AppBadgeTone.warning,
      ),
      PlanningGoalPhase.paused => (
        '已暂停',
        colors.textSecondary,
        AppBadgeTone.neutral,
      ),
      PlanningGoalPhase.blocked => ('受阻', colors.error, AppBadgeTone.error),
      PlanningGoalPhase.complete => (
        '已达成',
        colors.primary,
        AppBadgeTone.primary,
      ),
    };

    return Container(
      key: const Key('planning-goal-card'),
      margin: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('planning-goal-header'),
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            onTap: widget.collapsible
                ? () => setState(() => _expanded = !_expanded)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.track_changes_rounded,
                        size: AppMetrics.iconSm,
                        color: statusColor,
                      ),
                      const SizedBox(width: AppMetrics.spaceXs),
                      Text(
                        selfPlan ? '执行计划' : '持续目标',
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      AppStatusBadge(label: statusLabel, tone: statusTone),
                      const Spacer(),
                      if (!selfPlan)
                        Text(
                          '${goal.roundsStarted}/${goal.maxGoalRounds} 轮',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      if (widget.collapsible) ...[
                        const SizedBox(width: AppMetrics.spaceXs),
                        AnimatedRotation(
                          turns: expanded ? .5 : 0,
                          duration: AppMotion.resolve(context, AppMotion.quick),
                          curve: AppMotion.spatialCurveOf(context),
                          child: Icon(
                            Icons.expand_more_rounded,
                            size: AppMetrics.iconMd,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    goal.objective,
                    maxLines: expanded ? 4 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXs,
                          ),
                          child: LinearProgressIndicator(
                            value: goal.progressRatio,
                            minHeight: 6,
                          ),
                        ),
                      ),
                      if (goal.steps.isNotEmpty) ...[
                        const SizedBox(width: AppMetrics.spaceSm),
                        Text(
                          '${goal.completedStepCount}/${goal.steps.length}',
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          AppAnimatedSize(
            duration: AppMotion.quick,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, color: colors.hairline),
                      Padding(
                        padding: const EdgeInsets.all(AppMetrics.spaceMd),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (needsRearm)
                              Container(
                                margin: const EdgeInsets.only(
                                  bottom: AppMetrics.spaceSm,
                                ),
                                padding: const EdgeInsets.all(
                                  AppMetrics.spaceSm,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.warningSoft,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusSm,
                                  ),
                                ),
                                child: Text(
                                  '会话已从上次重启保留，为避免静默消耗额度已暂停自动续轮。核对进度后点击「恢复推进」。',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.warning,
                                  ),
                                ),
                              ),
                            if (goal.blockedReason case final blocked?)
                              Container(
                                margin: const EdgeInsets.only(
                                  bottom: AppMetrics.spaceSm,
                                ),
                                padding: const EdgeInsets.all(
                                  AppMetrics.spaceSm,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.errorSoft,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusSm,
                                  ),
                                ),
                                child: Text(
                                  '受阻原因：${blocked.message}',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.error,
                                  ),
                                ),
                              ),
                            if (goal.steps.isNotEmpty) ...[
                              for (final step in goal.steps)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: AppMetrics.spaceXs,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        switch (step.status) {
                                          PlanningGoalStepStatus.done =>
                                            Icons.check_circle_outline_rounded,
                                          PlanningGoalStepStatus.inProgress =>
                                            Icons.radio_button_checked_rounded,
                                          PlanningGoalStepStatus.failed =>
                                            Icons.error_outline_rounded,
                                          PlanningGoalStepStatus.pending =>
                                            Icons
                                                .radio_button_unchecked_rounded,
                                        },
                                        size: AppMetrics.iconSm,
                                        color: switch (step.status) {
                                          PlanningGoalStepStatus.done =>
                                            colors.primary,
                                          PlanningGoalStepStatus.inProgress =>
                                            colors.primary,
                                          PlanningGoalStepStatus.failed =>
                                            colors.error,
                                          PlanningGoalStepStatus.pending =>
                                            colors.textSecondary,
                                        },
                                      ),
                                      const SizedBox(width: AppMetrics.spaceXs),
                                      Expanded(
                                        child: Text(
                                          step.note == null ||
                                                  step.note!.isEmpty
                                              ? step.title
                                              : '${step.title} · ${step.note}',
                                          style: textTheme.bodySmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                            if (goal.lastVerification case final report?) ...[
                              const SizedBox(height: AppMetrics.spaceXs),
                              Container(
                                padding: const EdgeInsets.all(
                                  AppMetrics.spaceSm,
                                ),
                                decoration: BoxDecoration(
                                  color: report.passed
                                      ? colors.primarySoft
                                      : colors.warningSoft,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusSm,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      report.summary,
                                      style: textTheme.labelMedium?.copyWith(
                                        color: report.passed
                                            ? colors.primary
                                            : colors.warning,
                                      ),
                                    ),
                                    for (final item
                                        in _showAllVerification
                                            ? report.items
                                            : report.items.take(4))
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: AppMetrics.spaceXs,
                                        ),
                                        child: Text(
                                          '${item.passed ? "✓" : "✗"} ${item.criterion}：${item.evidence}',
                                          style: textTheme.bodySmall,
                                        ),
                                      ),
                                    if (report.items.length > 4)
                                      TextButton(
                                        onPressed: () => setState(
                                          () => _showAllVerification =
                                              !_showAllVerification,
                                        ),
                                        child: Text(
                                          _showAllVerification
                                              ? '收起验收明细'
                                              : '查看全部 ${report.items.length} 项验收明细',
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: AppMetrics.spaceSm),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: AppMetrics.spaceSm,
                              runSpacing: AppMetrics.spaceXs,
                              children: [
                                OutlinedButton.icon(
                                  key: const Key('planning-goal-edit-button'),
                                  onPressed: widget.onEditGoal,
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: AppMetrics.iconSm,
                                  ),
                                  label: Text(selfPlan ? '编辑计划' : '编辑目标'),
                                ),
                                if (!selfPlan)
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'planning-goal-budget-button',
                                    ),
                                    onPressed: () => _editBudget(context, goal),
                                    icon: const Icon(
                                      Icons.tune_rounded,
                                      size: AppMetrics.iconSm,
                                    ),
                                    label: Text(
                                      goal.roundsStarted >= goal.maxGoalRounds
                                          ? '调大轮数预算'
                                          : '调整预算',
                                    ),
                                  ),
                                if (goal.phase == PlanningGoalPhase.active &&
                                    armed)
                                  FilledButton.tonalIcon(
                                    key: const Key(
                                      'planning-goal-pause-button',
                                    ),
                                    onPressed: () => unawaited(
                                      widget.controller.pausePlanningGoal(),
                                    ),
                                    icon: const Icon(
                                      Icons.pause_rounded,
                                      size: AppMetrics.iconSm,
                                    ),
                                    label: const Text('暂停'),
                                  )
                                else if (!selfPlan &&
                                    goal.phase != PlanningGoalPhase.complete)
                                  FilledButton.tonalIcon(
                                    key: const Key(
                                      'planning-goal-resume-button',
                                    ),
                                    onPressed: () async {
                                      try {
                                        await widget.controller
                                            .resumePlanningGoal();
                                      } catch (error) {
                                        if (!context.mounted) return;
                                        showAppNotice(
                                          context,
                                          userErrorMessage(
                                            error,
                                            fallback: '恢复持续目标失败',
                                          ),
                                        );
                                      }
                                    },
                                    icon: const Icon(
                                      Icons.play_arrow_rounded,
                                      size: AppMetrics.iconSm,
                                    ),
                                    label: const Text('恢复推进'),
                                  ),
                                TextButton.icon(
                                  key: const Key('planning-goal-clear-button'),
                                  onPressed: () => unawaited(
                                    widget.controller.clearPlanningGoal(),
                                  ),
                                  icon: const Icon(
                                    Icons.stop_circle_outlined,
                                    size: AppMetrics.iconSm,
                                  ),
                                  label: Text(selfPlan ? '关闭计划' : '停止并清除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Future<void> _editBudget(
    BuildContext context,
    PlanningGoalSnapshot goal,
  ) async {
    final raw = await showAppTextInputDialog(
      context: context,
      title: '调整自动续轮预算',
      label: '最大续轮次数（1–512）',
      initialValue: '${goal.maxGoalRounds}',
      keyboardType: TextInputType.number,
      confirmText: '保存预算',
    );
    if (raw == null || !context.mounted) return;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 1 || parsed > 512) {
      showAppNotice(context, '请输入 1–512 之间的整数');
      return;
    }
    await widget.controller.editPlanningGoal(
      objective: goal.objective,
      maxGoalRounds: parsed,
    );
    if (!context.mounted) return;
    showAppNotice(context, '已更新预算为 $parsed 轮');
  }
}
