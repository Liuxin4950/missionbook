import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../shared/assistant_markdown.dart';

typedef JsonFormatResult = ({
  String text,
  bool formatted,
  bool segmented,
  String? error,
});

String _resolveExtension(String? extension, String title) {
  final ext = (extension ?? '').trim().toLowerCase().replaceFirst('.', '');
  if (ext.isNotEmpty) return ext;
  final dot = title.lastIndexOf('.');
  if (dot <= 0 || dot == title.length - 1) return '';
  return title.substring(dot + 1).trim().toLowerCase();
}

bool isMarkdownLibraryFile(String? extension, String title) {
  final ext = _resolveExtension(extension, title);
  return ext == 'md' || ext == 'markdown' || ext == 'mdx';
}

bool isJsonLibraryFile(String? extension, String title) {
  final ext = _resolveExtension(extension, title);
  return ext == 'json' || ext == 'jsonl' || ext == 'ndjson' || ext == 'geojson';
}

/// 尝试将标准 JSON 或分段/JSONL 内容格式化为 2 空格缩进文本。
JsonFormatResult formatJsonPreview(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return (text: raw, formatted: false, segmented: false, error: null);
  }
  const encoder = JsonEncoder.withIndent('  ');
  try {
    final decoded = jsonDecode(trimmed);
    return (
      text: encoder.convert(decoded),
      formatted: true,
      segmented: false,
      error: null,
    );
  } catch (_) {
    // 回退：逐行/分段解析 JSONL 或带自定义分隔符的 JSON dump。
  }

  final lines = raw.split('\n');
  final output = <String>[];
  var formattedBlocks = 0;
  for (final rawLine in lines) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    final candidate = line.trim();
    if (candidate.startsWith('{') || candidate.startsWith('[')) {
      try {
        final decoded = jsonDecode(candidate);
        output.add(encoder.convert(decoded));
        formattedBlocks++;
        continue;
      } catch (_) {}
    }
    output.add(line);
  }
  if (formattedBlocks > 0) {
    return (
      text: output.join('\n'),
      formatted: true,
      segmented: true,
      error: null,
    );
  }
  return (
    text: raw,
    formatted: false,
    segmented: false,
    error: '当前内容不是有效 JSON，已保留原文显示',
  );
}

class LibraryTextPreviewCard extends StatefulWidget {
  const LibraryTextPreviewCard({
    super.key,
    required this.text,
    required this.title,
    required this.isCode,
    this.extension,
    this.startLine = 1,
    this.endLine,
    this.totalLines,
    this.onLinkTap,
  });

  final String text;
  final String title;
  final bool isCode;
  final String? extension;
  final int startLine;
  final int? endLine;
  final int? totalLines;
  final Future<bool> Function(String href)? onLinkTap;

  @override
  State<LibraryTextPreviewCard> createState() => _LibraryTextPreviewCardState();
}

class _LibraryTextPreviewCardState extends State<LibraryTextPreviewCard> {
  static const _autoFormatJsonMaxChars = 220000;

  late bool _markdownPreview;
  late bool _jsonFormatted;
  bool _showLineNumbers = true;
  bool _wordWrap = true;
  String? _cachedRawForJson;
  JsonFormatResult? _cachedJsonResult;

  bool get _isMarkdown => isMarkdownLibraryFile(widget.extension, widget.title);
  bool get _isJson => isJsonLibraryFile(widget.extension, widget.title);
  String get _ext => _resolveExtension(widget.extension, widget.title);

  @override
  void initState() {
    super.initState();
    _markdownPreview = _isMarkdown;
    _jsonFormatted = _isJson && widget.text.length <= _autoFormatJsonMaxChars;
  }

  @override
  void didUpdateWidget(covariant LibraryTextPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title ||
        oldWidget.extension != widget.extension) {
      _markdownPreview = _isMarkdown;
      _jsonFormatted = _isJson && widget.text.length <= _autoFormatJsonMaxChars;
      _cachedRawForJson = null;
      _cachedJsonResult = null;
    } else if (oldWidget.text != widget.text) {
      _cachedRawForJson = null;
      _cachedJsonResult = null;
    }
  }

  JsonFormatResult _getJsonResult() {
    if (_cachedRawForJson == widget.text && _cachedJsonResult != null) {
      return _cachedJsonResult!;
    }
    final result = formatJsonPreview(widget.text);
    _cachedRawForJson = widget.text;
    _cachedJsonResult = result;
    return result;
  }

  String _badgeLabel() {
    if (_isMarkdown) return 'MARKDOWN';
    if (_isJson) return _ext.toUpperCase();
    if (_ext.isNotEmpty) return _ext.toUpperCase();
    return widget.isCode ? '代码' : '文本';
  }

  Future<void> _copyText(String content) async {
    if (content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('已复制当前内容')));
  }

  Widget _buildModeSwitch({
    required Key firstKey,
    required Key secondKey,
    required String firstLabel,
    required String secondLabel,
    required bool firstSelected,
    required ValueChanged<bool> onChanged,
    required AppColors appColors,
  }) => DecoratedBox(
    decoration: BoxDecoration(
      color: appColors.surfaceMuted,
      borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      border: Border.all(color: appColors.hairline),
    ),
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SegmentPill(
            key: firstKey,
            label: firstLabel,
            selected: firstSelected,
            onTap: () => onChanged(true),
          ),
          _SegmentPill(
            key: secondKey,
            label: secondLabel,
            selected: !firstSelected,
            onTap: () => onChanged(false),
          ),
        ],
      ),
    ),
  );

  Widget _buildToggleChip({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onTap,
    required AppColors appColors,
  }) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
    onTap: onTap,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: active ? appColors.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        border: Border.all(
          color: active
              ? appColors.primary.withValues(alpha: 0.35)
              : appColors.hairline,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm + 2,
          vertical: AppMetrics.spaceXs,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: active ? appColors.primary : appColors.textSecondary,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );

  Widget _buildCodeBody(
    BuildContext context,
    String displayText,
    AppColors appColors, {
    required bool useOriginalLineNumbers,
  }) {
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      height: 1.55,
      color: appColors.textPrimary,
    );
    if (displayText.isEmpty) {
      return Text(
        '此处没有可读文字',
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: appColors.textSecondary),
      );
    }

    if (!_showLineNumbers) {
      final body = SelectableText(displayText, style: textStyle);
      if (_wordWrap) return body;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: body,
      );
    }

    final lines = displayText.split('\n');
    final startNum = useOriginalLineNumbers ? widget.startLine : 1;
    final maxDigits = (startNum + lines.length - 1).toString().length;
    final gutterStyle = textStyle?.copyWith(color: appColors.textSecondary);

    Widget buildRowContent() {
      if (_wordWrap && lines.length <= 400) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < lines.length; i++)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: (maxDigits * 8.5 + 16).clamp(32.0, 72.0),
                    child: Padding(
                      padding: const EdgeInsets.only(right: AppMetrics.spaceSm),
                      child: Text(
                        '${startNum + i}',
                        textAlign: TextAlign.right,
                        style: gutterStyle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      lines[i].isEmpty ? ' ' : lines[i],
                      style: textStyle,
                    ),
                  ),
                ],
              ),
          ],
        );
      }
      if (_wordWrap) {
        // 大文件（>400 行）合并为单个 SelectableText，避免构建过多行节点导致卡顿。
        final numbered = [
          for (var i = 0; i < lines.length; i++)
            '${'${startNum + i}'.padLeft(maxDigits)} │ ${lines[i]}',
        ].join('\n');
        return SelectableText(numbered, style: textStyle);
      }
      final lineNums = [
        for (var i = 0; i < lines.length; i++) '${startNum + i}',
      ].join('\n');
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppMetrics.spaceMd),
              child: Text(
                lineNums,
                textAlign: TextAlign.right,
                style: gutterStyle,
              ),
            ),
            SelectableText(displayText, style: textStyle),
          ],
        ),
      );
    }

    return buildRowContent();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    final jsonResult = _isJson && _jsonFormatted ? _getJsonResult() : null;
    final displayText = jsonResult != null ? jsonResult.text : widget.text;
    final showingSource =
        widget.isCode || _isJson || (_isMarkdown && !_markdownPreview);

    final statusParts = <String>[
      if (widget.endLine != null && widget.endLine! >= widget.startLine)
        '第 ${widget.startLine}–${widget.endLine} 行'
            '${widget.totalLines != null ? ' / 共 ${widget.totalLines} 行' : ''}',
      if (jsonResult != null && jsonResult.formatted)
        jsonResult.segmented ? '已分段格式化' : '已格式化',
      if (jsonResult?.error != null) jsonResult!.error!,
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: showingSource ? appColors.surfaceMuted : appColors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: appColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd,
              vertical: AppMetrics.spaceSm,
            ),
            decoration: BoxDecoration(
              color: appColors.card,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppMetrics.radiusMd),
              ),
              border: Border(bottom: BorderSide(color: appColors.hairline)),
            ),
            child: Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: appColors.primarySoft,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusPill,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppMetrics.spaceSm,
                          vertical: 2,
                        ),
                        child: Text(
                          _badgeLabel(),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: appColors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                    if (statusParts.isNotEmpty)
                      Text(
                        statusParts.join(' · '),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: jsonResult?.error != null
                              ? appColors.warning
                              : appColors.textSecondary,
                        ),
                      ),
                  ],
                ),
                Wrap(
                  spacing: AppMetrics.spaceXs,
                  runSpacing: AppMetrics.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_isMarkdown)
                      _buildModeSwitch(
                        firstKey: const Key('library-md-preview-tab'),
                        secondKey: const Key('library-md-source-tab'),
                        firstLabel: '预览',
                        secondLabel: '源码',
                        firstSelected: _markdownPreview,
                        onChanged: (v) => setState(() => _markdownPreview = v),
                        appColors: appColors,
                      ),
                    if (_isJson)
                      _buildModeSwitch(
                        firstKey: const Key('library-json-formatted-tab'),
                        secondKey: const Key('library-json-raw-tab'),
                        firstLabel: '格式化',
                        secondLabel: '原文',
                        firstSelected: _jsonFormatted,
                        onChanged: (v) => setState(() => _jsonFormatted = v),
                        appColors: appColors,
                      ),
                    if (showingSource) ...[
                      _buildToggleChip(
                        key: const Key('library-toggle-line-numbers'),
                        label: '行号',
                        active: _showLineNumbers,
                        onTap: () => setState(
                          () => _showLineNumbers = !_showLineNumbers,
                        ),
                        appColors: appColors,
                      ),
                      _buildToggleChip(
                        key: const Key('library-toggle-word-wrap'),
                        label: '换行',
                        active: _wordWrap,
                        onTap: () => setState(() => _wordWrap = !_wordWrap),
                        appColors: appColors,
                      ),
                    ],
                    _buildToggleChip(
                      key: const Key('library-copy-content'),
                      label: '复制',
                      active: false,
                      onTap: () => _copyText(displayText),
                      appColors: appColors,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: _isMarkdown && _markdownPreview
                ? (displayText.isEmpty
                      ? Text(
                          '此处没有可读文字',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: appColors.textSecondary),
                        )
                      : SelectionArea(
                          child: AssistantMarkdown(
                            text: displayText,
                            onLinkTap: widget.onLinkTap,
                          ),
                        ))
                : showingSource
                ? _buildCodeBody(
                    context,
                    displayText,
                    appColors,
                    useOriginalLineNumbers:
                        !(jsonResult != null && jsonResult.formatted),
                  )
                : SelectableText(
                    displayText.isEmpty ? '此处没有可读文字' : displayText,
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(height: 1.7),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    return InkWell(
      borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? appColors.card : Colors.transparent,
          borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceSm + 2,
            vertical: AppMetrics.spaceXs - 1,
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? appColors.primary : appColors.textSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
