import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

enum DesktopDropEventKind { enter, over, leave, drop }

final class DesktopDropEvent {
  const DesktopDropEvent({
    required this.kind,
    this.position = Offset.zero,
    this.shiftPressed = false,
    this.hasFiles = false,
    this.hasText = false,
    this.paths = const [],
    this.text,
  });

  final DesktopDropEventKind kind;
  final Offset position;
  final bool shiftPressed;
  final bool hasFiles;
  final bool hasText;
  final List<String> paths;
  final String? text;
}

sealed class DesktopClipboardResult {
  const DesktopClipboardResult();
}

final class DesktopClipboardFiles extends DesktopClipboardResult {
  const DesktopClipboardFiles(this.paths);
  final List<String> paths;
}

final class DesktopClipboardImage extends DesktopClipboardResult {
  const DesktopClipboardImage({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;
}

Uint8List _convertBmpToPng(Uint8List bmpBytes) {
  final decoded = img.decodeBmp(bmpBytes);
  if (decoded == null) {
    throw const FormatException('剪贴板图片无法解码');
  }
  return img.encodePng(decoded);
}

/// Windows 原生 OLE 拖放与剪贴板图片/文件读取通道。
class DesktopInputChannel {
  DesktopInputChannel._();

  static final DesktopInputChannel instance = DesktopInputChannel._();

  static const _channel = MethodChannel('mission_book/desktop_input');
  final _events = StreamController<DesktopDropEvent>.broadcast();
  bool _initialized = false;

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  Stream<DesktopDropEvent> get events {
    _ensureInitialized();
    return _events.stream;
  }

  void _ensureInitialized() {
    if (_initialized || !supported) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  Future<void> _handleCall(MethodCall call) async {
    if (call.method == 'dragLeave') {
      _events.add(const DesktopDropEvent(kind: DesktopDropEventKind.leave));
      return;
    }
    final raw = call.arguments;
    if (raw is! Map) return;
    final x = (raw['x'] as num?)?.toDouble() ?? 0;
    final y = (raw['y'] as num?)?.toDouble() ?? 0;
    final shiftPressed = raw['shiftPressed'] == true;
    final hasFiles = raw['hasFiles'] == true;
    final hasText = raw['hasText'] == true;
    final paths = [
      for (final item in (raw['paths'] as List? ?? const []))
        if (item is String && item.isNotEmpty) item,
    ];
    final text = raw['text'] as String?;
    final kind = switch (call.method) {
      'dragEnter' => DesktopDropEventKind.enter,
      'dragOver' => DesktopDropEventKind.over,
      'drop' => DesktopDropEventKind.drop,
      _ => null,
    };
    if (kind == null) return;
    _events.add(
      DesktopDropEvent(
        kind: kind,
        position: Offset(x, y),
        shiftPressed: shiftPressed,
        hasFiles: hasFiles,
        hasText: hasText,
        paths: paths,
        text: text,
      ),
    );
  }

  /// 读取 Windows 剪贴板中的文件列表或截图（自动将 CF_DIB BMP 转为 PNG）。
  /// 仅含纯文本或空剪贴板时返回 `null`。
  Future<DesktopClipboardResult?> readClipboard() async {
    if (!supported) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'readClipboard',
      );
      if (raw == null) return null;
      switch (raw['type']) {
        case 'files':
          final paths = [
            for (final item in (raw['paths'] as List? ?? const []))
              if (item is String && item.isNotEmpty) item,
          ];
          return paths.isEmpty ? null : DesktopClipboardFiles(paths);
        case 'image':
          final bytes = raw['bytes'];
          if (bytes is! Uint8List || bytes.isEmpty) return null;
          final ext = (raw['extension'] as String? ?? 'png').toLowerCase();
          final stamp = DateTime.now().millisecondsSinceEpoch;
          if (ext == 'bmp') {
            final png = await compute(_convertBmpToPng, bytes);
            return DesktopClipboardImage(name: 'clipboard-$stamp.png', bytes: png);
          }
          return DesktopClipboardImage(
            name: 'clipboard-$stamp.$ext',
            bytes: bytes,
          );
        default:
          return null;
      }
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// 桌面拖放覆盖层：默认将任意位置拖入的文件统一作为附件添加，
/// 仅在按住 Shift 时切换为「提取文字粘贴到输入框」。
class DesktopDropOverlay extends StatefulWidget {
  const DesktopDropOverlay({
    super.key,
    required this.child,
    this.onDropFiles,
    this.onDropText,
    this.allowShiftPasteAsText = true,
    this.attachLabel = '松手添加文件到对话',
    this.pasteLabel = '松手提取文字粘贴到输入框',
    this.enabled = true,
  });

  final Widget child;
  final void Function(List<String> paths, {required bool pasteAsText})?
  onDropFiles;
  final ValueChanged<String>? onDropText;

  /// 为 true 时，按住 Shift 拖放文件会切换到「提取文字粘贴到输入框」。
  final bool allowShiftPasteAsText;
  final String attachLabel;
  final String pasteLabel;
  final bool enabled;

  @override
  State<DesktopDropOverlay> createState() => _DesktopDropOverlayState();
}

class _DesktopDropOverlayState extends State<DesktopDropOverlay> {
  StreamSubscription<DesktopDropEvent>? _subscription;
  bool _hovering = false;
  bool _hasFiles = false;
  bool _hasText = false;
  bool _pasteTargetActive = false;

  bool get _isActiveRoute =>
      widget.enabled &&
      mounted &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    if (DesktopInputChannel.instance.supported) {
      _subscription = DesktopInputChannel.instance.events.listen(_onEvent);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  bool _isInLocalBounds(Offset globalPosition) {
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return false;
    final topLeft = render.localToGlobal(Offset.zero);
    return (topLeft & render.size).contains(globalPosition);
  }

  bool _shouldPasteAsText(DesktopDropEvent event) =>
      event.hasFiles && widget.allowShiftPasteAsText && event.shiftPressed;

  void _clear() {
    if (!_hovering && !_pasteTargetActive) return;
    setState(() {
      _hovering = false;
      _hasFiles = false;
      _hasText = false;
      _pasteTargetActive = false;
    });
  }

  void _onEvent(DesktopDropEvent event) {
    if (!_isActiveRoute) {
      _clear();
      return;
    }
    switch (event.kind) {
      case DesktopDropEventKind.leave:
        _clear();
      case DesktopDropEventKind.enter:
      case DesktopDropEventKind.over:
        if (!_isInLocalBounds(event.position)) {
          _clear();
          return;
        }
        final pasteActive = _shouldPasteAsText(event);
        if (!_hovering ||
            _hasFiles != event.hasFiles ||
            _hasText != event.hasText ||
            _pasteTargetActive != pasteActive) {
          setState(() {
            _hovering = true;
            _hasFiles = event.hasFiles;
            _hasText = event.hasText;
            _pasteTargetActive = pasteActive;
          });
        }
      case DesktopDropEventKind.drop:
        final inside = _isInLocalBounds(event.position);
        final pasteAsText = _shouldPasteAsText(event);
        _clear();
        if (!inside) return;
        if (event.paths.isNotEmpty) {
          widget.onDropFiles?.call(event.paths, pasteAsText: pasteAsText);
        } else if (event.text != null && event.text!.isNotEmpty) {
          widget.onDropText?.call(event.text!);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!DesktopInputChannel.instance.supported || !_hovering) {
      return widget.child;
    }
    final colors = context.appColors;
    final subtitle = _hasFiles
        ? (_pasteTargetActive
              ? '无法提取文字的文件将自动作为附件添加'
              : widget.allowShiftPasteAsText
              ? '任意格式自动适配；按住 Shift 松手可提取文字粘贴到输入框'
              : '任意格式自动适配')
        : (_hasText ? '直接粘贴到当前光标位置' : null);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              color: colors.primary.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceLg),
                child: _DropZoneCard(
                  active: true,
                  icon: !_hasFiles
                      ? Icons.text_snippet_outlined
                      : _pasteTargetActive
                      ? Icons.paste_rounded
                      : Icons.upload_file_rounded,
                  title: !_hasFiles
                      ? '松手将文字插入输入框'
                      : _pasteTargetActive
                      ? widget.pasteLabel
                      : widget.attachLabel,
                  subtitle: subtitle,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DropZoneCard extends StatelessWidget {
  const _DropZoneCard({
    required this.active,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final bool active;
  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.quick),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceXl,
        vertical: AppMetrics.spaceXxl,
      ),
      decoration: BoxDecoration(
        color: active
            ? colors.primarySoft.withValues(alpha: 0.94)
            : colors.card.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
        border: Border.all(
          color: active ? colors.primary : colors.hairline,
          width: active ? 2 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 38,
            color: active ? colors.primary : colors.textSecondary,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            title,
            textAlign: TextAlign.center,
            style: text.titleSmall?.copyWith(
              color: active ? colors.primary : colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(color: colors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
