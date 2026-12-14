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
    required this.goal,
    this.embedded = false,
    this.active = true,
    this.missionService,
  });

  final GoalService service;
  final Goal goal;
  final bool embedded; // 放进列表白卡时为 true，不再叠加一层外卡片。
  final bool active;
  final MissionService? missionService;

  @override
  State<GoalOutlineSection> createState() => GoalOutlineSectionState();
}

class GoalOutlineSectionState extends State<GoalOutlineSection>
    with WidgetsBindingObserver {
  late Future<_Outline> _nodes;
  _Outline? _lastNodes;
  StreamSubscription<void>? _subscription;
  StreamSubscription<void>? _missionSubscription;
  Future<List<MissionDetail>>? _pendingMissions;
  Map<String?, List<MissionDetail>>? _missions;
  bool _missionsFailed = false;
  final _taskSections = <String, GlobalKey<GoalMissionsSectionState>>{};

  static const _windowThreshold = 60;

  final _collapsed = <String>{}; // 只保存界面折叠选择，不写入节点表。
  final _treeScroll = ScrollController();
  final _treeScrollVertical = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: '目标节点搜索');
  bool _showArchived = false;
  bool _busy = false;
  String? _operationError;
  Future<void> addRootNode() => _edit(); // 目标进度行的加号复用此入口。

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
  }

  void _listen() {
    _missions = null;
    _pendingMissions = null;
    _missionsFailed = false;
    _nodes = widget.active ? _load() : Future.value(_Outline(const []));
    _subscription = widget.service.changes.listen((_) => _refresh());
    _missionSubscription = widget.missionService?.changes.listen(
      (_) => _loadMissions(),
    );
    _loadMissions();
  }

  Future<void> _loadMissions() async {
    final service = widget.missionService;
    if (!mounted || !widget.active || service == null) return;
    final request = _pendingMissions = service.findForGoalAndReconcile(
      widget.goal.id,
    );
    try {
      final records = await request;
      if (!mounted || request != _pendingMissions) return;
      final groups = <String?, List<MissionDetail>>{};
      for (final detail in records) {
        (groups[detail.mission.goalNodeId] ??= []).add(detail);
      }
      for (final group in groups.values) {
        group.sort(compareGoalMissions);
      }
      setState(() {
        _missions = groups;
        _missionsFailed = false;
      });
    } catch (_) {
      if (mounted && request == _pendingMissions) {
        setState(() => _missionsFailed = true);
      }
    }
  }

  Future<_Outline> _load() {
    final result = widget.service.reader
        .findNodes(widget.goal.id)
        .then(_Outline.new);
    result.ignore(); // 节点树尚未挂载时也由 FutureBuilder 接手错误。
    return result;
  }

  void _refresh() {
    if (mounted && widget.active) {
      setState(() {
        _nodes = _load();
      });
    }
  }

  @override
  void didUpdateWidget(covariant GoalOutlineSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service ||
        oldWidget.goal.id != widget.goal.id ||
        oldWidget.missionService != widget.missionService) {
      unawaited(_subscription?.cancel());
      unawaited(_missionSubscription?.cancel());
      _collapsed.clear();
      _showArchived = false;
      _operationError = null;
      _searchController.clear();
      _lastNodes = null;
      _taskSections.clear();
      _listen();
    } else if (widget.active && !oldWidget.active) {
      _refresh();
      _loadMissions();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) {
      _refresh();
      _loadMissions();
    }
  }

  Future<void> _edit({GoalNode? node, GoalNode? parent}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _operationError = null;
    });
    final goalId = widget.goal.id;
    try {
      final saved = await GoalNodeEditor.show(
        context: context,
        service: widget.service,
        goalId: widget.goal.id,
        contextTitle: parent?.title ?? widget.goal.title,
        parentNodeId: parent?.id,
        node: node,
      );
      if (!mounted || goalId != widget.goal.id) return;
      if (saved) {
        _showArchived = false; // 从已归档区添加节点后，切回当前路径，让新节点立即可见。
        if (parent != null) _collapsed.remove(parent.id);
      } else {
        _refresh(); // 编辑框关闭时结果可能未确认。保存成功则由服务通知刷新。
      }
    } finally {
      if (mounted) setState(() => _busy = false);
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
    final goalId = widget.goal.id;
    try {
      if (archive != null) {
        final confirmed = await AppConfirmDialog.show(
          context: context,
          title: '归档这个节点？',
          message: '“${archive.title}”及其全部子节点将一起归档，已有任务和执行历史会保留。可在已归档节点中恢复。',
          cancelText: '保留节点',
          confirmText: '归档',
        );
        if (!confirmed || !mounted || goalId != widget.goal.id) return;
      }
      await operation(); // 回调由节点菜单提供，实际保存仍交给 GoalService 和仓储。
    } catch (error) {
      if (mounted && widget.goal.id == goalId) {
        _operationError = error is StateError
            ? '${error.message}。已重新读取路径，请确认后再操作。'
            : '暂未确认操作结果，已重新读取路径，请以最新位置为准。';
        _refresh();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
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
      color: widget.embedded
          ? context.appColors.card
          : context.appColors.background,
      borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
    ),
    child: FutureBuilder<_Outline>(
      key: ValueKey((widget.goal.id, widget.service)),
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
        final tree = _lastNodes!;
        final archived = tree.archived;
        final showingArchive = _showArchived && archived.isNotEmpty;
        final shown = showingArchive ? archived : tree.active;
        final query = _searchController.text.trim().toLowerCase();
        final children = tree.visibleChildren(shown, query);
        final entries = _visibleEntries(children);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (snapshot.hasError)
              TextButton(
                onPressed: _refresh,
                child: const Text('路径刷新失败，保留当前工作区，点击重试'),
              ),
            if (shown.length > 6 || _searchController.text.isNotEmpty)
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
                        onChanged: (_) => setState(() {}),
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
                          suffixIcon: _searchController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清除节点搜索',
                                  onPressed: () => setState(() {
                                    _searchController.clear();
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
                  return _nodeRow(entry, tree, step);
                }

                final windowed = entries.length > _windowThreshold;
                final content = windowed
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
                              for (
                                var index = 0;
                                index < entries.length;
                                index++
                              )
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
                    child: content,
                  ),
                );
              },
            ),
            if (widget.missionService != null) _missionsFor(null),
            if (archived.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: Key('node-show-archived-${widget.goal.id}'),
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

  Widget _nodeRow(_OutlineEntry entry, _Outline tree, double step) {
    final node = entry.node;
    final parent = tree.byId[node.parentNodeId];
    final archived = node.archivedAt != null;
    final hasChildren = entry.hasChildren;
    final position = tree.position[node.id] ?? -1;
    final canMoveDown =
        position >= 0 &&
        position + 1 < (tree.activeCounts[node.parentNodeId] ?? 0);
    final searching = _searchController.text.trim().isNotEmpty;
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
                      node.parentNodeId == null || parent?.archivedAt == null,
                  child: Text(
                    node.parentNodeId != null && parent?.archivedAt != null
                        ? '请先恢复父节点'
                        : '恢复节点及子节点',
                  ),
                ),
              ]
            : [
                if (widget.missionService != null &&
                    widget.goal.status == GoalStatus.active)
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
                  enabled: canMoveDown,
                  child: menuLabel(
                    Icons.arrow_downward,
                    '下移',
                    enabled: canMoveDown,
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
              unawaited(_edit(node: node, parent: parent));
            case _NodeAction.up:
            case _NodeAction.down:
              unawaited(
                _run(
                  () => widget.service.moveNode(
                    node,
                    siblings: tree.siblings[node.parentNodeId]!,
                    upward: action == _NodeAction.up,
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
        '原位置 · ${parent?.title ?? widget.goal.title}',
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
                  : () => _edit(node: node, parent: parent),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: _nodeRowPadding,
                    ),
                    child: widget.missionService != null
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
      RelatedRecordsEntry(goalId: widget.goal.id, nodeId: node.id);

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
    goal: widget.goal,
    node: node,
    service: widget.missionService!,
    missions: _missions == null ? null : _missions![node?.id] ?? const [],
    failed: _missionsFailed,
    onRefresh: _loadMissions,
  );

  void _switchArchive(bool show) {
    if (!mounted) return;
    setState(() {
      _showArchived = show;
      _searchController.clear();
    });
  }

  List<_OutlineEntry> _visibleEntries(Map<String?, List<GoalNode>> children) {
    final searching = _searchController.text.trim().isNotEmpty;
    final pending = [
      for (final root in (children[null] ?? const <GoalNode>[]).reversed)
        _OutlineEntry(root, const [], children.containsKey(root.id)),
    ];
    final result = <_OutlineEntry>[];
    while (pending.isNotEmpty) {
      final entry = pending.removeLast();
      result.add(entry);
      if (!searching && _collapsed.contains(entry.node.id)) continue;
      final group = children[entry.node.id] ?? const <GoalNode>[];
      for (var index = group.length - 1; index >= 0; index--) {
        pending.add(
          _OutlineEntry(group[index], [
            ...entry.guides,
            index < group.length - 1,
          ], children.containsKey(group[index].id)),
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

/// 只在节点查询返回时建立索引。排序必须包含归档项，搜索和折叠只影响展示。
class _Outline {
  _Outline(List<GoalNode> nodes) {
    for (final node in nodes) {
      byId[node.id] = node;
      (siblings[node.parentNodeId] ??= []).add(node);
      if (node.archivedAt != null) {
        archived.add(node);
      } else {
        active.add(node);
        final index = activeCounts[node.parentNodeId] ?? 0;
        position[node.id] = index;
        activeCounts[node.parentNodeId] = index + 1;
      }
    }
  }

  final byId = <String, GoalNode>{};
  final siblings = <String?, List<GoalNode>>{};
  final active = <GoalNode>[];
  final archived = <GoalNode>[];
  final position = <String, int>{};
  final activeCounts = <String?, int>{};

  Map<String?, List<GoalNode>> visibleChildren(
    List<GoalNode> shown,
    String query,
  ) {
    final included = <String>{};
    if (query.isNotEmpty) {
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
    final children = <String?, List<GoalNode>>{};
    for (final node in shown) {
      if (query.isNotEmpty && !included.contains(node.id)) continue;
      // 归档子树的父节点可能仍在当前路径，这种子树独立显示为根。
      final parent =
          node.archivedAt != null && byId[node.parentNodeId]?.archivedAt == null
          ? null
          : node.parentNodeId;
      (children[parent] ??= []).add(node);
    }
    return children;
  }
}

class _OutlineEntry {
  const _OutlineEntry(this.node, this.guides, this.hasChildren);
  final bool hasChildren;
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
