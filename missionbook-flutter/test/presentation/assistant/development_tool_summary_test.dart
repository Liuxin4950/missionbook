import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_tool_summary.dart';

ToolChatItem _tool({
  required String name,
  String arguments = '',
  String resultText = '',
  ToolStatus status = ToolStatus.succeeded,
}) => ToolChatItem(
  callId: 'c1',
  name: name,
  arguments: arguments,
  resultParts: resultText.isEmpty ? const [] : [TextPart(resultText)],
  status: status,
);

void main() {
  test('命令工具解析首行命令与最后一个退出码', () {
    final summary = developmentToolSummary(
      _tool(
        name: 'shell_exec',
        arguments: '{"command":"flutter test\\n--reporter expanded"}',
        resultText: 'exit code 0\nlater exited with code 2',
      ),
    );
    expect(summary, isNotNull);
    expect(summary!.title, 'flutter test');
    expect(summary.exitCode, 2);
  });

  test('搜索工具提取 pattern 并单遍统计非空命中行数', () {
    final summary = developmentToolSummary(
      _tool(
        name: 'grep_search',
        arguments: '{"pattern":"DevelopmentDock"}',
        resultText: 'a.dart:1\r\n   \n\nb.dart:2\n',
      ),
    );
    expect(summary, isNotNull);
    expect(summary!.title, 'DevelopmentDock');
    expect(summary.badge, '2 命中');
  });

  test('读文件工具提取路径并统计行数，不重复工具名', () {
    final summary = developmentToolSummary(
      _tool(
        name: 'read_file',
        arguments: '{"file_path":"lib/main.dart"}',
        resultText: 'line1\nline2\nline3\n',
      ),
    );
    expect(summary, isNotNull);
    expect(summary!.title, 'lib/main.dart');
    expect(summary.badge, '3 行');
    expect(isDevelopmentReadTool('read_file'), isTrue);
    expect(extractDevelopmentToolPath('{"path":"a/b.dart"}'), 'a/b.dart');
  });

  test('半截流式 JSON 安全回退，编辑/未知工具返回 null', () {
    final partial = developmentToolSummary(
      _tool(name: 'read', arguments: '{"path":"lib/a', resultText: ''),
    );
    expect(partial?.title, isNull);
    expect(partial?.badge, '0 行');

    expect(developmentToolSummary(_tool(name: 'edit_file')), isNull);
    expect(developmentToolSummary(_tool(name: 'custom_tool')), isNull);
  });

  testWidgets('摘要条按退出码与徽章正确渲染', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentToolSummaryStrip(
            item: _tool(
              name: 'bash',
              arguments: '{"cmd":"dart analyze"}',
              resultText: 'exited with code 1',
            ),
          ),
        ),
      ),
    );

    expect(find.text('dart analyze'), findsOneWidget);
    expect(find.text('exit 1'), findsOneWidget);
  });
}
