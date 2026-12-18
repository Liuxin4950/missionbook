import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/presentation/widgets/app_common_widgets.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/today/today_page.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';
import '../../support/assistant_fakes.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';

Finder navItem(String label) => switch (label) {
  '今天' => find.byKey(const ValueKey('navigation-item-0')),
  '目标' => find.byKey(const ValueKey('navigation-item-1')),
  '历史' => find.byKey(const ValueKey('navigation-item-2')),
  '我的' => find.byKey(const ValueKey('navigation-item-3')),
  _ => throw ArgumentError.value(label, 'label'),
};

class _NoopSpeech implements AssistantSpeech {
  @override
  Future<void> cancel() async {}

  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => false;

  @override
  Future<void> stop() async {}
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    goals = goalServiceForTest(DriftGoalRepository(database));
    missions = MissionService(DriftMissionRepository(database));
  });
  tearDown(() async {
    await goals.dispose();
    await missions.dispose();
    await database.close();
  });

  Future<void> open(
    WidgetTester tester, {
    required double width,
    double height = 844,
    MotionSettings? motion,
    DateTime Function() clock = DateTime.now,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (_, child) => motion == null
            ? child!
            : MotionSettingsHost(settings: motion, child: child!),
        home: AppShell(
          missionService: missions,
          goalService: goals,
          backupService: TestBackup(),
          device: TestAppDevice(),
          clock: clock,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('日期日程在窄桌面保留可用侧栏，返回时恢复行动概览', (tester) async {
    await open(tester, width: 768, clock: () => DateTime.utc(2026, 10, 23, 6));
    await tester.tap(navItem('我的'));
    await tester.pumpAndSettle();
    final day = find.byKey(const ValueKey('profile-activity-day-22'));
    final sideRail = navItem('历史').hitTestable();

    await tester.ensureVisible(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(find.text('当日日程'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-content-2026-10-22')),
      findsOneWidget,
    );
    expect(sideRail, findsOneWidget);

    tester.view.physicalSize = const Size(1280, 844);
    await tester.pumpAndSettle();
    expect(day.hitTestable(), findsOneWidget);
    expect(find.text('当日日程'), findsOneWidget);
    expect(sideRail, findsOneWidget);

    tester.view.physicalSize = const Size(768, 844);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(day.hitTestable(), findsOneWidget);

    await tester.tap(day);
    await tester.pumpAndSettle();
    await tester.tap(sideRail);
    await tester.pumpAndSettle();
    expect(find.text('当日日程'), findsNothing);
    await tester.tap(navItem('我的'));
    await tester.pumpAndSettle();
    expect(day.hitTestable(), findsOneWidget);

    await tester.tap(day);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(day.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 768.0, 1280.0]) {
    testWidgets('导航选中底色移动并在减少动效时立即到位 $width', (tester) async {
      final motion = MotionSettings(
        read: () async => null,
        write: (_) async {},
      );
      addTearDown(motion.dispose);
      await open(tester, width: width, motion: motion);
      final surface = find.byKey(const Key('navigation-selection-surface'));
      final initial = tester.getCenter(surface);
      await tester.tap(navItem('我的'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final during = tester.getCenter(surface);
      await tester.pumpAndSettle();
      final end = tester.getCenter(surface);
      final vertical = width >= 600;
      expect(
        vertical ? during.dy : during.dx,
        inExclusiveRange(
          vertical ? initial.dy : initial.dx,
          vertical ? end.dy : end.dx,
        ),
      );
      for (final label in ['目标', '历史', '今天']) {
        await tester.tap(navItem(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
      }
      await motion.select(MotionPreference.reduced);
      await tester.pump();
      final destination = tester.getCenter(navItem('今天'));
      expect(tester.getCenter(surface).dx, closeTo(destination.dx, .1));
      expect(tester.getCenter(surface).dy, closeTo(destination.dy, .1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('390 手机宽度用底部导航，激活态为正圆且不出现侧栏', (tester) async {
    await open(tester, width: 390);
    expect(find.byKey(const Key('nav-capsule')), findsOneWidget);
    expect(find.byKey(const Key('nav-side-rail')), findsNothing);
    expect(navItem('今天'), findsOneWidget);
    for (final label in ['今天', '目标', '历史', '我的']) {
      expect(
        find.descendant(of: navItem(label), matching: find.byType(Tooltip)),
        findsNothing,
      );
      expect(
        find.ancestor(of: navItem(label), matching: find.byType(Tooltip)),
        findsNothing,
      );
    }
    final surface = tester.widget<DecoratedBox>(
      find.byKey(const Key('navigation-selection-surface')),
    );
    final decoration = surface.decoration as ShapeDecoration;
    expect(decoration.shape, const CircleBorder());
    final rect = tester.getRect(
      find.byKey(const Key('navigation-selection-surface')),
    );
    final tabSize = tester.getSize(navItem('今天'));
    expect(rect.width, closeTo(rect.height, .1));
    expect(rect.width, greaterThanOrEqualTo(48));
    expect(rect.width, closeTo(tabSize.shortestSide, .1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('768 平板宽度换左侧导航栏，语义与胶囊一致', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await open(tester, width: 768);
      expect(find.byKey(const Key('nav-side-rail')), findsOneWidget);
      expect(find.byKey(const Key('nav-capsule')), findsNothing);
      for (final label in ['今天', '目标', '历史', '我的']) {
        // 侧栏项沿用胶囊的语义外壳：标签 + 按钮，不重复显示 Tooltip。
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == label &&
                widget.properties.button == true,
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: navItem(label), matching: find.byType(Tooltip)),
          findsNothing,
        );
        expect(
          find.ancestor(of: navItem(label), matching: find.byType(Tooltip)),
          findsNothing,
        );
      }
      expect(find.byType(TodayPage, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('1280 桌面宽度侧栏加宽并保留导航语义', (tester) async {
    await open(tester, width: 1280);
    expect(find.byKey(const Key('nav-side-rail')), findsOneWidget);
    expect(find.byKey(const Key('nav-capsule')), findsNothing);
    expect(navItem('目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Rect railItemRect(WidgetTester tester, String label) =>
      tester.getRect(navItem(label));

  Finder railLabel(String label) =>
      find.descendant(of: navItem(label), matching: find.text(label));

  testWidgets('768 紧凑侧栏的图标与文字对准侧栏中线，选中面贴合真实项', (tester) async {
    await open(tester, width: 768);
    final rail = tester.getRect(find.byKey(const Key('navigation-rail-width')));
    final railCenter = rail.center.dx;
    for (var index = 0; index < 4; index++) {
      final label = ['今天', '目标', '历史', '我的'][index];
      final item = railItemRect(tester, label);
      final icon = tester.getRect(
        find.byKey(ValueKey('navigation-icon-$index')),
      );
      expect(item.center.dx, closeTo(railCenter, 1));
      expect(icon.center.dx, closeTo(railCenter, 1));
      expect(
        tester.getRect(railLabel(label)).center.dx,
        closeTo(railCenter, 1),
      );
      // 图标在上、文字在下。
      expect(
        icon.bottom,
        lessThanOrEqualTo(tester.getRect(railLabel(label)).top),
      );
    }
    // 选中底色跟真实目的项边界移动，不按 1/4 估算。
    expect(
      tester.getRect(find.byKey(const Key('navigation-selection-surface'))),
      railItemRect(tester, '今天'),
    );
    await tester.tap(navItem('历史'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const Key('navigation-selection-surface'))),
      railItemRect(tester, '历史'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('1280 宽侧栏图文组居中、四项同槽宽、选中不横向跳动', (tester) async {
    await open(tester, width: 1280);
    final rail = tester.getRect(find.byKey(const Key('navigation-rail-width')));
    final railCenter = rail.center.dx;
    expect(rail.width, 176);
    // 品牌字标随侧栏中线。
    expect(
      tester.getCenter(find.byKey(const Key('navigation-brand'))).dx,
      closeTo(railCenter, 1),
    );
    final labelOffsets = <double>[];
    for (var index = 0; index < 4; index++) {
      final label = ['今天', '目标', '历史', '我的'][index];
      final item = railItemRect(tester, label);
      final icon = tester.getRect(
        find.byKey(ValueKey('navigation-icon-$index')),
      );
      final text = tester.getRect(railLabel(label));
      // 图标＋标签组合居中在整项中线。
      final group = icon.expandToInclude(text);
      expect(group.center.dx, closeTo(railCenter, 1));
      // 四项图标与标签各用相同槽宽：标签中心相对侧栏中线一致。
      labelOffsets.add(text.center.dx - railCenter);
      // 图文同行。
      expect(icon.center.dy, closeTo(text.center.dy, 6));
      expect(item.width, 160);
    }
    for (final offset in labelOffsets) {
      expect(offset, closeTo(labelOffsets.first, 0.6));
    }
    // 选中加粗不把整组推偏。
    final before = tester.getRect(railLabel('我的')).center.dx;
    await tester.tap(navItem('我的'));
    await tester.pumpAndSettle();
    expect(tester.getRect(railLabel('我的')).center.dx, closeTo(before, 0.6));
    expect(
      tester.getRect(find.byKey(const Key('navigation-selection-surface'))),
      railItemRect(tester, '我的'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('短窗口侧栏可滚动，选中面跟着真实项一起移动', (tester) async {
    await open(tester, width: 768, height: 280);
    final selection = find.byKey(const Key('navigation-selection-surface'));
    final before = tester.getRect(selection);
    expect(before, railItemRect(tester, '今天'));
    final railScroll = find
        .descendant(
          of: find.byKey(const Key('navigation-rail-width')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(railScroll, const Offset(0, -120));
    await tester.pumpAndSettle();
    final after = tester.getRect(selection);
    expect(after.top, lessThan(before.top));
    expect(after, railItemRect(tester, '今天'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('高字号下侧栏仍中线居中并按实际文字增高，保留 48dp 触控', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, width: 1280);
    final rail = tester.getRect(find.byKey(const Key('navigation-rail-width')));
    final railCenter = rail.center.dx;
    final normalTextHeight = tester.getRect(railLabel('今天')).height;
    final normalItemHeight = railItemRect(tester, '今天').height;
    expect(normalItemHeight, greaterThanOrEqualTo(48));

    // 字号跟系统：放大后文字与行高按实际文字增长。
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pumpAndSettle();
    expect(
      tester.getRect(railLabel('今天')).height,
      greaterThan(normalTextHeight),
    );
    for (var index = 0; index < 4; index++) {
      final label = ['今天', '目标', '历史', '我的'][index];
      final item = railItemRect(tester, label);
      expect(item.height, greaterThanOrEqualTo(48));
      final icon = tester.getRect(
        find.byKey(ValueKey('navigation-icon-$index')),
      );
      final text = tester.getRect(railLabel(label));
      final group = icon.expandToInclude(text);
      expect(group.center.dx, closeTo(railCenter, 1));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('没有助手会话时宽屏不出现橱窗门', (tester) async {
    await open(tester, width: 1280);
    expect(find.byKey(const Key('assistant-split-door')), findsNothing);
    expect(find.byKey(const Key('assistant-split-door-track')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('平板横屏为正文保留双栏空间，缩放后仍保留当前页面', (tester) async {
    await open(tester, width: 1024);
    final rail = find.byKey(const Key('navigation-rail-width'));
    expect(tester.getSize(rail).width, 88);
    expect(find.byKey(const Key('today-dashboard-columns')), findsOneWidget);
    await tester.tap(navItem('我的'));
    await tester.pumpAndSettle();
    final profile = find.byKey(const Key('profile-card'));
    final overview = find.byKey(const Key('activity-overview'));
    expect(
      tester.getTopLeft(overview).dy,
      greaterThan(tester.getBottomLeft(profile).dy),
    );

    tester.view.physicalSize = const Size(840, 1000);
    await tester.pumpAndSettle();
    expect(tester.getSize(rail).width, 88);
    expect(
      tester.getTopLeft(overview).dy,
      greaterThan(tester.getBottomLeft(profile).dy),
    );

    tester.view.physicalSize = const Size(1200, 900);
    await tester.pumpAndSettle();
    expect(tester.getSize(rail).width, 176);
    expect(find.byKey(const Key('me-settings')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-heading-我的')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('胶囊导航悬停为圆形不与选中态叠层，extendBody开启，主题Tooltip对齐AppColors', (
    tester,
  ) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await open(tester, width: 390);
    final scaffold = tester.widget<Scaffold>(
      find.byKey(const Key('nav-capsule')),
    );
    expect(scaffold.extendBody, isTrue);

    final todaySurface = tester.widget<AppInteractiveSurface>(navItem('今天'));
    final goalSurface = tester.widget<AppInteractiveSurface>(navItem('目标'));
    expect(todaySurface.shape, const CircleBorder());
    expect(todaySurface.showHoverWhenSelected, isFalse);
    expect(goalSurface.shape, const CircleBorder());
    expect(goalSurface.showHoverWhenSelected, isFalse);

    InkWell inkOf(String label) => tester.widget<InkWell>(
      find.descendant(of: navItem(label), matching: find.byType(InkWell)).first,
    );

    expect(inkOf('今天').hoverColor, Colors.transparent);
    expect(inkOf('目标').hoverColor, isNull); // 继承全局悬停色
    expect(inkOf('今天').customBorder, const CircleBorder());
    expect(inkOf('目标').customBorder, const CircleBorder());

    // 验证浅色与深色 TooltipTheme 对齐 inverseSurface / onInverseSurface。
    final lightBox = AppTheme.light.tooltipTheme.decoration! as BoxDecoration;
    expect(lightBox.color, AppColors.light.inverseSurface);
    expect(
      AppTheme.light.tooltipTheme.textStyle?.color,
      AppColors.light.onInverseSurface,
    );
    final darkBox = AppTheme.dark.tooltipTheme.decoration! as BoxDecoration;
    expect(darkBox.color, AppColors.dark.inverseSurface);
    expect(
      AppTheme.dark.tooltipTheme.textStyle?.color,
      AppColors.dark.onInverseSurface,
    );

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('胶囊导航中央助手头像缩小为50dp并保留打开助手轻提示', (tester) async {
    final assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': ScriptedModel([])},
    );
    await assistant.initialize();
    final voice = AssistantVoiceController(_NoopSpeech());
    final development = DevelopmentModeController(supported: false);
    addTearDown(() async {
      development.dispose();
      voice.dispose();
      await assistant.close();
      assistant.dispose();
    });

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
        home: AssistantScope(
          controller: assistant,
          development: development,
          voice: voice,
          missions: missions,
          goals: goals,
          child: AppShell(
            missionService: missions,
            goalService: goals,
            backupService: TestBackup(),
            device: TestAppDevice(),
            assistant: assistant,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final launcherSize = tester.getSize(
      find.byKey(const Key('assistant-launcher')),
    );
    expect(launcherSize.width, 50);
    expect(launcherSize.height, 50);
    expect(find.byTooltip('打开助手'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
