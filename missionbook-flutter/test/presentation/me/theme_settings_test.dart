import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/theme/app_settings_scopes.dart';

import '../../support/me_fakes.dart';

Widget _host(ThemeSettings settings, {required Widget child}) =>
    ListenableBuilder(
      listenable: settings,
      builder: (_, _) => MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: settings.preference.themeMode,
        home: ThemeSettingsScope(settings: settings, child: child),
      ),
    );

void main() {
  test('浅色与深色主题各自携带匹配的色板与文字颜色', () {
    expect(AppTheme.light.extension<AppColors>(), AppColors.light);
    expect(AppTheme.dark.extension<AppColors>(), AppColors.dark);
    expect(AppTheme.dark.brightness, Brightness.dark);
    expect(
      AppTheme.dark.textTheme.bodyLarge?.color,
      AppColors.dark.textPrimary,
    );
    expect(
      AppTheme.dark.textTheme.bodyMedium?.color,
      AppColors.dark.textSecondary,
    );
    expect(AppTheme.light.colorScheme.brightness, Brightness.light);
    expect(AppTheme.dark.scaffoldBackgroundColor, AppColors.dark.background);
  });

  testWidgets('设置页外观入口选择深色后整树切换色板', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    String? saved;
    final settings = ThemeSettings(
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
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('系统当前为浅色'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-外观')));
    await tester.pumpAndSettle();
    expect(find.text('系统当前为浅色'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    final pageContext = tester.element(find.byType(SettingsPage));
    expect(Theme.of(pageContext).brightness, Brightness.light);
    expect(Theme.of(pageContext).extension<AppColors>(), AppColors.light);

    await tester.tap(find.byKey(const ValueKey('app-theme-system')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-option-dark')), findsOneWidget);
    expect(find.byKey(const ValueKey('theme-option-light')), findsOneWidget);
    expect(find.byKey(const ValueKey('theme-option-system')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('theme-option-dark')));
    await tester.pumpAndSettle();
    expect(saved, 'dark');
    expect(settings.preference, ThemePreference.dark);
    expect(Theme.of(pageContext).brightness, Brightness.dark);
    expect(Theme.of(pageContext).extension<AppColors>(), AppColors.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('跟随系统时随设备明暗即时生效', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final settings = ThemeSettings(read: () async => null, write: (_) async {});
    addTearDown(settings.dispose);
    await settings.load();
    await tester.pumpWidget(
      _host(
        settings,
        child: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();
    final pageContext = tester.element(find.byType(SettingsPage));
    expect(settings.preference, ThemePreference.system);
    expect(find.text('系统当前为深色'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-外观')));
    await tester.pumpAndSettle();
    expect(find.text('系统当前为深色'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(Theme.of(pageContext).brightness, Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(Theme.of(pageContext).brightness, Brightness.light);
    await tester.tap(find.byKey(const ValueKey('app-theme-system')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-option-system')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('保存失败时保持当前外观并展示原因', (tester) async {
    final settings = ThemeSettings(
      read: () async => 'light',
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
    await tester.tap(find.byKey(const ValueKey('app-theme-light')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-option-dark')));
    await tester.pumpAndSettle();
    expect(settings.preference, ThemePreference.light);
    expect(tester.element(find.byType(SettingsPage)), isNotNull);
    expect(find.text('外观设置未保存，请重试'), findsWidgets);
    expect(
      Theme.of(tester.element(find.byType(SettingsPage))).brightness,
      Brightness.light,
    );
    expect(tester.takeException(), isNull);
  });
}
