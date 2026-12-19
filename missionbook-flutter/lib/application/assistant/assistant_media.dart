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
  static const _nonTextContainerExtensions = {
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'epub',
    'zip',
    'rar',
    '7z',
    'tar',
    'gz',
    'bz2',
    'xz',
    'exe',
    'dll',
    'so',
    'dylib',
    'bin',
    'mp3',
    'mp4',
    'mov',
    'avi',
    'mkv',
    'wav',
    'flac',
    'm4a',
    'ogg',
    'db',
    'sqlite',
    'sqlite3',
    'apk',
    'ipa',
    'iso',
    'dmg',
    'class',
    'jar',
    'wasm',
    'ttf',
    'otf',
    'woff',
    'woff2',
    'ico',
    'bmp',
    'psd',
    'obj',
    'lib',
    'a',
    'pdb',
  };
  static const textPrefix = '[MissionBook 文本附件]\n';

  final String name;
  final Uint8List bytes;
  final ContentBlock block;
  bool get isImage => block is ImageBlock;

  static String _extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static bool isImageName(String name) =>
      imageExtensions.contains(_extensionOf(name));

  static bool isKnownBinaryName(String name) =>
      _nonTextContainerExtensions.contains(_extensionOf(name));

  /// 基于字节内容嗅探是否为可内联的合法 UTF-8 纯文本，不限制扩展名。
  static String? tryDecodeUtf8Text(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxTextBytes) return null;
    var controlCount = 0;
    for (final byte in bytes) {
      if (byte == 0) return null;
      if (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D) {
        controlCount++;
      }
    }
    if (controlCount * 100 > bytes.length) return null;
    final String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return null;
    }
    if (text.length > maxTextCharacters) return null;
    return text;
  }

  factory AssistantAttachment.fromBytes(String name, Uint8List bytes) {
    if (isImageName(name)) {
      if (bytes.length > maxImageBytes) {
        throw const FormatException('单张图片不能超过 4 MiB');
      }
      return AssistantAttachment._(
        name,
        bytes,
        ImageInput.fromBytes(bytes, name: name).inline(),
      );
    }
    if (isKnownBinaryName(name)) {
      throw const FormatException('该文件需存入个人资料库引用');
    }
    final text = tryDecodeUtf8Text(bytes);
    if (text == null) {
      throw const FormatException(
        '该文件不是有效的 UTF-8 文本或超出大小限制（256 KiB / 32000 字符），请存入个人资料库引用。',
      );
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
