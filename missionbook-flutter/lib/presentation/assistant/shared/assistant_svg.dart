import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:xml/xml.dart';

import '../../../application/assistant/planning_library.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import 'assistant_code_block.dart';

const assistantSvgPreviewMaxBytes = 1024 * 1024;

final _svgRoot = RegExp(
  r'^\s*(?:<\?xml[\s\S]*?\?>\s*)?(?:<!--[\s\S]*?-->\s*)*<svg(?:\s|/?>)',
  caseSensitive: false,
);

bool isAssistantSvgSource(String source) {
  if (source.length > assistantSvgPreviewMaxBytes ||
      !_svgRoot.hasMatch(source)) {
    return false;
  }
  try {
    return XmlDocument.parse(source).rootElement.name.local == 'svg';
  } catch (_) {
    return false;
  }
}

double _aspectRatio(String source) {
  try {
    final root = XmlDocument.parse(source).rootElement;
    final viewBox = root
        .getAttribute('viewBox')
        ?.trim()
        .split(RegExp(r'[\s,]+'));
    final width = double.tryParse(
      viewBox?.elementAtOrNull(2) ??
          root.getAttribute('width')?.replaceFirst(RegExp(r'px$'), '') ??
          '',
    );
    final height = double.tryParse(
      viewBox?.elementAtOrNull(3) ??
          root.getAttribute('height')?.replaceFirst(RegExp(r'px$'), '') ??
          '',
    );
    if (width != null &&
        height != null &&
        width.isFinite &&
        height.isFinite &&
        width > 0 &&
        height > 0) {
      return width / height;
    }
  } catch (_) {
    // 不完整或不支持的 SVG 仍保留源码入口，由渲染器显示失败状态。
  }
  return 4 / 3;
}

class AssistantSvgMarkdownElementBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => AssistantSvgPreview(source: element.textContent);
}

/// 消息、悬浮聊天及资料库交付件共用静态矢量渲染与源码切换。
class AssistantSvgPreview extends StatefulWidget {
  const AssistantSvgPreview({super.key, required this.source});

  final String source;

  @override
  State<AssistantSvgPreview> createState() => _AssistantSvgPreviewState();
}

class _AssistantSvgPreviewState extends State<AssistantSvgPreview> {
  bool _showSource = false;
  late double _ratio = _aspectRatio(widget.source);

  @override
  void didUpdateWidget(covariant AssistantSvgPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _ratio = _aspectRatio(widget.source);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        border: Border.all(color: colors.hairline),
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'SVG',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                TextButton.icon(
                  key: const Key('assistant-svg-toggle-source'),
                  onPressed: () => setState(() => _showSource = !_showSource),
                  icon: Icon(
                    _showSource ? Icons.image_outlined : Icons.code_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: Text(_showSource ? '预览' : '源码'),
                ),
                if (!_showSource)
                  IconButton(
                    tooltip: '复制 SVG',
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: widget.source),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.maybeOf(
                        context,
                      )?.showSnackBar(const SnackBar(content: Text('已复制 SVG')));
                    },
                    icon: const Icon(
                      Icons.copy_rounded,
                      size: AppMetrics.iconSm,
                    ),
                  ),
              ],
            ),
          ),
          if (_showSource)
            AssistantCodeBlock(source: widget.source, language: 'svg')
          else
            LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                height: math.min(
                  420,
                  math.max(96, constraints.maxWidth / _ratio),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  child: SvgPicture.string(
                    widget.source,
                    key: ValueKey(widget.source),
                    fit: BoxFit.contain,
                    semanticsLabel: 'SVG 图像预览',
                    errorBuilder: (context, error, stack) =>
                        const Center(child: Text('SVG 暂时无法预览，可切换源码查看')),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LibrarySvgInlinePreview extends StatefulWidget {
  const LibrarySvgInlinePreview({
    super.key,
    required this.library,
    required this.fileId,
    this.revision,
  });

  final PlanningLibrary library;
  final String fileId;
  final Object? revision;

  @override
  State<LibrarySvgInlinePreview> createState() =>
      _LibrarySvgInlinePreviewState();
}

class _LibrarySvgInlinePreviewState extends State<LibrarySvgInlinePreview> {
  late Future<String> _source = _read();

  Future<String> _read() async {
    final bytes = await widget.library.readOriginalBytes(
      widget.fileId,
      maxBytes: assistantSvgPreviewMaxBytes,
    );
    if (bytes == null) throw const FormatException('SVG 原件缺失');
    return utf8.decode(bytes);
  }

  @override
  void didUpdateWidget(covariant LibrarySvgInlinePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library ||
        oldWidget.fileId != widget.fileId ||
        oldWidget.revision != widget.revision) {
      _source = _read();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _source,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return const Text('SVG 读取失败或超过预览大小，可下载查看');
      }
      return AssistantSvgPreview(source: snapshot.requireData);
    },
  );
}
