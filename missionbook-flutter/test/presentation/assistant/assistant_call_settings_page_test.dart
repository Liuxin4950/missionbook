import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_call_settings_page.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore store;
  late AssistantController assistant;

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
    store = MemoryAssistantSettingsStore();
  });

  tearDown(() async {
    await assistant.close();
    assistant.dispose();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1024, 1800),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: store,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': ScriptedModel([])},
    );
    await assistant.initialize();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: AssistantCallSettingsPage(controller: assistant),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapSwitch(WidgetTester tester, String key) async {
    final toggle = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(Switch),
    );
    await tester.tap(toggle);
    await tester.pump();
  }

  testWidgets('保存通话设置并同步到控制器与存储', (tester) async {
    await mount(tester);
    final save = find.byKey(const Key('assistant-save-settings'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(find.byKey(const Key('call-pause-patient')));
    await tester.pump();
    await tapSwitch(tester, 'call-barge-in');
    await tapSwitch(tester, 'call-spoken');
    await tester.tap(find.byKey(const Key('call-rate-fast')));
    await tester.pump();
    await tapSwitch(tester, 'call-speaker');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    const expected = AssistantCallSettings(
      pause: AssistantCallPause.patient,
      bargeIn: false,
      spoken: false,
      speaker: false,
      speechRate: AssistantCallSpeechRate.fast,
    );
    expect(store.callSettings, expected);
    expect(assistant.callSettings, expected);
    expect(find.text('通话设置已保存'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏双倍字号下可滚动且无溢出', (tester) async {
    await mount(tester, size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const Key('call-speech-entry')),
      240,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('call-speech-entry')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
