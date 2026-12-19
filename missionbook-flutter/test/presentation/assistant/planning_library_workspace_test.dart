import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/planning_library_page.dart';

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
      'parts': 3,
      'characters': 12000,
      'lines': 300,
      'outline': [
        {'title': '第一章 雨夜', 'offset': 1, 'line': 40, 'depth': 0},
      ],
    };
  }

  @override
  Future<Map<String, Object?>> read(
    String id,
    int offset,
    String? query, {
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
      return {
        'fileId': id,
        'found': true,
        'totalMatches': 2,
        'matches': [
          {
            'offset': 1,
            'line': 40,
            'excerpt': '大小姐在雨夜出现，玉藻好美站在门口。',
            'matchedTerms': ['大小姐'],
            'occurrences': 1,
          },
          {
            'offset': 2,
            'line': 220,
            'excerpt': '玉藻好美的身影消失在走廊尽头。',
            'matchedTerms': ['玉藻好美'],
            'occurrences': 1,
          },
        ],
      };
    }
    return {
      'fileId': id,
      'offset': offset,
      'text': offset == 1 ? '第一章 雨夜\n大小姐在雨夜出现。' : '第${offset + 1}段正文',
      'lineStart': offset * 100 + 1,
      'lineEnd': offset * 100 + 50,
      'parts': 3,
      'characters': 12000,
      'lines': 300,
      if (offset + 1 < 3) 'nextOffset': offset + 1,
    };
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
  }) async {
    final normalized = query?.trim().toLowerCase() ?? '';
    final matched = normalized.isEmpty
        ? files
        : files
              .where(
                (f) => (f['name'] as String).toLowerCase().contains(normalized),
              )
              .toList();
    return {'files': matched, 'nextOffset': null};
  }

  @override
  Future<Map<String, Object?>> saveTextFile(
    String name,
    String content, {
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

  testWidgets('文本资料阅读器展示分段统计、目录和多命中检索结果', (tester) async {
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

    await tester.tap(find.text('main.py'));
    await tester.pumpAndSettle();

    expect(library.ensureIndexRequests.first, isTrue);
    expect(find.textContaining('共 3 段'), findsOneWidget);
    expect(find.textContaining('300 行'), findsOneWidget);
    expect(find.text('目录'), findsOneWidget);
    expect(find.textContaining('第 1 段 / 3'), findsOneWidget);

    // 打开目录跳转到对应段。
    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一章 雨夜'));
    await tester.pumpAndSettle();
    expect(find.textContaining('大小姐在雨夜出现'), findsOneWidget);
    expect(library.marked, contains(1));

    // 检索返回多条命中，点击命中进入对应段。
    await tester.enterText(
      find.widgetWithText(TextField, '查找正文（空格分隔多个关键词）'),
      '大小姐 玉藻好美',
    );
    await tester.tap(find.byTooltip('查找'));
    await tester.pumpAndSettle();
    expect(find.textContaining('找到 2 处匹配'), findsOneWidget);
    expect(find.byKey(const Key('library-search-match-0')), findsOneWidget);
    expect(find.byKey(const Key('library-search-match-1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library-search-match-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('大小姐在雨夜出现'), findsOneWidget);
    expect(library.marked.last, 1);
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

    await tester.tap(find.text('backup.zip'));
    await tester.pumpAndSettle();
    expect(find.textContaining('原件已安全保存在个人资料库工作空间'), findsOneWidget);
    expect(library.marked, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
