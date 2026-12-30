import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/planning_library_page.dart';
import 'package:mission_book/presentation/assistant/operations/assistant_outline_editor.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';
import 'package:mission_book/presentation/widgets/app_menu.dart';

class _UxFakeLibrary implements PlanningLibrary {
  final files = <Map<String, Object?>>[
    {
      'fileId': 'f1',
      'name': 'plan.md',
      'kind': 'text',
      'bytes': 1024,
      'position': 0,
      'originalAvailable': true,
      'writable': true,
    },
  ];
  String? lastCategory;
  String? lastSort;
  String? lastRenamed;

  @override
  Future<Map<String, Object?>> list(
    int offset, {
    String? query,
    int limit = 12,
    String? category,
    String? sort,
  }) async {
    lastCategory = category;
    lastSort = sort;
    return {
      'files': files,
      'total': files.length,
      'totalBytes': 1024,
      'nextOffset': null,
    };
  }

  @override
  Future<Map<String, Object?>> renameFile(String id, String name) async {
    lastRenamed = name;
    files[0] = {...files[0], 'name': name};
    return files[0];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: child),
);

void main() {
  testWidgets('AssistantOutlineEditor 保存时保留 method/scope 路由键', (tester) async {
    Map<String, Object?>? saved;
    await tester.pumpWidget(
      _wrap(
        AssistantOutlineEditor(
          input: const {
            'method': 'post',
            'scope': 'outline',
            'title': '学习计划',
            'nodes': [
              {'key': 'n1', 'title': '基础阶段'},
            ],
          },
          onCancel: () {},
          onSave: (value) {
            saved = value;
            return null;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存提案'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!['method'], 'post');
    expect(saved!['scope'], 'outline');
    final decoded = jsonDecode(jsonEncode(saved!['nodes']));
    expect(decoded, isList);
  });

  testWidgets('PlanningLibraryWorkspace 展示容量摘要并向服务端透传分类与排序', (tester) async {
    final library = _UxFakeLibrary();
    await tester.pumpWidget(
      _wrap(PlanningLibraryWorkspace(library: library)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('library-storage-summary')), findsOneWidget);
    expect(find.textContaining('共 1 份'), findsOneWidget);
    final search = tester.widget<AppSearchField>(
      find.ancestor(
        of: find.byKey(const Key('library-search-input')),
        matching: find.byType(AppSearchField),
      ),
    );
    expect(search.dense, isTrue);

    await tester.tap(find.byKey(const Key('library-filter-text')));
    await tester.pumpAndSettle();
    expect(library.lastCategory, 'text');

    await tester.tap(find.byKey(const Key('library-sort-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library-sort-size_desc')));
    await tester.pumpAndSettle();
    expect(library.lastSort, 'size_desc');
  });

  testWidgets('PlanningLibraryWorkspace 支持重命名资料文件', (tester) async {
    final library = _UxFakeLibrary();
    await tester.pumpWidget(
      _wrap(PlanningLibraryWorkspace(library: library)),
    );
    await tester.pumpAndSettle();

    expect(
      find.ancestor(
        of: find.byTooltip('更多操作'),
        matching: find.byType(AppMenuButton<String>),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('library-rename-input')),
      'plan-v2.md',
    );
    await tester.tap(find.byKey(const Key('library-rename-confirm')));
    await tester.pumpAndSettle();

    expect(library.lastRenamed, 'plan-v2.md');
    expect(find.text('plan-v2.md'), findsOneWidget);
  });
}
