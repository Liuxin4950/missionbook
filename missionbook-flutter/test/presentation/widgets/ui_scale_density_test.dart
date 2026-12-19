import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/layout/ui_scale_scope.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';
import 'package:mission_book/presentation/widgets/app_settings_widgets.dart';

Widget _host({double? factor, required Widget child}) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(
    body: Center(
      child: factor == null
          ? child
          : UiScaleScope(factor: factor, child: child),
    ),
  ),
);

Widget _settingsRow() => AppSettingsRow(
  icon: Icons.aspect_ratio_outlined,
  title: '界面比例',
  help: '小更紧凑，高更宽松',
  value: '中',
  trailing: const Icon(Icons.chevron_right_rounded),
  onTap: () {},
);

Widget _sectionCard() => const AppSectionCard(child: Text('分区内容'));

EdgeInsets _cardPadding(WidgetTester tester) =>
    tester
            .widget<Padding>(
              find
                  .descendant(
                    of: find.byType(AppSectionCard),
                    matching: find.byType(Padding),
                  )
                  .last,
            )
            .padding
        as EdgeInsets;

void main() {
  testWidgets('0.9 比例下设置行更矮、卡片内边距更小', (tester) async {
    await tester.pumpWidget(_host(child: _settingsRow()));
    final defaultRowHeight = tester.getSize(find.byType(AppSettingsRow)).height;

    await tester.pumpWidget(_host(factor: .9, child: _settingsRow()));
    final compactRowHeight = tester.getSize(find.byType(AppSettingsRow)).height;
    expect(compactRowHeight, lessThan(defaultRowHeight));
    expect(compactRowHeight, greaterThanOrEqualTo(48));

    await tester.pumpWidget(_host(child: _sectionCard()));
    final defaultPadding = _cardPadding(tester);
    await tester.pumpWidget(_host(factor: .9, child: _sectionCard()));
    final compactPadding = _cardPadding(tester);
    expect(compactPadding.left, lessThan(defaultPadding.left));
    expect(compactPadding.top, lessThan(defaultPadding.top));
  });

  testWidgets('1.0 比例与没有作用域时的默认视觉一致', (tester) async {
    await tester.pumpWidget(_host(child: _settingsRow()));
    final defaultRowHeight = tester.getSize(find.byType(AppSettingsRow)).height;
    await tester.pumpWidget(_host(factor: 1.0, child: _settingsRow()));
    expect(
      tester.getSize(find.byType(AppSettingsRow)).height,
      defaultRowHeight,
    );

    await tester.pumpWidget(_host(child: _sectionCard()));
    final defaultPadding = _cardPadding(tester);
    await tester.pumpWidget(_host(factor: 1.0, child: _sectionCard()));
    expect(_cardPadding(tester), defaultPadding);
  });
}
