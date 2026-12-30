import 'dart:convert';
import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';

import '../../support/assistant_fakes.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';

class _SilentSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => false;

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}
}

void main() {
  testWidgets('过期通知拒绝回答，旧版下标动作只打开当前主动待办', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(database));
    final goals = goalServiceForTest(DriftGoalRepository(database));
    final store = DriftProactiveInboxStore(database);
    await store.publishReady(
      const ProactiveInboxDraft(
        id: 'inbox-1',
        kind: ProactiveInboxKind.recover,
        missionId: 'missing',
        goalId: null,
        analysisVersion: 1,
        dedupeKey: 'key-inbox-1',
      ),
      question: '这个任务卡住了，要拆小步骤吗？',
      quickRepliesJson: jsonEncode(['拆分步骤', '明天再看']),
      now: DateTime.now().millisecondsSinceEpoch,
    );
    final controller = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      proactiveInboxStore: store,
    );
    await controller.initialize();
    final development = DevelopmentModeController(supported: false);
    final voice = AssistantVoiceController(_SilentSpeech());
    final requests = StreamController<String>.broadcast();
    addTearDown(() async {
      await requests.close();
      await controller.close();
      controller.dispose();
      voice.dispose();
      development.dispose();
      await goals.dispose();
      await missions.dispose();
      await database.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AssistantScope(
          controller: controller,
          development: development,
          voice: voice,
          missions: missions,
          goals: goals,
          backup: TestBackup(),
          device: TestAppDevice(),
          child: AppShell(
            missionService: missions,
            goalService: goals,
            backupService: TestBackup(),
            device: TestAppDevice(),
            assistant: controller,
            proactiveOpenRequests: requests.stream,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    requests.add(
      jsonEncode({
        'inboxId': 'inbox-1',
        'actionId': jsonEncode({
          'type': 'answer',
          'requestId': 'proactive:inbox-1',
          'version': 'old-version',
          'optionId': 'opt-1',
        }),
      }),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      (await store.findById('inbox-1'))?.status,
      ProactiveInboxStatus.expired,
    );
    expect(controller.transcript.whereType<UserMessage>(), isEmpty);

    requests.add(
      jsonEncode({
        'inboxId': 'inbox-1',
        'actionId': 'proactive_reply_0',
        'quickReplies': ['过期按钮上的旧文字'],
      }),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      controller.transcript.whereType<UserMessage>().any(
        (message) => message.text == '过期按钮上的旧文字',
      ),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
