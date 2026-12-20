import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

/// 弹窗创建或编辑规划对话的「持续目标」（含可选硬性验收条件与自动续轮预算）。
Future<void> showPlanningGoalEditorDialog(
  BuildContext context,
  AssistantController controller, {
  PlanningGoalSnapshot? existing,
}) async {
  final objectiveController = TextEditingController(
    text: existing?.objective ?? controller.draft,
  );
  final roundsController = TextEditingController(
    text: '${existing?.maxGoalRounds ?? controller.executionPolicy.defaultMaxGoalRounds}',
  );
  final firstCrit = existing?.criteria.firstOrNull;
  final fileKeywordController = TextEditingController(
    text: firstCrit?.fileNameContains ?? '',
  );
  final extController = TextEditingController(
    text: firstCrit?.requiredExtension ?? '',
  );
  final minCharsController = TextEditingController(
    text: firstCrit?.minCharacters?.toString() ?? '',
  );
  final markersController = TextEditingController(
    text: firstCrit?.requiredSubstrings.join(', ') ?? '',
  );
  String? errorText;

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final colors = dialogContext.appColors;
        final textTheme = Theme.of(dialogContext).textTheme;
        return AlertDialog(
          title: Text(existing == null ? '开启持续目标' : '编辑持续目标'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '开启后助手会自动跨轮推进、核验真实文件并自动返工，直到目标达成或达到续轮预算。',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  TextField(
                    key: const Key('planning-goal-objective-input'),
                    controller: objectiveController,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: '目标说明',
                      hintText: '例如：续写小说十章，每章至少 3000 字，并制作带目录和夜间模式的 HTML 阅读器',
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  TextField(
                    key: const Key('planning-goal-rounds-input'),
                    controller: roundsController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '自动续轮预算（轮）',
                      helperText: '范围 1–512，达到上限后自动暂停等待确认',
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  Text('可选硬性文件验收条件', style: textTheme.titleSmall),
                  const SizedBox(height: AppMetrics.spaceXs),
                  TextField(
                    key: const Key('planning-goal-file-keyword'),
                    controller: fileKeywordController,
                    decoration: const InputDecoration(
                      labelText: '交付文件名关键词（可选）',
                      hintText: '例如：阅读器 或 小说续写',
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('planning-goal-ext-input'),
                          controller: extController,
                          decoration: const InputDecoration(
                            labelText: '要求扩展名',
                            hintText: '如 html / md',
                          ),
                        ),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(
                        child: TextField(
                          key: const Key('planning-goal-min-chars-input'),
                          controller: minCharsController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '最低字数',
                            hintText: '如 30000',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  TextField(
                    key: const Key('planning-goal-markers-input'),
                    controller: markersController,
                    decoration: const InputDecoration(
                      labelText: '必需包含内容标记（逗号分隔，可选）',
                      hintText: '例如：第十章, 夜间模式',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      errorText!,
                      style: textTheme.bodySmall?.copyWith(color: colors.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('planning-goal-save-button'),
              onPressed: () async {
                final objective = objectiveController.text.trim();
                final rounds = int.tryParse(roundsController.text.trim());
                if (objective.isEmpty) {
                  setDialogState(() => errorText = '请填写持续目标说明');
                  return;
                }
                if (rounds == null || rounds < 1 || rounds > 512) {
                  setDialogState(() => errorText = '续轮预算需为 1–512 的整数');
                  return;
                }
                final minCharsRaw = minCharsController.text.trim();
                final minChars = minCharsRaw.isEmpty
                    ? null
                    : int.tryParse(minCharsRaw);
                if (minCharsRaw.isNotEmpty &&
                    (minChars == null || minChars <= 0)) {
                  setDialogState(() => errorText = '最低字数需为正整数');
                  return;
                }
                final fileKeyword = fileKeywordController.text.trim();
                final ext = extController.text
                    .trim()
                    .toLowerCase()
                    .replaceFirst('.', '');
                final markers = markersController.text
                    .split(RegExp(r'[,，]'))
                    .map((s) => s.trim())
                    .where((s) => s.isNotEmpty)
                    .toList();
                final criteria = <PlanningGoalCriterion>[];
                if (fileKeyword.isNotEmpty ||
                    ext.isNotEmpty ||
                    minChars != null ||
                    markers.isNotEmpty) {
                  final parts = [
                    if (fileKeyword.isNotEmpty) '文件名含「$fileKeyword」',
                    if (ext.isNotEmpty) '格式 .$ext',
                    if (minChars != null) '不少于 $minChars 字',
                    if (markers.isNotEmpty) '包含 ${markers.join("、")}',
                  ];
                  criteria.add(
                    PlanningGoalCriterion(
                      id: firstCrit?.id ?? const Uuid().v4(),
                      description: parts.join('，'),
                      fileNameContains: fileKeyword.isEmpty ? null : fileKeyword,
                      requiredExtension: ext.isEmpty ? null : ext,
                      minCharacters: minChars,
                      requiredSubstrings: markers,
                    ),
                  );
                }
                try {
                  if (existing == null) {
                    await controller.createPlanningGoal(
                      objective: objective,
                      maxGoalRounds: rounds,
                      criteria: criteria,
                    );
                  } else {
                    await controller.editPlanningGoal(
                      objective: objective,
                      maxGoalRounds: rounds,
                      criteria: criteria,
                    );
                  }
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(true);
                  }
                } catch (error) {
                  setDialogState(
                    () => errorText = userErrorMessage(
                      error,
                      fallback: '保存持续目标失败',
                    ),
                  );
                }
              },
              child: Text(existing == null ? '开始推进' : '保存修改'),
            ),
          ],
        );
      },
    ),
  );

  objectiveController.dispose();
  roundsController.dispose();
  fileKeywordController.dispose();
  extController.dispose();
  minCharsController.dispose();
  markersController.dispose();
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(existing == null ? '已开启持续目标并开始推进' : '已更新持续目标')),
    );
  }
}

/// 持续目标进度卡片（移动端可折叠置于输入框上方，桌面/平板可置于右侧栏展开展示）。
class PlanningGoalCard extends StatefulWidget {
  const PlanningGoalCard({
    super.key,
    required this.controller,
    this.collapsible = true,
  });

  final AssistantController controller;
  final bool collapsible;

  @override
  State<PlanningGoalCard> createState() => _PlanningGoalCardState();
}

class _PlanningGoalCardState extends State<PlanningGoalCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final goal = widget.controller.activePlanningGoal;
    if (goal == null) return const SizedBox.shrink();

    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final armed = widget.controller.activePlanningGoalArmed;
    final needsRearm = goal.phase == PlanningGoalPhase.active && !armed;
    final expanded = !widget.collapsible || _expanded || needsRearm;

    final (statusLabel, statusColor, statusBg) = switch (goal.phase) {
      PlanningGoalPhase.active when armed => (
        '进行中',
        colors.primary,
        colors.primarySoft,
      ),
      PlanningGoalPhase.active => (
        '待核对恢复',
        colors.warning,
        colors.warningSoft,
      ),
      PlanningGoalPhase.paused => (
        '已暂停',
        colors.textSecondary,
        colors.surfaceMuted,
      ),
      PlanningGoalPhase.blocked => (
        '受阻',
        colors.error,
        colors.errorSoft,
      ),
      PlanningGoalPhase.complete => (
        '已达成',
        colors.primary,
        colors.primarySoft,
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
                      Text('持续目标', style: textTheme.labelLarge),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppMetrics.spaceXs,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: statusBg,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusXs,
                          ),
                        ),
                        child: Text(
                          statusLabel,
                          style: textTheme.labelSmall?.copyWith(
                            color: statusColor,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${goal.roundsStarted}/${goal.maxGoalRounds} 轮',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                      if (widget.collapsible) ...[
                        const SizedBox(width: AppMetrics.spaceXs),
                        Icon(
                          expanded
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.keyboard_arrow_up_rounded,
                          size: AppMetrics.iconMd,
                          color: colors.textSecondary,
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
          if (expanded) ...[
            Divider(height: 1, color: colors.hairline),
            Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (needsRearm)
                    Container(
                      margin: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                      padding: const EdgeInsets.all(AppMetrics.spaceSm),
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
                      margin: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                      padding: const EdgeInsets.all(AppMetrics.spaceSm),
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
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                                  Icons.radio_button_unchecked_rounded,
                              },
                              size: AppMetrics.iconSm,
                              color: switch (step.status) {
                                PlanningGoalStepStatus.done => colors.primary,
                                PlanningGoalStepStatus.inProgress =>
                                  colors.primary,
                                PlanningGoalStepStatus.failed => colors.error,
                                PlanningGoalStepStatus.pending =>
                                  colors.textSecondary,
                              },
                            ),
                            const SizedBox(width: AppMetrics.spaceXs),
                            Expanded(
                              child: Text(
                                step.note == null || step.note!.isEmpty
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
                      padding: const EdgeInsets.all(AppMetrics.spaceSm),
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
                          for (final item in report.items.take(4))
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppMetrics.spaceXs,
                              ),
                              child: Text(
                                '${item.passed ? "✓" : "✗"} ${item.criterion}：${item.evidence}',
                                style: textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: AppMetrics.spaceSm),
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceXs,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('planning-goal-edit-button'),
                        onPressed: () => unawaited(
                          showPlanningGoalEditorDialog(
                            context,
                            widget.controller,
                            existing: goal,
                          ),
                        ),
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: AppMetrics.iconSm,
                        ),
                        label: const Text('编辑目标'),
                      ),
                      if (goal.phase == PlanningGoalPhase.active && armed)
                        FilledButton.tonalIcon(
                          key: const Key('planning-goal-pause-button'),
                          onPressed: () =>
                              unawaited(widget.controller.pausePlanningGoal()),
                          icon: const Icon(
                            Icons.pause_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          label: const Text('暂停'),
                        )
                      else if (goal.phase != PlanningGoalPhase.complete)
                        FilledButton.tonalIcon(
                          key: const Key('planning-goal-resume-button'),
                          onPressed: () async {
                            try {
                              await widget.controller.resumePlanningGoal();
                            } catch (error) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    userErrorMessage(
                                      error,
                                      fallback: '恢复持续目标失败',
                                    ),
                                  ),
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
                        onPressed: () =>
                            unawaited(widget.controller.clearPlanningGoal()),
                        icon: const Icon(
                          Icons.stop_circle_outlined,
                          size: AppMetrics.iconSm,
                        ),
                        label: const Text('停止并清除'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
