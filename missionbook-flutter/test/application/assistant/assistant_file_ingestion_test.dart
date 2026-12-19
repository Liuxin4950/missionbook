import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mission_book/application/assistant/assistant_file_ingestion.dart';
import 'package:mission_book/application/assistant/assistant_media.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/application/platform/file_source.dart';

class _FakeLibrary implements PlanningLibrary {
  final importedNames = <String>[];
  final extractedMap = <String, String?>{};
  int extractCalls = 0;
  int _nextId = 1;

  @override
  Future<Map<String, Object?>> importSource(PickedFileSource source) async {
    importedNames.add(source.name);
    final id = '00000000-0000-4000-8000-${(_nextId++).toString().padLeft(12, '0')}';
    return {
      'fileId': id,
      'name': source.name,
      'version': 1,
      'position': 0,
      'kind': 'binary',
      'bytes': source.length,
    };
  }

  @override
  Future<String?> extractTextFromPath(String path, {int maxChars = 16000}) async {
    extractCalls++;
    return extractedMap[path];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PickedFileSource _bytesSource(String name, Uint8List bytes) => (
  name: name,
  length: bytes.length,
  openRead: () => Stream.value(bytes),
);

Uint8List _tinyPng() {
  final image = img.Image(width: 2, height: 2);
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('AssistantAttachment 内容嗅探', () {
    test('接受任意非白名单纯文本/代码扩展名与无扩展名文件', () {
      for (final name in ['main.cpp', 'build.ps1', 'config.toml', 'Makefile']) {
        final content = Uint8List.fromList(utf8.encode('hello $name\nline 2'));
        final attachment = AssistantAttachment.fromBytes(name, content);
        expect(attachment.isImage, isFalse);
        expect(attachment.name, name);
        expect(AssistantAttachment.textFile(attachment.block)?.text,
            'hello $name\nline 2');
      }
    });

    test('拒绝包含空字节的二进制内容与已知二进制容器扩展名', () {
      expect(
        () => AssistantAttachment.fromBytes(
          'data.custom',
          Uint8List.fromList([0x41, 0x00, 0x42, 0x43]),
        ),
        throwsFormatException,
      );
      for (final name in ['doc.pdf', 'report.docx', 'archive.zip']) {
        expect(
          () => AssistantAttachment.fromBytes(
            name,
            Uint8List.fromList(utf8.encode('fake text')),
          ),
          throwsFormatException,
        );
      }
    });
  });

  group('AssistantFileIngestion.ingestSourcesForPlanning', () {
    test('自动分流图片、任意扩展名小文本、大文本、PDF/DOCX/ZIP 与未知二进制', () async {
      final library = _FakeLibrary();
      final png = _tinyPng();
      final smallCode = Uint8List.fromList(utf8.encode('fn main() {}'));
      final largeText = Uint8List.fromList(
        utf8.encode('a' * (AssistantAttachment.maxTextBytes + 10)),
      );
      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7'));
      final docxBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04]);
      final zipBytes = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0x14]);
      final unknownBin = Uint8List.fromList([0x89, 0x00, 0xFF, 0xFE, 0x00]);
      final released = <String>[];

      final result = await AssistantFileIngestion.ingestSourcesForPlanning(
        sources: [
          _bytesSource('shot.png', png),
          _bytesSource('main.rs', smallCode),
          _bytesSource('huge.log', largeText),
          _bytesSource('book.pdf', pdfBytes),
          _bytesSource('notes.docx', docxBytes),
          _bytesSource('bundle.zip', zipBytes),
          _bytesSource('mystery.xyz', unknownBin),
        ],
        library: library,
        supportsImages: true,
        remainingSlots: 10,
        releaseSource: (s) async => released.add(s.name),
      );

      expect(result.attachments, hasLength(7));
      expect(result.attachments[0].isImage, isTrue);
      expect(result.attachments[1].name, 'main.rs');
      expect(parseLibraryReference(result.attachments[1]), isNull);
      for (var i = 2; i < 7; i++) {
        expect(parseLibraryReference(result.attachments[i]), isNotNull);
      }
      expect(
        library.importedNames,
        ['huge.log', 'book.pdf', 'notes.docx', 'bundle.zip', 'mystery.xyz'],
      );
      expect(released, hasLength(7));
    });

    test('模型不支持图片时将图片自动存入资料库并引用', () async {
      final library = _FakeLibrary();
      final result = await AssistantFileIngestion.ingestSourcesForPlanning(
        sources: [_bytesSource('shot.png', _tinyPng())],
        library: library,
        supportsImages: false,
        remainingSlots: 5,
      );

      expect(result.attachments, hasLength(1));
      expect(parseLibraryReference(result.attachments.single), isNotNull);
      expect(library.importedNames, ['shot.png']);
    });
  });

  group('AssistantFileIngestion.ingestPathsForPlanning', () {
    test('默认不提取为纯文本，所有路径统一作为附件处理', () async {
      final library = _FakeLibrary()
        ..extractedMap['C:/files/readme.md'] = 'should not extract';
      final result = await AssistantFileIngestion.ingestPathsForPlanning(
        paths: ['C:/files/readme.md', 'C:/files/report.docx'],
        library: library,
        supportsImages: true,
        remainingSlots: 5,
        extractTextOnly: false,
        openPath: (path) async {
          if (path.endsWith('.md')) {
            return _bytesSource(
              'readme.md',
              Uint8List.fromList(utf8.encode('# Title')),
            );
          }
          return _bytesSource(
            'report.docx',
            Uint8List.fromList([0x50, 0x4B, 0x03, 0x04]),
          );
        },
      );

      expect(library.extractCalls, 0);
      expect(result.extractedTexts, isEmpty);
      expect(result.attachments, hasLength(2));
      expect(result.attachments[0].name, 'readme.md');
      expect(parseLibraryReference(result.attachments[1]), isNotNull);
    });

    test('显式提取文字模式提取成功项，无法提取的二进制自动回退为附件', () async {
      final library = _FakeLibrary()
        ..extractedMap['C:/files/note.txt'] = 'extracted body'
        ..extractedMap['C:/files/data.bin'] = null;

      final result = await AssistantFileIngestion.ingestPathsForPlanning(
        paths: ['C:/files/note.txt', 'C:/files/data.bin'],
        library: library,
        supportsImages: true,
        remainingSlots: 5,
        extractTextOnly: true,
        openPath: (path) async => _bytesSource(
          'data.bin',
          Uint8List.fromList([0x00, 0x01, 0x02]),
        ),
      );

      expect(library.extractCalls, 2);
      expect(result.extractedTexts, ['【note.txt】\nextracted body']);
      expect(result.attachments, hasLength(1));
      expect(parseLibraryReference(result.attachments.single), isNotNull);
      expect(library.importedNames, ['data.bin']);
    });

    test('跳过非普通文件（文件夹）并计数提示', () async {
      final library = _FakeLibrary();
      final result = await AssistantFileIngestion.ingestPathsForPlanning(
        paths: ['C:/files/folder', 'C:/files/a.py'],
        library: library,
        supportsImages: true,
        remainingSlots: 5,
        openPath: (path) async {
          if (path.endsWith('folder')) {
            throw const FormatException('请选择普通文件，不支持文件夹');
          }
          return _bytesSource(
            'a.py',
            Uint8List.fromList(utf8.encode('print(1)')),
          );
        },
      );

      expect(result.skippedNonFileCount, 1);
      expect(result.attachments, hasLength(1));
      expect(result.attachments.single.name, 'a.py');
    });
  });

  group('AssistantFileIngestion.ingestPathsForDevelopment', () {
    test('直接读取任意格式原件字节，不污染规划资料库', () async {
      final library = _FakeLibrary();
      final rawBytes = Uint8List.fromList([0x01, 0x00, 0x02, 0x03]);
      final result = await AssistantFileIngestion.ingestPathsForDevelopment(
        paths: ['C:/dev/blob.dat', 'C:/dev/shot.png'],
        library: library,
        remainingSlots: 5,
        openPath: (path) async {
          if (path.endsWith('.png')) {
            return _bytesSource('shot.png', _tinyPng());
          }
          return _bytesSource('blob.dat', rawBytes);
        },
      );

      expect(library.importedNames, isEmpty);
      expect(result.files, hasLength(2));
      expect(result.files[0].name, 'blob.dat');
      expect(result.files[0].isImage, isFalse);
      expect(result.files[0].bytes, rawBytes);
      expect(result.files[1].name, 'shot.png');
      expect(result.files[1].isImage, isTrue);
    });
  });
}
