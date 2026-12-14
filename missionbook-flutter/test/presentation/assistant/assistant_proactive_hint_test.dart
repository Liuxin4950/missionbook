import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

ProactiveInboxItem _item({
  required String id,
  ProactiveInboxKind kind = ProactiveInboxKind.review,
  ProactiveInboxStatus status = ProactiveInboxStatus.ready,
  String missionId = 'mission-1',
  String? question,
  List<String> quickReplies = const [],
  String? error,
}) => ProactiveInboxItem(
  id: id,
  kind: kind,
  missionId: missionId,
  goalId: null,
  analysisVersion: 1,
  dedupeKey: 'key-$id',
  status: status,
  question: question,
  quickRepliesJson: quickReplies.isEmpty ? null : jsonEncode(quickReplies),
  draftPlanJson: null,
  error: error,
  attempts: 0,
  availableAt: 0,
  createdAt: 0,
  updatedAt: 0,
  expiresAt: null,
  consumedAt: null,
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('展示问题与快捷回复并回调查看、快捷回复与忽略', (tester) async {
    final items = [
      _item(
        id: 'a',
        question: '这次执行有哪些可复用的经验？',
        quickReplies: const ['总结一下', '继续规划'],
      ),
      _item(id: 'b', kind: ProactiveInboxKind.plan, question: '是否调整后续 7 天计划？'),
    ];
    ProactiveInboxItem? opened;
    ProactiveInboxItem? replied;
    String? replyText;
    String? dismissed;

    await _pump(
      tester,
      AssistantProactiveHintPanel(
        items: items,
        onOpen: (item) => opened = item,
        onQuickReply: (item, reply) {
          replied = item;
          replyText = reply;
        },
        onDismiss: (id) => dismissed = id,
      ),
    );

    expect(find.text('这次执行有哪些可复用的经验？'), findsOneWidget);
    expect(find.text('是否调整后续 7 天计划？'), findsOneWidget);
    expect(find.text('总结一下'), findsOneWidget);

    await tester.tap(find.byKey(const Key('proactive-open-a')));
    expect(opened?.id, 'a');

    await tester.tap(find.byKey(const Key('proactive-reply-a-总结一下')));
    expect(replied?.id, 'a');
    expect(replyText, '总结一下');

    await tester.tap(find.byKey(const Key('proactive-dismiss-b')));
    expect(dismissed, 'b');
  });

  testWidgets('问题为空时按类型展示固定文案', (tester) async {
    await _pump(
      tester,
      AssistantProactiveHintPanel(
        items: [
          _item(id: 'a', kind: ProactiveInboxKind.review),
          _item(id: 'b', kind: ProactiveInboxKind.recover),
        ],
        onOpen: (_) {},
        onQuickReply: (_, _) {},
        onDismiss: (_) {},
      ),
    );

    expect(
      find.text(AssistantProactiveHintPanel.fallbackText(ProactiveInboxKind.review)),
      findsOneWidget,
    );
    expect(
      find.text(AssistantProactiveHintPanel.fallbackText(ProactiveInboxKind.recover)),
      findsOneWidget,
    );
  });

  testWidgets('failed 项不作为普通卡片展示', (tester) async {
    await _pump(
      tester,
      AssistantProactiveHintPanel(
        items: [
          _item(
            id: 'a',
            status: ProactiveInboxStatus.failed,
            question: '生成失败',
            error: '模型暂不可用',
          ),
        ],
        onOpen: (_) {},
        onQuickReply: (_, _) {},
        onDismiss: (_) {},
      ),
    );

    expect(find.text('生成失败'), findsNothing);
    expect(
      tester.getSize(find.byType(AssistantProactiveHintPanel)),
      Size.zero,
    );
  });

  testWidgets('超过 maxItems 时只展示前几条', (tester) async {
    await _pump(
      tester,
      AssistantProactiveHintPanel(
        items: [
          _item(id: 'a'),
          _item(id: 'b'),
          _item(id: 'c'),
        ],
        maxItems: 2,
        onOpen: (_) {},
        onQuickReply: (_, _) {},
        onDismiss: (_) {},
      ),
    );

    expect(find.text('查看'), findsNWidgets(2));
    expect(find.text('忽略'), findsNWidgets(2));
  });

  testWidgets('空列表不占位', (tester) async {
    await _pump(
      tester,
      AssistantProactiveHintPanel(
        items: const [],
        onOpen: (_) {},
        onQuickReply: (_, _) {},
        onDismiss: (_) {},
      ),
    );

    expect(
      tester.getSize(find.byType(AssistantProactiveHintPanel)),
      Size.zero,
    );
  });

  group('openAssistant autoSend 护栏', () {
    late AppDatabase db;
    late MissionService missions;
    late GoalService goals;
    late AssistantController assistant;
    late AssistantVoiceController voice;
    late String missionId;
    const prompt = '请复盘这次执行';

    Future<ScriptedModel> mount(
      WidgetTester tester, {
      bool credential = true,
    }) async {
      db = AppDatabase(executor: NativeDatabase.memory());
      goals = goalServiceForTest(DriftGoalRepository(db));
      missions = MissionService(DriftMissionRepository(db));
      await createMissionForTest(
        missions,
        title: '写周报',
        scheduledDate: '2026-10-30',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 30,
      );
      // 这里只准备一条任务；编号必须来自这条唯一记录。
      missionId = (await missions.reader.findAllDetails()).single.mission.id;
      final settings = MemoryAssistantSettingsStore();
      if (!credential) settings.credential = null;
      final model = ScriptedModel([(_) => textResponse('收到')]);
      assistant = AssistantController(
        unifiedReader: DriftUnifiedReader(db),
        sessionStore: DriftSessionStore(db),
        settingsStore: settings,
        missions: missions,
        goals: goals,
        modelOverrides: {'deepseek-chat': model},
      );
      voice = AssistantVoiceController(_NoopSpeech());
      final development = DevelopmentModeController(supported: false);
      addTearDown(() async {
        assistant.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() => assistant.close());
        assistant.dispose();
        voice.dispose();
        await goals.dispose();
        await missions.dispose();
        await db.close();
      });
      await assistant.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: AssistantScope(
            controller: assistant,
            development: development,
            voice: voice,
            missions: missions,
            goals: goals,
            child: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    key: const Key('auto-send-button'),
                    onPressed: () => openAssistant(
                      context,
                      missionId: missionId,
                      prompt: prompt,
                      autoSend: true,
                    ),
                    child: const Text('触发自动发送'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return model;
    }

    Future<void> pumpUntil(
      WidgetTester tester,
      bool Function() condition,
    ) async {
      for (var i = 0; i < 100 && !condition(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(condition(), isTrue);
    }

    testWidgets('目标会话已有草稿时不覆盖也不发送', (tester) async {
      await mount(tester);
      await assistant.openMissionReference(missionId);
      assistant.draft = '已有草稿';
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('auto-send-button')));
      await tester.pumpAndSettle();

      expect(assistant.draft, '已有草稿');
      expect(find.text('已有未发送草稿，已保留，请手动发送'), findsOneWidget);
      expect(
        assistant.transcript
            .whereType<UserMessage>()
            .where((message) => message.text == prompt),
        isEmpty,
      );
    });

    testWidgets('无凭据时不发送并提示配置', (tester) async {
      await mount(tester, credential: false);
      expect(assistant.hasCredential, isFalse);

      await tester.tap(find.byKey(const Key('auto-send-button')));
      await tester.pumpAndSettle();

      expect(find.text('请先在助手设置中配置模型与 Key'), findsOneWidget);
      expect(assistant.transcript.whereType<UserMessage>(), isEmpty);
    });

    testWidgets('连续两次点击只产生一条用户消息', (tester) async {
      final model = await mount(tester);

      await tester.tap(find.byKey(const Key('auto-send-button')));
      await tester.tap(find.byKey(const Key('auto-send-button')));
      await pumpUntil(
        tester,
        () =>
            !assistant.isRunning &&
            assistant.transcript.whereType<UserMessage>().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(assistant.transcript.whereType<UserMessage>().length, 1);
      expect(model.requests.length, 1);

      // 关闭会话会取消 Drift 会话写入的周期计时器；测试体结束前必须清掉。
      await tester.runAsync(() => assistant.close());
      await tester.pumpAndSettle();
    });
  });
}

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