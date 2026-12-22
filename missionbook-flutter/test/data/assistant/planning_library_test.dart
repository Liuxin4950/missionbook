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
        ...Map<String, Object?>.from(info)
          ..remove('outline')
          ..remove('references'),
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

  test('Office 提取文本尾部空行不产生无法推进的字符续读游标', () async {
    final paragraph = '字' * 1200;
    final zip = Archive()
      ..addFile(
        ArchiveFile.string(
          'word/document.xml',
          '<w:document xmlns:w="urn:word"><w:p><w:r><w:t>$paragraph</w:t><w:br/></w:r></w:p></w:document>',
        ),
      );
    final info = await store('tail-blank.docx', ZipEncoder().encode(zip));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['lines'], 2);
    expect(described['characters'], 1202);

    final full = await files.read(id, 0, null);
    expect(full['text'], '$paragraph\n');
    expect(full['hasMore'], isFalse);
    expect(full['nextStartChar'], isNull);

    // 预算恰好停在第 1 行末尾时，尾部空行不能伪装成可续读内容。
    final boundary = await files.read(id, 0, null, maxChars: 1201);
    expect(boundary['text'], '$paragraph\n');
    expect(boundary['hasMore'], isFalse);
    expect(boundary['nextStartChar'], isNull);

    // 跨页逐字符续读可完整拼回正文，不抛“未取得进展”。
    var page = await files.read(id, 0, null, maxChars: 500);
    final text = StringBuffer(page['text'] as String);
    while (page['hasMore'] == true) {
      final next = page['nextStartChar'] as int;
      expect(next, greaterThan(page['charStart'] as int));
      page = await files.read(id, 0, null, startChar: next, maxChars: 500);
      text.write(page['text'] as String);
    }
    expect(text.toString(), '$paragraph\n');

    // 旧游标指向不可交付的尾部换行时安全收尾，不再抛异常。
    final stale = await files.read(id, 0, null, startChar: 1201);
    expect(stale['found'], isFalse);
    expect(stale['hasMore'], isFalse);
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
    await expectLater(
      store('../evil.txt', utf8.encode('x')),
      throwsFormatException,
    );
    await expectLater(store('   ', utf8.encode('x')), throwsFormatException);

    // 无扩展名纯文本可自动探测为 text 并读取
    final plain = await store('README', utf8.encode('纯文本说明'));
    expect(plain['kind'], 'text');
    expect(
      (await files.read(plain['fileId'] as String, 0, null))['text'],
      '纯文本说明',
    );

    // 二进制文件完整保存，read() 返回 readableLocally: false
    final bin = await store('data.bin', [0x00, 0x01, 0xFF, 0x80]);
    expect(bin['kind'], 'binary');
    final binRead = await files.read(bin['fileId'] as String, 0, null);
    expect(binRead['readableLocally'], isFalse);
    expect(binRead['originalAvailable'], isTrue);
    expect(await files.readOriginalBytes(bin['fileId'] as String), [
      0x00,
      0x01,
      0xFF,
      0x80,
    ]);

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
    expect(
      ((filtered['files'] as List).first as Map)['name'],
      'summary-plan.md',
    );
    expect(
      parseLibraryReference(libraryReference(note))?['fileId'],
      note['fileId'],
    );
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
    final xlsxText =
        (await files.read(xlsxInfo['fileId'] as String, 0, null))['text']
            as String;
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
    final metaOnly = await files.backup.estimate((
      originals: false,
      results: false,
    ));
    final withOrig = await files.backup.estimate((
      originals: true,
      results: false,
    ));
    final withBoth = await files.backup.estimate((
      originals: true,
      results: true,
    ));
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
      final saved = await files.backup.export(fakeDevice, (
        originals: originals,
        results: results,
      ), CancellationToken());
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

  test('1MB 中文长文本连续存储、AI 自主调大 maxChars 几轮读完且不切碎分页', () async {
    final buffer = StringBuffer();
    for (var i = 1; i <= 4000; i++) {
      buffer.writeln('第$i章 恶劣大小姐与玉藻好美的日常');
      buffer.writeln('这一章讲述大小姐在第$i天的对话，${'普通正文内容。' * 6}');
      buffer.writeln();
    }
    final info = await store('长篇小说.txt', utf8.encode(buffer.toString()));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 3);
    expect(described['writable'], isTrue);
    expect(described.containsKey('parts'), isFalse);
    expect(described['lines'], greaterThan(8000));
    expect(described['characters'] as int, greaterThan(300000));
    final outline = described['outline'] as List;
    expect(outline.length, greaterThan(10));
    expect(outline.length, lessThanOrEqualTo(200));
    final firstOutline = outline.first as Map;
    expect(firstOutline['title'], contains('第1章'));
    expect(firstOutline['line'], 1);
    final latePage = await files.outline(id, offset: 3950, limit: 25);
    expect(latePage['total'], 4000);
    expect(latePage['nextOffset'], 3975);
    final last = await files.outline(id, offset: 3975, limit: 25);
    expect(last['hasMore'], false);
    expect(((last['items'] as List).last as Map)['title'], contains('第4000章'));
    final bounded = await files.outline(id, limit: 50, maxResultBytes: 2048);
    expect(utf8.encode(jsonEncode(bounded)).length, lessThanOrEqualTo(2048));
    expect(bounded['nextOffset'], bounded['returned']);

    // 自主调大 maxChars=90000，1MB 中文文本几轮即可读完（无需 100 轮）。
    var startLine = 1;
    var rounds = 0;
    var collectedLines = 0;
    while (true) {
      final chunk = await files.read(
        id,
        0,
        null,
        startLine: startLine,
        maxChars: 90000,
      );
      expect(
        utf8.encode(jsonEncode(chunk)).length,
        lessThanOrEqualTo(512 * 1024),
      );
      expect(chunk['startLine'], startLine);
      collectedLines +=
          (chunk['endLine'] as int) - (chunk['startLine'] as int) + 1;
      rounds++;
      if (chunk['hasMore'] != true) break;
      startLine = chunk['nextStartLine'] as int;
    }
    expect(rounds, lessThanOrEqualTo(10));
    expect(collectedLines, described['lines']);

    // 空格分隔多关键词全命中检索 + offset/limit 翻页。
    final search = await files.read(id, 0, '恶劣大小姐 玉藻好美', limit: 5);
    expect(search['found'], isTrue);
    expect(search['matchMode'], 'all');
    expect(search['terms'], ['恶劣大小姐', '玉藻好美']);
    expect(search['totalMatches'], greaterThan(5));
    final matches = (search['matches'] as List).cast<Map<String, Object?>>();
    expect(matches, hasLength(5));
    expect(matches.first['line'], isA<int>());
    expect(matches.first['excerpt'], contains('大小姐'));
    expect(search['hasMore'], isTrue);
    final continued = await files.read(
      id,
      search['nextOffset'] as int,
      '恶劣大小姐 玉藻好美',
      limit: 5,
    );
    expect(continued['found'], isTrue);
    final continuedMatches = (continued['matches'] as List)
        .cast<Map<String, Object?>>();
    expect(
      continuedMatches.first['line'] as int,
      greaterThan(matches.last['line'] as int),
    );

    final none = await files.read(id, 0, '完全不存在的词语');
    expect(none['found'], isFalse);
    expect(none['matches'], isEmpty);
    expect(none['message'], isNotNull);
  });

  test('跨超长行和换行逐字符续读，无空洞或重复，版本修改后丢弃旧缓存', () async {
    final source = '第一章 标题\n${'甲😀中。' * 420}\n\n结尾\n';
    final info = await store('test.txt', utf8.encode(source));
    final id = info['fileId'] as String;
    var page = await files.read(id, 0, null, startLine: 2, maxChars: 500);
    expect(page['nextStartLine'], isNull);
    var text = page['text'] as String;
    while (page['hasMore'] == true) {
      final next = page['nextStartChar'] as int;
      expect(next, greaterThan(page['charStart'] as int));
      page = await files.read(id, 0, null, startChar: next, maxChars: 500);
      text += page['text'] as String;
    }
    expect(text, source.substring(source.indexOf('\n') + 1));
    await files.read(id, 0, null, startLine: 1);
    await files.appendTextFile(id, '第二章 新内容');
    expect(
      (await files.read(id, 0, null, startLine: 1))['text'],
      contains('新内容'),
    );
    expect((await files.outline(id))['total'], 2);
  });

  test('资料库按工具回执预算读取并从实际送达位置续读', () async {
    final source = List.filled(30000, '汉').join();
    final info = await store('budgeted-read.txt', utf8.encode(source));
    final id = info['fileId'] as String;
    const maxResultBytes = 24 * 1024;

    final first = await files.read(
      id,
      0,
      null,
      maxChars: source.length,
      maxResultBytes: maxResultBytes,
    );
    final firstText = first['text'] as String;
    final nextStartChar = first['nextStartChar'] as int;
    expect(
      utf8.encode(jsonEncode(first)).length,
      lessThanOrEqualTo(maxResultBytes),
    );
    expect(first['hasMore'], isTrue);
    expect(nextStartChar, firstText.runes.length);

    final second = await files.read(
      id,
      0,
      null,
      startChar: nextStartChar,
      maxChars: source.length,
      maxResultBytes: maxResultBytes,
    );
    final secondText = second['text'] as String;
    expect(
      secondText,
      source.substring(nextStartChar, nextStartChar + secondText.length),
    );
    expect(
      utf8.encode(jsonEncode(second)).length,
      lessThanOrEqualTo(maxResultBytes),
    );
  });

  test('多关键词无全命中时真正按命中词数降序排列', () async {
    final lines = <String>[
      for (var i = 1; i <= 10; i++) '第$i行 只有甲词出现',
      '第11行 同时出现 甲词 和 乙词 但缺少第三个词',
      '第12行 只出现 乙词',
    ];
    final info = await store('rank.txt', utf8.encode(lines.join('\n')));
    final id = info['fileId'] as String;
    final res = await files.read(id, 0, '甲词 乙词 丙词', limit: 5);
    expect(res['found'], isTrue);
    expect(res['matchMode'], 'partial');
    final matches = (res['matches'] as List).cast<Map<String, Object?>>();
    expect(matches.first['line'], 11);
    expect((matches.first['matchedTerms'] as List), hasLength(2));
  });

  test('Python 代码文件不分页、1 次读完并提取类与函数符号大纲', () async {
    const py = '''
class TimetableParser:
    def parse_html(self, raw):
        return raw

async def fetch_remote(url):
    return url
''';
    final info = await store('cqyt_timetable.py', utf8.encode(py));
    final id = info['fileId'] as String;
    expect(info['indexVersion'], 3);
    expect(info['kind'], 'text');
    expect(info['extension'], 'py');
    expect(info.containsKey('parts'), isFalse);
    final outline = (info['outline'] as List).cast<Map<String, Object?>>();
    expect(outline.map((e) => e['title']), [
      'class TimetableParser',
      'def parse_html',
      'async def fetch_remote',
    ]);
    final full = await files.read(id, 0, null, maxChars: 60000);
    expect(full['hasMore'], isFalse);
    expect(full['text'], contains('class TimetableParser'));
    expect(full['text'], contains('async def fetch_remote'));
  });

  test('连续多轮 append 写出 20 万字长文并支持 replace 精确与行范围修订', () async {
    final created = await files.saveTextFile('星海纪元.txt', '', overwrite: true);
    final id = created['fileId'] as String;
    expect(created['bytes'], 0);

    final chapterBody = '这一章描写了星舰穿越星云的过程，细节饱满。' * 1000;
    for (var i = 1; i <= 10; i++) {
      final appended = await files.appendTextFile(
        id,
        '第$i章 航行日志\n$chapterBody',
      );
      expect(appended['appendedChars'], greaterThan(19000));
    }
    final after = await files.describe(id);
    expect(after['characters'] as int, greaterThan(200000));
    expect(after['lines'] as int, greaterThanOrEqualTo(20));

    // 精确替换第 1 章标题。
    final exact = await files.replaceTextFile(
      id,
      oldText: '第1章 航行日志',
      newText: '第1章 启航之夜',
    );
    expect(exact['mode'], 'exact');
    final head = await files.read(id, 0, null, startLine: 1, endLine: 2);
    expect(head['text'], contains('第1章 启航之夜'));

    // 按行范围替换。
    final lineEdited = await files.replaceTextFile(
      id,
      startLine: 1,
      endLine: 1,
      content: '序幕：星海纪元',
    );
    expect(lineEdited['mode'], 'lineRange');
    final checkLine = await files.read(id, 0, null, startLine: 1, endLine: 1);
    expect(checkLine['text'], '序幕：星海纪元');
  });

  test('旧索引在有原件时无缝升级为 v3、在无原件时保持兼容读取', () async {
    final sourceText = [
      '第一章 导论',
      for (var i = 0; i < 600; i++) '第${i + 1}行 普通正文，用于模拟旧的 2200 字符固定分段。',
    ].join('\n');
    final info = await store('old-book.txt', utf8.encode(sourceText));
    final id = info['fileId'] as String;
    final dir = Directory('${root.path}/planning_library/$id');
    ioFile(
      dir,
      'text.jsonl',
    ).writeAsStringSync(jsonEncode({'offset': 0, 'text': '旧版内容'}));
    final legacyInfo = Map<String, Object?>.from(info)
      ..remove('indexVersion')
      ..['parts'] = 5
      ..['position'] = 2;
    ioFile(dir, 'info.json').writeAsStringSync(jsonEncode(legacyInfo));

    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 3);
    expect(described.containsKey('parts'), isFalse);
    expect(described['lines'], 601);
    expect(await ioFile(dir, 'text.jsonl').exists(), isFalse);

    // 无原件、只有旧索引时保留旧格式读取。
    final info2 = await store('old-only.txt', utf8.encode('第一章 旧内容\n索引词'));
    final id2 = info2['fileId'] as String;
    final dir2 = Directory('${root.path}/planning_library/$id2');
    ioFile(
      dir2,
      'text.jsonl',
    ).writeAsStringSync(jsonEncode({'offset': 0, 'text': '第一章 旧内容\n索引词'}));
    final info2Legacy = Map<String, Object?>.from(info2)
      ..remove('indexVersion')
      ..['parts'] = 1;
    ioFile(dir2, 'info.json').writeAsStringSync(jsonEncode(info2Legacy));
    final sourceFile = File('${dir2.path}/source');
    if (await sourceFile.exists()) await sourceFile.delete();
    final legacyRead = await files.read(id2, 0, null);
    expect(legacyRead['text'], contains('旧内容'));
    expect(legacyRead['legacy'], isTrue);
    final legacySearch = await files.read(id2, 0, '索引词');
    expect(legacySearch['text'], contains('索引词'));
  });

  test('无换行超长单行保留 emoji 且按字节预算安全读取', () async {
    final sentence = '大小姐与玉藻好美在走廊对话，这里有表情😀与标点。';
    final longLine = List.generate(1600, (_) => sentence).join();
    final info = await store('single-line.txt', utf8.encode('前言\n$longLine'));
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['lines'], 2);
    final line1 = await files.read(id, 0, null, startLine: 1, endLine: 1);
    expect(line1['text'], '前言');
    final line2 = await files.read(id, 0, null, startLine: 2, maxChars: 20000);
    expect((line2['text'] as String).runes.length, greaterThan(1000));
    expect((line2['text'] as String).runes.every((r) => r != 0xFFFD), isTrue);
  });

  test('CRLF、BOM、空行、章节目录与空文本文件处理', () async {
    final bytes = <int>[
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('第一章 标题\r\n\r\n正文第一段\r\n正文第二段'),
    ];
    final info = await store('crlf.txt', bytes);
    final id = info['fileId'] as String;
    final described = await files.describe(id, ensureIndex: true);
    expect(described['indexVersion'], 3);
    expect(described['lines'], 4);
    final part = await files.read(id, 0, null);
    expect(part['text'], '第一章 标题\n\n正文第一段\n正文第二段');
    expect(part['startLine'], 1);
    expect(part['endLine'], 4);
    final outline = described['outline'] as List;
    expect(outline, hasLength(1));
    expect((outline.first as Map)['title'], '第一章 标题');
    expect((outline.first as Map)['line'], 1);

    final emptyInfo = await store('empty.txt', utf8.encode(''));
    final emptyId = emptyInfo['fileId'] as String;
    final emptyDescribed = await files.describe(emptyId, ensureIndex: true);
    expect(emptyDescribed['indexVersion'], 3);
    expect(emptyDescribed['lines'], 0);
    final emptyRead = await files.read(emptyId, 0, null);
    expect(emptyRead['text'], '');
    expect(emptyRead['hasMore'], isFalse);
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
