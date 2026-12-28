import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/appearance_preferences_sheets.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';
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

  testWidgets('搜索直达对应动效标签，并在原处修改分页开关', (tester) async {
    final settings = MotionSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (_, child) =>
            MotionSettingsHost(settings: settings, child: child!),
        home: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-search-toggle')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('settings-search-field'));
    await tester.enterText(field, '动画曲线');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-search-hit-motionCurve')));
    await tester.pumpAndSettle();
    expect(find.byType(MotionCurveSheet), findsOneWidget);
    await tester.tap(find.byKey(const Key('motion-tab-transition')));
    await tester.pumpAndSettle();
    expect(find.byType(MotionStyleSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(MotionStyleSheet))).pop();
    await tester.pumpAndSettle();
    await tester.enterText(field, '双栏');
    await tester.pumpAndSettle();
    final toggle = find.byKey(
      const Key('settings-search-hit-openSubpagesInPane'),
    );
    await tester.tap(
      find.descendant(of: toggle, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(settings.openSubpagesInPane, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.openSubpagesInPane, isTrue);
    await tester.enterText(field, '检查更新');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings-search-hit-checkUpdate')),
      findsNothing,
    );
  });
}
