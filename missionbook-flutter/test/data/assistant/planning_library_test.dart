import 'dart:convert';
import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/data/assistant/planning_library_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late NativePlanningLibrary files;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('planning-test');
    files = NativePlanningLibrary(() async => root);
  });
  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<Map<String, Object?>> store(String name, List<int> bytes) =>
      files.store((
        name: name,
        length: bytes.length,
        openRead: () => Stream.value(bytes),
      ));

  final samplePdf = base64Decode(
    'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCAzMDAgMzAwXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA0IDAgUiA+PiA+PiAvQ29udGVudHMgNSAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5ndGggNDggPj4Kc3RyZWFtCkJUIC9GMSAxNCBUZiAzMCAyMDAgVGQgKFN0dWR5IGNoYXB0ZXIgb25lKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDI0MSAwMDAwMCBuIAowMDAwMDAwMzExIDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNiAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNDA5CiUlRU9GCg==',
  );

  test('大文件分段、跨会话搜索、删除校验与隔离', () async {
    final info = await store('书.txt', utf8.encode('${'章节' * 60000}索引'));
    expect(libraryReference(info).bytes.length, lessThan(1024));
    final id = info['fileId'] as String;
    final other = NativePlanningLibrary(() async => root);
    expect((await other.list(0))['files'], [
      {
        ...info,
        'originalAvailable': true,
      },
    ]);
    expect((await other.read(id, 0, null))['nextOffset'], 1);
    final search = await other.read(id, 0, '索引');
    expect(search['found'], isTrue);
    final searchMatches = search['matches'] as List;
    expect(searchMatches, isNotEmpty);
    expect((searchMatches.first as Map)['excerpt'], contains('索引'));
    await expectLater(other.read('../', 0, null), throwsFormatException);
    await expectLater(other.delete(id, '其他'), throwsFormatException);
    await other.delete(id, '书.txt');
    expect((await files.list(0))['files'], isEmpty);
  });

  test('DOCX 保留段落、制表、换行和行内文字', () async {
    final zip = Archive()
      ..addFile(
        ArchiveFile.string(
          'word/document.xml',
          '<w:document xmlns:w="urn:word"><w:p><w:r><w:t>数学</w:t><w:tab/><w:t>第一章</w:t></w:r></w:p><w:p><w:t>练习</w:t><w:br/><w:t>复习</w:t></w:p></w:document>',
        ),
      );
    final info = await store('数学.docx', ZipEncoder().encode(zip));
    expect(
      (await files.read(info['fileId'] as String, 0, null))['text'],
      '数学\t第一章\n练习\n复习',
    );
  });

  test('PDF 提取页码、文字层、渲染原页 JPEG 与全书处理缓存命中', () async {
    final info = await store('book.pdf', samplePdf);
    final id = info['fileId'] as String;
    final preview = await files.previewPage(id, 1);
    // JPEG SOI 魔数 0xFF 0xD8，验证原生 FFI 像素拷贝进 Isolate.run 不再崩溃。
    expect(preview.length, greaterThan(100));
    expect(preview[0], 0xFF);
    expect(preview[1], 0xD8);

    final progress = <(int, int)>[];
    final book = await files.processBook(
      id,
      PlanningPageMethod.text,
      CancellationToken(),
      onProgress: (done, total, _) => progress.add((done, total)),
    );
    expect(book['checked'], 1);
    expect(progress, [(1, 1)]);

    final cached = await files.processPage(
      id,
      1,
      PlanningPageMethod.text,
      CancellationToken(),
    );
    expect(cached['cached'], isTrue);
    expect(cached['text'], contains('Study chapter one'));

    // 阅读时持久记录 readPages，与批量索引区分。
    await files.read(id, 0, null);
    final described = await files.describe(id);
    expect(described['readPages'], [1]);

    // 再次全书处理跳过已完成页。
    final second = await files.processBook(
      id,
      PlanningPageMethod.text,
      CancellationToken(),
    );
    expect(second['checked'], 0);
  });

  test('路径穿越/空文件名被拒绝，无扩展名与二进制文件可正常存储并优雅降级', () async {
    await expectLater(store('../evil.txt', utf8.encode('x')), throwsFormatException);
    await expectLater(store('   ', utf8.encode('x')), throwsFormatException);

    // 无扩展名纯文本可自动探测为 text 并读取
    final plain = await store('README', utf8.encode('纯文本说明'));
    expect(plain['kind'], 'text');
    expect((await files.read(plain['fileId'] as String, 0, null))['text'], '纯文本说明');

    // 二进制文件完整保存，read() 返回 readableLocally: false
    final bin = await store('data.bin', [0x00, 0x01, 0xFF, 0x80]);
    expect(bin['kind'], 'binary');
    final binRead = await files.read(bin['fileId'] as String, 0, null);
    expect(binRead['readableLocally'], isFalse);
    expect(binRead['originalAvailable'], isTrue);
    expect(await files.readOriginalBytes(bin['fileId'] as String), [0x00, 0x01, 0xFF, 0x80]);

    // 同名不同版本独立编号且不复用旧缓存
    final v1 = await store('教材.txt', utf8.encode('第一版内容'));
    final v2 = await store('教材.txt', utf8.encode('第二版内容'));
    expect(v1['fileId'], isNot(equals(v2['fileId'])));
    expect(v1['version'], isNot(equals(v2['version'])));
    expect(
      (await files.read(v1['fileId'] as String, 0, null))['text'],
      '第一版内容',
    );
    expect(
      (await files.read(v2['fileId'] as String, 0, null))['text'],
      '第二版内容',
    );

    // saveTextFile 与 list(query)
    final note = await files.saveTextFile('summary-plan.md', '# 学习计划');
    expect(note['kind'], 'text');
    final filtered = await files.list(0, query: 'summary-plan');
    expect((filtered['files'] as List).length, 1);
    expect(((filtered['files'] as List).first as Map)['name'], 'summary-plan.md');
    expect(parseLibraryReference(libraryReference(note))?['fileId'], note['fileId']);
  });

  test('XLSX / PPTX / EPUB 原生提取与 extractTextFromPath', () async {
    final xlsx = Archive()
      ..addFile(
        ArchiveFile.string(
          'xl/sharedStrings.xml',
          '<sst><si><t>科目</t></si><si><t>进度</t></si><si><t>数学</t></si></sst>',
        ),
      )
      ..addFile(
        ArchiveFile.string(
          'xl/worksheets/sheet1.xml',
          '<worksheet><sheetData><row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row><row><c t="s"><v>2</v></c><c><v>80</v></c></row></sheetData></worksheet>',
        ),
      );
    final xlsxInfo = await store('plan.xlsx', ZipEncoder().encode(xlsx));
    expect(xlsxInfo['kind'], 'office_xlsx');
    final xlsxText = (await files.read(xlsxInfo['fileId'] as String, 0, null))['text'] as String;
    expect(xlsxText, contains('科目\t进度'));
    expect(xlsxText, contains('数学\t80'));

    final pptx = Archive()
      ..addFile(
        ArchiveFile.string(
          'ppt/slides/slide1.xml',
          '<p:sld xmlns:p="urn:p" xmlns:a="urn:a"><a:p><a:r><a:t>第一讲 概论</a:t></a:r></a:p></p:sld>',
        ),
      );
    final pptxInfo = await store('deck.pptx', ZipEncoder().encode(pptx));
    expect(pptxInfo['kind'], 'office_pptx');
    expect(
      (await files.read(pptxInfo['fileId'] as String, 0, null))['text'],
      contains('第一讲 概论'),
    );

    final epub = Archive()
      ..addFile(
        ArchiveFile.string(
          'OEBPS/ch1.xhtml',
          '<html><body><h1>第一章</h1><p>EPUB 正文内容</p></body></html>',
        ),
      );
    final epubInfo = await store('book.epub', ZipEncoder().encode(epub));
    expect(epubInfo['kind'], 'ebook_epub');
    expect(
      (await files.read(epubInfo['fileId'] as String, 0, null))['text'],
      contains('EPUB 正文内容'),
    );

    final tmpFile = File('${root.path}/paste.txt')..writeAsStringSync('拖入文字内容');
    expect(await files.extractTextFromPath(tmpFile.path), '拖入文字内容');
  });

  test('书签、搜索、estimate 与四种独立备份恢复组合及篡改拒绝', () async {
    final info = await store('notes.txt', utf8.encode('第一章 导论'));
    final id = info['fileId'] as String;
    await files.read(id, 0, null);
    await files.mark(id, 0, label: '重点', sessionId: 'sess-1');
    final described = await files.describe(id);
    expect(described['references'], [
      {'position': 0, 'label': '重点', 'sessionId': 'sess-1'},
    ]);
    final metaOnly = await files.backup.estimate(
      (originals: false, results: false),
    );
    final withOrig = await files.backup.estimate(
      (originals: true, results: false),
    );
    final withBoth = await files.backup.estimate(
      (originals: true, results: true),
    );
    expect(metaOnly, greaterThan(0));
    expect(withOrig, greaterThan(metaOnly));
    expect(withBoth, greaterThanOrEqualTo(withOrig));

    // 导出并跨目录恢复四种组合
    final deviceDir = await Directory.systemTemp.createTemp('planning-backup-');
    addTearDown(() async {
      if (await deviceDir.exists()) await deviceDir.delete(recursive: true);
    });
    for (final (originals, results) in [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      final zipPath = '${deviceDir.path}/bk-$originals-$results.zip';
      final fakeDevice = _FakeBackupDevice(zipPath);
      final saved = await files.backup.export(
        fakeDevice,
        (originals: originals, results: results),
        CancellationToken(),
      );
      expect(saved, zipPath);

      final targetRoot = await Directory.systemTemp.createTemp('planning-dst-');
      addTearDown(() async {
        if (await targetRoot.exists()) await targetRoot.delete(recursive: true);
      });
      final target = NativePlanningLibrary(() async => targetRoot);
      final restore = await target.prepareRestoreFromPathForTesting(
        zipPath,
        CancellationToken(),
      );
      expect(restore.documents, 1);
      expect(restore.conflicts, 0);
      await restore.commit();
      await restore.discard();

      final restored = await target.describe(id);
      expect(restored['name'], 'notes.txt');
      expect(restored['originalAvailable'], originals);
      expect(restored['references'], [
        {'position': 0, 'label': '重点', 'sessionId': 'sess-1'},
      ]);
      if (!originals && !results) {
        expect(restored['parts'], isNull);
      }
      if (originals || results) {
        expect((await target.read(id, 0, null))['text'], contains('第一章 导论'));
      }
    }

    // 损坏包拒绝
    final corruptPath = '${deviceDir.path}/corrupt.zip';
    await File(corruptPath).writeAsBytes(utf8.encode('not a zip'));
    await expectLater(
      files.prepareRestoreFromPathForTesting(corruptPath, CancellationToken()),
      throwsA(anything),
    );
  });

  test('list 原生支持 limit 分页并正确计算 nextOffset', () async {
    final root = await Directory.systemTemp.createTemp('mb-lib-limit-');
    addTearDown(() => root.delete(recursive: true));
    final files = NativePlanningLibrary(() async => root);
    await files.saveTextFile('a.txt', 'alpha');
    await files.saveTextFile('b.txt', 'beta');
    await files.saveTextFile('c.txt', 'gamma');

    final page1 = await files.list(0, limit: 1);
    expect(page1['total'], 3);
    expect((page1['files'] as List), hasLength(1));
    expect(page1['nextOffset'], 1);

    final page2 = await files.list(1, limit: 25);
    expect(page2['total'], 3);
    expect((page2['files'] as List), hasLength(2));
    expect(page2['nextOffset'], isNull);
  });

  test('1MB 中文长文本按段落自然分段、可检索并在 16 KiB 工具上限内', () async {
    final buffer = StringBuffer();
    for (var i = 1; i <= 4000; i++) {
      buffer.writeln('第$i章 恶劣大小姐与玉藻好美的日常');
      buffer.writeln('这一章讲述大小姐在第$i天的对话，${'普通正文内容。' * 6}');
      buffer.writeln();
    }
    final info = await store('长篇小说.txt', utf8.encode(buffer.toString()));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 2);
    final parts = described['parts'] as int;
    expect(parts, greaterThan(10));
    expect(described['lines'], greaterThan(8000));
    expect(described['characters'] as int, greaterThan(300000));
    expect(utf8.encode(jsonEncode(described)).length, lessThanOrEqualTo(16 * 1024));
    final outline = described['outline'] as List;
    expect(outline.length, greaterThan(10));
    expect(outline.length, lessThanOrEqualTo(200));
    final firstOutline = outline.first as Map;
    expect(firstOutline['title'], contains('第1章'));
    expect(firstOutline['offset'], 0);
    expect(firstOutline['line'], 1);

    var offset = 0;
    var collected = 0;
    var partCount = 0;
    int? previousCharEnd;
    Map<String, Object?>? firstPart;
    Map<String, Object?>? secondPart;
    while (true) {
      final part = await files.read(id, offset, null);
      expect(utf8.encode(jsonEncode(part)).length, lessThanOrEqualTo(16 * 1024));
      expect(part['offset'], offset);
      expect(part['lineStart'] as int, lessThanOrEqualTo(part['lineEnd'] as int));
      expect(part['charStart'], previousCharEnd ?? 0);
      previousCharEnd = part['charEnd'] as int;
      collected += (part['text'] as String).runes.length;
      firstPart ??= part;
      if (offset == 1) secondPart ??= part;
      partCount++;
      final next = part['nextOffset'] as int?;
      if (next == null) break;
      offset = next;
    }
    expect(partCount, parts);
    expect(collected, described['characters']);
    expect(firstPart['nextOffset'], 1);

    // 空格分隔的多关键词全命中检索。
    final search = await files.read(id, 0, '恶劣大小姐 玉藻好美');
    expect(utf8.encode(jsonEncode(search)).length, lessThanOrEqualTo(16 * 1024));
    expect(search['found'], isTrue);
    expect(search['terms'], ['恶劣大小姐', '玉藻好美']);
    expect(search['totalMatches'], greaterThan(5));
    final matches = (search['matches'] as List).cast<Map<String, Object?>>();
    expect(matches, hasLength(5));
    expect(matches.first['line'], isA<int>());
    expect(matches.first['excerpt'], contains('大小姐'));
    final continuationOffset = search['nextOffset'] as int;
    final continued = await files.read(id, continuationOffset, '恶劣大小姐 玉藻好美');
    expect(continued['found'], isTrue);
    final continuedMatches = (continued['matches'] as List).cast<Map<String, Object?>>();
    expect(continuedMatches.first['offset'], greaterThan(matches.last['offset'] as int));

    // 单关键词可返回多个命中；全部关键词无全命中时按命中数降级。
    final single = await files.read(id, 0, '大小姐');
    expect(single['found'], isTrue);
    expect((single['matches'] as List).length, greaterThan(1));
    final fallback = await files.read(id, 0, '不存在的关键词 玉藻好美');
    expect(fallback['found'], isTrue);
    expect((fallback['matches'] as List), isNotEmpty);

    final none = await files.read(id, 0, '完全不存在的词语');
    expect(none['found'], isFalse);
    expect(none['matches'], isEmpty);
    expect(none['message'], isNotNull);

    // 跨段边界的词也能命中。
    final p0Text = firstPart['text'] as String;
    final p1Text = secondPart!['text'] as String;
    final boundaryTerm =
        '${p0Text.substring(p0Text.length - 4)}${p1Text.substring(0, 4)}';
    final cross = await files.read(id, 0, boundaryTerm);
    expect(cross['found'], isTrue, reason: '跨段关键词应能通过段尾衔接命中');
  });

  test('带大量引号/换行的代码分段后仍不超过 16 KiB 且目录可截断', () async {
    final lines = List.generate(
      600,
      (i) => '  final value$i = "引号 \\"$i\\" 与反斜杠 \\\\ 以及中文";',
    ).join('\n');
    final code = [
      for (var i = 0; i < 6; i++)
        '// 第${i + 1}章 示例代码\nclass Demo$i {\n$lines\n}\n',
    ].join('\n');
    final info = await store('main.dart', utf8.encode(code));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['parts'], greaterThan(1));
    expect(utf8.encode(jsonEncode(described)).length, lessThanOrEqualTo(16 * 1024));
    var offset = 0;
    var partsRead = 0;
    while (true) {
      final part = await files.read(id, offset, null);
      expect(utf8.encode(jsonEncode(part)).length, lessThanOrEqualTo(16 * 1024));
      partsRead++;
      final next = part['nextOffset'] as int?;
      if (next == null) break;
      offset = next;
    }
    expect(partsRead, described['parts']);
  });

  test('新版索引清理旧元数据、旧索引在无原件时可兼容读取', () async {
    final sourceText = [
      '第一章 导论',
      for (var i = 0; i < 6000; i++) '第${i + 1}段 普通正文，用于模拟旧的 2200 字符固定分段。',
    ].join('\n');
    final info = await store('old-book.txt', utf8.encode(sourceText));
    final id = info['fileId'] as String;
    final dir = Directory('${root.path}/planning_library/$id');
    final legacyParts = <Map<String, Object?>>[];
    final runes = sourceText.runes.toList();
    for (var offset = 0; offset * 2200 < runes.length; offset++) {
      final slice = String.fromCharCodes(
        runes.skip(offset * 2200).take(2200),
      );
      legacyParts.add({'offset': offset, 'text': slice});
    }
    ioFile(dir, 'text.jsonl').writeAsStringSync(
      legacyParts.map(jsonEncode).join('\n'),
    );
    final legacyInfo = Map<String, Object?>.from(info)
      ..['parts'] = legacyParts.length
      ..['position'] = 2
      ..['references'] = [
        {'position': 2, 'label': '旧书签'},
      ];
    ioFile(dir, 'info.json').writeAsStringSync(jsonEncode(legacyInfo));

    // 有原件时自动重建新索引并近似迁移阅读位置。
    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 2);
    expect(described['parts'] as int, isNot(legacyParts.length));
    expect(described['position'] as int, lessThan(described['parts'] as int));
    final migratedRefs = described['references'] as List;
    expect((migratedRefs.first as Map)['label'], '旧书签');
    expect((migratedRefs.first as Map)['position'], described['position']);

    // 无原件、只有旧索引时保留旧格式读取，不强行重建。
    final info2 = await store('old-only.txt', utf8.encode('第一章 旧内容\n索引词'));
    final id2 = info2['fileId'] as String;
    final dir2 = Directory('${root.path}/planning_library/$id2');
    ioFile(dir2, 'text.jsonl').writeAsStringSync(
      jsonEncode({'offset': 0, 'text': '第一章 旧内容\n索引词'}),
    );
    final info2Legacy = Map<String, Object?>.from(info2)..['parts'] = 1;
    ioFile(dir2, 'info.json').writeAsStringSync(jsonEncode(info2Legacy));
    final sourceFile = File('${dir2.path}/source');
    if (await sourceFile.exists()) await sourceFile.delete();
    final legacyRead = await files.read(id2, 0, null);
    expect(legacyRead['text'], contains('旧内容'));
    expect(legacyRead['legacy'], isTrue);
    final legacySearch = await files.read(id2, 0, '索引词');
    expect(legacySearch['text'], contains('索引词'));
    final described2 = await files.describe(id2, ensureIndex: true);
    expect(described2['parts'], 1);
  });

  test('无换行超长单行按句/硬切分，保留 emoji 且可跨段检索', () async {
    final sentence = '大小姐与玉藻好美在走廊对话，这里有表情😀与标点。';
    final longLine = List.generate(1600, (_) => sentence).join();
    final info = await store('single-line.txt', utf8.encode('前言\n$longLine'));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['lines'], 2);
    expect(described['parts'] as int, greaterThan(1));
    final first = await files.read(id, 0, null);
    expect(first['text'], '前言');
    expect(first['lineStart'], 1);
    expect(first['lineEnd'], 1);
    expect(first['nextOffset'], 1);
    final second = await files.read(id, 1, null);
    expect(second['lineStart'], 2);
    expect(second['lineEnd'], 2);
    expect((second['text'] as String).runes.length, greaterThan(1000));
    expect(utf8.encode(jsonEncode(second)).length, lessThanOrEqualTo(16 * 1024));
    final third = await files.read(id, second['nextOffset'] as int, null);
    final p0 = second['text'] as String;
    final p1 = third['text'] as String;
    final boundary = '${p0.substring(p0.length - 4)}${p1.substring(0, 4)}';
    final cross = await files.read(id, 1, boundary);
    expect(cross['found'], isTrue);

    var offset = 0;
    var totalRunes = 0;
    var parts = 0;
    while (true) {
      final part = await files.read(id, offset, null);
      final partText = part['text'] as String;
      expect(partText.runes.every((rune) => rune != 0xFFFD), isTrue);
      totalRunes += partText.runes.length;
      parts++;
      final next = part['nextOffset'] as int?;
      if (next == null) break;
      offset = next;
    }
    expect(parts, described['parts']);
    expect(totalRunes, described['characters']);
  });

  test('CRLF、BOM、空行、章节目录与空文本文件处理', () async {
    final bytes = <int>[
      0xEF, 0xBB, 0xBF,
      ...utf8.encode('第一章 标题\r\n\r\n正文第一段\r\n正文第二段'),
    ];
    final info = await store('crlf.txt', bytes);
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 2);
    expect(described['lines'], 4);
    final part = await files.read(id, 0, null);
    expect(part['text'], '第一章 标题\n\n正文第一段\n正文第二段');
    expect(part['lineStart'], 1);
    expect(part['lineEnd'], 4);
    final outline = described['outline'] as List;
    expect(outline, hasLength(1));
    expect((outline.first as Map)['title'], '第一章 标题');
    expect((outline.first as Map)['line'], 1);

    final emptyInfo = await store('empty.txt', utf8.encode(''));
    final emptyId = emptyInfo['fileId'] as String;
    final emptyDescribed = await files.describe(emptyId, ensureIndex: true);
    expect(emptyDescribed['indexVersion'], 2);
    expect(emptyDescribed['parts'], 0);
    final emptyRead = await files.read(emptyId, 0, null);
    expect(emptyRead['found'], isFalse);
    expect(emptyRead['message'], isNotNull);
  });

  test('资料库引用附件名不重复追加 .txt', () {
    final textRef = libraryReference({
      'fileId': 'f1',
      'name': 'note.txt',
      'version': 'v1',
      'kind': 'text',
    });
    expect(textRef.name, 'note.txt');
    expect(parseLibraryReference(textRef)?['fileId'], 'f1');
    final pdfRef = libraryReference({
      'fileId': 'f2',
      'name': 'book.pdf',
      'version': 'v1',
      'kind': 'pdf',
    });
    expect(pdfRef.name, 'book.pdf.txt');
    expect(parseLibraryReference(pdfRef)?['fileId'], 'f2');
  });
}

File ioFile(Directory dir, String name) => File('${dir.path}/$name');

class _FakeBackupDevice implements AppDevice {
  _FakeBackupDevice(this.targetPath);
  final String targetPath;

  @override
  Future<String?> saveBackupFile(Object file, String name) async {
    await (file as File).copy(targetPath);
    return targetPath;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
