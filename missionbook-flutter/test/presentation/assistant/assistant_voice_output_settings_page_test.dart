import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_tts_engine.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/config/app_config.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_voice_output_settings_page.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _TestExtendedAudio implements AssistantExtendedCallAudio {
  final List<String> spoken = [];
  final List<String?> voicesApplied = [];

  @override
  Stream<Uint8List> get audioFrames => const Stream<Uint8List>.empty();
  @override
  Future<void> startCapture() async {}
  @override
  Future<void> stopCapture() async {}
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  Future<void> setSpeechRate(double rate) async {}
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stopSpeaking() async {}
  @override
  Future<void> playAudioBytes(
    Uint8List bytes, {
    required String extension,
    bool forCall = false,
  }) async {}
  @override
  Future<List<AssistantSystemVoiceInfo>> listSystemVoices() async => const [
    AssistantSystemVoiceInfo(name: 'Microsoft Xiaoxiao', locale: 'zh-CN'),
  ];
  @override
  Future<void> setSystemVoice(String? name) async => voicesApplied.add(name);
}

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

  testWidgets('支持切换音色来源、保存云端预设密钥并试听系统音色', (tester) async {
    tester.view.physicalSize = const Size(1024, 1800);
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

    final fakeAudio = _TestExtendedAudio();
    final output = ConfiguredAssistantVoiceOutput(
      base: fakeAudio,
      readTtsSettings: () => assistant.ttsSettings,
      resolveCredential: assistant.resolveTtsCredential,
      resolveDeepSeekModelKey: assistant.resolveDeepSeekModelKeyForTts,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AssistantVoiceOutputSettingsPage(
          controller: assistant,
          voiceOutput: output,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 系统音色检测与试听。
    expect(find.textContaining('Microsoft Xiaoxiao'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tts-preview-button')));
    await tester.pumpAndSettle();
    expect(fakeAudio.spoken, isNotEmpty);

    // 2. 切换到云端预设（小米 MiMo -> 冰糖）并填入独立密钥保存。
    await tester.tap(find.byKey(const Key('tts-source-preset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tts-preset-voice-bintang')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tts-preset-key')), 'mimo-sk-1');
    await tester.pumpAndSettle();

    final save = find.byKey(const Key('assistant-save-settings'));
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(assistant.ttsSettings.source, AssistantTtsSource.preset);
    expect(assistant.ttsSettings.presetId, 'mimo');
    expect(assistant.ttsSettings.effectivePresetVoice, 'bintang');
    expect(
      store.credentials[AppStorageKeys.ttsPresetApiKeyRef('mimo')],
      'mimo-sk-1',
    );
    expect(find.text('朗读与音色设置已保存'), findsOneWidget);
  });
}
