import '../../../domain/entities/record_entities.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../records/shared/record_shared.dart';
import '../../records/list/records_page.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_inputs.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/detail_pane.dart';

import '../../../application/missions/mission_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/rules/execution_event_rules.dart';
import '../detail/mission_detail_page.dart';
import '../record/mission_record_workspace.dart';
import '../shared/mission_execution_display.dart';
import '../shared/mission_display_widgets.dart';
import '../../attachments/attachment_image_widgets.dart';

/// 执行历史与取消记录分开读取。没有 END 的任务通过“当前任务”恢复执行。
class MissionHistoryPage extends StatefulWidget {
  const MissionHistoryPage({
    super.key,
    required this.service,
    this.active = true,
    this.pageSize = 30,
  }) : assert(pageSize >= 1 && pageSize <= 100, '每页数量必须在 1 到 100 之间');
  final MissionService service;
  final bool active;

  /// 每页加载的记录数；默认 30，测试可缩小以便验证分页边界。
  final int pageSize;
  @override
  State<MissionHistoryPage> createState() => _MissionHistoryPageState();
}

enum _HistoryLoad { idle, refreshing, appending, refreshFailed, appendFailed }

class _MissionHistoryPageState extends State<MissionHistoryPage>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _changes;
  bool _cancelled = false;
  List<MissionDetail>? _records;
  int _total = 0;
  int? _nextOffset;
  _HistoryLoad _load = _HistoryLoad.idle;
  int _generation = 0;
  // 服务一次提交可能连发多条通知，用变更版本号去重，避免重复读取。
  int _lastHandledRevision = -1;
  final _thumbnails = <String, Future<Uint8List>>{};

  void _reset() {
    _generation++;
    _records = null;
    _total = 0;
    _nextOffset = null;
    _load = _HistoryLoad.idle;
  }

  void _selectCancelled(bool value) {
    if (_cancelled == value) return;
    setState(() {
      _cancelled = value;
      _reset();
    });
    unawaited(_refresh());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
    unawaited(_refresh());
  }

  void _listen() {
    unawaited(_changes?.cancel());
    _changes = widget.service.changes.listen((_) {
      if (widget.service.changeRevision != _lastHandledRevision) {
        unawaited(_refresh());
      }
    });
  }

  @override
  void didUpdateWidget(covariant MissionHistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.service != widget.service;
    if (changed) {
      _reset();
      _thumbnails.clear();
      _listen();
    }
    if (changed || !oldWidget.active && widget.active) unawaited(_refresh());
  }

  Future<void> _refresh() => _read(append: false);
  Future<void> _loadMore() => _read(append: true);

  /// 刷新覆盖旧请求，追加只读取下一页。失败时保留上次成功的数据与偏移。
  Future<void> _read({required bool append}) async {
    if (!widget.active) return;
    if (append &&
        (_nextOffset == null ||
            _load == _HistoryLoad.appending ||
            _load == _HistoryLoad.refreshing)) {
      return;
    }
    final offset = append ? _nextOffset! : 0;
    final existing = _records ?? const <MissionDetail>[];
    final limit = append
        ? widget.pageSize
        : math.min(100, math.max(widget.pageSize, existing.length));
    final generation = ++_generation;
    _lastHandledRevision = widget.service.changeRevision;
    setState(
      () => _load = append ? _HistoryLoad.appending : _HistoryLoad.refreshing,
    );
    try {
      final readPage = _cancelled
          ? widget.service.reader.findCancelledPage
          : widget.service.reader.findFinishedPage;
      final page = await readPage(limit: limit, offset: offset);
      if (!mounted || generation != _generation) return;
      final seen = {
        if (append)
          for (final item in existing) item.mission.id,
      };
      setState(() {
        _records = [
          if (append) ...existing,
          for (final item in page.items)
            if (seen.add(item.mission.id)) item,
        ];
        _total = page.total;
        _nextOffset = page.items.isEmpty ? null : page.nextOffset;
        _load = _HistoryLoad.idle;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(
        () => _load = append
            ? _HistoryLoad.appendFailed
            : _HistoryLoad.refreshFailed,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.service.changeRevision != _lastHandledRevision) {
      unawaited(_refresh());
    }
  }

  Future<void> _open(MissionDetail detail) async {
    unawaited(
      openDetailPane<void>(
        context,
        label: _cancelled ? '任务详情' : '执行记录',
        builder: (_) => _cancelled
            ? MissionDetailPage.fromHistory(
                missionId: detail.mission.id,
                missionService: widget.service,
              )
            : MissionRecordWorkspace(detail: detail, service: widget.service),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.dashboardMaxWidth,
          ),
          child: Builder(
            builder: (context) {
              final failed =
                  _records == null && _load == _HistoryLoad.refreshFailed;
              final waiting = _records == null && !failed;
              final records = _records ?? const <MissionDetail>[];
              final entries = _historyEntries(records);
              return RefreshIndicator(
                onRefresh: _refresh,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: AppLayout.pagePadding(
                        context,
                      ).copyWith(bottom: 0),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          AppPageHeader(
                            title: '历史',
                            showTitle: false,
                            subtitle: Text(
                              waiting
                                  ? '读取中…'
                                  : failed
                                  ? '读取失败'
                                  : '$_total 条记录',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            action: RecordScope.maybeOf(context) == null
                                ? null
                                : const RecordsEntry(
                                    key: Key('history-records-entry'),
                                    label: '全部照片与文字记录',
                                    iconOnly: true,
                                  ),
                          ),
                          const SizedBox(height: AppMetrics.spaceLg),
                          AppSegmentedControl<bool>(
                            options: const {false: '执行记录', true: '已取消'},
                            selected: _cancelled,
                            optionKey: (value) => value
                                ? const Key('history-cancelled')
                                : const Key('history-finished'),
                            onSelected: _selectCancelled,
                          ),
                          const SizedBox(height: AppMetrics.spaceMd),
                          if (waiting)
                            const Padding(
                              padding: EdgeInsets.all(AppMetrics.space3Xl),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (failed)
                            TextButton(
                              onPressed: _refresh,
                              child: const Text('记录读取失败，点击重试'),
                            )
                          else ...[
                            if (_load == _HistoryLoad.refreshFailed)
                              TextButton(
                                onPressed: _refresh,
                                child: const Text('刷新失败，当前保留上次读取的记录，点击重试'),
                              ),
                            if (records.isEmpty)
                              AppSectionCard(
                                key: const Key('history-empty-state'),
                                paperBackground: true,
                                child: AppEmptyState(
                                  horizontalWhenWide: true,
                                  title: _cancelled ? '还没有取消的任务' : '还没有执行结束的记录',
                                  asset:
                                      'assets/illustrations/history-pages.png',
                                  details: Text(
                                    _cancelled
                                        ? '取消的任务会保留在这里，方便回看。'
                                        : '每次结束后，在这里回看报告、专注与材料。',
                                  ),
                                ),
                              ),
                          ],
                        ]),
                      ),
                    ),
                    if (!waiting && !failed && entries.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppLayout.horizontalPadding(context),
                        ),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate((
                            context,
                            index,
                          ) {
                            final entry = entries[index];
                            if (entry.day case final day?) {
                              return Padding(
                                padding: EdgeInsets.only(
                                  top: index == 0 ? 0 : AppMetrics.spaceSm,
                                  bottom: AppMetrics.spaceSm,
                                ),
                                child: Text(
                                  day,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              );
                            }
                            final record = entry.record!;
                            return KeyedSubtree(
                              key: ValueKey(record.mission.id),
                              child: _recordCard(record),
                            );
                          }, childCount: entries.length),
                        ),
                      ),
                    if (!waiting && !failed && _nextOffset != null)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          AppLayout.horizontalPadding(context),
                          0,
                          AppLayout.horizontalPadding(context),
                          AppMetrics.spaceLg,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Center(
                            child: _load == _HistoryLoad.appending
                                ? const Padding(
                                    padding: EdgeInsets.all(AppMetrics.spaceMd),
                                    child: CircularProgressIndicator(),
                                  )
                                : OutlinedButton.icon(
                                    key: const Key('history-load-more'),
                                    onPressed: _loadMore,
                                    icon: const Icon(Icons.expand_more_rounded),
                                    label: Text(
                                      _load == _HistoryLoad.appendFailed
                                          ? '加载更多失败，点击重试'
                                          : '加载更多',
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height:
                            AppLayout.horizontalPadding(context) +
                            MediaQuery.paddingOf(context).bottom,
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

  /// 历史按实际发生时刻在设备上的日期回看；排期时区只解释原计划。
  DateTime _localRecordTime(MissionDetail detail) {
    if (!_cancelled && detail.effectiveOccurrenceDate != null) {
      return DateTime.parse(detail.effectiveOccurrenceDate!);
    }
    final instant = _cancelled
        ? detail.mission.cancelledAt!
        : detail.events.last.occurredAt;
    return instant.toLocal();
  }

  String _day(MissionDetail detail) {
    final local = _localRecordTime(detail);
    return '${local.year}年${local.month}月${local.day}日';
  }

  /// 一次遍历形成日期标题和记录项，列表按需构建可见范围内的卡片。
  List<_HistoryEntry> _historyEntries(List<MissionDetail> records) {
    final byDay = <String, List<MissionDetail>>{};
    for (final record in records) {
      (byDay[_day(record)] ??= []).add(record);
    }
    return [
      for (final entry in byDay.entries) ...[
        _HistoryEntry.day(entry.key),
        for (final record in entry.value) _HistoryEntry.record(record),
      ],
    ];
  }

  Widget _recordCard(MissionDetail detail) {
    final theme = Theme.of(context);
    final local = _localRecordTime(detail);
    final claimed = detail.effectiveUserReport;
    final measuredInstant =
        detail.events
            .where((e) => e.type == ExecutionEventType.stop)
            .firstOrNull
            ?.occurredAt ??
        (detail.events.isEmpty ? null : detail.events.last.occurredAt);
    final displayTime =
        claimed?.actualStart?.toLocal() ?? measuredInstant?.toLocal() ?? local;
    final retrospective = detail.completionReport?.isRetrospective == true;
    final clock =
        retrospective || (claimed != null && claimed.actualStart == null)
        ? '具体时段未知'
        : '${displayTime.hour.toString().padLeft(2, '0')}:${displayTime.minute.toString().padLeft(2, '0')}';
    // 是否报告完成的判定口径统一走 MissionDetail 的派生属性。
    final completed = !_cancelled && detail.endReportedCompleted;
    final images = _cancelled
        ? <Evidence>[]
        : detail.effectiveEvidence
              .where((item) => item.type == ContentType.image)
              .toList();
    final status = _cancelled
        ? '已取消'
        : completed
        ? '报告完成'
        : '报告未完成';
    final focus =
        _cancelled ||
            !detail.events.any((e) => e.type == ExecutionEventType.start)
        ? null
        : focusDuration(
            calculateExecutionTimes(
              detail.events,
              detail.events.last.occurredAt,
              schedule: detail.schedule,
            ).focus,
          );
    final evidence = _cancelled ? '' : evidenceStatusLabel(detail);
    final secondary = [
      if (focus != null) 'Focus $focus',
      if (claimed?.duration != null) '自报 ${claimed!.duration!.inMinutes} 分钟',
      if (evidence.isNotEmpty) evidence,
    ];
    return Padding(
      key: ValueKey('history-record-${detail.mission.id}'),
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      child: Material(
        color: context.appColors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: () => _open(detail),
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            detail.mission.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: context.appColors.textSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Wrap(
                      spacing: AppMetrics.spaceMd,
                      runSpacing: AppMetrics.spaceXs,
                      children: [
                        Text(clock, style: theme.textTheme.bodyMedium),
                        Text(
                          status,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: completed
                                ? context.appColors.primary
                                : context.appColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    if (secondary.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.spaceXs),
                      Wrap(
                        spacing: AppMetrics.spaceMd,
                        runSpacing: AppMetrics.spaceXs,
                        children: [
                          for (final value in secondary)
                            Text(value, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (images.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceMd),
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    for (final item in images.take(3))
                      SizedBox(width: 104, child: _thumbnail(item)),
                    if (images.length > 3)
                      SizedBox(
                        height: 88,
                        child: Center(
                          child: Text(
                            '另有 ${images.length - 3} 张',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (detail.phase == MissionPhase.evidencePending) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('history-evidence-${detail.mission.id}'),
                    onPressed: () => _open(detail),
                    icon: const Icon(
                      Icons.attach_file_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: Text(missionOpenLabel(detail.phase)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(Evidence item) {
    final key = item.attachmentStorageKey!;
    final future =
        _thumbnails.remove(key) ??
        () async {
          await widget.service.attachments.initialize();
          return widget.service.attachments.read(key);
        }();
    _thumbnails[key] = future;
    while (_thumbnails.length > 36) {
      _thumbnails.remove(_thumbnails.keys.first);
    }
    return AttachmentImageLoader(
      future: future,
      name: item.attachmentFileName ?? '图片材料',
      height: 88,
      onRetry: () => setState(() => _thumbnails.remove(key)),
    );
  }
}

class _HistoryEntry {
  const _HistoryEntry.day(this.day) : record = null;
  const _HistoryEntry.record(this.record) : day = null;

  final String? day;
  final MissionDetail? record;
}
