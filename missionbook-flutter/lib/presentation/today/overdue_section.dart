import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/mission_entities.dart';
import 'today_display.dart' as display;

/// 今天视图的「待重新安排」入口：摘要按需展开，条目复用任务详情、
/// 编辑、补做与补记入口；单独展示，不计入今天负荷。
class OverdueMissionsSection extends StatelessWidget {
  const OverdueMissionsSection({
    super.key,
    required this.summary,
    required this.expanded,
    required this.page,
    required this.loading,
    required this.error,
    required this.onToggle,
    required this.onOpenMission,
    required this.onRetry,
    this.onLoadMore,
    this.onOpenAssistant,
  });

  final OverdueMissionSummary summary;
  final bool expanded;
  final OverdueMissionPage? page;
  final bool loading;
  final String? error;
  final VoidCallback onToggle;
  final ValueChanged<String> onOpenMission;
  final VoidCallback onRetry;
  final VoidCallback? onLoadMore;
  final ValueChanged<MissionDetail>? onOpenAssistant;

  String _dateLabel(String date) {
    final parsed = DateTime.tryParse('${date}T00:00:00Z');
    if (parsed == null) return date;
    return display.scheduleDateLabel(parsed);
  }

  String _summaryDates() {
    final dates = summary.dates;
    if (dates.isEmpty) return '';
    final shown = dates
        .take(summary.hasMoreDates ? 2 : dates.length)
        .map(_dateLabel)
        .join('、');
    return summary.hasMoreDates ? '$shown 等' : shown;
  }

  @override
  Widget build(BuildContext context) {
    if (summary.total <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final items = page?.items ?? const <MissionDetail>[];
    final canMore = page?.hasMore ?? false;
    return Material(
      key: const Key('today-overdue-section'),
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceSm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text('待重新安排', style: theme.textTheme.titleSmall),
                      ),
                      Text(
                        '原计划 ${_summaryDates()} · 共 ${summary.total} 项',
                        key: const Key('today-overdue-summary'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  key: const Key('today-overdue-toggle'),
                  onPressed: onToggle,
                  style: TextButton.styleFrom(
                    textStyle: theme.textTheme.labelSmall,
                    minimumSize: const Size(0, AppMetrics.touchTargetMin),
                  ),
                  icon: Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: AppMetrics.iconSm,
                  ),
                  iconAlignment: IconAlignment.end,
                  label: Text(expanded ? '收起' : '展开'),
                ),
              ],
            ),
            if (expanded) ...[
              if (error != null && items.isEmpty)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: context.appColors.error,
                        ),
                      ),
                    ),
                    TextButton(onPressed: onRetry, child: const Text('重试')),
                  ],
                )
              else ...[
                if (items.isEmpty && loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                for (final detail in items)
                  _OverdueMissionRow(
                    detail: detail,
                    dateLabel: _dateLabel(detail.schedule.scheduledDate),
                    onTap: () => onOpenMission(detail.mission.id),
                    onAssistant: onOpenAssistant == null
                        ? null
                        : () => onOpenAssistant!(detail),
                  ),
                if (error != null && items.isNotEmpty)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.appColors.error,
                          ),
                        ),
                      ),
                      TextButton(onPressed: onRetry, child: const Text('重试')),
                    ],
                  ),
                if (loading && items.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
                    child: LinearProgressIndicator(),
                  ),
                if (canMore && !loading)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const Key('today-overdue-load-more'),
                      onPressed: onLoadMore,
                      child: Text('加载更多（已显示 ${items.length} / ${page!.total}）'),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _OverdueMissionRow extends StatelessWidget {
  const _OverdueMissionRow({
    required this.detail,
    required this.dateLabel,
    required this.onTap,
    this.onAssistant,
  });

  final MissionDetail detail;
  final String dateLabel;
  final VoidCallback onTap;
  final VoidCallback? onAssistant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final location = detail.mission.location;
    final meta =
        '原计划 $dateLabel · 计划 ${detail.schedule.plannedDurationMinutes} 分钟'
        '${location == null ? '' : ' · $location'}';
    final label = '待重新安排，${detail.mission.title}，$meta';
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: label,
      hint: '打开任务',
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('overdue-row-${detail.mission.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceXs,
              vertical: AppMetrics.spaceSm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        detail.mission.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        meta,
                        key: ValueKey(
                          'overdue-original-date-${detail.mission.id}',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (onAssistant != null)
                  TextButton(
                    key: ValueKey('overdue-replan-${detail.mission.id}'),
                    onPressed: onAssistant,
                    style: TextButton.styleFrom(
                      textStyle: theme.textTheme.labelSmall,
                      minimumSize: const Size(0, AppMetrics.touchTargetMin),
                    ),
                    child: const Text('重排'),
                  ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: AppMetrics.iconMd,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
