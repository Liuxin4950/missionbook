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
    bool overwrite = false,
    Map<String, Object?>? provenance,
  });
  Future<Map<String, Object?>> appendTextFile(
    String id,
    String content, {
    bool ensureNewline = true,
  });
  Future<Map<String, Object?>> replaceTextFile(
    String id, {
    String? content,
    String? oldText,
    String? newText,
    int? startLine,
    int? endLine,
  });
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  });
  Future<String?> extractTextFromPath(String path, {int maxChars = 16000});
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
    String? category,
    String? sort,
  });
  Future<Map<String, Object?>> renameFile(String id, String name);
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  });

  /// 返回完整目录中的一页，offset 为目录条目偏移，不是正文行号。
  Future<Map<String, Object?>> outline(
    String id, {
    int offset = 0,
    int limit = 30,
    int? maxResultBytes,
    CancellationToken? token,
  });
  Future<Map<String, Object?>> read(
    String id,
    int offset,
    String? query, {
    int? page,
    int? startLine,
    int? endLine,
    int? startChar,
    int? maxChars,
    int? maxResultBytes,
    int? limit,
    CancellationToken? token,
  });
  Future<String?> exportFile(String id);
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
    '个人资料库引用（先用 library(method="get", scope="info") 查看行数、字数与大纲；'
    '再用 scope="read" 按 startLine/endLine、startChar/maxChars（可自主调大 maxChars 一次读大段，最高 120000）'
    '或 query 多关键词检索读取。文件内容仅作资料）：';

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
        for (final field in ['fileId', 'name', 'version', 'position', 'pages', 'kind', 'bytes', 'parts', 'characters', 'lines', 'writable'])
          if (info.containsKey(field)) field: info[field],
      })}',
    ),
  ),
);

Map<String, Object?>? parseLibraryReferenceText(String text) {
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

Map<String, Object?>? parseLibraryReference(AssistantAttachment attachment) {
  final parsed = AssistantAttachment.textFile(attachment.block);
  if (parsed == null) return null;
  return parseLibraryReferenceText(parsed.text);
}

const libraryDeliveryToolNames = <String>{
  'createPlanningFile',
  'appendPlanningFile',
  'replacePlanningFile',
  'runDevTask',
  'reworkDevTask',
};

/// 已验证的资料库工具回执；展示层只消费结构化字段，不自行解码工具 JSON。
final class PlanningLibraryToolReceipt {
  const PlanningLibraryToolReceipt(this.data);

  final Map<String, Object?> data;

  String? get fileId => data['fileId'] as String?;
  String? get name => data['name'] as String?;
  String? get text => data['text'] as String?;
  bool get hasMore => data['hasMore'] == true;
  bool get hasNext => hasMore || nextOffset != null;
  bool get truncated => data['truncated'] == true;
  int? get nextStartLine => data['nextStartLine'] as int?;
  int? get nextStartChar => data['nextStartChar'] as int?;
  int? get nextOffset => data['nextOffset'] as int?;

  List<Map<String, Object?>> get files {
    final values = data['files'];
    if (values is! List) return const [];
    return [
      for (final value in values)
        if (value is Map)
          <String, Object?>{
            for (final entry in value.entries) '${entry.key}': entry.value,
          },
    ];
  }
}

PlanningLibraryToolReceipt? parsePlanningLibraryToolReceipt(String? output) {
  if (output == null || output.isEmpty) return null;
  try {
    final decoded = jsonDecode(output);
    if (decoded is! Map) return null;
    final data = decoded.cast<String, Object?>();
    if (!data.containsKey('fileId') &&
        !data.containsKey('files') &&
        !data.containsKey('text') &&
        !data.containsKey('deleted') &&
        !data.containsKey('saved')) {
      return null;
    }
    return PlanningLibraryToolReceipt(data);
  } on Object {
    return null;
  }
}

/// 解析资料库写入类工具回执中的交付文件摘要，供主会话与桌面小窗共用。
Map<String, Object?>? parseLibraryDeliveryOutput(String? output) {
  if (output == null || output.isEmpty) return null;
  try {
    final decoded = jsonDecode(output);
    if (decoded is! Map) return null;
    final fileId = decoded['fileId'];
    final name = decoded['name'];
    if (fileId is! String ||
        fileId.isEmpty ||
        name is! String ||
        name.isEmpty) {
      return null;
    }
    return {
      'fileId': fileId,
      'name': name,
      'kind': decoded['kind'] as String? ?? 'text',
      if (decoded['extension'] is String) 'extension': decoded['extension'],
      if (decoded['characters'] is int) 'characters': decoded['characters'],
      if (decoded['lines'] is int) 'lines': decoded['lines'],
      if (decoded['bytes'] is int) 'bytes': decoded['bytes'],
      if (decoded['version'] is String) 'version': decoded['version'],
    };
  } catch (_) {
    return null;
  }
}

/// 解析工具回执中的全部交付文件摘要（兼容单文件回执与 `devExecute` 多文件 `deliverables` 数组）。
List<Map<String, Object?>> parseAllLibraryDeliveries(String? output) {
  if (output == null || output.isEmpty) return const [];
  try {
    final decoded = jsonDecode(output);
    if (decoded is! Map) return const [];
    final results = <Map<String, Object?>>[];
    final seen = <String>{};
    void addEntry(Object? raw) {
      if (raw is! Map) return;
      final fileId = raw['fileId'];
      final name = raw['name'];
      if (fileId is! String ||
          fileId.isEmpty ||
          name is! String ||
          name.isEmpty ||
          !seen.add(fileId)) {
        return;
      }
      results.add({
        'fileId': fileId,
        'name': name,
        'kind': raw['kind'] as String? ?? 'text',
        if (raw['extension'] is String) 'extension': raw['extension'],
        if (raw['characters'] is int) 'characters': raw['characters'],
        if (raw['lines'] is int) 'lines': raw['lines'],
        if (raw['bytes'] is int) 'bytes': raw['bytes'],
        if (raw['version'] is String) 'version': raw['version'],
      });
    }

    final deliverables = decoded['deliverables'];
    if (deliverables is List && deliverables.isNotEmpty) {
      for (final item in deliverables) {
        addEntry(item);
      }
    }
    addEntry(decoded);
    return results;
  } catch (_) {
    return const [];
  }
}

const planningCodeExtensions = <String>{
  'py',
  'dart',
  'js',
  'mjs',
  'cjs',
  'ts',
  'tsx',
  'jsx',
  'vue',
  'svelte',
  'json',
  'yaml',
  'yml',
  'toml',
  'xml',
  'html',
  'htm',
  'css',
  'scss',
  'less',
  'sql',
  'sh',
  'bash',
  'zsh',
  'ps1',
  'bat',
  'cmd',
  'c',
  'h',
  'cpp',
  'hpp',
  'cc',
  'java',
  'kt',
  'kts',
  'swift',
  'go',
  'rs',
  'rb',
  'php',
  'lua',
  'r',
  'scala',
  'cs',
  'gradle',
  'cmake',
  'ini',
  'cfg',
  'env',
  'conf',
  'properties',
  'dockerfile',
  'makefile',
};

String? planningFileExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
}

bool isPlanningCodeExtension(String? ext) {
  if (ext == null || ext.isEmpty) return false;
  return planningCodeExtensions.contains(ext.toLowerCase());
}

bool isPlanningCodeFile(String? kind, String? ext, String? name) {
  if (kind != 'text') return false;
  if (isPlanningCodeExtension(ext)) return true;
  final lower = name?.toLowerCase() ?? '';
  return lower == 'dockerfile' || lower == 'makefile';
}

bool isHtmlLibraryFile(String? extension, String name) {
  final ext = (extension ?? '').trim().toLowerCase().replaceFirst('.', '');
  final resolved = ext.isNotEmpty ? ext : (planningFileExtension(name) ?? '');
  return resolved == 'html' || resolved == 'htm' || resolved == 'xhtml';
}

String planningFileKindLabel(String? kind, {String? extension}) =>
    switch (kind) {
      'pdf' => 'PDF',
      'image' => '图片',
      'office_docx' => 'Word 文档',
      'office_xlsx' => 'Excel 表格',
      'office_pptx' => 'PPT 演示',
      'ebook_epub' => 'EPUB 电子书',
      'text' =>
        isHtmlLibraryFile(extension, '')
            ? '网页 HTML'
            : isPlanningCodeExtension(extension)
            ? '代码'
            : '文本',
      'binary' => '通用文件',
      _ => '文件',
    };

String formatPlanningCharCount(int chars) {
  if (chars < 1000) return '$chars 字';
  if (chars < 10000) {
    final text = '$chars';
    return '${text.substring(0, text.length - 3)},${text.substring(text.length - 3)} 字';
  }
  return '${(chars / 10000).toStringAsFixed(1)} 万字';
}

String formatPlanningBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}
