import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

/// 开发模式对话区停靠条：待办、目标、发送队列三段；全空时不占位。
class DevelopmentDock extends StatelessWidget {
  const DevelopmentDock({
    super.key,
    required this.todos,
    required this.goal,
    required this.queued,
    required this.onSteerQueued,
    required this.onWithdrawQueued,
    this.onTapGoal,
  });

  final List<TodoItem> todos;
  final GoalProjection? goal;
  final List<QueuedPrompt> queued;
  final ValueChanged<QueuedPrompt> onSteerQueued;
  final ValueChanged<QueuedPrompt> onWithdrawQueued;
  final VoidCallback? onTapGoal;

  @override
  Widget build(BuildContext context) {
    final goal = this.goal;
    if (todos.isEmpty && goal == null && queued.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (todos.isNotEmpty) _TodoBar(todos: todos),
        if (goal != null) _GoalBar(goal: goal, onTap: onTapGoal),
        if (queued.isNotEmpty)
          _QueueBar(
            queued: queued,
            onSteer: onSteerQueued,
            onWithdraw: onWithdrawQueued,
          ),
      ],
    );
  }
}

class _DockSection extends StatelessWidget {
  const _DockSection({
    required this.sectionKey,
    required this.color,
    required this.child,
  });

  final Key sectionKey;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
    child: Material(
      key: sectionKey,
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: context.appColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}

class _TodoBar extends StatefulWidget {
  const _TodoBar({required this.todos});

  final List<TodoItem> todos;

  @override
  State<_TodoBar> createState() => _TodoBarState();
}

class _TodoBarState extends State<_TodoBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final todos = widget.todos;
    var done = 0;
    TodoItem? current;
    for (final todo in todos) {
      if (todo.status == 'completed') {
        done++;
      } else if (current == null && todo.status == 'in_progress') {
        current = todo;
      }
    }
    final summary = current == null
        ? '$done/${todos.length}'
        : '$done/${todos.length} · 正在：${current.content}';
    return _DockSection(
      sectionKey: const Key('development-todo-bar'),
      color: colors.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('development-todo-toggle'),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.checklist_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: AppMotion.resolve(context, AppMotion.quick),
            curve: AppMotion.curve,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppMetrics.spaceMd,
                      0,
                      AppMetrics.spaceMd,
                      AppMetrics.spaceSm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Divider(height: 1, color: colors.hairline),
                        const SizedBox(height: AppMetrics.spaceXs),
                        for (final todo in todos) _TodoTile(todo: todo),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _TodoTile extends StatelessWidget {
  const _TodoTile({required this.todo});

  final TodoItem todo;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final (icon, color) = switch (todo.status) {
      'completed' => (Icons.check_circle_rounded, colors.primary),
      'in_progress' => (Icons.radio_button_checked_rounded, colors.accent),
      _ => (Icons.radio_button_unchecked_rounded, colors.textSecondary),
    };
    final completed = todo.status == 'completed';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppMetrics.iconSm, color: color),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              todo.content,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: completed ? colors.textSecondary : colors.textPrimary,
                decoration: completed ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalBar extends StatelessWidget {
  const _GoalBar({required this.goal, this.onTap});

  final GoalProjection goal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final snapshot = goal.goal;
    final blockedReason = snapshot.blockedReason?.message.trim();
    final blocked =
        snapshot.phase == GoalPhase.blocked ||
        (blockedReason != null && blockedReason.isNotEmpty);
    final foreground = blocked ? colors.error : colors.textPrimary;
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                blocked ? Icons.warning_amber_rounded : Icons.flag_outlined,
                size: AppMetrics.iconSm,
                color: blocked ? colors.error : colors.primary,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  snapshot.objective,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: foreground),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Text(
                '${_goalPhaseLabel(snapshot.phase)} · 第 ${goal.roundsStarted} 轮',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: blocked ? colors.error : colors.textSecondary,
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: AppMetrics.iconSm,
                  color: blocked ? colors.error : colors.textSecondary,
                ),
              ],
            ],
          ),
          if (blockedReason != null && blockedReason.isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              blockedReason,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
        ],
      ),
    );
    return _DockSection(
      sectionKey: const Key('development-goal-bar'),
      color: blocked ? colors.errorSoft : colors.card,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

String _goalPhaseLabel(GoalPhase phase) => switch (phase) {
  GoalPhase.active => '进行中',
  GoalPhase.paused => '已暂停',
  GoalPhase.blocked => '受阻',
  GoalPhase.complete => '已完成',
};

class _QueueBar extends StatelessWidget {
  const _QueueBar({
    required this.queued,
    required this.onSteer,
    required this.onWithdraw,
  });

  final List<QueuedPrompt> queued;
  final ValueChanged<QueuedPrompt> onSteer;
  final ValueChanged<QueuedPrompt> onWithdraw;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return _DockSection(
      sectionKey: const Key('development-queue-bar'),
      color: colors.surfaceMuted,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final prompt in queued)
            Padding(
              key: Key('development-queue-item-${prompt.id}'),
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceMd,
                AppMetrics.spaceXs,
                AppMetrics.spaceXs,
                AppMetrics.spaceXs,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.queue_rounded,
                    size: AppMetrics.iconSm,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      prompt.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  IconButton(
                    tooltip: '立即插队',
                    onPressed: () => onSteer(prompt),
                    iconSize: AppMetrics.iconSm,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                  IconButton(
                    tooltip: '撤回',
                    onPressed: () => onWithdraw(prompt),
                    iconSize: AppMetrics.iconSm,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
