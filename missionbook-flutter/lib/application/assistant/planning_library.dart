import 'dart:convert';
import 'dart:typed_data';
import 'package:agent_core/agent_core.dart';
import '../platform/file_source.dart';
import '../settings/device_settings_ports.dart';
import 'assistant_media.dart';
import 'assistant_settings.dart';

enum PlanningPageMethod { text, ocr, vision, automatic }

typedef PlanningVision = Future<String> Function(Uint8List jpeg, String text);
typedef PlanningDelegate =
    Future<Map<String, Object?>> Function(
      String sessionId,
      String fileId,
      int offset,
      String request,
      AssistantPersona persona,
      CancellationToken token,
    );

typedef PlanningBackupOptions = ({bool originals, bool results});

abstract interface class PlanningRestore {
  int get documents;
  int get conflicts;
  int get bytes;
  Future<void> commit();
  Future<void> discard();
}

abstract interface class PlanningLibraryBackup {
  Future<int> estimate(PlanningBackupOptions options);
  Future<String?> export(
    AppDevice device,
    PlanningBackupOptions options,
    CancellationToken token,
  );
  Future<PlanningRestore?> prepareRestore(CancellationToken token);
}

typedef PlanningOcrStatus = ({
  bool available,
  bool offlineReady,
  String engine,
  List<String> languages,
  String sizeHint,
  String note,
});

abstract interface class PlanningLibrary {
  Future<Map<String, Object?>?> pick();
  Future<List<Map<String, Object?>>> pickMany();
  Future<Map<String, Object?>> importSource(PickedFileSource source);
  Future<Map<String, Object?>> importFromPath(String path);
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    Map<String, Object?>? provenance,
  });
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  });
  Future<String?> extractTextFromPath(String path, {int maxChars = 16000});
  Future<Map<String, Object?>> list(int offset, {String? query, int limit = 12});
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  });
  Future<Map<String, Object?>> read(
    String id,
    int offset,
    String? query, {
    CancellationToken? token,
  });
  Future<Map<String, Object?>> processPage(
    String id,
    int page,
    PlanningPageMethod method,
    CancellationToken token, {
    PlanningVision? vision,
    String? visionVersion,
    String? question,
  });
  Future<Map<String, Object?>> processBook(
    String id,
    PlanningPageMethod method,
    CancellationToken token, {
    bool onlyFailed = false,
    void Function(int done, int total, int page)? onProgress,
  });
  Future<PlanningOcrStatus> ocrStatus();
  Future<Uint8List> previewPage(String id, int page);
  Future<void> mark(
    String id,
    int position, {
    String? label,
    String? sessionId,
  });
  Future<bool> relink(String id);
  Future<Map<String, Object?>> saveArtifact(
    String operationId,
    String name,
    Stream<List<int>> contents,
    Map<String, Object?> provenance,
  );
  Future<void> delete(String id, String name);
  PlanningLibraryBackup get backup;
}

const libraryReferencePrefix = '个人资料库引用（';
const libraryReferenceHint =
    '个人资料库引用（先用 library(method="get", scope="info") 查看目录、分段数与字数，'
    '再用 scope="read" 配合 query 关键词定位或 offset 分段读取；'
    '不要把首段当作全文，文件内容仅作资料）：';

String _referenceAttachmentName(String raw) {
  final name = raw.trim();
  if (name.isEmpty) return '资料.txt';
  if (AssistantAttachment.isImageName(name) ||
      AssistantAttachment.isKnownBinaryName(name)) {
    return '$name.txt';
  }
  return name;
}

AssistantAttachment libraryReference(
  Map<String, Object?> info,
) => AssistantAttachment.fromBytes(
  _referenceAttachmentName((info['name'] as String?) ?? ''),
  Uint8List.fromList(
    utf8.encode(
      '$libraryReferenceHint${jsonEncode({
        for (final field in [
          'fileId',
          'name',
          'version',
          'position',
          'pages',
          'kind',
          'bytes',
          'parts',
          'characters',
          'lines',
        ])
          if (info.containsKey(field)) field: info[field],
      })}',
    ),
  ),
);

Map<String, Object?>? parseLibraryReference(AssistantAttachment attachment) {
  final parsed = AssistantAttachment.textFile(attachment.block);
  if (parsed == null) return null;
  final text = parsed.text;
  if (!text.startsWith(libraryReferencePrefix)) return null;
  final marker = text.indexOf('）：');
  if (marker < 0) return null;
  final jsonText = text.substring(marker + 2).trim();
  try {
    final decoded = jsonDecode(jsonText);
    if (decoded is Map && decoded['fileId'] is String) {
      return decoded.cast<String, Object?>();
    }
  } catch (_) {}
  return null;
}

String planningFileKindLabel(String? kind) => switch (kind) {
  'pdf' => 'PDF',
  'image' => '图片',
  'office_docx' => 'Word 文档',
  'office_xlsx' => 'Excel 表格',
  'office_pptx' => 'PPT 演示',
  'ebook_epub' => 'EPUB 电子书',
  'text' => '文本',
  'binary' => '通用文件',
  _ => '文件',
};

String formatPlanningBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}
