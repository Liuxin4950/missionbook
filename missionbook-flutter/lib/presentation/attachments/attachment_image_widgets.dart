import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_sheets.dart';

/// 图片读取状态统一呈现；Future 由页面缓存，重试由页面重新读取同一张图片。
class AttachmentImageLoader extends StatelessWidget {
  const AttachmentImageLoader({
    super.key,
    required this.future,
    required this.name,
    this.height = 148,
    this.onRetry,
    this.previewKey,
    this.compact = false,
  });

  final Future<Uint8List>? future;
  final String name;
  final double height;
  final VoidCallback? onRetry;
  final Key? previewKey;
  final bool compact;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return AttachmentImageStatus(
          name: name,
          height: height,
          failed: true,
          onRetry: onRetry,
          compact: compact,
        );
      }
      if (!snapshot.hasData) {
        return AttachmentImageStatus(
          name: name,
          height: height,
          compact: compact,
        );
      }
      if (compact) {
        return Image.memory(
          snapshot.data!,
          fit: BoxFit.cover,
          semanticLabel: name,
          errorBuilder: (_, error, stack) => AttachmentImageStatus(
            name: name,
            height: height,
            failed: true,
            compact: true,
            onRetry: onRetry,
          ),
        );
      }
      return AttachmentImagePreview(
        key: previewKey,
        bytes: snapshot.data!,
        name: name,
        height: height,
        onRetry: onRetry,
      );
    },
  );
}

/// 读取或解码失败只影响图片展示，保留已有说明与独立的操作入口。
class AttachmentImageStatus extends StatelessWidget {
  const AttachmentImageStatus({
    super.key,
    required this.name,
    required this.height,
    this.failed = false,
    this.onRetry,
    this.compact = false,
  });

  final String name;
  final double height;
  final bool failed;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: height),
    child: Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? 0 : AppMetrics.spaceMd),
        child: compact && failed
            ? onRetry == null
                  ? Tooltip(
                      message: '图片无法显示：$name',
                      child: const Icon(Icons.broken_image_outlined),
                    )
                  : IconButton(
                      tooltip: '重新读取图片：$name',
                      onPressed: onRetry,
                      icon: const Icon(Icons.broken_image_outlined),
                    )
            : failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(
                    '图片无法显示：$name',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (onRetry != null)
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重新读取图片'),
                    ),
                ],
              )
            : CircularProgressIndicator(semanticsLabel: '正在读取图片：$name'),
      ),
    ),
  );
}

/// 列表只展示有界缩略图；原有字节供独立查看层使用，不另存缩略文件或修改原图。
class AttachmentImagePreview extends StatefulWidget {
  const AttachmentImagePreview({
    super.key,
    required this.bytes,
    required this.name,
    this.height = 148,
    this.onRetry,
  });

  final Uint8List bytes;
  final String name;
  final double height;
  final VoidCallback? onRetry;

  @override
  State<AttachmentImagePreview> createState() => _AttachmentImagePreviewState();
}

class _AttachmentImagePreviewState extends State<AttachmentImagePreview> {
  double? _aspect;
  bool _failed = false;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  ImageProvider get _thumbnail => ResizeImage(
    MemoryImage(widget.bytes),
    width: 480,
    height: 480,
    policy: ResizeImagePolicy.fit,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_aspect == null && !_failed) _resolveAspect();
  }

  @override
  void didUpdateWidget(AttachmentImagePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _detach();
      _aspect = null;
      _failed = false;
      _resolveAspect();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _listener = null;
    _stream = null;
  }

  /// 预览框按图片宽高比收紧：宽卡片里不再留出大片空白。
  void _resolveAspect() {
    final stream = _thumbnail.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted) return;
        final width = info.image.width;
        final height = info.image.height;
        if (width <= 0 || height <= 0) return;
        setState(() => _aspect = width / height);
      },
      onError: (error, stack) {
        if (!mounted) return;
        setState(() => _failed = true);
      },
    );
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  void _open(BuildContext context) {
    final name = widget.name;
    final bytes = widget.bytes;
    final height = widget.height;
    // 图片本身就是入口。查看层不依赖所在草稿区域的 PopScope，关闭不会丢弃草稿。
    showAppDialog<void>(
      context: context,
      // 背景铺满整屏，内容自己避让安全区；否则状态栏和底部会露出灰色遮罩。
      useSafeArea: false,
      builder: (context) {
        // 全屏查看使用页面底色，状态栏图标随当前明暗主题取反。
        final dark = Theme.of(context).brightness == Brightness.dark;
        final colors = context.appColors;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: colors.background,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: colors.background,
            systemNavigationBarDividerColor: colors.background,
            systemNavigationBarIconBrightness: dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: Dialog.fullscreen(
            key: const Key('evidence-image-viewer'),
            backgroundColor: colors.background,
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppMetrics.spaceXl,
                      AppMetrics.spaceSm,
                      AppMetrics.spaceSm,
                      AppMetrics.spaceSm,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(color: colors.textPrimary),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭图片',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close_rounded,
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 8,
                      child: Center(
                        child: Image(
                          image: MemoryImage(bytes),
                          fit: BoxFit.contain,
                          semanticLabel: name,
                          errorBuilder: (_, error, stack) =>
                              AttachmentImageStatus(
                                name: name,
                                height: height,
                                failed: true,
                              ),
                        ),
                      ),
                    ),
                  ),

                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _aspect;
    if (_failed) {
      return AttachmentImageStatus(
        name: widget.name,
        height: widget.height,
        failed: true,
        onRetry: widget.onRetry,
      );
    }
    // 宽高比解析前先占位，避免先画出一个整行空框再收紧。
    if (aspect == null) return SizedBox(height: widget.height);
    return LayoutBuilder(
      builder: (context, box) {
        final maxWidth = box.maxWidth.isFinite ? box.maxWidth : double.infinity;
        var width = widget.height * aspect;
        var height = widget.height;
        if (width > maxWidth) {
          width = maxWidth;
          height = maxWidth / aspect;
        }
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Semantics(
            button: true,
            label: '放大图片：${widget.name}',
            child: Material(
              color: context.appColors.primarySoft,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _open(context),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image(
                        image: _thumbnail,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                        errorBuilder: (_, error, stack) =>
                            AttachmentImageStatus(
                              name: widget.name,
                              height: height,
                              failed: true,
                              onRetry: widget.onRetry,
                            ),
                      ),
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: context.appColors.card,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.open_in_full_rounded,
                            size: AppMetrics.iconSm,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
