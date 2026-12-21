import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:mission_book/application/assistant/planning_library.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_code_block.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown_cache.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_svg.dart';

const _source =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">'
    '<rect width="200" height="100" fill="#669966"/></svg>';

class _SvgLibrary implements PlanningLibrary {
  String source = _source;
  int reads = 0;

  @override
  Future<Uint8List?> readOriginalBytes(
    String id, {
    int maxBytes = 20 * 1024 * 1024,
  }) async {
    reads++;
    expect(maxBytes, assistantSvgPreviewMaxBytes);
    return Uint8List.fromList(utf8.encode(source));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('只提升完整 SVG，未完成的流式源码和普通 XML 保留原样', () {
    final cache = AssistantMarkdownAstCache();
    expect(isAssistantSvgSource(_source), isTrue);
    expect(isAssistantSvgSource('<svg><rect/>'), isFalse);
    expect(isAssistantSvgSource('<document/>'), isFalse);
    expect(isAssistantSvgSource('<svg/>\n<svg/>'), isFalse);
    for (final language in ['svg', 'xml', 'html', '']) {
      final nodes = cache.parse('```$language\n$_source\n```');
      expect((nodes.single as md.Element).tag, 'missionbook-svg');
    }
    expect((cache.parse(_source).single as md.Element).tag, 'missionbook-svg');
    expect(
      (cache.parse('```svg\n<svg><rect/>').single as md.Element).tag,
      'pre',
    );
  });

  for (final language in ['', 'svg', 'xml']) {
    final source = language.isEmpty ? _source : '```$language\n$_source\n```';
    testWidgets('消息正文直接渲染 SVG 并可切换源码 $language', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(child: AssistantMarkdown(text: source)),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AssistantSvgPreview), findsOneWidget);
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.byType(AssistantCodeBlock), findsNothing);
      await tester.tap(find.byKey(const Key('assistant-svg-toggle-source')));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantCodeBlock), findsOneWidget);
      expect(
        tester
            .widget<AssistantCodeBlock>(find.byType(AssistantCodeBlock))
            .source
            .trim(),
        _source,
      );
      expect(find.byKey(const Key('assistant-code-copy')), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant-svg-toggle-source')));
      await tester.pumpAndSettle();
      expect(find.byType(SvgPicture), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('资料库 SVG 在聊天中读取原件并按版本刷新，重建不重复读取', (tester) async {
    final library = _SvgLibrary();
    Future<void> mount(String version) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: LibrarySvgInlinePreview(
            library: library,
            fileId: 'svg-1',
            revision: version,
          ),
        ),
      ),
    );
    await mount('v1');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(library.reads, 1);
    await mount('v1');
    await tester.pumpAndSettle();
    expect(library.reads, 1);
    library.source = _source.replaceAll('669966', '996699');
    await mount('v2');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(library.reads, 2);
    expect(
      tester
          .widget<AssistantSvgPreview>(find.byType(AssistantSvgPreview))
          .source,
      library.source,
    );
    expect(tester.takeException(), isNull);
  });
}
