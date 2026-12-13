import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_diff.dart';

ToolChatItem _tool({
  required String name,
  String arguments = '',
  String resultText = '',
}) => ToolChatItem(
  callId: 'c1',
  name: name,
  arguments: arguments,
  resultParts: resultText.isEmpty ? const [] : [TextPart(resultText)],
  status: ToolStatus.succeeded,
);

void main() {
  test('单文件 edit/write 提取增删统计', () {
    final edit = extractDevelopmentFileChanges(
      _tool(
        name: 'edit_file',
        arguments:
            '{"file_path":"lib/a.dart","old_string":"old1\\nold2","new_string":"new1"}',
      ),
    );
    expect(edit, hasLength(1));
    expect(edit.single.path, 'lib/a.dart');
    expect(edit.single.added, 1);
    expect(edit.single.removed, 2);

    final write = extractDevelopmentFileChanges(
      _tool(
        name: 'write_file',
        arguments: '{"path":"lib/b.dart","content":"a\\nb\\n"}',
      ),
    );
    expect(write.single.added, 2);
    expect(write.single.removed, 0);
  });

  test('apply_patch 解析 Update / Add / Delete 三类文件指令', () {
    const patch = '''
*** Begin Patch
*** Update File: lib/a.dart
@@ -1 +1 @@
-old
+new
*** Add File: lib/new.dart
+hello
+world
*** Delete File: lib/obsolete.dart
*** End Patch
''';
    final changes = extractDevelopmentFileChanges(
      _tool(name: 'apply_patch', arguments: patch),
    );
    expect(changes.map((c) => c.path).toList(), [
      'lib/a.dart',
      'lib/new.dart',
      'lib/obsolete.dart',
    ]);
    expect(changes[0].added, 1);
    expect(changes[0].removed, 1);
    expect(changes[1].added, 2);
    expect(changes[2].diff, isNull);
  });

  test('标准 git unified diff 支持新建文件 --- /dev/null', () {
    const gitDiff = '''
diff --git a/lib/fresh.dart b/lib/fresh.dart
new file mode 100644
--- /dev/null
+++ b/lib/fresh.dart
@@ -0,0 +1,2 @@
+void main() {}
+// done
''';
    final changes = extractDevelopmentFileChanges(
      _tool(name: 'apply_patch', resultText: gitDiff),
    );
    expect(changes, hasLength(1));
    expect(changes.single.path, 'lib/fresh.dart');
    expect(changes.single.added, 2);
    expect(changes.single.removed, 0);
  });

  testWidgets('改动卡最多展示 5 项并提供查看全部，diff 页可切换文件', (tester) async {
    final changes = [
      for (var i = 1; i <= 6; i++)
        DevelopmentFileChange(
          path: 'lib/f$i.dart',
          added: i,
          removed: 1,
          diff: i == 6 ? null : '+line $i\n-old $i',
        ),
    ];
    DevelopmentFileChange? opened;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentChangeCard(
            changes: changes,
            onOpen: (change) => opened = change,
          ),
        ),
      ),
    );

    expect(find.text('改动了 6 个文件 +21 −6'), findsOneWidget);
    expect(find.byKey(const Key('development-change-view-all')), findsOneWidget);
    expect(find.text('lib/f5.dart'), findsOneWidget);
    expect(find.text('lib/f6.dart'), findsNothing);

    await tester.tap(find.byKey(const Key('development-change-view-all')));
    await tester.pump();
    expect(opened?.path, 'lib/f1.dart');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: DevelopmentChangeDiffPage(changes: changes, initialIndex: 0),
      ),
    );
    expect(find.text('+line 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('development-change-chip-lib/f2.dart')));
    await tester.pumpAndSettle();
    expect(find.text('+line 2'), findsOneWidget);
  });
}
