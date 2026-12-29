import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_code_block.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';
import 'package:mission_book/presentation/today/today_usage_card.dart';
import 'package:mission_book/presentation/widgets/app_common_widgets.dart';
import 'package:mission_book/presentation/widgets/app_inputs.dart';

import '../support/usage_fakes.dart';

void main() {
  testWidgets('AppSearchField 紧凑模式输入文字保持 14px 主色，提示保持次级灰', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: AppSearchField(hintText: '搜索任务', dense: true),
        ),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.style?.fontSize, AppTheme.light.textTheme.bodyLarge?.fontSize);
    expect(field.style?.color, AppColors.light.textPrimary);
    expect(field.decoration?.hintStyle?.color, AppColors.light.textSecondary);
  });

  testWidgets('AppSegmentedControl 胶囊与普通形态统一使用 labelMedium 字号', (tester) async {
    for (final pill in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AppSegmentedControl<int>(
              pill: pill,
              options: const {0: '选项一', 1: '选项二'},
              selected: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      );
      final resolved = DefaultTextStyle.of(
        tester.element(find.text('选项一')),
      ).style;
      expect(
        resolved.fontSize,
        AppTheme.light.textTheme.labelMedium?.fontSize,
        reason: 'pill=$pill',
      );
    }
  });

  testWidgets('AssistantMarkdown 链接用主色，表格与引用不用灰默认正文', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: AssistantMarkdown(
            text: '[链接](https://example.com)\n\n| 列 |\n| --- |\n| 值 |',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final linkSpans = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        linkSpans.add(span);
        span.children?.forEach(collect);
      }
    }

    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      collect(rich.text);
    }
    final linkSpan = linkSpans.firstWhere((s) => s.text == '链接');
    expect(linkSpan.style?.color, AppColors.light.primary);
    final cell = tester.widget<RichText>(
      find.descendant(of: find.byType(Table), matching: find.byType(RichText)).last,
    );
    final cellSpans = <TextSpan>[];
    void collectCell(InlineSpan span) {
      if (span is TextSpan) {
        cellSpans.add(span);
        span.children?.forEach(collectCell);
      }
    }

    collectCell(cell.text);
    final valueSpan = cellSpans.firstWhere((s) => s.text == '值');
    expect(valueSpan.style?.color, AppColors.light.textPrimary);
  });

  testWidgets('AssistantCodeBlock 普通代码用主色，数字不用 tertiary 亮柑橘', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: AssistantCodeBlock(source: 'final x = 42;', language: 'dart'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final richTexts = tester.widgetList<RichText>(find.byType(RichText));
    final spans = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        spans.add(span);
        span.children?.forEach(collect);
      }
    }

    for (final rich in richTexts) {
      collect(rich.text);
    }
    final plainSpan = spans.firstWhere((s) => s.text?.contains('x') == true);
    final numberSpan = spans.firstWhere((s) => s.text?.contains('42') == true);
    expect(plainSpan.style?.color, AppColors.light.textPrimary);
    expect(numberSpan.style?.color, AppColors.light.scheduleBlueAccent);
  });

  for (final (theme, palette) in [
    (AppTheme.light, AppColors.light),
    (AppTheme.dark, AppColors.dark),
  ]) {
    testWidgets('AppStatusBadge 全语义色在 ${theme.brightness} 保持正确前景', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: Wrap(
              children: [
                AppStatusBadge(label: '中性', tone: AppBadgeTone.neutral),
                AppStatusBadge(label: '主色', tone: AppBadgeTone.primary),
                AppStatusBadge(label: '提醒', tone: AppBadgeTone.warning),
                AppStatusBadge(label: '错误', tone: AppBadgeTone.error),
                AppStatusBadge(label: '强调', tone: AppBadgeTone.accent),
              ],
            ),
          ),
        ),
      );
      expect(
        tester.widget<Text>(find.text('强调')).style?.color,
        palette.onAccent,
      );
      expect(
        tester.widget<Text>(find.text('提醒')).style?.color,
        palette.warning,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('TodayUsageCard 详情入口满足 48dp 最小触控高度', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: TodayUsageCard(
            service: FakeUsageService(empty: true),
            date: DateTime(2026, 12, 29),
            onOpen: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final size = tester.getSize(find.byKey(const Key('today-usage-open')));
    expect(size.height, greaterThanOrEqualTo(AppMetrics.touchTargetMin));
  });
}
