import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/colors.dart';

const int _defaultMaxLines = 3000;

/// 等宽、可选择、可复制的文件内容预览：带行号与超长截断。
class DevelopmentFilePreview extends StatefulWidget {
  const DevelopmentFilePreview({
    super.key,
    required this.title,
    required this.content,
    this.maxLines,
  });

  final String title;
  final String content;

  /// 最多展示的行数；未指定时按 3000 行截断。
  final int? maxLines;

  @override
  State<DevelopmentFilePreview> createState() => _DevelopmentFilePreviewState();
}

class _DevelopmentFilePreviewState extends State<DevelopmentFilePreview> {
  late List<String> _visibleLines;
  late bool _truncated;
  late int _limit;
  bool _copied = false;
  Timer? _copiedReset;

  @override
  void initState() {
    super.initState();
    _rebuildLines();
  }

  @override
  void didUpdateWidget(covariant DevelopmentFilePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content ||
        oldWidget.maxLines != widget.maxLines) {
      _rebuildLines();
    }
  }

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  void _rebuildLines() {
    final requested = widget.maxLines;
    _limit = requested == null || requested > _defaultMaxLines
        ? _defaultMaxLines
        : math.max(0, requested);
    if (widget.content.isEmpty) {
      _visibleLines = const <String>[];
      _truncated = false;
      return;
    }
    final lines = widget.content.split('\n');
    _truncated = lines.length > _limit;
    _visibleLines = _truncated ? lines.sublist(0, _limit) : lines;
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.content));
      if (!mounted) return;
      _copiedReset?.cancel();
      setState(() => _copied = true);
      _copiedReset = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copied = false);
      });
    } catch (_) {
      // 纯展示组件，复制失败静默忽略。
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final codeStyle = textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      color: colors.textPrimary,
      height: 1.5,
    );
    final gutterStyle = textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      color: colors.textSecondary,
    );
    final digits = math.max(2, _visibleLines.length.toString().length);
    final gutterWidth = math.max(36.0, digits * 10.0 + 8.0);

    return Container(
      key: const Key('development-file-preview'),
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceSm,
              AppMetrics.spaceSm,
              AppMetrics.spaceSm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('development-file-preview-copy'),
                  tooltip: _copied ? '已复制' : '复制',
                  onPressed: _copy,
                  icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: AppMetrics.iconMd,
                    color: _copied ? colors.primary : null,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.hairline),
          Expanded(
            child: widget.content.isEmpty
                ? Center(
                    child: Text(
                      '文件为空',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppMetrics.spaceSm,
                      ),
                      itemCount: _visibleLines.length,
                      itemBuilder: (context, index) => _PreviewLine(
                        lineNumber: index + 1,
                        gutterWidth: gutterWidth,
                        text: _visibleLines[index],
                        codeStyle: codeStyle,
                        gutterStyle: gutterStyle,
                      ),
                    ),
                  ),
          ),
          if (_truncated)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceLg,
                vertical: AppMetrics.spaceSm,
              ),
              child: Text(
                '内容过长，仅显示前 $_limit 行',
                style: textTheme.bodySmall?.copyWith(color: colors.warning),
              ),
            ),
        ],
      ),
    );
  }
}

class _PreviewLine extends StatelessWidget {
  const _PreviewLine({
    required this.lineNumber,
    required this.gutterWidth,
    required this.text,
    required this.codeStyle,
    required this.gutterStyle,
  });

  final int lineNumber;
  final double gutterWidth;
  final String text;
  final TextStyle? codeStyle;
  final TextStyle? gutterStyle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: 1,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectionContainer.disabled(
            child: SizedBox(
              width: gutterWidth,
              child: Text(
                '$lineNumber',
                textAlign: TextAlign.right,
                softWrap: false,
                style: gutterStyle,
              ),
            ),
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(child: Text(text, style: codeStyle)),
        ],
      ),
    );
  }
}

/// 以底部弹层展示文件内容预览。
Future<void> showDevelopmentFilePreview(
  BuildContext context, {
  required String title,
  required String content,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    sheetAnimationStyle: AppMotion.overlayStyle(context),
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppMetrics.radiusXxl),
      ),
    ),
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * 0.85,
      child: DevelopmentFilePreview(title: title, content: content),
    ),
  );
}
