import '../../../core/theme/app_tokens.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/detail_pane.dart';

import '../../../application/goals/goal_service.dart';
import '../../../application/missions/mission_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../widgets/app_inputs.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';
import '../detail/goal_detail_page.dart';
import '../form/goal_form_page.dart';
import '../outline/goal_outline_section.dart';
import '../shared/goal_shared.dart';
import '../form/goal_import_page.dart';

/// 目标导航页：读取正式目标、创建目标并进入详情。
class GoalsPage extends StatefulWidget {
  const GoalsPage({
    super.key,
    required this.service,
    this.missionService,
    this.active = true,
  });
  final GoalService service;
  final MissionService? missionService;
  final bool active;
  @override
  State<GoalsPage> createState() => _GoalsPageState();
}

class _GoalsPageState extends State<GoalsPage> with WidgetsBindingObserver {
  late Future<List<Goal>> _goals;
  StreamSubscription<void>? _changes;
  bool _opening = false; // 防止连续点击叠加两个创建或详情页面。
  GoalStatus _selectedStatus = GoalStatus.active;
  String? _outlineId;
  final _outlineKey = GlobalKey<GoalOutlineSectionState>();

  void _toggleOutline(Goal goal) {
    setState(() => _outlineId = _outlineId == goal.id ? null : goal.id);
  }

  Future<void> _create({bool importPlan = false}) async {
    if (_opening || (importPlan && _selectedStatus != GoalStatus.active)) {
      return;
    }
    _opening = DetailPaneScope.maybeOf(context) == null;
    try {
      final id = await openDetailPane<String>(
        context,
        label: importPlan ? '导入目标与计划' : '新建目标',
        builder: (_) => importPlan
            ? GoalImportPage(service: widget.service)
            : GoalFormPage(service: widget.service),
      );
      if (!mounted || id == null) return;
      _selectStatus(GoalStatus.active);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(importPlan ? '已导入目标与计划' : '目标已创建')),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
  }

  /// 首次读取列表并登记保存通知；通知到来时重新查询正式记录。
  void _listen() {
    _goals = widget.active ? _load() : Future.value(const []);
    _changes = widget.service.changes.listen((_) => _refresh());
  }

  /// 发起一次查询，把等待结果的 Future 留给页面展示。
  Future<List<Goal>> _load() {
    final result = widget.service.reader.findGoals(
      filter: switch (_selectedStatus) {
        GoalStatus.dropped => GoalFilter.dropped,
        GoalStatus.archived => GoalFilter.archived,
        _ => GoalFilter.current,
      },
    );
    result.ignore(); // IndexedStack 中页面可能暂不可见，错误仍交给 FutureBuilder 展示。
    return result;
  }

  /// 更换当前查询；只触发读取，不修改目标或任务。
  void _refresh() {
    if (mounted && widget.active) {
      setState(() {
        _goals = _load();
      });
    }
  }

  void _selectStatus(GoalStatus value) {
    if (_selectedStatus == value) return;
    const separate = {GoalStatus.dropped, GoalStatus.archived};
    final changeSource =
        separate.contains(_selectedStatus) || separate.contains(value);
    setState(() {
      _outlineId = null;
      _selectedStatus = value;
      if (changeSource) _goals = _load();
    });
  }

  @override
  void didUpdateWidget(covariant GoalsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      unawaited(_changes?.cancel());
      _listen();
    } else if (widget.active && !oldWidget.active) {
      _refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) _refresh();
  }

  Future<void> _open(Goal goal) async {
    if (_opening) return;
    _opening = DetailPaneScope.maybeOf(context) == null;
    try {
      await openDetailPane<void>(
        context,
        label: '目标详情',
        builder: (_) => GoalDetailPage(
          service: widget.service,
          goalId: goal.id,
          missionService: widget.missionService,
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: FutureBuilder<List<Goal>>(
        key: ValueKey(widget.service),
        future: _goals,
        builder: (context, snapshot) {
          final waiting =
              !snapshot.hasData &&
              snapshot.connectionState != ConnectionState.done;
          final goals = snapshot.data ?? const <Goal>[];
          final visible = [
            for (final goal in goals)
              if (goal.status == _selectedStatus) goal,
          ];
          final emptyActive =
              !waiting &&
              !snapshot.hasError &&
              visible.isEmpty &&
              _selectedStatus == GoalStatus.active;
          return RefreshIndicator(
            onRefresh: () async {
              _refresh();
              try {
                await _goals;
              } catch (_) {
                /* 错误由上面的分支展示。 */
              }
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: AppLayout.scrollablePagePadding(context),
              children: [
                AppPageHeader(
                  title: '目标',
                  showTitle: false,
                  subtitle: Text(
                    waiting
                        ? '读取中…'
                        : snapshot.hasError
                        ? '读取失败'
                        : '${visible.length} 个目标',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  action: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PopupMenuButton<String>(
                        popUpAnimationStyle: AppMotion.overlayStyle(context),
                        key: const Key('goal-more-filters'),
                        tooltip: '更多目标操作',
                        onSelected: (value) {
                          if (value == 'import') _create(importPlan: true);
                          if (value == 'dropped') {
                            _selectStatus(GoalStatus.dropped);
                          }
                          if (value == 'archived') {
                            _selectStatus(GoalStatus.archived);
                          }
                        },
                        itemBuilder: (_) => [
                          if (_selectedStatus == GoalStatus.active)
                            const PopupMenuItem(
                              key: Key('goal-import-menu'),
                              value: 'import',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.upload_file_outlined,
                                    size: AppMetrics.iconMd,
                                  ),
                                  SizedBox(width: AppMetrics.spaceMd),
                                  Text('导入目标大纲'),
                                ],
                              ),
                            ),
                          const PopupMenuItem(
                            value: 'archived',
                            child: Text('已归档的目标'),
                          ),
                          const PopupMenuItem(
                            value: 'dropped',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.archive_outlined,
                                  size: AppMetrics.iconMd,
                                ),
                                SizedBox(width: AppMetrics.spaceMd),
                                Text('已放弃的目标'),
                              ],
                            ),
                          ),
                        ],
                        icon: const Icon(Icons.more_horiz),
                      ),
                      if (_selectedStatus == GoalStatus.active &&
                          (waiting || snapshot.hasError || visible.isNotEmpty))
                        IconButton.filled(
                          key: const Key('goal-create'),
                          tooltip: '新建目标',
                          onPressed: _create,
                          style: IconButton.styleFrom(
                            fixedSize: const Size(48, 48),
                            shape: const CircleBorder(),
                          ),
                          icon: Icon(
                            Icons.add_rounded,
                            color: context.appColors.onPrimary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                _statusTabs(context),
                const SizedBox(height: AppMetrics.spaceMd),
                if ((_selectedStatus == GoalStatus.dropped ||
                        _selectedStatus == GoalStatus.archived) &&
                    (waiting || snapshot.hasError || visible.isNotEmpty))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _selectStatus(GoalStatus.active),
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('返回进行中'),
                    ),
                  ),
                if (waiting)
                  const Padding(
                    padding: EdgeInsets.all(AppMetrics.space3Xl),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (snapshot.hasError)
                  Column(
                    children: [
                      const Text('暂时无法读取目标，你的数据不会被清除'),
                      TextButton(onPressed: _refresh, child: const Text('重试')),
                    ],
                  )
                else if (emptyActive)
                  _emptyWorkspace(context)
                else if (visible.isEmpty)
                  _emptyStatusWorkspace(context),
                if (visible.isNotEmpty)
                  GoalProgress(
                    goals: visible,
                    missions: widget.missionService,
                    active: widget.active,
                    builder: (summary) =>
                        _goalWorkspace(context, visible, summary),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _goalWorkspace(
    BuildContext context,
    List<Goal> visible,
    Widget Function(String) summary,
  ) {
    final selected = visible.where((goal) => goal.id == _outlineId).firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final split =
            selected != null &&
            box.maxWidth >= AppLayout.paneMinContentWidth * scale;
        final listWidth = split ? AppLayout.paneRightMin : box.maxWidth;
        return Wrap(
          key: const Key('goal-workspace'),
          spacing: AppLayout.paneGap,
          runSpacing: AppMetrics.spaceMd,
          children: [
            SizedBox(
              key: const Key('goal-library-pane'),
              width: listWidth,
              child: AdaptiveColumns(
                key: const Key('goal-card-grid'),
                minColumnWidth: AppLayout.paneRightMin,
                maxColumns: selected == null ? 3 : 1,
                spacing: AppMetrics.spaceMd,
                children: [
                  for (final goal in visible)
                    Padding(
                      key: ValueKey(goal.id),
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _GoalCard(
                            goal: goal,
                            progress: widget.missionService == null
                                ? null
                                : summary(goal.id),
                            selected: selected?.id == goal.id,
                            onTap: () => _open(goal),
                            onToggleOutline: () => _toggleOutline(goal),
                            onAddNode: selected?.id == goal.id
                                ? () => _outlineKey.currentState?.addRootNode()
                                : null,
                          ),
                          // 手机上目录紧跟被选目标，不需要越过其他目标才能找到路径。
                          if (!split && selected?.id == goal.id) ...[
                            const SizedBox(height: AppMetrics.spaceSm),
                            _pathPanel(goal),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (split)
              SizedBox(
                key: const Key('goal-action-pane'),
                width: box.maxWidth - listWidth - AppLayout.paneGap,
                child: _pathPanel(selected),
              ),
          ],
        );
      },
    );
  }

  Widget _pathPanel(Goal goal) => AppSectionCard(
    key: const Key('goal-path-panel'),
    padding: const EdgeInsets.all(AppMetrics.spaceSm),
    child: GoalOutlineSection(
      key: _outlineKey,
      service: widget.service,
      missionService: widget.missionService,
      goal: goal,
      embedded: true,
      active: widget.active,
    ),
  );

  Widget _emptyWorkspace(BuildContext context) => _empty(context);

  // 状态分类只展示本分类内容，空列表不补放其他分类或创建工作区。
  Widget _emptyStatusWorkspace(BuildContext context) => SizedBox(
    key: const Key('goal-empty-workspace'),
    width: double.infinity,
    child: _empty(context),
  );

  Widget _statusTabs(BuildContext context) => AppSegmentedControl<GoalStatus>(
    options: {
      GoalStatus.active: '进行中',
      GoalStatus.paused: '已搁置',
      GoalStatus.achieved: '已达成',
      if (_selectedStatus == GoalStatus.dropped) GoalStatus.dropped: '已放弃',
      if (_selectedStatus == GoalStatus.archived) GoalStatus.archived: '已归档',
    },
    selected: _selectedStatus,
    optionKey: (status) => Key('goal-filter-${status.name}'),
    onSelected: _selectStatus,
  );

  Widget _empty(BuildContext context) {
    final active = _selectedStatus == GoalStatus.active;
    final title = switch (_selectedStatus) {
      GoalStatus.active => '还没有目标',
      GoalStatus.paused => '没有已搁置的目标',
      GoalStatus.achieved => '没有已达成的目标',
      GoalStatus.dropped => '没有已放弃的目标',
      GoalStatus.archived => '没有已归档的目标',
    };
    return AppSectionCard(
      key: const Key('goal-empty-state'),
      paperBackground: true,
      child: AppEmptyState(
        asset: 'assets/illustrations/goal-flag.png',
        title: title,
        illustrationKey: ValueKey(
          'goal-empty-illustration-${_selectedStatus.name}',
        ),
        actions: active
            ? FilledButton.icon(
                key: const Key('goal-create'),
                onPressed: _create,
                icon: const Icon(Icons.add_rounded),
                label: const Text('创建目标'),
              )
            : TextButton.icon(
                key: const Key('goal-return-active'),
                onPressed: () => _selectStatus(GoalStatus.active),
                icon: const Icon(Icons.arrow_back, size: AppMetrics.iconSm),
                label: const Text('查看进行中'),
              ),
      ),
    );
  }
}

/// 点击目标展开路径，详情按钮进入编辑、状态及完整说明所在的详情页。
class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.goal,
    required this.progress,
    required this.onTap,
    required this.onToggleOutline,
    required this.selected,
    this.onAddNode,
  });
  final Goal goal;
  final Widget? progress;
  final VoidCallback onTap;
  final VoidCallback onToggleOutline;
  final VoidCallback? onAddNode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      expanded: selected,
      child: AppSectionCard.action(
        key: Key('goal-outline-toggle-${goal.id}'),
        onTap: onToggleOutline,
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          side: BorderSide(
            color: selected
                ? context.appColors.primary
                : context.appColors.hairline,
            width: selected ? AppMetrics.strokeFocus : AppMetrics.strokeThin,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceMd),
                    child: Row(
                      key: Key('goal-${goal.id}'),
                      children: [
                        Icon(
                          selected ? Icons.expand_less : Icons.expand_more,
                          size: AppMetrics.iconMd,
                          color: context.appColors.primary,
                        ),
                        const SizedBox(width: AppMetrics.spaceSm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                goal.title,
                                maxLines: selected ? null : 2,
                                overflow: selected
                                    ? null
                                    : TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: AppMetrics.spaceXs),
                              Text(
                                goalStatusLabel(goal.status),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: Key('goal-details-${goal.id}'),
                  tooltip: '目标详情：${goal.title}',
                  onPressed: onTap,
                  icon: const Icon(
                    Icons.chevron_right_rounded,
                    size: AppMetrics.iconMd,
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceXs),
              ],
            ),
            if (progress != null || onAddNode != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.spaceMd,
                  0,
                  AppMetrics.spaceXs,
                  AppMetrics.spaceXs,
                ),
                child: Row(
                  key: Key('goal-progress-row-${goal.id}'),
                  children: [
                    Expanded(child: progress ?? const SizedBox.shrink()),
                    if (onAddNode != null)
                      IconButton(
                        key: Key('node-add-root-${goal.id}'),
                        tooltip: '添加节点',
                        onPressed: onAddNode,
                        icon: const Icon(
                          Icons.add_rounded,
                          size: AppMetrics.iconMd,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
