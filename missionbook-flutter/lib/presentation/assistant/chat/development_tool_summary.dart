import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';

/// 单个工具调用的结构化摘要（命令/路径/搜索词 + 退出码或计数）。
class DevelopmentToolSummary {
  const DevelopmentToolSummary({
    this.title,
    this.exitCode,
    this.badge,
  });

  /// 补充主信息（如具体命令、文件路径、搜索模式）；为空时不重复显示工具名。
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

/// 判断工具名是否属于文件内容读取类，供摘要条和预览按钮共用。
bool isDevelopmentReadTool(String toolName) {
  final lower = toolName.toLowerCase();
  return _readKeywords.any(lower.contains);
}

/// 从工具 JSON 参数中提取首个有效路径，流式不完整 JSON 安全返回 null。
String? extractDevelopmentToolPath(String rawArguments) =>
    _firstLine(_argumentString(rawArguments, _pathKeys));

/// 从工具调用解析结构化摘要；无法识别或不适用时返回 null。
DevelopmentToolSummary? developmentToolSummary(ToolChatItem item) {
  final name = item.name.toLowerCase();
  final result = item.resultText;

  if (_matches(name, _commandKeywords)) {
    final command = _firstLine(_argumentString(item.arguments, _commandKeys));
    final exitCode = _lastExitCode(result);
    final summary = DevelopmentToolSummary(title: command, exitCode: exitCode);
    return summary.isEmpty ? null : summary;
  }

  if (_matches(name, _searchKeywords)) {
    final pattern = _firstLine(_argumentString(item.arguments, _searchKeys));
    final hits = _nonEmptyLineCount(result);
    return DevelopmentToolSummary(title: pattern, badge: '$hits 命中');
  }

  if (isDevelopmentReadTool(name)) {
    final path = extractDevelopmentToolPath(item.arguments);
    final lines = _lineCount(result);
    return DevelopmentToolSummary(title: path, badge: '$lines 行');
  }

  // edit/write 类交由改动卡展示，其余无法识别一律不展示摘要。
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
    // 流式参数可能仍是半截 JSON，忽略即可。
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

/// 单遍统计非空行数，避免对大结果做 `split('\n')` 产生临时列表。
int _nonEmptyLineCount(String text) {
  var count = 0;
  var hasNonWhitespace = false;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A) {
      if (hasNonWhitespace) count++;
      hasNonWhitespace = false;
    } else if (unit != 0x20 && unit != 0x09 && unit != 0x0D) {
      hasNonWhitespace = true;
    }
  }
  if (hasNonWhitespace) count++;
  return count;
}

/// 单遍统计行数（忽略首尾纯空白时的空文本）。
int _lineCount(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _isAsciiWhitespace(text.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isAsciiWhitespace(text.codeUnitAt(end - 1))) {
    end--;
  }
  if (start >= end) return 0;
  var lines = 1;
  for (var i = start; i < end; i++) {
    if (text.codeUnitAt(i) == 0x0A) lines++;
  }
  return lines;
}

bool _isAsciiWhitespace(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D;

/// 工具卡头部的结构化摘要条；无可展示摘要时占位为空。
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
            Text(
              summary.badge!,
              style: textTheme.labelSmall?.copyWith(
                color: colors.textSecondary,
              ),
            ),
            if (exitCode != null) const SizedBox(width: AppMetrics.spaceSm),
          ],
          if (exitCode != null)
            Text(
              'exit $exitCode',
              style: textTheme.labelSmall?.copyWith(
                color: exitCode == 0 ? colors.primary : colors.error,
              ),
            ),
        ],
      ),
    );
  }
}
