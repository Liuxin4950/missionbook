import 'dart:async';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';

import '../platform/file_source.dart';
import 'assistant_media.dart';
import 'planning_library.dart';

typedef PickedSourceReleaser = Future<void> Function(PickedFileSource source);
typedef FilePathOpener = Future<PickedFileSource?> Function(String path);
typedef OversizedImageCompressor =
    Future<AssistantAttachment?> Function(String name, Uint8List bytes);

final class PlanningFileIngestionResult {
  const PlanningFileIngestionResult({
    this.attachments = const [],
    this.storedLibraryNames = const [],
    this.extractedTexts = const [],
    this.skippedCount = 0,
    this.skippedNonFileCount = 0,
  });

  final List<AssistantAttachment> attachments;
  final List<String> storedLibraryNames;
  final List<String> extractedTexts;
  final int skippedCount;
  final int skippedNonFileCount;

  bool get isEmpty =>
      attachments.isEmpty &&
      extractedTexts.isEmpty &&
      skippedCount == 0 &&
      skippedNonFileCount == 0;
}

typedef IngestedDevelopmentFile = ({String name, Uint8List bytes, bool isImage});

final class DevelopmentFileIngestionResult {
  const DevelopmentFileIngestionResult({
    this.files = const [],
    this.extractedTexts = const [],
    this.skippedCount = 0,
    this.skippedNonFileCount = 0,
  });

  final List<IngestedDevelopmentFile> files;
  final List<String> extractedTexts;
  final int skippedCount;
  final int skippedNonFileCount;
}

/// 跨平台统一的文件摄取管道：
/// 拖拽、剪贴板粘贴、系统文件选择共用同一套内容嗅探与分流规则，
/// 避免按写死扩展名拒收文件或在多处维护重复分支。
class AssistantFileIngestion {
  const AssistantFileIngestion._();

  static const maxRawFileBytes = 20 * 1024 * 1024;

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash >= 0 ? normalized.substring(slash + 1) : normalized;
  }

  static Future<Uint8List> _readBytes(
    PickedFileSource source, {
    required int maxBytes,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in source.openRead()) {
      if (builder.length + chunk.length > maxBytes) {
        throw const FormatException('文件读取时超出大小限制');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static Future<PlanningFileIngestionResult> ingestSourcesForPlanning({
    required List<PickedFileSource> sources,
    required PlanningLibrary? library,
    required bool supportsImages,
    required int remainingSlots,
    int existingTotalBytes = 0,
    int existingTextCharacters = 0,
    OversizedImageCompressor? onOversizedImage,
    PickedSourceReleaser? releaseSource,
  }) async {
    final attachments = <AssistantAttachment>[];
    final storedLibraryNames = <String>[];
    final allowedCount = remainingSlots < 0 ? 0 : remainingSlots;
    final selected = sources.take(allowedCount).toList(growable: false);
    final skippedCount = sources.length - selected.length;
    var total = existingTotalBytes;

    try {
      for (final file in selected) {
        // 1. 支持图片模型时的常规图片：直接内联（超 4 MiB 走压缩回调）
        if (AssistantAttachment.isImageName(file.name) &&
            supportsImages &&
            file.length > 0 &&
            file.length <= maxRawFileBytes) {
          final bytes = await _readBytes(file, maxBytes: maxRawFileBytes);
          final attachment = bytes.length > AssistantAttachment.maxImageBytes
              ? (onOversizedImage != null
                    ? await onOversizedImage(file.name, bytes)
                    : null)
              : AssistantAttachment.fromBytes(file.name, bytes);
          if (attachment != null) {
            total += attachment.bytes.length;
            if (total > AssistantAttachment.maxTotalBytes) {
              throw const FormatException('本条消息附件合计不能超过 24 MiB');
            }
            attachments.add(attachment);
            continue;
          }
          if (bytes.length > AssistantAttachment.maxImageBytes &&
              onOversizedImage != null) {
            // 用户主动取消压缩提示时跳过该图片，不强行写入资料库。
            continue;
          }
        }

        // 2. 非已知二进制容器且不超过内联上限时，按内容嗅探任意扩展名 UTF-8 文本
        PickedFileSource sourceForLibrary = file;
        if (!AssistantAttachment.isKnownBinaryName(file.name) &&
            file.length > 0 &&
            file.length <= AssistantAttachment.maxTextBytes) {
          final bytes = await _readBytes(
            file,
            maxBytes: AssistantAttachment.maxTextBytes,
          );
          final decoded = AssistantAttachment.tryDecodeUtf8Text(bytes);
          if (decoded != null) {
            var currentChars = existingTextCharacters;
            for (final item in attachments) {
              final block = item.block;
              if (block is TextBlock) currentChars += block.text.length;
            }
            final attachment = AssistantAttachment.fromBytes(file.name, bytes);
            final addedBlock = attachment.block;
            final addedChars = addedBlock is TextBlock
                ? addedBlock.text.length
                : 0;
            // 超出单条消息累计文本字符上限时无缝溢入资料库，避免整批失败。
            if (currentChars + addedChars <=
                AssistantAttachment.maxTextCharacters) {
              total += attachment.bytes.length;
              if (total > AssistantAttachment.maxTotalBytes) {
                throw const FormatException('本条消息附件合计不能超过 24 MiB');
              }
              attachments.add(attachment);
              continue;
            }
          }
          // 内容为二进制或超出字符上限：复用已读字节无缝回退到资料库。
          sourceForLibrary = (
            name: file.name,
            length: bytes.length,
            openRead: () => Stream.value(bytes),
          );
        }

        // 3. 兜底：PDF / Office / 音视频 / 压缩包 / 大文本 / 任意未知二进制统一存入个人资料库
        if (library != null) {
          final info = await library.importSource(sourceForLibrary);
          final reference = libraryReference(info);
          total += reference.bytes.length;
          if (total > AssistantAttachment.maxTotalBytes) {
            throw const FormatException('本条消息附件合计不能超过 24 MiB');
          }
          attachments.add(reference);
          storedLibraryNames.add(info['name'] as String? ?? file.name);
        } else {
          throw const FormatException(
            '当前环境不支持本地个人资料库，请添加图片或不超过 256 KiB 的 UTF-8 文本文件。',
          );
        }
      }
    } finally {
      if (releaseSource != null) {
        for (final file in sources) {
          await releaseSource(file);
        }
      }
    }

    return PlanningFileIngestionResult(
      attachments: attachments,
      storedLibraryNames: storedLibraryNames,
      skippedCount: skippedCount,
    );
  }

  static Future<PlanningFileIngestionResult> ingestPathsForPlanning({
    required List<String> paths,
    required PlanningLibrary? library,
    required bool supportsImages,
    required int remainingSlots,
    required FilePathOpener openPath,
    int existingTotalBytes = 0,
    int existingTextCharacters = 0,
    bool extractTextOnly = false,
    OversizedImageCompressor? onOversizedImage,
    PickedSourceReleaser? releaseSource,
  }) async {
    if (paths.isEmpty) return const PlanningFileIngestionResult();
    final extractedTexts = <String>[];
    final attachmentPaths = <String>[];
    var skippedNonFileCount = 0;

    if (extractTextOnly && library != null) {
      for (final path in paths) {
        final text = await library.extractTextFromPath(path);
        if (text != null && text.trim().isNotEmpty) {
          final name = _baseName(path);
          extractedTexts.add(paths.length > 1 ? '【$name】\n$text' : text);
        } else {
          attachmentPaths.add(path);
        }
      }
    } else {
      attachmentPaths.addAll(paths);
    }

    final sources = <PickedFileSource>[];
    for (final path in attachmentPaths) {
      try {
        final source = await openPath(path);
        if (source != null) {
          sources.add(source);
        }
      } on FormatException {
        skippedNonFileCount++;
      }
    }

    if (sources.isEmpty) {
      return PlanningFileIngestionResult(
        extractedTexts: extractedTexts,
        skippedNonFileCount: skippedNonFileCount,
      );
    }

    final ingested = await ingestSourcesForPlanning(
      sources: sources,
      library: library,
      supportsImages: supportsImages,
      remainingSlots: remainingSlots,
      existingTotalBytes: existingTotalBytes,
      existingTextCharacters: existingTextCharacters,
      onOversizedImage: onOversizedImage,
      releaseSource: releaseSource,
    );
    return PlanningFileIngestionResult(
      attachments: ingested.attachments,
      storedLibraryNames: ingested.storedLibraryNames,
      extractedTexts: extractedTexts,
      skippedCount: ingested.skippedCount,
      skippedNonFileCount: skippedNonFileCount,
    );
  }

  static Future<DevelopmentFileIngestionResult> ingestPathsForDevelopment({
    required List<String> paths,
    required PlanningLibrary? library,
    required int remainingSlots,
    required FilePathOpener openPath,
    bool extractTextOnly = false,
    PickedSourceReleaser? releaseSource,
  }) async {
    if (paths.isEmpty) return const DevelopmentFileIngestionResult();
    final extractedTexts = <String>[];
    final attachmentPaths = <String>[];
    var skippedNonFileCount = 0;

    if (extractTextOnly && library != null) {
      for (final path in paths) {
        final text = await library.extractTextFromPath(path);
        if (text != null && text.trim().isNotEmpty) {
          final name = _baseName(path);
          extractedTexts.add(paths.length > 1 ? '【$name】\n$text' : text);
        } else {
          attachmentPaths.add(path);
        }
      }
    } else {
      attachmentPaths.addAll(paths);
    }

    final allowedCount = remainingSlots < 0 ? 0 : remainingSlots;
    final selectedPaths = attachmentPaths
        .take(allowedCount)
        .toList(growable: false);
    final skippedCount = attachmentPaths.length - selectedPaths.length;
    final files = <IngestedDevelopmentFile>[];

    for (final path in selectedPaths) {
      PickedFileSource? source;
      try {
        source = await openPath(path);
        if (source == null) continue;
        if (source.length > maxRawFileBytes) {
          throw FormatException(
            '原件超过 ${(maxRawFileBytes / (1024 * 1024)).round()} MiB，暂不支持直接上传到开发会话',
          );
        }
        final bytes = await _readBytes(source, maxBytes: maxRawFileBytes);
        files.add((
          name: source.name,
          bytes: bytes,
          isImage: AssistantAttachment.isImageName(source.name),
        ));
      } on FormatException catch (error) {
        if (error.message.contains('不支持文件夹')) {
          skippedNonFileCount++;
        } else {
          rethrow;
        }
      } finally {
        if (source != null && releaseSource != null) {
          await releaseSource(source);
        }
      }
    }

    return DevelopmentFileIngestionResult(
      files: files,
      extractedTexts: extractedTexts,
      skippedCount: skippedCount,
      skippedNonFileCount: skippedNonFileCount,
    );
  }
}
