import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/planning_execution_orchestrator.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

/// 规划对话内的开发委托实时进度卡片（自动安装环境、启动 DSH、独立执行、回收产物）。
class PlanningExecutionBanner extends StatelessWidget {
  const PlanningExecutionBanner({
    super.key,
    required this.progressListenable,
    required this.onCancel,
  });

  final ValueNotifier<PlanningExecutionProgress?> progressListenable;
  final Future<void> Function() onCancel;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlanningExecutionProgress?>(
      valueListenable: progressListenable,
      builder: (context, progress, _) {
        if (progress == null || !progress.isActive) {
          return const SizedBox.shrink();
        }
        final colors = context.appColors;
        final textTheme = Theme.of(context).textTheme;
        return Container(
          key: const Key('planning-execution-banner'),
          margin: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            border: Border.all(color: colors.hairline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.terminal_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceXs),
                  Expanded(
                    child: Text(
                      '${progress.stage.label} · ${progress.taskTitle}',
                      style: textTheme.labelLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceXs,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceMuted,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                    ),
                    child: Text(
                      progress.isIsolatedWorkspace ? '独立工作区' : '指定项目',
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  if (progress.cancellable) ...[
                    const SizedBox(width: AppMetrics.spaceXs),
                    TextButton(
                      key: const Key('planning-execution-cancel'),
                      onPressed: () => unawaited(onCancel()),
                      child: const Text('取消'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                progress.detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                child: LinearProgressIndicator(
                  value: progress.fraction,
                  minHeight: 5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
