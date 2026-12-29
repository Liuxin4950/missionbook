import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/record_entities.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../assistant/entry/assistant_scope.dart';
import '../../assistant/entry/assistant_launcher.dart';
import '../../assistant/shared/assistant_display_widgets.dart';
import '../../records/analysis/analysis_panel.dart';
import '../../records/shared/record_shared.dart';
import '../../widgets/app_chrome.dart';

/// 任务详情和执行结果页共用同一份任务评价及复盘入口。
class MissionReviewSection extends StatelessWidget {
  const MissionReviewSection._(this.detail);

  final MissionDetail detail;

  static Widget? forEndedMission(BuildContext context, MissionDetail detail) {
    if ((detail.phase != MissionPhase.closed &&
            detail.phase != MissionPhase.evidencePending) ||
        RecordScope.maybeOf(context) == null) {
      return null;
    }
    return MissionReviewSection._(detail);
  }

  @override
  Widget build(BuildContext context) {
    final mission = detail.mission;
    return AppSectionCard(
      padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnalysisPanel(
            scope: AnalysisScope.mission,
            id: mission.id,
            initiallyExpanded: true,
            waitingForEvidence: detail.phase == MissionPhase.evidencePending,
          ),
          if (AssistantScope.maybeOf(context) != null)
            _ProactiveMissionStatus(missionId: mission.id),
        ],
      ),
    );
  }
}

/// 结束后的复盘入口：与其他 AI 操作一起放在底部，点击只预填草稿不发送。
List<AssistantQuickAction> missionReviewQuickActions(MissionDetail detail) {
  if (detail.phase != MissionPhase.closed &&
      detail.phase != MissionPhase.evidencePending) {
    return const [];
  }
  final hasGoal = detail.mission.goalId != null;
  return [
    AssistantQuickAction(
      id: 'replan',
      label: hasGoal ? '按这次评价调整后续计划' : '复盘与下一步',
      prompt: hasGoal
          ? '请先读取本任务最近一次任务评价，再核对目标、最近执行事实和未来任务。只提出未来 7 天的调整提案。没有可用评价时说明情况，再依据现有事实提出建议；材料待补时注明依据不完整。未获明确委托不要执行。'
          : '根据这次执行报告、已提交材料和可用评价复盘，区分已确认与未知，并给我下一步建议。不要修改历史记录。',
    ),
  ];
}

/// 当前任务的主动待办状态：失败项展示错误与重试，ready/seen 项提供查看入口。
class _ProactiveMissionStatus extends StatelessWidget {
  const _ProactiveMissionStatus({required this.missionId});

  final String missionId;

  Future<void> _open(BuildContext context, String id, {String? quickReply}) =>
      openProactiveInboxUi(context, id, quickReply: quickReply);

  Future<void> _apply(BuildContext context, String id) async {
    final controller = AssistantScope.of(context).controller;
    final result = await controller.applyProactivePlanInPlace(id);
    if (!context.mounted || result.message == null) return;
    showAppNotice(context, result.message!);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AssistantScope.of(context).controller;
    return ValueListenableBuilder<List<ProactiveInboxItem>>(
      valueListenable: controller.proactiveInboxListenable,
      builder: (context, items, _) {
        final mine = [
          for (final item in items)
            if (item.missionId == missionId) item,
        ];
        if (mine.isEmpty) return const SizedBox.shrink();
        final bodyStyle = Theme.of(context).textTheme.bodySmall;
        return Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in mine)
                if (item.status == ProactiveInboxStatus.failed)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.error ?? 'AI 建议生成失败',
                          style: bodyStyle?.copyWith(
                            color: context.appColors.error,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      TextButton(
                        key: Key('mission-proactive-retry-${item.id}'),
                        onPressed: () =>
                            unawaited(controller.retryProactiveInbox(item.id)),
                        child: const Text('重试'),
                      ),
                    ],
                  )
                else if (item.status == ProactiveInboxStatus.ready ||
                    item.status == ProactiveInboxStatus.seen)
                  Builder(
                    builder: (context) {
                      final canApply = item.hasPendingDraft;
                      final hasDraft =
                          item.draftPlanJson?.trim().isNotEmpty ?? false;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            item.question?.trim().isNotEmpty ?? false
                                ? item.question!
                                : AssistantProactiveHintPanel.fallbackText(
                                    item.kind,
                                  ),
                            style: bodyStyle?.copyWith(
                              color: context.appColors.textSecondary,
                            ),
                          ),
                          if (item.quickReplies.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppMetrics.spaceXs,
                              ),
                              child: Wrap(
                                spacing: AppMetrics.spaceSm,
                                runSpacing: AppMetrics.spaceXs,
                                children: [
                                  for (final reply in item.quickReplies)
                                    ActionChip(
                                      key: Key(
                                        'mission-proactive-reply-${item.id}-$reply',
                                      ),
                                      label: Text(reply),
                                      onPressed: () => unawaited(
                                        _open(
                                          context,
                                          item.id,
                                          quickReply: reply,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: AppMetrics.spaceSm,
                            runSpacing: AppMetrics.spaceSm,
                            children: [
                              if (canApply)
                                FilledButton.tonal(
                                  key: Key(
                                    'mission-proactive-apply-${item.id}',
                                  ),
                                  onPressed: () =>
                                      unawaited(_apply(context, item.id)),
                                  child: const Text('一键应用'),
                                ),
                              TextButton(
                                key: Key('mission-proactive-open-${item.id}'),
                                onPressed: () =>
                                    unawaited(_open(context, item.id)),
                                child: Text(
                                  canApply ? '微调' : (hasDraft ? '查看新排期' : '查看'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
            ],
          ),
        );
      },
    );
  }
}
