import 'dart:async';
import 'package:flutter/material.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_chrome.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import 'mission_display_widgets.dart';
import '../../../application/missions/mission_service.dart';
import '../../../domain/entities/mission_entities.dart';
import '../execution/mission_execution_page.dart';

/// 不按今天日期过滤，跨午夜或切换顶层页也能找回运行/暂停任务。
class ActiveMissionsBar extends StatefulWidget {
  const ActiveMissionsBar({
    super.key,
    required this.service,
    this.clock = DateTime.now,
  });
  final MissionService service;
  final DateTime Function() clock;
  @override
  State<ActiveMissionsBar> createState() => _ActiveMissionsBarState();
}

class _ActiveMissionsBarState extends State<ActiveMissionsBar>
    with WidgetsBindingObserver {
  late Future<List<MissionDetail>> _active;
  StreamSubscription<void>? _changes;
  bool _opening = false;
  bool _choosing = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
  }

  void _listen() {
    _active = widget.service.reader.findActive();
    _active.ignore();
    _changes = widget.service.changes.listen((_) => _refresh());
  }

  @override
  void didUpdateWidget(covariant ActiveMissionsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      unawaited(_changes?.cancel());
      _listen();
    }
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        _active = widget.service.reader.findActive();
        _active.ignore();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _open(MissionDetail detail) async {
    if (_opening) return;
    _opening = true;
    try {
      final latest = await widget.service.findDetailAndReconcile(
        missionId: detail.mission.id,
      );
      if (!mounted || latest == null) return;
      final closed = openDetailPane<void>(
        context,
        label: '任务执行',
        maxWidth: AppLayout.formMaxWidth,
        builder: (_) => MissionExecutionPage(
          detail: latest,
          service: widget.service,
          clock: widget.clock,
        ),
      );
      unawaited(closed.then((_) => _refresh()));
    } finally {
      _opening = false;
    }
  }

  Future<void> _choose(List<MissionDetail> active) async {
    if (_choosing) return;
    _choosing = true;
    try {
      final selected = await showAdaptiveSheet<MissionDetail>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * .65,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AppDialogHeader(
                  title: Text('当前任务'),
                  bottomGap: AppMetrics.spaceSm,
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(
                      AppMetrics.dialogHorizontalPadding -
                          AppMetrics.rowHorizontalInset,
                      0,
                      AppMetrics.dialogHorizontalPadding -
                          AppMetrics.rowHorizontalInset,
                      AppMetrics.dialogBottomPadding,
                    ),
                    children: [
                      for (final detail in active)
                        ListTile(
                          leading: MissionPhaseIcon(phase: detail.phase),
                          title: Text(detail.mission.title),
                          subtitle: MissionLiveStatus(
                            detail: detail,
                            clock: widget.clock,
                          ),
                          onTap: () => Navigator.of(sheetContext).pop(detail),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (mounted && selected != null) await _open(selected);
    } finally {
      _choosing = false;
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<MissionDetail>>(
    future: _active,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: _refresh,
          child: const Text('当前任务读取失败，点击重试'),
        );
      }
      final active = snapshot.data;
      if (active == null || active.isEmpty) return const SizedBox.shrink();
      final detail = active.first;
      final compact = AppLayout.windowClassOf(context) == WindowClass.compact;
      final row = Row(
        children: [
          MissionPhaseIcon(phase: detail.phase),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail.mission.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                MissionLiveStatus(
                  detail: detail,
                  clock: widget.clock,
                  maxLines: 1,
                ),
              ],
            ),
          ),
          if (active.length > 1)
            IconButton(
              key: const Key('active-missions-picker'),
              tooltip: '其他暂停任务 · ${active.length - 1}',
              onPressed: () => _choose(active),
              icon: Badge(
                label: Text('${active.length}'),
                child: const Icon(Icons.list_rounded),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd),
              child: Icon(Icons.chevron_right_rounded),
            ),
        ],
      );
      final margin = AppLayout.horizontalPadding(context);
      // 沿用全局白色表面（AppSectionCard：卡片底色 + radiusXl 圆角）；
      // 整张卡片是一块交互表面，悬停/点击反馈由卡片自身圆角裁剪。
      return SafeArea(
        key: const Key('active-missions-bar'),
        top: false,
        bottom: !compact,
        minimum: EdgeInsets.fromLTRB(
          margin,
          AppMetrics.spaceSm,
          margin,
          AppMetrics.spaceSm,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppLayout.maxPageWidth),
            child: AppSectionCard.action(
              key: const Key('active-mission'),
              onTap: () => _open(detail),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  width: AppMetrics.strokeThin,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceLg + AppMetrics.spaceMd,
                AppMetrics.spaceLg,
                AppMetrics.spaceLg,
                AppMetrics.spaceLg,
              ),
              child: row,
            ),
          ),
        ),
      );
    },
  );
}
