import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Offset;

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

/// 桌面原生拖放与剪贴板读取端口；原生实现在 data 层按平台注入。
abstract interface class DesktopInputPort {
  bool get supported;
  Stream<DesktopDropEvent> get events;
  Future<DesktopClipboardResult?> readClipboard();
}
