part of 'assistant_operation_card.dart';

class _Header extends StatelessWidget {
  const _Header({required this.operation, this.compact = false});
  final AssistantOperation operation;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final status = assistantOperationStatusLabel(
      operation.status,
      compact: compact,
    );
    final inputTitle = operation.input['title'];
    final target =
        operation.missionBefore?.mission.title ??
        operation.targetTitle ??
        (inputTitle is String ? inputTitle : null);
    final label = assistantToolLabel(operation.toolName);
    final title = compact && target != null && target.trim().isNotEmpty
        ? '$label · $target'
        : label;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: compact ? 1 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
            style: compact
                ? Theme.of(context).textTheme.titleSmall
                : Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(width: AppMetrics.spaceSm),
        Text(
          status,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: switch (operation.status) {
              AssistantOperationStatus.succeeded => context.appColors.primary,
              AssistantOperationStatus.failed => context.appColors.error,
              AssistantOperationStatus.unknown => context.appColors.warning,
              _ => context.appColors.textSecondary,
            },
          ),
        ),
      ],
    );
  }
}

class _WaitingActions extends StatelessWidget {
  const _WaitingActions({
    required this.onEdit,
    required this.onCancel,
    required this.onConfirm,
  });
  final VoidCallback onEdit;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
    child: Wrap(
      alignment: WrapAlignment.end,
      spacing: AppMetrics.spaceSm,
      runSpacing: AppMetrics.spaceSm,
      children: [
        TextButton(onPressed: onCancel, child: const Text('取消')),
        OutlinedButton.icon(
          onPressed: onEdit,
          icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconSm),
          label: const Text('修改'),
        ),
        FilledButton(onPressed: onConfirm, child: const Text('确认执行')),
      ],
    ),
  );
}

class _ReadResultCard extends StatelessWidget {
  const _ReadResultCard({
    required this.decoded,
    required this.operation,
    required this.onOpenReference,
    this.initiallyExpanded = false,
  });
  final AssistantOperation operation;
  final Map<String, Object?>? decoded;
  final void Function(String, String) onOpenReference;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final running = operation.status == AssistantOperationStatus.running;
    final failed =
        operation.status == AssistantOperationStatus.failed ||
        operation.error != null;
    final colors = Theme.of(context).colorScheme;
    final label =
        '${running
            ? '正在'
            : failed
            ? '未能'
            : '已'}${assistantToolLabel(operation.toolName)}';
    return Padding(
      key: ValueKey('assistant-read-${operation.callId}'),
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      child: AppExpansionTile(
        key: PageStorageKey('read-${operation.callId}'),
        initiallyExpanded: initiallyExpanded,
        insetHeader: false,
        headerPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceXs,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceMd,
          0,
          AppMetrics.spaceMd,
          AppMetrics.spaceMd,
        ),
        leading: running
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                failed ? Icons.error_outline : Icons.check_circle_outline,
                size: AppMetrics.iconSm,
                color: failed ? colors.error : colors.primary,
              ),
        title: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: failed ? colors.error : colors.onSurfaceVariant,
          ),
        ),
        children: [
          _ResultDetails(
            decoded: decoded,
            operation: operation,
            onOpenReference: onOpenReference,
            inlineData: false,
          ),
        ],
      ),
    );
  }
}

class _ResultDetails extends StatelessWidget {
  const _ResultDetails({
    required this.decoded,
    required this.operation,
    required this.onOpenReference,
    this.inlineData = false,
  });
  final AssistantOperation operation;
  final Map<String, Object?>? decoded;
  final void Function(String, String) onOpenReference;
  final bool inlineData;

  @override
  Widget build(BuildContext context) {
    final decoded = this.decoded;
    final references = decoded?['references'];
    final message = decoded?['message'] ?? operation.error;
    final url = decoded?['url'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
            child: Text(
              '$message'
                  .replaceFirst('Invalid argument(s): ', '')
                  .replaceFirst('Bad state: ', ''),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: context.appColors.error),
            ),
          ),
        if (url is String && url.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Text(
              url.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ),
        if (references is List)
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              for (final reference in references)
                if (reference is Map<String, dynamic> &&
                    reference['id'] is String)
                  TextButton.icon(
                    onPressed: () => onOpenReference(
                      '${reference['type'] ?? 'mission'}',
                      '${reference['id']}',
                    ),
                    icon: Icon(
                      reference['type'] == 'goal'
                          ? Icons.track_changes
                          : Icons.task_outlined,
                      size: AppMetrics.iconSm,
                    ),
                    label: Text('打开${reference['title'] ?? '记录'}'),
                  ),
            ],
          ),
        if (decoded == null && operation.output?.isNotEmpty == true)
          SelectableText(
            operation.output!,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (decoded != null)
          if (inlineData)
            _rawData(context, decoded)
          else
            AppExpansionTile(
              insetHeader: false,
              headerPadding: const EdgeInsets.symmetric(
                vertical: AppMetrics.spaceXs,
              ),
              childrenPadding: EdgeInsets.zero,
              title: Text(
                '查看返回数据',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              children: [_rawData(context, decoded)],
            ),
      ],
    );
  }

  Widget _rawData(BuildContext context, Map<String, Object?> decoded) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        decoration: BoxDecoration(
          color: context.appColors.surfaceMuted,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        child: _OperationRawData(
          text: const JsonEncoder.withIndent(' ').convert(decoded),
        ),
      );

  static Map<String, Object?>? _decode(String? output) {
    if (output == null) {
      return null;
    }
    try {
      final value = jsonDecode(output);
      return value is Map<String, dynamic>
          ? Map<String, Object?>.from(value)
          : null;
    } catch (_) {
      return null;
    }
  }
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
