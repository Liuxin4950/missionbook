import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';

/// 规划模式输入框上方的排队与引导消息管理条。
///
/// 窄屏（手机）默认折叠为紧凑计数条，不挤占聊天视野；
/// 展开后支持编辑、上下调整顺序、切换「等目标完成后 / 本轮结束后」、转为引导和撤回。
class PlanningQueueBar extends StatefulWidget {
  const PlanningQueueBar({
    super.key,
    required this.controller,
    this.initiallyExpanded,
  });

  final AssistantController controller;
  final bool? initiallyExpanded;

  @override
  State<PlanningQueueBar> createState() => _PlanningQueueBarState();
}

class _PlanningQueueBarState extends State<PlanningQueueBar> {
  bool? _expanded;

  bool _isExpanded(BuildContext context) {
    if (_expanded != null) return _expanded!;
    if (widget.initiallyExpanded != null) return widget.initiallyExpanded!;
    return AppLayout.windowClassOf(context) != WindowClass.compact;
  }

  Future<void> _editItem(PlanningQueuedMessage item) async {
    final updated = await showAppTextInputDialog(
      context: context,
      title: '编辑排队消息',
      fieldKey: Key('planning-queue-edit-field-${item.id}'),
      hint: '修改待发送内容',
      initialValue: item.text,
      minLines: 2,
      maxLines: 6,
      confirmText: '保存',
      allowEmpty: true,
    );
    if (updated != null && updated.isNotEmpty) {
      widget.controller.editQueuedMessage(item.id, updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final steering = widget.controller.steeringMessages;
    final queued = widget.controller.queuedMessages;
    final total = steering.length + queued.length;
    if (total == 0) return const SizedBox.shrink();

    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final expanded = _isExpanded(context);
    final hasGoal = widget.controller.hasActiveArmedPlanningGoal;

    return Container(
      key: const Key('planning-queue-bar'),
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
            key: const Key('planning-queue-toggle'),
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            onTap: () => setState(() => _expanded = !expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                children: [
                  Icon(
                    steering.isNotEmpty
                        ? Icons.alt_route_rounded
                        : Icons.queue_outlined,
                    size: AppMetrics.iconSm,
                    color: colors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      [
                        if (steering.isNotEmpty) '待注入引导 ${steering.length} 条',
                        if (queued.isNotEmpty) '排队任务 ${queued.length} 条',
                      ].join(' · '),
                      style: textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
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
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(AppMetrics.spaceSm),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final item in steering)
                                _QueueRow(
                                  key: Key('planning-steering-item-${item.id}'),
                                  item: item,
                                  isSteering: true,
                                  showTimingToggle: false,
                                  canMoveUp: false,
                                  canMoveDown: false,
                                  onEdit: () => unawaited(_editItem(item)),
                                  onDelete: () => widget.controller
                                      .removeQueuedMessage(item.id),
                                ),
                              for (var i = 0; i < queued.length; i++)
                                _QueueRow(
                                  key: Key(
                                    'planning-queued-item-${queued[i].id}',
                                  ),
                                  item: queued[i],
                                  isSteering: false,
                                  showTimingToggle:
                                      hasGoal ||
                                      queued[i].timing ==
                                          PlanningQueueTiming.afterGoal,
                                  canMoveUp: i > 0,
                                  canMoveDown: i < queued.length - 1,
                                  onMoveUp: () => widget.controller
                                      .reorderQueuedMessage(i, i - 1),
                                  onMoveDown: () => widget.controller
                                      .reorderQueuedMessage(i, i + 1),
                                  onToggleTiming: () => widget.controller
                                      .toggleQueuedMessageTiming(queued[i].id),
                                  onPromoteToSteer: () => unawaited(
                                    widget.controller.promoteQueuedToSteer(
                                      queued[i].id,
                                    ),
                                  ),
                                  onEdit: () => unawaited(_editItem(queued[i])),
                                  onDelete: () => widget.controller
                                      .removeQueuedMessage(queued[i].id),
                                ),
                            ],
                          ),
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
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.item,
    required this.isSteering,
    required this.showTimingToggle,
    required this.canMoveUp,
    required this.canMoveDown,
    this.onMoveUp,
    this.onMoveDown,
    this.onToggleTiming,
    this.onPromoteToSteer,
    required this.onEdit,
    required this.onDelete,
  });

  final PlanningQueuedMessage item;
  final bool isSteering;
  final bool showTimingToggle;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onToggleTiming;
  final VoidCallback? onPromoteToSteer;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceXs,
      ),
      decoration: BoxDecoration(
        color: isSteering ? colors.primarySoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceXs,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: isSteering ? colors.primary : colors.card,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                ),
                child: Text(
                  isSteering ? '引导' : '排队',
                  style: textTheme.labelSmall?.copyWith(
                    color: isSteering
                        ? Theme.of(context).colorScheme.onPrimary
                        : colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  item.previewText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Wrap(
            spacing: AppMetrics.spaceXs,
            runSpacing: AppMetrics.spaceXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!isSteering && showTimingToggle && onToggleTiming != null)
                ActionChip(
                  key: Key('planning-queue-timing-${item.id}'),
                  visualDensity: VisualDensity.compact,
                  label: Text(item.timing.label),
                  onPressed: onToggleTiming,
                ),
              if (!isSteering && onPromoteToSteer != null)
                ActionChip(
                  key: Key('planning-queue-promote-${item.id}'),
                  visualDensity: VisualDensity.compact,
                  label: const Text('转为引导'),
                  onPressed: onPromoteToSteer,
                ),
              if (canMoveUp && onMoveUp != null)
                IconButton(
                  tooltip: '上移',
                  iconSize: AppMetrics.iconSm,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  onPressed: onMoveUp,
                ),
              if (canMoveDown && onMoveDown != null)
                IconButton(
                  tooltip: '下移',
                  iconSize: AppMetrics.iconSm,
                  icon: const Icon(Icons.arrow_downward_rounded),
                  onPressed: onMoveDown,
                ),
              IconButton(
                key: Key('planning-queue-edit-${item.id}'),
                tooltip: '编辑',
                iconSize: AppMetrics.iconSm,
                icon: const Icon(Icons.edit_outlined),
                onPressed: onEdit,
              ),
              IconButton(
                key: Key('planning-queue-remove-${item.id}'),
                tooltip: '撤回',
                iconSize: AppMetrics.iconSm,
                icon: const Icon(Icons.close_rounded),
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
