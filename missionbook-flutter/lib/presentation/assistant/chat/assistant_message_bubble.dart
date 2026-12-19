part of 'assistant_page.dart';

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.imageCache,
    required this.isUser,
    this.visibleContent,
    this.streaming = false,
    this.markdownSlice,
    this.firstSlice = true,
    this.lastSlice = true,
    this.onShowActions,
    this.onDownloadText,
    this.onLinkTap,
    this.onOpenLibraryFile,
    this.onExportLibraryFile,
  });
  final AgentMessage message;

  final AssistantImageCache imageCache;
  final bool isUser;
  final List<ContentBlock>? visibleContent;
  final bool streaming;
  final AssistantMarkdownSlice? markdownSlice;
  final bool firstSlice;
  final bool lastSlice;

  final VoidCallback? onShowActions;
  final ValueChanged<String>? onDownloadText;
  final Future<bool> Function(String href)? onLinkTap;
  final void Function(String fileId, String name)? onOpenLibraryFile;
  final ValueChanged<String>? onExportLibraryFile;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final factor = UiScaleScope.factorOf(context);
    final content = visibleContent ?? message.content;
    final rawText = content
        .whereType<TextBlock>()
        .where((block) => AssistantAttachment.textFile(block) == null)
        .map((block) => block.text)
        .join('\n');
    final hostAuthored = switch (message) {
      AssistantMessage(provider: 'mission_book', model: 'proactive') => true,
      _ => false,
    };
    final text = isUser
        ? stripInteractionAnswerEnvelope(rawText)
        : stripInteractionBlocks(rawText, hostAuthored: hostAuthored);
    final showActions = onShowActions != null && lastSlice;
    return Padding(
      padding: EdgeInsets.only(top: isUser ? AppMetrics.spaceSm * factor : 0),
      child: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: isUser
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: isUser ? 0 : constraints.maxWidth,
                  maxWidth: isUser
                      ? (constraints.maxWidth * .88).clamp(0, 620)
                      : constraints.maxWidth,
                ),
                child: CustomPaint(
                  foregroundPainter: isUser
                      ? null
                      : _BubbleBorderPainter(
                          color: context.appColors.hairline,
                          first: firstSlice,
                          last: lastSlice,
                        ),
                  child: Material(
                    color: isUser
                        ? colors.primaryContainer
                        : colors.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(
                          firstSlice ? AppMetrics.radiusLg : 0,
                        ),
                        bottom: Radius.circular(
                          lastSlice ? AppMetrics.radiusLg : 0,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppMetrics.spaceLg * factor,
                        (firstSlice ? AppMetrics.spaceMd : AppMetrics.spaceSm) *
                            factor,
                        AppMetrics.spaceLg * factor,
                        (lastSlice ? AppMetrics.spaceMd : AppMetrics.spaceSm) *
                            factor,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (text.isNotEmpty)
                            if (!isUser)
                              AssistantMarkdown(
                                text: text,
                                streaming: streaming,
                                slice: markdownSlice,
                                onLinkTap: onLinkTap,
                              )
                            else
                              SelectableText(
                                text,
                                style: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(
                                      color: colors.onPrimaryContainer,
                                      height: 1.5,
                                    ),
                              ),
                          for (final block in content)
                            if (AssistantAttachment.textFile(block)
                                case final file?)
                              if (_parseLibraryRef(file.text) case final libRef?)
                                _LibraryReferenceBubbleCard(
                                  info: libRef,
                                  isUser: isUser,
                                  onOpen: onOpenLibraryFile,
                                  onExport: onExportLibraryFile,
                                )
                              else
                                AppExpansionTile(
                                  insetHeader: false,
                                  headerVerticalPadding: AppMetrics.spaceXs,
                                  childrenPadding: EdgeInsets.zero,
                                  iconColor: isUser
                                      ? colors.onPrimaryContainer
                                      : colors.onSurface,
                                  title: Text(
                                    file.name,
                                    style: Theme.of(context).textTheme.titleSmall
                                        ?.copyWith(
                                          color: isUser
                                              ? colors.onPrimaryContainer
                                              : colors.onSurface,
                                        ),
                                  ),
                                  leading: Icon(
                                    Icons.description_outlined,
                                    color: isUser
                                        ? colors.onPrimaryContainer
                                        : colors.primary,
                                  ),
                                  children: [
                                    SelectableText(
                                      file.text,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyLarge
                                          ?.copyWith(
                                            color: isUser
                                                ? colors.onPrimaryContainer
                                                : colors.onSurface,
                                          ),
                                    ),
                                  ],
                                ),
                          for (final block in content.whereType<ImageBlock>())
                            Padding(
                              padding: const EdgeInsets.only(
                                top: AppMetrics.spaceSm,
                              ),
                              child: _MessageImage(
                                block: block,
                                cache: imageCache,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (showActions)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                  child: Wrap(
                    spacing: AppMetrics.spaceXs,
                    children: [
                      IconButton(
                        key: isUser
                            ? const Key('assistant-user-message-actions')
                            : const Key('assistant-message-actions'),
                        tooltip: '消息操作',
                        constraints: const BoxConstraints.tightFor(
                          width: AppMetrics.touchTargetMin,
                          height: AppMetrics.touchTargetMin,
                        ),
                        onPressed: onShowActions,
                        icon: const Icon(
                          Icons.more_horiz,
                          size: AppMetrics.iconMd,
                        ),
                      ),
                      if (!isUser && text.isNotEmpty)
                        _CopyReplyButton(text: text),
                      if (!isUser && text.isNotEmpty && onDownloadText != null)
                        IconButton(
                          key: const Key('assistant-download-reply'),
                          tooltip: '下载回复',
                          constraints: const BoxConstraints.tightFor(
                            width: AppMetrics.touchTargetMin,
                            height: AppMetrics.touchTargetMin,
                          ),
                          icon: const Icon(
                            Icons.download_outlined,
                            size: AppMetrics.iconMd,
                          ),
                          onPressed: () => onDownloadText!(text),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleBorderPainter extends CustomPainter {
  const _BubbleBorderPainter({
    required this.color,
    required this.first,
    required this.last,
  });

  final Color color;
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = (Offset.zero & size).deflate(0.5);
    final topRadius = first ? AppMetrics.radiusLg : 0.0;
    final bottomRadius = last ? AppMetrics.radiusLg : 0.0;
    final path = Path()
      ..moveTo(rect.left, rect.top + topRadius)
      ..lineTo(rect.left, rect.bottom - bottomRadius)
      ..moveTo(rect.right, rect.top + topRadius)
      ..lineTo(rect.right, rect.bottom - bottomRadius);
    if (first) {
      path
        ..moveTo(rect.left, rect.top + topRadius)
        ..arcToPoint(
          Offset(rect.left + topRadius, rect.top),
          radius: Radius.circular(topRadius),
        )
        ..lineTo(rect.right - topRadius, rect.top)
        ..arcToPoint(
          Offset(rect.right, rect.top + topRadius),
          radius: Radius.circular(topRadius),
        );
    }
    if (last) {
      path
        ..moveTo(rect.right, rect.bottom - bottomRadius)
        ..arcToPoint(
          Offset(rect.right - bottomRadius, rect.bottom),
          radius: Radius.circular(bottomRadius),
        )
        ..lineTo(rect.left + bottomRadius, rect.bottom)
        ..arcToPoint(
          Offset(rect.left, rect.bottom - bottomRadius),
          radius: Radius.circular(bottomRadius),
        );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BubbleBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.first != first ||
      oldDelegate.last != last;
}

class _CopyReplyButton extends StatelessWidget {
  const _CopyReplyButton({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '复制回复',
    constraints: const BoxConstraints.tightFor(
      width: AppMetrics.touchTargetMin,
      height: AppMetrics.touchTargetMin,
    ),
    icon: const Icon(Icons.copy_rounded, size: AppMetrics.iconMd),
    onPressed: () async {
      var feedback = '已复制回复';
      try {
        await Clipboard.setData(ClipboardData(text: text));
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
  );
}

Map<String, Object?>? _parseLibraryRef(String text) {
  if (!text.startsWith(libraryReferencePrefix)) return null;
  final marker = text.indexOf('）：');
  if (marker < 0) return null;
  try {
    final decoded = jsonDecode(text.substring(marker + 2).trim());
    if (decoded is Map && decoded['fileId'] is String) {
      return decoded.cast<String, Object?>();
    }
  } catch (_) {}
  return null;
}

class _LibraryReferenceBubbleCard extends StatelessWidget {
  const _LibraryReferenceBubbleCard({
    required this.info,
    required this.isUser,
    this.onOpen,
    this.onExport,
  });

  final Map<String, Object?> info;
  final bool isUser;
  final void Function(String fileId, String name)? onOpen;
  final ValueChanged<String>? onExport;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = isUser ? colors.onPrimaryContainer : colors.onSurface;
    final fileId = info['fileId'] as String;
    final name = info['name'] as String? ?? '资料文件';
    final kind = info['kind'] as String?;
    final bytes = info['bytes'] as int?;
    final subtitle = [
      planningFileKindLabel(kind, extension: _extOf(name)),
      if (bytes != null) formatPlanningBytes(bytes),
      if (info['lines'] is int) '${info['lines']} 行',
      if (info['pages'] is int) '${info['pages']} 页',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
        onTap: onOpen != null ? () => onOpen!(fileId, name) : null,
        onLongPress: onExport != null ? () => onExport!(fileId) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, color: fg, size: AppMetrics.iconMd),
            const SizedBox(width: AppMetrics.spaceSm),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: fg,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: fg.withValues(alpha: 0.78),
                      ),
                    ),
                ],
              ),
            ),
            if (onExport != null)
              IconButton(
                tooltip: '下载 / 另存为',
                icon: Icon(
                  Icons.download_outlined,
                  color: fg,
                  size: AppMetrics.iconSm,
                ),
                onPressed: () => onExport!(fileId),
              ),
          ],
        ),
      ),
    );
  }

  static String? _extOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return null;
    return name.substring(dot + 1).toLowerCase();
  }
}

class _MessageImage extends StatefulWidget {
  const _MessageImage({required this.block, required this.cache});
  final ImageBlock block;
  final AssistantImageCache cache;
  @override
  State<_MessageImage> createState() => _MessageImageState();
}

class _MessageImageState extends State<_MessageImage> {
  MemoryImage? _image;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_MessageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.url != widget.block.url ||
        oldWidget.cache != widget.cache) {
      _image = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final url = widget.block.url;
    if (!url.startsWith('data:image')) {
      return;
    }
    final request = ++_request;
    final cached = widget.cache.lookup(url);
    if (cached != null) {
      _image = cached;
      return;
    }
    widget.cache.resolve(url).then((image) {
      if (!mounted || request != _request) {
        return;
      }
      setState(() {
        _image = image;
        _failed = image == null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    if (block.url.startsWith('data:image')) {
      final image = _image;
      if (image == null) {
        if (_failed) {
          return const Text('图片无法解码');
        }
        return const SizedBox(
          width: 240,
          height: 120,
          child: Center(
            child: SizedBox.square(
              dimension: AppMetrics.iconMd,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: InkWell(
          onTap: () => showDialog<void>(
            context: context,
            animationStyle: AppMotion.overlayStyle(context),
            builder: (context) => Dialog(
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceLg),
                    child: InteractiveViewer(
                      child: Image(image: image, fit: BoxFit.contain),
                    ),
                  ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: IconButton(
                      tooltip: '关闭图片',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
          child: Image(
            image: ResizeImage(image, width: 480),
            width: 240,
            fit: BoxFit.contain,
            errorBuilder: (_, error, stack) => const Text('图片无法解码'),
          ),
        ),
      );
    }
    if (block.url.startsWith('http')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: Image.network(
          block.url,
          width: 240,
          cacheWidth: 480,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : const SizedBox(
                  width: 240,
                  height: 120,
                  child: Center(
                    child: SizedBox.square(
                      dimension: AppMetrics.iconMd,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
          errorBuilder: (_, error, stack) => const SizedBox(
            width: 240,
            height: 72,
            child: Center(child: Text('图片加载失败')),
          ),
        ),
      );
    }
    return Text(
      block.label ?? '云端图片引用',
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

class _ConversationEntry {
  const _ConversationEntry({required this.builder, this.tightJoin = false});

  final WidgetBuilder builder;

  final bool tightJoin;
}
