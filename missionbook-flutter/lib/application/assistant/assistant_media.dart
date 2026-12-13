import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'assistant_settings.dart';

/// 用户主动选择的会话附件；内容随消息持久化，不依赖临时文件路径。
class AssistantAttachment {
  AssistantAttachment._(this.name, this.bytes, this.block);

  static const maxCount = 12;
  static const maxImageBytes = 4 * 1024 * 1024;
  static const maxTextBytes = 256 * 1024;
  static const maxTotalBytes = 24 * 1024 * 1024;
  static const maxTextCharacters = 32000;
  static const imageExtensions = ['png', 'jpg', 'jpeg', 'webp', 'gif'];
  static const textExtensions = [
    'txt',
    'md',
    'csv',
    'json',
    'log',
    'yaml',
    'yml',
    'xml',
    'html',
    'dart',
    'py',
    'js',
    'ts',
    'java',
    'kt',
  ];
  static const textPrefix = '[MissionBook 文本附件]\n';

  final String name;
  final Uint8List bytes;
  final ContentBlock block;
  bool get isImage => block is ImageBlock;

  factory AssistantAttachment.fromBytes(String name, Uint8List bytes) {
    final extension = name.split('.').last.toLowerCase();
    if (imageExtensions.contains(extension)) {
      if (bytes.length > maxImageBytes) {
        throw const FormatException('单张图片不能超过 4 MiB');
      }
      return AssistantAttachment._(
        name,
        bytes,
        ImageInput.fromBytes(bytes, name: name).inline(),
      );
    }
    if (!textExtensions.contains(extension)) {
      throw const FormatException(
        '请选择图片或 UTF-8 文本文件（TXT、Markdown、CSV、JSON 等）；PDF 和 Word 请先导出为图片或文本。',
      );
    }
    if (bytes.isEmpty || bytes.length > maxTextBytes) {
      throw const FormatException('文本文件需大于 0 且不超过 256 KiB');
    }
    final text = utf8.decode(bytes); // 严格校验编码，不能把二进制文件当文字发送。
    if (text.contains('\u0000') || text.length > maxTextCharacters) {
      throw const FormatException('文本文件应使用 UTF-8 编码，正文不超过 32000 字符');
    }
    return AssistantAttachment._(
      name,
      bytes,
      TextBlock(text: '$textPrefix${jsonEncode({'name': name, 'text': text})}'),
    );
  }

  static ({String name, String text})? textFile(ContentBlock block) {
    if (block is! TextBlock || !block.text.startsWith(textPrefix)) return null;
    try {
      final data = jsonDecode(block.text.substring(textPrefix.length)) as Map;
      if (data['name'] is String && data['text'] is String) {
        return (name: data['name'] as String, text: data['text'] as String);
      }
    } catch (_) {
      // 不是本应用生成的附件块时，按原始消息显示。
    }
    return null;
  }
}

/// 将所选图片居中裁成小尺寸 PNG，只把缩略图交给本机角色设置。
Future<String> prepareAssistantAvatar(Uint8List bytes) async =>
    base64Encode(await compute(_prepareAvatar, bytes));

Uint8List _prepareAvatar(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null) throw const FormatException('图片无法解码，请重新选择');
  if (info.width * info.height > 40000000) {
    throw const FormatException('图片像素过大，请先裁剪');
  }
  final decoded = decoder!.decodeFrame(0);
  if (decoded == null) throw const FormatException('图片无法解码，请重新选择');
  final thumbnail = img.copyResizeCropSquare(
    img.bakeOrientation(decoded),
    size: AssistantPersona.avatarEdge,
    interpolation: img.Interpolation.average,
  );
  final png = img.encodePng(thumbnail);
  if (png.length > AssistantPersona.maxAvatarBytes) {
    throw const FormatException('头像处理后过大，请更换图片');
  }
  return png;
}

/// 只压缩用户选择发送的副本；原文件和记录材料保持原样。
Future<AssistantAttachment> compressAssistantImage(
  String name,
  Uint8List bytes,
) async {
  final compressed = await compute(_compress, bytes);
  final base = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return AssistantAttachment.fromBytes('$base-compressed.jpg', compressed);
}

Uint8List _compress(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null) throw const FormatException('图片无法解码，请重新选择');
  if (info.width * info.height > 40000000) {
    throw const FormatException('图片像素过大，请先裁剪后再发送');
  }
  final decoded = decoder!.decodeFrame(0);
  if (decoded == null) throw const FormatException('图片无法解码，请重新选择');
  var image = img.bakeOrientation(decoded);
  for (final edge in [2400, 1800, 1280, 960]) {
    final longest = image.width > image.height ? image.width : image.height;
    final scaled = longest > edge
        ? img.copyResize(
            image,
            width: image.width >= image.height ? edge : null,
            height: image.height > image.width ? edge : null,
          )
        : image;
    final encoded = img.encodeJpg(scaled, quality: 85);
    if (encoded.length <= AssistantAttachment.maxImageBytes) return encoded;
    image = scaled;
  }
  throw const FormatException('压缩后仍超过 4 MiB，请裁剪图片后再发送');
}

/// 原生助手窗口把用户确认保存的截图交给前台记录编辑器。
abstract interface class AssistantRecordHandoff {
  /// 按原生票据取出截图；无效、过期或已消费的票据返回 `null`。
  AssistantRecordDraft? takeRecord(String id);
}

/// 已从原生窗口取出的图片草稿；创建记录前不写入业务数据。
class AssistantRecordDraft {
  const AssistantRecordDraft({required this.bytes, this.missionId});

  /// 截图字节，由记录编辑器作为初始图片使用。
  final Uint8List bytes;

  /// 截图关联的任务编号；未关联任务时为空。
  final String? missionId;
}
