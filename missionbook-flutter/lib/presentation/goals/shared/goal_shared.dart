import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter/foundation.dart' show listEquals;
import '../../../application/missions/mission_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';

/// 列表与详情共用目标状态文字，不使用任务的“执行阶段”文案。
String goalStatusLabel(GoalStatus status) => switch (status) {
  GoalStatus.active => '正在推进',
  GoalStatus.paused => '暂时搁置',
  GoalStatus.achieved => '已经达到',
  GoalStatus.dropped => '已放弃',
  GoalStatus.archived => '已归档',
};

typedef _Coverage = Map<String, ({int total, int completed})>;

/// 列表中所有进度条共享一次读取和一次任务订阅。目标发生变化时父页面会重读目标。
class GoalProgress extends StatefulWidget {
  const GoalProgress({
    super.key,
    required this.goals,
    required this.missions,
    required this.builder,
    this.active = true,
  });
  final List<Goal> goals;
  final MissionService? missions;
  final bool active;
  final Widget Function(Widget Function(String goalId) summary) builder;

  @override
  State<GoalProgress> createState() => _GoalProgressState();
}

class _GoalProgressState extends State<GoalProgress> {
  Future<_Coverage>? _coverage;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    _changes = widget.missions?.changes.listen((_) => _refresh());
    _read();
  }

  void _read() {
    if (!widget.active) return;
    _coverage = widget.missions?.reader.findGoalCoverage([
      for (final goal in widget.goals) goal.id,
    ]);
    _coverage?.ignore();
  }

  void _refresh() {
    if (mounted && widget.active) setState(_read);
  }

  @override
  void didUpdateWidget(covariant GoalProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.missions != oldWidget.missions) {
      unawaited(_changes?.cancel());
      _coverage = null;
      _listen();
    } else if (!oldWidget.active ||
        !listEquals(oldWidget.goals, widget.goals)) {
      _read();
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Coverage>(
    future: _coverage,
    builder: (context, snapshot) =>
        widget.builder((id) => _summary(id, snapshot)),
  );

  Widget _summary(String id, AsyncSnapshot<_Coverage> snapshot) {
    if (widget.missions == null) return const SizedBox.shrink();
    final textStyle = Theme.of(context).textTheme.bodySmall;
    if (snapshot.hasError) {
      return TextButton(onPressed: _refresh, child: const Text('重新读取节点记录'));
    }
    final value = snapshot.data?[id];
    if (value == null && snapshot.connectionState != ConnectionState.done) {
      return Text('正在读取节点记录…', style: textStyle);
    }
    if (value == null || value.total == 0) {
      return Text('暂无节点', style: textStyle);
    }
    return Semantics(
      key: Key('goal-record-summary-$id'),
      container: true,
      label: '有效节点${value.total}项，其中${value.completed}项的直接任务全部报告完成，不表示掌握程度',
      child: ExcludeSemantics(
        child: Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(
                    begin: value.completed / value.total,
                    end: value.completed / value.total,
                  ),
                  duration: AppMotion.resolve(context, AppMotion.standard),
                  curve: AppMotion.curveOf(context),
                  builder: (context, progress, _) => LinearProgressIndicator(
                    value: progress,
                    minHeight: AppMetrics.spaceXs,
                    color: context.appColors.primary,
                    backgroundColor: context.appColors.primarySoft,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Ink(
              key: Key('goal-coverage-count-$id'),
              decoration: BoxDecoration(
                color: context.appColors.primarySoft,
                borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceSm,
                  vertical: AppMetrics.spaceXs,
                ),
                child: Text(
                  '${value.completed}/${value.total}',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: context.appColors.primary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
