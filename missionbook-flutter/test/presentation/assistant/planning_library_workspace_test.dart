import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/planning_library_page.dart';
import 'package:mission_book/presentation/assistant/chat/planning_html_preview_page.dart';
import 'package:mission_book/presentation/assistant/chat/planning_library_preview.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';

class _FakeWorkspaceLibrary implements PlanningLibrary {
  final files = <Map<String, Object?>>[
    {
      'fileId': 'f-pdf',
      'name': 'architecture.pdf',
      'kind': 'pdf',
      'bytes': 4096,
      'pages': 12,
      'position': 0,
      'originalAvailable': true,
    },
    {
      'fileId': 'f-xlsx',
      'name': 'budget.xlsx',
      'kind': 'office_xlsx',
      'bytes': 2048,
      'position': 0,
      'originalAvailable': true,
    },
    {
      'fileId': 'f-text',
      'name': 'main.py',
      'kind': 'text',
      'bytes': 512,
      'position': 0,
      'originalAvailable': true,
    },
    {
      'fileId': 'f-img',
      'name': 'wireframe.png',
      'kind': 'image',
      'bytes': 10240,
      'pages': 1,
      'position': 0,
      'originalAvailable': true,
    },
    {
      'fileId': 'f-bin',
      'name': 'backup.zip',
      'kind': 'binary',
      'bytes': 81920,
      'position': 0,
      'originalAvailable': true,
    },
  ];
  final savedNotes = <({String name, String content})>[];
  final marked = <int>[];
  final ensureIndexRequests = <bool>[];

  @override
  Future<Map<String, Object?>> describe(
    String id, {
    bool ensureIndex = false,
    CancellationToken? token,
  }) async {
    ensureIndexRequests.add(ensureIndex);
    final file = files.firstWhere((f) => f['fileId'] == id);
    if (file['kind'] != 'text') return {...file};
    return {
      ...file,
      'characters': 12000,
      'lines': 300,
      'extension': 'py',
      'writable': true,
      'outline': [
        {'title': 'def run_sync', 'line': 40, 'depth': 0},
      ],
    };
  }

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
  }) async {
    final file = files.firstWhere((f) => f['fileId'] == id);
    if (file['kind'] == 'binary') {
      return {
        'fileId': id,
        'kind': 'binary',
        'readableLocally': false,
        'text': '',
      };
    }
    if (query != null && query.trim().isNotEmpty) {
      if (offset == 0) {
        return {
          'fileId': id,
          'found': true,
          'matchMode': 'partial',
          'totalMatches': 2,
          'offset': 0,
          'hasMore': true,
          'nextOffset': 1,
          'matches': [
            {
              'line': 40,
              'excerpt': '大小姐在雨夜出现，玉藻好美站在门口。',
              'matchedTerms': ['大小姐', '玉藻好美'],
              'occurrences': 2,
            },
          ],
        };
      }
      return {
        'fileId': id,
        'found': true,
        'matchMode': 'partial',
        'totalMatches': 2,
        'offset': offset,
        'hasMore': false,
        'matches': [
          {
            'line': 220,
            'excerpt': '玉藻好美的身影消失在走廊尽头。',
            'matchedTerms': ['玉藻好美'],
            'occurrences': 1,
          },
        ],
      };
    }
    final sLine = startLine ?? 1;
    if (sLine == 1) {
      return {
        'fileId': id,
        'text': 'def main():\n    pass',
        'startLine': 1,
        'endLine': 150,
        'totalLines': 300,
        'hasMore': true,
        'nextStartLine': 151,
      };
    }
    if (sLine == 40) {
      return {
        'fileId': id,
        'text': 'def run_sync():\n    print("大小姐在雨夜出现")',
        'startLine': 40,
        'endLine': 80,
        'totalLines': 300,
        'hasMore': false,
      };
    }
    return {
      'fileId': id,
      'text': 'def tail():\n    return True',
      'startLine': sLine,
      'endLine': 300,
      'totalLines': 300,
      'hasMore': false,
    };
  }

  @override
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  }) async => Uint8List.fromList(utf8.encode('<h1>HTML ready</h1>'));

  final exportedIds = <String>[];

  @override
  Future<String?> exportFile(String id) async {
    exportedIds.add(id);
    return '已保存到 /tmp/$id';
  }

  @override
  Future<void> mark(
    String id,
    int position, {
    String? label,
    String? sessionId,
  }) async {
    marked.add(position);
  }

  @override
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
    String? category,
    String? sort,
  }) async {
    final normalized = query?.trim().toLowerCase() ?? '';
    final matched = normalized.isEmpty
        ? files
        : files
              .where(
                (f) => (f['name'] as String).toLowerCase().contains(normalized),
              )
              .toList();
    final filtered = category == null || category == 'all'
        ? matched
        : matched.where((f) {
            final kind = f['kind'] as String?;
            return switch (category) {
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
          }).toList();
    final sorted = [...filtered];
    if (sort == 'name_asc') {
      sorted.sort(
        (a, b) => (a['name'] as String).toLowerCase().compareTo(
          (b['name'] as String).toLowerCase(),
        ),
      );
    } else if (sort == 'size_desc') {
      sorted.sort(
        (a, b) => ((b['bytes'] as int?) ?? 0).compareTo(
          (a['bytes'] as int?) ?? 0,
        ),
      );
    }
    final totalBytes = files.fold<int>(
      0,
      (sum, f) => sum + ((f['bytes'] as int?) ?? 0),
    );
    return {
      'files': sorted,
      'total': sorted.length,
      'totalBytes': totalBytes,
      'nextOffset': null,
    };
  }

  @override
  Future<Map<String, Object?>> renameFile(String id, String name) async {
    final idx = files.indexWhere((f) => f['fileId'] == id);
    if (idx < 0) throw const FormatException('文件不存在');
    final updated = <String, Object?>{
      ...files[idx],
      'name': name,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    files[idx] = updated;
    return updated;
  }

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
    bool overwrite = false,
    Map<String, Object?>? provenance,
  }) async {
    savedNotes.add((name: name, content: content));
    final entry = <String, Object?>{
      'fileId': 'f-note-${savedNotes.length}',
      'name': name,
      'kind': 'text',
      'bytes': content.length,
      'position': 0,
      'originalAvailable': true,
    };
    files.insert(0, entry);
    return entry;
  }

  @override
  Future<PlanningOcrStatus> ocrStatus() async => (
    available: true,
    offlineReady: true,
    engine: '测试 OCR',
    languages: const ['中文'],
    sizeHint: '',
    note: '',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('HTML 交付可在聊天内嵌入预览，平台不可用时回退为源码', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlanningHtmlInlinePreview(
              library: _FakeWorkspaceLibrary(),
              fileId: 'f-html',
              title: 'prototype.html',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('HTML 源码'), findsOneWidget);
    expect(find.textContaining('HTML ready'), findsOneWidget);
    expect(find.textContaining('当前平台暂不支持内置网页渲染'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('资料空间渲染 6 个分类芯片并按类型筛选任意格式文件', (tester) async {
    final library = _FakeWorkspaceLibrary();
    Map<String, Object?>? referenced;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(
            library: library,
            embedded: true,
            onReferenceFile: (file) => referenced = file,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ['全部', '文档', '表格与演示', '文本与代码', '图像', '其他文件']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('architecture.pdf'), findsOneWidget);
    expect(find.text('budget.xlsx'), findsOneWidget);
    expect(find.text('main.py'), findsOneWidget);
    expect(find.text('wireframe.png'), findsOneWidget);
    expect(find.text('backup.zip'), findsOneWidget);
    // 列表页不再展示误导性的全局 OCR 状态横幅。
    expect(find.textContaining('测试 OCR'), findsNothing);
    expect(find.textContaining('离线可用'), findsNothing);
    // 代码文件显示“代码”与扩展名无关的分页提示被彻底移除。
    expect(find.textContaining('第 1 段'), findsNothing);

    await tester.tap(find.byKey(const Key('library-filter-document')));
    await tester.pumpAndSettle();
    expect(find.text('architecture.pdf'), findsOneWidget);
    expect(find.text('main.py'), findsNothing);
    expect(find.text('backup.zip'), findsNothing);

    await tester.tap(find.byKey(const Key('library-filter-sheetOrSlide')));
    await tester.pumpAndSettle();
    expect(find.text('budget.xlsx'), findsOneWidget);
    expect(find.text('architecture.pdf'), findsNothing);

    await tester.tap(find.byKey(const Key('library-filter-text')));
    await tester.pumpAndSettle();
    expect(find.text('main.py'), findsOneWidget);
    expect(find.text('wireframe.png'), findsNothing);

    await tester.tap(find.byKey(const Key('library-filter-image')));
    await tester.pumpAndSettle();
    expect(find.text('wireframe.png'), findsOneWidget);
    expect(find.text('main.py'), findsNothing);

    await tester.tap(find.byKey(const Key('library-filter-other')));
    await tester.pumpAndSettle();
    expect(find.text('backup.zip'), findsOneWidget);
    // 列表页不再展示误导性的全局 OCR 状态横幅。
    expect(find.textContaining('测试 OCR'), findsNothing);
    expect(find.textContaining('离线可用'), findsNothing);
    // 代码文件显示“代码”与扩展名无关的分页提示被彻底移除。
    expect(find.textContaining('第 1 段'), findsNothing);
    expect(find.text('wireframe.png'), findsNothing);

    await tester.tap(find.byTooltip('引用到对话'));
    await tester.pumpAndSettle();
    expect(referenced?['fileId'], 'f-bin');
  });

  testWidgets('新建笔记保存到资料空间并刷新列表', (tester) async {
    final library = _FakeWorkspaceLibrary();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(library: library, embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('library-new-note-button')));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'meeting-notes');
    await tester.enterText(fields.at(2), '本周重点清单');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(library.savedNotes, hasLength(1));
    expect(library.savedNotes.single.name, 'meeting-notes.md');
    expect(library.savedNotes.single.content, '本周重点清单');
    expect(find.text('meeting-notes.md'), findsOneWidget);
  });

  testWidgets('代码文件连续阅读器展示符号大纲、继续加载、导出和多命中搜索翻页', (tester) async {
    final library = _FakeWorkspaceLibrary();
    library.files[2] = {
      ...library.files[2],
      'extension': 'py',
      'lines': 300,
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(library: library, embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('代码 · 512 B · 300 行'), findsOneWidget);
    expect(find.textContaining('第 1 段'), findsNothing);

    // 列表项右侧下载按钮直接导出。
    await tester.tap(find.byKey(const Key('library-export-f-text')));
    await tester.pumpAndSettle();
    expect(library.exportedIds, ['f-text']);

    await tester.tap(find.text('main.py'));
    await tester.pumpAndSettle();

    expect(library.ensureIndexRequests.first, isTrue);
    expect(find.textContaining('共 300 行 · 1.2 万字'), findsOneWidget);
    expect(find.text('符号大纲'), findsOneWidget);
    expect(find.textContaining('第 1 段 / 3'), findsNothing);

    // 连续加载后续内容拼接显示。
    await tester.tap(find.byKey(const Key('library-text-load-more')));
    await tester.pumpAndSettle();
    expect(find.textContaining('def main():'), findsOneWidget);
    expect(find.textContaining('def tail():'), findsOneWidget);

    // 打开符号大纲跳转到对应行。
    await tester.tap(find.text('符号大纲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('def run_sync'));
    await tester.pumpAndSettle();
    expect(find.textContaining('大小姐在雨夜出现'), findsOneWidget);

    // 检索支持“加载更多匹配”并点击跳转。
    await tester.enterText(
      find.widgetWithText(TextField, '查找正文（空格分隔多个关键词）'),
      '大小姐 玉藻好美',
    );
    await tester.tap(find.byTooltip('查找'));
    await tester.pumpAndSettle();
    expect(find.textContaining('找到 2 处匹配'), findsOneWidget);
    expect(find.byKey(const Key('library-search-match-0')), findsOneWidget);
    expect(find.byKey(const Key('library-search-load-more')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library-search-load-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-search-match-1')), findsOneWidget);
    expect(find.byKey(const Key('library-search-load-more')), findsNothing);

    await tester.tap(find.byKey(const Key('library-search-match-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('大小姐在雨夜出现'), findsOneWidget);
  });

  testWidgets('打开二进制资料展示降级说明且不写阅读位置', (tester) async {
    final library = _FakeWorkspaceLibrary();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(library: library, embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('backup.zip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('backup.zip').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('原件已安全保存在个人资料库工作空间'), findsOneWidget);
    expect(library.marked, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('宽屏下双栏展示工作空间列表，阅读器左侧常驻展开符号大纲', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final library = _FakeWorkspaceLibrary();
    library.files[2] = {
      ...library.files[2],
      'extension': 'py',
      'lines': 300,
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(library: library, embedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('architecture.pdf'), findsOneWidget);
    expect(find.text('main.py'), findsOneWidget);
    expect(find.text('backup.zip'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('main.py'));
    await tester.pumpAndSettle();

    // 宽屏阅读器左侧边栏常驻并直接展开符号大纲，无需点击展开即可点击跳转。
    expect(find.byKey(const Key('library-reader-sidebar')), findsOneWidget);
    expect(find.text('符号大纲'), findsOneWidget);
    expect(find.text('def run_sync'), findsOneWidget);

    await tester.tap(find.text('def run_sync'));
    await tester.pumpAndSettle();
    expect(find.textContaining('大小姐在雨夜出现'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('formatJsonPreview 支持标准 JSON、含分隔符的分段 JSON 与非法文本降级', () {
    final standard = formatJsonPreview('{"a":1,"b":[2,3]}');
    expect(standard.formatted, isTrue);
    expect(standard.segmented, isFalse);
    expect(standard.text, contains('\n  "a": 1,'));

    final segmented = formatJsonPreview(
      '{"capturedAt":"2026-10-29"}\n=====SPLIT=====\n{"tt":{"list":[{"id":"1"}]}}',
    );
    expect(segmented.formatted, isTrue);
    expect(segmented.segmented, isTrue);
    expect(segmented.text, contains('=====SPLIT====='));
    expect(segmented.text, contains('\n  "tt": {'));

    final invalid = formatJsonPreview('plain text not json');
    expect(invalid.formatted, isFalse);
    expect(invalid.error, isNotNull);
  });

  testWidgets('Markdown 默认渲染预览并支持切换源码，JSON 默认格式化并支持切换原文', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                LibraryTextPreviewCard(
                  text: '# 标题一\n\n- 列表项 A',
                  title: '大纲.md',
                  extension: 'md',
                  isCode: false,
                ),
                LibraryTextPreviewCard(
                  text: '{"k":1,"nested":{"ok":true}}',
                  title: 'raw_dump.json',
                  extension: 'json',
                  isCode: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Markdown 默认处于预览模式，使用 AssistantMarkdown 渲染。
    expect(find.byType(AssistantMarkdown), findsOneWidget);
    await tester.tap(find.byKey(const Key('library-md-source-tab')));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantMarkdown), findsNothing);
    expect(find.textContaining('# 标题一'), findsOneWidget);

    // JSON 默认已格式化并显示“已格式化”状态，点击“原文”可切回单行。
    expect(find.textContaining('已格式化'), findsOneWidget);
    await tester.tap(find.byKey(const Key('library-json-raw-tab')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已格式化'), findsNothing);
    expect(find.textContaining('{"k":1,"nested":{"ok":true}}'), findsOneWidget);
  });

  testWidgets('长按资料卡片进入多选模式并批量引用多个文件到对话', (tester) async {
    final library = _FakeWorkspaceLibrary();
    List<Map<String, Object?>>? referenced;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: PlanningLibraryWorkspace(
            library: library,
            embedded: true,
            onReferenceFiles: (files) => referenced = files,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 长按第一个文件进入多选模式并自动选中。
    await tester.longPress(find.text('architecture.pdf'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-batch-bar')), findsOneWidget);
    expect(find.text('已选 1 个文件'), findsOneWidget);

    // 点选第二个文件累加选中。
    await tester.tap(find.text('main.py'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个文件'), findsOneWidget);

    // 点击批量引用回调。
    await tester.tap(find.byKey(const Key('library-batch-reference')));
    await tester.pumpAndSettle();
    expect(referenced, isNotNull);
    expect(referenced!.map((f) => f['name']).toList(), [
      'architecture.pdf',
      'main.py',
    ]);
    // 完成后自动退出多选模式。
    expect(find.byKey(const Key('library-batch-bar')), findsNothing);
  });
}
