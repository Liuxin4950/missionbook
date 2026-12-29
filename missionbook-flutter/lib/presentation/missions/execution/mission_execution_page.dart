import 'package:mission_book/presentation/missions/execution/execution_widgets.dart';
import 'dart:async';
import '../../assistant/entry/assistant_launcher.dart';
import '../../assistant/entry/assistant_scope.dart';

import 'package:flutter/material.dart';
import '../../widgets/detail_pane.dart';

import '../../../application/missions/mission_service.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../../domain/rules/execution_event_rules.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_expansion.dart';
import '../shared/mission_display_widgets.dart';
import '../shared/mission_execution_display.dart';
import '../shared/mission_review_section.dart';
import '../record/mission_record_workspace.dart';
import '../detail/mission_detail_page.dart';
import '../evidence/mission_evidence_section.dart';
import '../../records/list/records_page.dart';

class MissionExecutionPage extends StatefulWidget {
  const MissionExecutionPage({
    super.key,
    required this.detail,
    required this.service,
    this.clock = DateTime.now,
    this.openEndConfirm = false,
  });
  final MissionDetail detail;
  final MissionService service;
  final DateTime Function() clock;

  // 通知「停止」动作直达：打开后直接呈现 END 确认区（§7.2 停止后的第二步）。
  final bool openEndConfirm;
  @override
  State<MissionExecutionPage> createState() => _MissionExecutionPageState();
}

enum _ExecutionRoute { pause, discard, record, details }

class _MissionExecutionPageState
    extends VisibleClockState<MissionExecutionPage> {
  static const _executionRingGap = 40.0;

  late final MissionActionController _action;
  StreamSubscription<void>? _changes;
  // 报告基于打开时看到的执行事实。只有同一轮的自动 STOP 可以推进这份快照。
  ({MissionDetail detail, Duration focus})? _draft;
  bool get _report => _draft != null;
  bool _extend = false;
  String? _pauseForReport;
  _ExecutionRoute? _route;
  int? _promptedBudget;
  // 默认选中只影响报告草稿，仍需用户明确点击确认才保存 END。
  UserReportedResult _result = UserReportedResult.completed;
  // 可选材料任务在报告里明确选择“提交文本或图片”后才展开内联材料区。
  bool _submitOptionalEvidence = false;
  final _evidenceKey = GlobalKey<MissionEvidenceSectionState>();
  bool _reportSubmitting = false;
  // 执行中离开本页也要先确认材料草稿；确认放行后才允许路由真正返回。
  bool _allowPop = false;
  String? _reasonCategory;
  String? _inputError;
  final _minutes = TextEditingController(text: '10');
  final _failureReason = TextEditingController();

  @override
  void initState() {
    super.initState();
    final detail = widget.detail;
    _action = MissionActionController(detail: detail, service: widget.service);
    if (detail.phase == MissionPhase.reportPending ||
        (widget.openEndConfirm && detail.phase == MissionPhase.paused)) {
      _captureReport(detail);
    }
    _action.addListener(_changed);
    _changes = widget.service.changes.listen((_) {
      // 确认报告期间材料保存也会发通知；此时只能由提交流程自己重读，避免并发刷新把 canAct 卡成 false。
      if (!_action.locked && !_reportSubmitting) {
        unawaited(_refresh());
      }
    });
  }

  void _captureReport(MissionDetail detail) {
    final times = detail.timesAt(widget.clock().toUtc());
    _draft = (detail: detail, focus: times.focus);
    _extend = false;
    _inputError = null;
  }

  Widget _choiceChip(
    Key key,
    String label,
    bool selected,
    VoidCallback select,
  ) => ChoiceChip(
    key: key,
    label: Text(label),
    selected: selected,
    onSelected: _action.locked || _reportSubmitting ? null : (_) => select(),
  );

  void _changed() {
    if (mounted) {
      syncClock(); // END 后停止无意义重绘，材料编辑不再每秒重建整块工作区。
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    DetailPaneScope.maybeOf(
      context,
    )?.registerTopGuard(_mayLeave, route: ModalRoute.of(context));
  }

  @override
  Duration get interval => const Duration(seconds: 1);
  @override
  bool get ticking => _action.detail.phase == MissionPhase.running;
  @override
  bool get needsTick => !_report;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasVisible = appVisible;
    super.didChangeAppLifecycleState(state);
    if (appVisible &&
        (!wasVisible || state == AppLifecycleState.resumed) &&
        _action.pending == null) {
      unawaited(_refresh());
    }
  }

  Future<void> _requestPause() async {
    if (_route != null ||
        !_action.canAct ||
        _action.detail.phase != MissionPhase.running) {
      return;
    }
    _route = _ExecutionRoute.pause;
    // 固定打开弹窗时的事实快照；其它入口变更后不能悄悄换成新序号提交。
    final detail = _action.detail;
    try {
      final reason = await ExecutionPauseDialog.show(context);
      if (!mounted || reason == null) return;
      await _run(
        widget.service.prepareExecution(
          detail: detail,
          type: ExecutionEventType.pause,
          reason: reason,
        ),
      );
    } finally {
      _route = null;
    }
  }

  Future<void> _viewDetails() async {
    if (_route != null || _action.locked || _report) return;
    _route = _ExecutionRoute.details;
    try {
      await openDetailPane<void>(
        context,
        label: '任务详情',
        builder: (_) => MissionDetailPage.fromExecution(
          missionId: _action.detail.mission.id,
          missionService: widget.service,
        ),
      );
    } finally {
      _route = null;
    }
    if (mounted) await _refresh();
  }

  Future<void> _refresh({bool onlyIfStopped = false}) async {
    if (_reportSubmitting) return;
    final previous = _action.detail;
    final pending = _action.pending;
    if (!await _action.refresh(onlyIfStopped: onlyIfStopped) || !mounted) {
      return;
    }
    final detail = _action.detail;
    final last = detail.events.lastOrNull;
    if (pending != null && pending.id == last?.id) {
      _afterCommit(pending);
      return;
    }
    final original = _draft?.detail;
    if (original != null) {
      if (original.events.last.id == last?.id &&
          original.lastSequence == detail.lastSequence) {
        return;
      }
      if (detail.phase == MissionPhase.reportPending &&
          detail.events.length == original.events.length + 1 &&
          detail.events[original.events.length - 1].id ==
              original.events.last.id) {
        _beginReport();
        return;
      }
      // 外部恢复、结束或撤销后仍保留输入，但旧报告不能结束新的执行。
      setState(() {
        _action.stale = true;
        _action.error = switch (detail.phase) {
          MissionPhase.running => '执行记录已变化，任务已继续执行。请取消本次报告后按最新状态操作，输入已保留。',
          MissionPhase.closed || MissionPhase.evidencePending =>
            '执行记录已变化，任务已结束。本次输入已保留，可以放弃草稿后查看已保存记录。',
          _ => '执行记录已变化。请取消本次报告后按最新状态操作，当前输入已保留。',
        };
      });
    } else if (detail.phase == MissionPhase.reportPending &&
        previous.events.lastOrNull?.id != last?.id) {
      // 对同一 STOP 选择“稍后确认”后，其他任务的变更不应再弹出报告。
      _beginReport();
    } else if (_opensRecord(detail)) {
      _showRecord();
    }
  }

  bool _opensRecord(MissionDetail detail) =>
      detail.phase == MissionPhase.closed &&
      detail.mission.verificationPolicy == VerificationPolicy.selfReport;

  void _showRecord() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        _route == _ExecutionRoute.record ||
        _action.detail.phase != MissionPhase.closed) {
      return;
    }
    _route = _ExecutionRoute.record;
    unawaited(
      openDetailPane<void>(
        context,
        label: '执行记录',
        replace: DetailPaneReplace.top,
        builder: (_) => MissionRecordWorkspace(
          detail: _action.detail,
          service: widget.service,
        ),
      ).whenComplete(() {
        if (mounted) _route = null;
      }),
    );
  }

  Future<void> _run(ExecutionCommand command) async {
    if (_action.busy) return;
    final succeeded = await _action.execute(command);
    if (!mounted) return;
    if (succeeded) {
      _afterCommit(command);
    } else if (_action.stale &&
        _action.conflict == null &&
        _action.detail.schedule.fixedStartAt != null) {
      // 调度可能刚刚提交 STOP。只读一次，其他冲突仍需用户手动刷新。
      await _refresh(onlyIfStopped: true);
    }
  }

  void _afterCommit(ExecutionCommand command) {
    final detail = _action.detail;
    setState(() {
      _inputError = null;
      _extend = false;
      if (command.type == ExecutionEventType.end) _draft = null;
      if (detail.phase == MissionPhase.reportPending ||
          (command.id == _pauseForReport &&
              detail.phase == MissionPhase.paused)) {
        _captureReport(detail);
      }
    });
    if (!_reportSubmitting && _opensRecord(detail)) _showRecord();
  }

  void _beginReport() => setState(() => _captureReport(_action.detail));

  Future<void> _openReport() async {
    if (!_action.canAct) return;
    if (_action.detail.phase == MissionPhase.running) {
      final pause = _action.prepare(ExecutionEventType.pause);
      _pauseForReport = pause.id;
      await _run(pause);
    } else {
      _beginReport();
    }
  }

  Future<void> _leaveReport() async {
    if (_action.locked ||
        _reportSubmitting ||
        _route == _ExecutionRoute.discard) {
      return;
    }
    final previous = _route;
    _route = _ExecutionRoute.discard;
    final hasDraft =
        _result == UserReportedResult.notCompleted ||
        _submitOptionalEvidence ||
        _reasonCategory != null ||
        _failureReason.text.trim().isNotEmpty;
    final discard =
        !hasDraft ||
        await AppConfirmDialog.show(
          context: context,
          title: '放弃本次报告？',
          message: '仅放弃尚未保存的输入，不改变已保存的执行状态。',
          cancelText: '继续填写',
          confirmText: '放弃报告',
        );
    _route = previous;
    if (!mounted || !discard) return;
    final evidence = _evidenceKey.currentState;
    if (evidence != null && !await evidence.prepareToLeave()) return;
    if (!mounted) return;
    setState(() {
      _draft = null;
      _result = UserReportedResult.completed;
      _submitOptionalEvidence = false;
      _reasonCategory = null;
      _failureReason.clear();
      _inputError = null;
    });
    // 外部恢复等冲突在离开草稿后再重读；取消报告本身绝不写 RESUME。
    if (_action.stale) await _refresh();
  }

  Future<bool> _mayLeave() async {
    if (_action.locked ||
        _reportSubmitting ||
        _route == _ExecutionRoute.discard) {
      return false;
    }
    if (!_report) {
      // 执行中的材料草稿同样属于本页输入，离开前必须先确认。
      final evidence = _evidenceKey.currentState;
      return evidence == null || await evidence.prepareToLeave();
    }
    await _leaveReport();
    return mounted && !_report;
  }

  /// 执行中返回前确认材料草稿；没有草稿时直接放行，不打扰用户。
  Future<void> _leavePage() async {
    if (_action.locked ||
        _reportSubmitting ||
        _route == _ExecutionRoute.discard) {
      return;
    }
    final evidence = _evidenceKey.currentState;
    if (evidence != null && !await evidence.prepareToLeave()) return;
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Future<void> _confirmReport() async {
    final detail = _draft?.detail;
    if (!_action.canAct || detail == null || _reportSubmitting) return;
    setState(() => _reportSubmitting = true);
    try {
      // 先固定并保存报告页材料，再提交 END；首轮自动分析因此能读取这批事实。
      // 两步各自保留幂等身份，材料成功而 END 失败时仍停留在本页重试原报告。
      final submitted =
          await _evidenceKey.currentState?.submitDraftsForReport() ?? true;
      if (!mounted || !submitted || !_action.canAct) return;
      final prepared = widget.service.prepareExecution(
        detail: detail,
        type: ExecutionEventType.end,
        report: _result,
        submitOptionalEvidence:
            _result == UserReportedResult.completed &&
                detail.mission.verificationPolicy ==
                    VerificationPolicy.optionalEvidence
            ? _submitOptionalEvidence
            : null,
        userReasonCategory: _result == UserReportedResult.notCompleted
            ? _reasonCategory
            : null,
        userReasonText: _result == UserReportedResult.notCompleted
            ? _failureReason.text
            : null,
      );
      await _run(prepared);
    } finally {
      if (mounted) {
        setState(() => _reportSubmitting = false);
        if (_opensRecord(_action.detail)) _showRecord();
      }
    }
  }

  /// 运行态与报告态把操作按钮固定在底部；已结束与状态变化时底部不放操作。
  bool get _showsActionBar {
    if (_report) return true;
    final detail = _action.detail;
    if (detail.phase == MissionPhase.notStarted ||
        detail.phase == MissionPhase.cancelled) {
      return false;
    }
    return !(detail.events.isNotEmpty &&
        detail.events.last.type == ExecutionEventType.end);
  }

  /// 底部操作与助手入口同一水平线；窄屏由助手入口自动换行到上方。
  Widget _actionBar() {
    final detail = _action.detail;
    final canAct = _action.canAct;
    final running = detail.phase == MissionPhase.running;
    final buttons = _report
        ? MissionActionPair(
            primary: FilledButton(
              key: const Key('report-confirm'),
              onPressed: canAct && !_reportSubmitting ? _confirmReport : null,
              child: Text(
                _reportSubmitting ? '正在保存…' : '确认结束',
                textAlign: TextAlign.center,
              ),
            ),
            secondary: OutlinedButton(
              key: const Key('report-cancel'),
              onPressed: _action.locked || _reportSubmitting
                  ? null
                  : _leaveReport,
              child: Text(
                detail.phase == MissionPhase.reportPending ? '稍后确认' : '取消报告',
                textAlign: TextAlign.center,
              ),
            ),
          )
        : detail.phase == MissionPhase.reportPending
        ? FilledButton.icon(
            key: const Key('execution-end'),
            onPressed: canAct ? _beginReport : null,
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('确认完成情况'),
          )
        : MissionActionPair(
            primary: FilledButton.icon(
              key: const Key('execution-toggle'),
              onPressed: canAct
                  ? running
                        ? _requestPause
                        : () => _run(_action.prepare(ExecutionEventType.resume))
                  : null,
              icon: Icon(
                running ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(running ? '暂停' : '继续执行'),
            ),
            secondary: OutlinedButton.icon(
              key: const Key('execution-end'),
              onPressed: canAct ? _openReport : null,
              icon: const Icon(Icons.stop_rounded),
              label: const Text('结束'),
            ),
          );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: buttons,
    );
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _action.removeListener(_changed);
    _action.dispose();
    _minutes.dispose();
    _failureReason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AssistantSurface(
    missionId: widget.detail.mission.id,
    extraQuickActions: missionReviewQuickActions(_action.detail),
    bottomActions: _showsActionBar ? _actionBar() : null,
    child: LayoutBuilder(builder: _buildWorkspace),
  );

  Widget _proactiveBanner(BuildContext context) {
    final controller = AssistantScope.maybeOf(context)?.controller;
    if (controller == null) return const SizedBox.shrink();
    return ValueListenableBuilder<List<ProactiveInboxItem>>(
      valueListenable: controller.proactiveInboxListenable,
      builder: (context, items, _) {
        ProactiveInboxItem? match;
        for (final item in items) {
          if (item.missionId == widget.detail.mission.id &&
              item.kind == ProactiveInboxKind.recover &&
              item.status == ProactiveInboxStatus.ready) {
            match = item;
            break;
          }
        }
        if (match == null) return const SizedBox.shrink();
        return _buildProactiveBanner(context, controller, match);
      },
    );
  }

  Widget _buildProactiveBanner(
    BuildContext context,
    AssistantController controller,
    ProactiveInboxItem item,
  ) {
    final question = item.question?.trim() ?? '';
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
      child: MaterialBanner(
        key: Key('mission-proactive-banner-${item.id}'),
        leading: Icon(
          Icons.psychology_alt_outlined,
          color: context.appColors.primary,
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              question.isEmpty ? '当前任务似乎遇到卡点，要现在处理吗？' : question,
              style: theme.textTheme.bodyMedium,
            ),
            if (item.quickReplies.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                child: Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    for (final reply in item.quickReplies)
                      ActionChip(
                        key: Key('mission-proactive-reply-${item.id}-$reply'),
                        label: Text(reply),
                        onPressed: () =>
                            unawaited(_openProactive(item, quickReply: reply)),
                      ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('mission-proactive-open'),
            onPressed: () => unawaited(_openProactive(item)),
            child: const Text('查看'),
          ),
          TextButton(
            key: const Key('mission-proactive-dismiss'),
            onPressed: () =>
                unawaited(controller.dismissProactiveInbox(item.id)),
            child: const Text('忽略'),
          ),
        ],
      ),
    );
  }

  Future<void> _openProactive(ProactiveInboxItem item, {String? quickReply}) =>
      openProactiveInboxUi(context, item.id, quickReply: quickReply);

  Widget _buildWorkspace(BuildContext context, BoxConstraints viewport) {
    final breathingSpace =
        (viewport.maxHeight - MediaQuery.viewInsetsOf(context).bottom - 680)
            .clamp(0.0, 120.0);
    final detail = _action.detail;
    if (!_report &&
        (detail.phase == MissionPhase.notStarted ||
            detail.phase == MissionPhase.cancelled)) {
      return Scaffold(
        appBar: const AppTopBar(
          title: '任务状态已变化',
          maxContentWidth: AppLayout.formMaxWidth,
        ),
        body: Center(
          child: FilledButton(
            onPressed: _viewDetails,
            child: Text(
              detail.phase == MissionPhase.cancelled
                  ? '任务已取消，查看详情'
                  : '执行已撤销，查看最新排期',
            ),
          ),
        ),
      );
    }
    final times = detail.timesAt(widget.clock().toUtc());
    final original = detail.schedule.plannedDurationMinutes;
    final budget = currentBudget(times, original).inMinutes;
    final theme = Theme.of(context);
    if (!_report &&
        detail.events.isNotEmpty &&
        detail.events.last.type == ExecutionEventType.end) {
      final reviewSection = MissionReviewSection.forEndedMission(
        context,
        detail,
      );
      final endedBody = MissionPageBody(
        listKey: const Key('mission-evidence-workspace-list'),
        children: [
          MissionHeading(detail: detail),
          const SizedBox(height: AppMetrics.spaceLg),
          _proactiveBanner(context),
          Container(
            padding: const EdgeInsets.all(AppMetrics.spaceXl),
            decoration: BoxDecoration(
              color: context.appColors.card,
              border: Border.all(color: context.appColors.hairline),
              borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.timelapse_rounded,
                      color: context.appColors.primary,
                      size: AppMetrics.iconMd,
                    ),
                    const SizedBox(width: AppMetrics.spaceSm),
                    Text(
                      '本次专注',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: context.appColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  focusDuration(times.focus),
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Text(
                  detail.endReportedCompleted ? '用户报告：已完成' : '用户报告：未完成',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.appColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.sectionGap),
          MissionSectionGrid(
            key: const Key('mission-ended-report-sections'),
            children: [
              MissionEvidenceSection(
                key: _evidenceKey,
                detail: detail,
                service: widget.service,
                initiallyExpanded: true,
                onChanged: () => unawaited(_refresh()),
              ),
              ?reviewSection,
            ],
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          OutlinedButton.icon(
            onPressed: () => openDetailPane<void>(
              context,
              label: '执行记录',
              builder: (_) => MissionRecordWorkspace(
                detail: _action.detail,
                service: widget.service,
              ),
            ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('查看完整执行记录'),
          ),
        ],
      );
      return Scaffold(
        key: const Key('mission-evidence-workspace'),
        appBar: const AppTopBar(
          title: '结束报告',
          maxContentWidth: AppLayout.formMaxWidth,
        ),
        body: endedBody,
      );
    }
    final hasExtraPlan =
        detail.executionPlan.objective.trim() != detail.mission.title.trim() ||
        detail.executionPlan.steps.isNotEmpty ||
        detail.executionPlan.notes?.trim().isNotEmpty == true;
    final canAct = _action.canAct;
    final running = detail.phase == MissionPhase.running;
    final showPrompt =
        running &&
        detail.schedule.fixedStartAt == null &&
        times.focus >= Duration(minutes: budget) &&
        _promptedBudget != budget;
    final feedback = MissionActionFeedback(
      controller: _action,
      onRefresh: _refresh,
      onSubmit: _run,
    );
    final body = MissionPageBody(
      listKey: const Key('mission-execution-list'),
      centerWhenShort: _report,
      children: [
        if (!_report) _proactiveBanner(context),
        if (_report)
          MissionHeading(detail: detail)
        else ...[
          Semantics(
            header: true,
            child: Text(
              detail.mission.title,
              style: theme.textTheme.headlineSmall,
            ),
          ),
          if (detail.ownershipInfo != null) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              detail.ownershipInfo!.label,
              key: const Key('mission-ownership-path'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ],
        SizedBox(
          height: AppMetrics.sectionGap + (_report ? 0 : breathingSpace * .25),
        ),
        if (_report) ...[
          MissionSectionGrid(
            key: const Key('mission-report-sections'),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(AppMetrics.spaceXl),
                    decoration: BoxDecoration(
                      color: context.appColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('本次专注时长'),
                        Text(
                          focusDuration(_draft!.focus),
                          style: theme.textTheme.headlineSmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppMetrics.sectionGap),
                  Text(
                    detail.phase == MissionPhase.reportPending
                        ? '计划时间已到，计时已停止。确认完成情况后可补充材料。'
                        : detail.phase == MissionPhase.paused
                        ? '任务仍暂停；确认后保存完成情况。'
                        : '任务状态已变化，本报告未保存。请查看下方提示。',
                  ),
                  const SizedBox(height: AppMetrics.spaceLg),
                  Wrap(
                    spacing: AppMetrics.spaceMd,
                    runSpacing: AppMetrics.spaceMd,
                    children: [
                      _choiceChip(
                        const Key('report-completed'),
                        '已完成',
                        _result == UserReportedResult.completed,
                        () => setState(
                          () => _result = UserReportedResult.completed,
                        ),
                      ),
                      _choiceChip(
                        const Key('report-not-completed'),
                        '未完成',
                        _result == UserReportedResult.notCompleted,
                        () => setState(
                          () => _result = UserReportedResult.notCompleted,
                        ),
                      ),
                    ],
                  ),
                  if (_result == UserReportedResult.notCompleted) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    Text(
                      '常见原因（轻触即选，AI 可直接顺延或拆小后续任务）',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceSm,
                      children: [
                        for (final entry in failureReasonLabels.entries)
                          ChoiceChip(
                            key: Key('report-reason-${entry.key}'),
                            label: Text(entry.value),
                            selected: _reasonCategory == entry.key,
                            onSelected: _action.locked
                                ? null
                                : (selected) => setState(
                                    () => _reasonCategory = selected
                                        ? entry.key
                                        : null,
                                  ),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    TextField(
                      key: const Key('report-reason'),
                      controller: _failureReason,
                      enabled: !_action.locked,
                      minLines: 2,
                      maxLines: 5,
                      decoration: const InputDecoration(labelText: '补充说明（可不填）'),
                    ),
                  ],
                  if (_result == UserReportedResult.completed &&
                      detail.mission.verificationPolicy ==
                          VerificationPolicy.optionalEvidence) ...[
                    const SizedBox(height: AppMetrics.spaceXl),
                    Text('材料可选', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Wrap(
                      spacing: AppMetrics.spaceMd,
                      runSpacing: AppMetrics.spaceSm,
                      children: [
                        _choiceChip(
                          const Key('report-evidence-skip'),
                          '不交材料，直接结束',
                          !_submitOptionalEvidence,
                          () => setState(() => _submitOptionalEvidence = false),
                        ),
                        _choiceChip(
                          const Key('report-evidence-submit'),
                          '提交文本或图片',
                          _submitOptionalEvidence,
                          () => setState(() => _submitOptionalEvidence = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    const Text('确认后结束执行；选择提交时，可以现在整理，也可以稍后补交。'),
                  ],
                  if (_result == UserReportedResult.completed &&
                      detail.mission.verificationPolicy ==
                          VerificationPolicy.requiredEvidence) ...[
                    const SizedBox(height: AppMetrics.spaceXl),
                    Text('报告完成后必须提交材料', style: theme.textTheme.titleMedium),
                    if (detail.schedule.evidenceDeadlineAt != null)
                      Text(
                        '提交截止：${missionLocalTime(detail.schedule.evidenceDeadlineAt!, detail.schedule.timeZone)}',
                      ),
                    const Text('确认后停止计时并等待材料；超时仍保留完成报告。'),
                  ],
                  feedback,
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 报告页内联材料区：必选与自报任务常开；可选材料只在选择“提交文本或图片”后展开。
                  if (detail.mission.verificationPolicy !=
                          VerificationPolicy.optionalEvidence ||
                      _submitOptionalEvidence) ...[
                    MissionEvidenceSection(
                      key: _evidenceKey,
                      detail: detail,
                      service: widget.service,
                      initiallyExpanded: true,
                      embeddedInReport: true,
                      protectNavigation: false,
                      onChanged: () => unawaited(_refresh()),
                    ),
                    const SizedBox(height: AppMetrics.sectionGap),
                  ],
                  AppSectionCard(
                    key: const Key('report-analysis-pending'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('任务评价', style: theme.textTheme.titleMedium),
                        const SizedBox(height: AppMetrics.spaceSm),
                        const Text('确认结束后根据本次报告与已提交材料自动生成。'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ] else ...[
          MissionSectionGrid(
            key: const Key('mission-execution-sections'),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ExecutionFocusRing(
                    focus: times.focus,
                    budgetMinutes: budget,
                    paused: !running,
                  ),
                  if (detail.phase == MissionPhase.reportPending) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    const Text(
                      '计划时间已到，计时已停止，待确认。',
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (times.extensionMinutes > 0) ...[
                    const SizedBox(height: AppMetrics.spaceMd),
                    Center(
                      child: Text(
                        '原计划 $original 分钟 · 已增加 ${times.extensionMinutes} 分钟',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: _executionRingGap + breathingSpace * .2),
                  const SizedBox(height: AppMetrics.spaceSm),
                  if (detail.phase != MissionPhase.reportPending) ...[
                    Center(
                      child: OutlinedButton.icon(
                        key: const Key('execution-extend'),
                        onPressed: canAct
                            ? () => setState(() => _extend = !_extend)
                            : null,
                        icon: const Icon(
                          Icons.add_rounded,
                          size: AppMetrics.iconMd,
                        ),
                        label: const Text('延长时间'),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                  ],

                  if (_extend) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    TextField(
                      key: const Key('execution-minutes'),
                      controller: _minutes,
                      enabled: !_action.locked,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '增加时间',
                        hintText: '请输入正整数',
                        suffixText: '分钟',
                        errorText: _inputError,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      onPressed: canAct
                          ? () {
                              final minutes = int.tryParse(
                                _minutes.text.trim(),
                              );
                              if (minutes == null ||
                                  minutes <= 0 ||
                                  minutes > maxPlannedDurationMinutes) {
                                setState(
                                  () => _inputError =
                                      '请输入 1–$maxPlannedDurationMinutes 的整数分钟',
                                );
                                return;
                              }
                              _run(
                                _action.prepare(
                                  ExecutionEventType.extend,
                                  minutes: minutes,
                                ),
                              );
                            }
                          : null,
                      child: const Text('确认增加额度'),
                    ),
                  ],
                  if (showPrompt) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    const Text('已达到当前额度，可以结束，也可以增加时间继续。不会自动结束。'),
                    OutlinedButton(
                      onPressed: canAct
                          ? () => setState(() {
                              _promptedBudget = budget;
                              _extend = true;
                            })
                          : null,
                      child: const Text('继续并增加时间'),
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _promptedBudget = budget),
                      child: const Text('暂不处理'),
                    ),
                  ],
                  if (times.clockBehind)
                    const Padding(
                      padding: EdgeInsets.only(top: AppMetrics.spaceLg),
                      child: Text('系统时间早于上一条记录，请校正系统时间。时长暂按最后记录计算。'),
                    ),
                  feedback,
                  const SizedBox(height: AppMetrics.sectionGap),
                  // 执行中不在本页堆一长串材料：点进记录页新增记录或附件。
                  RecordsEntry(
                    missionId: detail.mission.id,
                    label: '添加记录或附件',
                    onReturn: _refresh,
                  ),
                  const SizedBox(height: AppMetrics.sectionGap),
                  if (hasExtraPlan)
                    Container(
                      decoration: BoxDecoration(
                        color: context.appColors.card,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusLg,
                        ),
                      ),
                      child: AppExpansionTile(
                        leading: const Icon(Icons.track_changes_rounded),
                        title: Text('当前目标', style: theme.textTheme.titleSmall),
                        subtitle: Text(
                          detail.executionPlan.objective,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          AppMetrics.spaceLg,
                          AppMetrics.spaceSm,
                          AppMetrics.spaceLg,
                          AppMetrics.spaceLg,
                        ),
                        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(detail.executionPlan.objective),
                          for (
                            var i = 0;
                            i < detail.executionPlan.steps.length;
                            i++
                          )
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppMetrics.spaceSm,
                              ),
                              child: Text(
                                '${i + 1}. ${detail.executionPlan.steps[i]}',
                              ),
                            ),
                          if (detail.executionPlan.notes?.trim().isNotEmpty ==
                              true)
                            Text(detail.executionPlan.notes!),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
    return PopScope<void>(
      // 运行态与报告态都先由本页确认材料草稿；放行后 _allowPop 才允许真正返回。
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_report) {
          unawaited(_leaveReport());
        } else {
          unawaited(_leavePage());
        }
      },
      child: Scaffold(
        key: const Key('mission-execution-page'),
        appBar: AppTopBar(
          title: _report ? '结束报告' : '执行任务',
          maxContentWidth: AppLayout.formMaxWidth,
          canGoBack: !_action.locked && !_reportSubmitting,
          onBack: _report ? _leaveReport : null,
          actions: [
            if (!_report)
              IconButton(
                tooltip: '任务详情',
                onPressed: _action.locked ? null : _viewDetails,
                icon: const Icon(Icons.info_outline),
              ),
          ],
        ),
        body: body,
      ),
    );
  }
}
