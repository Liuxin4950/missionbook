import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/proactive_inbox.dart';

/// 主动待办条目的统一展示；空列表不占位，由各入口决定放置位置。
class AssistantProactiveHintPanel extends StatelessWidget {
  const AssistantProactiveHintPanel({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onQuickReply,
    required this.onDismiss,
    this.onApply,
    this.maxItems = 2,
  });

  final List<ProactiveInboxItem> items;
  final void Function(ProactiveInboxItem item) onOpen;
  final void Function(ProactiveInboxItem item, String reply) onQuickReply;
  final void Function(String id) onDismiss;
  final void Function(ProactiveInboxItem item)? onApply;
  final int maxItems;

  static String fallbackText(ProactiveInboxKind kind) => switch (kind) {
    ProactiveInboxKind.review => '任务复盘已完成，查看复盘与下一步建议',
    ProactiveInboxKind.recover => '上次记录信息不足，查看如何补全',
    ProactiveInboxKind.plan => '有新的计划建议，查看并确认',
  };

  @override
  Widget build(BuildContext context) {
    // failed 由任务复盘区展示错误与重试，不进入普通卡片。
    final visible = [
      for (final item in items)
        if (item.status == ProactiveInboxStatus.ready ||
            item.status == ProactiveInboxStatus.seen)
          item,
    ];
    if (visible.isEmpty) return const SizedBox.shrink();
    final shown = visible.take(maxItems).toList();
    final textStyle = Theme.of(context).textTheme.bodySmall;
    return Material(
      color: context.appColors.accentSoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceSm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < shown.length; index++) ...[
              if (index > 0) const Divider(height: AppMetrics.spaceLg),
              _buildItem(context, shown[index], textStyle),
            ],
          ],
        ),
      ),
    );
  }

  static bool hasPendingDraft(ProactiveInboxItem item) {
    final raw = item.draftPlanJson?.trim() ?? '';
    if (raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded['autoApplied'] != true;
    } catch (_) {
      return false;
    }
  }

  Widget _buildItem(
    BuildContext context,
    ProactiveInboxItem item,
    TextStyle? textStyle,
  ) {
    final question = item.question?.trim() ?? '';
    final replies = item.quickReplies;
    final canApply = onApply != null && hasPendingDraft(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          question.isEmpty ? fallbackText(item.kind) : question,
          style: textStyle,
        ),
        if (replies.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              children: [
                for (final reply in replies)
                  ActionChip(
                    key: Key('proactive-reply-${item.id}-$reply'),
                    label: Text(reply),
                    onPressed: () => onQuickReply(item, reply),
                  ),
              ],
            ),
          ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppMetrics.spaceXs,
          runSpacing: AppMetrics.spaceXs,
          children: [
            if (canApply)
              FilledButton.tonal(
                key: Key('proactive-apply-${item.id}'),
                onPressed: () => onApply!(item),
                child: const Text('一键应用'),
              ),
            TextButton(
              key: Key('proactive-open-${item.id}'),
              onPressed: () => onOpen(item),
              child: Text(canApply ? '微调' : '查看'),
            ),
            TextButton(
              key: Key('proactive-dismiss-${item.id}'),
              onPressed: () => onDismiss(item.id),
              child: const Text('忽略'),
            ),
          ],
        ),
      ],
    );
  }
}