part of 'assistant_operation_card.dart';

class AssistantPlanningLibraryResultCard extends StatelessWidget {
  const AssistantPlanningLibraryResultCard({
    super.key,
    required this.controller,
    required this.input,
    required this.scope,
    required this.receipt,
    this.onOpenLibraryFile,
    this.onExportLibraryFile,
  });

  final AssistantController controller;
  final Map<String, Object?> input;
  final String? scope;
  final PlanningLibraryToolReceipt receipt;
  final void Function(String fileId, String name)? onOpenLibraryFile;
  final ValueChanged<String>? onExportLibraryFile;

  Map<String, Object?> _readPositions() {
    final positions = <String, Object?>{};
    final line = receipt.nextStartLine;
    final character = receipt.nextStartChar;
    final offset = receipt.nextOffset;
    if (line != null) return {'startLine': line};
    if (character != null) return {'startChar': character};
    if (offset != null) positions['offset'] = offset;
    return positions;
  }

  Future<void> _continueRead(BuildContext context) async {
    final fileId = receipt.fileId;
    if (controller.isBusy) return;
    final isList = scope == 'list';
    if (!isList && fileId == null) return;
    final outline = scope == 'outline';
    final nextRead = isList || outline
        ? <String, Object?>{
            'method': 'get',
            'scope': outline ? 'outline' : 'list',
            if (outline) 'fileId': fileId,
            'offset': receipt.nextOffset,
            'limit': input['limit'] as int? ?? (outline ? 30 : 12),
            if (input['query'] case final String query) 'query': query,
          }
        : <String, Object?>{
            'method': 'get',
            'scope': 'read',
            'fileId': fileId,
            'maxChars': input['maxChars'] as int? ?? 32000,
            ..._readPositions(),
            if (input['query'] case final String query) 'query': query,
          };
    try {
      await controller.send(
        '${isList || outline ? '继续浏览' : '请继续读取资料库文件「${receipt.name ?? fileId}」的下一段，并在回答中接续前文。'}'
        '使用 library 工具，参数为 ${jsonEncode(nextRead)}。',
      );
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '无法继续读取，请稍后重试')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = receipt.data;
    final name = receipt.name;
    final fileId = receipt.fileId;
    final extension = data['extension'] as String?;
    final kind = data['kind'] as String?;
    final characters = data['characters'] as int? ?? data['totalChars'] as int?;
    final lines = data['lines'] as int? ?? data['totalLines'] as int?;
    final text =
        receipt.text ??
        (data['preview'] is String ? data['preview'] as String : null);
    final readText = receipt.text;
    final isHtml = name != null && isHtmlLibraryFile(extension, name);
    final range = switch ((data['startLine'], data['endLine'])) {
      (final int start, final int end) => '第 $start–$end 行',
      _ => switch ((data['charStart'], data['charEnd'])) {
        (final int start, final int end) => '字符 $start–$end',
        _ => null,
      },
    };
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (name != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              isHtml ? Icons.web_outlined : Icons.description_outlined,
              color: colors.primary,
            ),
            title: Text(name, style: textTheme.titleSmall),
            subtitle: Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              children: [
                Text(planningFileKindLabel(kind, extension: extension)),
                if (characters != null)
                  Text(formatPlanningCharCount(characters)),
                if (lines != null) Text('$lines 行'),
                if (range != null) Text(range),
              ],
            ),
            trailing: onOpenLibraryFile == null || fileId == null
                ? null
                : IconButton(
                    tooltip: '打开资料库文件',
                    icon: const Icon(Icons.open_in_new_rounded),
                    onPressed: () => onOpenLibraryFile!(fileId, name),
                  ),
          ),
        if (data['deleted'] case final deleted?)
          Padding(
            padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            child: Text('已删除资料库副本：$deleted', style: textTheme.bodyMedium),
          ),
        if (readText != null && readText.isNotEmpty)
          AppExpansionTile(
            key: ValueKey('library-tool-read-${fileId ?? 'result'}'),
            insetHeader: false,
            headerVerticalPadding: AppMetrics.spaceXs,
            childrenPadding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            title: Text(
              '查看已读正文 · ${formatPlanningCharCount(readText.runes.length)}',
              style: textTheme.bodySmall,
            ),
            children: [SelectableText(readText, style: textTheme.bodySmall)],
          ),
        if (receipt.files.isNotEmpty)
          AppExpansionTile(
            key: ValueKey(
              'library-tool-files-${data['total'] ?? receipt.files.length}',
            ),
            insetHeader: false,
            headerVerticalPadding: AppMetrics.spaceXs,
            title: Text(
              '查看文件列表 · ${receipt.files.length} 项',
              style: textTheme.bodySmall,
            ),
            children: [
              for (final file in receipt.files)
                _PlanningLibraryFileRow(file: file, onOpen: onOpenLibraryFile),
            ],
          ),
        if (receipt.truncated)
          Padding(
            padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            child: Text(
              '本轮读取结果已按模型可用上下文收缩，保留了续读位置。',
              style: textTheme.bodySmall?.copyWith(color: colors.warning),
            ),
          ),
        if (text != null && readText == null)
          AppExpansionTile(
            insetHeader: false,
            headerVerticalPadding: AppMetrics.spaceXs,
            title: Text('查看结果预览', style: textTheme.bodySmall),
            children: [SelectableText(text, style: textTheme.bodySmall)],
          ),
        if (receipt.hasNext && (fileId != null || scope == 'list'))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: ValueKey('library-tool-continue-${fileId ?? 'list'}'),
              onPressed: controller.isBusy
                  ? null
                  : () => _continueRead(context),
              icon: const Icon(Icons.read_more_rounded),
              label: const Text('读取下一段'),
            ),
          ),
        if (isHtml && fileId != null && controller.library != null)
          AppExpansionTile(
            key: ValueKey('library-tool-html-preview-$fileId'),
            insetHeader: false,
            headerVerticalPadding: AppMetrics.spaceXs,
            title: Text('在聊天中预览网页', style: textTheme.bodySmall),
            children: [
              PlanningHtmlInlinePreview(
                library: controller.library!,
                fileId: fileId,
                title: name,
              ),
            ],
          ),
        if (fileId != null && onExportLibraryFile != null)
          TextButton.icon(
            key: ValueKey('library-tool-export-$fileId'),
            onPressed: () => onExportLibraryFile!(fileId),
            icon: const Icon(Icons.download_outlined),
            label: const Text('下载 / 另存为'),
          ),
        AssistantToolReturnedData(data: data),
      ],
    );
  }
}

class _PlanningLibraryFileRow extends StatelessWidget {
  const _PlanningLibraryFileRow({required this.file, this.onOpen});

  final Map<String, Object?> file;
  final void Function(String fileId, String name)? onOpen;

  @override
  Widget build(BuildContext context) {
    final fileId = file['fileId'] as String?;
    final name = file['name'] as String? ?? '未命名资料';
    final kind = file['kind'] as String?;
    final extension = file['extension'] as String?;
    final characters = file['characters'] as int?;
    final lines = file['lines'] as int?;
    final bytes = file['bytes'] as int?;
    final detail = [
      planningFileKindLabel(kind, extension: extension),
      if (characters != null) formatPlanningCharCount(characters),
      if (lines != null) '$lines 行',
      if (bytes != null) formatPlanningBytes(bytes),
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        isHtmlLibraryFile(extension, name)
            ? Icons.web_outlined
            : isPlanningCodeFile(kind, extension, name)
            ? Icons.code_outlined
            : Icons.description_outlined,
        color: context.appColors.primary,
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(detail),
      trailing: onOpen == null || fileId == null
          ? null
          : IconButton(
              tooltip: '打开资料库文件',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => onOpen!(fileId, name),
            ),
    );
  }
}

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
