import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/assistant_scope_page.dart';

class _Result<T> {
  T? value;
}

List<AssistantConversationSummary> _conversations() => [
  AssistantConversationSummary(
    id: 's1',
    title: '论文写作',
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 2, 10),
    folderName: '课程',
  ),
  AssistantConversationSummary(
    id: 's2',
    title: '项目排期',
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 3, 9),
  ),
];

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<_Result<AssistantScope>> _openScope(
  WidgetTester tester, {
  AssistantScope initial = const AssistantScope(),
}) async {
  final result = _Result<AssistantScope>();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('open-scope'),
              onPressed: () async {
                result.value = await Navigator.of(context).push<AssistantScope>(
                  MaterialPageRoute(
                    builder: (_) => AssistantScopePage(
                      initial: initial,
                      conversations: _conversations(),
                    ),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-scope')));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('指定会话支持搜索多选且空选不可提交', (tester) async {
    _useLargeSurface(tester);
    final result = await _openScope(tester);

    for (final mode in AssistantScopeMode.values) {
      expect(
        find.byKey(Key('assistant-scope-mode-${mode.name}')),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const Key('assistant-scope-mode-sessions')));
    await tester.pumpAndSettle();

    FilledButton confirm() => tester.widget<FilledButton>(
      find.byKey(const Key('assistant-scope-confirm')),
    );
    expect(confirm().onPressed, isNull);
    expect(find.textContaining('至少选择一个会话'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('assistant-scope-search')),
      '论文',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-scope-session-s1')), findsOneWidget);
    expect(find.byKey(const Key('assistant-scope-session-s2')), findsNothing);

    await tester.tap(find.byKey(const Key('assistant-scope-session-s1')));
    await tester.pumpAndSettle();
    expect(confirm().onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('assistant-scope-confirm')));
    await tester.pumpAndSettle();
    expect(result.value, isNotNull);
    expect(result.value!.mode, AssistantScopeMode.sessions);
    expect(result.value!.sessionIds, {'s1'});
  });

  testWidgets('按文件夹范围保留未分组选项并可提交', (tester) async {
    _useLargeSurface(tester);
    final result = await _openScope(
      tester,
      initial: const AssistantScope(mode: AssistantScopeMode.folders),
    );

    expect(find.byKey(const Key('assistant-scope-folder-课程')), findsOneWidget);
    expect(
      find.byKey(const Key('assistant-scope-folder-ungrouped')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('assistant-scope-folder-课程')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-scope-confirm')));
    await tester.pumpAndSettle();

    expect(result.value!.mode, AssistantScopeMode.folders);
    expect(result.value!.folders, {'课程'});
  });

  testWidgets('最近时段范围提交保留起止时间', (tester) async {
    _useLargeSurface(tester);
    final from = DateTime(2026, 12, 1);
    final to = DateTime(2026, 12, 31, 23, 59, 59, 999);
    final result = await _openScope(
      tester,
      initial: AssistantScope(
        mode: AssistantScopeMode.range,
        from: from,
        to: to,
      ),
    );

    expect(find.byKey(const Key('assistant-scope-from')), findsOneWidget);
    expect(find.byKey(const Key('assistant-scope-to')), findsOneWidget);
    expect(find.text('2026-12-01'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant-scope-confirm')));
    await tester.pumpAndSettle();
    expect(result.value!.mode, AssistantScopeMode.range);
    expect(result.value!.from, from);
    expect(result.value!.to, to);
  });
}
