import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/layout/ui_scale_scope.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/theme/app_settings_scopes.dart';

import '../../support/me_fakes.dart';

Widget _host(UiScaleSettings settings, {required Widget child}) =>
    ListenableBuilder(
      listenable: settings,
      builder: (_, _) => MaterialApp(
        theme: AppTheme.light,
        home: UiScaleScope(
          factor: settings.factor,
          child: UiScaleSettingsScope(settings: settings, child: child),
        ),
      ),
    );

void main() {
  testWidgets('设置页显示默认中档，选择小档后保存并更新尾部当前值', (tester) async {
    String? saved;
    final settings = UiScaleSettings(
      read: () async => saved,
      write: (value) async => saved = value,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      _host(
        settings,
        child: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('app-ui-scale'));
    expect(row, findsOneWidget);
    expect(find.text('界面比例'), findsOneWidget);
    expect(find.text('小更紧凑，高更宽松'), findsNothing);
    expect(find.descendant(of: row, matching: find.text('中')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('help-界面比例')));
    await tester.pumpAndSettle();
    expect(find.text('小更紧凑，高更宽松'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(row);
    await tester.pumpAndSettle();
    for (final preference in UiScalePreference.values) {
      expect(
        find.byKey(ValueKey('ui-scale-option-${preference.name}')),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const ValueKey('ui-scale-option-small')));
    await tester.pumpAndSettle();
    expect(saved, 'small');
    expect(settings.preference, UiScalePreference.small);
    expect(find.descendant(of: row, matching: find.text('小')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('保存失败保留中档并显示错误', (tester) async {
    final settings = UiScaleSettings(
      read: () async => null,
      write: (_) async => throw StateError('disk'),
    );
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      _host(
        settings,
        child: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('app-ui-scale'));
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ui-scale-option-small')));
    await tester.pumpAndSettle();

    expect(settings.preference, UiScalePreference.medium);
    expect(find.text('界面比例设置未保存，请重试'), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('中')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换比例后作用域系数与设置页读取值一致', (tester) async {
    String? saved;
    final settings = UiScaleSettings(
      read: () async => saved,
      write: (value) async => saved = value,
    );
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      _host(
        settings,
        child: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(const Key('app-ui-scale'));
    expect(
      UiScaleScope.factorOf(tester.element(row)),
      UiScalePreference.medium.factor,
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ui-scale-option-high')));
    await tester.pumpAndSettle();

    expect(saved, 'high');
    expect(settings.preference, UiScalePreference.high);
    expect(
      UiScaleScope.factorOf(tester.element(row)),
      UiScalePreference.high.factor,
    );
    expect(
      find.descendant(of: row, matching: find.text('高')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
