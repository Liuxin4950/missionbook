import 'dart:typed_data';

import '../../application/assistant/assistant_media.dart';
import '../platform/file_picker.dart';

Future<AssistantAttachment?> pickAssistantAttachment({
  required bool image,
  String confirmButtonText = '添加到对话',
  Future<AssistantAttachment?> Function(String name, Uint8List bytes)?
  onOversizedImage,
}) async {
  final files = await pickAssistantAttachments(
    image: image,
    maxCount: 1,
    confirmButtonText: confirmButtonText,
    onOversizedImage: onOversizedImage,
  );
  return files.firstOrNull;
}

Future<List<AssistantAttachment>> pickAssistantAttachments({
  required bool image,
  int maxCount = AssistantAttachment.maxCount,
  String confirmButtonText = '添加到对话',
  Future<AssistantAttachment?> Function(String name, Uint8List bytes)?
  onOversizedImage,
}) async {
  final files = await pickPlatformFiles(
    label: image ? '图片' : '文本文件',
    extensions: image
        ? AssistantAttachment.imageExtensions
        : AssistantAttachment.textExtensions,
    mimeTypes: image
        ? const ['image/*']
        : const [
            'text/*',
            'application/json',
            'application/xml',
            'application/x-yaml',
          ],
    confirmButtonText: confirmButtonText,
    allowMultiple: maxCount > 1,
  );
  if (files.length > maxCount) {
    throw FormatException('本次最多还能添加 $maxCount 个附件');
  }
  final limit = image ? 20 * 1024 * 1024 : AssistantAttachment.maxTextBytes;
  final result = <AssistantAttachment>[];
  var total = 0;
  for (final file in files) {
    if (file.length > limit) {
      throw FormatException(image ? '原图不能超过 20 MiB，请先裁剪' : '文本文件不能超过 256 KiB');
    }
    final bytes = await readPickedFileBytes(file, maxBytes: limit);
    final attachment =
        image &&
            bytes.length > AssistantAttachment.maxImageBytes &&
            onOversizedImage != null
        ? await onOversizedImage(file.name, bytes)
        : AssistantAttachment.fromBytes(file.name, bytes);
    if (attachment == null) return [];
    total += attachment.bytes.length;
    if (total > AssistantAttachment.maxTotalBytes) {
      throw const FormatException('本条消息附件合计不能超过 24 MiB');
    }
    result.add(attachment);
  }
  return result;
}

/// 开发模式选择任意文件（不限扩展名，单个上限 20 MiB，总上限 24 MiB）。
Future<List<({String name, Uint8List bytes})>> pickDevelopmentFiles({
  int maxCount = AssistantAttachment.maxCount,
  int maxFileBytes = 20 * 1024 * 1024,
  String confirmButtonText = '添加到对话',
}) async {
  final files = await pickPlatformFiles(
    label: '所有文件',
    extensions: const [],
    mimeTypes: const [],
    confirmButtonText: confirmButtonText,
    allowMultiple: maxCount > 1,
  );
  if (files.length > maxCount) {
    throw FormatException('本次最多还能添加 $maxCount 个文件');
  }
  final result = <({String name, Uint8List bytes})>[];
  var total = 0;
  for (final file in files) {
    if (file.length > maxFileBytes) {
      throw FormatException('单个文件不能超过 ${(maxFileBytes / (1024 * 1024)).round()} MiB');
    }
    final bytes = await readPickedFileBytes(
      file,
      maxBytes: maxFileBytes,
      overflowMessage: '文件超过 ${(maxFileBytes / (1024 * 1024)).round()} MiB 限制',
    );
    total += bytes.length;
    if (total > AssistantAttachment.maxTotalBytes) {
      throw const FormatException('本条消息附件合计不能超过 24 MiB');
    }
    result.add((name: file.name, bytes: bytes));
  }
  return result;
}
