import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_expansion.dart';
import '../shared/assistant_thinking.dart';

class AssistantToolRow extends StatelessWidget {
  const AssistantToolRow({
    super.key,
    required this.sessionId,
    required this.operation,
    required this.label,
    required this.details,
    this.initiallyExpanded = false,
  });

  static const detailLeftInset =
      AppMetrics.rowHorizontalInset + AppMetrics.iconSm + AppMetrics.spaceMd;

  final String? sessionId;
  final AssistantOperation operation;
  final String label;
  final WidgetBuilder details;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final status = operation.status;
    final inputTitle =
        operation.input['title'] ??
        operation.input['search'] ??
        operation.input['date'];
    final target =
        operation.missionBefore?.mission.title ??
        operation.targetTitle ??
        (inputTitle is String ? inputTitle : null);
    final title = target != null && target.trim().isNotEmpty && target != label
        ? '$label · $target'
        : label;
    final colors = context.appColors;
    final (icon, color) = switch (status) {
      AssistantOperationStatus.waitingConfirmation => (
        Icons.pending_actions_outlined,
        colors.primary,
      ),
      AssistantOperationStatus.running => (
        Icons.timelapse_outlined,
        colors.textSecondary,
      ),
      AssistantOperationStatus.succeeded => (
        Icons.check_circle_outline,
        colors.primary,
      ),
      AssistantOperationStatus.failed => (Icons.error_outline, colors.error),
      AssistantOperationStatus.cancelled => (
        Icons.cancel_outlined,
        colors.textSecondary,
      ),
      AssistantOperationStatus.unknown => (Icons.help_outline, colors.warning),
    };
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      child: AppSectionCard(
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: colors.hairline),
        ),
        child: AppExpansionTile(
          key: PageStorageKey(('assistant-tool', sessionId, operation.callId)),
          initiallyExpanded: initiallyExpanded,
          onExpansionChanged: (expanded) =>
              AssistantExpansionNotification(expanded).dispatch(context),
          insetHeader: false,
          childrenPadding: const EdgeInsets.fromLTRB(
            detailLeftInset,
            0,
            AppMetrics.rowHorizontalInset,
            AppMetrics.spaceMd,
          ),
          leading: Icon(icon, size: AppMetrics.iconSm, color: color),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall,
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Text(
                operation.planChecking &&
                        status == AssistantOperationStatus.waitingConfirmation
                    ? '检查安排中'
                    : assistantOperationStatusLabel(
                        status,
                        compact: true,
                        errorCode: operation.error,
                      ),
                style: text.bodySmall?.copyWith(color: color),
              ),
            ],
          ),
          children: [Builder(builder: details)],
        ),
      ),
    );
  }
}

String assistantOperationStatusLabel(
  AssistantOperationStatus status, {
  bool compact = false,
  String? errorCode,
}) => switch (status) {
  AssistantOperationStatus.waitingConfirmation => '待确认',
  AssistantOperationStatus.running => '正在执行',
  AssistantOperationStatus.succeeded => '已完成',
  AssistantOperationStatus.failed => switch (errorCode) {
    'step_limit' || 'not_executed' || 'tool_loop_paused' => '未执行',
    _ => '未能执行',
  },
  AssistantOperationStatus.cancelled => compact ? '已取消' : '已取消 · 零写入',
  AssistantOperationStatus.unknown => '需要核对',
};

class AssistantToolReturnedData extends StatelessWidget {
  const AssistantToolReturnedData({super.key, required this.data});

  final Object data;

  static const _labels = <String, String>{
    'status': '状态',
    'operation': '操作',
    'message': '结果',
    'title': '名称',
    'name': '文件',
    'fileId': '资料编号',
    'missionId': '任务编号',
    'goalId': '目标编号',
    'nodeId': '节点编号',
    'saved': '已保存',
    'deleted': '已删除',
    'created': '新建',
    'updated': '更新',
    'count': '数量',
    'total': '总数',
    'completedCount': '已完成',
    'characters': '字数',
    'totalChars': '总字数',
    'lines': '行数',
    'totalLines': '总行数',
    'hasMore': '有后续',
    'version': '版本',
  };

  List<(String, String)> _summaryRows() {
    if (data is! Map) return const [];
    final map = (data as Map).cast<String, Object?>();
    final rows = <(String, String)>[];
    for (final entry in map.entries) {
      final label = _labels[entry.key];
      final value = entry.value;
      if (label == null || value == null || value is Map || value is List) {
        continue;
      }
      final display = switch ((entry.key, value)) {
        ('saved', true) => '是',
        ('saved', false) => '否',
        ('hasMore', true) => '还有',
        ('hasMore', false) => '已到底',
        (_, String value) when value.trim().isEmpty => null,
        (_, String value) when value.length > 96 =>
          '${value.substring(0, 96)}…',
        (_, _) => '$value',
      };
      if (display != null) rows.add((label, display));
      if (rows.length == 8) break;
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summaryRows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            child: Wrap(
              spacing: AppMetrics.spaceXs,
              runSpacing: AppMetrics.spaceXs,
              children: [
                for (final row in summary)
                  Chip(label: Text('${row.$1} · ${row.$2}')),
              ],
            ),
          ),
        AppExpansionTile(
          insetHeader: false,
          headerHorizontalPadding: 0,
          headerVerticalPadding: AppMetrics.spaceXs,
          childrenPadding: EdgeInsets.zero,
          title: Text(
            summary.isEmpty ? '查看返回数据' : '查看完整返回数据',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              decoration: BoxDecoration(
                color: context.appColors.surfaceMuted,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: _OperationRawData(data: data),
            ),
          ],
        ),
      ],
    );
  }
}

class _OperationRawData extends StatefulWidget {
  const _OperationRawData({required this.data});
  final Object data;

  @override
  State<_OperationRawData> createState() => _OperationRawDataState();
}

class _OperationRawDataState extends State<_OperationRawData> {
  bool _full = false;

  String? _text;

  @override
  void didUpdateWidget(covariant _OperationRawData oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) {
      _text = null;
      _full = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text ??= widget.data is String
        ? widget.data as String
        : const JsonEncoder.withIndent(' ').convert(widget.data);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          !_full && text.length > 6000 ? '${text.substring(0, 6000)}\n…' : text,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (text.length > 6000)
          TextButton(
            onPressed: () => setState(() => _full = !_full),
            child: Text(_full ? '收起完整数据' : '显示完整数据'),
          ),
      ],
    );
  }
}
