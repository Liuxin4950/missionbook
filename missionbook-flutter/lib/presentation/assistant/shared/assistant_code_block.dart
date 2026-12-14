import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

const int assistantCodeHighlightLimit = 20000;

enum AssistantCodeTokenKind {
  plain,
  keyword,
  string,
  comment,
  number,
  punctuation,
}

@immutable
class AssistantCodeToken {
  const AssistantCodeToken(this.text, this.kind);
  final String text;
  final AssistantCodeTokenKind kind;
}

const _keywords = <String>{
  'if',
  'else',
  'elif',
  'for',
  'while',
  'do',
  'return',
  'break',
  'continue',
  'switch',
  'case',
  'default',
  'try',
  'catch',
  'finally',
  'throw',
  'class',
  'interface',
  'extends',
  'implements',
  'mixin',
  'enum',
  'struct',
  'func',
  'function',
  'def',
  'lambda',
  'const',
  'let',
  'var',
  'final',
  'static',
  'public',
  'private',
  'protected',
  'void',
  'int',
  'double',
  'bool',
  'String',
  'List',
  'Map',
  'Set',
  'Future',
  'async',
  'await',
  'yield',
  'import',
  'export',
  'from',
  'as',
  'new',
  'this',
  'super',
  'null',
  'true',
  'false',
  'None',
  'True',
  'False',
  'and',
  'or',
  'not',
  'in',
  'is',
  'with',
  'pass',
  'SELECT',
  'FROM',
  'WHERE',
  'INSERT',
  'UPDATE',
  'DELETE',
  'JOIN',
  'LEFT',
  'RIGHT',
  'INNER',
  'ORDER',
  'BY',
  'GROUP',
  'LIMIT',
  'OFFSET',
  'AND',
  'OR',
  'VALUES',
  'SET',
  'CREATE',
  'TABLE',
  'INDEX',
  'PRIMARY',
  'KEY',
  'FOREIGN',
  'echo',
  'exit',
  'then',
  'fi',
  'done',
  'local',
};

const _punctuation = '{}[](),;:.<>=+-*/%&|!?^~';

List<AssistantCodeToken> tokenizeAssistantCode(String source) {
  if (source.length > assistantCodeHighlightLimit) {
    return [AssistantCodeToken(source, AssistantCodeTokenKind.plain)];
  }
  final tokens = <AssistantCodeToken>[];
  final plain = StringBuffer();
  void flush() {
    if (plain.isEmpty) {
      return;
    }
    tokens.add(
      AssistantCodeToken(plain.toString(), AssistantCodeTokenKind.plain),
    );
    plain.clear();
  }

  var index = 0;
  while (index < source.length) {
    final ch = source[index];
    if (ch == '/' && index + 1 < source.length && source[index + 1] == '/') {
      flush();
      final end = source.indexOf('\n', index);
      final stop = end < 0 ? source.length : end;
      tokens.add(
        AssistantCodeToken(
          source.substring(index, stop),
          AssistantCodeTokenKind.comment,
        ),
      );
      index = stop;
      continue;
    }
    if (ch == '#') {
      flush();
      final end = source.indexOf('\n', index);
      final stop = end < 0 ? source.length : end;
      tokens.add(
        AssistantCodeToken(
          source.substring(index, stop),
          AssistantCodeTokenKind.comment,
        ),
      );
      index = stop;
      continue;
    }
    if (ch == '/' && index + 1 < source.length && source[index + 1] == '*') {
      flush();
      final end = source.indexOf('*/', index + 2);
      final stop = end < 0 ? source.length : end + 2;
      tokens.add(
        AssistantCodeToken(
          source.substring(index, stop),
          AssistantCodeTokenKind.comment,
        ),
      );
      index = stop;
      continue;
    }
    if (ch == '"' || ch == "'" || ch == '`') {
      flush();
      final buffer = StringBuffer(ch);
      index++;
      while (index < source.length) {
        final current = source[index];
        buffer.write(current);
        index++;
        if (current == r'\' && index < source.length) {
          buffer.write(source[index]);
          index++;
          continue;
        }
        if (current == ch || current == '\n') {
          break;
        }
      }
      tokens.add(
        AssistantCodeToken(buffer.toString(), AssistantCodeTokenKind.string),
      );
      continue;
    }
    if (_isDigit(ch) ||
        (ch == '.' &&
            index + 1 < source.length &&
            _isDigit(source[index + 1]))) {
      flush();
      final start = index;
      while (index < source.length &&
          (_isDigit(source[index]) ||
              source[index] == '.' ||
              source[index] == 'x' ||
              source[index] == 'X' ||
              _isHexLetter(source[index]))) {
        index++;
      }
      tokens.add(
        AssistantCodeToken(
          source.substring(start, index),
          AssistantCodeTokenKind.number,
        ),
      );
      continue;
    }
    if (_isWordStart(ch)) {
      final start = index;
      while (index < source.length && _isWordChar(source[index])) {
        index++;
      }
      final word = source.substring(start, index);
      if (_keywords.contains(word)) {
        flush();
        tokens.add(AssistantCodeToken(word, AssistantCodeTokenKind.keyword));
      } else {
        plain.write(word);
      }
      continue;
    }
    if (_punctuation.contains(ch)) {
      flush();
      tokens.add(AssistantCodeToken(ch, AssistantCodeTokenKind.punctuation));
      index++;
      continue;
    }
    plain.write(ch);
    index++;
  }
  flush();
  return tokens;
}

bool _isDigit(String ch) =>
    ch.codeUnitAt(0) >= 0x30 && ch.codeUnitAt(0) <= 0x39;

bool _isHexLetter(String ch) {
  final code = ch.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x46) || (code >= 0x61 && code <= 0x66);
}

bool _isWordStart(String ch) {
  final code = ch.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x5F ||
      code == 0x24;
}

bool _isWordChar(String ch) => _isWordStart(ch) || _isDigit(ch);

class AssistantCodeBlockElementBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final language = _languageOf(element);
    final source = element.textContent;
    if (source.trim().isEmpty) {
      return null;
    }
    return AssistantCodeBlock(source: source, language: language);
  }

  String? _languageOf(md.Element element) {
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is! md.Element) {
        continue;
      }
      final name = child.attributes['class'];
      if (name == null || !name.startsWith('language-')) {
        continue;
      }
      final language = name.substring('language-'.length).trim();
      if (language.isEmpty || language.length > 24) {
        return null;
      }
      return language;
    }
    return null;
  }
}

class AssistantCodeBlock extends StatelessWidget {
  const AssistantCodeBlock({super.key, required this.source, this.language});

  final String source;
  final String? language;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;
    final baseStyle =
        theme.textTheme.bodySmall?.copyWith(
          fontFamily: 'monospace',
          height: 1.45,
        ) ??
        AppTypography.metadata.copyWith(fontFamily: 'monospace', height: 1.45);
    final styleOf = <AssistantCodeTokenKind, TextStyle?>{
      AssistantCodeTokenKind.plain: baseStyle,
      AssistantCodeTokenKind.keyword: baseStyle.copyWith(
        color: appColors.primary,
      ),
      AssistantCodeTokenKind.string: baseStyle.copyWith(
        color: appColors.warning,
      ),
      AssistantCodeTokenKind.comment: baseStyle.copyWith(
        color: appColors.textSecondary,
        fontStyle: FontStyle.italic,
      ),
      AssistantCodeTokenKind.number: baseStyle.copyWith(color: colors.tertiary),
      AssistantCodeTokenKind.punctuation: baseStyle.copyWith(
        color: appColors.textSecondary,
      ),
    };
    final trimmed = source.endsWith('\n')
        ? source.substring(0, source.length - 1)
        : source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                language ?? '代码',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: appColors.textSecondary,
                ),
              ),
            ),
            IconButton(
              key: const Key('assistant-code-copy'),
              tooltip: '复制代码',
              constraints: const BoxConstraints.tightFor(
                width: AppMetrics.touchTargetMin,
                height: AppMetrics.touchTargetMin,
              ),
              iconSize: AppMetrics.iconSm,
              color: appColors.textSecondary,
              onPressed: () async {
                var feedback = '已复制代码';
                try {
                  await Clipboard.setData(ClipboardData(text: trimmed));
                } catch (_) {
                  feedback = '复制失败，请重试';
                }
                if (!context.mounted) {
                  return;
                }
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(feedback)));
              },
              icon: const Icon(Icons.copy_rounded),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceMd,
            0,
            AppMetrics.spaceMd,
            AppMetrics.spaceMd,
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text.rich(
              TextSpan(
                children: [
                  for (final token in tokenizeAssistantCode(trimmed))
                    TextSpan(text: token.text, style: styleOf[token.kind]),
                ],
              ),
              softWrap: false,
            ),
          ),
        ),
      ],
    );
  }
}
