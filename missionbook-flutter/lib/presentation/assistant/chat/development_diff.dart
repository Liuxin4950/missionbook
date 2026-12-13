import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_top_bar.dart';

/// 单个文件的改动摘要与其 unified diff 文本。
class DevelopmentFileChange {
  const DevelopmentFileChange({
    required this.path,
    required this.added,
    required this.removed,
    this.diff,
  });

  final String path;
  final int added;
  final int removed;

  /// unified diff 文本（可能为空，仅表示文件被改动）。
  final String? diff;
}

const _toolHints = <String>[
  'edit',
  'write',
  'apply_patch',
  'multiedit',
  'str_replace',
];
const _pathKeys = <String>['path', 'file_path', 'filePath'];
const _diffKeys = <String>['diff', 'patch'];
const _patchKeys = <String>['patch', 'diff', 'input'];

final _multiFileGitDiffPattern = RegExp(
  r'^(?:--- a/|--- /dev/null$|\+\+\+ b/)',
  multiLine: true,
);
final _applyPatchDirectivePattern = RegExp(
  r'^\*\*\* (?:Update|Add|Delete) File: (.+)$',
);
final _gitOldFilePattern = RegExp(r'^--- a/(.+)$');
final _gitNewFilePattern = RegExp(r'^\+\+\+ b/(.+)$');

/// 从工具调用中提取文件改动，无法解析时返回空列表（不抛异常）。
List<DevelopmentFileChange> extractDevelopmentFileChanges(ToolChatItem item) {
  try {
    final name = item.name.toLowerCase();
    if (!_toolHints.any(name.contains)) return const <DevelopmentFileChange>[];

    final args = _decodeArgs(item.arguments);
    final raw = item.arguments;
    final resultText = item.resultText;

    // 多文件补丁（apply_patch / 标准 unified diff）优先。
    final patchCandidates = <String>[
      for (final key in _patchKeys) ?_stringField(args, key),
      raw,
      resultText,
    ];
    for (final candidate in patchCandidates) {
      if (!_looksLikeMultiFile(candidate)) continue;
      final sections = _parsePatchSections(candidate);
      if (sections.isNotEmpty) return sections;
    }

    // 单文件改动。
    final path = _firstString(args, _pathKeys);
    if (path == null) return const <DevelopmentFileChange>[];

    String? diff = _firstString(args, _diffKeys);
    if (diff == null) {
      final oldText = _stringField(args, 'old_string');
      final newText = _stringField(args, 'new_string');
      if (oldText != null || newText != null) {
        diff = _diffFromPair(oldText ?? '', newText ?? '');
      } else {
        final content = _stringField(args, 'content');
        if (content != null) diff = _prefixed(content, '+');
      }
    }
    diff ??= _extractDiffFromText(resultText);

    if (diff == null || diff.trim().isEmpty) {
      return const <DevelopmentFileChange>[];
    }
    final (added, removed) = _countDiffLines(diff);
    return [
      DevelopmentFileChange(
        path: path,
        added: added,
        removed: removed,
        diff: diff,
      ),
    ];
  } on Object {
    return const <DevelopmentFileChange>[];
  }
}

Map<String, dynamic> _decodeArgs(String raw) {
  final text = raw.trim();
  if (text.isEmpty || !text.endsWith('}')) return const <String, dynamic>{};
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
  } on FormatException {
    // 流式或非 JSON 参数直接忽略。
  }
  return const <String, dynamic>{};
}

String? _stringField(Map<String, dynamic> args, String key) {
  final value = args[key];
  if (value is String && value.isNotEmpty) return value;
  return null;
}

String? _firstString(Map<String, dynamic> args, List<String> keys) {
  for (final key in keys) {
    final value = _stringField(args, key);
    if (value != null && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

bool _looksLikeMultiFile(String text) =>
    text.contains('*** Update File:') ||
    text.contains('*** Add File:') ||
    text.contains('*** Delete File:') ||
    _multiFileGitDiffPattern.hasMatch(text);

String _prefixed(String text, String prefix) {
  if (text.isEmpty) return '';
  final body = text.endsWith('\n')
      ? text.substring(0, text.length - 1)
      : text;
  if (body.isEmpty) return '';
  return body.split('\n').map((line) => '$prefix$line').join('\n');
}

String _diffFromPair(String oldText, String newText) {
  final parts = <String>[
    if (oldText.isNotEmpty) _prefixed(oldText, '-'),
    if (newText.isNotEmpty) _prefixed(newText, '+'),
  ];
  return parts.where((part) => part.isNotEmpty).join('\n');
}

String? _extractDiffFromText(String text) {
  if (text.trim().isEmpty) return null;
  if (text.contains('@@') || text.contains('+++ ') || text.contains('--- ')) {
    return text;
  }
  return null;
}

/// 解析 `*** Update/Add/Delete File:` 与标准 git unified diff 分段。
List<DevelopmentFileChange> _parsePatchSections(String text) {
  final lines = text.split('\n');
  final changes = <DevelopmentFileChange>[];
  String? currentPath;
  var currentDeleted = false;
  final buffer = <String>[];

  void flush() {
    if (currentPath == null) {
      buffer.clear();
      currentDeleted = false;
      return;
    }
    final diff = buffer.join('\n');
    if (diff.trim().isNotEmpty || currentDeleted) {
      final (added, removed) = _countDiffLines(diff);
      changes.add(
        DevelopmentFileChange(
          path: currentPath!,
          added: added,
          removed: removed,
          diff: diff.trim().isEmpty ? null : diff,
        ),
      );
    }
    buffer.clear();
    currentPath = null;
    currentDeleted = false;
  }

  for (final line in lines) {
    final directive = _applyPatchDirectivePattern.firstMatch(line);
    if (directive != null) {
      flush();
      currentPath = directive.group(1)!.trim();
      currentDeleted = line.startsWith('*** Delete File:');
      continue;
    }
    if (line == '--- /dev/null' || line == '+++ /dev/null') {
      continue;
    }
    final aMatch = _gitOldFilePattern.firstMatch(line);
    final bMatch = _gitNewFilePattern.firstMatch(line);
    if (aMatch != null || bMatch != null) {
      final path = (aMatch ?? bMatch)!.group(1)!.trim();
      if (currentPath != path) {
        flush();
        currentPath = path;
      }
      continue;
    }
    if (line.startsWith('diff --git') ||
        line.startsWith('index ') ||
        line.startsWith('new file mode ') ||
        line.startsWith('deleted file mode ') ||
        line.startsWith('*** Begin Patch') ||
        line.startsWith('*** End Patch') ||
        line.startsWith('***')) {
      continue;
    }
    if (currentPath != null) buffer.add(line);
  }
  flush();
  return changes;
}

/// 单遍统计 diff 的新增行数与删除行数，避免为计数再分配行列表。
(int, int) _countDiffLines(String diff) {
  var added = 0;
  var removed = 0;
  var lineStart = 0;
  final length = diff.length;
  while (lineStart < length) {
    final nextNewline = diff.indexOf('\n', lineStart);
    final lineEnd = nextNewline == -1 ? length : nextNewline;
    final lineLen = lineEnd - lineStart;
    if (lineLen > 0) {
      final first = diff.codeUnitAt(lineStart);
      if (first == 0x2B /* + */ &&
          !(lineLen >= 3 &&
              diff.codeUnitAt(lineStart + 1) == 0x2B &&
              diff.codeUnitAt(lineStart + 2) == 0x2B)) {
        added++;
      } else if (first == 0x2D /* - */ &&
          !(lineLen >= 3 &&
              diff.codeUnitAt(lineStart + 1) == 0x2D &&
              diff.codeUnitAt(lineStart + 2) == 0x2D)) {
        removed++;
      }
    }
    if (nextNewline == -1) break;
    lineStart = nextNewline + 1;
  }
  return (added, removed);
}

/// unified diff 渲染：增行绿、删行红、上下文与 hunk 中性，支持文字选择。
class DevelopmentDiffView extends StatefulWidget {
  const DevelopmentDiffView({super.key, required this.diff});

  final String diff;

  @override
  State<DevelopmentDiffView> createState() => _DevelopmentDiffViewState();
}

class _DevelopmentDiffViewState extends State<DevelopmentDiffView> {
  static const _maxStyledLines = 2000;
  late List<String> _lines;

  @override
  void initState() {
    super.initState();
    _lines = widget.diff.isEmpty ? const <String>[] : widget.diff.split('\n');
  }

  @override
  void didUpdateWidget(covariant DevelopmentDiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.diff != widget.diff) {
      _lines = widget.diff.isEmpty ? const <String>[] : widget.diff.split('\n');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.diff.isEmpty) return const SizedBox.shrink();
    final monoStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      height: 1.45,
    );
    if (_lines.length > _maxStyledLines) {
      return SelectionArea(
        child: SingleChildScrollView(
          key: const Key('development-diff-view'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          child: Text(widget.diff, style: monoStyle),
        ),
      );
    }
    return SelectionArea(
      child: SingleChildScrollView(
        key: const Key('development-diff-view'),
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in _lines) _DiffLine(line, style: monoStyle),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiffLine extends StatelessWidget {
  const _DiffLine(this.line, {required this.style});

  final String line;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    var background = Colors.transparent;
    var foreground = colors.textSecondary;
    if (line.startsWith('@@')) {
      background = colors.surfaceMuted;
      foreground = colors.textSecondary;
    } else if (line.startsWith('+') && !line.startsWith('+++')) {
      background = colors.primarySoft;
      foreground = colors.textPrimary;
    } else if (line.startsWith('-') && !line.startsWith('---')) {
      background = colors.errorSoft;
      foreground = colors.textPrimary;
    } else if (line.isNotEmpty && !line.startsWith(' ')) {
      foreground = colors.textPrimary;
    }
    return Container(
      color: background,
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: 1,
      ),
      child: Text(
        line.isEmpty ? ' ' : line,
        style: style?.copyWith(color: foreground),
      ),
    );
  }
}

/// 工具卡内的改动摘要：文件数、增删统计与最多 5 个文件行。
class DevelopmentChangeCard extends StatelessWidget {
  const DevelopmentChangeCard({
    super.key,
    required this.changes,
    required this.onOpen,
  });

  final List<DevelopmentFileChange> changes;
  final ValueChanged<DevelopmentFileChange> onOpen;

  static const _maxFiles = 5;

  @override
  Widget build(BuildContext context) {
    if (changes.isEmpty) return const SizedBox.shrink();
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final added = changes.fold<int>(0, (sum, change) => sum + change.added);
    final removed = changes.fold<int>(0, (sum, change) => sum + change.removed);
    final visible = changes.take(_maxFiles).toList(growable: false);

    return Material(
      color: colors.surfaceMuted,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '改动了 ${changes.length} 个文件 +$added −$removed',
                    style: textTheme.labelLarge?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                if (changes.length > _maxFiles)
                  TextButton(
                    key: const Key('development-change-view-all'),
                    onPressed: () => onOpen(changes.first),
                    child: const Text('查看全部'),
                  ),
              ],
            ),
            for (final change in visible) _ChangeFileRow(change, onOpen),
          ],
        ),
      ),
    );
  }
}

class _ChangeFileRow extends StatelessWidget {
  const _ChangeFileRow(this.change, this.onOpen);

  final DevelopmentFileChange change;
  final ValueChanged<DevelopmentFileChange> onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      key: Key('development-change-file-${change.path}'),
      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      onTap: () => onOpen(change),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppMetrics.spaceXs,
          horizontal: AppMetrics.spaceXs,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                change.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Text(
              '+${change.added}',
              style: textTheme.labelSmall?.copyWith(color: colors.primary),
            ),
            const SizedBox(width: AppMetrics.spaceXs),
            Text(
              '−${change.removed}',
              style: textTheme.labelSmall?.copyWith(color: colors.error),
            ),
          ],
        ),
      ),
    );
  }
}

/// 独立 diff 页：文件胶囊横向切换 + 选中文件的 unified diff。
class DevelopmentChangeDiffPage extends StatefulWidget {
  const DevelopmentChangeDiffPage({
    super.key,
    required this.changes,
    this.initialIndex = 0,
  });

  final List<DevelopmentFileChange> changes;
  final int initialIndex;

  @override
  State<DevelopmentChangeDiffPage> createState() =>
      _DevelopmentChangeDiffPageState();
}

class _DevelopmentChangeDiffPageState extends State<DevelopmentChangeDiffPage> {
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = _clampIndex(widget.initialIndex, widget.changes.length);
  }

  @override
  void didUpdateWidget(covariant DevelopmentChangeDiffPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _index = _clampIndex(_index, widget.changes.length);
  }

  static int _clampIndex(int index, int length) {
    if (length <= 0) return 0;
    if (index < 0) return 0;
    if (index >= length) return length - 1;
    return index;
  }

  @override
  Widget build(BuildContext context) {
    final changes = widget.changes;
    if (changes.isEmpty) {
      return const Scaffold(
        appBar: AppTopBar(title: '文件改动'),
        body: SizedBox.shrink(),
      );
    }
    final selected = changes[_index];
    final diffText = selected.diff ?? '';
    return Scaffold(
      appBar: const AppTopBar(title: '文件改动'),
      body: Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              itemCount: changes.length,
              separatorBuilder: (_, _) =>
                  const SizedBox(width: AppMetrics.spaceSm),
              itemBuilder: (context, index) {
                final change = changes[index];
                return ChoiceChip(
                  key: Key('development-change-chip-${change.path}'),
                  label: Text(change.path),
                  selected: index == _index,
                  onSelected: (_) => setState(() => _index = index),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.resolve(context, AppMotion.standard),
              child: diffText.isEmpty
                  ? Center(
                      key: ValueKey('empty-${selected.path}'),
                      child: Text(
                        '无文本差异内容',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      key: ValueKey(selected.path),
                      padding: const EdgeInsets.symmetric(
                        vertical: AppMetrics.spaceSm,
                      ),
                      child: DevelopmentDiffView(diff: diffText),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
