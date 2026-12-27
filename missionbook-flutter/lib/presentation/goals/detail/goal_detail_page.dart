import '../../../core/theme/app_tokens.dart';
import '../../../domain/entities/record_entities.dart';
import '../../records/analysis/analysis_panel.dart';
import '../../records/list/records_page.dart';
import '../../records/shared/record_shared.dart';

import 'dart:async';

import '../../assistant/entry/assistant_launcher.dart';
import '../../assistant/entry/assistant_scope.dart';
import '../../../application/assistant/assistant_planning_scope.dart';

import 'package:flutter/material.dart';

import '../../widgets/app_menu.dart';
import '../../widgets/detail_pane.dart';

import '../../../application/goals/goal_service.dart';
import '../../../application/missions/mission_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_settings_widgets.dart';
import '../form/goal_form_page.dart';
import '../outline/goal_outline_section.dart';
import '../shared/goal_shared.dart';

/// 按编号读取目标，并提供目标路径及说明的完整阅读入口。
class GoalDetailPage extends StatefulWidget {
  const GoalDetailPage({
    super.key,
    required this.service,
    required this.goalId,
    this.missionService,
  });
  final GoalService service;
  final MissionService? missionService;
  final String goalId; // 列表或创建成功结果提供的目标编号。
  @override
  State<GoalDetailPage> createState() => _GoalDetailPageState();
}

class _GoalDetailPageState extends State<GoalDetailPage> {
  late Future<Goal?> _goal;
  final _outlineKey = GlobalKey<GoalOutlineSectionState>();
  Goal? _lastGoal; // 刷新期间保留最近一次成功内容，避免卸载节点工作区。
  StreamSubscription<void>? _changes;
  bool _busy = false;

  void _refresh() {
    if (mounted) {
      setState(() {
        _goal = widget.service.reader.findById(widget.goalId);
      });
    }
  }

  void _listen() {
    _changes = widget.service.changes.listen((_) => _refresh());
  }

  @override
  void initState() {
    super.initState();
    _goal = widget.service.reader.findById(widget.goalId);
    _listen();
  }

  @override
  void didUpdateWidget(covariant GoalDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        oldWidget.goalId != widget.goalId) {
      _lastGoal = null;
      _goal = widget.service.reader.findById(widget.goalId);
      if (oldWidget.service != widget.service) {
        unawaited(_changes?.cancel());
        _listen();
      }
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _edit(Goal goal) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await openDetailPane<String>(
        context,
        label: '编辑目标',
        builder: (_) => GoalFormPage(service: widget.service, goal: goal),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeStatus(Goal goal, GoalStatus status) async {
    if (_busy || goal.status == status) return;
    setState(() => _busy = true);
    try {
      if (status == GoalStatus.dropped) {
        final confirmed = await AppConfirmDialog.show(
          context: context,
          title: '放弃这项目标？',
          message: '它会从默认列表隐藏。已有任务、节点和执行记录都会保留，之后仍可恢复推进。',
          cancelText: '继续推进',
          confirmText: '放弃目标',
        );
        if (!confirmed || !mounted || widget.goalId != goal.id) return;
      }
      await widget.service.setGoalStatus(goal, status);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('目标已${goalStatusLabel(status)}')));
    } catch (error) {
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _maintain(Goal goal, GoalMaintenanceAction action) async {
    final missions = widget.missionService;
    if (missions == null || _busy) return;
    setState(() => _busy = true);
    try {
      final draft = await widget.service.prepareMaintenance(
        goal.id,
        action,
        missions.currentTime,
      );
      if (!mounted) return;
      final confirmed = await AppConfirmDialog.show(
        context: context,
        title: goalMaintenanceLabel(action),
        message: goalMaintenanceDescription(draft),
        cancelText: '取消',
        confirmText: '确认',
      );
      if (!mounted || !confirmed || draft.goal.id != widget.goalId) return;
      final result = await widget.service.applyMaintenance(draft, missions);
      if (mounted) {
        final pending = <String>[
          if (result['attachmentCleanupPending'] == true) '附件清理待重试',
          if (result['notificationCleanupPending'] == true) '提醒撤销待重试',
        ];
        final notice = pending.isEmpty
            ? '已${goalMaintenanceLabel(action)}'
            : '已${goalMaintenanceLabel(action)}（${pending.join('、')}）';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(notice)));
        if (action == GoalMaintenanceAction.detach ||
            action == GoalMaintenanceAction.deleteFuture ||
            action == GoalMaintenanceAction.purge) {
          Navigator.of(context).maybePop();
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      AssistantSurface(goalId: widget.goalId, child: _buildPage(context));

  Widget _buildPage(BuildContext context) => Scaffold(
    appBar: const AppTopBar(title: '目标详情'),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, AppLayout.dashboardMaxWidth),
          ),
          child: FutureBuilder<Goal?>(
            key: ValueKey((widget.service, widget.goalId)),
            future: _goal, // FutureBuilder 接收查询结果，等待、失败和成功分别展示。
            builder: (context, snapshot) {
              final waiting = snapshot.connectionState != ConnectionState.done;
              if (!waiting && !snapshot.hasError) _lastGoal = snapshot.data;
              final goal = _lastGoal;
              if (goal == null) {
                if (waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('暂时无法读取目标'),
                        TextButton(
                          onPressed: _refresh,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  );
                }
                return const Center(
                  child: AppEmptyState(
                    title: '未找到这个目标，请返回列表刷新',
                    asset: 'assets/illustrations/goal-detail-empty.png',
                  ),
                );
              }
              final theme = Theme.of(context);
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: AppLayout.pagePadding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (snapshot.hasError)
                      TextButton(
                        onPressed: _refresh,
                        child: const Text('目标刷新失败，点击重试'),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SelectableText(
                                goal.title,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: AppMetrics.spaceXs),
                              Text(
                                goalStatusLabel(goal.status),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<_GoalDetailAction>(
                          popUpAnimationStyle: AppMotion.overlayStyle(context),
                          key: const Key('goal-status-menu'),
                          tooltip: '目标操作',
                          enabled: !_busy,
                          icon: const Icon(
                            Icons.more_horiz,
                            size: AppMetrics.iconMd,
                          ),
                          onSelected: (action) {
                            switch (action) {
                              case _GoalDetailAction.edit:
                                _edit(goal);
                              case _GoalDetailAction.active:
                                _changeStatus(goal, GoalStatus.active);
                              case _GoalDetailAction.paused:
                                _changeStatus(goal, GoalStatus.paused);
                              case _GoalDetailAction.achieved:
                                _changeStatus(goal, GoalStatus.achieved);
                              case _GoalDetailAction.dropped:
                                _changeStatus(goal, GoalStatus.dropped);
                              case _GoalDetailAction.archive:
                                _maintain(goal, GoalMaintenanceAction.archive);
                              case _GoalDetailAction.restore:
                                _maintain(goal, GoalMaintenanceAction.restore);
                              case _GoalDetailAction.detach:
                                _maintain(goal, GoalMaintenanceAction.detach);
                              case _GoalDetailAction.deleteFuture:
                                _maintain(
                                  goal,
                                  GoalMaintenanceAction.deleteFuture,
                                );
                              case _GoalDetailAction.purge:
                                _maintain(goal, GoalMaintenanceAction.purge);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              key: Key('goal-edit'),
                              value: _GoalDetailAction.edit,
                              child: AppMenuLabel(
                                label: '编辑目标',
                                icon: Icons.edit_outlined,
                              ),
                            ),
                            if (goal.status != GoalStatus.active &&
                                goal.status != GoalStatus.archived)
                              const PopupMenuItem(
                                value: _GoalDetailAction.active,
                                child: AppMenuLabel(
                                  label: '恢复推进',
                                  icon: Icons.play_circle_outline,
                                ),
                              ),
                            if (goal.status != GoalStatus.dropped &&
                                goal.status != GoalStatus.archived) ...[
                              if (goal.status != GoalStatus.paused)
                                const PopupMenuItem(
                                  value: _GoalDetailAction.paused,
                                  child: AppMenuLabel(
                                    label: '暂时搁置',
                                    icon: Icons.pause_circle_outline,
                                  ),
                                ),
                              if (goal.status != GoalStatus.achieved)
                                const PopupMenuItem(
                                  value: _GoalDetailAction.achieved,
                                  child: AppMenuLabel(
                                    label: '标为已达成',
                                    icon: Icons.check_circle_outline,
                                  ),
                                ),
                              const PopupMenuItem(
                                value: _GoalDetailAction.dropped,
                                child: AppMenuLabel(
                                  label: '放弃目标',
                                  icon: Icons.cancel_outlined,
                                ),
                              ),
                            ],
                            if (widget.missionService != null) ...[
                              if (goal.status == GoalStatus.archived)
                                const PopupMenuItem(
                                  value: _GoalDetailAction.restore,
                                  child: AppMenuLabel(
                                    label: '恢复归档',
                                    icon: Icons.unarchive_outlined,
                                  ),
                                )
                              else
                                const PopupMenuItem(
                                  value: _GoalDetailAction.archive,
                                  child: AppMenuLabel(
                                    label: '归档目标',
                                    icon: Icons.archive_outlined,
                                  ),
                                ),
                              const PopupMenuItem(
                                value: _GoalDetailAction.detach,
                                child: AppMenuLabel(
                                  label: '删除目标并解除关联',
                                  icon: Icons.link_off_rounded,
                                  destructive: true,
                                ),
                              ),
                              const PopupMenuItem(
                                value: _GoalDetailAction.deleteFuture,
                                child: AppMenuLabel(
                                  label: '删除目标及未来任务',
                                  icon: Icons.delete_outline_rounded,
                                  destructive: true,
                                ),
                              ),
                              const PopupMenuItem(
                                value: _GoalDetailAction.purge,
                                child: AppMenuLabel(
                                  label: '彻底清除目标数据',
                                  icon: Icons.delete_forever_outlined,
                                  destructive: true,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    Row(
                      key: Key('goal-progress-row-${goal.id}'),
                      children: [
                        Expanded(
                          child: GoalProgress(
                            goals: [goal],
                            missions: widget.missionService,
                            builder: (summary) => summary(goal.id),
                          ),
                        ),
                        IconButton(
                          key: Key('node-add-root-${goal.id}'),
                          tooltip: '添加节点',
                          onPressed: () =>
                              _outlineKey.currentState?.addRootNode(),
                          icon: const Icon(
                            Icons.add_rounded,
                            size: AppMetrics.iconMd,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    GoalOutlineSection(
                      key: _outlineKey,
                      service: widget.service,
                      missionService: widget.missionService,
                      goal: goal,
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    if (goal.description != null || goal.why != null)
                      AppExpansionTile(
                        key: const Key('goal-description-toggle'),
                        insetHeader: false,
                        headerVerticalPadding: AppMetrics.spaceSm,
                        childrenPadding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceLg,
                        ),
                        title: Text('目标说明', style: theme.textTheme.titleSmall),
                        children: [
                          if (goal.description != null)
                            SelectableText(
                              goal.description!,
                              style: theme.textTheme.bodyMedium,
                            ),
                          if (goal.why != null) ...[
                            const SizedBox(height: AppMetrics.spaceMd),
                            Text('为什么想实现', style: theme.textTheme.titleSmall),
                            const SizedBox(height: AppMetrics.spaceSm),
                            SelectableText(
                              goal.why!,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ],
                      ),
                    if (RecordScope.maybeOf(context) != null) ...[
                      const SizedBox(height: AppMetrics.spaceMd),
                      AppSectionCard(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppMetrics.spaceSm,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            RelatedRecordsEntry(goalId: goal.id),
                            AnalysisPanel(
                              scope: AnalysisScope.goal,
                              id: goal.id,
                            ),
                            if (AssistantScope.maybeOf(context) != null)
                              AppSettingsRow(
                                key: const Key('goal-analysis-replan'),
                                icon: Icons.auto_awesome_outlined,
                                title: '根据最近评价调整下一周',
                                help: '读取最近任务评价，只调整未来 7 天',
                                onTap: () => openAssistant(
                                  context,
                                  goalId: goal.id,
                                  planningMode: AssistantPlanningMode.rolling,
                                  prompt:
                                      '请先读取本目标最近已结束任务的任务评价，再核对目标与未来任务；如无可用评价，说明后依据目标、用户要求和当前任务事实提出提案，不要编造评价。只提出未来 7 天的调整提案，未获明确委托不要执行。',
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: AppMetrics.spaceLg),
                    Text(
                      '创建于 ${_date(goal.createdAt.toLocal())}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );

  String _date(DateTime value) => '${value.year}年${value.month}月${value.day}日';
}

enum _GoalDetailAction {
  edit,
  active,
  paused,
  achieved,
  dropped,
  archive,
  restore,
  detach,
  deleteFuture,
  purge,
}
