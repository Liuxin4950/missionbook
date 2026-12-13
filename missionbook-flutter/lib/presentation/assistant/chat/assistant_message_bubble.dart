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
  });
  final AgentMessage message;

  /// 所属助手页持有的图片缓存；同一页内多个气泡复用它。
  final AssistantImageCache imageCache;
  final bool isUser;
  final List<ContentBlock>? visibleContent;
  final bool streaming;
  final AssistantMarkdownSlice? markdownSlice;
  final bool firstSlice;
  final bool lastSlice;

  /// 尾部“更多”按钮打开消息动作；为空表示不提供。
  final VoidCallback? onShowActions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final factor = UiScaleScope.factorOf(context);
    final content = visibleContent ?? message.content;
    final text = content
        .whereType<TextBlock>()
        .where((block) => AssistantAttachment.textFile(block) == null)
        .map((block) => block.text)
        .join('\n');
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
                  // AI 回答按阅读区铺开；只设上限会让短段落把整块回复收窄。
                  minWidth: isUser ? 0 : constraints.maxWidth,
                  maxWidth: isUser
                      ? (constraints.maxWidth * .88).clamp(0, 620)
                      : constraints.maxWidth,
                ),
                child: CustomPaint(
                  // 切片回复只在整条首尾描边，中间接缝不画线。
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
                      // 气泡内边距随比例收紧或放宽；消息阅读宽度上限不缩放。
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
                              AppExpansionTile(
                                insetHeader: false,
                                headerPadding: const EdgeInsets.symmetric(
                                  vertical: AppMetrics.spaceXs,
                                ),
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
                                    style: Theme.of(context).textTheme.bodyLarge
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

/// 气泡描边：整条回复只在首片画上边、末片画下边，左右始终描边。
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
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(feedback)));
    },
  );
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

  /// 命中缓存直接装配；未命中先返回让首帧显示占位，后台解码完成后重建。
  void _load() {
    final url = widget.block.url;
    if (!url.startsWith('data:image')) return;
    final request = ++_request;
    final cached = widget.cache.lookup(url);
    if (cached != null) {
      _image = cached;
      return;
    }
    widget.cache.resolve(url).then((image) {
      if (!mounted || request != _request) return;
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
        if (_failed) return const Text('图片无法解码');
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
          // 显示宽度 240，按 2x 密度缓存解码，避免远端大图按原尺寸解码。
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

/// 会话列表的一项：内容在进入可视范围时才构建。
class _ConversationEntry {
  const _ConversationEntry({required this.builder, this.tightJoin = false});

  final WidgetBuilder builder;

  /// 与上一项之间不留间距，用于同一条回复的切片接缝。
  final bool tightJoin;
}

class _AssistantTurn extends StatelessWidget {
  const _AssistantTurn({
    super.key,
    required this.messages,
    required this.operations,
    required this.controller,
    required this.imageCache,
    required this.onOpenReference,
    required this.userMessageId,
    this.running = false,
    this.focusOperationCallId,
    this.replyBuilder,
  });
  final List<AssistantMessage> messages;
  final Map<String, AssistantOperation> operations;
  final AssistantController controller;
  final AssistantImageCache imageCache;
  final void Function(String, String) onOpenReference;
  final String userMessageId;
  final bool running;
  final String? focusOperationCallId;
  final AssistantReplyBuilder? replyBuilder;

  @override
  Widget build(BuildContext context) {
    // 始终保留同一层级；实时请求完成后不会卸载用户展开的过程子树。
    final attempts = controller.interruptedAttempts
        .where((attempt) => attempt.userMessageId == userMessageId)
        .toList();
    Widget content(SessionActivity? activity) => AssistantTurnContent(
      identity: userMessageId,
      messages: messages,
      attempts: attempts,
      operations: operations,
      controller: controller,
      activity: activity,
      running: running,
      focusOperationCallId: focusOperationCallId,
      onOpenReference: onOpenReference,
      replyBuilder:
          replyBuilder ??
          (message, block, key, streaming, slice, first, last) =>
              _MessageBubble(
                key: ValueKey(key),
                message: message,
                imageCache: imageCache,
                visibleContent: [block],
                isUser: false,
                streaming: streaming,
                markdownSlice: slice,
                firstSlice: first,
                lastSlice: last,
              ),
    );
    return ValueListenableBuilder<SessionActivity>(
      valueListenable: controller.liveActivity,
      child: running ? null : content(null),
      builder: (context, activity, child) =>
          running ? content(activity) : child!,
    );
  }
}
