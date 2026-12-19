import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_supervision_page.dart';

final class _MemoryPreferences implements ProactivePreferencesStore {
  ProactivePreferences _value = const ProactivePreferences();
  final _changes = StreamController<void>.broadcast();

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> load() async {}

  @override
  Future<void> save(ProactivePreferences value) async {
    value.validate();
    _value = value;
    _changes.add(null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mission_book/device');
  late _MemoryPreferences preferences;

  setUp(() {
    preferences = _MemoryPreferences();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'observationStatus':
              return {
                'enabled': true,
                'paused': false,
                'granted': true,
                'running': true,
              };
            case 'configureObservation':
              return {
                'enabled': call.arguments['enabled'] ?? true,
                'paused': call.arguments['paused'] ?? false,
                'granted': true,
                'running': true,
              };
            case 'supervisionApps':
              return [
                {'key': 'com.bilibili', 'label': '哔哩哔哩'},
                {'key': 'com.tencent.mm', 'label': '微信'},
              ];
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> mount(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: child,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('主动监督页可独立授权智能监督、调整频率并立即保存', (tester) async {
    await mount(
      tester,
      AssistantSupervisionPage(
        preferences: preferences,
        loadApps: () async => const [
          SupervisionAppInfo('com.bilibili', '哔哩哔哩'),
        ],
      ),
    );

    expect(find.text('主动监督'), findsOneWidget);
    expect(find.text('系统授权'), findsOneWidget);
    expect(find.text('已授权读取本机应用使用情况'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-系统授权')));
    await tester.pumpAndSettle();
    expect(find.text('已授权读取本机应用使用情况'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('supervision-model')));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();
    expect(preferences.value.supervisionModelEnabled, isTrue);

    await tester.ensureVisible(find.byType(DropdownButton<int>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('低频').last);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();
    expect(preferences.value.supervisionFrequency, 0);
    expect(preferences.value.supervisionCooldownMinutes, 20);
    expect(preferences.value.supervisionHourlyLimit, 1);
  });

  testWidgets('免提醒应用页搜索、添加和移除共用同一份本机偏好', (tester) async {
    await mount(
      tester,
      AssistantSupervisionPage(
        preferences: preferences,
        loadApps: () async => const [
          SupervisionAppInfo('com.bilibili', '哔哩哔哩'),
          SupervisionAppInfo('com.tencent.mm', '微信'),
        ],
      ),
    );

    await tester.scrollUntilVisible(
      find.byKey(const Key('supervision-whitelist-entry')),
      300,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('supervision-whitelist-entry')));
    await tester.pumpAndSettle();
    expect(find.text('免提醒应用'), findsWidgets);
    expect(find.text('哔哩哔哩'), findsOneWidget);
    expect(find.text('微信'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const ValueKey('supervision-whitelist-com.bilibili')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();
    expect(preferences.value.exemptApps['com.bilibili'], '哔哩哔哩');

    await tester.enterText(
      find.byKey(const Key('supervision-whitelist-search')),
      '微信',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('supervision-whitelist-com.tencent.mm')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('supervision-whitelist-com.bilibili')),
      findsNothing,
    );

    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const ValueKey('supervision-whitelist-com.tencent.mm')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();
    expect(
      preferences.value.exemptApps.keys,
      containsAll(['com.bilibili', 'com.tencent.mm']),
    );

    await tester.runAsync(() async {
      await tester.tap(
        find.byKey(const ValueKey('supervision-whitelist-com.tencent.mm')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pumpAndSettle();
    expect(preferences.value.exemptApps.containsKey('com.tencent.mm'), isFalse);
  });
}
