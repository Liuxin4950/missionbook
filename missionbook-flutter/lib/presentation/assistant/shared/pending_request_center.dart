import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/pending_request_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/pending_request.dart';

/// 待处理动作分发回调：由调用方接入具体来源与路由。
typedef PendingRequestActCallback =
    Future<void> Function(
      PendingRequestSummary request,
      PendingRequestActionSpec spec,
    );

String _kindLabel(PendingRequestKind kind) => switch (kind) {
  PendingRequestKind.question => '待回答',
  PendingRequestKind.operationApproval => '待确认',
  PendingRequestKind.planReview => '待审查计划',
  PendingRequestKind.proactive => '主动建议',
  PendingRequestKind.dshApproval => '开发审批',
  PendingRequestKind.dshQuestion => '开发提问',
  PendingRequestKind.capability => '缺少能力',
  PendingRequestKind.recovery => '待恢复',
};

/// 悬浮入口角标：仅在存在待处理请求时显示计数。
class PendingRequestBadge extends StatelessWidget {
  const PendingRequestBadge({
    super.key,
    required this.service,
    required this.onTap,
  });

  final PendingRequestService service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final count = service.pendingCount;
        if (count <= 0) {
          return const SizedBox.shrink();
        }
        return Semantics(
          button: true,
          label: '有 $count 项待处理，点击查看',
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(
                minWidth: AppMetrics.iconSm,
                minHeight: AppMetrics.iconSm,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceXs,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.appColors.error,
                borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              ),
              child: Text(
                count > 99 ? '99+' : '$count',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.appColors.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 聊天输入区上方的待处理摘要条：显示总数、最新一条摘要与快捷动作。
class PendingRequestStrip extends StatelessWidget {
  const PendingRequestStrip({
    super.key,
    required this.service,
    required this.onOpen,
    required this.onAct,
  });

  final PendingRequestService service;
  final VoidCallback onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final summaries = service.summaries;
        if (summaries.isEmpty) {
          return const SizedBox.shrink();
        }
        final latest = summaries.first;
        final actions = latest.actions.where((a) => a.enabled).toList();
        return Container(
          margin: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceMd,
            vertical: AppMetrics.spaceSm,
          ),
          decoration: BoxDecoration(
            color: context.appColors.surfaceMuted,
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          ),
          child: Row(
            children: [
              Icon(
                Icons.notifications_active_outlined,
                size: AppMetrics.iconMd,
                color: context.appColors.warning,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '待处理 ${summaries.length} 项',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.radiusXxs),
                    Text(
                      latest.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.appColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              for (final spec in actions.take(1))
                TextButton(
                  onPressed: () => unawaited(onAct(latest, spec)),
                  child: Text(spec.label),
                ),
              TextButton(onPressed: onOpen, child: const Text('查看')),
            ],
          ),
        );
      },
    );
  }
}

/// 待处理请求列表弹层：逐条展示摘要、阻塞原因与可执行动作。
class PendingRequestSheet extends StatelessWidget {
  const PendingRequestSheet({
    super.key,
    required this.service,
    required this.onOpen,
    required this.onAct,
  });

  final PendingRequestService service;
  final ValueChanged<PendingRequestSummary> onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final summaries = service.summaries;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.spaceLg,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceSm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '待处理中心',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${summaries.length} 项',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (summaries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceXl),
                    child: Text(
                      '暂无待处理请求',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(
                        AppMetrics.spaceLg,
                        AppMetrics.spaceSm,
                        AppMetrics.spaceLg,
                        AppMetrics.spaceLg,
                      ),
                      itemCount: summaries.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppMetrics.spaceSm),
                      itemBuilder: (context, index) =>
                          _PendingRequestTile(
                            summary: summaries[index],
                            onOpen: onOpen,
                            onAct: onAct,
                          ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PendingRequestTile extends StatelessWidget {
  const _PendingRequestTile({
    required this.summary,
    required this.onOpen,
    required this.onAct,
  });

  final PendingRequestSummary summary;
  final ValueChanged<PendingRequestSummary> onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) {
    final actions = summary.actions;
    return Material(
      color: context.appColors.card,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        onTap: () => onOpen(summary),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceSm,
                      vertical: AppMetrics.radiusXxs,
                    ),
                    decoration: BoxDecoration(
                      color: context.appColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                    ),
                    child: Text(
                      _kindLabel(summary.kind),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: context.appColors.primary,
                      ),
                    ),
                  ),
                  const Spacer(),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                summary.summary,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              if ((summary.blockingReason ?? '').trim().isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  summary.blockingReason!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  children: [
                    for (final spec in actions)
                      TextButton(
                        onPressed: spec.enabled
                            ? () => unawaited(onAct(summary, spec))
                            : null,
                        child: Text(spec.label),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}