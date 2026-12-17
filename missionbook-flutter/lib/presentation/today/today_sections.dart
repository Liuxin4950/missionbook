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

  int get _lastPage =>
      widget.items.isEmpty ? 0 : (widget.items.length - 1) ~/ 50;

  /// 分页页码必须夹在当前列表范围内：刷新后条目变少时沿用旧页会渲染出空列表。
  int get _pageInRange => _page.clamp(0, _lastPage);

  @override
  void didUpdateWidget(covariant _FlexibleMissionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_expanded) {
      _page = 0;
    } else {
      _page = _pageInRange;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = _pageInRange;
    final hasMore = widget.items.length > _previewCount;
    final visibleItems = _expanded
        ? widget.items.skip(page * 50).take(50)
        : widget.items.take(_previewCount);
    return LayoutBuilder(
      builder: (context, box) {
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
                    AppInteractiveSurface(
                      onTap: widget.onCreate,
                      minHeight: 32,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: AppMetrics.iconSm,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: AppMetrics.spaceSm),
                          Text(
                            '添加自选任务',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (widget.items.isEmpty)
                  const AppEmptyState(
                    title: '这一天还没有自选任务',
                    asset: 'assets/illustrations/flexible-plan.png',
                    illustrationKey: Key('today-flexible-empty-illustration'),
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
                          onPressed: page == 0
                              ? null
                              : () => setState(() => _page = page - 1),
                          child: const Text('上一页自选任务'),
                        ),
                        Text('每页 50 项，共 ${widget.items.length} 项'),
                        TextButton(
                          onPressed: (page + 1) * 50 >= widget.items.length
                              ? null
                              : () => setState(() => _page = page + 1),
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
                            onPressed: () => setState(() {
                              _expanded = !_expanded;
                              if (!_expanded) _page = 0;
                            }),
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
        hint: missionOpenLabel(item.source.phase),
        onTap: onTap,
        // 外层 bottom: 8 只负责行间距，不能替代背景与图标/文字之间的距离。
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceMd,
            vertical: AppMetrics.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [Expanded(child: _MissionDetails(item: item))],
          ),
        ),
      ),
    );
  }
}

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

class _MissionDetails extends StatelessWidget {
  const _MissionDetails({required this.item});

  final display.TodayMissionItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metaStyle = _todayMetadataStyle(context);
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
          if (item.source.mission.location case final location?) ...[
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
          item.source.mission.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _todayTitleStyle(context).copyWith(
            fontWeight: FontWeight.w600,
            color: item.isCancelled
                ? colors.onSurfaceVariant
                : colors.onSurface,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        if (item.source.mission.location == null)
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

  final MissionDetail action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final semantics = '待补材料，${action.mission.title}';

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
                        action.mission.title,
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
