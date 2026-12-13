part of 'today_page.dart';

class _FlexibleMissionSection extends StatefulWidget {
  const _FlexibleMissionSection({
    required this.items, // 今天页已加载并转换的完整自选任务列表。
    required this.onOpenMission, // 用户点击后交回页面打开详情。
    required this.onCreate, // 用户点击添加后交回页面打开创建表单。
  });

  final List<display.TodayMissionItem> items;
  final ValueChanged<String> onOpenMission;
  final VoidCallback onCreate;

  @override
  State<_FlexibleMissionSection> createState() =>
      _FlexibleMissionSectionState();
}

class _FlexibleMissionSectionState extends State<_FlexibleMissionSection> {
  static const _previewCount = 3;
  bool _expanded = false;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 折叠只影响排版，完整数据仍由 widget.items 提供，不再查询或转换。
    final hasMore = widget.items.length > _previewCount;
    final visibleItems = _expanded
        ? widget.items.skip(_page * 50).take(50)
        : widget.items.take(_previewCount);
    return LayoutBuilder(
      builder: (context, box) {
        // 同一列的分区取同一级内边距，卡头动作才能和日期带各靠一端对齐。
        final inset = todaySectionInset(box.maxWidth);
        return Material(
          key: const Key('today-flexible-section'),
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              inset,
              AppMetrics.spaceMd,
              inset,
              AppMetrics.spaceMd,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text('自选时间', style: theme.textTheme.labelLarge),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: widget.onCreate,
                      style: TextButton.styleFrom(
                        textStyle: theme.textTheme.labelSmall,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppMetrics.spaceSm,
                        ),
                      ),
                      icon: const Icon(
                        Icons.add_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('添加自选任务'),
                    ),
                  ],
                ),
                // 没有自选任务时同样保留标题，空态与固定区用同一套插画排版；
                // 创建入口仍在卡头右侧，空态里不再重复放按钮。
                if (widget.items.isEmpty)
                  const AppEmptyState(
                    title: '这一天还没有自选任务',
                    asset: 'assets/illustrations/flexible-plan.png',
                    illustrationKey: Key('today-flexible-empty-illustration'),
                    // 与固定区空态同一间距，两张空卡的高度差只剩创建按钮。
                    illustrationGap: AppMetrics.spaceSm,
                  )
                else ...[
                  for (final item in visibleItems)
                    Column(
                      key: ValueKey('flexible-row-${item.id}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _FlexibleMissionRow(
                          item: item,
                          onTap: () => widget.onOpenMission(item.id),
                        ),
                      ],
                    ),
                  if (_expanded && widget.items.length > 50)
                    Wrap(
                      spacing: AppMetrics.spaceSm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _page == 0
                              ? null
                              : () => setState(() => _page--),
                          child: const Text('上一页自选任务'),
                        ),
                        Text('每页 50 项，共 ${widget.items.length} 项'),
                        TextButton(
                          onPressed: (_page + 1) * 50 >= widget.items.length
                              ? null
                              : () => setState(() => _page++),
                          child: const Text('下一页自选任务'),
                        ),
                      ],
                    ),
                  if (hasMore)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: MergeSemantics(
                        child: Semantics(
                          expanded: _expanded,
                          child: TextButton.icon(
                            key: const Key('flexible-missions-toggle'),
                            onPressed: () =>
                                setState(() => _expanded = !_expanded),
                            style: TextButton.styleFrom(
                              textStyle: theme.textTheme.labelSmall,
                              minimumSize: const Size(48, 48),
                            ),
                            icon: Icon(
                              _expanded ? Icons.expand_less : Icons.expand_more,
                              size: AppMetrics.iconSm,
                            ),
                            label: Text(
                              _expanded ? '收起' : '展开全部（${widget.items.length}）',
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

// 自选任务行只负责展示与详情入口。
class _FlexibleMissionRow extends StatelessWidget {
  const _FlexibleMissionRow({required this.item, required this.onTap});

  final display.TodayMissionItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: ValueKey('mission-${item.id}'),
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      child: _MissionDetailLink(
        label: _missionSemanticsLabel(item),
        hint: missionOpenLabel(item.phase),
        onTap: onTap,
        // 留白放在点击容器内部，悬停、按下和键盘焦点的底色都会包住留白。
        // 外层 bottom: 8 只负责行间距，不能替代背景与图标/文字之间的距离。
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceMd,
            vertical: AppMetrics.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              MissionPhaseIcon(phase: item.phase),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(child: _MissionDetails(item: item)),
            ],
          ),
        ),
      ),
    );
  }
}

// 固定、自选、取消项共用的阅读入口；不改变原行高和时间轴测量。
// InkWell 提供触屏、键盘焦点和 Enter 动作，外层 Semantics 提供完整标题与读屏点击。
class _MissionDetailLink extends StatelessWidget {
  const _MissionDetailLink({
    required this.label,
    required this.hint,
    required this.onTap,
    required this.child,
  });

  final String label;
  final String hint;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      hint: hint,
      button: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          child: child,
        ),
      ),
    );
  }
}

// 自选任务文字已由显示转换函数准备好。
// 这是布局复用，不做类型转换、分组或查询。
class _MissionDetails extends StatelessWidget {
  const _MissionDetails({required this.item});

  final display.TodayMissionItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metaStyle = _todayMetadataStyle(context);
    // 状态取主文字色，计划时长与地点保持次级说明；同一行在窄屏内省略。
    final meta = Text.rich(
      TextSpan(
        children: [
          if (item.statusLabel case final status?)
            TextSpan(
              text: '$status · ',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurface,
              ),
            ),
          TextSpan(text: '计划 ${item.plannedDurationLabel}'),
          if (item.location case final location?) ...[
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: AppMetrics.spaceSm,
                  end: AppMetrics.spaceXs,
                ),
                child: Icon(
                  Icons.place_outlined,
                  size: AppMetrics.iconSm,
                  color: metaStyle.color,
                ),
              ),
            ),
            TextSpan(text: location),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: metaStyle,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _todayTitleStyle(context).copyWith(
            fontWeight: FontWeight.w600,
            // 已取消由分区和状态文字表达，保留可阅读的完整标题。
            color: item.isCancelled
                ? colors.onSurfaceVariant
                : colors.onSurface,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        if (item.location == null)
          meta
        else
          KeyedSubtree(
            key: ValueKey('mission-location-${item.id}'),
            child: meta,
          ),
        if (item.timeZoneLabel != null)
          Text(item.timeZoneLabel!, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

// 任务名按日程行的强调级别加粗；同级任务保持一致，系统字体缩放照常生效。
TextStyle _todayTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleSmall!;

TextStyle _todayMetadataStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall!;

class _TodayNextAction extends StatelessWidget {
  const _TodayNextAction({
    super.key,
    required this.action,
    required this.onTap,
  });

  final display.TodayNextAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final semantics = '待补材料，${action.title}';

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: semantics,
      hint: '打开任务',
      onTap: onTap,
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        child: InkWell(
          key: const Key('today-next-action'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceLg,
              vertical: AppMetrics.spaceMd,
            ),
            child: Row(
              children: [
                Container(
                  width: AppMetrics.strokeFocus,
                  height: AppMetrics.actionMinHeight,
                  decoration: BoxDecoration(
                    color: colors.tertiary,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '待补材料',
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: colors.tertiary),
                      ),
                      Text(
                        action.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
