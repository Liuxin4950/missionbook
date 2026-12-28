import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/data_backup_page.dart';
import 'package:mission_book/presentation/me/settings_page.dart';

import '../../support/me_fakes.dart';

void main() {
  testWidgets('设置页顶部搜索按钮可展开搜索框并按关键词直达子页', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-search-field')), findsNothing);
    await tester.tap(find.byKey(const Key('settings-search-toggle')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('settings-search-field')),
      'zip',
    );
    await tester.pumpAndSettle();

    final hit = find.byKey(const Key('settings-search-hit-dataBackup'));
    expect(hit, findsOneWidget);
    await tester.tap(hit);
    await tester.pumpAndSettle();

    expect(find.byType(DataBackupPage), findsOneWidget);
  });
}
