import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_file_preview.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: child),
  );

  testWidgets('空文件展示空态提示', (tester) async {
    await tester.pumpWidget(
      wrap(const DevelopmentFilePreview(title: 'empty.dart', content: '')),
    );

    expect(find.text('empty.dart'), findsOneWidget);
    expect(find.text('文件为空'), findsOneWidget);
  });

  testWidgets('展示行号、支持超长截断并可复制完整内容', (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    const content = 'line1\nline2\nline3\nline4';
    await tester.pumpWidget(
      wrap(
        const DevelopmentFilePreview(
          title: 'lib/app.dart',
          content: content,
          maxLines: 2,
        ),
      ),
    );

    expect(find.text('lib/app.dart'), findsOneWidget);
    expect(find.text('line1'), findsOneWidget);
    expect(find.text('line2'), findsOneWidget);
    expect(find.text('line3'), findsNothing);
    expect(find.text('内容过长，仅显示前 2 行'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);

    await tester.tap(find.byKey(const Key('development-file-preview-copy')));
    await tester.pump();

    expect(copiedText, content);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}
