import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

class DevelopmentToolSummary {
  const DevelopmentToolSummary({this.title, this.exitCode, this.badge});

  final String? title;
  final int? exitCode;
  final String? badge;

  bool get isEmpty => title == null && exitCode == null && badge == null;
}

const _commandKeywords = ['exec', 'command', 'shell', 'bash', 'run'];
const _searchKeywords = ['grep', 'search', 'glob'];
const _readKeywords = ['read', 'cat', 'open', 'view_file'];
const _pathKeys = ['path', 'file_path', 'filePath', 'file'];
const _searchKeys = ['pattern', 'query', 'glob', 'regex'];
const _commandKeys = ['command', 'cmd'];

final _exitCodePattern = RegExp(
  r'exit(?:ed)?(?: with)?(?: code)?[: =]*(-?\d+)',
  caseSensitive: false,
);

bool isDevelopmentReadTool(String toolName) =>
    _readKeywords.any(toolName.toLowerCase().contains);

String? extractDevelopmentToolPath(String rawArguments) =>
    _firstLine(_argumentString(rawArguments, _pathKeys));

DevelopmentToolSummary? developmentToolSummary(ToolChatItem item) {
  final name = item.name.toLowerCase();
  final result = item.resultText;

  if (_matches(name, _commandKeywords)) {
    final summary = DevelopmentToolSummary(
      title: _firstLine(_argumentString(item.arguments, _commandKeys)),
      exitCode: _lastExitCode(result),
    );
    return summary.isEmpty ? null : summary;
  }
  if (_matches(name, _searchKeywords)) {
    return DevelopmentToolSummary(
      title: _firstLine(_argumentString(item.arguments, _searchKeys)),
      badge: '${_nonEmptyLineCount(result)} 命中',
    );
  }
  if (isDevelopmentReadTool(name)) {
    return DevelopmentToolSummary(
      title: extractDevelopmentToolPath(item.arguments),
      badge: '${_lineCount(result)} 行',
    );
  }
  return null;
}

bool _matches(String name, List<String> keywords) =>
    keywords.any(name.contains);

String? _argumentString(String raw, List<String> keys) {
  final text = raw.trimRight();
  if (!text.endsWith('}')) return null;
  try {
    final value = jsonDecode(text);
    if (value is Map) {
      for (final key in keys) {
        final v = value[key];
        if (v is String && v.trim().isNotEmpty) return v;
      }
    }
  } on FormatException {
    // 流式参数可能是半截 JSON。
  }
  return null;
}

String? _firstLine(String? text) {
  if (text == null) return null;
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return null;
  final newline = trimmed.indexOf('\n');
  final line = (newline == -1 ? trimmed : trimmed.substring(0, newline)).trim();
  return line.isEmpty ? null : line;
}

int? _lastExitCode(String text) {
  int? last;
  for (final match in _exitCodePattern.allMatches(text)) {
    final parsed = int.tryParse(match.group(1)!);
    if (parsed != null) last = parsed;
  }
  return last;
}

int _nonEmptyLineCount(String text) {
  var count = 0;
  var hasContent = false;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A) {
      if (hasContent) count++;
      hasContent = false;
    } else if (unit != 0x20 && unit != 0x09 && unit != 0x0D) {
      hasContent = true;
    }
  }
  return hasContent ? count + 1 : count;
}

int _lineCount(String text) {
  final body = text.trim();
  if (body.isEmpty) return 0;
  var lines = 1;
  for (var i = 0; i < body.length; i++) {
    if (body.codeUnitAt(i) == 0x0A) lines++;
  }
  return lines;
}

class DevelopmentToolSummaryStrip extends StatelessWidget {
  const DevelopmentToolSummaryStrip({super.key, required this.item});

  final ToolChatItem item;

  @override
  Widget build(BuildContext context) {
    final summary = developmentToolSummary(item);
    if (summary == null || summary.isEmpty) return const SizedBox.shrink();

    final exitCode = summary.exitCode;
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.labelSmall?.copyWith(
      color: colors.textSecondary,
    );
    return Padding(
      key: ValueKey('development-tool-summary-${item.callId}'),
      padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
      child: Row(
        children: [
          if (summary.title != null) ...[
            Flexible(
              child: Text(
                summary.title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: colors.textSecondary,
                ),
              ),
            ),
            if (summary.badge != null || exitCode != null)
              const SizedBox(width: AppMetrics.spaceSm),
          ],
          if (summary.badge != null) ...[
            Text(summary.badge!, style: secondary),
            if (exitCode != null) const SizedBox(width: AppMetrics.spaceSm),
          ],
          if (exitCode != null)
            Text(
              'exit $exitCode',
              style: secondary?.copyWith(
                color: exitCode == 0 ? colors.primary : colors.error,
              ),
            ),
        ],
      ),
    );
  }
}
