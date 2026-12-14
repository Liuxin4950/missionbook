
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/missions/execution/mission_execution_page.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';

import '../../../support/assistant_fakes.dart';
import '../../../support/service_fixtures.dart';

class _TestSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => true;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late GoalService goals;
  late RecordService records;
  late AnalysisService analysis;
  late ProactiveInboxStore inbox;
  AssistantController? controller;
  AssistantVoiceController? voice;
  final now = DateTime.utc(2026, 10, 29, 6);

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    goals = goalServiceForTest(DriftGoalRepository(db));
    records = RecordService(
      DriftRecordRepository(db),
      missions,
    );
    analysis = AnalysisService(
      store: DriftAnalysisStore(db),
      mainBusy: () => false,
      model: (prompt, {imageKey, mime, json = false}) async => '测试摘要',
    );
    inbox = DriftProactiveInboxStore(db);
  });

  tearDown(() async {
    voice?.dispose();
    await controller?.close();
    await analysis.dispose();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  testWidgets('本任务 ready recover 显示非阻塞横幅并支持忽略', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final request = missions.prepareCreation(
      title: '卡住的任务',
      scheduledDate: '2026-10-29',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await missions.createPrepared(request);
    var detail = (await missions.findDetail(missionId: request.mission.id))!;
    await missions.execute(
      missions.prepareExecution(detail: detail, type: ExecutionEventType.start),
    );
    detail = (await missions.findDetail(missionId: request.mission.id))!;

    final signal = ProactiveInboxDraft(
      id: '${detail.mission.id}:stuck:s1',
      kind: ProactiveInboxKind.recover,
      missionId: detail.mission.id,
      goalId: null,
      analysisVersion: detail.lastSequence,
      dedupeKey: '${detail.mission.id}:stuck:s1',
    );
    await inbox.publishReady(
      signal,
      question: '这个任务已暂停/延长多次，似乎遇到卡点。要拆小当前步骤吗？',
      quickRepliesJson: '["拆成 15 分钟第一步","调整验收标准"]',
      now: now.millisecondsSinceEpoch,
    );

    controller = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      proactiveInboxStore: inbox,
      clock: () => now,
      planningTimeZone: 'Asia/Shanghai',
    );
    await controller!.initialize();
    voice = AssistantVoiceController(_TestSpeech());

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: RecordScope(
          service: records,
          analysis: analysis,
          child: AssistantScope(
            controller: controller!,
            development: DevelopmentModeController(supported: false),
            voice: voice!,
            missions: missions,
            goals: goals,
            child: MissionExecutionPage(
              detail: detail,
              service: missions,
              clock: () => now,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final banner = find.byKey(
      Key('mission-proactive-banner-${detail.mission.id}:stuck:s1'),
    );
    await tester.scrollUntilVisible(
      banner,
      160,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('mission-execution-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(banner, findsOneWidget);
    expect(find.text('这个任务已暂停/延长多次，似乎遇到卡点。要拆小当前步骤吗？'), findsOneWidget);
    expect(
      find.byKey(
        Key(
          'mission-proactive-reply-${detail.mission.id}:stuck:s1-'
          '拆成 15 分钟第一步',
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('mission-proactive-dismiss')));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
  });
}