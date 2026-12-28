import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_permission_setting_tile.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_settings_page.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/theme/app_settings_scopes.dart';
import 'package:mission_book/presentation/widgets/app_chrome.dart';
import 'package:mission_book/presentation/widgets/app_settings_widgets.dart';

import '../../support/assistant_fakes.dart';
import '../../support/me_fakes.dart';
import '../../support/service_fixtures.dart';

class _MemoryProactiveStore implements ProactivePreferencesStore {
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
    _value = value;
    _changes.add(null);
  }
}

void main() {
  testWidgets('AppSettingsRow 隐藏二级说明，点击和长按问号均可显示提示，行高保持一致', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ListView(
            children: [
              AppSettingsRow(
                key: const Key('row-plain'),
                icon: Icons.info_outline,
                title: '基础行',
                onTap: () {},
              ),
              AppSettingsRow(
                key: const Key('row-help'),
                icon: Icons.help_outline,
                title: '说明行',
                help: '点击或长按问号后显示的详细说明',
                onTap: () {},
              ),
              AppSettingsRow(
                key: const Key('row-value'),
                icon: Icons.tune,
                title: '数值行',
                value: '离线识别',
                onTap: () {},
              ),
              AppSettingsRow(
                key: const Key('row-both'),
                icon: Icons.auto_awesome_outlined,
                title: '组合行',
                value: 'deepseek-V4.1',
                help: '组合行详细说明',
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('点击或长按问号后显示的详细说明'), findsNothing);
    expect(find.text('组合行详细说明'), findsNothing);
    expect(find.text('离线识别'), findsOneWidget);
    expect(find.text('deepseek-V4.1'), findsOneWidget);

    final plainHeight = tester
        .getSize(find.byKey(const Key('row-plain')))
        .height;
    final helpHeight = tester.getSize(find.byKey(const Key('row-help'))).height;
    final valueHeight = tester
        .getSize(find.byKey(const Key('row-value')))
        .height;
    final bothHeight = tester.getSize(find.byKey(const Key('row-both'))).height;
    expect(helpHeight, equals(plainHeight));
    expect(valueHeight, equals(plainHeight));
    expect(bothHeight, equals(plainHeight));

    // Tap to show tooltip.
    await tester.tap(find.byKey(const ValueKey('help-说明行')));
    await tester.pumpAndSettle();
    expect(find.text('点击或长按问号后显示的详细说明'), findsOneWidget);

    // Dismiss tooltip.
    await tester.tapAt(const Offset(10, 500));
    await tester.pumpAndSettle();
    expect(find.text('点击或长按问号后显示的详细说明'), findsNothing);

    // Long-press to show tooltip.
    await tester.longPress(find.byKey(const ValueKey('help-组合行')));
    await tester.pumpAndSettle();
    expect(find.text('组合行详细说明'), findsOneWidget);
  });

  testWidgets('SettingsPage 宽屏双列分开展示应用偏好和账号与数据', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final themeSettings = ThemeSettings(
      read: () async => null,
      write: (_) async {},
    );
    final uiScaleSettings = UiScaleSettings(
      read: () async => null,
      write: (_) async {},
    );
    addTearDown(themeSettings.dispose);
    addTearDown(uiScaleSettings.dispose);
    await themeSettings.load();
    await uiScaleSettings.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: ThemeSettingsScope(
          settings: themeSettings,
          child: UiScaleSettingsScope(
            settings: uiScaleSettings,
            child: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('应用偏好'), findsOneWidget);
    expect(find.text('账号与数据'), findsOneWidget);
    expect(find.text('提醒与权限'), findsOneWidget);
    expect(find.text('帮助与关于'), findsOneWidget);
    expect(find.text('助手'), findsNothing);
    expect(find.text('数据'), findsNothing);

    // Verify 2-column masonry on wide screen.
    expect(
      tester.getTopLeft(find.text('应用偏好')).dx,
      lessThan(tester.getTopLeft(find.text('账号与数据')).dx),
    );
    expect(
      tester.getTopLeft(find.text('应用偏好')).dy,
      closeTo(tester.getTopLeft(find.text('账号与数据')).dy, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('AssistantSettingsPage 权限组聚合在同一卡片，设备与开发聚合为设备与扩展', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(database));
    final goals = goalServiceForTest(DriftGoalRepository(database));
    final controller = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      proactivePolicy: ProactiveDeliveryPolicy(
        preferences: _MemoryProactiveStore(),
        inbox: DriftProactiveInboxStore(database),
        now: () => DateTime(2026, 12, 19),
      ),
    );
    final devController = DevelopmentModeController(supported: true);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await controller.close();
      controller.dispose();
      devController.dispose();
      await missions.dispose();
      await goals.dispose();
      await database.close();
    });
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantSettingsPage(
          controller: controller,
          development: devController,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('权限'), findsOneWidget);
    expect(find.text('设备与扩展'), findsOneWidget);
    expect(find.text('设备'), findsNothing);
    expect(find.text('开发'), findsNothing);
    expect(find.text('数据与隐私'), findsNothing);

    final permissionSection = find.ancestor(
      of: find.text('权限'),
      matching: find.byType(AppSettingsSection),
    );
    expect(permissionSection, findsOneWidget);

    // 操作权限、规划策略、生成期间消息模式、排期授权与主动监督共用一张卡片。
    final permissionCard = find.descendant(
      of: permissionSection,
      matching: find.byType(AppSectionCard),
    );
    expect(permissionCard, findsOneWidget);
    expect(
      find.descendant(
        of: permissionCard,
        matching: find.byType(AssistantPermissionSettingTile),
      ),
      findsNWidgets(4),
    );
    for (final label in ['操作权限', '规划策略', '生成期间消息模式', '排期授权']) {
      expect(
        find.descendant(of: permissionCard, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: permissionCard,
        matching: find.byKey(const Key('assistant-supervision-entry')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
