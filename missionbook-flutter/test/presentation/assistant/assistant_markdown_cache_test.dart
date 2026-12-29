import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_thinking.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown_cache.dart';

void main() {
  test('流式段落只复用确认边界，引用、围栏、列表和改写保持完整解析语义', () {
    final cache = AssistantMarkdownAstCache();
    final parser = StreamingMarkdownParser(cache);
    const first = '**本周** 目标。\n\n';
    final stable = parser.parse(first).single;
    expect(parser.parse('$first未').first, same(stable));
    for (final tail in [
      '未完',
      '[说明][a]\n\n[a]: https://example.com',
      '- 列表\n\n  继续',
      '~~~dart\n\nvalue\n~~~',
      '| a | b |\n|---|---|\n|1|2|',
    ]) {
      final text = first + tail;
      final nodes = parser.parse(text);
      expect(
        nodes.map((n) => n.textContent),
        cache.parse(text).map((n) => n.textContent),
      );
      expect(parser.parse('$text。').first, same(nodes.first));
    }
    expect(parser.parse('更正\n\n下一段').first, isNot(same(stable)));
    expect(parser.parse('更正\n\n下一段').first.textContent, '更正');
  });

  test('Markdown AST 缓存按最近使用顺序淘汰并限制容量', () {
    final cache = AssistantMarkdownAstCache(
      maxEntries: 2,
      maxWeight: 1000,
      maxSourceLength: 100,
    );
    const first = '# First\n\nOne paragraph.';
    const second = '# Second\n\nOne paragraph.';
    const third = '# Third\n\nOne paragraph.';

    final firstAst = cache.parse(first);
    cache.parse(second);
    expect(identical(firstAst, cache.parse(first)), isTrue);
    cache.parse(third);

    expect(cache.entryCount, 2);
    expect(cache.estimatedWeight, lessThanOrEqualTo(1000));
    expect(identical(firstAst, cache.parse(second)), isFalse);
    expect(cache.entryCount, 2);
  });

  test('超过单条上限的 Markdown 不进入 AST 缓存', () {
    final cache = AssistantMarkdownAstCache(
      maxEntries: 2,
      maxWeight: 1000,
      maxSourceLength: 12,
    );
    const source = 'a paragraph that is too long to retain';

    expect(identical(cache.parse(source), cache.parse(source)), isFalse);
    expect(cache.entryCount, 0);
    expect(cache.estimatedWeight, 0);
  });

  testWidgets('长 Markdown 随外层页面自然展开且保留 GFM 块内容', (tester) async {
    final filler = List.filled(20, '说明').join();
    final lastParagraph = '正文段落 99 $filler';
    final text = [
      '# 规划',
      '',
      '[资料链接](https://example.invalid/spec)',
      '',
      '| 项目 | 状态 |',
      '| --- | --- |',
      '| 同步 | 开启 |',
      '',
      '- 任务',
      '  - 子项',
      '',
      '```dart',
      'final value = 1;',
      '```',
      '',
      ...List.generate(100, (index) => '正文段落 $index $filler'),
    ].join('\n');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(child: AssistantMarkdown(text: text)),
          ),
        ),
      ),
    );

    expect(find.byType(ListView), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byType(AssistantMarkdown)).height,
      greaterThan(560),
    );
    expect(find.text('同步'), findsOneWidget);
    expect(find.text('子项'), findsOneWidget);
    expect(find.text('final value = 1;'), findsOneWidget);
    const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launcherChannel,
      (call) async {
        calls.add(call);
        return false;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcherChannel,
        null,
      ),
    );
    await tester.tap(find.text('资料链接'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'launch');
    expect(
      (calls.single.arguments as Map)['url'],
      'https://example.invalid/spec',
    );
    expect(find.text('无法打开该链接，可以复制后查看'), findsOneWidget);

    // 顶部链接失败提示也可以滚动，这里只拖动承载正文的页面。
    final list = find.ancestor(
      of: find.byType(AssistantMarkdown),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(list, const Offset(0, -10000));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains(lastParagraph),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('思考展开撑开页面，过程区域没有独立纵向滚动', (tester) async {
    final thought = List.generate(50, (index) => '思考段落 $index\n\n').join();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AssistantProcess(
              key: const ValueKey('process-height'),
              running: true,
              needsAttention: false,
              label: '正在思考',
              operationCount: 0,
              children: [
                AssistantThinking(
                  key: const ValueKey('thought-height'),
                  text: thought,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final before = tester.getSize(find.byType(AssistantProcess)).height;
    await tester.tap(find.byType(AssistantThinking));
    await tester.pump();
    expect(
      tester.getSize(find.byType(AssistantProcess)).height,
      greaterThan(before + 240),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
