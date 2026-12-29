import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_evaluation.dart';
import '../../../domain/entities/record_entities.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../assistant/shared/assistant_markdown.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_sheets.dart';
import '../../../core/theme/app_tokens.dart';
import '../shared/record_shared.dart';

/// 次要总结操作由菜单打开，保留原页面的节点或任务上下文。
Future<void> showAnalysisSummary(
  BuildContext context, {
  required AnalysisScope scope,
  required String id,
  required String title,
}) => showAdaptiveSheet<void>(
  adaptToPlatform: true,
  context: context,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '关闭摘要',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          AnalysisPanel(scope: scope, id: id, initiallyExpanded: true),
        ],
      ),
    ),
  ),
);

class AnalysisPanel extends StatefulWidget {
  const AnalysisPanel({
    super.key,
    required this.scope,
    required this.id,
    this.initiallyExpanded = false,
    this.waitingForEvidence = false,
  });
  final AnalysisScope scope;
  final String id;
  final bool initiallyExpanded;
  final bool waitingForEvidence;
  @override
  State<AnalysisPanel> createState() => _AnalysisPanelState();
}

class _AnalysisPanelState extends State<AnalysisPanel> {
  Future<Map<String, Object?>>? _data;
  Object? _analysisRef;
  StreamSubscription<void>? _changes;
  bool _requesting = false;
  String? _requestError;
  void load() {
    if (mounted) {
      setState(() {
        _data = RecordScope.maybeOf(
          context,
        )?.service.reader.analysis(widget.scope, widget.id);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = RecordScope.maybeOf(context)?.analysis;
    if (_data == null || !identical(_analysisRef, current)) {
      _analysisRef = current;
      _changes?.cancel();
      _changes = current?.changes.listen((_) => load());
      load();
    }
  }

  @override
  void didUpdateWidget(AnalysisPanel old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.scope != widget.scope) {
      _requesting = false;
      _requestError = null;
      load();
    }
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> request({bool closing = false}) async {
    if (_requesting) return;
    final id = widget.id, targetScope = widget.scope;
    if (closing) {
      final confirmed = await AppConfirmDialog.show(
        context: context,
        title: '生成阶段收尾总结？',
        message: '将汇总当前事实和未确认部分，节点状态由你决定。',
        confirmText: '确认收尾总结',
      );
      if (!confirmed ||
          !mounted ||
          widget.id != id ||
          widget.scope != targetScope) {
        return;
      }
    }
    setState(() {
      _requesting = true;
      _requestError = null;
    });
    try {
      final analysis = RecordScope.maybeOf(context)!.analysis;
      await analysis.requestManual(targetScope, id, closing: closing);
      if (mounted && widget.id == id && widget.scope == targetScope) load();
    } catch (_) {
      if (mounted && widget.id == id && widget.scope == targetScope) {
        setState(() => _requestError = '总结请求未能保存，请重试');
      }
    } finally {
      if (mounted && widget.id == id && widget.scope == targetScope) {
        setState(() => _requesting = false);
      }
    }
  }

  /// 提示条：区分中性排队/暂停提示与失败错误提示，完整原因放进 tooltip。
  Widget _statusNotice(
    BuildContext context,
    String message, {
    bool isError = true,
  }) => Tooltip(
    message: message,
    child: Container(
      key: Key(isError ? 'analysis-error-notice' : 'analysis-info-notice'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      decoration: BoxDecoration(
        color: isError
            ? context.appColors.errorSoft
            : context.appColors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            size: AppMetrics.iconSm,
            color: isError
                ? context.appColors.error
                : context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _retryPreferences() async {
    final analysis = RecordScope.maybeOf(context)!.analysis;
    try {
      await analysis.loadPreferences();
      analysis.wake();
    } catch (_) {
      // 服务保留可读错误和上次开关；手动单次请求仍可使用。
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scope = RecordScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return FutureBuilder<Map<String, Object?>>(
      future: _data,
      builder: (c, s) {
        final a = s.data;
        final missing = a?['content'] == null;
        final state = a?['state'];
        final manual = a?['manual'] == true;
        final automatic = scope.analysis.automaticFor(widget.scope);
        final mode = manual ? '手动总结' : '自动总结';
        final running = state == 'running';
        final isWaitingEvidence =
            widget.scope == AnalysisScope.mission &&
            (widget.waitingForEvidence || a?['waitingForEvidence'] == true);
        final waitingForMaterials =
            isWaitingEvidence && !running && (missing || a?['stale'] == true);
        final queued =
            !waitingForMaterials && state == 'pending' && (manual || automatic);
        final stale = !missing && a?['stale'] == true;
        final failed = state == 'failed';
        final busy = _requesting || running || (manual && state == 'pending');
        final evaluation = widget.scope == AnalysisScope.mission
            ? MissionEvaluation.tryParse(a?['structured'])
            : null;
        final savedAt = a?['created_at'] as int?;
        final date = savedAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(savedAt);
        final updated = date == null
            ? ''
            : '${MaterialLocalizations.of(context).formatShortDate(date)} ${TimeOfDay.fromDateTime(date).format(context)}';
        final statusBase = s.hasError
            ? '读取失败，请重试'
            : a == null
            ? '正在读取总结状态'
            : waitingForMaterials
            ? '等待材料 · 提交后自动验收'
            : switch (state) {
                'ready' =>
                  updated.isEmpty
                      ? '总结已完成${automatic ? '' : ' · 自动总结已关闭'}'
                      : '总结已完成 $updated${automatic ? '' : ' · 自动总结已关闭'}',
                'running' => '$mode · 正在生成',
                _ when !manual && !automatic => '自动总结已关闭 · 可手动生成',
                'pending' =>
                  !manual && scope.analysis.preferencesError != null
                      ? '自动总结暂缓'
                      : '$mode · 已排队',
                'failed' => '$mode失败 · 可重试',
                'blocked' => '$mode暂停 · 请检查模型配置',
                _ => '尚未触发总结',
              };
        final status = stale && !waitingForMaterials
            ? '$statusBase · 有新变化待更新'
            : statusBase;
        final rawError = a?['error'] as String?;
        final showErrorNotice =
            rawError != null &&
            !(state == 'pending' && !automatic && rawError.contains('自动总结已关闭'));
        final items = <Widget>[
          if (running) const LinearProgressIndicator(),
          if (waitingForMaterials)
            _statusNotice(context, '材料尚未提交，提交后将自动开始验收', isError: false),
          if (stale && !waitingForMaterials)
            _statusNotice(context, '以下是上次总结，尚未包含最新变化', isError: false),
          if (scope.analysis.startupError case final startupError?)
            Row(
              children: [
                Expanded(
                  child: _statusNotice(context, startupError, isError: true),
                ),
                TextButton(
                  onPressed: () => unawaited(scope.analysis.retry()),
                  child: const Text('重试'),
                ),
              ],
            ),
          if (_requestError != null)
            Text(
              _requestError!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.error,
              ),
            ),
          if (scope.analysis.preferencesError != null)
            TextButton.icon(
              onPressed: _retryPreferences,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(scope.analysis.preferencesError!),
            ),
          if (s.hasError)
            TextButton(onPressed: load, child: const Text('摘要读取失败，点击重试')),
          if (a?['content'] != null) _SummaryContent(a!['content'] as String),
          if (evaluation != null && evaluation.missingInfo.isNotEmpty)
            _statusNotice(
              context,
              '待确认：${evaluation.missingInfo.join('；')}',
              isError: false,
            ),
          if (showErrorNotice)
            _statusNotice(
              context,
              rawError,
              isError: failed || state == 'blocked',
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              if (!s.hasError)
                OutlinedButton.icon(
                  key: Key(
                    'generate-summary-${widget.scope.name}-${widget.id}',
                  ),
                  onPressed:
                      busy ||
                          (queued &&
                              (manual ||
                                  scope.analysis.preferencesError == null))
                      ? null
                      : request,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(
                    running
                        ? '正在生成…'
                        : queued
                        ? '已加入队列'
                        : busy
                        ? '等待总结…'
                        : failed
                        ? '重试'
                        : missing
                        ? '生成总结'
                        : '更新总结',
                  ),
                ),
              if (widget.scope == AnalysisScope.node)
                OutlinedButton(
                  onPressed: busy ? null : () => request(closing: true),
                  child: const Text('阶段收尾总结'),
                ),
            ],
          ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppExpansionTile(
              initiallyExpanded: widget.initiallyExpanded,
              title: Text(
                widget.scope == AnalysisScope.mission
                    ? '任务评价'
                    : widget.scope == AnalysisScope.node
                    ? '节点摘要'
                    : '目标摘要',
              ),
              subtitle: Text(status),
              // 标题已有下内边距：内容不再重复留白，底部与顶部对称。
              childrenPadding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceLg,
                0,
                AppMetrics.spaceLg,
                AppMetrics.spaceSm,
              ),
              children: [
                for (var index = 0; index < items.length; index++) ...[
                  if (index > 0) const SizedBox(height: AppMetrics.spaceSm),
                  items[index],
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SummaryContent extends StatefulWidget {
  const _SummaryContent(this.content);
  final String content;

  @override
  State<_SummaryContent> createState() => _SummaryContentState();
}

class _SummaryContentState extends State<_SummaryContent> {
  bool _expanded = false;

  @override
  void didUpdateWidget(_SummaryContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLong =
        widget.content.runes.length > 180 ||
        widget.content.split('\n').length > 7;
    if (!isLong) {
      return AssistantMarkdown(text: widget.content, compact: true);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_expanded)
          AssistantMarkdown(text: widget.content, compact: true)
        else
          Text(
            widget.content.replaceAll(RegExp(r'[*#`]'), '').trim(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        TextButton(
          onPressed: () => setState(() => _expanded = !_expanded),
          child: Text(_expanded ? '收起' : '展开全文'),
        ),
      ],
    );
  }
}
