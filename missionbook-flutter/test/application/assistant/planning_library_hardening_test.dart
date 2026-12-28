import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/data/assistant/planning_library_native.dart';

Uint8List _encodeUtf16LeWithBom(String text) {
  final out = BytesBuilder();
  out.add([0xFF, 0xFE]);
  for (final unit in text.codeUnits) {
    out.addByte(unit & 0xFF);
    out.addByte((unit >> 8) & 0xFF);
  }
  return out.takeBytes();
}

Uint8List _encodeUtf16BeWithBom(String text) {
  final out = BytesBuilder();
  out.add([0xFE, 0xFF]);
  for (final unit in text.codeUnits) {
    out.addByte((unit >> 8) & 0xFF);
    out.addByte(unit & 0xFF);
  }
  return out.takeBytes();
}

Uint8List _zipBytes(Map<String, String> entries) {
  final archive = Archive();
  entries.forEach((path, content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  late Directory root;
  late NativePlanningLibrary library;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mb_lib_hardening_');
    library = NativePlanningLibrary(() async => root);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('createdAt/updatedAt 默认倒序排序、服务端分类筛选、totalBytes 与 renameFile', () async {
    final noteA = await library.saveTextFile('alpha.md', 'hello alpha');
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await library.saveTextFile('beta.txt', 'hello beta world extra bytes');
    final imgBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    await library.importSource((
      name: 'cover.png',
      length: imgBytes.length,
      openRead: () => Stream.value(imgBytes),
    ));

    final defaultList = await library.list(0, limit: 10);
    expect(defaultList['total'], 3);
    expect(defaultList['totalBytes'], isA<int>());
    expect((defaultList['totalBytes'] as int), greaterThan(0));
    final namesDesc = [
      for (final f in (defaultList['files'] as List).cast<Map<String, Object?>>())
        f['name'],
    ];
    expect(namesDesc.first, 'cover.png');

    final textOnly = await library.list(0, category: 'text', sort: 'name_asc');
    expect(textOnly['total'], 2);
    expect(
      [
        for (final f in (textOnly['files'] as List).cast<Map<String, Object?>>())
          f['name'],
      ],
      ['alpha.md', 'beta.txt'],
    );

    final bySize = await library.list(0, category: 'text', sort: 'size_desc');
    expect(
      [
        for (final f in (bySize['files'] as List).cast<Map<String, Object?>>())
          f['name'],
      ],
      ['beta.txt', 'alpha.md'],
    );

    final renamed = await library.renameFile(
      noteA['fileId'] as String,
      'alpha-renamed.md',
    );
    expect(renamed['name'], 'alpha-renamed.md');
    final afterRename = await library.describe(noteA['fileId'] as String);
    expect(afterRename['name'], 'alpha-renamed.md');
    expect(afterRename['createdAt'], isA<String>());
    expect(afterRename['updatedAt'], isA<String>());
  });

  test('UTF-16 LE 与 BE 文本文件正确识别并读取', () async {
    final leBytes = _encodeUtf16LeWithBom('你好 UTF16LE\n第二行');
    final le = await library.importSource((
      name: 'notes_le.log',
      length: leBytes.length,
      openRead: () => Stream.value(leBytes),
    ));
    expect(le['kind'], 'text');
    final leRead = await library.read(le['fileId'] as String, 0, null);
    expect(leRead['text'], contains('你好 UTF16LE'));
    expect(leRead['text'], contains('第二行'));

    final beBytes = _encodeUtf16BeWithBom('你好 UTF16BE\n第三行');
    final be = await library.importSource((
      name: 'notes_be.log',
      length: beBytes.length,
      openRead: () => Stream.value(beBytes),
    ));
    expect(be['kind'], 'text');
    final beRead = await library.read(be['fileId'] as String, 0, null);
    expect(beRead['text'], contains('你好 UTF16BE'));
    expect(beRead['text'], contains('第三行'));
  });

  test('EPUB 正确解析 ../ 路径、#fragment 并保留块级换行', () async {
    final epub = _zipBytes({
      'OEBPS/meta/content.opf': '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <manifest>
    <item id="ch1" href="../text/chapter%201.xhtml#start" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="ch1"/></spine>
</package>''',
      'OEBPS/text/chapter 1.xhtml': '''<html><body><h1>第一章</h1><p>第一段</p><p>第二段</p></body></html>''',
    });
    final stored = await library.importSource((
      name: 'book.epub',
      length: epub.length,
      openRead: () => Stream.value(epub),
    ));
    final read = await library.read(stored['fileId'] as String, 0, null);
    final text = read['text'] as String;
    expect(text, contains('第一章\n第一段\n第二段'));
  });

  test('XLSX 使用真实工作表名并保留稀疏空列对齐', () async {
    final xlsx = _zipBytes({
      'xl/workbook.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
          xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets><sheet name="预算表" sheetId="1" r:id="rId1"/></sheets>
</workbook>''',
      'xl/_rels/workbook.xml.rels': '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Target="worksheets/sheet1.xml"/>
</Relationships>''',
      'xl/sharedStrings.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <si><t>项目</t></si>
  <si><t>金额</t></si>
</sst>''',
      'xl/worksheets/sheet1.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1">
      <c r="A1" t="s"><v>0</v></c>
      <c r="C1" t="s"><v>1</v></c>
    </row>
  </sheetData>
</worksheet>''',
    });
    final stored = await library.importSource((
      name: 'budget.xlsx',
      length: xlsx.length,
      openRead: () => Stream.value(xlsx),
    ));
    final read = await library.read(stored['fileId'] as String, 0, null);
    final text = read['text'] as String;
    expect(text, contains('[预算表]'));
    expect(text, contains('项目\t\t金额'));
  });

  test('PPTX 按 presentation.xml 顺序提取并包含备注', () async {
    final pptx = _zipBytes({
      'ppt/presentation.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
                xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <p:sldIdLst>
    <p:sldId id="256" r:id="rId2"/>
    <p:sldId id="257" r:id="rId1"/>
  </p:sldIdLst>
</p:presentation>''',
      'ppt/_rels/presentation.xml.rels': '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Target="slides/slide1.xml"/>
  <Relationship Id="rId2" Target="slides/slide2.xml"/>
</Relationships>''',
      'ppt/slides/slide1.xml': '''<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>后页内容</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>''',
      'ppt/slides/slide2.xml': '''<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>封面内容</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>''',
      'ppt/slides/_rels/slide2.xml.rels': '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdNote" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>
</Relationships>''',
      'ppt/notesSlides/notesSlide1.xml': '''<p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>演讲者提醒</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>''',
    });
    final stored = await library.importSource((
      name: 'deck.pptx',
      length: pptx.length,
      openRead: () => Stream.value(pptx),
    ));
    final read = await library.read(stored['fileId'] as String, 0, null);
    final text = read['text'] as String;
    expect(text.indexOf('封面内容'), lessThan(text.indexOf('后页内容')));
    expect(text, contains('【备注】'));
    expect(text, contains('演讲者提醒'));
  });

  test('parseAllLibraryDeliveries 解析多文件 deliverables 数组', () {
    final output = jsonEncode({
      'deliverables': [
        {
          'fileId': 'f1',
          'name': 'report.md',
          'kind': 'text',
          'bytes': 120,
          'characters': 100,
        },
        {
          'fileId': 'f2',
          'name': 'chart.png',
          'kind': 'image',
          'bytes': 2048,
        },
      ],
    });
    final parsed = parseAllLibraryDeliveries(output);
    expect(parsed, hasLength(2));
    expect(parsed[0]['fileId'], 'f1');
    expect(parsed[1]['fileId'], 'f2');
  });
}
