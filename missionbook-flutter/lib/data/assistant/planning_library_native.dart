import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:agent_core/agent_core.dart';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:image/image.dart' as image;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import '../../application/assistant/assistant_media.dart';
import '../../application/assistant/planning_library.dart';
import '../../application/settings/device_settings_ports.dart';
import '../backup/backup_writer.dart';
import '../platform/file_picker.dart';

part 'planning_library_backup.dart';

PlanningLibrary createPlanningLibrary() =>
    NativePlanningLibrary(getApplicationSupportDirectory);

const _textIndexVersion = 2;
const _textKinds = {
  'text',
  'office_docx',
  'office_xlsx',
  'office_pptx',
  'ebook_epub',
};
const _textIndexFields = [
  'indexVersion',
  'parts',
  'characters',
  'lines',
  'outline',
  'outlineTruncated',
];
// 单段正文按 JSON 转义后的 UTF-8 字节预算，确保加上元数据后仍低于工具输出 16 KiB 上限。
const _textPartBudgetBytes = 12 * 1024;
const _maxToolResultBytes = 15 * 1024;
const _maxSearchMatches = 5;
const _searchExcerptRadius = 80;

class NativePlanningLibrary implements PlanningLibrary {
  NativePlanningLibrary(this.support);

  final Future<Directory> Function() support;
  static const maxFileBytes = maxBackupArchiveBytes;
  static const _ocrChannel = MethodChannel('mission_book/planning_ocr');
  static const _imageTypes = ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'];
  static const _textExtensions = {
    ...AssistantAttachment.textExtensions,
    'markdown',
    'tsv',
    'jsonl',
    'htm',
    'css',
    'scss',
    'less',
    'svg',
    'sql',
    'sh',
    'bash',
    'zsh',
    'ps1',
    'bat',
    'cmd',
    'toml',
    'ini',
    'cfg',
    'conf',
    'env',
    'properties',
    'gradle',
    'mjs',
    'cjs',
    'tsx',
    'jsx',
    'kts',
    'c',
    'h',
    'cpp',
    'hpp',
    'cc',
    'cs',
    'go',
    'rs',
    'rb',
    'php',
    'swift',
    'r',
    'tex',
    'bib',
    'ics',
    'vcf',
    'vue',
    'svelte',
    'dockerfile',
    'makefile',
  };
  static const _knownBinaryExtensions = {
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
    'doc',
    'xls',
    'ppt',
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
    'obj',
    'lib',
    'a',
    'pdb',
  };
  static const _maxOfficeExpandedBytes = 64 * 1024 * 1024;
  static final _id = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[45][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  static const _parserVersion = 'v2';
  Future<void> _tail = Future.value();
  final _fileTails = <String, Future<void>>{};
  bool _swept = false;

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<T> _lockedFor<T>(String key, Future<T> Function() action) {
    final prior = _fileTails[key] ?? Future.value();
    final result = prior.then((_) => action());
    final done = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _fileTails[key] = done;
    done.whenComplete(() {
      if (identical(_fileTails[key], done)) {
        _fileTails.remove(key);
      }
    });
    return result;
  }

  Future<Directory> _root() async {
    final dir = await Directory(
      '${(await support()).path}/planning_library',
    ).create(recursive: true);
    if (!_swept) {
      _swept = true;
      await _sweepTempDirs(dir);
    }
    return dir;
  }

  Future<void> _sweepTempDirs(Directory root) async {
    try {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 2));
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (name.startsWith('deleted-') ||
            name.startsWith('import-') ||
            name.startsWith('backup-') ||
            name.startsWith('restore-') ||
            name.startsWith('ocr-') ||
            name.startsWith('relink-')) {
          try {
            final stat = await entity.stat();
            if (stat.modified.isBefore(cutoff)) {
              await entity.delete(recursive: true);
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  File _original(Directory dir) => File('${dir.path}/source');
  File _index(Directory dir) => File('${dir.path}/text.jsonl');

  Future<PickedFileSource?> _pick(String title) => pickPlatformFile(
    label: '个人资料（任意格式）',
    extensions: const [],
    mimeTypes: const [],
    confirmButtonText: title,
  );

  @override
  Future<Map<String, Object?>?> pick() async {
    final file = await _pick('导入资料库');
    if (file == null) return null;
    try {
      return await store(file);
    } finally {
      await releasePlatformFile(file);
    }
  }

  @override
  Future<List<Map<String, Object?>>> pickMany() async {
    final files = await pickPlatformFiles(
      label: '个人资料（任意格式）',
      extensions: const [],
      mimeTypes: const [],
      confirmButtonText: '导入资料库',
      allowMultiple: true,
    );
    final results = <Map<String, Object?>>[];
    for (final file in files) {
      try {
        results.add(await store(file));
      } finally {
        await releasePlatformFile(file);
      }
    }
    return results;
  }

  @override
  Future<Map<String, Object?>> importSource(PickedFileSource source) =>
      store(source);

  @override
  Future<Map<String, Object?>> importFromPath(String path) async {
    final entityType = await FileSystemEntity.type(path, followLinks: false);
    if (entityType != FileSystemEntityType.file) {
      throw const FormatException('拖入的不是有效文件，请选择普通文件');
    }
    final file = File(path);
    final name = _baseName(path);
    final length = await file.length();
    return store((
      name: name,
      length: length,
      openRead: () => file.openRead(),
    ));
  }

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    Map<String, Object?>? provenance,
  }) {
    final bytes = utf8.encode(content);
    return _locked(
      () => _store(
        (name: name, length: bytes.length, openRead: () => Stream.value(bytes)),
        provenance: provenance,
      ),
    );
  }

  @override
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    final original = _original(dir);
    if (!await original.exists()) return null;
    final length = await original.length();
    if (length > maxBytes) {
      throw FormatException(
        '原件超过 ${(maxBytes / (1024 * 1024)).round()} MiB，暂不支持直接上传到开发会话',
      );
    }
    return original.readAsBytes();
  });

  @override
  Future<String?> extractTextFromPath(
    String path, {
    int maxChars = 16000,
  }) async {
    final entityType = await FileSystemEntity.type(path, followLinks: false);
    if (entityType != FileSystemEntityType.file) return null;
    final file = File(path);
    final name = _baseName(path);
    final kind = await _classifyFile(name, file);
    String truncate(String raw) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty) return '';
      if (cleaned.runes.length <= maxChars) return cleaned;
      return String.fromCharCodes(cleaned.runes.take(maxChars));
    }

    try {
      switch (kind) {
        case 'text':
          final bytes = await _readHeadBytes(file, 256 * 1024);
          if (bytes.contains(0)) return null;
          final text = utf8.decode(bytes, allowMalformed: false);
          final result = truncate(text);
          return result.isEmpty ? null : result;
        case 'office_docx':
          final temp = await Directory.systemTemp.createTemp('mb-extract-');
          try {
            final xmlFile = await _extractWordXml(file, temp);
            final buffer = StringBuffer();
            await for (final chunk in _wordText(
              xmlFile.openRead().transform(utf8.decoder),
            )) {
              buffer.write(chunk);
              if (buffer.length >= maxChars) break;
            }
            final result = truncate(buffer.toString());
            return result.isEmpty ? null : result;
          } finally {
            if (await temp.exists()) await temp.delete(recursive: true);
          }
        case 'office_xlsx':
          final result = truncate(await _extractXlsxText(file));
          return result.isEmpty ? null : result;
        case 'office_pptx':
          final result = truncate(await _extractPptxText(file));
          return result.isEmpty ? null : result;
        case 'ebook_epub':
          final result = truncate(await _extractEpubText(file));
          return result.isEmpty ? null : result;
        case 'pdf':
          final result = await _pdf(file, (doc) async {
            final buffer = StringBuffer();
            final limit = math.min(doc.pages.length, 30);
            for (var i = 0; i < limit; i++) {
              final pageText = (await doc.pages[i].loadText())?.fullText ?? '';
              if (pageText.trim().isNotEmpty) {
                if (buffer.isNotEmpty) buffer.write('\n\n');
                buffer.write('[第 ${i + 1} 页]\n${pageText.trim()}');
              }
              if (buffer.length >= maxChars) break;
            }
            return truncate(buffer.toString());
          });
          return result.isEmpty ? null : result;
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>> store(PickedFileSource source) =>
      _locked(() => _store(source));

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  String _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  String _inferKindFromName(String name) {
    final type = _extension(name);
    if (type == 'pdf') return 'pdf';
    if (_imageTypes.contains(type)) return 'image';
    if (type == 'docx') return 'office_docx';
    if (type == 'xlsx') return 'office_xlsx';
    if (type == 'pptx') return 'office_pptx';
    if (type == 'epub') return 'ebook_epub';
    if (_textExtensions.contains(type)) return 'text';
    final lower = name.toLowerCase();
    if (lower == 'dockerfile' || lower == 'makefile' || lower == 'readme') {
      return 'text';
    }
    return 'binary';
  }

  Future<Uint8List> _readHeadBytes(File file, int maxBytes) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, maxBytes)) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
    return builder.takeBytes();
  }

  Future<String> _classifyFile(String name, File original) async {
    final type = _extension(name);
    final byName = _inferKindFromName(name);
    if (byName != 'binary') return byName;
    if (_knownBinaryExtensions.contains(type)) return 'binary';
    try {
      final sample = await _readHeadBytes(original, 8 * 1024);
      if (sample.isEmpty || sample.contains(0)) return 'binary';
      // 截断在多字节 UTF-8 字符中间时去掉末尾最多 3 个续字节避免误判。
      var end = sample.length;
      if (sample.length == 8 * 1024) {
        var back = 0;
        while (back < 3 &&
            end > 0 &&
            (sample[end - 1] & 0xC0) == 0x80) {
          end--;
          back++;
        }
        if (end > 0 && (sample[end - 1] & 0x80) != 0) {
          final lead = sample[end - 1];
          final needed = (lead & 0xE0) == 0xC0
              ? 2
              : (lead & 0xF0) == 0xE0
              ? 3
              : (lead & 0xF8) == 0xF0
              ? 4
              : 1;
          if (back + 1 < needed) end--;
        }
      }
      if (end <= 0) return 'binary';
      utf8.decode(sample.sublist(0, end), allowMalformed: false);
      return 'text';
    } catch (_) {
      return 'binary';
    }
  }

  String _validFileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.runes.length > 255 ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('\x00')) {
      throw const FormatException('文件名无效，请移除路径分隔符或空字符');
    }
    return trimmed;
  }

  Future<Map<String, Object?>> _store(
    PickedFileSource file, {
    String? artifactId,
    Map<String, Object?>? provenance,
  }) async {
    final safeName = _validFileName(file.name);
    final type = _extension(safeName);
    final root = await _root();
    final id = artifactId ?? const Uuid().v4();
    final destination = Directory('${root.path}/$id');
    if (await destination.exists()) return _info(destination);
    final pending = await root.createTemp('import-');
    try {
      final original = _original(pending);
      final size = await _copy(file, original);
      final version = await _digest(original);
      final kind = await _classifyFile(safeName, original);
      final info = <String, Object?>{
        'fileId': id,
        'name': safeName,
        'version': version,
        'bytes': size,
        'extension': type,
        'kind': kind,
        'position': 0,
        'format': 2,
        'provenance': ?provenance,
      };
      if (artifactId == null) {
        for (final dir in await _directories()) {
          final existing = await _info(dir);
          if (existing['version'] == version &&
              existing['name'] == safeName &&
              await _original(dir).exists()) {
            return existing;
          }
        }
      }
      if (kind == 'pdf') {
        await _pdf(original, (document) async {
          info['pages'] = document.pages.length;
          info['outline'] = _outline(
            await document.loadOutline(),
          ).take(500).toList();
        });
      } else if (kind == 'image') {
        info['pages'] = 1;
      }
      await _saveInfo(pending, info);
      await pending.rename(destination.path);
      return info;
    } on FileSystemException {
      throw const FormatException('无法保存资料，请检查本机剩余空间和文件访问权限');
    } finally {
      if (await pending.exists()) await pending.delete(recursive: true);
    }
  }

  Iterable<Map<String, Object?>> _outline(
    List<PdfOutlineNode> nodes, [
    int depth = 0,
  ]) sync* {
    if (depth > 20) return;
    for (final node in nodes) {
      final title = String.fromCharCodes(node.title.runes.take(240));
      yield {'title': title, 'page': ?node.dest?.pageNumber, 'depth': depth};
      yield* _outline(node.children, depth + 1);
    }
  }

  Future<T> _pdf<T>(File file, Future<T> Function(PdfDocument) read) async {
    await pdfrxInitialize(tmpPath: Directory.systemTemp.path);
    final PdfDocument doc;
    try {
      doc = await PdfDocument.openFile(
        file.path,
        passwordProvider: () async => null,
      );
    } catch (_) {
      throw const FormatException('PDF 无法打开，请检查加密或损坏情况');
    }
    try {
      return await read(doc);
    } finally {
      await doc.dispose();
    }
  }

  Future<int> _copy(
    PickedFileSource source,
    File target, [
    CancellationToken? token,
  ]) async {
    if (source.length > maxFileBytes) throw const FormatException('文件超过 4 GiB');
    var size = 0;
    final sink = target.openWrite();
    try {
      await sink.addStream(
        source.openRead().map((chunk) {
          token?.throwIfCancelled();
          size += chunk.length;
          if (size > maxFileBytes) throw const FormatException('文件超过 4 GiB');
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    if (source.length >= 0 && size != source.length) {
      throw const FormatException('文件读取期间发生变化');
    }
    return size;
  }

  Future<String> _digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  Future<Directory> _directory(String id) async {
    if (!_id.hasMatch(id)) throw const FormatException('无效资料编号，请先列出文件');
    final dir = Directory('${(await _root()).path}/$id');
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('资料已删除或不存在，请重新查询');
    }
    return dir;
  }

  Future<List<Directory>> _directories() async {
    final dirs = await (await _root())
        .list(followLinks: false)
        .where(
          (e) =>
              e is Directory &&
              _id.hasMatch(e.uri.pathSegments.where((s) => s.isNotEmpty).last),
        )
        .cast<Directory>()
        .toList();
    return dirs..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<Map<String, Object?>> _info(Directory dir) async =>
      _readJson(File('${dir.path}/info.json'));

  Future<Map<String, Object?>> _readJson(File file) async =>
      (jsonDecode(await file.readAsString()) as Map).cast<String, Object?>();

  Future<void> _saveInfo(Directory dir, Map<String, Object?> info) =>
      _writeJson(File('${dir.path}/info.json'), info);

  Future<void> _writeJson(File target, Map<String, Object?> data) async {
    final temporary = File('${target.path}.${const Uuid().v4()}.tmp');
    try {
      await temporary.writeAsString(jsonEncode(data), flush: true);
      await temporary.rename(target.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    if (ensureIndex) {
      await _ensureTextIndex(
        dir,
        await _info(dir),
        token ?? CancellationToken(),
      );
    }
    return _describe(dir);
  });

  /// 纯文本/Office/EPUB 的正文索引按需建立；分页资料和二进制文件不处理。
  Future<void> _ensureTextIndex(
    Directory dir,
    Map<String, Object?> info,
    CancellationToken token,
  ) async {
    final name = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
    if (info['pages'] != null || !_textKinds.contains(kind)) return;
    if (info['indexVersion'] == _textIndexVersion &&
        await _index(dir).exists()) {
      return;
    }
    // 没有原件时保留已有索引做旧版兼容读取；缺索引的情况由 read 明确报错。
    if (!await _original(dir).exists()) return;
    await _buildTextIndex(dir, info, kind, token);
  }

  Future<Map<String, Object?>> _describe(Directory dir) async {
    final info = await _info(dir);
    final pages = info['pages'] as int?;
    final versionTag = _versionTag(info);
    final ready = <String, List<int>>{};
    final parent = Directory('${dir.path}/pages');
    if (pages != null && await parent.exists()) {
      await for (final item in parent.list(followLinks: false)) {
        final name = item.uri.pathSegments.last;
        final match = RegExp(
          r'^(text|ocr|vision)-(\d+)-(.*)\.json$',
        ).firstMatch(name);
        if (match != null) {
          final keyPart = match[3]!;
          if (keyPart.startsWith('dv_') && !keyPart.startsWith('dv_${versionTag}_')) {
            continue;
          }
          final list = ready.putIfAbsent(match[1]!, () => []);
          final number = int.parse(match[2]!);
          if (!list.contains(number)) list.add(number);
        }
      }
    }
    final readPages = [
      for (final p in (info['readPages'] as List? ?? const []))
        if (p is int) p,
    ]..sort();
    final failedPages = <String, String>{
      if (info['failedPages'] is Map)
        for (final entry in (info['failedPages'] as Map).entries)
          '${entry.key}': '${entry.value}',
    };
    final name = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
    final ext = (info['extension'] as String?) ?? _extension(name);
    return {
      ...info,
      'kind': kind,
      'extension': ext,
      'originalAvailable': await _original(dir).exists(),
      'processedPages': {for (final e in ready.entries) e.key: e.value..sort()},
      'readPages': readPages,
      'failedPages': failedPages,
    };
  }

  String _versionTag(Map<String, Object?> info) {
    final v = info['version'];
    if (v is String && v.length >= 12) return v.substring(0, 12);
    return 'noversion';
  }

  @override
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
  }) => _locked(() async {
    if (offset < 0) throw const FormatException('分页位置无效');
    final pageSize = limit.clamp(1, 50);
    final needle = query?.trim().toLowerCase() ?? '';
    final dirs = await _directories();
    final matched = <Map<String, Object?>>[];
    for (final dir in dirs) {
      final info = await _info(dir)
        ..remove('outline')
        ..remove('references');
      final name = info['name'] as String? ?? '';
      final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
      final ext = (info['extension'] as String?) ?? _extension(name);
      if (needle.isNotEmpty &&
          !name.toLowerCase().contains(needle) &&
          !ext.toLowerCase().contains(needle) &&
          !kind.toLowerCase().contains(needle)) {
        continue;
      }
      info['kind'] = kind;
      info['extension'] = ext;
      info['originalAvailable'] = await _original(dir).exists();
      matched.add(info);
    }
    final page = matched.skip(offset).take(pageSize).toList();
    return {
      'files': page,
      'total': matched.length,
      if (offset + pageSize < matched.length) 'nextOffset': offset + pageSize,
    };
  });

  @override
  Future<Map<String, Object?>> read(
    String id,
    int offset,
    String? query, {
    CancellationToken? token,
  }) => _lockedFor(id, () async {
    final activeToken = token ?? CancellationToken();
    final dir = await _directory(id);
    var info = await _info(dir);
    final rawQuery = query?.trim() ?? '';
    final needle = rawQuery.toLowerCase();
    final totalPages = info['pages'] as int?;
    if (offset < 0) throw const FormatException('阅读偏移无效');
    if (totalPages != null) {
      if (offset >= totalPages) throw FormatException('页码应为 1 至 $totalPages');
      if (needle.isEmpty) {
        final result = await _process(
          dir,
          info,
          offset + 1,
          PlanningPageMethod.automatic,
          activeToken,
        );
        await _recordReadPage(dir, offset + 1);
        return result;
      }
      final status = await _describe(dir);
      final processed = status['processedPages'] as Map<String, List<int>>;
      final pages = <int>{
        ...?processed['text'],
        ...?processed['ocr'],
        ...?processed['vision'],
      }.toList()..sort();
      final vTag = _versionTag(info);
      for (final page in pages.where((n) => n > offset)) {
        activeToken.throwIfCancelled();
        for (final method in [
          PlanningPageMethod.vision,
          PlanningPageMethod.ocr,
          PlanningPageMethod.text,
        ]) {
          final candidates = await _findCachedFilesForPage(dir, method, page, vTag);
          for (final cached in candidates) {
            final result = await _readJson(cached);
            if (result['version'] != null && result['version'] != info['version']) {
              continue;
            }
            if ((result['text'] as String? ?? '')
                .toLowerCase()
                .contains(needle)) {
              return _pageResult(info, page, method, result, query: needle);
            }
          }
        }
      }
      return {
        'fileId': id,
        'found': false,
        'searchedPages': pages.length,
        'pages': totalPages,
        'message': '只检索已处理页（文字层/OCR/视觉），可按目录选页或继续处理未读范围',
      };
    }

    final fileName = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(fileName);
    final ext = (info['extension'] as String?) ?? _extension(fileName);
    Map<String, Object?> binaryFallback() => {
      'fileId': id,
      'name': fileName,
      'version': info['version'],
      'extension': ext,
      'kind': 'binary',
      'bytes': info['bytes'],
      'originalAvailable': _original(dir).existsSync(),
      'readableLocally': false,
      'text': '',
      'message':
          '该文件格式暂不支持本地直接提取文字，原件已完整保存在个人资料库工作空间。可委托开发模式（library(method="post", scope="delegate")）解析或转换原件。',
    };

    if (kind == 'binary') {
      return binaryFallback();
    }
    if (!_textKinds.contains(kind)) {
      return binaryFallback();
    }

    await _ensureTextIndex(dir, info, activeToken);
    info = await _info(dir);
    final currentKind = (info['kind'] as String?) ?? kind;
    if (currentKind == 'binary') return binaryFallback();
    if (!await _index(dir).exists()) {
      throw const FormatException('原件缺失，请重新关联同版本文件后处理该资料');
    }
    if (info['indexVersion'] != _textIndexVersion) {
      return _readLegacyText(
        dir,
        info,
        offset,
        needle,
        currentKind,
        ext,
        activeToken,
      );
    }
    return _readIndexedText(
      dir,
      info,
      offset,
      needle,
      rawQuery,
      activeToken,
    );
  });

  Map<String, Object?> _textBaseInfo(Map<String, Object?> info) => {
    'fileId': info['fileId'],
    'name': info['name'],
    'version': info['version'],
    'kind': info['kind'],
    'extension': info['extension'],
    if (info['parts'] is int) 'parts': info['parts'],
    if (info['characters'] is int) 'characters': info['characters'],
    if (info['lines'] is int) 'lines': info['lines'],
  };

  /// 旧备份（无原件、只有旧 text.jsonl）保留原有读取方式，不强制重建索引。
  Future<Map<String, Object?>> _readLegacyText(
    Directory dir,
    Map<String, Object?> info,
    int offset,
    String needle,
    String kind,
    String ext,
    CancellationToken token,
  ) async {
    final total = info['parts'] as int?;
    final lines = _index(
      dir,
    ).openRead().transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines.skip(offset)) {
      token.throwIfCancelled();
      final part = (jsonDecode(line) as Map).cast<String, Object?>();
      if (needle.isNotEmpty &&
          !(part['text'] as String? ?? '').toLowerCase().contains(needle)) {
        continue;
      }
      final currentOffset = part['offset'] as int? ?? offset;
      final next = currentOffset + 1;
      return {
        'fileId': info['fileId'],
        'name': info['name'],
        'version': info['version'],
        'kind': kind,
        'extension': ext,
        ...part,
        'parts': ?total,
        'legacy': true,
        if (total != null && next < total) 'nextOffset': next,
      };
    }
    return {
      'fileId': info['fileId'],
      'found': false,
      'parts': ?total,
      'legacy': true,
      'message': '未找到匹配内容，可更换关键词或重新关联原件以重建索引',
    };
  }

  Future<Map<String, Object?>> _readIndexedText(
    Directory dir,
    Map<String, Object?> info,
    int offset,
    String needle,
    String rawQuery,
    CancellationToken token,
  ) async {
    final base = _textBaseInfo(info);
    if (needle.isEmpty) {
      return _readSequentialText(dir, info, base, offset, token);
    }
    final terms = _queryTerms(needle);
    if (terms.isEmpty) {
      return _readSequentialText(dir, info, base, offset, token);
    }
    return _searchIndexedText(
      dir,
      info,
      base,
      offset,
      terms,
      rawQuery,
      token,
    );
  }

  Future<Map<String, Object?>> _readSequentialText(
    Directory dir,
    Map<String, Object?> info,
    Map<String, Object?> base,
    int offset,
    CancellationToken token,
  ) async {
    final total = info['parts'] as int? ?? 0;
    final lines = _index(
      dir,
    ).openRead().transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines.skip(offset)) {
      token.throwIfCancelled();
      final part = (jsonDecode(line) as Map).cast<String, Object?>();
      final currentOffset = part['offset'] as int? ?? offset;
      return {
        ...base,
        ...part,
        if (currentOffset + 1 < total) 'nextOffset': currentOffset + 1,
      };
    }
    return {
      ...base,
      'found': false,
      'offset': offset,
      'message': total == 0
          ? '该资料没有可读正文'
          : '阅读偏移超出范围，请从有效分段重新读取',
    };
  }

  Future<Map<String, Object?>> _searchIndexedText(
    Directory dir,
    Map<String, Object?> info,
    Map<String, Object?> base,
    int offset,
    List<String> terms,
    String rawQuery,
    CancellationToken token,
  ) async {
    final maxTerm = terms.fold<int>(
      0,
      (value, term) => math.max(value, term.length),
    );
    final carryLimit = math.min(256, math.max(32, maxTerm - 1));
    var carryRaw = '';
    var carryLower = '';
    final allHits = <Map<String, Object?>>[];
    final anyHits = <Map<String, Object?>>[];
    var allMatchTotal = 0;
    var anyMatchTotal = 0;
    var scanned = 0;
    final lines = _index(
      dir,
    ).openRead().transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines.skip(offset)) {
      token.throwIfCancelled();
      final part = (jsonDecode(line) as Map).cast<String, Object?>();
      final text = part['text'] as String? ?? '';
      final lower = text.toLowerCase();
      final combined = carryLower + lower;
      final carryLength = carryLower.length;
      final match = _matchPartTerms(combined, carryLength, terms);
      if (match.matchedTerms.isNotEmpty) {
        final isAll = match.matchedTerms.length == terms.length;
        if (isAll) {
          allMatchTotal++;
        } else {
          anyMatchTotal++;
        }
        final bucket = isAll ? allHits : anyHits;
        if (bucket.length < _maxSearchMatches) {
          bucket.add(
            _buildSearchHit(
              part: part,
              text: text,
              carryRaw: carryRaw,
              carryLength: carryLength,
              match: match,
              fallbackTermLength: terms.first.length,
            ),
          );
        }
      }
      scanned++;
      carryRaw = text.length <= carryLimit
          ? text
          : text.substring(text.length - carryLimit);
      carryLower = carryRaw.toLowerCase();
    }
    final useAll = allMatchTotal > 0;
    final matches = useAll ? allHits : anyHits;
    final totalMatches = useAll ? allMatchTotal : anyMatchTotal;
    final response = <String, Object?>{
      ...base,
      'found': totalMatches > 0,
      'query': String.fromCharCodes(rawQuery.runes.take(200)),
      'terms': [
        for (final term in terms)
          String.fromCharCodes(term.runes.take(80)),
      ],
      'totalMatches': totalMatches,
      'matches': matches,
      'searchedParts': scanned,
      if (matches.isNotEmpty) 'offset': matches.first['offset'],
      if (totalMatches > matches.length)
        'nextOffset': (matches.last['offset'] as int) + 1,
      if (totalMatches == 0)
        'message': '未找到匹配内容，可更换关键词（多个关键词用空格分隔），或用 offset 分段阅读',
    };
    return _fitToolResult(response);
  }

  ({
    List<String> matchedTerms,
    int occurrences,
    int? anchor,
    int? anchorTermLength,
  }) _matchPartTerms(
    String combined,
    int carryLength,
    List<String> terms,
  ) {
    final matchedTerms = <String>[];
    var occurrences = 0;
    int? anchor;
    int? anchorTermLength;
    for (final term in terms) {
      var found = false;
      var from = 0;
      while (true) {
        final pos = combined.indexOf(term, from);
        if (pos < 0) break;
        if (pos + term.length > carryLength) {
          if (anchor == null) {
            anchor = pos;
            anchorTermLength = term.length;
          }
          found = true;
          occurrences++;
        }
        from = pos + 1;
      }
      if (found) matchedTerms.add(term);
    }
    return (
      matchedTerms: matchedTerms,
      occurrences: occurrences,
      anchor: anchor,
      anchorTermLength: anchorTermLength,
    );
  }

  Map<String, Object?> _buildSearchHit({
    required Map<String, Object?> part,
    required String text,
    required String carryRaw,
    required int carryLength,
    required ({
      List<String> matchedTerms,
      int occurrences,
      int? anchor,
      int? anchorTermLength,
    })
    match,
    required int fallbackTermLength,
  }) {
    final combinedAnchor = match.anchor ?? carryLength;
    final crossBoundary = combinedAnchor < carryLength;
    final anchorInPart = crossBoundary
        ? 0
        : (combinedAnchor - carryLength).clamp(0, text.length);
    final lineNumber =
        (part['lineStart'] as int? ?? 1) +
        _lineBreaksBefore(text, anchorInPart);
    final includeCarry = crossBoundary && carryRaw.isNotEmpty;
    final source = includeCarry ? '$carryRaw$text' : text;
    final sourceAnchor = includeCarry
        ? carryRaw.length + anchorInPart
        : anchorInPart;
    return {
      'offset': part['offset'],
      'line': lineNumber,
      'excerpt': _searchExcerpt(
        source,
        sourceAnchor,
        match.anchorTermLength ?? fallbackTermLength,
      ),
      'matchedTerms': match.matchedTerms,
      'occurrences': match.occurrences,
    };
  }

  List<String> _queryTerms(String query) {
    final seen = <String>{};
    final terms = <String>[];
    for (final raw in query.split(RegExp(r'[\s\u3000]+'))) {
      final term = raw.trim().toLowerCase();
      if (term.isEmpty || !seen.add(term)) continue;
      terms.add(term);
      if (terms.length >= 16) break;
    }
    return terms;
  }

  int _lineBreaksBefore(String text, int index) {
    final end = index.clamp(0, text.length);
    var count = 0;
    for (var i = 0; i < end; i++) {
      if (text.codeUnitAt(i) == 0x0A) count++;
    }
    return count;
  }

  String _searchExcerpt(String text, int anchor, int termLength) {
    final start = math.max(0, anchor - _searchExcerptRadius);
    final end = math.min(text.length, anchor + termLength + _searchExcerptRadius);
    var safeStart = start.clamp(0, text.length);
    if (safeStart > 0 && safeStart < text.length) {
      final cu = text.codeUnitAt(safeStart);
      if (cu >= 0xDC00 && cu <= 0xDFFF) safeStart--;
    }
    var safeEnd = end.clamp(safeStart, text.length);
    if (safeEnd > safeStart && safeEnd < text.length) {
      final cu = text.codeUnitAt(safeEnd);
      if (cu >= 0xDC00 && cu <= 0xDFFF) safeEnd++;
    }
    final snippet = text.substring(safeStart, safeEnd);
    return '${safeStart > 0 ? '…' : ''}$snippet${safeEnd < text.length ? '…' : ''}';
  }

  /// 保证检索结果作为工具返回时不会被 16 KiB 的通用边界裁剪。
  Map<String, Object?> _fitToolResult(Map<String, Object?> response) {
    int encodedSize() => utf8.encode(jsonEncode(response)).length;
    if (encodedSize() <= _maxToolResultBytes) return response;
    final matches = response['matches'];
    if (matches is List<Map<String, Object?>>) {
      for (final hit in matches.reversed) {
        final excerpt = hit['excerpt'];
        if (excerpt is String && excerpt.runes.length > 80) {
          hit['excerpt'] = String.fromCharCodes(excerpt.runes.take(80));
          if (encodedSize() <= _maxToolResultBytes) break;
        }
      }
      while (matches.length > 1 && encodedSize() > _maxToolResultBytes) {
        matches.removeLast();
      }
      if (matches.isNotEmpty && encodedSize() > _maxToolResultBytes) {
        for (final hit in matches) {
          hit['excerpt'] = String.fromCharCodes(
            (hit['excerpt'] as String? ?? '').runes.take(40),
          );
        }
      }
      while (matches.isNotEmpty && encodedSize() > _maxToolResultBytes) {
        matches.removeLast();
      }
      final total = response['totalMatches'];
      if (total is int && total > matches.length) {
        if (matches.isNotEmpty) {
          response['nextOffset'] =
              ((matches.last['offset'] as int?) ?? 0) + 1;
        } else {
          response.remove('nextOffset');
        }
      } else {
        response.remove('nextOffset');
      }
    }
    return response;
  }

  Future<void> _recordReadPage(Directory dir, int page) async {
    final latest = await _info(dir);
    final readPages = <int>{
      for (final p in (latest['readPages'] as List? ?? const []))
        if (p is int) p,
      page,
    }.toList()..sort();
    await _saveInfo(dir, {...latest, 'readPages': readPages});
  }

  Future<List<File>> _findCachedFilesForPage(
    Directory dir,
    PlanningPageMethod method,
    int page,
    String vTag,
  ) async {
    final pagesDir = Directory('${dir.path}/pages');
    if (!await pagesDir.exists()) return const [];
    final prefix = '${method.name}-$page-';
    final matched = <File>[];
    await for (final item in pagesDir.list(followLinks: false)) {
      if (item is! File) continue;
      final name = item.uri.pathSegments.last;
      if (!name.startsWith(prefix) || !name.endsWith('.json')) continue;
      final keyPart = name.substring(prefix.length, name.length - 5);
      if (keyPart.startsWith('dv_') && !keyPart.startsWith('dv_${vTag}_')) {
        continue;
      }
      matched.add(item);
    }
    return matched;
  }

  Future<bool> _buildTextIndex(
    Directory dir,
    Map<String, Object?> info,
    String kind,
    CancellationToken token,
  ) async {
    final original = _original(dir);
    if (!await original.exists()) throw const FormatException('原件缺失，请重新关联');
    final temp = await dir.createTemp('index-');
    try {
      final Stream<String> text;
      if (kind == 'office_docx') {
        final source = await _extractWordXml(original, temp);
        text = _wordText(source.openRead().transform(utf8.decoder));
      } else if (kind == 'office_xlsx') {
        text = Stream.value(await _extractXlsxText(original));
      } else if (kind == 'office_pptx') {
        text = Stream.value(await _extractPptxText(original));
      } else if (kind == 'ebook_epub') {
        text = Stream.value(await _extractEpubText(original));
      } else {
        text = original.openRead().transform(utf8.decoder);
      }
      final index = _index(temp);
      final sink = index.openWrite();
      var sinkClosed = false;
      Future<void> closeSink() async {
        if (sinkClosed) return;
        sinkClosed = true;
        await sink.close();
      }

      final writer = _TextIndexWriter(
        onPart: (part) => sink.writeln(jsonEncode(part)),
      );
      try {
        await for (final chunk in text) {
          token.throwIfCancelled();
          if (chunk.contains('\x00')) {
            throw const FormatException('文件不是 UTF-8 文本');
          }
          writer.add(chunk);
          await sink.flush();
        }
        writer.finish();
        await sink.flush();
      } on FormatException {
        await closeSink();
        if (kind == 'text') {
          await _demoteToBinary(dir, info);
          return false;
        }
        rethrow;
      } finally {
        await closeSink();
      }
      token.throwIfCancelled();
      await index.rename(_index(dir).path);
      final updated = _indexedInfo(
        info,
        writer,
        oldVersion: info['indexVersion'],
        oldParts: info['parts'] as int?,
      );
      await _saveInfo(dir, {...updated, 'kind': kind});
      return true;
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  Future<void> _demoteToBinary(
    Directory dir,
    Map<String, Object?> info,
  ) async {
    final cleaned = Map<String, Object?>.from(info);
    for (final field in _textIndexFields) {
      cleaned.remove(field);
    }
    cleaned['kind'] = 'binary';
    final index = _index(dir);
    if (await index.exists()) await index.delete();
    await _saveInfo(dir, cleaned);
  }

  Map<String, Object?> _indexedInfo(
    Map<String, Object?> info,
    _TextIndexWriter writer, {
    required Object? oldVersion,
    required int? oldParts,
  }) {
    final updated = Map<String, Object?>.from(info);
    for (final field in _textIndexFields) {
      updated.remove(field);
    }
    var position = info['position'];
    var references = info['references'];
    final newParts = writer.parts;
    if (oldVersion == null &&
        oldParts != null &&
        oldParts > 0 &&
        newParts > 0) {
      int remap(Object? raw) {
        if (raw is! int || raw <= 0) return 0;
        return (raw * newParts / oldParts).floor().clamp(0, newParts - 1);
      }

      if (position is int) position = remap(position);
      if (references is List) {
        references = [
          for (final item in references)
            if (item is Map)
              {
                ...item.cast<String, Object?>(),
                if (item['position'] is int)
                  'position': remap(item['position']),
              }
            else
              item,
        ];
      }
    }
    return {
      ...updated,
      'position': position ?? 0,
      'references': ?references,
      'indexVersion': _textIndexVersion,
      'parts': newParts,
      'characters': writer.characters,
      'lines': writer.lines,
      'outline': writer.outline,
      if (writer.outlineTruncated) 'outlineTruncated': true,
    };
  }

  Future<String> _extractXlsxText(File original) {
    final path = original.path;
    const limit = _maxOfficeExpandedBytes;
    return Isolate.run(() {
      final input = InputFileStream(path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        var expanded = 0;
        String readEntryText(ArchiveFile entry) {
          if (entry.size < 0 || entry.size > limit - expanded) {
            throw const FormatException('XLSX 展开后超过 64 MiB');
          }
          expanded += entry.size;
          return utf8.decode(entry.content, allowMalformed: true);
        }

        final shared = <String>[];
        final sharedEntry = archive.findFile('xl/sharedStrings.xml');
        if (sharedEntry != null) {
          final doc = XmlDocument.parse(readEntryText(sharedEntry));
          for (final si in doc.findAllElements('si')) {
            final buf = StringBuffer();
            for (final t in si.findAllElements('t')) {
              buf.write(t.innerText);
            }
            shared.add(buf.toString());
          }
        }

        final sheetEntries =
            archive.files
                .where(
                  (f) =>
                      f.isFile &&
                      RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name),
                )
                .toList()
              ..sort(
                (a, b) =>
                    _trailingNumber(a.name).compareTo(_trailingNumber(b.name)),
              );
        final out = StringBuffer();
        for (var i = 0; i < sheetEntries.length; i++) {
          final doc = XmlDocument.parse(readEntryText(sheetEntries[i]));
          if (out.isNotEmpty) out.write('\n\n');
          out.writeln('[工作表 ${i + 1}]');
          for (final row in doc.findAllElements('row')) {
            final cells = <String>[];
            for (final c in row.findElements('c')) {
              final tAttr = c.getAttribute('t');
              String cellValue = '';
              if (tAttr == 's') {
                final v = c.getElement('v')?.innerText;
                final idx = v == null ? null : int.tryParse(v);
                if (idx != null && idx >= 0 && idx < shared.length) {
                  cellValue = shared[idx];
                }
              } else if (tAttr == 'inlineStr') {
                final buf = StringBuffer();
                for (final t in c.findAllElements('t')) {
                  buf.write(t.innerText);
                }
                cellValue = buf.toString();
              } else {
                cellValue = c.getElement('v')?.innerText ?? '';
              }
              cells.add(cellValue);
            }
            final line = cells.join('\t').trimRight();
            if (line.isNotEmpty) out.writeln(line);
          }
        }
        return out.toString();
      } finally {
        input.closeSync();
      }
    });
  }

  Future<String> _extractPptxText(File original) {
    final path = original.path;
    const limit = _maxOfficeExpandedBytes;
    return Isolate.run(() {
      final input = InputFileStream(path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        var expanded = 0;
        final slides =
            archive.files
                .where(
                  (f) =>
                      f.isFile &&
                      RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name),
                )
                .toList()
              ..sort(
                (a, b) =>
                    _trailingNumber(a.name).compareTo(_trailingNumber(b.name)),
              );
        final out = StringBuffer();
        for (var i = 0; i < slides.length; i++) {
          final entry = slides[i];
          if (entry.size < 0 || entry.size > limit - expanded) {
            throw const FormatException('PPTX 展开后超过 64 MiB');
          }
          expanded += entry.size;
          final doc = XmlDocument.parse(
            utf8.decode(entry.content, allowMalformed: true),
          );
          final slideLines = <String>[];
          for (final p in doc.findAllElements('p', namespaceUri: '*')) {
            final buf = StringBuffer();
            for (final t in p.findAllElements('t', namespaceUri: '*')) {
              buf.write(t.innerText);
            }
            final text = buf.toString().trim();
            if (text.isNotEmpty) slideLines.add(text);
          }
          if (slideLines.isNotEmpty) {
            if (out.isNotEmpty) out.write('\n\n');
            out.writeln('[第 ${i + 1} 页幻灯片]');
            out.write(slideLines.join('\n'));
          }
        }
        return out.toString();
      } finally {
        input.closeSync();
      }
    });
  }

  Future<String> _extractEpubText(File original) {
    final path = original.path;
    const limit = _maxOfficeExpandedBytes;
    return Isolate.run(() {
      final input = InputFileStream(path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        var expanded = 0;
        String readEntryText(ArchiveFile entry) {
          if (entry.size < 0 || entry.size > limit - expanded) {
            throw const FormatException('EPUB 展开后超过 64 MiB');
          }
          expanded += entry.size;
          return utf8.decode(entry.content, allowMalformed: true);
        }

        final byPath = <String, ArchiveFile>{
          for (final f in archive.files)
            if (f.isFile) f.name: f,
        };
        final ordered = <ArchiveFile>[];
        final opfEntry = archive.files
            .where((f) => f.isFile && f.name.toLowerCase().endsWith('.opf'))
            .firstOrNull;
        if (opfEntry != null) {
          try {
            final opfDir = opfEntry.name.contains('/')
                ? opfEntry.name.substring(0, opfEntry.name.lastIndexOf('/') + 1)
                : '';
            final opfDoc = XmlDocument.parse(readEntryText(opfEntry));
            final manifest = <String, String>{};
            for (final item in opfDoc.findAllElements(
              'item',
              namespaceUri: '*',
            )) {
              final id = item.getAttribute('id');
              final href = item.getAttribute('href');
              if (id != null && href != null) manifest[id] = href;
            }
            for (final ref in opfDoc.findAllElements(
              'itemref',
              namespaceUri: '*',
            )) {
              final idref = ref.getAttribute('idref');
              final href = idref == null ? null : manifest[idref];
              if (href == null) continue;
              final resolved = Uri.decodeFull(
                '$opfDir$href',
              ).replaceAll('\\', '/');
              final match = byPath[resolved];
              if (match != null && !ordered.contains(match)) ordered.add(match);
            }
          } catch (_) {}
        }
        if (ordered.isEmpty) {
          ordered.addAll(
            archive.files
                .where(
                  (f) =>
                      f.isFile &&
                      RegExp(
                        r'\.(xhtml|html|htm)$',
                        caseSensitive: false,
                      ).hasMatch(f.name),
                )
                .toList()
              ..sort((a, b) => a.name.compareTo(b.name)),
          );
        }
        final out = StringBuffer();
        for (final entry in ordered) {
          final html = readEntryText(entry);
          final doc = html_parser.parse(html);
          final bodyText = doc.body?.text
              .replaceAll(RegExp(r'[ \t\r]+'), ' ')
              .replaceAll(RegExp(r'\n{3,}'), '\n\n')
              .trim();
          if (bodyText != null && bodyText.isNotEmpty) {
            if (out.isNotEmpty) out.write('\n\n');
            out.write(bodyText);
          }
        }
        return out.toString();
      } finally {
        input.closeSync();
      }
    });
  }

  Future<File> _extractWordXml(File original, Directory temp) async {
    final source = original.path;
    final destination = '${temp.path}/document.xml';
    await Isolate.run(() {
      final input = InputFileStream(source);
      try {
        final directory = ZipDirectory()..read(input);
        final headers = directory.fileHeaders.where(
          (h) => h.filename == 'word/document.xml',
        );
        if (headers.length != 1 ||
            headers.single.uncompressedSize > 256 * 1024 * 1024) {
          throw const FormatException('DOCX 正文无效或展开后超过 256 MiB');
        }
        final entry = ZipDecoder()
            .decodeStream(input)
            .findFile('word/document.xml');
        if (entry == null) throw const FormatException('DOCX 缺少正文');
        final output = _BoundedOutput(destination, entry.size);
        try {
          entry.writeContent(output);
        } finally {
          output.closeSync();
        }
      } finally {
        input.closeSync();
      }
    });
    return File(destination);
  }

  Stream<String> _wordText(Stream<String> chunks) async* {
    var inText = false;
    await for (final batch in chunks.toXmlEvents(validateNesting: true)) {
      final buffer = StringBuffer();
      for (final event in batch) {
        if (event is XmlStartElementEvent) {
          final tag = event.name.split(':').last;
          if (tag == 't') {
            inText = !event.isSelfClosing;
          } else if (tag == 'tab') {
            buffer.write('\t');
          } else if (tag == 'br' || tag == 'cr') {
            buffer.writeln();
          }
        } else if (inText && event is XmlTextEvent) {
          buffer.write(event.value);
        } else if (event is XmlEndElementEvent) {
          switch (event.name.split(':').last) {
            case 't':
              inText = false;
            case 'tc':
              buffer.write('\t');
            case 'tr':
            case 'p':
              buffer.writeln();
          }
        }
      }
      if (buffer.isNotEmpty) yield buffer.toString();
    }
  }

  File _cache(Directory dir, PlanningPageMethod method, int page, String key) =>
      File('${dir.path}/pages/${method.name}-$page-$key.json');

  String _pageCacheKey(
    Map<String, Object?> info,
    PlanningPageMethod method, {
    String? visionVersion,
    String? question,
  }) {
    final vTag = _versionTag(info);
    if (method == PlanningPageMethod.vision) {
      final hash = sha256
          .convert(
            utf8.encode(
              jsonEncode([_parserVersion, info['version'], visionVersion, question]),
            ),
          )
          .toString()
          .substring(0, 16);
      return 'dv_${vTag}_${_parserVersion}_$hash';
    }
    return 'dv_${vTag}_$_parserVersion';
  }

  @override
  Future<PlanningOcrStatus> ocrStatus() async {
    if (Platform.isAndroid) {
      try {
        final raw = await _ocrChannel.invokeMapMethod<String, Object?>('status');
        if (raw != null) {
          return (
            available: raw['available'] == true,
            offlineReady: raw['offlineReady'] == true,
            engine: raw['engine'] as String? ?? 'ML Kit 中文文字识别',
            languages: [
              for (final lang in (raw['languages'] as List? ?? const [])) '$lang',
            ],
            sizeHint: raw['sizeHint'] as String? ?? '已内置（离线可用）',
            note: raw['note'] as String? ?? '识别在本地完成，不上传原页图片',
          );
        }
      } on MissingPluginException {
        return (
          available: false,
          offlineReady: false,
          engine: '未接入',
          languages: const <String>[],
          sizeHint: '不可用',
          note: '当前运行环境未注册 Android 本地 OCR 通道',
        );
      } on PlatformException {
        return (
          available: false,
          offlineReady: false,
          engine: 'ML Kit',
          languages: const <String>[],
          sizeHint: '状态读取失败',
          note: '请重启应用后重试',
        );
      }
    }
    if (Platform.isWindows) {
      final winrt = await _probeWindowsWinRtOcr();
      if (winrt.isNotEmpty) {
        return (
          available: true,
          offlineReady: true,
          engine: 'Windows 系统离线 OCR',
          languages: winrt,
          sizeHint: '使用系统内置语言包（无需额外下载）',
          note: '识别在本地完成；可在 Windows 设置 → 时间和语言 中增减语言包',
        );
      }
      final tesseract = await _probeTesseractLanguages();
      if (tesseract.isNotEmpty) {
        return (
          available: true,
          offlineReady: true,
          engine: 'Tesseract OCR',
          languages: tesseract,
          sizeHint: '使用已安装的本机 Tesseract',
          note: '识别在本地完成，不上传原页图片',
        );
      }
      return (
        available: false,
        offlineReady: false,
        engine: 'Windows OCR / Tesseract',
        languages: const <String>[],
        sizeHint: '未检测到可用离线语言包',
        note: '请在 Windows 设置 → 时间和语言 中安装中文（简体）OCR 语言包，或安装 Tesseract OCR',
      );
    }
    return (
      available: false,
      offlineReady: false,
      engine: '未支持',
      languages: const <String>[],
      sizeHint: '不可用',
      note: '当前平台暂不支持本地 OCR',
    );
  }

  Future<List<String>> _probeWindowsWinRtOcr() async {
    try {
      const script = r'''
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$langs = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | ForEach-Object { $_.LanguageTag }
$langs -join "`n"
''';
      final result = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', script],
      ).timeout(const Duration(seconds: 6));
      if (result.exitCode != 0) return const [];
      return (result.stdout as String)
          .split(RegExp(r'\r?\n'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> _probeTesseractLanguages() async {
    final installed = File(
      '${Platform.environment['ProgramFiles'] ?? 'C:/Program Files'}/Tesseract-OCR/tesseract.exe',
    );
    final executable = await installed.exists()
        ? installed.path
        : 'tesseract.exe';
    try {
      final result = await Process.run(executable, ['--list-langs'])
          .timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return const [];
      return (result.stdout as String)
          .split(RegExp(r'\s+'))
          .where((s) => s == 'chi_sim' || s == 'chi_tra' || s == 'eng')
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<Map<String, Object?>> processBook(
    String id,
    PlanningPageMethod method,
    CancellationToken token, {
    bool onlyFailed = false,
    void Function(int done, int total, int page)? onProgress,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    final info = await _info(dir);
    final totalPages = info['pages'] as int?;
    if (totalPages == null) {
      throw const FormatException('仅 PDF 文件支持逐页全书处理');
    }
    final status = await _describe(dir);
    final processed = status['processedPages'] as Map<String, List<int>>;
    final doneSet = <int>{
      ...?processed['text'],
      ...?processed['ocr'],
      ...?processed['vision'],
    };
    final priorFailed = Map<String, String>.from(
      status['failedPages'] as Map<String, String>,
    );
    final targets = onlyFailed
        ? (priorFailed.keys.map(int.tryParse).whereType<int>().toList()..sort())
        : [
            for (var p = 1; p <= totalPages; p++)
              if (method == PlanningPageMethod.ocr
                  ? !(processed['ocr']?.contains(p) ?? false)
                  : !doneSet.contains(p))
                p,
          ];
    final original = _original(dir);
    final isPdf = _extension(info['name'] as String) == 'pdf';
    if (!await original.exists() && targets.isNotEmpty) {
      throw const FormatException('原件缺失，请重新关联后再处理');
    }
    var checked = 0;
    final failed = <int, String>{};
    PdfDocument? openedDoc;
    try {
      if (isPdf && targets.isNotEmpty) {
        openedDoc = await PdfDocument.openFile(original.path);
      }
      for (final page in targets) {
        token.throwIfCancelled();
        try {
          final result = await _process(
            dir,
            info,
            page,
            method,
            token,
            sharedPdf: openedDoc,
          );
          if (result['ocrPending'] == true) {
            failed[page] = (result['message'] as String?) ?? 'OCR 待处理';
          } else {
            priorFailed.remove('$page');
          }
        } catch (error) {
          token.throwIfCancelled();
          failed[page] = error.toString().replaceFirst('FormatException: ', '');
        }
        checked++;
        onProgress?.call(checked, targets.length, page);
      }
    } finally {
      await openedDoc?.dispose();
    }
    final latest = await _info(dir);
    final mergedFailed = <String, String>{
      if (!onlyFailed) ...priorFailed,
      for (final entry in failed.entries) '${entry.key}': entry.value,
    };
    await _saveInfo(dir, {...latest, 'failedPages': mergedFailed});
    return {
      'checked': checked,
      'total': targets.length,
      'failedPages': failed.keys.toList()..sort(),
      'remainingFailed': mergedFailed,
    };
  });

  @override
  Future<Map<String, Object?>> processPage(
    String id,
    int page,
    PlanningPageMethod method,
    CancellationToken token, {
    PlanningVision? vision,
    String? visionVersion,
    String? question,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    final info = await _info(dir);
    final result = await _process(
      dir,
      info,
      page,
      method,
      token,
      vision: vision,
      visionVersion: visionVersion,
      question: question,
    );
    if (result['ocrPending'] != true && info['failedPages'] is Map) {
      final failed = Map<String, Object?>.from(info['failedPages'] as Map);
      if (failed.remove('$page') != null) {
        await _saveInfo(dir, {...await _info(dir), 'failedPages': failed});
      }
    }
    return result;
  });

  Future<Map<String, Object?>> _process(
    Directory dir,
    Map<String, Object?> info,
    int page,
    PlanningPageMethod method,
    CancellationToken token, {
    PlanningVision? vision,
    String? visionVersion,
    String? question,
    PdfDocument? sharedPdf,
  }) async {
    token.throwIfCancelled();
    _validatePage(info, page);
    if (method == PlanningPageMethod.automatic) {
      final result = await _process(
        dir,
        info,
        page,
        PlanningPageMethod.text,
        token,
        sharedPdf: sharedPdf,
      );
      if ((result['text'] as String).trim().runes.length >= 60) return result;
      try {
        final recognized = await _process(
          dir,
          info,
          page,
          PlanningPageMethod.ocr,
          token,
          sharedPdf: sharedPdf,
        );
        return (recognized['text'] as String).trim().isEmpty
            ? result
            : recognized;
      } on Exception catch (error) {
        token.throwIfCancelled();
        return {
          ...result,
          'ocrPending': true,
          'message': error.toString().replaceFirst('FormatException: ', ''),
        };
      }
    }
    final key = _pageCacheKey(
      info,
      method,
      visionVersion: visionVersion,
      question: question,
    );
    final file = _cache(dir, method, page, key);
    if (await file.exists()) {
      final cached = await _readJson(file);
      if (cached['version'] == null || cached['version'] == info['version']) {
        return _pageResult(
          info,
          page,
          method,
          cached,
          cacheHit: true,
        );
      }
    }
    final original = _original(dir);
    if (!await original.exists()) {
      final ocrKey = _pageCacheKey(info, PlanningPageMethod.ocr);
      final ocrFallback = _cache(dir, PlanningPageMethod.ocr, page, ocrKey);
      if (method == PlanningPageMethod.text && await ocrFallback.exists()) {
        final cached = await _readJson(ocrFallback);
        if (cached['version'] == null || cached['version'] == info['version']) {
          return _pageResult(
            info,
            page,
            PlanningPageMethod.ocr,
            cached,
            cacheHit: true,
          );
        }
      }
      throw const FormatException('原件缺失，无法核对原页，请重新关联同版本文件后处理该页');
    }
    final isPdf = _extension(info['name'] as String) == 'pdf';
    final String text;
    switch (method) {
      case PlanningPageMethod.text:
        if (!isPdf) {
          text = '';
        } else if (sharedPdf != null) {
          text = (await sharedPdf.pages[page - 1].loadText())?.fullText ?? '';
        } else {
          text = await _pdf(
            original,
            (doc) async =>
                (await doc.pages[page - 1].loadText())?.fullText ?? '',
          );
        }
      case PlanningPageMethod.ocr:
        final jpeg = await _preview(dir, info, page, sharedPdf: sharedPdf);
        token.throwIfCancelled();
        try {
          text = Platform.isWindows
              ? await _windowsOcr(jpeg, token)
              : await token.wait(
                      _ocrChannel.invokeMethod<String>('recognize', jpeg),
                    ) ??
                    '';
        } on MissingPluginException {
          throw const FormatException('本机 OCR 不可用');
        } on PlatformException catch (error) {
          throw FormatException(error.message ?? '本机 OCR 失败，请重试');
        }
      case PlanningPageMethod.vision:
        if (vision == null) throw const FormatException('当前未提供可用的视觉模型');
        final textSource = await _process(
          dir,
          info,
          page,
          PlanningPageMethod.text,
          token,
          sharedPdf: sharedPdf,
        );
        var localText = textSource['text'] as String;
        if (localText.trim().runes.length < 40) {
          final ocrKey = _pageCacheKey(info, PlanningPageMethod.ocr);
          final ocrCache = _cache(dir, PlanningPageMethod.ocr, page, ocrKey);
          if (await ocrCache.exists()) {
            final ocrData = await _readJson(ocrCache);
            if (ocrData['version'] == null ||
                ocrData['version'] == info['version']) {
              localText = ocrData['text'] as String? ?? localText;
            }
          }
        }
        final jpeg = await _preview(dir, info, page, sharedPdf: sharedPdf);
        text = await token.wait(vision(jpeg, localText));
      case PlanningPageMethod.automatic:
        throw StateError('自动处理已在上一步分流');
    }
    token.throwIfCancelled();
    final stored = {
      'version': info['version'],
      'parserVersion': _parserVersion,
      'text': String.fromCharCodes(text.runes.take(60000)),
    };
    await file.parent.create(recursive: true);
    await _writeJson(file, stored);
    return _pageResult(info, page, method, stored);
  }

  Future<String> _windowsOcr(Uint8List jpeg, CancellationToken token) async {
    final temporary = await (await _root()).createTemp('ocr-');
    try {
      final source = await File(
        '${temporary.path}/page.jpg',
      ).writeAsBytes(jpeg);
      token.throwIfCancelled();
      final winrtText = await _windowsWinRtOcr(source.path, token);
      if (winrtText != null) return winrtText;
      return await _windowsTesseractOcr(source.path, token);
    } finally {
      try {
        await temporary.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String?> _windowsWinRtOcr(
    String imagePath,
    CancellationToken token,
  ) async {
    final escaped = imagePath.replaceAll("'", "''");
    final script = '''
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Storage.StorageFile, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
\$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { \$_.Name -eq 'AsTask' -and \$_.GetParameters().Count -eq 1 -and \$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await(\$WinRtTask, \$ResultType) {
  \$asTask = \$asTaskGeneric.MakeGenericMethod(\$ResultType)
  \$netTask = \$asTask.Invoke(\$null, @(\$WinRtTask))
  \$netTask.Wait(-1) | Out-Null
  \$netTask.Result
}
\$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if (\$null -eq \$engine) {
  \$zh = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | Where-Object { \$_.LanguageTag -like 'zh-*' } | Select-Object -First 1
  if (\$null -ne \$zh) { \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage(\$zh) }
}
if (\$null -eq \$engine) { exit 42 }
\$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('$escaped')) ([Windows.Storage.StorageFile])
\$stream = Await (\$file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
\$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync(\$stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
\$bitmap = Await (\$decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
\$ocr = Await (\$engine.RecognizeAsync(\$bitmap)) ([Windows.Media.Ocr.OcrResult])
\$stream.Dispose()
Write-Output \$ocr.Text
''';
    Process? process;
    try {
      process = await Process.start(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', script],
      );
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.drain<void>();
      final code = await token.wait(process.exitCode);
      await stderr;
      final text = await stdout;
      if (code == 42 || code != 0) return null;
      return text.trim();
    } on AgentCancelled {
      process?.kill();
      rethrow;
    } catch (_) {
      process?.kill();
      return null;
    }
  }

  Future<String> _windowsTesseractOcr(
    String imagePath,
    CancellationToken token,
  ) async {
    final installed = File(
      '${Platform.environment['ProgramFiles'] ?? 'C:/Program Files'}/Tesseract-OCR/tesseract.exe',
    );
    final executable = await installed.exists()
        ? installed.path
        : 'tesseract.exe';
    Process? langProc;
    try {
      langProc = await Process.start(executable, ['--list-langs']);
      final langOut = langProc.stdout.transform(utf8.decoder).join();
      final langErr = langProc.stderr.drain<void>();
      final langCode = await token.wait(langProc.exitCode);
      await langErr;
      if (langCode != 0) {
        throw const FormatException('无法读取本机 Tesseract 语言包');
      }
      final available = (await langOut).split(RegExp(r'\s+')).toSet();
      final selected = [
        'chi_sim',
        'chi_tra',
        'eng',
      ].where(available.contains).join('+');
      if (selected.isEmpty) {
        throw const FormatException(
          'Windows 本机 OCR 未找到可用语言包，请在系统设置添加中文语言包或安装 Tesseract',
        );
      }
      token.throwIfCancelled();
      final process = await Process.start(executable, [
        imagePath,
        'stdout',
        '-l',
        selected,
      ]);
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.drain<void>();
      try {
        final code = await token.wait(process.exitCode);
        await stderr;
        final text = await stdout;
        if (code != 0) throw const FormatException('Tesseract 识别失败，请检查本机语言包');
        return text;
      } finally {
        if (token.isCancelled) {
          process.kill();
          await process.exitCode;
          await stderr;
          await stdout;
        }
      }
    } on ProcessException {
      throw const FormatException(
        'Windows 本机 OCR 暂不可用：请在系统设置添加中文 OCR 语言包，或安装 Tesseract',
      );
    } on AgentCancelled {
      langProc?.kill();
      rethrow;
    }
  }

  Map<String, Object?> _pageResult(
    Map<String, Object?> info,
    int page,
    PlanningPageMethod method,
    Map<String, Object?> value, {
    bool cacheHit = false,
    String? query,
  }) {
    final text = value['text'] as String;
    final hit = query == null ? 0 : text.toLowerCase().indexOf(query);
    final start = math.max(0, hit - 120);
    final snippet = String.fromCharCodes(
      text.substring(start).runes.take(3400),
    );
    return {
      'fileId': info['fileId'],
      'name': info['name'],
      'version': info['version'],
      'page': page,
      'pages': info['pages'],
      'method': method.name,
      'text': snippet,
      'cached': cacheHit,
      'pageExcerpt': snippet.length < text.length,
      if (page < (info['pages'] as int)) 'nextOffset': page,
    };
  }

  void _validatePage(Map<String, Object?> info, int page) {
    final count = info['pages'] as int?;
    if (count == null || page < 1 || page > count) {
      throw const FormatException('请选择图片或 PDF 的有效页码');
    }
  }

  @override
  Future<Uint8List> previewPage(String id, int page) => _lockedFor(id, () async {
    final dir = await _directory(id);
    return _preview(dir, await _info(dir), page);
  });

  Future<Uint8List> _preview(
    Directory dir,
    Map<String, Object?> info,
    int page, {
    PdfDocument? sharedPdf,
  }) async {
    _validatePage(info, page);
    final source = _original(dir);
    if (!await source.exists()) throw const FormatException('原件缺失，请重新关联');
    if (_extension(info['name'] as String) != 'pdf') {
      if (await source.length() > 24 * 1024 * 1024) {
        throw const FormatException('图片过大，请先将该页缩小后重新导入');
      }
      final path = source.path;
      return Isolate.run(() {
        final decoded = image.decodeImage(File(path).readAsBytesSync());
        if (decoded == null) throw const FormatException('图片无法打开');
        final scaled = math.max(decoded.width, decoded.height) <= 1800
            ? decoded
            : decoded.width >= decoded.height
            ? image.copyResize(decoded, width: 1800)
            : image.copyResize(decoded, height: 1800);
        return image.encodeJpg(scaled, quality: 90);
      });
    }
    Future<Uint8List> renderFrom(PdfDocument pdf) async {
      final current = pdf.pages[page - 1];
      final scale = 1800 / math.max(current.width, current.height);
      final width = math.max(1, (current.width * scale).round());
      final height = math.max(1, (current.height * scale).round());
      final rendered = await current.render(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        backgroundColor: 0xffffffff,
      );
      if (rendered == null) throw const FormatException('原页渲染失败');
      // 拷贝到 Dart 堆内存并立即释放原生 FFI 缓冲区，避免 Isolate.run 报不可发送异常。
      final Uint8List pixels;
      final int outWidth;
      final int outHeight;
      try {
        pixels = Uint8List.fromList(rendered.pixels);
        outWidth = rendered.width;
        outHeight = rendered.height;
      } finally {
        rendered.dispose();
      }
      return Isolate.run(
        () => image.encodeJpg(
          image.Image.fromBytes(
            width: outWidth,
            height: outHeight,
            bytes: pixels.buffer,
            bytesOffset: pixels.offsetInBytes,
            numChannels: 4,
            order: image.ChannelOrder.bgra,
          ),
          quality: 90,
        ),
      );
    }

    return sharedPdf != null ? renderFrom(sharedPdf) : _pdf(source, renderFrom);
  }

  @override
  Future<void> mark(
    String id,
    int position, {
    String? label,
    String? sessionId,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    final info = await _info(dir);
    final total = (info['pages'] ?? info['parts']) as int?;
    if (position < 0 || total == null || position >= total) {
      throw const FormatException('阅读位置已变化，请重新打开资料');
    }
    final refs = [...(info['references'] as List? ?? const [])];
    final reference = {
      'position': position,
      'label': ?label,
      'sessionId': ?sessionId,
    };
    if ((label != null || sessionId != null) &&
        !refs.any((r) => jsonEncode(r) == jsonEncode(reference))) {
      if (refs.length >= 10000) throw const FormatException('资料引用已达上限');
      refs.add(reference);
    }
    await _saveInfo(dir, {...info, 'position': position, 'references': refs});
  });

  @override
  Future<bool> relink(String id) async {
    final source = await _pick('重新关联原件');
    if (source == null) return false;
    try {
      return await _locked(() async {
      final dir = await _directory(id);
      final info = await _info(dir);
      final version = info['version'] as String?;
      if (version == null || info['bytes'] != source.length) {
        throw const FormatException('文件版本或大小不一致，请选择原版本');
      }
      final work = await dir.createTemp('relink-');
      try {
        final staged = _original(work);
        await _copy(source, staged);
        if (await _digest(staged) != version) {
          throw const FormatException('文件内容与原版本不同，请作为新资料导入');
        }
        await staged.rename(_original(dir).path);
        return true;
      } finally {
        await work.delete(recursive: true);
      }
      });
    } finally {
      await releasePlatformFile(source);
    }
  }

  @override
  Future<Map<String, Object?>> saveArtifact(
    String operationId,
    String name,
    Stream<List<int>> contents,
    Map<String, Object?> provenance,
  ) => _locked(
    () => _store(
      (name: name, length: -1, openRead: () => contents),
      artifactId: const Uuid().v5(
        Namespace.url.value,
        'planning-artifact:$operationId',
      ),
      provenance: provenance,
    ),
  );

  @override
  Future<void> delete(String id, String name) => _locked(() async {
    final dir = await _directory(id);
    if ((await _info(dir))['name'] != name) {
      throw const FormatException('资料名称不符，请先核对文件');
    }
    final tombstone = await dir.rename(
      '${dir.parent.path}/deleted-$id-${const Uuid().v4()}',
    );
    await tombstone.delete(recursive: true);
  });

  @override
  PlanningLibraryBackup get backup => _NativePlanningBackup(this);

  @visibleForTesting
  Future<PlanningRestore> prepareRestoreFromPathForTesting(
    String zipPath,
    CancellationToken token,
  ) => _NativePlanningBackup(this).prepareRestoreFromPath(zipPath, token);
}

int _trailingNumber(String name) {
  final match = RegExp(r'(\d+)\.xml$').firstMatch(name);
  return match == null ? 0 : int.tryParse(match[1]!) ?? 0;
}

String _truncateRunes(String value, int limit) {
  final runes = value.runes;
  if (runes.length <= limit) return value;
  return String.fromCharCodes(runes.take(limit));
}

int _jsonEscapedBytesOfRune(int rune) {
  if (rune == 0x22 ||
      rune == 0x5C ||
      rune == 0x08 ||
      rune == 0x09 ||
      rune == 0x0A ||
      rune == 0x0C ||
      rune == 0x0D) {
    return 2;
  }
  if (rune < 0x20) return 6;
  if (rune < 0x80) return 1;
  if (rune < 0x800) return 2;
  if (rune < 0x10000) return 3;
  return 4;
}

int _jsonEscapedBytes(String text) {
  var total = 0;
  for (final rune in text.runes) {
    total += _jsonEscapedBytesOfRune(rune);
  }
  return total;
}

bool _isLowSurrogate(int codeUnit) =>
    codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

bool _isSentenceEnd(int rune) =>
    rune == 0x3002 ||
    rune == 0xFF01 ||
    rune == 0xFF1F ||
    rune == 0x21 ||
    rune == 0x3F ||
    rune == 0x3B ||
    rune == 0xFF1B;

/// 把已提取的文本流切成按行/句边界、受序列化字节预算约束的索引分段。
class _TextIndexWriter {
  _TextIndexWriter({required this.onPart});

  final void Function(Map<String, Object?> part) onPart;

  static const _maxOutlineEntries = 200;
  static const _maxOutlineBytes = 8 * 1024;
  static final _markdownHeading = RegExp(r'^(#{1,6})\s+(.+)$');
  static final _chapterHeading = RegExp(
    r'^第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节卷部篇幕集](?:\s|$|[：:、.．])',
  );
  static final _specialHeading = RegExp(
    r'^(序章|楔子|前言|后记|尾声|番外|引子)(?:\s|$|[：:、.．])',
  );

  final StringBuffer _buffer = StringBuffer();
  final StringBuffer _line = StringBuffer();
  final List<({String title, int line, int depth})> _pendingHeadings = [];
  var _bufferEscapedBytes = 0;
  var _bufferHasLines = false;
  var _lineStart = 1;
  var _lineEnd = 0;
  var _lineNumber = 1;
  var _started = false;
  var _pendingCR = false;
  var _finished = false;
  var _outlineBytes = 0;

  int parts = 0;
  int characters = 0;
  int lines = 0;
  final List<Map<String, Object?>> outline = [];
  bool outlineTruncated = false;

  void add(String chunk) {
    if (chunk.isEmpty || _finished) return;
    var start = 0;
    if (!_started) {
      _started = true;
      if (chunk.codeUnitAt(0) == 0xFEFF) start = 1;
    }
    if (start >= chunk.length) return;
    for (var i = start; i < chunk.length; i++) {
      final cu = chunk.codeUnitAt(i);
      if (_pendingCR) {
        _pendingCR = false;
        if (cu == 0x0A) {
          if (i > start) _line.write(chunk.substring(start, i));
          start = i + 1;
          continue;
        }
      }
      if (cu == 0x0D || cu == 0x0A) {
        if (i > start) _line.write(chunk.substring(start, i));
        if (cu == 0x0D) _pendingCR = true;
        _finishLine();
        start = i + 1;
      }
    }
    if (start < chunk.length) _line.write(chunk.substring(start));
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    _pendingCR = false;
    if (_line.isNotEmpty) _finishLine();
    _flushSegment();
  }

  void _finishLine() {
    final text = _line.toString();
    _line.clear();
    final lineNumber = _lineNumber++;
    lines = lineNumber;
    _emitLine(text, lineNumber);
  }

  void _emitLine(String line, int lineNumber) {
    final escaped = _jsonEscapedBytes(line);
    if (escaped > _textPartBudgetBytes) {
      _flushSegment();
      _emitLongLine(line, lineNumber);
      return;
    }
    if (_bufferHasLines &&
        _bufferEscapedBytes + 2 + escaped > _textPartBudgetBytes) {
      _flushSegment();
    }
    if (!_bufferHasLines) {
      _bufferEscapedBytes = escaped;
      _lineStart = lineNumber;
      _bufferHasLines = true;
    } else {
      _buffer.write('\n');
      _bufferEscapedBytes += 2 + escaped;
    }
    _buffer.write(line);
    _lineEnd = lineNumber;
    final heading = _headingOf(line);
    if (heading != null) {
      _pendingHeadings.add(
        (title: heading.$1, line: lineNumber, depth: heading.$2),
      );
    }
  }

  void _emitLongLine(String line, int lineNumber) {
    var start = 0;
    while (start < line.length) {
      var cursor = start;
      var bytes = 0;
      var lastSentenceEnd = -1;
      while (cursor < line.length) {
        final cu = line.codeUnitAt(cursor);
        int rune;
        int width;
        if (cu >= 0xD800 &&
            cu <= 0xDBFF &&
            cursor + 1 < line.length &&
            _isLowSurrogate(line.codeUnitAt(cursor + 1))) {
          final low = line.codeUnitAt(cursor + 1);
          rune = 0x10000 + ((cu - 0xD800) << 10) + (low - 0xDC00);
          width = 2;
        } else {
          rune = cu;
          width = 1;
        }
        final cost = _jsonEscapedBytesOfRune(rune);
        if (bytes + cost > _textPartBudgetBytes) break;
        bytes += cost;
        cursor += width;
        if (_isSentenceEnd(rune)) lastSentenceEnd = cursor;
      }
      if (cursor <= start) {
        cursor = start + 1;
        while (cursor < line.length &&
            _isLowSurrogate(line.codeUnitAt(cursor))) {
          cursor++;
        }
      } else if (cursor < line.length &&
          lastSentenceEnd > start + (cursor - start) ~/ 2) {
        cursor = lastSentenceEnd;
      }
      final piece = line.substring(start, cursor);
      _bufferEscapedBytes = _jsonEscapedBytes(piece);
      _lineStart = lineNumber;
      _lineEnd = lineNumber;
      _bufferHasLines = true;
      _buffer.write(piece);
      _flushSegment();
      start = cursor;
    }
  }

  (String, int)? _headingOf(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.runes.length > 120) return null;
    final markdown = _markdownHeading.firstMatch(trimmed);
    if (markdown != null) {
      final title = markdown.group(2)!.trim();
      if (title.isEmpty) return null;
      return (_truncateRunes(title, 120), markdown.group(1)!.length - 1);
    }
    if (_chapterHeading.hasMatch(trimmed) || _specialHeading.hasMatch(trimmed)) {
      return (_truncateRunes(trimmed, 120), 0);
    }
    return null;
  }

  void _flushSegment() {
    if (!_bufferHasLines) {
      _bufferEscapedBytes = 0;
      _pendingHeadings.clear();
      return;
    }
    final text = _buffer.toString();
    final offset = parts;
    final runeCount = text.runes.length;
    onPart({
      'offset': offset,
      'text': text,
      'lineStart': _lineStart,
      'lineEnd': _lineEnd,
      'charStart': characters,
      'charEnd': characters + runeCount,
    });
    for (final heading in _pendingHeadings) {
      _addOutline(heading.title, offset, heading.line, heading.depth);
    }
    _pendingHeadings.clear();
    characters += runeCount;
    parts++;
    _buffer.clear();
    _bufferEscapedBytes = 0;
    _bufferHasLines = false;
    _lineEnd = 0;
  }

  void _addOutline(String title, int offset, int line, int depth) {
    if (outline.length >= _maxOutlineEntries ||
        _outlineBytes >= _maxOutlineBytes) {
      outlineTruncated = true;
      return;
    }
    final entry = <String, Object?>{
      'title': title,
      'offset': offset,
      'line': line,
      'depth': depth,
    };
    final size = utf8.encode(jsonEncode(entry)).length;
    if (_outlineBytes + size > _maxOutlineBytes) {
      outlineTruncated = true;
      return;
    }
    outline.add(entry);
    _outlineBytes += size;
  }
}

class _BoundedOutput extends OutputFileStream {
  _BoundedOutput(String path, this.maximum) : super.withFileHandle(
    FileHandle(path, mode: FileAccess.write),
  );

  final int maximum;

  void _check(int extra) {
    if (length + extra > maximum) {
      throw const FormatException('解压长度超过清单声明，文件可能已损坏');
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }
}
