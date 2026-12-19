import 'dart:typed_data';

import '../assistant/assistant_media.dart';
import 'file_source.dart';

/// 助手附件选择的抽象端口；原生、Web 的具体实现在 data 层按条件导入。
///
/// presentation 只通过 [PlatformPortsScope] 或构造参数拿到实现，不直接依赖 data。
abstract interface class AssistantAttachmentPicker {
  Future<AssistantAttachment?> pickImage({
    String confirmButtonText = '添加到对话',
    Future<AssistantAttachment?> Function(String name, Uint8List bytes)?
    onOversizedImage,
  });

  Future<List<AssistantAttachment>> pickAttachments({
    required bool image,
    int maxCount = AssistantAttachment.maxCount,
    String confirmButtonText = '添加到对话',
    Future<AssistantAttachment?> Function(String name, Uint8List bytes)?
    onOversizedImage,
  });

  Future<List<PickedFileSource>> pickAnyFiles({
    int maxCount = AssistantAttachment.maxCount,
    String confirmButtonText = '添加到对话',
  });

  Future<List<({String name, Uint8List bytes})>> pickDevelopmentFiles({
    int maxCount = AssistantAttachment.maxCount,
    int maxFileBytes = 20 * 1024 * 1024,
    String confirmButtonText = '添加到对话',
  });
}
