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
import '../platform/file_export.dart';
import '../platform/file_picker.dart';

part 'planning_library_backup.dart';

PlanningLibrary createPlanningLibrary() =>
    NativePlanningLibrary(getApplicationSupportDirectory);

const _textIndexVersion = 3;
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
  'writable',
];
const _eagerTextScanMaxBytes = 8 * 1024 * 1024;
const _defaultReadMaxChars = 32000;
const _minReadMaxChars = 500;
const _maxReadMaxChars = 120000;
// 单次正文读取 JSON UTF-8 字节上限，留出余量以适配资料库工具的 512 KiB 边界。
const _maxReadResultBytes = 480 * 1024;
const _maxSearchResultBytes = 32 * 1024;
const _defaultSearchLimit = 10;
const _maxSearchLimit = 50;
const _maxSearchCandidates = 2000;
const _searchExcerptRadius = 80;

class NativePlanningLibrary implements PlanningLibrary {
  NativePlanningLibrary(this.support);

  final Future<Directory> Function() support;
  static const maxFileBytes = maxBackupArchiveBytes;
  static const _ocrChannel = MethodChannel('mission_book/planning_ocr');
  static const _imageTypes = ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'];
  static final _textExtensions = <String>{
    ...AssistantAttachment.textExtensions,
    ...planningCodeExtensions,
    'markdown',
    'tsv',
    'jsonl',
    'svg',
    'tex',
    'bib',
    'ics',
    'vcf',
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
  static const _maxOfficeExtractedChars = 4 * 1024 * 1024;
  static const _ocrStatusCacheTtl = Duration(seconds: 60);
  static final _id = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[45][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  static const _parserVersion = 'v2';
  Future<void> _tail = Future.value();
  ({String key, String json, Stopwatch age})? _lastRead;
  final _fileTails = <String, Future<void>>{};
  bool _swept = false;
  ({PlanningOcrStatus status, DateTime fetchedAt})? _ocrStatusCache;
  ({List<String> languages, DateTime fetchedAt})? _tesseractLangCache;

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<T> _lockedFor<T>(String key, Future<T> Function() action) {
    final prior = _fileTails[key] ?? Future.value();
    final result = prior.then((_) => action());
    final done = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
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
  File _extractedText(Directory dir) => File('${dir.path}/extracted.txt');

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
    return store((name: name, length: length, openRead: () => file.openRead()));
  }

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    bool overwrite = false,
    Map<String, Object?>? provenance,
  }) {
    if (content.contains('\x00')) {
      throw const FormatException('文本内容不能包含空字符');
    }
    final bytes = utf8.encode(content);
    return _locked(() async {
      if (overwrite) {
        final safeName = _validFileName(name);
        for (final dir in await _directories()) {
          final existing = await _info(dir);
          if (existing['name'] == safeName &&
              (existing['kind'] as String? ?? _inferKindFromName(safeName)) ==
                  'text') {
            return _overwriteTextDir(
              dir,
              existing,
              content,
              provenance: provenance,
            );
          }
        }
      }
      return _store((
        name: name,
        length: bytes.length,
        openRead: () => Stream.value(bytes),
      ), provenance: provenance);
    });
  }

  Future<Map<String, Object?>> _overwriteTextDir(
    Directory dir,
    Map<String, Object?> info,
    String content, {
    Map<String, Object?>? provenance,
  }) async {
    final id = info['fileId'] as String;
    final name = info['name'] as String;
    final ext = (info['extension'] as String?) ?? _extension(name);
    final temp = await dir.createTemp('write-');
    try {
      final staged = _original(temp);
      await staged.writeAsBytes(utf8.encode(content), flush: true);
      final size = await staged.length();
      final version = await _digest(staged);
      final scanner =
          _TextMetadataScanner(isCode: isPlanningCodeFile('text', ext, name))
            ..add(content)
            ..finish();
      await staged.rename(_original(dir).path);
      final legacy = _index(dir);
      if (await legacy.exists()) await legacy.delete();
      final extracted = _extractedText(dir);
      if (await extracted.exists()) await extracted.delete();
      final oldPosition = info['position'] as int? ?? 0;
      final clampedPosition = scanner.lines <= 0
          ? 0
          : oldPosition.clamp(0, scanner.lines - 1);
      final updated = <String, Object?>{
        ...info,
        'version': version,
        'bytes': size,
        'kind': 'text',
        'extension': ext,
        'writable': true,
        'indexVersion': _textIndexVersion,
        'characters': scanner.characters,
        'lines': scanner.lines,
        'position': clampedPosition,
        'outline': scanner.outline,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        if (scanner.outlineTruncated) 'outlineTruncated': true,
        'provenance': ?provenance,
      }..remove('parts');
      if (!scanner.outlineTruncated) updated.remove('outlineTruncated');
      await _saveInfo(dir, updated);
      return {
        'fileId': id,
        'name': name,
        'version': version,
        'bytes': size,
        'kind': 'text',
        'extension': ext,
        'writable': true,
        'characters': scanner.characters,
        'lines': scanner.lines,
      };
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  @override
  Future<Map<String, Object?>> appendTextFile(
    String id,
    String content, {
    bool ensureNewline = true,
  }) => _lockedFor(id, () async {
    if (content.contains('\x00')) {
      throw const FormatException('追加内容不能包含空字符');
    }
    final dir = await _directory(id);
    final info = await _info(dir);
    final name = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
    final ext = (info['extension'] as String?) ?? _extension(name);
    if (kind != 'text') {
      throw const FormatException('仅纯文本/代码文件支持追加写入');
    }
    final original = _original(dir);
    if (!await original.exists()) {
      throw const FormatException('原件缺失，请重新关联同版本文件');
    }
    var payload = content;
    final existingLen = await original.length();
    int? lastByte;
    if (existingLen > 0) {
      final raf = await original.open(mode: FileMode.read);
      try {
        await raf.setPosition(existingLen - 1);
        lastByte = await raf.readByte();
      } finally {
        await raf.close();
      }
    }
    var insertedLeadingNewline = false;
    if (ensureNewline &&
        existingLen > 0 &&
        payload.isNotEmpty &&
        !payload.startsWith('\n') &&
        !payload.startsWith('\r')) {
      if (lastByte == 0x0D) {
        payload = '\r\n$payload';
        insertedLeadingNewline = true;
      } else if (lastByte != 0x0A) {
        payload = '\n$payload';
        insertedLeadingNewline = true;
      }
    }
    if (payload.isNotEmpty) {
      final sink = original.openWrite(mode: FileMode.append);
      try {
        sink.add(utf8.encode(payload));
        await sink.flush();
      } finally {
        await sink.close();
      }
    }
    final size = await original.length();
    final version = await _digest(original);
    final isCode = isPlanningCodeFile(kind, ext, name);
    final delta = _TextMetadataScanner(isCode: isCode)
      ..add(payload)
      ..finish();
    final int nextCharacters;
    final int nextLines;
    final List<Map<String, Object?>> nextOutline;
    final bool nextOutlineTruncated;
    final prevChars = info['characters'];
    final prevLines = info['lines'];
    final canIncremental =
        info['indexVersion'] == _textIndexVersion &&
        prevChars is int &&
        prevLines is int &&
        existingLen > 0;
    if (canIncremental) {
      final prevEndedNewline = lastByte == 0x0A || lastByte == 0x0D;
      final contentForLines = insertedLeadingNewline
          ? (payload.startsWith('\r\n')
                ? payload.substring(2)
                : payload.substring(1))
          : payload;
      final lineDeltaScanner = insertedLeadingNewline
          ? (_TextMetadataScanner(isCode: isCode)
              ..add(contentForLines)
              ..finish())
          : delta;
      nextCharacters = prevChars + delta.characters;
      if (payload.isEmpty) {
        nextLines = prevLines;
      } else if (prevEndedNewline || insertedLeadingNewline) {
        nextLines = prevLines + lineDeltaScanner.lines;
      } else {
        nextLines =
            prevLines +
            (lineDeltaScanner.lines > 0 ? lineDeltaScanner.lines - 1 : 0);
      }
      final existingOutline = [
        for (final entry in (info['outline'] as List? ?? const []))
          if (entry is Map) Map<String, Object?>.from(entry),
      ];
      final lineOffset = prevEndedNewline || insertedLeadingNewline
          ? prevLines
          : (prevLines > 0 ? prevLines - 1 : 0);
      var truncated =
          info['outlineTruncated'] == true || lineDeltaScanner.outlineTruncated;
      for (final heading in lineDeltaScanner.outline) {
        if (existingOutline.length >= _TextMetadataScanner._maxOutlineEntries) {
          truncated = true;
          break;
        }
        final headingLine = heading['line'] as int?;
        existingOutline.add({
          ...heading,
          if (headingLine != null) 'line': headingLine + lineOffset,
        });
      }
      nextOutline = existingOutline;
      nextOutlineTruncated = truncated;
    } else {
      final scanner = await _scanTextFile(
        original,
        isCode: isCode,
        token: CancellationToken(),
      );
      nextCharacters = scanner.characters;
      nextLines = scanner.lines;
      nextOutline = scanner.outline;
      nextOutlineTruncated = scanner.outlineTruncated;
    }
    final legacy = _index(dir);
    if (await legacy.exists()) await legacy.delete();
    final extracted = _extractedText(dir);
    if (await extracted.exists()) await extracted.delete();
    final updated = <String, Object?>{
      ...info,
      'version': version,
      'bytes': size,
      'kind': 'text',
      'extension': ext,
      'writable': true,
      'indexVersion': _textIndexVersion,
      'characters': nextCharacters,
      'lines': nextLines,
      'outline': nextOutline,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      if (nextOutlineTruncated) 'outlineTruncated': true,
    }..remove('parts');
    if (!nextOutlineTruncated) updated.remove('outlineTruncated');
    await _saveInfo(dir, updated);
    return {
      'fileId': id,
      'name': name,
      'version': version,
      'bytes': size,
      'kind': 'text',
      'extension': ext,
      'writable': true,
      'appendedChars': delta.characters,
      'appendedLines': delta.lines,
      'characters': nextCharacters,
      'lines': nextLines,
    };
  });

  @override
  Future<Map<String, Object?>> replaceTextFile(
    String id, {
    String? content,
    String? oldText,
    String? newText,
    int? startLine,
    int? endLine,
  }) => _lockedFor(id, () async {
    final dir = await _directory(id);
    final info = await _info(dir);
    final name = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
    if (kind != 'text') {
      throw const FormatException('仅纯文本/代码文件支持编辑修改');
    }
    final original = _original(dir);
    if (!await original.exists()) {
      throw const FormatException('原件缺失，请重新关联同版本文件');
    }
    final String nextText;
    final String mode;
    if (oldText != null || newText != null) {
      if (oldText == null || newText == null) {
        throw const FormatException('精确替换需要同时提供 oldText 和 newText');
      }
      if (oldText.isEmpty) {
        throw const FormatException('oldText 不能为空');
      }
      if (newText.contains('\x00')) {
        throw const FormatException('替换内容不能包含空字符');
      }
      final current = await original.readAsString();
      final first = current.indexOf(oldText);
      if (first < 0) {
        throw const FormatException('未在文件中找到指定的 oldText，请先读取核对');
      }
      if (current.indexOf(oldText, first + oldText.length) >= 0) {
        throw const FormatException(
          'oldText 在文件中出现多次，请补充更多上下文或改用 startLine/endLine 替换',
        );
      }
      nextText = current.replaceRange(first, first + oldText.length, newText);
      mode = 'exact';
    } else if (startLine != null || endLine != null) {
      if (startLine == null) {
        throw const FormatException('按行替换需要同时提供 startLine 和 endLine');
      }
      if (startLine < 1) throw const FormatException('startLine 必须大于或等于 1');
      final replacement = content ?? '';
      if (replacement.contains('\x00')) {
        throw const FormatException('替换内容不能包含空字符');
      }
      final current = await original.readAsString();
      final usesCrlf = current.contains('\r\n');
      final normalized = current
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
      final hasTrailingNewline = normalized.endsWith('\n');
      final rawRows = normalized.isEmpty ? <String>[] : normalized.split('\n');
      if (hasTrailingNewline && rawRows.isNotEmpty) {
        rawRows.removeLast();
      }
      final effectiveEnd = endLine ?? startLine;
      if (effectiveEnd < startLine) {
        throw const FormatException('endLine 不能小于 startLine');
      }
      if (startLine > rawRows.length + 1) {
        throw FormatException('startLine 超出文件总行数（共 ${rawRows.length} 行）');
      }
      final startIdx = (startLine - 1).clamp(0, rawRows.length);
      final endIdx = effectiveEnd.clamp(startIdx, rawRows.length);
      final replacementLines = replacement.isEmpty
          ? <String>[]
          : replacement
                .replaceAll('\r\n', '\n')
                .replaceAll('\r', '\n')
                .split('\n');
      rawRows.replaceRange(startIdx, endIdx, replacementLines);
      final joined = rawRows.join('\n');
      final restored = hasTrailingNewline && joined.isNotEmpty
          ? '$joined\n'
          : joined;
      nextText = usesCrlf ? restored.replaceAll('\n', '\r\n') : restored;
      mode = 'lineRange';
    } else if (content != null) {
      if (content.contains('\x00')) {
        throw const FormatException('文件内容不能包含空字符');
      }
      nextText = content;
      mode = 'overwrite';
    } else {
      throw const FormatException(
        'replace 需要提供 content、oldText+newText 或 startLine',
      );
    }
    final result = await _overwriteTextDir(dir, info, nextText);
    return {...result, 'mode': mode};
  });

  @override
  Future<String?> exportFile(String id) async {
    final target = await _lockedFor(id, () async {
      final dir = await _directory(id);
      final info = await _info(dir);
      final original = _original(dir);
      if (!await original.exists()) {
        throw const FormatException('原件缺失，无法下载；请先重新关联原件');
      }
      return (path: original.path, name: info['name'] as String? ?? 'file.txt');
    });
    return createPlatformFileExportPort().saveFilePath(
      target.path,
      target.name,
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
      if (sample.isEmpty) return 'binary';
      if (sample.length >= 2 &&
          ((sample[0] == 0xFF && sample[1] == 0xFE) ||
              (sample[0] == 0xFE && sample[1] == 0xFF))) {
        return 'text';
      }
      if (sample.contains(0)) return 'binary';
      // 截断在多字节 UTF-8 字符中间时去掉末尾最多 3 个续字节避免误判。
      var end = sample.length;
      if (sample.length == 8 * 1024) {
        var back = 0;
        while (back < 3 && end > 0 && (sample[end - 1] & 0xC0) == 0x80) {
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
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final info = <String, Object?>{
        'fileId': id,
        'name': safeName,
        'version': version,
        'bytes': size,
        'extension': type,
        'kind': kind,
        'position': 0,
        'format': 2,
        'createdAt': nowIso,
        'updatedAt': nowIso,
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
      } else if (kind == 'text' && size <= _eagerTextScanMaxBytes) {
        try {
          final scanner = await _scanTextFile(
            original,
            isCode: isPlanningCodeFile(kind, type, safeName),
            token: CancellationToken(),
          );
          info['writable'] = true;
          info['indexVersion'] = _textIndexVersion;
          info['characters'] = scanner.characters;
          info['lines'] = scanner.lines;
          info['outline'] = scanner.outline;
          if (scanner.outlineTruncated) info['outlineTruncated'] = true;
        } on FormatException {
          info['kind'] = 'binary';
        }
      } else if (kind == 'text') {
        info['writable'] = true;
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

  // 只缓存一份有界的目录，过大时流式统计总数并仅保留所需页。
  ({String key, List<Map<String, Object?>> entries})? _outlineCache;

  @override
  Future<Map<String, Object?>> outline(
    String id, {
    int offset = 0,
    int limit = 30,
    int? maxResultBytes,
    CancellationToken? token,
  }) => _lockedFor(id, () async {
    if (offset < 0 || limit < 1 || limit > 50) {
      throw const FormatException('目录 offset 从 0 开始，limit 为 1 到 50');
    }
    final active = token ?? CancellationToken();
    active.throwIfCancelled();
    final dir = await _directory(id);
    await _ensureTextIndex(dir, await _info(dir), active);
    final info = await _info(dir);
    final base = _textBaseInfo(info);
    final key = jsonEncode([
      dir.path,
      info['version'],
      info['indexVersion'],
      info['name'],
    ]);
    final cached = _outlineCache;
    final page = <Map<String, Object?>>[];
    var total = 0;
    void collect(Map<String, Object?> entry) {
      if (total >= offset && page.length < limit) page.add(entry);
      total++;
    }

    if (info['outlineTruncated'] != true) {
      for (final item in info['outline'] as List? ?? const []) {
        collect(Map<String, Object?>.from(item as Map));
      }
    } else if (cached != null && cached.key == key && info['version'] != null) {
      total = cached.entries.length;
      page.addAll(cached.entries.skip(offset).take(limit));
    } else {
      final name = info['name'] as String;
      final kind = info['kind'] as String? ?? _inferKindFromName(name);
      final file = kind == 'text' && await _original(dir).exists()
          ? _original(dir)
          : _extractedText(dir);
      if (!await file.exists()) {
        throw const FormatException('目录预览不完整，需要原件重建完整目录');
      }
      const maxCached = 16384;
      final entries = <Map<String, Object?>>[];
      await _scanTextFile(
        file,
        isCode: isPlanningCodeFile(
          kind,
          info['extension'] as String? ?? _extension(name),
          name,
        ),
        token: active,
        onHeading: (entry) {
          collect(entry);
          if (entries.length < maxCached) entries.add(Map.unmodifiable(entry));
        },
      );
      if (total <= maxCached) _outlineCache = (key: key, entries: entries);
    }
    final budget =
        (maxResultBytes ?? ToolOutput.maxTextBytes) -
        utf8.encode(jsonEncode(base)).length -
        256;
    var used = 0;
    final items = <Map<String, Object?>>[];
    for (final entry in page) {
      used += utf8.encode(jsonEncode(entry)).length + 1;
      if (used > budget) break;
      items.add(Map.of(entry));
    }
    if (page.isNotEmpty && items.isEmpty) {
      throw const FormatException('目录回执预算不足以返回一项');
    }
    final next = offset + items.length;
    final hasPageCount = info['pages'] != null;
    return {
      ...base,
      'status': 'ok',
      'offset': offset,
      'total': total,
      'returned': items.length,
      'items': items,
      'hasMore': next < total,
      if (hasPageCount) 'outlineAvailable': total > 0,
      if (hasPageCount && total == 0)
        'message': '该文档无内嵌目录书签（不影响正文阅读），请使用 library(method="get", scope="read", fileId=..., page=1..N) 按页读取',
      if (next < total) 'nextOffset': next,
    };
  });

  /// 纯文本/代码直接扫描原件；Office/EPUB 将连续正文提取至 extracted.txt；分页资料和二进制文件不处理。
  Future<void> _ensureTextIndex(
    Directory dir,
    Map<String, Object?> info,
    CancellationToken token,
  ) async {
    final name = info['name'] as String;
    final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
    if (info['pages'] != null || !_textKinds.contains(kind)) return;
    final readyFile = kind == 'text' ? _original(dir) : _extractedText(dir);
    if (info['indexVersion'] == _textIndexVersion && await readyFile.exists()) {
      return;
    }
    // 没有原件时保留已有 extracted.txt 或旧版 text.jsonl 做兼容读取；缺内容由 read 明确报错。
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
          if (keyPart.startsWith('dv_') &&
              !keyPart.startsWith('dv_${versionTag}_')) {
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
      'writable': kind == 'text',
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

  bool _matchesCategory(String? kind, String category) => switch (category) {
    'all' || '' => true,
    'document' =>
      kind == 'pdf' || kind == 'office_docx' || kind == 'ebook_epub',
    'sheetOrSlide' => kind == 'office_xlsx' || kind == 'office_pptx',
    'text' => kind == 'text',
    'image' => kind == 'image',
    'other' =>
      kind == null ||
          kind == 'binary' ||
          (kind != 'pdf' &&
              kind != 'office_docx' &&
              kind != 'ebook_epub' &&
              kind != 'office_xlsx' &&
              kind != 'office_pptx' &&
              kind != 'text' &&
              kind != 'image'),
    _ => true,
  };

  @override
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
    String? category,
    String? sort,
  }) => _locked(() async {
    if (offset < 0) throw const FormatException('分页位置无效');
    final pageSize = limit.clamp(1, 50);
    final needle = query?.trim().toLowerCase() ?? '';
    final normalizedCategory = category?.trim() ?? 'all';
    final normalizedSort = sort?.trim() ?? 'updated_desc';
    final dirs = await _directories();
    final matched = <({Map<String, Object?> info, int sortTime})>[];
    var totalBytes = 0;
    for (final dir in dirs) {
      final info = await _info(dir)
        ..remove('outline')
        ..remove('references');
      final name = info['name'] as String? ?? '';
      final kind = (info['kind'] as String?) ?? _inferKindFromName(name);
      final ext = (info['extension'] as String?) ?? _extension(name);
      final bytes = (info['bytes'] as int?) ?? 0;
      totalBytes += bytes;
      if (!_matchesCategory(kind, normalizedCategory)) continue;
      if (needle.isNotEmpty &&
          !name.toLowerCase().contains(needle) &&
          !ext.toLowerCase().contains(needle) &&
          !kind.toLowerCase().contains(needle)) {
        continue;
      }
      info['kind'] = kind;
      info['extension'] = ext;
      info['originalAvailable'] = await _original(dir).exists();
      final rawTime =
          (info['updatedAt'] as String?) ?? (info['createdAt'] as String?);
      var sortTime = rawTime == null
          ? 0
          : (DateTime.tryParse(rawTime)?.millisecondsSinceEpoch ?? 0);
      if (sortTime == 0) {
        try {
          sortTime = (await File('${dir.path}/info.json').stat())
              .modified
              .millisecondsSinceEpoch;
        } catch (_) {}
      }
      matched.add((info: info, sortTime: sortTime));
    }
    switch (normalizedSort) {
      case 'name_asc':
        matched.sort(
          (a, b) => (a.info['name'] as String? ?? '')
              .toLowerCase()
              .compareTo((b.info['name'] as String? ?? '').toLowerCase()),
        );
      case 'size_desc':
        matched.sort((a, b) {
          final cmp = ((b.info['bytes'] as int?) ?? 0).compareTo(
            (a.info['bytes'] as int?) ?? 0,
          );
          if (cmp != 0) return cmp;
          return b.sortTime.compareTo(a.sortTime);
        });
      default:
        matched.sort((a, b) {
          final cmp = b.sortTime.compareTo(a.sortTime);
          if (cmp != 0) return cmp;
          return (a.info['name'] as String? ?? '')
              .toLowerCase()
              .compareTo((b.info['name'] as String? ?? '').toLowerCase());
        });
    }
    final page = matched
        .skip(offset)
        .take(pageSize)
        .map((entry) => entry.info)
        .toList();
    return {
      'files': page,
      'total': matched.length,
      'totalBytes': totalBytes,
      if (offset + pageSize < matched.length) 'nextOffset': offset + pageSize,
    };
  });

  @override
  Future<Map<String, Object?>> renameFile(String id, String name) =>
      _lockedFor(id, () async {
        final safeName = _validFileName(name);
        final dir = await _directory(id);
        final info = await _info(dir);
        final ext = _extension(safeName);
        final priorKind = info['kind'] as String? ?? 'binary';
        final inferred = _inferKindFromName(safeName);
        final nextKind = priorKind == 'text' || priorKind == 'binary'
            ? (inferred == 'binary' ? priorKind : inferred)
            : priorKind;
        final updated = <String, Object?>{
          ...info,
          'name': safeName,
          'extension': ext,
          'kind': nextKind,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
        await _saveInfo(dir, updated);
        return {
          ...updated,
          'originalAvailable': await _original(dir).exists(),
        };
      });

  @override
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
  }) => _lockedFor(id, () async {
    final activeToken = token ?? CancellationToken();
    final dir = await _directory(id);
    var info = await _info(dir);
    final rawQuery = query?.trim() ?? '';
    final needle = rawQuery.toLowerCase();
    final totalPages = info['pages'] as int?;
    if (offset < 0) throw const FormatException('阅读偏移无效');
    if (startLine != null && startLine < 1) {
      throw const FormatException('startLine 必须大于或等于 1');
    }
    if (endLine != null && endLine < 1) {
      throw const FormatException('endLine 必须大于或等于 1');
    }
    if (startLine != null && endLine != null && endLine < startLine) {
      throw const FormatException('endLine 不能小于 startLine');
    }
    if (startChar != null && startChar < 0) {
      throw const FormatException('startChar 不能为负数');
    }
    if (page != null) {
      if (totalPages == null) {
        throw const FormatException(
          '纯文本/代码文件按连续正文存储不分页，请使用 startLine/endLine、startChar/maxChars 或 query 读取',
        );
      }
      if (page < 1 || page > totalPages) {
        throw FormatException('页码应为 1 至 $totalPages');
      }
      if (offset != 0 && offset != page - 1) {
        throw const FormatException('请只传 page（1-based 页码）或 offset（0-based），勿同时传冲突值');
      }
    }
    if (totalPages != null) {
      final effectiveOffset = page != null ? page - 1 : offset;
      if (effectiveOffset >= totalPages) {
        throw FormatException('页码应为 1 至 $totalPages');
      }
      if (needle.isEmpty) {
        final result = await _process(
          dir,
          info,
          effectiveOffset + 1,
          PlanningPageMethod.automatic,
          activeToken,
        );
        await _recordReadPage(dir, effectiveOffset + 1);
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
      for (final page in pages.where((n) => n > effectiveOffset)) {
        activeToken.throwIfCancelled();
        for (final method in [
          PlanningPageMethod.vision,
          PlanningPageMethod.ocr,
          PlanningPageMethod.text,
        ]) {
          final candidates = await _findCachedFilesForPage(
            dir,
            method,
            page,
            vTag,
          );
          for (final cached in candidates) {
            final result = await _readJson(cached);
            if (result['version'] != null &&
                result['version'] != info['version']) {
              continue;
            }
            if ((result['text'] as String? ?? '').toLowerCase().contains(
              needle,
            )) {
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

    if (kind == 'binary' || !_textKinds.contains(kind)) {
      return binaryFallback();
    }

    await _ensureTextIndex(dir, info, activeToken);
    info = await _info(dir);
    final currentKind = (info['kind'] as String?) ?? kind;
    if (currentKind == 'binary') return binaryFallback();

    final originalFile = _original(dir);
    final extractedFile = _extractedText(dir);
    final textFile = currentKind == 'text'
        ? (await originalFile.exists() ? originalFile : extractedFile)
        : extractedFile;
    if (await textFile.exists() && info['indexVersion'] == _textIndexVersion) {
      final key = jsonEncode([
        dir.path,
        info['version'],
        info['name'],
        offset,
        rawQuery,
        startLine,
        endLine,
        startChar,
        maxChars,
        maxResultBytes,
        limit,
      ]);
      final cached = _lastRead;
      activeToken.throwIfCancelled();
      if (info['version'] != null &&
          cached != null &&
          cached.key == key &&
          cached.age.elapsed < const Duration(seconds: 30)) {
        return (jsonDecode(cached.json) as Map).cast<String, Object?>();
      }
      final result = await _readContinuousText(
        textFile: textFile,
        info: info,
        offset: offset,
        needle: needle,
        rawQuery: rawQuery,
        startLine: startLine,
        endLine: endLine,
        startChar: startChar,
        maxChars: maxChars,
        maxResultBytes: maxResultBytes,
        limit: limit,
        token: activeToken,
      );
      if (info['version'] != null) {
        _lastRead = (
          key: key,
          json: jsonEncode(result),
          age: Stopwatch()..start(),
        );
      }
      return result;
    }
    if (await _index(dir).exists()) {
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
    throw const FormatException('原件缺失，请重新关联同版本文件后处理该资料');
  });

  Map<String, Object?> _textBaseInfo(Map<String, Object?> info) => {
    'fileId': info['fileId'],
    'name': info['name'],
    'version': info['version'],
    'kind': info['kind'],
    'extension': info['extension'],
    'writable': info['kind'] == 'text',
    if (info['characters'] is int) 'totalChars': info['characters'],
    if (info['lines'] is int) 'totalLines': info['lines'],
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

  Future<Map<String, Object?>> _readContinuousText({
    required File textFile,
    required Map<String, Object?> info,
    required int offset,
    required String needle,
    required String rawQuery,
    required int? startLine,
    required int? endLine,
    required int? startChar,
    required int? maxChars,
    required int? maxResultBytes,
    required int? limit,
    required CancellationToken token,
  }) async {
    final base = _textBaseInfo(info);
    if (needle.isNotEmpty) {
      final terms = _queryTerms(needle);
      if (terms.isNotEmpty) {
        return _searchContinuousText(
          textFile: textFile,
          info: info,
          base: base,
          offset: offset,
          limit: (limit ?? _defaultSearchLimit).clamp(1, _maxSearchLimit),
          terms: terms,
          rawQuery: rawQuery,
          maxResultBytes: maxResultBytes,
          token: token,
        );
      }
    }
    final effectiveMaxChars = (maxChars ?? _defaultReadMaxChars).clamp(
      _minReadMaxChars,
      _maxReadMaxChars,
    );
    final textBudget =
        math.min(_maxReadResultBytes, maxResultBytes ?? _maxReadResultBytes) -
        utf8.encode(jsonEncode(base)).length -
        512;
    if (textBudget < 8) throw const FormatException('回执预算不足以返回正文');
    if (startChar == null && (startLine != null || endLine != null)) {
      return _readLineRange(
        textFile: textFile,
        info: info,
        base: base,
        startLine: startLine ?? 1,
        endLine: endLine,
        maxChars: effectiveMaxChars,
        budgetBytes: textBudget,
        token: token,
      );
    }
    final resolvedStartChar = startChar ?? offset * effectiveMaxChars;
    return _readCharRange(
      textFile: textFile,
      info: info,
      base: base,
      startChar: resolvedStartChar,
      maxChars: effectiveMaxChars,
      offset: offset,
      budgetBytes: textBudget,
      token: token,
    );
  }

  Stream<String> _streamLines(File file) =>
      _openTextStream(file).transform(const LineSplitter());

  Stream<String> _openTextStream(File file) async* {
    final head = await _readHeadBytes(file, 4);
    final isUtf16Le = head.length >= 2 && head[0] == 0xFF && head[1] == 0xFE;
    final isUtf16Be = head.length >= 2 && head[0] == 0xFE && head[1] == 0xFF;
    if (!isUtf16Le && !isUtf16Be) {
      var first = true;
      await for (final chunk in file.openRead().transform(utf8.decoder)) {
        if (first && chunk.isNotEmpty && chunk.codeUnitAt(0) == 0xFEFF) {
          yield chunk.substring(1);
        } else {
          yield chunk;
        }
        first = false;
      }
      return;
    }
    var skippedBom = false;
    int? carryByte;
    int? pendingHighSurrogate;
    await for (final raw in file.openRead()) {
      var start = 0;
      if (!skippedBom) {
        if (raw.length < 2) continue;
        start = 2;
        skippedBom = true;
      }
      final units = <int>[];
      var i = start;
      if (carryByte != null && i < raw.length) {
        final unit = isUtf16Le
            ? (carryByte | (raw[i] << 8))
            : ((carryByte << 8) | raw[i]);
        carryByte = null;
        i++;
        if (pendingHighSurrogate != null) {
          units.add(pendingHighSurrogate);
          pendingHighSurrogate = null;
        }
        units.add(unit);
      }
      while (i + 1 < raw.length) {
        final unit = isUtf16Le
            ? (raw[i] | (raw[i + 1] << 8))
            : ((raw[i] << 8) | raw[i + 1]);
        i += 2;
        units.add(unit);
      }
      if (i < raw.length) carryByte = raw[i];
      if (units.isEmpty) continue;
      if (pendingHighSurrogate != null) {
        units.insert(0, pendingHighSurrogate);
        pendingHighSurrogate = null;
      }
      final last = units.last;
      if (last >= 0xD800 && last <= 0xDBFF) {
        pendingHighSurrogate = units.removeLast();
      }
      if (units.isNotEmpty) {
        yield String.fromCharCodes(units);
      }
    }
    if (pendingHighSurrogate != null) {
      yield String.fromCharCode(pendingHighSurrogate);
    }
  }

  /// Office 提取器会在最后段落末尾补换行；非纯文本读取不交付该尾部换行。
  Future<bool> _endsWithLineBreak(File file) async {
    final handle = await file.open();
    try {
      final length = await handle.length();
      if (length == 0) return false;
      await handle.setPosition(length - 1);
      final last = await handle.readByte();
      return last == 0x0A || last == 0x0D;
    } finally {
      await handle.close();
    }
  }

  Future<Map<String, Object?>> _readLineRange({
    required File textFile,
    required Map<String, Object?> info,
    required Map<String, Object?> base,
    required int startLine,
    required int? endLine,
    required int maxChars,
    required int budgetBytes,
    required CancellationToken token,
  }) async {
    final totalLines = info['lines'] as int? ?? 0;
    if (totalLines == 0) {
      return {
        ...base,
        'text': '',
        'startLine': 0,
        'endLine': 0,
        'charStart': 0,
        'charEnd': 0,
        'hasMore': false,
        'message': '该资料没有可读正文',
      };
    }
    if (startLine > totalLines) {
      return {
        ...base,
        'found': false,
        'startLine': startLine,
        'hasMore': false,
        'message': 'startLine 超出总行数（共 $totalLines 行）',
      };
    }
    final buffer = StringBuffer();
    var lineNo = 0;
    var charCursor = 0;
    var charStart = 0;
    var charEnd = 0;
    var collectedStart = 0;
    var collectedEnd = 0;
    var escapedBytes = 0;
    var collectedChars = 0;
    var truncatedByBudget = false;
    var midLineTruncated = false;
    var hasMore = false;
    await for (final rawLine in _streamLines(textFile)) {
      token.throwIfCancelled();
      lineNo++;
      final line = lineNo == 1 && rawLine.startsWith('\uFEFF')
          ? rawLine.substring(1)
          : rawLine;
      final lineRunes = line.runes.length;
      if (lineNo < startLine) {
        charCursor += lineRunes + 1;
        continue;
      }
      if (endLine != null && lineNo > endLine) {
        hasMore = true;
        break;
      }
      final sepCost = collectedStart == 0 ? 0 : 2;
      final lineEscaped = _jsonEscapedBytes(line);
      if (collectedStart > 0 &&
          (collectedChars + 1 + lineRunes > maxChars ||
              escapedBytes + sepCost + lineEscaped > budgetBytes)) {
        truncatedByBudget = true;
        hasMore = true;
        break;
      }
      if (collectedStart == 0) {
        collectedStart = lineNo;
        charStart = charCursor;
        if (lineRunes > maxChars || lineEscaped > budgetBytes) {
          final slice = _takePrefixWithinBudget(line, maxChars, budgetBytes);
          buffer.write(slice.text);
          collectedChars = slice.runes;
          charEnd = charStart + slice.runes;
          collectedEnd = lineNo;
          truncatedByBudget = true;
          midLineTruncated = true;
          hasMore = true;
          break;
        }
      } else {
        buffer.write('\n');
        collectedChars += 1;
        escapedBytes += 2;
      }
      buffer.write(line);
      collectedChars += lineRunes;
      escapedBytes += lineEscaped;
      collectedEnd = lineNo;
      charEnd = charCursor + lineRunes;
      charCursor += lineRunes + 1;
    }
    if (!hasMore && collectedEnd < totalLines) hasMore = true;
    final nextStartLine = hasMore && !midLineTruncated
        ? collectedEnd + 1
        : null;
    final nextStartChar = hasMore ? charEnd : null;
    return {
      ...base,
      'text': buffer.toString(),
      'startLine': collectedStart,
      'endLine': collectedEnd,
      'charStart': charStart,
      'charEnd': charEnd,
      'hasMore': hasMore,
      if (truncatedByBudget) 'truncatedByBudget': true,
      'nextStartLine': ?nextStartLine,
      'nextStartChar': ?nextStartChar,
    };
  }

  Future<Map<String, Object?>> _readCharRange({
    required File textFile,
    required Map<String, Object?> info,
    required Map<String, Object?> base,
    required int startChar,
    required int maxChars,
    required int offset,
    required int budgetBytes,
    required CancellationToken token,
  }) async {
    final totalChars = info['characters'] as int? ?? 0;
    final totalLines = info['lines'] as int? ?? 0;
    if (totalChars == 0 && totalLines == 0) {
      return {
        ...base,
        'text': '',
        'startLine': 0,
        'endLine': 0,
        'charStart': 0,
        'charEnd': 0,
        'hasMore': false,
        'offset': offset,
        'message': '该资料没有可读正文',
      };
    }
    if (startChar >= totalChars) {
      return {
        ...base,
        'found': false,
        'charStart': startChar,
        'offset': offset,
        'hasMore': false,
        'message': 'startChar 超出文件总字数（共 $totalChars 字）',
      };
    }
    final kind = info['kind'] as String?;
    // 非纯文本提取结果末尾的换行由提取器补出，不计入可交付正文。
    final effectiveTotal = kind != 'text' && await _endsWithLineBreak(textFile)
        ? totalChars - 1
        : totalChars;
    if (startChar >= effectiveTotal) {
      return {
        ...base,
        'found': false,
        'charStart': startChar,
        'offset': offset,
        'hasMore': false,
        'message': 'startChar 已到达正文末尾（可读正文共 $effectiveTotal 字）',
      };
    }
    // 字符游标按规范化换行后的 Unicode 码点计数，分页边界也不能丢换行。
    final buffer = StringBuffer();
    var cursor = 0;
    var lineNo = 0;
    var firstLine = 0;
    var lastLine = 0;
    var count = 0;
    var bytes = 0;
    await for (final raw in _streamLines(textFile)) {
      token.throwIfCancelled();
      lineNo++;
      final line = lineNo == 1 && raw.startsWith('\uFEFF')
          ? raw.substring(1)
          : raw;
      final end = cursor + line.runes.length;
      // Office 提取器为最后一个段落补换行，保持既有正文视图。
      final next = end < totalChars && (lineNo < totalLines || kind == 'text')
          ? end + 1
          : end;
      if (next <= startChar) {
        cursor = next;
        continue;
      }
      final skip = math.max(0, startChar - cursor);
      final tail = skip == 0
          ? line
          : String.fromCharCodes(line.runes.skip(skip));
      final slice = _takePrefixWithinBudget(
        tail,
        maxChars - count,
        budgetBytes - bytes,
      );
      if (firstLine == 0) firstLine = lineNo;
      if (slice.runes > 0) lastLine = lineNo;
      buffer.write(slice.text);
      count += slice.runes;
      bytes += slice.escapedBytes;
      if (slice.text.length < tail.length) break;
      if (next > end) {
        if (count >= maxChars || bytes + 2 > budgetBytes) break;
        buffer.write('\n');
        count++;
        bytes += 2;
        lastLine = lineNo;
      }
      cursor = next;
      if (count >= maxChars || bytes >= budgetBytes) break;
    }
    if (count == 0) throw const FormatException('正文读取未取得进展，请检查文件版本和回执预算');
    final deliveredEnd = startChar + count;
    final hasMore = deliveredEnd < effectiveTotal;
    return {
      ...base,
      'text': buffer.toString(),
      'startLine': firstLine,
      'endLine': lastLine,
      'charStart': startChar,
      'charEnd': deliveredEnd,
      'hasMore': hasMore,
      'offset': offset,
      if (hasMore && deliveredEnd == (offset + 1) * maxChars)
        'nextOffset': offset + 1,
      if (hasMore) 'nextStartChar': deliveredEnd,
      if (hasMore) 'truncatedByBudget': true,
    };
  }

  ({String text, int runes, int escapedBytes}) _takePrefixWithinBudget(
    String line,
    int maxChars,
    int budgetBytes,
  ) {
    var cursor = 0;
    var runes = 0;
    var bytes = 0;
    var lastSentenceEnd = -1;
    var lastSentenceRunes = 0;
    var lastSentenceBytes = 0;
    while (cursor < line.length && runes < maxChars) {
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
      if (bytes + cost > budgetBytes) break;
      bytes += cost;
      runes++;
      cursor += width;
      if (_isSentenceEnd(rune)) {
        lastSentenceEnd = cursor;
        lastSentenceRunes = runes;
        lastSentenceBytes = bytes;
      }
    }
    if (cursor < line.length &&
        lastSentenceEnd > cursor ~/ 2 &&
        lastSentenceRunes > 0) {
      cursor = lastSentenceEnd;
      runes = lastSentenceRunes;
      bytes = lastSentenceBytes;
    }
    return (text: line.substring(0, cursor), runes: runes, escapedBytes: bytes);
  }

  /// 连续全文多关键词检索：
  /// 优先返回命中全部关键词的条目；若无全命中，按 matchedTerms 数量降序 -> 出现次数降序 -> 行号升序返回。
  Future<Map<String, Object?>> _searchContinuousText({
    required File textFile,
    required Map<String, Object?> info,
    required Map<String, Object?> base,
    required int offset,
    required int limit,
    required List<String> terms,
    required String rawQuery,
    required int? maxResultBytes,
    required CancellationToken token,
  }) async {
    final allCandidates = <_SearchCandidate>[];
    final partialBuckets = <int, List<_SearchCandidate>>{};
    var allTotal = 0;
    var partialTotal = 0;
    const perBucketCap = 500;
    var lineNo = 0;
    var charCursor = 0;
    String? prevRaw;
    String? prevLower;
    var prevLineNo = 0;
    var prevCharStart = 0;

    await for (final rawLine in _streamLines(textFile)) {
      token.throwIfCancelled();
      lineNo++;
      final line = lineNo == 1 && rawLine.startsWith('\uFEFF')
          ? rawLine.substring(1)
          : rawLine;
      final lower = line.toLowerCase();
      final match = _matchLineTerms(lower, terms);
      if (match.matchedTerms.isNotEmpty) {
        final isAll = match.matchedTerms.length == terms.length;
        if (isAll) {
          allTotal++;
          if (allCandidates.length < _maxSearchCandidates) {
            allCandidates.add(
              _SearchCandidate(
                line: lineNo,
                charOffset: charCursor + match.anchor,
                excerpt: _searchExcerpt(line, match.anchor, match.anchorLength),
                matchedTerms: match.matchedTerms,
                occurrences: match.occurrences,
              ),
            );
          }
        } else {
          // 同时检测「上一行 + \n + 当前行」跨行联合命中，保留真实换行避免伪拼词。
          if (prevRaw != null && prevLower != null && terms.length > 1) {
            final joinedLower = '$prevLower\n$lower';
            final crossMatch = _matchLineTerms(joinedLower, terms);
            if (crossMatch.matchedTerms.length == terms.length &&
                !allCandidates.any((c) => c.line == prevLineNo)) {
              allTotal++;
              if (allCandidates.length < _maxSearchCandidates) {
                final joinedRaw = '$prevRaw\n$line';
                allCandidates.add(
                  _SearchCandidate(
                    line: prevLineNo,
                    charOffset: prevCharStart + crossMatch.anchor,
                    excerpt: _searchExcerpt(
                      joinedRaw,
                      crossMatch.anchor,
                      crossMatch.anchorLength,
                    ),
                    matchedTerms: crossMatch.matchedTerms,
                    occurrences: crossMatch.occurrences,
                  ),
                );
              }
            }
          }
          partialTotal++;
          final bucket = partialBuckets.putIfAbsent(
            match.matchedTerms.length,
            () => <_SearchCandidate>[],
          );
          if (bucket.length < perBucketCap) {
            bucket.add(
              _SearchCandidate(
                line: lineNo,
                charOffset: charCursor + match.anchor,
                excerpt: _searchExcerpt(line, match.anchor, match.anchorLength),
                matchedTerms: match.matchedTerms,
                occurrences: match.occurrences,
              ),
            );
          }
        }
      }
      final lineRunesList = line.runes.toList(growable: false);
      final keepRunes = lineRunesList.length <= 320
          ? lineRunesList.length
          : 320;
      prevRaw = keepRunes == lineRunesList.length
          ? line
          : String.fromCharCodes(
              lineRunesList.sublist(lineRunesList.length - keepRunes),
            );
      prevLower = prevRaw.toLowerCase();
      prevLineNo = lineNo;
      prevCharStart = charCursor + (lineRunesList.length - keepRunes);
      charCursor += lineRunesList.length + 1;
    }

    final useAll = allTotal > 0;
    final List<_SearchCandidate> ranked;
    if (useAll) {
      ranked = allCandidates;
    } else {
      ranked = <_SearchCandidate>[];
      final counts = partialBuckets.keys.toList()
        ..sort((a, b) => b.compareTo(a));
      for (final count in counts) {
        final bucket = partialBuckets[count]!
          ..sort((a, b) {
            final occDiff = b.occurrences.compareTo(a.occurrences);
            if (occDiff != 0) return occDiff;
            return a.line.compareTo(b.line);
          });
        ranked.addAll(bucket);
      }
    }
    final totalMatches = useAll ? allTotal : partialTotal;
    final slice = ranked.skip(offset).take(limit).toList();
    final matches = <Map<String, Object?>>[
      for (final hit in slice)
        {
          'line': hit.line,
          'charOffset': hit.charOffset,
          'excerpt': hit.excerpt,
          'matchedTerms': hit.matchedTerms,
          'occurrences': hit.occurrences,
        },
    ];
    final nextOffset = offset + matches.length;
    final hasMore = nextOffset < ranked.length || totalMatches > ranked.length;
    final response = <String, Object?>{
      ...base,
      'found': totalMatches > 0,
      'matchMode': useAll ? 'all' : 'partial',
      'query': _truncateRunes(rawQuery, 200),
      'terms': [for (final term in terms) _truncateRunes(term, 80)],
      'totalMatches': totalMatches,
      'offset': offset,
      'matches': matches,
      'hasMore': hasMore,
      if (hasMore && nextOffset < ranked.length) 'nextOffset': nextOffset,
      if (totalMatches == 0)
        'message': '未找到匹配内容，可更换关键词（多个关键词用空格分隔），或指定 startLine/maxChars 阅读',
    };
    return _fitToolResult(
      response,
      maxBytes: math.max(
        0,
        math.min(
              _maxSearchResultBytes,
              maxResultBytes ?? _maxSearchResultBytes,
            ) -
            1024,
      ),
    );
  }

  ({List<String> matchedTerms, int occurrences, int anchor, int anchorLength})
  _matchLineTerms(String lower, List<String> terms) {
    final matchedTerms = <String>[];
    var occurrences = 0;
    var anchor = 0;
    var anchorLength = 0;
    var hasAnchor = false;
    for (final term in terms) {
      var found = false;
      var from = 0;
      while (true) {
        final pos = lower.indexOf(term, from);
        if (pos < 0) break;
        if (!hasAnchor || pos < anchor) {
          anchor = pos;
          anchorLength = term.length;
          hasAnchor = true;
        }
        found = true;
        occurrences++;
        from = pos + 1;
      }
      if (found) matchedTerms.add(term);
    }
    return (
      matchedTerms: matchedTerms,
      occurrences: occurrences,
      anchor: anchor,
      anchorLength: anchorLength,
    );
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

  String _searchExcerpt(String text, int anchor, int termLength) {
    final start = math.max(0, anchor - _searchExcerptRadius);
    final end = math.min(
      text.length,
      anchor + termLength + _searchExcerptRadius,
    );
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

  /// 保证检索结果作为工具返回时不会被字节边界意外裁剪。
  Map<String, Object?> _fitToolResult(
    Map<String, Object?> response, {
    required int maxBytes,
  }) {
    int encodedSize() => utf8.encode(jsonEncode(response)).length;
    if (encodedSize() <= maxBytes) return response;
    final baseOffset = response['offset'] as int? ?? 0;
    final matches = response['matches'];
    if (matches is List<Map<String, Object?>>) {
      for (final hit in matches.reversed) {
        final excerpt = hit['excerpt'];
        if (excerpt is String && excerpt.runes.length > 80) {
          hit['excerpt'] = String.fromCharCodes(excerpt.runes.take(80));
          if (encodedSize() <= maxBytes) break;
        }
      }
      while (matches.length > 1 && encodedSize() > maxBytes) {
        matches.removeLast();
      }
      if (matches.isNotEmpty && encodedSize() > maxBytes) {
        for (final hit in matches) {
          hit['excerpt'] = String.fromCharCodes(
            (hit['excerpt'] as String? ?? '').runes.take(40),
          );
        }
      }
      while (matches.isNotEmpty && encodedSize() > maxBytes) {
        matches.removeLast();
      }
      final total = response['totalMatches'];
      if (total is int && baseOffset + matches.length < total) {
        response['hasMore'] = true;
        if (matches.isNotEmpty) {
          response['nextOffset'] = baseOffset + matches.length;
        } else {
          response.remove('nextOffset');
        }
      } else {
        response['hasMore'] = false;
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

  Future<_TextMetadataScanner> _scanTextFile(
    File file, {
    required bool isCode,
    required CancellationToken token,
    void Function(Map<String, Object?>)? onHeading,
  }) async {
    final scanner = _TextMetadataScanner(isCode: isCode, onHeading: onHeading);
    await for (final chunk in _openTextStream(file)) {
      token.throwIfCancelled();
      if (chunk.contains('\x00')) {
        throw const FormatException('文件不是受支持的文本编码');
      }
      scanner.add(chunk);
    }
    scanner.finish();
    return scanner;
  }

  Future<bool> _buildTextIndex(
    Directory dir,
    Map<String, Object?> info,
    String kind,
    CancellationToken token,
  ) async {
    final original = _original(dir);
    if (!await original.exists()) throw const FormatException('原件缺失，请重新关联');
    final name = info['name'] as String? ?? '';
    final ext = (info['extension'] as String?) ?? _extension(name);
    if (kind == 'text') {
      final _TextMetadataScanner scanner;
      try {
        scanner = await _scanTextFile(
          original,
          isCode: isPlanningCodeFile(kind, ext, name),
          token: token,
        );
      } on FormatException {
        await _demoteToBinary(dir, info);
        return false;
      }
      token.throwIfCancelled();
      final legacy = _index(dir);
      if (await legacy.exists()) await legacy.delete();
      await _saveInfo(dir, _indexedInfo(info, scanner, kind: kind, ext: ext));
      return true;
    }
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
      } else {
        text = Stream.value(await _extractEpubText(original));
      }
      final extracted = _extractedText(temp);
      final sink = extracted.openWrite();
      var sinkClosed = false;
      Future<void> closeSink() async {
        if (sinkClosed) return;
        sinkClosed = true;
        await sink.close();
      }

      final scanner = _TextMetadataScanner(isCode: false);
      try {
        await for (final chunk in text) {
          token.throwIfCancelled();
          if (chunk.contains('\x00')) {
            throw const FormatException('文件不是 UTF-8 文本');
          }
          scanner.add(chunk);
          sink.write(chunk);
          await sink.flush();
        }
        scanner.finish();
        await sink.flush();
      } finally {
        await closeSink();
      }
      token.throwIfCancelled();
      await extracted.rename(_extractedText(dir).path);
      final legacy = _index(dir);
      if (await legacy.exists()) await legacy.delete();
      await _saveInfo(dir, _indexedInfo(info, scanner, kind: kind, ext: ext));
      return true;
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  Future<void> _demoteToBinary(Directory dir, Map<String, Object?> info) async {
    final cleaned = Map<String, Object?>.from(info);
    for (final field in _textIndexFields) {
      cleaned.remove(field);
    }
    cleaned['kind'] = 'binary';
    cleaned['writable'] = false;
    final index = _index(dir);
    if (await index.exists()) await index.delete();
    final extracted = _extractedText(dir);
    if (await extracted.exists()) await extracted.delete();
    await _saveInfo(dir, cleaned);
  }

  Map<String, Object?> _indexedInfo(
    Map<String, Object?> info,
    _TextMetadataScanner scanner, {
    required String kind,
    required String ext,
  }) {
    final updated = Map<String, Object?>.from(info);
    for (final field in _textIndexFields) {
      updated.remove(field);
    }
    var position = info['position'] as int? ?? 0;
    if (position < 0) position = 0;
    if (scanner.lines > 0 && position >= scanner.lines) position = 0;
    return {
      ...updated,
      'kind': kind,
      'extension': ext,
      'writable': kind == 'text',
      'position': position,
      'indexVersion': _textIndexVersion,
      'characters': scanner.characters,
      'lines': scanner.lines,
      'outline': scanner.outline,
      if (scanner.outlineTruncated) 'outlineTruncated': true,
    };
  }

  Future<String> _extractXlsxText(File original) {
    final path = original.path;
    const limit = _maxOfficeExpandedBytes;
    const maxChars = _maxOfficeExtractedChars;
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

        final byPath = <String, ArchiveFile>{
          for (final f in archive.files)
            if (f.isFile) f.name.replaceAll('\\', '/'): f,
        };
        final relTargets = <String, String>{};
        final relsEntry = byPath['xl/_rels/workbook.xml.rels'];
        if (relsEntry != null) {
          try {
            final relsDoc = XmlDocument.parse(readEntryText(relsEntry));
            for (final rel in relsDoc.findAllElements(
              'Relationship',
              namespaceUri: '*',
            )) {
              final rid = rel.getAttribute('Id');
              final target = rel.getAttribute('Target');
              if (rid != null && target != null) {
                relTargets[rid] = _normalizeArchivePath('xl', target);
              }
            }
          } catch (_) {}
        }

        final orderedSheets = <({String name, ArchiveFile file})>[];
        final workbookEntry = byPath['xl/workbook.xml'];
        if (workbookEntry != null) {
          try {
            final wbDoc = XmlDocument.parse(readEntryText(workbookEntry));
            for (final sheet in wbDoc.findAllElements(
              'sheet',
              namespaceUri: '*',
            )) {
              final sheetName = sheet.getAttribute('name')?.trim();
              final rid =
                  sheet.getAttribute('r:id') ??
                  sheet.attributes
                      .where((a) => a.name.local == 'id')
                      .map((a) => a.value)
                      .firstOrNull;
              final target = rid == null ? null : relTargets[rid];
              final file = target == null ? null : byPath[target];
              if (file != null) {
                orderedSheets.add((
                  name: sheetName?.isNotEmpty == true
                      ? sheetName!
                      : '工作表 ${orderedSheets.length + 1}',
                  file: file,
                ));
              }
            }
          } catch (_) {}
        }
        if (orderedSheets.isEmpty) {
          final fallback =
              archive.files
                  .where(
                    (f) =>
                        f.isFile &&
                        RegExp(r'^xl/worksheets/sheet\d+\.xml$')
                            .hasMatch(f.name),
                  )
                  .toList()
                ..sort(
                  (a, b) => _trailingNumber(a.name)
                      .compareTo(_trailingNumber(b.name)),
                );
          for (var i = 0; i < fallback.length; i++) {
            orderedSheets.add((name: '工作表 ${i + 1}', file: fallback[i]));
          }
        }

        final out = _BoundedTextOutput(maxChars);
        for (final sheet in orderedSheets) {
          if (out.truncated) break;
          final doc = XmlDocument.parse(readEntryText(sheet.file));
          if (out.isNotEmpty) out.write('\n\n');
          out.writeln('[${sheet.name}]');
          for (final row in doc.findAllElements('row')) {
            if (out.truncated) break;
            final byCol = <int, String>{};
            var maxCol = -1;
            var fallbackCol = 0;
            for (final c in row.findElements('c')) {
              final ref = c.getAttribute('r');
              final col = ref == null ? fallbackCol : _xlsxColumnIndex(ref);
              fallbackCol = col + 1;
              if (col > maxCol) maxCol = col;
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
              if (col >= 0 && col < 1024) {
                byCol[col] = cellValue;
              }
            }
            if (maxCol < 0) continue;
            final boundedMaxCol = maxCol >= 1024 ? 1023 : maxCol;
            final cells = List<String>.generate(
              boundedMaxCol + 1,
              (idx) => byCol[idx] ?? '',
            );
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
    const maxChars = _maxOfficeExtractedChars;
    return Isolate.run(() {
      final input = InputFileStream(path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        var expanded = 0;
        String readEntryText(ArchiveFile entry) {
          if (entry.size < 0 || entry.size > limit - expanded) {
            throw const FormatException('PPTX 展开后超过 64 MiB');
          }
          expanded += entry.size;
          return utf8.decode(entry.content, allowMalformed: true);
        }

        final byPath = <String, ArchiveFile>{
          for (final f in archive.files)
            if (f.isFile) f.name.replaceAll('\\', '/'): f,
        };
        final slides = <ArchiveFile>[];
        final presEntry = byPath['ppt/presentation.xml'];
        final presRelsEntry = byPath['ppt/_rels/presentation.xml.rels'];
        if (presEntry != null && presRelsEntry != null) {
          try {
            final relTargets = <String, String>{};
            final relsDoc = XmlDocument.parse(readEntryText(presRelsEntry));
            for (final rel in relsDoc.findAllElements(
              'Relationship',
              namespaceUri: '*',
            )) {
              final rid = rel.getAttribute('Id');
              final target = rel.getAttribute('Target');
              if (rid != null && target != null) {
                relTargets[rid] = _normalizeArchivePath('ppt', target);
              }
            }
            final presDoc = XmlDocument.parse(readEntryText(presEntry));
            for (final sldId in presDoc.findAllElements(
              'sldId',
              namespaceUri: '*',
            )) {
              final rid =
                  sldId.getAttribute('r:id') ??
                  sldId.attributes
                      .where((a) => a.name.local == 'id')
                      .map((a) => a.value)
                      .firstOrNull;
              final target = rid == null ? null : relTargets[rid];
              final slideFile = target == null ? null : byPath[target];
              if (slideFile != null && !slides.contains(slideFile)) {
                slides.add(slideFile);
              }
            }
          } catch (_) {}
        }
        if (slides.isEmpty) {
          slides.addAll(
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
              ),
          );
        }

        List<String> extractParagraphs(XmlDocument doc) {
          final lines = <String>[];
          for (final p in doc.findAllElements('p', namespaceUri: '*')) {
            final buf = StringBuffer();
            for (final t in p.findAllElements('t', namespaceUri: '*')) {
              buf.write(t.innerText);
            }
            final text = buf.toString().trim();
            if (text.isNotEmpty) lines.add(text);
          }
          return lines;
        }

        final out = _BoundedTextOutput(maxChars);
        for (var i = 0; i < slides.length; i++) {
          if (out.truncated) break;
          final entry = slides[i];
          final slideLines = extractParagraphs(
            XmlDocument.parse(readEntryText(entry)),
          );
          final slideName = entry.name.replaceAll('\\', '/');
          final slash = slideName.lastIndexOf('/');
          final slideDir = slash >= 0 ? slideName.substring(0, slash) : '';
          final slideFileName = slash >= 0
              ? slideName.substring(slash + 1)
              : slideName;
          final noteLines = <String>[];
          final slideRels = byPath['$slideDir/_rels/$slideFileName.rels'];
          if (slideRels != null) {
            try {
              final relsDoc = XmlDocument.parse(readEntryText(slideRels));
              for (final rel in relsDoc.findAllElements(
                'Relationship',
                namespaceUri: '*',
              )) {
                final type = rel.getAttribute('Type') ?? '';
                final target = rel.getAttribute('Target');
                if (target == null || !type.endsWith('/notesSlide')) continue;
                final noteFile = byPath[_normalizeArchivePath(slideDir, target)];
                if (noteFile == null) continue;
                noteLines.addAll(
                  extractParagraphs(XmlDocument.parse(readEntryText(noteFile))),
                );
              }
            } catch (_) {}
          }
          if (slideLines.isNotEmpty || noteLines.isNotEmpty) {
            if (out.isNotEmpty) out.write('\n\n');
            out.writeln('[第 ${i + 1} 页幻灯片]');
            if (slideLines.isNotEmpty) out.write(slideLines.join('\n'));
            if (noteLines.isNotEmpty) {
              if (slideLines.isNotEmpty) out.write('\n');
              out.writeln('【备注】');
              out.write(noteLines.join('\n'));
            }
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
    const maxChars = _maxOfficeExtractedChars;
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
            if (f.isFile) f.name.replaceAll('\\', '/'): f,
        };
        final ordered = <ArchiveFile>[];
        final opfEntry = archive.files
            .where((f) => f.isFile && f.name.toLowerCase().endsWith('.opf'))
            .firstOrNull;
        if (opfEntry != null) {
          try {
            final opfName = opfEntry.name.replaceAll('\\', '/');
            final opfDir = opfName.contains('/')
                ? opfName.substring(0, opfName.lastIndexOf('/'))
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
              final resolved = _normalizeArchivePath(opfDir, href);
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
        final out = _BoundedTextOutput(maxChars);
        for (final entry in ordered) {
          if (out.truncated) break;
          final html = readEntryText(entry)
              .replaceAll(
                RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false),
                '\n',
              )
              .replaceAll(
                RegExp(
                  r'</\s*(p|div|li|h[1-6]|tr|blockquote|section|article)\s*>',
                  caseSensitive: false,
                ),
                '\n',
              );
          final doc = html_parser.parse(html);
          final bodyText = doc.body?.text
              .replaceAll(RegExp(r'[ \t\r]+'), ' ')
              .replaceAll(RegExp(r' *\n *'), '\n')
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
              jsonEncode([
                _parserVersion,
                info['version'],
                visionVersion,
                question,
              ]),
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
    final cached = _ocrStatusCache;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _ocrStatusCacheTtl) {
      return cached.status;
    }
    final PlanningOcrStatus status;
    if (Platform.isAndroid) {
      try {
        final raw = await _ocrChannel.invokeMapMethod<String, Object?>(
          'status',
        );
        if (raw != null) {
          status = (
            available: raw['available'] == true,
            offlineReady: raw['offlineReady'] == true,
            engine: raw['engine'] as String? ?? 'ML Kit 中文文字识别',
            languages: [
              for (final lang in (raw['languages'] as List? ?? const []))
                '$lang',
            ],
            sizeHint: raw['sizeHint'] as String? ?? '已内置（离线可用）',
            note: raw['note'] as String? ?? '识别在本地完成，不上传原页图片',
          );
          _ocrStatusCache = (status: status, fetchedAt: DateTime.now());
          return status;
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
        status = (
          available: true,
          offlineReady: true,
          engine: 'Windows 系统离线 OCR',
          languages: winrt,
          sizeHint: '使用系统内置语言包（无需额外下载）',
          note: '识别在本地完成；可在 Windows 设置 → 时间和语言 中增减语言包',
        );
        _ocrStatusCache = (status: status, fetchedAt: DateTime.now());
        return status;
      }
      final tesseract = await _probeTesseractLanguages();
      if (tesseract.isNotEmpty) {
        status = (
          available: true,
          offlineReady: true,
          engine: 'Tesseract OCR',
          languages: tesseract,
          sizeHint: '使用已安装的本机 Tesseract',
          note: '识别在本地完成，不上传原页图片',
        );
        _ocrStatusCache = (status: status, fetchedAt: DateTime.now());
        return status;
      }
      status = (
        available: false,
        offlineReady: false,
        engine: 'Windows OCR / Tesseract',
        languages: const <String>[],
        sizeHint: '未检测到可用离线语言包',
        note: '请在 Windows 设置 → 时间和语言 中安装中文（简体）OCR 语言包，或安装 Tesseract OCR',
      );
      _ocrStatusCache = (status: status, fetchedAt: DateTime.now());
      return status;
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
      final result = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(seconds: 6));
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
    final cached = _tesseractLangCache;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _ocrStatusCacheTtl) {
      return cached.languages;
    }
    final installed = File(
      '${Platform.environment['ProgramFiles'] ?? 'C:/Program Files'}/Tesseract-OCR/tesseract.exe',
    );
    final executable = await installed.exists()
        ? installed.path
        : 'tesseract.exe';
    try {
      final result = await Process.run(executable, [
        '--list-langs',
      ]).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) {
        _tesseractLangCache = (languages: const [], fetchedAt: DateTime.now());
        return const [];
      }
      final langs = (result.stdout as String)
          .split(RegExp(r'\s+'))
          .where((s) => s == 'chi_sim' || s == 'chi_tra' || s == 'eng')
          .toList();
      _tesseractLangCache = (languages: langs, fetchedAt: DateTime.now());
      return langs;
    } catch (_) {
      _tesseractLangCache = (languages: const [], fetchedAt: DateTime.now());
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
    Future<void> runTargets(PdfDocument? openedDoc) async {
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
    }

    if (isPdf && targets.isNotEmpty) {
      await _pdf(original, runTargets);
    } else {
      await runTargets(null);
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
        return _pageResult(info, page, method, cached, cacheHit: true);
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
      final sep = Platform.pathSeparator;
      final source = await File(
        '${temporary.path}${sep}page.jpg',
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
    // WinRT StorageFile.GetFileFromPathAsync 严格要求使用反斜杠路径。
    final normalizedPath = imagePath.replaceAll('/', '\\');
    final escaped = normalizedPath.replaceAll("'", "''");
    final script =
        '''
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
\$engine = \$null
\$zh = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | Where-Object { \$_.LanguageTag -like 'zh-*' } | Select-Object -First 1
if (\$null -ne \$zh) { \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage(\$zh) }
if (\$null -eq \$engine) {
  \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
}
if (\$null -eq \$engine) {
  \$anyLang = [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | Select-Object -First 1
  if (\$null -ne \$anyLang) { \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage(\$anyLang) }
}
if (\$null -eq \$engine) { exit 42 }
\$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('$escaped')) ([Windows.Storage.StorageFile])
\$stream = Await (\$file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
\$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync(\$stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
\$bitmap = Await (\$decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
\$ocr = Await (\$engine.RecognizeAsync(\$bitmap)) ([Windows.Media.Ocr.OcrResult])
\$stream.Dispose()
if (\$ocr.Lines.Count -gt 0) {
  (\$ocr.Lines | ForEach-Object { \$_.Text }) -join "`n"
} else {
  Write-Output \$ocr.Text
}
''';
    Process? process;
    try {
      process = await Process.start('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]);
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.transform(utf8.decoder).join();
      final code = await token.wait(process.exitCode);
      await stderr;
      final text = await stdout;
      if (code != 0) return null;
      return text.trim();
    } on AgentCancelled {
      process?.kill();
      rethrow;
    } on FormatException {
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
  Future<Uint8List> previewPage(String id, int page) =>
      _lockedFor(id, () async {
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
    final total = (info['pages'] ?? info['lines'] ?? info['parts']) as int?;
    final kind = info['kind'] as String? ?? 'text';
    if (position < 0) {
      throw const FormatException('阅读位置不能小于 0');
    }
    if (total != null) {
      if ((total > 0 && position >= total) || (total == 0 && position != 0)) {
        throw const FormatException('阅读位置已变化，请重新打开资料');
      }
    } else if (kind == 'binary' && position != 0) {
      throw const FormatException('二进制文件仅支持标记在位置 0');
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
    await _saveInfo(dir, {
      ...info,
      'position': position,
      'references': refs,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    });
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

bool _isLowSurrogate(int codeUnit) => codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

bool _isSentenceEnd(int rune) =>
    rune == 0x3002 ||
    rune == 0xFF01 ||
    rune == 0xFF1F ||
    rune == 0x21 ||
    rune == 0x3F ||
    rune == 0x3B ||
    rune == 0xFF1B;

class _SearchCandidate {
  const _SearchCandidate({
    required this.line,
    required this.charOffset,
    required this.excerpt,
    required this.matchedTerms,
    required this.occurrences,
  });

  final int line;
  final int charOffset;
  final String excerpt;
  final List<String> matchedTerms;
  final int occurrences;
}

/// 流式扫描连续文本/代码的行数、字符数与标题/符号大纲，不切碎原文件。
class _TextMetadataScanner {
  _TextMetadataScanner({required this.isCode, this.onHeading});
  final void Function(Map<String, Object?> entry)? onHeading;

  final bool isCode;

  static const _maxOutlineEntries = 200;
  static const _maxOutlineBytes = 8 * 1024;
  static final _markdownHeading = RegExp(r'^(#{1,6})\s+(.+)$');
  static final _chapterHeading = RegExp(
    r'^第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节卷部篇幕集](?:\s|$|[：:、.．])',
  );
  static final _specialHeading = RegExp(
    r'^(序章|楔子|前言|后记|尾声|番外|引子)(?:\s|$|[：:、.．])',
  );
  static final _codeSymbol = RegExp(
    r'^(class|def|async\s+def|function|export\s+(?:async\s+)?function|interface|struct|enum|fn|func|pub\s+fn|abstract\s+class|sealed\s+class)\s+([A-Za-z_][A-Za-z0-9_]*)',
  );

  final StringBuffer _line = StringBuffer();
  var _lineNumber = 1;
  var _started = false;
  var _pendingCR = false;
  var _finished = false;
  var _outlineBytes = 0;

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
        _finishLine(hasNewline: true);
        start = i + 1;
      }
    }
    if (start < chunk.length) _line.write(chunk.substring(start));
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    _pendingCR = false;
    if (_line.isNotEmpty) _finishLine(hasNewline: false);
  }

  void _finishLine({required bool hasNewline}) {
    final text = _line.toString();
    _line.clear();
    final lineNumber = _lineNumber++;
    lines = lineNumber;
    characters += text.runes.length + (hasNewline ? 1 : 0);
    final heading = _headingOf(text);
    if (heading != null) {
      _addOutline(heading.$1, lineNumber, heading.$2);
    }
  }

  (String, int)? _headingOf(String line) {
    if (isCode) {
      final trimmedLeft = line.trimLeft();
      final indent = line.length - trimmedLeft.length;
      if (indent <= 4) {
        final match = _codeSymbol.firstMatch(trimmedLeft);
        if (match != null) {
          final kind = match.group(1)!.replaceAll(RegExp(r'\s+'), ' ');
          final name = match.group(2)!;
          return (_truncateRunes('$kind $name', 120), indent >= 2 ? 1 : 0);
        }
      }
      return null;
    }
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.runes.length > 120) return null;
    final markdown = _markdownHeading.firstMatch(trimmed);
    if (markdown != null) {
      final title = markdown.group(2)!.trim();
      if (title.isEmpty) return null;
      return (_truncateRunes(title, 120), markdown.group(1)!.length - 1);
    }
    if (_chapterHeading.hasMatch(trimmed) ||
        _specialHeading.hasMatch(trimmed)) {
      return (_truncateRunes(trimmed, 120), 0);
    }
    return null;
  }

  void _addOutline(String title, int line, int depth) {
    final entry = <String, Object?>{
      'title': title,
      'line': line,
      'depth': depth,
    };
    onHeading?.call(entry);
    if (outline.length >= _maxOutlineEntries ||
        _outlineBytes >= _maxOutlineBytes) {
      outlineTruncated = true;
      return;
    }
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
  _BoundedOutput(String path, this.maximum)
    : super.withFileHandle(FileHandle(path, mode: FileAccess.write));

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

String _normalizeArchivePath(String baseDir, String rawHref) {
  final withoutFragment = rawHref.split('#').first.split('?').first;
  String decoded;
  try {
    decoded = Uri.decodeFull(withoutFragment);
  } catch (_) {
    decoded = withoutFragment;
  }
  final normalized = decoded.replaceAll('\\', '/');
  final raw = normalized.startsWith('/') || baseDir.isEmpty
      ? normalized
      : '$baseDir/$normalized';
  final stack = <String>[];
  for (final part in raw.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (stack.isNotEmpty) stack.removeLast();
    } else {
      stack.add(part);
    }
  }
  return stack.join('/');
}

int _xlsxColumnIndex(String cellRef) {
  var index = 0;
  var found = false;
  for (final unit in cellRef.codeUnits) {
    final upper = unit >= 97 && unit <= 122 ? unit - 32 : unit;
    if (upper >= 65 && upper <= 90) {
      index = index * 26 + (upper - 64);
      found = true;
    } else {
      break;
    }
  }
  return found ? index - 1 : 0;
}

class _BoundedTextOutput {
  _BoundedTextOutput(this.maxChars);
  final int maxChars;
  final _buffer = StringBuffer();
  bool truncated = false;

  bool get isNotEmpty => _buffer.isNotEmpty;

  void write(String value) {
    if (truncated || value.isEmpty) return;
    final remaining = maxChars - _buffer.length;
    if (remaining <= 0) {
      truncated = true;
      return;
    }
    if (value.length <= remaining) {
      _buffer.write(value);
    } else {
      _buffer.write(value.substring(0, remaining));
      truncated = true;
    }
  }

  void writeln(String value) {
    write(value);
    write('\n');
  }

  @override
  String toString() => _buffer.toString();
}
