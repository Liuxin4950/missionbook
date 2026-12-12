import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_model_sync.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import 'package:mission_book/presentation/assistant/chat/development_web_pill.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';

import '../../support/assistant_fakes.dart';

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

class _FakeWebDevelopmentController extends DevelopmentModeController {
  _FakeWebDevelopmentController() : super(supported: true);

  DevelopmentViewMode _mode = DevelopmentViewMode.web;

  @override
  bool get connected => true;

  @override
  bool get loading => false;

  @override
  bool get webReady => true;

  @override
  String? get webLaunchUrl => 'http://127.0.0.1:43123/?token=test';

  @override
  DevelopmentViewMode get viewMode => _mode;

  @override
  Future<void> activate({DevelopmentModelConfig? config}) async {}

  @override
  Future<void> setViewMode(DevelopmentViewMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
  }
}

void main() {
  Future<void> pumpPill(
    WidgetTester tester, {
    double width = 1440,
    double textScale = 1,
    VoidCallback? onBack,
    VoidCallback? onSwitchToNative,
    VoidCallback? onReload,
    VoidCallback? onOpenExternal,
    VoidCallback? onOpenSettings,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: Center(
                    child: DevelopmentWebPill(
                      onBack: onBack,
                      onSwitchToNative: onSwitchToNative ?? () {},
                      onReload: onReload ?? () {},
                      onOpenExternal: onOpenExternal ?? () {},
                      onOpenSettings: onOpenSettings ?? () {},
                      modeMenu: const IconButton(
                        key: Key('assistant-mode-switch-compact'),
                        onPressed: null,
                        icon: Icon(Icons.code_rounded),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('完整 DSH 药丸折叠悬浮顶部中间，展开后提供全部操作并可收起', (tester) async {
    var back = 0;
    var switched = 0;
    var reloaded = 0;
    var external = 0;
    var settings = 0;
    await pumpPill(
      tester,
      onBack: () => back++,
      onSwitchToNative: () => switched++,
      onReload: () => reloaded++,
      onOpenExternal: () => external++,
      onOpenSettings: () => settings++,
    );

    final pill = find.byKey(const Key('development-web-pill'));
    expect(pill, findsOneWidget);
    // 折叠态只保留返回、精简视图与展开入口，且整体居中悬浮。
    expect(
      find.byKey(const Key('development-view-mode-toggle')),
      findsOneWidget,
    );
    // 切换入口与相邻操作统一为纯图标，不在药丸内直接展示文字。
    expect(find.text('精简视图'), findsNothing);
    expect(find.byKey(const Key('development-web-reload')), findsNothing);
    expect(
      find.byKey(const Key('development-web-open-external')),
      findsNothing,
    );
    expect(find.byKey(const Key('assistant-settings')), findsNothing);
    expect(
      find.byKey(const Key('assistant-mode-switch-compact')),
      findsNothing,
    );
    final collapsed = tester.getRect(pill);
    expect(collapsed.center.dx, closeTo(1440 / 2, 1));
    expect(collapsed.top, greaterThanOrEqualTo(0));

    await tester.tap(find.byKey(const Key('development-web-pill-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('development-web-reload')), findsOneWidget);
    expect(
      find.byKey(const Key('development-web-open-external')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('assistant-settings')), findsOneWidget);
    expect(
      find.byKey(const Key('assistant-mode-switch-compact')),
      findsOneWidget,
    );
    expect(tester.getRect(pill).center.dx, closeTo(1440 / 2, 1));

    await tester.tap(find.byKey(const Key('development-web-reload')));
    await tester.tap(find.byKey(const Key('development-web-open-external')));
    await tester.tap(find.byKey(const Key('assistant-settings')));
    await tester.tap(find.byKey(const Key('development-view-mode-toggle')));
    await tester.tap(find.byKey(const Key('development-web-back')));
    expect(reloaded, 1);
    expect(external, 1);
    expect(settings, 1);
    expect(switched, 1);
    expect(back, 1);

    await tester.tap(find.byKey(const Key('development-web-pill-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('development-web-reload')), findsNothing);
    expect(find.byKey(const Key('assistant-settings')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (width, textScale) in [(320.0, 2.0), (390.0, 1.0), (768.0, 1.0)]) {
    testWidgets('药丸在 $width 宽 $textScale 字号展开不溢出', (tester) async {
      await pumpPill(tester, width: width, textScale: textScale);
      await tester.tap(find.byKey(const Key('development-web-pill-toggle')));
      await tester.pumpAndSettle();
      final pill = tester.getRect(
        find.byKey(const Key('development-web-pill')),
      );
      expect(pill.left, greaterThanOrEqualTo(0));
      expect(pill.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('完整 DSH 与精简视图切换保留 WebView 实例，且隐藏顶栏时避开顶部状态栏', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    final database = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(
      DriftMissionRepository(database),
      clock: () => DateTime.utc(2026, 12, 13),
    );
    final goals = GoalService(DriftGoalRepository(database));
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      clock: () => DateTime.utc(2026, 12, 13, 3),
    );
    final development = _FakeWebDevelopmentController();
    final voice = AssistantVoiceController(_NoopSpeech());
    await assistant.initialize();

    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AssistantScope(
            controller: assistant,
            development: development,
            voice: voice,
            missions: missions,
            goals: goals,
            child: AssistantPage(
              controller: assistant,
              development: development,
              showBack: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 切换到开发模式，此时默认 viewMode 为完整 DSH。
      await tester.tap(find.byKey(const Key('assistant-mode-switch-compact')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开发').last);
      // DevelopmentWebSurface 初始化阶段包含持续进度指示器，不能用 pumpAndSettle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final surfaceFinder = find.byKey(const Key('development-web-surface'));
      final pillFinder = find.byKey(const Key('development-web-pill'));
      expect(surfaceFinder, findsOneWidget);
      expect(pillFinder, findsOneWidget);

      // 完整 DSH 隐藏顶栏后，网页容器与悬浮药丸均需避开顶部状态栏安全区。
      expect(tester.getRect(surfaceFinder).top, greaterThanOrEqualTo(32));
      expect(tester.getRect(pillFinder).top, greaterThanOrEqualTo(32));

      final initialSurfaceState = tester.state(surfaceFinder);

      // 切回精简视图：药丸卸载，但底层 WebView 通过 IndexedStack 保活不销毁。
      await tester.tap(find.byKey(const Key('development-view-mode-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(pillFinder, findsNothing);
      expect(
        identical(
          tester.state(
            find.byKey(
              const Key('development-web-surface'),
              skipOffstage: false,
            ),
          ),
          initialSurfaceState,
        ),
        isTrue,
      );

      // 再切回完整 DSH：仍是同一个 WebView State 实例，没有重建。
      await development.setViewMode(DevelopmentViewMode.web);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(pillFinder, findsOneWidget);
      expect(
        identical(tester.state(surfaceFinder), initialSurfaceState),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    } finally {
      assistant.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => assistant.close());
      development.dispose();
      voice.dispose();
      assistant.dispose();
      await tester.runAsync(() async {
        await missions.dispose();
        await goals.dispose();
        await database.close();
      });
    }
  });
}
