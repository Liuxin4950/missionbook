import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../application/platform/desktop_input.dart';

Uint8List _convertBmpToPng(Uint8List bmpBytes) {
  final decoded = img.decodeBmp(bmpBytes);
  if (decoded == null) {
    throw const FormatException('剪贴板图片无法解码');
  }
  return img.encodePng(decoded);
}

/// Windows 原生 OLE 拖放与剪贴板图片/文件读取通道。
class DesktopInputChannel implements DesktopInputPort {
  DesktopInputChannel();

  static const _channel = MethodChannel('mission_book/desktop_input');
  final _events = StreamController<DesktopDropEvent>.broadcast();
  bool _initialized = false;

  @override
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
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
  @override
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
