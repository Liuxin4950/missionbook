import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/data/notifications/proactive_preferences_store.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_supervision_page.dart';

void main() {
  late Directory directory;
  late ProactivePreferencesStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('proactive_settings');
    store = FileProactivePreferencesStore(
      File('${directory.path}/proactive_preferences.json'),
    );
  });

  tearDown(() async {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } on FileSystemException {
      // Windows 偶发临时目录占用；断言已完成，清理失败不影响结果。
    }
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AssistantSupervisionPage(preferences: store),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('关闭主动助手提醒立即保存', (tester) async {
    await mount(tester);
    expect(store.value.systemNotificationsEnabled, isTrue);
    await tester.ensureVisible(
      find.byKey(const Key('assistant-proactive-notifications')),
    );
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const Key('assistant-proactive-notifications')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();

    expect(store.value.systemNotificationsEnabled, isFalse);
  });

  testWidgets('选择安静时段开始小时并保存', (tester) async {
    await mount(tester);

    final start = find.byKey(const Key('supervision-quiet-start'));
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    await tester.tap(find.text('22:00').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(store.value.quietStartHour, 22);
  });
}
