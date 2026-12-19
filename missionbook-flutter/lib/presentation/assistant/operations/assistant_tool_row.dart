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
            AppMetrics.spaceMd,
            0,
            AppMetrics.spaceMd,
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

  @override
  Widget build(BuildContext context) => AppExpansionTile(
    insetHeader: false,
    headerVerticalPadding: AppMetrics.spaceXs,
    childrenPadding: EdgeInsets.zero,
    title: Text('查看返回数据', style: Theme.of(context).textTheme.bodySmall),
    children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        decoration: BoxDecoration(
          color: context.appColors.surfaceMuted,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        child: _OperationRawData(
          text: data is String
              ? data as String
              : const JsonEncoder.withIndent(' ').convert(data),
        ),
      ),
    ],
  );
}

class _OperationRawData extends StatefulWidget {
  const _OperationRawData({required this.text});
  final String text;
  @override
  State<_OperationRawData> createState() => _OperationRawDataState();
}

class _OperationRawDataState extends State<_OperationRawData> {
  bool _full = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText(
        !_full && widget.text.length > 6000
            ? '${widget.text.substring(0, 6000)}\n…'
            : widget.text,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (widget.text.length > 6000)
        TextButton(
          onPressed: () => setState(() => _full = !_full),
          child: Text(_full ? '收起完整数据' : '显示完整数据'),
        ),
    ],
  );
}
