import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/goals/detail/goal_detail_page.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';

import '../../../support/assistant_fakes.dart';
import '../../../support/service_fixtures.dart';

const _replanPrompt =
    '请先读取本目标最近已结束任务的任务评价，再核对目标与未来任务；如无可用评价，说明后依据目标、用户要求和当前任务事实提出提案，不要编造评价。只提出未来 7 天的调整提案，未获明确委托不要执行。';

class _NoopSpeech implements AssistantSpeech {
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
  late AppDatabase db;
  late GoalService goals;
  late MissionService missions;
  late RecordService records;
  late AnalysisService analysis;
  late AssistantController assistant;
  late AssistantVoiceController voice;
  late Goal goal;

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    goals = goalServiceForTest(DriftGoalRepository(db));
    missions = MissionService(DriftMissionRepository(db));
    records = RecordService(DriftRecordRepository(db), missions);
    analysis = AnalysisService(
      store: DriftAnalysisStore(db),
      mainBusy: () => false,
      model: (p, {imageKey, mime, json = false}) async => '摘要',
    );
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(db),
      sessionStore: DriftSessionStore(db),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
    );
    voice = AssistantVoiceController(_NoopSpeech());
    goal = goals.prepareCreation(title: '2026 秋季学期课表');
    await goals.create(goal);
  });

  tearDown(() async {
    await assistant.close();
    assistant.dispose();
    voice.dispose();
    await analysis.dispose();
    await goals.dispose();
    await missions.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester, {bool withAssistant = true}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) {
            final page = RecordScope(
              service: records,
              analysis: analysis,
              child: GoalDetailPage(
                service: goals,
                missionService: missions,
                goalId: goal.id,
              ),
            );
            if (!withAssistant) return page;
            return AssistantScope(
              controller: assistant,
              development: DevelopmentModeController(supported: false),
              voice: voice,
              missions: missions,
              goals: goals,
              child: page,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('AI 总结卡展示规划回顾入口', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('goal-analysis-replan')), findsOneWidget);
    expect(find.text('根据最近评价调整下一周'), findsOneWidget);
  });

  testWidgets('助手作用域缺失时隐藏规划回顾入口', (tester) async {
    await open(tester, withAssistant: false);
    expect(find.byKey(const Key('goal-analysis-replan')), findsNothing);
  });

  testWidgets('点击规划回顾入口向目标会话传入固定指令', (tester) async {
    await open(tester);
    await tester.ensureVisible(find.byKey(const Key('goal-analysis-replan')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goal-analysis-replan')));
    await tester.pumpAndSettle();
    expect(assistant.draft, _replanPrompt);
  });
}
