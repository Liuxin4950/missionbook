import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/app_notification_service.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/data/notifications/reminder_store.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/me/settings_page.dart';

import '../../support/me_fakes.dart';

class _SchedulingDispatcher implements NotificationDispatcher {
  @override
  bool get supportsScheduling => true;
  @override
  Future<void> cancel(int notificationId) async {}
  @override
  Future<void> schedule(ReminderRequest request) async {}
  @override
  Future<void> show(ReminderRequest request) async {}
}

class _RefreshNotifications extends AppNotificationService {
  _RefreshNotifications({required super.missions, required super.store})
    : super(dispatcher: _SchedulingDispatcher(), now: DateTime.now);

  int refreshes = 0;
  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

class _WindowsDevice extends TestAppDevice {
  @override
  Future<DeviceCapabilities> capabilities() async =>
      const DeviceCapabilities(version: '测试', platform: DevicePlatform.windows);
}

class _SettingsStore extends ReminderStore {
  _SettingsStore(super.file);
  bool fail = false;
  @override
  Future<void> load() async {}
  @override
  Future<void> setReminderLeadMinutes(int minutes) async {
    if (fail) throw StateError('测试：保存失败');
    reminderLeadMinutes = minutes;
  }
}

void main() {
  late Directory dir;
  late AppDatabase database;
  late MissionService missions;
  late AppNotificationService notifications;
  late ReminderStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('planned-settings');
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    store = _SettingsStore(File('${dir.path}/reminders.json'));
    notifications = AppNotificationService(
      missions: missions,
      store: store,
      dispatcher: _SchedulingDispatcher(),
      now: DateTime.now,
    );
    await notifications.start();
  });
  tearDown(() async {
    await notifications.dispose();
    await missions.dispose();
    await database.close();
    await dir.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    bool largeText = false,
    AppDevice? device,
    bool withNotifications = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(320, 900),
            textScaler: TextScaler.linear(largeText ? 2 : 1),
          ),
          child: Scaffold(
            body: SettingsPage(
              device: device ?? TestAppDevice(),
              backup: TestBackup(),
              notifications: withNotifications ? notifications : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('双栏刷新只在窗口顶部提示一次，连点不排队，底部输入框可用', (tester) async {
    late _RefreshNotifications reminders;
    await tester.runAsync(() async {
      reminders = _RefreshNotifications(missions: missions, store: store);
    });
    addTearDown(reminders.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 960);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Row(
          children: [
            const Expanded(
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: TextField(),
                ),
              ),
            ),
            Expanded(
              child: SettingsPage(
                device: _WindowsDevice(),
                backup: TestBackup(),
                notifications: reminders,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final refresh = find.byKey(const Key('notification-refresh'));
    final banner = find.byKey(const Key('app-top-notice'));
    await tester.ensureVisible(refresh);
    for (var i = 0; i < 2; i++) {
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(reminders.refreshes, i + 1);
      expect(find.textContaining('已刷新通知状态'), findsOneWidget);
      expect(tester.getCenter(banner).dx, closeTo(720, 1));
      expect(tester.getTopLeft(banner).dy, lessThan(48));
    }
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '继续输入');
    expect(find.text('继续输入'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页默认提前10分钟；选择后即时显示，取消选择不改值', (tester) async {
    await open(tester);
    final row = find.byKey(const Key('planned-reminder-setting'));
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('提前 10 分钟提醒'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder-minutes-30')));
    await tester.pumpAndSettle();
    expect(find.text('提前 30 分钟提醒'), findsOneWidget);
    expect(store.reminderLeadMinutes, 30);
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(notifications.reminderLeadMinutes, 30);
  });

  testWidgets('Windows 支持设置提前提醒并说明旧通知限制', (tester) async {
    await open(tester, device: _WindowsDevice());
    final row = find.byKey(const Key('planned-reminder-setting'));
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('提前 10 分钟提醒'), findsOneWidget);
    expect(find.textContaining('无法撤销已安排的系统提醒'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-提前提醒')));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法撤销已安排的系统提醒'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder-minutes-30')));
    await tester.pumpAndSettle();
    expect(store.reminderLeadMinutes, 30);
  });

  testWidgets('设置保存失败保留原选择并说明错误，可以重试', (tester) async {
    await open(tester);
    (store as _SettingsStore).fail = true;
    final row = find.byKey(const Key('planned-reminder-setting'));
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder-minutes-15')));
    await tester.pumpAndSettle();
    expect(notifications.reminderLeadMinutes, 10);
    expect(find.textContaining('设置操作未完成'), findsOneWidget);
    (store as _SettingsStore).fail = false;
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder-minutes-15')));
    await tester.pumpAndSettle();
    expect(notifications.reminderLeadMinutes, 15);
    expect(find.textContaining('设置操作未完成'), findsNothing);
  });

  testWidgets('320宽双倍字体下设置与全部提醒选项可滚动到达', (tester) async {
    await open(tester, largeText: true);
    final row = find.byKey(const Key('planned-reminder-setting'));
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final last = find.byKey(const Key('reminder-minutes-60'));
    await tester.ensureVisible(last);
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(notifications.reminderLeadMinutes, 60);
    expect(tester.takeException(), isNull);
  });
}
