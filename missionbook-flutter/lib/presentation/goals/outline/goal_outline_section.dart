import '../../widgets/app_chrome.dart';
import '../../../domain/entities/record_entities.dart';
import '../../records/list/records_page.dart';
import '../../records/analysis/analysis_panel.dart';
import '../../records/shared/record_shared.dart';

import 'dart:async';

import '../../assistant/entry/assistant_launcher.dart';
import '../../assistant/entry/assistant_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../../application/goals/goal_service.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../widgets/app_sheets.dart';
import 'goal_node_editor.dart';
import '../../../application/missions/mission_service.dart';
import '../../../domain/entities/mission_entities.dart';
import 'goal_missions_section.dart';
import '../../../core/theme/app_tokens.dart';

const _nodeRowPadding = AppMetrics.spaceXs;

class GoalOutlineSection extends StatefulWidget {
  const GoalOutlineSection({
    super.key,
    required this.service,
    required this.goalId,
    required this.goalTitle,
    this.embedded = false,
    this.active = true,
    this.missionService,
    this.goal,
  });

  final GoalService service;
  final String goalId;
  final String goalTitle;
  final bool embedded; // 放进列表白卡时为 true，不再叠加一层外卡片。
  final bool active;
  final MissionService? missionService;
  final Goal? goal;

  @override
  State<GoalOutlineSection> createState() => GoalOutlineSectionState();
}

class GoalOutlineSectionState extends State<GoalOutlineSection>
    with WidgetsBindingObserver {
  late Future<List<GoalNode>> _nodes;
  List<GoalNode>? _lastNodes;
  StreamSubscription<void>? _subscription; // 保存 listen 返回的订阅，以便页面关闭时停止监听。
  StreamSubscription<void>? _missionSubscription;
  Future<Map<String?, List<MissionDetail>>>? _missionsByNode;
  final _directMissions = <String?, Future<List<MissionDetail>>>{};
  final _taskSections = <String, GlobalKey<GoalMissionsSectionState>>{};

  static const _windowThreshold = 60;

  final _collapsed = <String>{}; // 只保存界面折叠选择，不写入节点表。
  final _treeScroll = ScrollController();
  final _treeScrollVertical = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: '目标节点搜索');
  String _query = '';
  bool _showArchived = false;
  bool _busy = false;
  bool _refreshWhenActive = false;
  String? _operationError;
  Future<void> addRootNode() => _edit(); // 目标进度行的加号复用此入口。

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
  }

  void _listen() {
    _directMissions.clear();
    _missionsByNode = null;
    _nodes = widget.active ? _load() : Future.value(_lastNodes ?? const []);
    _refreshWhenActive = !widget.active;
    _subscription = widget.service.changes.listen((_) => _refresh());
    _missionSubscription = widget.missionService?.changes.listen(
      (_) => _refresh(),
    );
    _loadMissions();
  }

  void _loadMissions() {
    if (!widget.active) {
      _refreshWhenActive = true;
      _missionsByNode ??= Future.value(const {});
      return;
    }
    _directMissions.clear();
    _missionsByNode = widget.missionService
        ?.findForGoalAndReconcile(widget.goalId)
        .then((records) {
          final groups = <String?, List<MissionDetail>>{};
          for (final detail in records) {
            (groups[detail.mission.goalNodeId] ??= []).add(detail);
          }
          return groups;
        });
    _missionsByNode?.ignore();
  }

  Future<List<GoalNode>> _load() {
    final result = widget.service.reader.findNodes(widget.goalId);
    result.ignore(); // 错误留给 FutureBuilder 展示，隐藏期间也不产生未处理异常。
    return result;
  }

  void _refresh() {
    if (!mounted) return;
    if (!widget.active) {
      _refreshWhenActive = true;
      return;
    }
    _refreshWhenActive = false;
    setState(() {
      _nodes = _load(); // 换成最新查询，但保留 _collapsed 中的展开选择。
      _loadMissions();
    });
  }

  @override
  void didUpdateWidget(covariant GoalOutlineSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        oldWidget.goalId != widget.goalId ||
        oldWidget.missionService != widget.missionService) {
      unawaited(_subscription?.cancel());
      unawaited(_missionSubscription?.cancel());
      _collapsed.clear();
      _query = '';
      _searchController.clear();
      _lastNodes = null;
      _taskSections.clear();
      _listen();
    }
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        if (_refreshWhenActive) _refresh();
      } else {
        _refreshWhenActive = true;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) _refresh();
  }

  Future<void> _edit({GoalNode? node, GoalNode? parent}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _operationError = null;
    });
    try {
      final saved = await GoalNodeEditor.show(
        context: context,
        service: widget.service,
        goalId: widget.goalId,
        contextTitle: parent?.title ?? widget.goalTitle,
        parentNodeId: parent?.id,
        node: node,
      );
      if (mounted && saved) {
        _showArchived = false; // 从已归档区添加节点后，切回当前路径，让新节点立即可见。
        if (parent != null) _collapsed.remove(parent.id);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh(); // 即使用户离开了结果未确认的编辑框，也重新查询是否已经保存。
      }
    }
  }

  Future<void> _run(
    Future<void> Function() operation, {
    GoalNode? archive,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _operationError = null;
    });
    try {
      if (!mounted) return;
      if (archive != null) {
        final confirmed = await AppConfirmDialog.show(
          context: context,
          title: '归档这个节点？',
          message: '“${archive.title}”及其全部子节点将一起归档，已有任务和执行历史会保留。可在已归档节点中恢复。',
          cancelText: '保留节点',
          confirmText: '归档',
        );
        if (!confirmed || !mounted) return;
      }
      await operation(); // 回调由节点菜单提供，实际保存仍交给 GoalService 和仓储。
    } catch (error) {
      if (mounted) {
        setState(() {
          _operationError = error is StateError
              ? '${error.message}。已重新读取路径，请确认后再操作。'
              : '暂未确认操作结果，已重新读取路径，请以最新位置为准。';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    unawaited(_missionSubscription?.cancel());
    _treeScroll.dispose();
    _treeScrollVertical.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.zero,
    decoration: BoxDecoration(
      color: widget.embedded ? context.appColors.card : context.appColors.background,
      borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
    ),
    child: FutureBuilder<List<GoalNode>>(
      key: ValueKey(widget.goalId),
      future: _nodes,
      builder: (context, snapshot) {
        final theme = Theme.of(context);
        if (_lastNodes == null &&
            !snapshot.hasData &&
            snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(AppMetrics.spaceXxl),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError && _lastNodes == null) {
          return Column(
            children: [
              const Text('暂时无法读取目标路径，已有内容会保留'),
              TextButton(onPressed: _refresh, child: const Text('重试读取路径')),
            ],
          );
        }
        if (snapshot.hasData) _lastNodes = snapshot.data;
        final nodes = _lastNodes!;
        final byId = {
          for (final node in nodes) node.id: node,
        }; // 把编号作为 key，节点对象作为值，方便查找父节点。
        final active = nodes
            .where((node) => node.archivedAt == null)
            .toList(); // where 筛选未归档节点，toList 收集为列表。
        final archived = nodes
            .where((node) => node.archivedAt != null)
            .toList();
        final showingArchive = _showArchived && archived.isNotEmpty;
        final shown = showingArchive ? archived : active;
        final roots = shown
            .where(
              (node) =>
                  node.parentNodeId == null ||
                  (showingArchive &&
                      byId[node.parentNodeId]?.archivedAt == null),
            )
            .toList();
        final children = <String?, List<GoalNode>>{};
        final siblingsByParent = <String?, List<GoalNode>>{};
        final activePositions = <String, int>{};
        final activeCounts = <String?, int>{};
        for (final node in nodes) {
          (siblingsByParent[node.parentNodeId] ??= []).add(node);
          if (node.archivedAt == null) {
            activePositions[node.id] = activeCounts[node.parentNodeId] ?? 0;
            activeCounts.update(
              node.parentNodeId,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
        }
        for (final node in shown) {
          (children[node.parentNodeId] ??= []).add(
            node,
          ); // 这个父节点还没有孩子列表时先创建，再把当前节点加入。
        }
        Set<String>? included;
        final query = _query.trim().toLowerCase();
        if (query.isNotEmpty) {
          included = <String>{};
          for (final node in shown) {
            if (!node.title.toLowerCase().contains(query) &&
                !(node.description?.toLowerCase().contains(query) ?? false)) {
              continue;
            }
            GoalNode? ancestor = node;
            while (ancestor != null && included.add(ancestor.id)) {
              ancestor = byId[ancestor.parentNodeId];
            }
          }
        }
        final entries = _visibleEntries(roots, children, included: included);
        final matchingIds = included;
        final visibleChildren = matchingIds == null
            ? children
            : {
                for (final group in children.entries)
                  group.key: group.value
                      .where((node) => matchingIds.contains(node.id))
                      .toList(),
              };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (snapshot.hasError)
              TextButton(
                onPressed: _refresh,
                child: const Text('路径刷新失败，保留当前工作区，点击重试'),
              ),
            if (shown.length > 6 || _query.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                child: ListenableBuilder(
                  listenable: _searchFocus,
                  builder: (context, _) => Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        top: AppMetrics.spaceSm,
                        bottom: AppMetrics.spaceSm,
                        child: DecoratedBox(
                          key: const Key('goal-node-search-surface'),
                          decoration: BoxDecoration(
                            color: context.appColors.card,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                            border: Border.all(
                              color: _searchFocus.hasFocus
                                  ? context.appColors.primary
                                  : context.appColors.hairline,
                              width: _searchFocus.hasFocus
                                  ? AppMetrics.strokeFocus
                                  : AppMetrics.strokeThin,
                            ),
                          ),
                        ),
                      ),
                      TextField(
                        key: const Key('goal-node-search'),
                        controller: _searchController,
                        focusNode: _searchFocus,
                        style: theme.textTheme.bodyLarge,
                        textAlignVertical: TextAlignVertical.center,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => FocusScope.of(context).unfocus(),
                        onChanged: (value) => setState(() => _query = value),
                        decoration: InputDecoration(
                          hintText: '搜索节点',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          alignLabelWithHint: false,
                          isDense: true,
                          constraints: const BoxConstraints(
                            minHeight: AppMetrics.touchTargetMin,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: AppMetrics.spaceMd,
                            vertical: AppMetrics.spaceSm,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: AppMetrics.touchTargetMin,
                            minHeight: AppMetrics.touchTargetMin,
                          ),
                          hintStyle: theme.textTheme.bodySmall,
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清除节点搜索',
                                  onPressed: () => setState(() {
                                    _searchController.clear();
                                    _query = '';
                                  }),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: AppMetrics.iconSm,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_operationError != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppMetrics.spaceSm,
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _operationError!,
                    style: TextStyle(color: context.appColors.error),
                  ),
                ),
              ),
            if (entries.isEmpty && query.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceLg),
                child: Text('没有匹配的节点', style: theme.textTheme.bodySmall),
              ),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppMetrics.spaceXxl,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.route_outlined,
                      size: AppMetrics.iconDisplay,
                      color: context.appColors.textSecondary,
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    Text(
                      '把目标分成容易着手的几部分',
                      style: theme.textTheme.titleSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      '先添加一个节点，需要时再细分。',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            LayoutBuilder(
              builder: (context, box) {
                final depth = entries.fold<int>(
                  0,
                  (max, entry) => entry.depth > max ? entry.depth : max,
                );
                final step = depth == 0
                    ? 24.0
                    : ((box.maxWidth - 180) / depth).clamp(12.0, 24.0);
                final width = (depth * step + 180).clamp(
                  box.maxWidth,
                  double.infinity,
                );
                Widget rowAt(int index) {
                  final entry = entries[index];
                  return _nodeRow(
                    entry,
                    siblingsByParent[entry.node.parentNodeId] ?? const [],
                    activePositions[entry.node.id] ?? -1,
                    activeCounts[entry.node.parentNodeId] ?? 0,
                    byId,
                    visibleChildren,
                    entry.node.archivedAt != null,
                    step,
                  );
                }

                final windowed = entries.length > _windowThreshold;
                final tree = windowed
                    ? SizedBox(
                        width: width,
                        height: (MediaQuery.sizeOf(context).height * .6)
                            .clamp(240.0, 720.0)
                            .toDouble(),
                        child: Scrollbar(
                          controller: _treeScrollVertical,
                          thumbVisibility: true,
                          child: ListView.builder(
                            key: const Key('goal-outline-window'),
                            controller: _treeScrollVertical,
                            itemCount: entries.length,
                            itemBuilder: (context, index) => rowAt(index),
                          ),
                        ),
                      )
                    : SizedBox(
                        width: width,
                        child: AppAnimatedSize(
                          alignment: Alignment.topLeft,
                          duration: AppMotion.resolve(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.curve,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var index = 0;
                                  index < entries.length;
                                  index++)
                                rowAt(index),
                            ],
                          ),
                        ),
                      );
                return Scrollbar(
                  controller: _treeScroll,
                  thumbVisibility: width > box.maxWidth || windowed,
                  child: SingleChildScrollView(
                    controller: _treeScroll,
                    scrollDirection: Axis.horizontal,
                    child: tree,
                  ),
                );
              },
            ),
            if (widget.missionService != null && widget.goal != null)
              _missionsFor(null),
            if (archived.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key('node-show-archived-${widget.goalId}'),
                  onPressed: _busy
                      ? null
                      : () => _switchArchive(!showingArchive),
                  icon: Icon(
                    showingArchive
                        ? Icons.arrow_back
                        : Icons.inventory_2_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: Text(
                    showingArchive ? '返回当前路径' : '已归档节点 · ${archived.length}',
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: context.appColors.textSecondary,
                    textStyle: theme.textTheme.labelMedium,
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _nodeRow(
    _OutlineEntry entry,
    List<GoalNode> siblings,
    int position,
    int activeSiblingCount,
    Map<String, GoalNode> byId,
    Map<String?, List<GoalNode>> children,
    bool archived,
    double step,
  ) {
    final node = entry.node;
    final hasChildren = (children[node.id] ?? []).isNotEmpty;
    final searching = _query.trim().isNotEmpty;
    final collapsed = !searching && _collapsed.contains(node.id);
    final indent = entry.depth * step;
    Widget menuLabel(
      IconData icon,
      String label, {
      bool destructive = false,
      bool enabled = true,
    }) => Row(
      children: [
        Icon(
          icon,
          size: AppMetrics.iconSm,
          color: !enabled
              ? context.appColors.onDisabled
              : destructive
              ? context.appColors.error
              : context.appColors.textSecondary,
        ),
        const SizedBox(width: AppMetrics.spaceMd),
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: !enabled
                  ? context.appColors.onDisabled
                  : destructive
                  ? context.appColors.error
                  : context.appColors.textPrimary,
            ),
          ),
        ),
      ],
    );
    final menu = Tooltip(
      key: Key('node-menu-tooltip-${node.id}'),
      message: '节点操作',
      preferBelow: false,
      child: PopupMenuButton<_NodeAction>(
        popUpAnimationStyle: AppMotion.overlayStyle(context),
        color: context.appColors.card,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        key: Key('node-menu-${node.id}'),
        tooltip: '',
        enabled: !_busy,
        icon: Icon(Icons.more_horiz, color: context.appColors.textSecondary),
        itemBuilder: (_) => archived
            ? [
                PopupMenuItem(
                  value: _NodeAction.restore,
                  enabled:
                      node.parentNodeId == null ||
                      byId[node.parentNodeId]?.archivedAt == null,
                  child: Text(
                    node.parentNodeId != null &&
                            byId[node.parentNodeId]?.archivedAt != null
                        ? '请先恢复父节点'
                        : '恢复节点及子节点',
                  ),
                ),
              ]
            : [
                if (widget.missionService != null &&
                    widget.goal?.status == GoalStatus.active)
                  PopupMenuItem(
                    key: Key('node-create-mission-menu-${node.id}'),
                    value: _NodeAction.createMission,
                    child: menuLabel(Icons.add_task_outlined, '建任务'),
                  ),
                PopupMenuItem(
                  value: _NodeAction.add,
                  child: menuLabel(Icons.subdirectory_arrow_right, '添加子节点'),
                ),
                PopupMenuItem(
                  value: _NodeAction.edit,
                  child: menuLabel(Icons.edit_outlined, '编辑名称与说明'),
                ),
                if (RecordScope.maybeOf(context) != null)
                  PopupMenuItem(
                    value: _NodeAction.summary,
                    child: menuLabel(Icons.auto_awesome_outlined, '节点摘要'),
                  ),
                PopupMenuItem(
                  value: _NodeAction.up,
                  enabled: position > 0,
                  child: menuLabel(
                    Icons.arrow_upward,
                    '上移',
                    enabled: position > 0,
                  ),
                ),
                PopupMenuItem(
                  value: _NodeAction.down,
                  enabled: position >= 0 && position < activeSiblingCount - 1,
                  child: menuLabel(
                    Icons.arrow_downward,
                    '下移',
                    enabled: position >= 0 && position < activeSiblingCount - 1,
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: _NodeAction.archive,
                  child: menuLabel(
                    Icons.archive_outlined,
                    '归档节点及子节点',
                    destructive: true,
                  ),
                ),
                if (AssistantEntryScope.maybeOf(context) != null)
                  PopupMenuItem(
                    value: _NodeAction.assistant,
                    child: menuLabel(Icons.auto_awesome_outlined, '安排下一步'),
                  ),
              ],
        onSelected: (action) {
          switch (action) {
            case _NodeAction.summary:
              unawaited(
                showAnalysisSummary(
                  context,
                  scope: AnalysisScope.node,
                  id: node.id,
                  title: node.title,
                ),
              );
            case _NodeAction.assistant:
              unawaited(
                openAssistant(
                  context,
                  nodeId: node.id,
                  prompt: '先看看这个节点已有的任务和记录。告诉我接下来可以继续哪项任务；没有合适的，请提出一项可确认的安排。',
                ),
              );
            case _NodeAction.createMission:
              final section = _taskSections[node.id]?.currentState;
              if (section != null) unawaited(section.createMission());
            case _NodeAction.add:
              unawaited(_edit(parent: node));
            case _NodeAction.edit:
              unawaited(_edit(node: node, parent: byId[node.parentNodeId]));
            case _NodeAction.up:
              unawaited(
                _run(
                  () => widget.service.moveNode(
                    node,
                    siblings: siblings,
                    upward: true,
                  ),
                ),
              );
            case _NodeAction.down:
              unawaited(
                _run(
                  () => widget.service.moveNode(
                    node,
                    siblings: siblings,
                    upward: false,
                  ),
                ),
              );
            case _NodeAction.archive:
              unawaited(
                _run(() => widget.service.archiveNode(node.id), archive: node),
              );
            case _NodeAction.restore:
              unawaited(_run(() => widget.service.restoreNode(node.id)));
          }
        },
      ),
    );
    Future<void> toggleChildren() async {
      if (!mounted) return;
      setState(() {
        if (collapsed) {
          _collapsed.remove(node.id);
        } else {
          _collapsed.add(node.id);
        }
      });
    }

    final treeToggle = hasChildren
        ? IconButton(
            key: Key('node-expand-${node.id}'),
            tooltip: searching
                ? '搜索中显示匹配分支'
                : '${collapsed ? '展开' : '收起'}子节点：${node.title}',
            onPressed: searching ? null : toggleChildren,
            icon: AnimatedRotation(
              turns: collapsed ? 0 : .25,
              duration: AppMotion.resolve(context, AppMotion.quick),
              curve: AppMotion.curve,
              child: Icon(
                Icons.chevron_right,
                size: AppMetrics.iconMd,
                color: context.appColors.primary,
              ),
            ),
          )
        : null;
    final annotation = [
      if (archived && node.parentNodeId != null)
        '原位置 · ${byId[node.parentNodeId]?.title ?? widget.goalTitle}',
    ].join(' · ');
    return Padding(
      key: Key('node-row-${node.id}'),
      padding: EdgeInsets.only(top: entry.depth == 0 ? AppMetrics.spaceXs : 0),
      child: CustomPaint(
        foregroundPainter: _TreeGuidePainter(
          entry.guides,
          hasChildren && !collapsed,
          step,
          context.appColors.outline,
        ),
        child: Padding(
          padding: EdgeInsets.only(left: indent),
          child: Material(
            key: Key('node-surface-${node.id}'),
            color: entry.depth == 0
                ? context.appColors.surfaceMuted.withValues(alpha: .65)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('node-press-${node.id}'),
              onTap: hasChildren
                  ? toggleChildren
                  : widget.missionService != null
                  ? () => _taskSections[node.id]?.currentState?.toggleTasks()
                  : null,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              onLongPress: archived || _busy
                  ? null
                  : () => _edit(node: node, parent: byId[node.parentNodeId]),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: _nodeRowPadding,
                    ),
                    child: widget.missionService != null && widget.goal != null
                        ? _missionsFor(
                            node,
                            leading: treeToggle,
                            onToggleChildren: hasChildren
                                ? toggleChildren
                                : null,
                            childrenExpanded: !collapsed,
                            trailing: menu,
                            annotation: annotation,
                          )
                        : Semantics(
                            button: hasChildren,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox.square(
                                      dimension:
                                          GoalMissionsSection.markerExtent,
                                      child:
                                          treeToggle ??
                                          Icon(
                                            Icons.radio_button_unchecked,
                                            size: AppMetrics.iconSm,
                                            color: context.appColors.outline,
                                          ),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: AppMetrics.spaceMd,
                                        ),
                                        child: Text(
                                          node.title,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.labelLarge,
                                        ),
                                      ),
                                    ),
                                    menu,
                                  ],
                                ),
                                if (annotation.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: AppMetrics.touchTargetMin,
                                    ),
                                    child: Text(
                                      annotation,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodyMedium,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                  ),
                  if (widget.missionService == null &&
                      RecordScope.maybeOf(context) != null)
                    _nodeRecords(node),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _nodeRecords(GoalNode node) =>
      RelatedRecordsEntry(goalId: widget.goalId, nodeId: node.id);

  Widget _missionsFor(
    GoalNode? node, {
    Widget? leading,
    VoidCallback? onToggleChildren,
    bool? childrenExpanded,
    Widget? trailing,
    String? annotation,
  }) => GoalMissionsSection(
    leading: leading,
    onToggleChildren: onToggleChildren,
    childrenExpanded: childrenExpanded,
    trailing: trailing,
    annotation: annotation,
    relatedContent: node != null && RecordScope.maybeOf(context) != null
        ? _nodeRecords(node)
        : null,
    key: _taskSections.putIfAbsent(
      node?.id ?? 'goal-only',
      () => GlobalKey<GoalMissionsSectionState>(),
    ),
    goal: widget.goal!,
    node: node,
    service: widget.missionService!,
    missions: _directMissions.putIfAbsent(
      node?.id,
      () => _missionsByNode!.then((groups) => groups[node?.id] ?? []),
    ),
    directOnly: true,
    onRefresh: _refresh,
  );

  Future<void> _switchArchive(bool show) async {
    if (!mounted) return;
    setState(() {
      _showArchived = show;
      _query = '';
      _searchController.clear();
    });
  }

  List<_OutlineEntry> _visibleEntries(
    List<GoalNode> roots,
    Map<String?, List<GoalNode>> children, {
    Set<String>? included,
  }) {
    final pending = <_OutlineEntry>[];
    for (var index = roots.length - 1; index >= 0; index--) {
      pending.add(_OutlineEntry(roots[index], const []));
    }
    final result = <_OutlineEntry>[];
    while (pending.isNotEmpty) {
      final entry = pending.removeLast();
      if (included != null && !included.contains(entry.node.id)) continue;
      result.add(entry);
      if (included == null && _collapsed.contains(entry.node.id)) continue;
      final group = (children[entry.node.id] ?? const <GoalNode>[])
          .where((node) => included == null || included.contains(node.id))
          .toList();
      for (var index = group.length - 1; index >= 0; index--) {
        pending.add(
          _OutlineEntry(group[index], [
            ...entry.guides,
            index < group.length - 1,
          ]),
        );
      }
    }
    return result;
  }
}

enum _NodeAction {
  summary,
  assistant,
  createMission,
  add,
  edit,
  up,
  down,
  archive,
  restore,
}

class _OutlineEntry {
  const _OutlineEntry(this.node, this.guides);
  final GoalNode node;
  final List<bool> guides;
  int get depth => guides.length;
}

class _TreeGuidePainter extends CustomPainter {
  const _TreeGuidePainter(this.guides, this.expanded, this.step, this.outline);
  final List<bool> guides;
  final bool expanded;
  final double step;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final markerCenterX = GoalMissionsSection.markerExtent / 2;
    final markerCenterY =
        _nodeRowPadding + GoalMissionsSection.markerExtent / 2;
    final paint = Paint()
      ..color = outline.withValues(alpha: .55)
      ..strokeWidth = 1;
    for (var level = 0; level < guides.length; level++) {
      final x = markerCenterX + level * step;
      final current = level == guides.length - 1;
      if (current || guides[level]) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, current && !guides[level] ? markerCenterY : size.height),
          paint,
        );
      }
      if (current) {
        canvas.drawLine(
          Offset(x, markerCenterY),
          Offset(x + step - 10, markerCenterY),
          paint,
        );
      }
    }
    if (expanded) {
      final x = markerCenterX + guides.length * step;
      canvas.drawLine(
        Offset(x, markerCenterY + 10),
        Offset(x, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TreeGuidePainter oldDelegate) =>
      !listEquals(guides, oldDelegate.guides) ||
      expanded != oldDelegate.expanded ||
      step != oldDelegate.step ||
      outline != oldDelegate.outline;
}
