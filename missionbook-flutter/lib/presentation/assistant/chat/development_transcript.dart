import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_common_widgets.dart';
import '../shared/assistant_markdown.dart';
import '../shared/assistant_thinking.dart';
import 'development_diff.dart';
import 'development_file_preview.dart';
import 'development_tool_summary.dart';

sealed class DevelopmentTranscriptRow {
  const DevelopmentTranscriptRow();
  String get key;
}

final class DevelopmentUserRow extends DevelopmentTranscriptRow {
  const DevelopmentUserRow(this.item);
  final UserChatItem item;
  @override
  String get key => 'user-${item.key}';
}

final class DevelopmentProcessRow extends DevelopmentTranscriptRow {
  const DevelopmentProcessRow({required this.entries, required this.key});
  final List<DevelopmentProcessEntry> entries;
  @override
  final String key;
}

final class DevelopmentFinalAnswerRow extends DevelopmentTranscriptRow {
  const DevelopmentFinalAnswerRow(this.item);
  final AssistantChatItem item;
  @override
  String get key => 'answer-${item.key}';
}

final class DevelopmentNoticeRow extends DevelopmentTranscriptRow {
  const DevelopmentNoticeRow(this.item);
  final NoticeChatItem item;
  @override
  String get key => 'notice-${item.key}';
}

sealed class DevelopmentProcessEntry {
  const DevelopmentProcessEntry();
  String get key;
}

final class DevelopmentThoughtEntry extends DevelopmentProcessEntry {
  const DevelopmentThoughtEntry(this.item);
  final AssistantChatItem item;
  @override
  String get key => 'thought-${item.key}';
}

final class DevelopmentNoteEntry extends DevelopmentProcessEntry {
  const DevelopmentNoteEntry(this.item);
  final AssistantChatItem item;
  @override
  String get key => 'note-${item.key}';
}

final class DevelopmentToolEntry extends DevelopmentProcessEntry {
  const DevelopmentToolEntry(this.item);
  final ToolChatItem item;
  @override
  String get key => 'tool-${item.key}';
}

sealed class DevelopmentProcessBlock {
  const DevelopmentProcessBlock();
  String get key;
}

final class DevelopmentThoughtBlock extends DevelopmentProcessBlock {
  const DevelopmentThoughtBlock(this.entry);
  final DevelopmentThoughtEntry entry;
  @override
  String get key => entry.key;
}

final class DevelopmentNoteBlock extends DevelopmentProcessBlock {
  const DevelopmentNoteBlock(this.entry);
  final DevelopmentNoteEntry entry;
  @override
  String get key => entry.key;
}

final class DevelopmentToolRunBlock extends DevelopmentProcessBlock {
  const DevelopmentToolRunBlock(this.tools);
  final List<DevelopmentToolEntry> tools;
  @override
  String get key => 'tools-${tools.first.key}';
}

List<DevelopmentTranscriptRow> groupDevelopmentChatItems(List<ChatItem> items) {
  final rows = <DevelopmentTranscriptRow>[];
  var turn = <ChatItem>[];

  void flushTurn() {
    if (turn.isEmpty) return;
    final turnItems = turn;
    turn = <ChatItem>[];
    final finalAnswer = _finalAnswerOf(turnItems);
    final entries = <DevelopmentProcessEntry>[];

    void flushProcess() {
      if (entries.isEmpty) return;
      rows.add(
        DevelopmentProcessRow(
          entries: List.unmodifiable(entries),
          key: entries.first.key,
        ),
      );
      entries.clear();
    }

    for (final item in turnItems) {
      if (item is AssistantChatItem) {
        if (item.reasoning.trim().isNotEmpty) {
          entries.add(DevelopmentThoughtEntry(item));
        }
        if (identical(item, finalAnswer)) {
          flushProcess();
          rows.add(DevelopmentFinalAnswerRow(item));
        } else if (item.text.trim().isNotEmpty) {
          entries.add(DevelopmentNoteEntry(item));
        }
      } else if (item is ToolChatItem) {
        entries.add(DevelopmentToolEntry(item));
      } else if (item is NoticeChatItem) {
        flushProcess();
        rows.add(DevelopmentNoticeRow(item));
      }
    }
    flushProcess();
  }

  for (final item in items) {
    if (item is UserChatItem) {
      flushTurn();
      if (_userHasContent(item)) rows.add(DevelopmentUserRow(item));
    } else {
      turn.add(item);
    }
  }
  flushTurn();
  return rows;
}

bool _userHasContent(UserChatItem item) =>
    item.text.trim().isNotEmpty ||
    item.images.isNotEmpty ||
    item.files.isNotEmpty;

AssistantChatItem? _finalAnswerOf(List<ChatItem> items) {
  AssistantChatItem? marked;
  AssistantChatItem? lastText;
  for (final item in items) {
    if (item is! AssistantChatItem) continue;
    if (item.isFinalAnswer) marked = item;
    if (!item.screenLine && item.text.trim().isNotEmpty) lastText = item;
  }
  return marked ?? lastText;
}

List<DevelopmentProcessBlock> groupDevelopmentProcess(
  List<DevelopmentProcessEntry> entries,
) {
  final blocks = <DevelopmentProcessBlock>[];
  var tools = <DevelopmentToolEntry>[];

  void flushTools() {
    if (tools.isEmpty) return;
    blocks.add(DevelopmentToolRunBlock(List.unmodifiable(tools)));
    tools = <DevelopmentToolEntry>[];
  }

  for (final entry in entries) {
    switch (entry) {
      case DevelopmentThoughtEntry():
        flushTools();
        blocks.add(DevelopmentThoughtBlock(entry));
      case DevelopmentNoteEntry():
        flushTools();
        blocks.add(DevelopmentNoteBlock(entry));
      case DevelopmentToolEntry():
        tools.add(entry);
    }
  }
  flushTools();
  return blocks;
}

enum DevelopmentToolKind { command, read, edit, search, other }

DevelopmentToolKind developmentToolKindOf(ToolChatItem tool) {
  switch (tool.name.toLowerCase()) {
    case 'bash' || 'sh' || 'shell' || 'terminal' || 'job_output' || 'job_kill':
      return DevelopmentToolKind.command;
    case 'read' || 'read_file' || 'read_image' || 'view':
      return DevelopmentToolKind.read;
    case 'write' || 'edit' || 'apply_patch':
      return DevelopmentToolKind.edit;
    case 'str_replace_editor':
      return _jsonString(tool.arguments, 'command') == 'view'
          ? DevelopmentToolKind.read
          : DevelopmentToolKind.edit;
    case 'grep' || 'glob' || 'search' || 'web_search' || 'find':
      return DevelopmentToolKind.search;
    default:
      return DevelopmentToolKind.other;
  }
}

String? _jsonString(String raw, String key) {
  final text = raw.trimRight();
  if (!text.endsWith('}')) return null;
  try {
    final value = jsonDecode(text);
    if (value is Map && value[key] is String) return value[key] as String;
  } on FormatException {
    // 流式参数可能是半截 JSON。
  }
  return null;
}

class DevelopmentToolSummary {
  const DevelopmentToolSummary({
    this.commands = 0,
    this.readFiles = 0,
    this.editedFiles = 0,
    this.searches = 0,
    this.other = 0,
    this.failed = 0,
    this.total = 0,
  });

  final int commands;
  final int readFiles;
  final int editedFiles;
  final int searches;
  final int other;
  final int failed;
  final int total;

  bool get isEmpty => total == 0;

  bool get needsAttention => failed > 0;
}

DevelopmentToolSummary summarizeDevelopmentTools(Iterable<ToolChatItem> tools) {
  var commands = 0;
  var readFiles = 0;
  var editedFiles = 0;
  var searches = 0;
  var other = 0;
  var failed = 0;
  var total = 0;
  for (final tool in tools) {
    total++;
    if (tool.status == ToolStatus.failed) failed++;
    switch (developmentToolKindOf(tool)) {
      case DevelopmentToolKind.command:
        commands++;
      case DevelopmentToolKind.read:
        readFiles++;
      case DevelopmentToolKind.edit:
        editedFiles++;
      case DevelopmentToolKind.search:
        searches++;
      case DevelopmentToolKind.other:
        other++;
    }
  }
  return DevelopmentToolSummary(
    commands: commands,
    readFiles: readFiles,
    editedFiles: editedFiles,
    searches: searches,
    other: other,
    failed: failed,
    total: total,
  );
}

bool developmentToolsNeedAttention(Iterable<ToolChatItem> tools) => tools.any(
  (tool) =>
      tool.status == ToolStatus.failed ||
      tool.status == ToolStatus.awaitingApproval,
);

String developmentToolSummaryLabel(DevelopmentToolSummary summary) {
  final parts = <String>[
    if (summary.commands > 0) '执行 ${summary.commands} 条命令',
    if (summary.editedFiles > 0) '修改 ${summary.editedFiles} 个文件',
    if (summary.readFiles > 0) '读取 ${summary.readFiles} 个文件',
    if (summary.searches > 0) '搜索 ${summary.searches} 次',
    if (summary.other > 0) '${summary.other} 个其他操作',
  ];
  if (parts.isEmpty) return '共 ${summary.total} 个工具调用';
  if (summary.failed > 0) parts.add('${summary.failed} 个失败');
  return parts.join(' · ');
}

String developmentProcessLabel(DevelopmentProcessRow row) {
  final tools = row.entries.whereType<DevelopmentToolEntry>().map(
    (entry) => entry.item,
  );
  if (tools.isNotEmpty) {
    return developmentToolSummaryLabel(summarizeDevelopmentTools(tools));
  }
  for (final entry in row.entries) {
    if (entry is DevelopmentThoughtEntry) {
      return _thinkingPreview(entry.item.reasoning);
    }
  }
  for (final entry in row.entries) {
    if (entry is DevelopmentNoteEntry) return _firstLine(entry.item.text);
  }
  return '过程';
}

String _thinkingPreview(String text) {
  final line = _firstLine(text)
      .replaceAll(RegExp(r'^\s*[-+*>#]+\s*'), '')
      .replaceAll(RegExp(r'[*_`~]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return line.isEmpty ? '思考' : line;
}

String _firstLine(String text) {
  final trimmed = text.trimLeft();
  final newline = trimmed.indexOf('\n');
  return (newline == -1 ? trimmed : trimmed.substring(0, newline)).trim();
}

class DevelopmentTranscript extends StatefulWidget {
  const DevelopmentTranscript({
    super.key,
    required this.items,
    this.running = false,
    this.onRetry,
    this.onOpenSettings,
  });

  final List<ChatItem> items;
  final bool running;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenSettings;

  @override
  State<DevelopmentTranscript> createState() => _DevelopmentTranscriptState();
}

/// 同一轮的工具、思考和最终回答会相互改变分组。只复用已结束的前缀，
/// 编辑历史、重连换源时重新分组，避免把旧的最终回答留在过程行里。
class DevelopmentRowCache {
  List<ChatItem>? _source;
  int _cut = 0;
  List<DevelopmentTranscriptRow> _prefix = const [];
  List<DevelopmentTranscriptRow> _rows = const [];

  List<DevelopmentTranscriptRow> resolve(List<ChatItem> items) {
    final old = _source;
    if (identical(items, old)) return _rows;
    final durable = items is LiveChatItems ? items.durableLength : items.length;
    final shared =
        items is LiveChatItems &&
        old is LiveChatItems &&
        items.sharesDurablePrefix(old);
    if (!shared) {
      var cut = durable;
      while (cut > 0 && items[cut - 1] is! UserChatItem) {
        cut--;
      }
      // 保留末轮用户行，与后续草稿一起重新判断。
      if (cut > 0) cut--;
      if (cut != _cut || old == null || !_samePrefix(items, old, cut)) {
        _prefix = groupDevelopmentChatItems(items.sublist(0, cut));
      }
      _cut = cut;
    }
    _source = items;
    return _rows = [
      ..._prefix,
      ...groupDevelopmentChatItems(items.sublist(_cut)),
    ];
  }

  bool _samePrefix(List<ChatItem> a, List<ChatItem> b, int length) {
    for (var i = 0; i < length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }
}

class _DevelopmentTranscriptState extends State<DevelopmentTranscript> {
  final _cache = DevelopmentRowCache();

  @override
  Widget build(BuildContext context) {
    final rows = _cache.resolve(widget.items);
    final indices = {
      for (var i = 0; i < rows.length; i++) ValueKey(rows[i].key): i,
    };
    return SliverList.builder(
      itemCount: rows.length,
      findChildIndexCallback: (key) => indices[key],
      itemBuilder: (context, index) {
        final row = rows[index];
        return _ReadingRow(
          key: ValueKey(row.key),
          child: switch (row) {
            DevelopmentUserRow() => DevelopmentUserBubble(item: row.item),
            DevelopmentProcessRow() => DevelopmentProcessView(
              key: ValueKey('development-process-state-${row.key}'),
              row: row,
              running: widget.running,
            ),
            DevelopmentFinalAnswerRow() => DevelopmentFinalAnswer(
              item: row.item,
            ),
            DevelopmentNoticeRow() => DevelopmentNoticeRowView(
              item: row.item,
              onRetry: widget.onRetry,
              onOpenSettings: widget.onOpenSettings,
            ),
          },
        );
      },
    );
  }
}

class DevelopmentUserBubble extends StatelessWidget {
  const DevelopmentUserBubble({super.key, required this.item});
  final UserChatItem item;

  @override
  Widget build(BuildContext context) {
    final hasText = item.text.trim().isNotEmpty;
    if (!hasText && item.images.isEmpty && item.files.isEmpty) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        key: ValueKey('development-user-${item.key}'),
        constraints: const BoxConstraints(maxWidth: 760),
        margin: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item.images.isNotEmpty || item.files.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  bottom: hasText ? AppMetrics.spaceSm : 0,
                ),
                child: Wrap(
                  spacing: AppMetrics.spaceXs,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    for (final image in item.images)
                      _AttachmentBadge(
                        icon: Icons.image_outlined,
                        label: image.name?.trim().isNotEmpty == true
                            ? image.name!
                            : '图片附件',
                      ),
                    for (final file in item.files)
                      _AttachmentBadge(
                        icon: Icons.attach_file_rounded,
                        label: _fileLabel(file),
                      ),
                  ],
                ),
              ),
            if (hasText) SelectableText(item.text),
          ],
        ),
      ),
    );
  }

  static String _fileLabel(FileAttachment file) {
    final name = file.name?.trim().isNotEmpty == true ? file.name! : '文件';
    final bytes = file.bytes;
    if (bytes == null || bytes <= 0) return name;
    final size = bytes < 1024
        ? '${bytes}B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(0)}KB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    return '$name · $size';
  }
}

class _AttachmentBadge extends StatelessWidget {
  const _AttachmentBadge({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppMetrics.iconXs, color: colors.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class DevelopmentProcessView extends StatefulWidget {
  const DevelopmentProcessView({
    super.key,
    required this.row,
    this.running = false,
  });

  final DevelopmentProcessRow row;
  final bool running;

  @override
  State<DevelopmentProcessView> createState() => _DevelopmentProcessViewState();
}

class _DevelopmentProcessViewState extends State<DevelopmentProcessView> {
  late bool _expanded = _needsAttention;
  late bool _manuallyToggled = false;

  bool get _needsAttention => widget.row.entries.any(
    (entry) =>
        entry is DevelopmentToolEntry &&
        (entry.item.status == ToolStatus.failed ||
            entry.item.status == ToolStatus.awaitingApproval),
  );

  bool get _hasRunningTool => widget.row.entries.any(
    (entry) =>
        entry is DevelopmentToolEntry &&
        (entry.item.status == ToolStatus.streaming ||
            entry.item.status == ToolStatus.running),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final saved =
        PageStorage.maybeOf(context)?.readState(context, identifier: widget.key)
            as bool?;
    if (saved != null) {
      _expanded = saved;
      _manuallyToggled = true;
    }
  }

  @override
  void didUpdateWidget(covariant DevelopmentProcessView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_manuallyToggled && _needsAttention) _expanded = true;
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
      _manuallyToggled = true;
    });
    if (widget.key != null) {
      PageStorage.maybeOf(
        context,
      )?.writeState(context, _expanded, identifier: widget.key);
    }
    AssistantExpansionNotification(_expanded).dispatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final thoughts = widget.row.entries.whereType<DevelopmentThoughtEntry>();
    final hasTools = widget.row.entries.any(
      (entry) => entry is DevelopmentToolEntry,
    );
    if (!hasTools && thoughts.length == 1) {
      final thought = thoughts.single;
      return Padding(
        padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
        child: AssistantThinking(
          key: ValueKey('development-thinking-${thought.item.key}'),
          text: thought.item.reasoning,
          streaming: thought.item.streaming && widget.running,
        ),
      );
    }
    final blocks = groupDevelopmentProcess(widget.row.entries);
    final singleToolRun =
        blocks.length == 1 && blocks.single is DevelopmentToolRunBlock
        ? blocks.single as DevelopmentToolRunBlock
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _CollapseHeader(
            surfaceKey: ValueKey('development-process-${widget.row.key}'),
            expanded: _expanded,
            onTap: _toggle,
            label: developmentProcessLabel(widget.row),
            leading: widget.running && _hasRunningTool
                ? const SizedBox.square(
                    dimension: AppMetrics.iconSm,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _needsAttention
                        ? Icons.error_outline_rounded
                        : Icons.toc_rounded,
                    size: AppMetrics.iconSm,
                    color: _needsAttention
                        ? context.appColors.warning
                        : context.appColors.textSecondary,
                  ),
          ),
          if (_expanded)
            Container(
              margin: const EdgeInsets.only(top: AppMetrics.spaceSm),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: context.appColors.hairline),
                ),
              ),
              padding: const EdgeInsets.only(left: AppMetrics.spaceSm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (singleToolRun != null)
                    for (final tool in singleToolRun.tools)
                      DevelopmentToolCard(
                        key: ValueKey('development-tool-card-${tool.key}'),
                        item: tool.item,
                      )
                  else
                    for (final block in blocks)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceSm,
                        ),
                        child: switch (block) {
                          DevelopmentThoughtBlock() => AssistantThinking(
                            key: ValueKey(block.key),
                            text: block.entry.item.reasoning,
                            streaming:
                                block.entry.item.streaming && widget.running,
                          ),
                          DevelopmentNoteBlock() => AssistantMarkdown(
                            text: block.entry.item.text,
                            compact: true,
                            streaming:
                                block.entry.item.streaming && widget.running,
                          ),
                          DevelopmentToolRunBlock() => DevelopmentToolRunView(
                            key: ValueKey(
                              'development-tools-state-${block.key}',
                            ),
                            tools: block.tools,
                          ),
                        },
                      ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CollapseHeader extends StatelessWidget {
  const _CollapseHeader({
    required this.surfaceKey,
    required this.label,
    required this.leading,
    required this.expanded,
    required this.onTap,
  });

  final Key surfaceKey;
  final String label;
  final Widget leading;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: expanded,
    child: AppInteractiveSurface(
      key: surfaceKey,
      onTap: onTap,
      selected: expanded,
      child: Row(
        children: [
          leading,
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ),
          Icon(
            expanded ? Icons.expand_less : Icons.expand_more,
            size: AppMetrics.iconSm,
          ),
        ],
      ),
    ),
  );
}

class DevelopmentToolRunView extends StatefulWidget {
  const DevelopmentToolRunView({super.key, required this.tools});
  final List<DevelopmentToolEntry> tools;

  @override
  State<DevelopmentToolRunView> createState() => _DevelopmentToolRunViewState();
}

class _DevelopmentToolRunViewState extends State<DevelopmentToolRunView> {
  late bool _expanded = _needsAttention;

  bool get _needsAttention =>
      developmentToolsNeedAttention(widget.tools.map((entry) => entry.item));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final saved =
        PageStorage.maybeOf(context)?.readState(context, identifier: widget.key)
            as bool?;
    if (saved != null) _expanded = saved;
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (widget.key != null) {
      PageStorage.maybeOf(
        context,
      )?.writeState(context, _expanded, identifier: widget.key);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = summarizeDevelopmentTools(
      widget.tools.map((entry) => entry.item),
    );
    final failed = summary.failed > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _CollapseHeader(
          surfaceKey: ValueKey('development-tools-${widget.tools.first.key}'),
          expanded: _expanded,
          onTap: _toggle,
          label: developmentToolSummaryLabel(summary),
          leading: Icon(
            failed ? Icons.error_outline_rounded : Icons.terminal_rounded,
            size: AppMetrics.iconSm,
            color: failed
                ? context.appColors.error
                : context.appColors.textSecondary,
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in widget.tools)
                  DevelopmentToolCard(item: entry.item),
              ],
            ),
          ),
      ],
    );
  }
}

class DevelopmentToolCard extends StatelessWidget {
  const DevelopmentToolCard({super.key, required this.item});
  final ToolChatItem item;

  static String statusLabel(ToolStatus status) => switch (status) {
    ToolStatus.streaming => '准备中',
    ToolStatus.running => '执行中',
    ToolStatus.awaitingApproval => '等待确认',
    ToolStatus.succeeded => '已完成',
    ToolStatus.failed => '失败',
    ToolStatus.denied => '已拒绝',
    ToolStatus.cancelled => '已取消',
  };

  @override
  Widget build(BuildContext context) {
    final result = item.resultText.trim();
    final changes = extractDevelopmentFileChanges(item);
    final canPreview = result.isNotEmpty && isDevelopmentReadTool(item.name);
    final failed =
        item.status == ToolStatus.failed || item.status == ToolStatus.denied;
    final needsAttention =
        item.status == ToolStatus.failed ||
        item.status == ToolStatus.awaitingApproval;
    return Container(
      key: ValueKey('development-tool-${item.key}'),
      margin: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: context.appColors.hairline),
      ),
      child: ExpansionTile(
        initiallyExpanded: needsAttention,
        tilePadding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceMd,
          0,
          AppMetrics.spaceMd,
          AppMetrics.spaceMd,
        ),
        leading: Icon(
          failed ? Icons.error_outline_rounded : Icons.terminal_rounded,
          size: AppMetrics.iconMd,
          color: failed ? context.appColors.error : context.appColors.primary,
        ),
        title: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  DevelopmentToolSummaryStrip(item: item),
                ],
              ),
            ),
            if (canPreview)
              IconButton(
                key: Key('development-preview-${item.callId}'),
                tooltip: '预览',
                icon: const Icon(Icons.visibility_outlined),
                iconSize: AppMetrics.iconMd,
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(
                  showDevelopmentFilePreview(
                    context,
                    title:
                        extractDevelopmentToolPath(item.arguments) ?? item.name,
                    content: result,
                  ),
                ),
              ),
          ],
        ),
        subtitle: Text(
          result.isEmpty
              ? statusLabel(item.status)
              : '${statusLabel(item.status)} · ${_preview(result)}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: failed ? context.appColors.error : null,
          ),
        ),
        children: [
          if (changes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: DevelopmentChangeCard(
                changes: changes,
                onOpen: (change) => _openChangeDiff(context, changes, change),
              ),
            ),
          if (item.arguments.trim().isNotEmpty)
            _CodePanel(title: '参数', text: item.arguments),
          if (result.isNotEmpty) _CodePanel(title: '结果', text: result),
        ],
      ),
    );
  }

  static String _preview(String value) {
    final oneLine = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 120 ? oneLine : '${oneLine.substring(0, 119)}…';
  }

  void _openChangeDiff(
    BuildContext context,
    List<DevelopmentFileChange> changes,
    DevelopmentFileChange change,
  ) {
    final index = changes.indexOf(change);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DevelopmentChangeDiffPage(
            changes: changes,
            initialIndex: index < 0 ? 0 : index,
          ),
        ),
      ),
    );
  }
}

class DevelopmentFinalAnswer extends StatefulWidget {
  const DevelopmentFinalAnswer({super.key, required this.item});
  final AssistantChatItem item;

  @override
  State<DevelopmentFinalAnswer> createState() => _DevelopmentFinalAnswerState();
}

class _DevelopmentFinalAnswerState extends State<DevelopmentFinalAnswer> {
  Future<void> _copy() async {
    final text = widget.item.text.trim();
    if (text.isEmpty) return;
    var feedback = '已复制回复';
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      feedback = '复制失败，请重试';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(feedback)));
  }

  Future<void> _selectText() async {
    final text = widget.item.text.trim();
    if (text.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('选择文字'),
        content: SelectableText(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _share() async {
    final text = widget.item.text.trim();
    if (text.isEmpty) return;
    try {
      final box = context.findRenderObject() as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          title: 'MissionBook AI 回复',
          text: text,
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开系统分享面板')));
      }
    }
  }

  Widget _statusRow(IconData icon, Color color, String text) => Padding(
    padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: AppMetrics.iconSm, color: color),
        const SizedBox(width: AppMetrics.spaceXs),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = widget.item.text.trimRight();
    final streaming = widget.item.streaming;
    if (text.trim().isEmpty && !streaming && !widget.item.interrupted) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: ValueKey('development-final-answer-${widget.item.key}'),
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (text.trim().isNotEmpty)
            AssistantMarkdown(text: text, streaming: streaming),
          if (streaming)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(
                    dimension: AppMetrics.iconSm,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Text(
                    '正在输出…',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          if (widget.item.interrupted)
            _statusRow(
              Icons.stop_circle_outlined,
              context.appColors.warning,
              '本次输出已中断',
            ),
          if (!streaming && text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Wrap(
                spacing: AppMetrics.spaceXs,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  IconButton(
                    key: const Key('development-copy-answer'),
                    tooltip: '复制回复',
                    constraints: const BoxConstraints.tightFor(
                      width: AppMetrics.touchTargetMin,
                      height: AppMetrics.touchTargetMin,
                    ),
                    onPressed: _copy,
                    icon: const Icon(
                      Icons.copy_rounded,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                  IconButton(
                    key: const Key('development-select-answer'),
                    tooltip: '选择文字',
                    constraints: const BoxConstraints.tightFor(
                      width: AppMetrics.touchTargetMin,
                      height: AppMetrics.touchTargetMin,
                    ),
                    onPressed: _selectText,
                    icon: const Icon(
                      Icons.text_fields_rounded,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                  IconButton(
                    key: const Key('development-share-answer'),
                    tooltip: '分享回复',
                    onPressed: _share,
                    icon: const Icon(
                      Icons.share_outlined,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                  ..._answerMetadata(context, widget.item),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _answerMetadata(BuildContext context, AssistantChatItem item) {
    final theme = Theme.of(context);
    final color = context.appColors.textSecondary;
    final time = item.time?.toLocal();
    final usage = item.usage;
    final totals = TraceUsage.zero.add(usage);
    final tokenCount = usage == null ? null : usage.totalTokens ?? totals.total;
    final cacheHitRate = usage?.cacheReadTokens == null
        ? null
        : totals.cacheHitRate;
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
        child: Text(
          time == null
              ? '时间 —'
              : '${time.month}月${time.day}日 ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.storage_outlined, size: AppMetrics.iconSm, color: color),
            const SizedBox(width: AppMetrics.spaceXs),
            Text(
              '用量 ${tokenCount == null ? '—' : '$tokenCount tok'}',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
        child: Text(
          '缓存命中率 ${cacheHitRate == null ? '—' : '${(cacheHitRate * 100).toStringAsFixed(1)}%'}',
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
      ),
    ];
  }
}

class DevelopmentNoticeRowView extends StatelessWidget {
  const DevelopmentNoticeRowView({
    super.key,
    required this.item,
    this.onRetry,
    this.onOpenSettings,
  });

  final NoticeChatItem item;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final error = item.kind == 'error';
    final color = error
        ? context.appColors.error
        : context.appColors.textSecondary;
    final action = switch (item.kind) {
      'error' when onRetry != null => TextButton(
        onPressed: onRetry,
        child: const Text('重试'),
      ),
      'blocked' when onOpenSettings != null => TextButton(
        onPressed: onOpenSettings,
        child: const Text('权限设置'),
      ),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            error ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: AppMetrics.iconSm,
            color: color,
          ),
          const SizedBox(width: AppMetrics.spaceXs),
          Expanded(
            child: Text(
              item.text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class DevelopmentApprovalCard extends StatelessWidget {
  const DevelopmentApprovalCard({
    super.key,
    required this.request,
    required this.answering,
    required this.onDecision,
  });

  final ApprovalRequest request;
  final bool answering;
  final ValueChanged<ApprovalDecision> onDecision;

  @override
  Widget build(BuildContext context) => Padding(
    key: ValueKey('development-approval-${request.eventId}'),
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
    child: Container(
      decoration: BoxDecoration(
        color: context.appColors.warningSoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        border: Border.all(color: context.appColors.warning),
      ),
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: AppMetrics.iconMd,
                color: context.appColors.warning,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  '需要确认：${request.toolName}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(request.describe('zh')),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              FilledButton.tonal(
                key: const Key('development-approval-allow'),
                onPressed: answering
                    ? null
                    : () => onDecision(ApprovalDecision.allowOnce),
                child: Text(answering ? '提交中' : '本次允许'),
              ),
              TextButton(
                key: const Key('development-approval-reject'),
                onPressed: answering
                    ? null
                    : () => onDecision(ApprovalDecision.reject),
                child: const Text('拒绝'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        maxWidth: AppLayout.assistantReadingMaxWidth,
      ),
      child: child,
    ),
  );
}

class _CodePanel extends StatelessWidget {
  const _CodePanel({required this.title, required this.text});
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: AppMetrics.spaceXs),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 280),
          padding: const EdgeInsets.all(AppMetrics.spaceSm),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    ),
  );
}
