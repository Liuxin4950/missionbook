import 'dart:convert';
import 'dart:io';

import 'package:agent_core/agent_core.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/data/assistant/planning_library_native.dart';

void main() {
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
    expect((await other.read(id, 0, '索引'))['text'], contains('索引'));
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
}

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
