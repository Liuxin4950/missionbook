part of 'assistant_operation_card.dart';

class _WaitingActions extends StatelessWidget {
  const _WaitingActions({
    this.onEdit,
    required this.onCancel,
    required this.onConfirm,
    this.confirmLabel = '确认执行',
  });
  final VoidCallback? onEdit;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
    child: Wrap(
      alignment: WrapAlignment.end,
      spacing: AppMetrics.spaceSm,
      runSpacing: AppMetrics.spaceSm,
      children: [
        TextButton(onPressed: onCancel, child: const Text('取消')),
        if (onEdit != null)
          OutlinedButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconSm),
            label: const Text('修改'),
          ),
        FilledButton(onPressed: onConfirm, child: Text(confirmLabel)),
      ],
    ),
  );
}

class _ResultDetails extends StatelessWidget {
  const _ResultDetails({
    required this.decoded,
    required this.operation,
    required this.onOpenReference,
  });
  final AssistantOperation operation;
  final Map<String, Object?>? decoded;
  final void Function(String, String) onOpenReference;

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
        if (decoded ?? operation.output case final output?)
          AssistantToolReturnedData(data: output),
      ],
    );
  }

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
