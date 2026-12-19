import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/application/cloud/release_check.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';
import '../../support/me_fakes.dart';

class _Backup implements BackupExporter {
  int calls = 0;
  Completer<Uint8List>? pending;
  bool fail = false;
  Set<BackupResource>? lastResources;
  @override
  Future<Uint8List> create({
    Set<BackupResource> resources = defaultBackupResources,
  }) async {
    calls++;
    lastResources = resources;
    if (fail) throw StateError('测试：缺失附件');
    return pending?.future ?? Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<Uint8List> createScoped(BackupScope scope) async {
    calls++;
    lastResources = scope.resources;
    if (fail) throw StateError('测试：缺失附件');
    return pending?.future ?? Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<String?> exportToDevice(
    BackupScope scope,
    AppDevice device,
    String fileName,
  ) async {
    final bytes = await createScoped(scope);
    return device.saveBackup(bytes, fileName);
  }
}

class _Device extends TestAppDevice {
  String? saved;
  DevicePlatform platform = DevicePlatform.android;
  bool? notifications = false;
  bool? exactAlarms = true;
  bool failCapabilities = false;
  bool? executionNotifications = true;
  bool? islandSupported = false;
  bool? focusPermission;
  bool? focusConfigured;
  int capabilityQueries = 0;
  Completer<DeviceCapabilities>? pendingCapabilities;
  final settings = <bool>[];
  @override
  Future<DeviceCapabilities> capabilities() async {
    capabilityQueries++;
    if (failCapabilities) throw StateError('测试：权限查询失败');
    return pendingCapabilities?.future ??
        DeviceCapabilities(
          version: '0.2.2 (4)',
          platform: platform,
          notifications: notifications,
          exactAlarms: exactAlarms,
          executionNotifications: executionNotifications,
          islandSupported: islandSupported,
          focusPermission: focusPermission,
          focusConfigured: focusConfigured,
        );
  }

  @override
  Future<void> openSettings({required bool exactAlarms}) async =>
      settings.add(exactAlarms);
  @override
  Future<String?> saveBackup(Uint8List bytes, String fileName) async {
    expect(bytes, [1, 2, 3]);
    return saved;
  }
}

class _ReleaseChecker implements ReleaseChecker {
  int calls = 0;
  @override
  Future<ReleaseCheckResult> check(DeviceCapabilities device) async {
    calls++;
    expect(device.version, '0.2.2 (4)');
    return (
      update: calls == 1
          ? null
          : AvailableRelease(
              version: '0.2.3',
              buildNumber: 5,
              downloadUrl: Uri.parse('https://downloads.example.test/app.apk'),
              notes: '加入任务同步功能',
              sha256: 'a' * 64,
            ),
      published: true,
    );
  }
}

void main() {
  late _Backup backup;
  late _Device device;
  setUp(() {
    backup = _Backup();
    device = _Device();
  });

  Future<void> open(
    WidgetTester tester, {
    bool reduceMotion = false,
    double width = 390,
    double height = 1000,
    double textScale = 1,
    MotionSettings? motion,
    ReleaseChecker? releaseChecker,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) {
          Widget content = MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          );
          if (motion != null) {
            content = MotionSettingsHost(settings: motion, child: content);
          }
          return content;
        },
        home: Scaffold(
          body: SettingsPage(
            device: device,
            backup: backup,
            releaseChecker: releaseChecker,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('检查更新仅在按刷新时查版本，刷新后可展示新版本与下载入口', (tester) async {
    final checker = _ReleaseChecker();
    await open(tester, releaseChecker: checker);
    expect(checker.calls, 0);
    final refresh = find.descendant(
      of: find.byKey(const Key('check-app-update')),
      matching: find.text('刷新'),
    );
    await tester.scrollUntilVisible(
      refresh,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('当前已是可用的最新版本'), findsOneWidget);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 0.2.3（5）'), findsOneWidget);
    expect(find.text('加入任务同步功能'), findsOneWidget);
    expect(find.text('打开下载链接'), findsOneWidget);
    expect(checker.calls, 2);
  });

  testWidgets('分页偏好开关即时保存并在重载后保留', (tester) async {
    String? saved;
    final motion = MotionSettings(
      read: () async => saved,
      write: (value) async => saved = value,
    );
    addTearDown(motion.dispose);
    await motion.load();
    await open(tester, motion: motion);

    final row = find.byKey(const Key('open-subpages-in-pane'));
    await tester.ensureVisible(row);
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(motion.openSubpagesInPane, isFalse);
    expect(jsonDecode(saved!)['openSubpagesInPane'], isFalse);

    final reloaded = MotionSettings(
      read: () async => saved,
      write: (_) async {},
    );
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.openSubpagesInPane, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('导出先选范围，等待阻止重复操作，取消不显示成功，失败后可以重试保存', (tester) async {
    Future<void> startExport({bool pending = false}) async {
      final export = find.byKey(const Key('backup-export'));
      await tester.ensureVisible(export);
      await tester.pumpAndSettle();
      await tester.tap(export);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup-scope-confirm')));
      // 导出未完成时进度指示器持续动画，只能定帧推进，不能等 settle。
      if (pending) {
        await tester.pump();
        await tester.pump();
      } else {
        await tester.pumpAndSettle();
      }
    }

    backup.pending = Completer<Uint8List>();
    await open(tester);
    await tester.ensureVisible(find.byKey(const Key('settings-backup-entry')));
    await tester.tap(find.byKey(const Key('settings-backup-entry')));
    await tester.pumpAndSettle();

    // 返回放弃选择时不导出，也不留下成功提示。
    final export = find.byKey(const Key('backup-export'));
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-scope-confirm')), findsOneWidget);
    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();
    expect(backup.calls, 0);

    await startExport(pending: true);
    expect(backup.calls, 1);
    expect(backup.lastResources, defaultBackupResources);
    expect(tester.widget<ButtonStyleButton>(export).onPressed, isNull);
    backup.pending!.complete(Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(find.text('已取消保存，可以随时重新导出'), findsOneWidget);
    backup.pending = null;
    backup.fail = true;
    await startExport();
    expect(find.textContaining('导出失败'), findsOneWidget);
    backup.fail = false;
    device.saved = '已保存到 下载\nMissionBook.zip';
    await startExport();
    expect(find.text('已保存到 下载\nMissionBook.zip'), findsOneWidget);
    expect(backup.calls, 3);
  });

  testWidgets('导出范围可勾选模型与取消密钥，选择结果传给导出器', (tester) async {
    await open(tester, height: 1500);
    await tester.ensureVisible(find.byKey(const Key('settings-backup-entry')));
    await tester.tap(find.byKey(const Key('settings-backup-entry')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('backup-export')));
    await tester.tap(find.byKey(const Key('backup-export')));
    await tester.pumpAndSettle();
    final speechModel = find.byKey(const Key('backup-scope-speechModel'));
    await tester.ensureVisible(speechModel);
    await tester.tap(speechModel);
    await tester.pumpAndSettle();
    final assistantSettings = find.byKey(
      const Key('backup-scope-assistantSettings'),
    );
    await tester.ensureVisible(assistantSettings);
    await tester.tap(assistantSettings);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('backup-scope-confirm')));
    await tester.pumpAndSettle();
    expect(backup.lastResources, {
      BackupResource.localPreferences,
      BackupResource.speechModel,
    });
  });

  testWidgets('窄屏大字下缺失的两个权限仍可操作', (tester) async {
    device.exactAlarms = false;
    await open(tester, width: 320, textScale: 2);
    for (final key in ['grant-notifications', 'grant-exact-alarms']) {
      final button = find.byKey(Key(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(device.settings, [false, true]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅缺失权限显示入口，回前台授权后收起，关于显示实际版本', (tester) async {
    device.exactAlarms = false;
    await open(tester);
    expect(find.text('开启系统通知'), findsOneWidget);
    expect(find.text('系统未允许'), findsNothing);
    await tester.tap(find.byKey(const Key('grant-notifications')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('grant-exact-alarms')));
    await tester.pumpAndSettle();
    expect(device.settings, [false, true]);
    device.notifications = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('grant-notifications')), findsNothing);
    expect(find.text('准时提醒权限待开启'), findsOneWidget);
    expect(find.byKey(const Key('grant-exact-alarms')), findsOneWidget);
    device.exactAlarms = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('提醒权限已就绪'), findsOneWidget);
    expect(find.text('去设置'), findsNothing);
    final about = find.byKey(const Key('about-toggle'));
    await tester.scrollUntilVisible(
      about,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(about);
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(find.textContaining('0.2.2 (4)'), findsOneWidget);
    expect(find.text('MissionBook'), findsOneWidget);
    expect(find.byKey(const Key('about-privacy-policy')), findsOneWidget);
  });

  testWidgets('已授权打开页面不显示授权入口，撤销通知权限后恢复对应入口', (tester) async {
    device.notifications = true;
    await open(tester);
    expect(find.text('提醒权限已就绪'), findsOneWidget);
    expect(find.text('去设置'), findsNothing);
    device.notifications = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('开启系统通知'), findsOneWidget);
    expect(find.byKey(const Key('grant-notifications')), findsOneWidget);
    expect(find.byKey(const Key('grant-exact-alarms')), findsNothing);
  });

  testWidgets('Android 通知已授权而准时权限未知时，不显示全部就绪', (tester) async {
    device.notifications = true;
    device.exactAlarms = null;
    await open(tester);
    expect(find.text('部分提醒权限无法查询'), findsOneWidget);
    expect(find.text('提醒权限已就绪'), findsNothing);
  });

  testWidgets('权限未知或读取失败不显示就绪，可重试恢复', (tester) async {
    device.notifications = null;
    device.exactAlarms = null;
    await open(tester);
    expect(find.text('部分提醒权限无法查询'), findsOneWidget);
    expect(find.text('提醒权限已就绪'), findsNothing);
    expect(find.text('去设置'), findsNothing);
    device.failCapabilities = true;
    await tester.tap(find.byKey(const Key('refresh-permissions')));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法确认提醒权限'), findsOneWidget);
    device.failCapabilities = false;
    device.notifications = true;
    device.exactAlarms = true;
    await tester.tap(find.byKey(const Key('refresh-permissions')));
    await tester.pumpAndSettle();
    expect(find.text('提醒权限已就绪'), findsOneWidget);
    expect(find.byKey(const Key('refresh-permissions')), findsNothing);
  });

  testWidgets('应用通知已允许但执行分类关闭时明确提示；超级岛权限单独显示', (tester) async {
    device.notifications = true;
    device.executionNotifications = false;
    device.islandSupported = true;
    device.focusPermission = false;
    await open(tester);
    expect(find.text('执行状态通知已关闭'), findsOneWidget);
    expect(find.text('提醒权限已就绪'), findsNothing);
    expect(find.text('超级岛焦点通知未授权'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-执行计时通知')));
    await tester.pumpAndSettle();
    expect(find.text('超级岛焦点通知未授权'), findsOneWidget);
  });

  testWidgets('超级岛已适配时仍区分平台尚未开通和系统权限获准', (tester) async {
    device.islandSupported = true;
    device.focusPermission = true;
    device.focusConfigured = false;
    await open(tester);
    expect(find.text('超级岛待平台开通，使用普通通知'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-执行计时通知')));
    await tester.pumpAndSettle();
    expect(find.text('超级岛待平台开通，使用普通通知'), findsOneWidget);
    device.focusConfigured = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester);
    expect(find.text('超级岛已就绪'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-执行计时通知')));
    await tester.pumpAndSettle();
    expect(find.text('超级岛已就绪'), findsOneWidget);
    expect(find.textContaining('当前版本仍使用普通通知'), findsNothing);
  });

  testWidgets('Windows 未接入提醒时只显示只读说明，不提供死入口', (tester) async {
    device.platform = DevicePlatform.windows;
    device.notifications = null;
    await open(tester);
    expect(find.text('Windows 提醒暂不支持'), findsOneWidget);
    expect(find.text('当前版本未接入系统提醒'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-Windows 提醒暂不支持')));
    await tester.pumpAndSettle();
    expect(find.text('当前版本未接入系统提醒'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.textContaining('小米超级岛'), findsNothing);
    expect(find.text('准时提醒权限'), findsNothing);
    expect(
      find.byKey(const Key('windows-notification-settings')),
      findsNothing,
    );
    expect(find.byKey(const Key('notification-refresh')), findsNothing);
    final row = find.byKey(const Key('planned-reminder-unavailable'));
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('提前提醒'), findsOneWidget);
    expect(find.byKey(const Key('planned-reminder-setting')), findsNothing);
    expect(device.settings, isEmpty);
  });

  testWidgets('未接入提醒的平台说明限制且不提供无效配置', (tester) async {
    device.platform = DevicePlatform.web;
    await open(tester);
    expect(find.text('当前平台尚未接入系统提醒'), findsOneWidget);
    expect(
      find.byKey(const Key('windows-notification-settings')),
      findsNothing,
    );
    expect(find.byKey(const Key('grant-notifications')), findsNothing);
    expect(find.byKey(const Key('planned-reminder-setting')), findsNothing);
    expect(find.textContaining('无法配置提前提醒'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-提前提醒')));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法配置提前提醒'), findsOneWidget);
  });

  testWidgets('首次权限查询未完成时回前台，会重读并丢弃返回前的旧结果', (tester) async {
    final pending = Completer<DeviceCapabilities>();
    device.pendingCapabilities = pending;
    await open(tester);
    expect(find.text('正在读取提醒权限'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    device.pendingCapabilities = null;
    device.notifications = true;
    pending.complete(
      const DeviceCapabilities(
        version: '旧结果',
        platform: DevicePlatform.android,
        notifications: false,
        exactAlarms: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(device.capabilityQueries, 2);
    expect(find.text('提醒权限已就绪'), findsOneWidget);
    expect(find.text('去设置'), findsNothing);
  });
  testWidgets('备份说明按需展开，关于的展开状态可访问且支持减少动画', (tester) async {
    final semantics = tester.ensureSemantics();

    await open(tester, reduceMotion: true);
    expect(find.text('不含 API Key 与未发送草稿；暂不支持恢复。'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('settings-backup-entry')));
    await tester.tap(find.byKey(const Key('settings-backup-entry')));
    await tester.pumpAndSettle();
    final info = find.byKey(const Key('backup-info'));
    await tester.scrollUntilVisible(
      info,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(info);
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(find.text('本地备份说明'), findsOneWidget);
    expect(find.textContaining('数据库完整快照'), findsOneWidget);
    expect(find.text('未发送草稿与缓存文件。'), findsOneWidget);
    expect(find.text('当前只支持导出，应用内暂不支持导入恢复。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-info-close')));
    await tester.pumpAndSettle();
    expect(find.text('本地备份说明'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    final about = find.byKey(const Key('about-toggle'));
    await tester.scrollUntilVisible(
      about,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(about);
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(find.text('安排目标与任务，记录执行过程，用 AI 助手协助规划和复盘。'), findsOneWidget);
    expect(find.byKey(const Key('about-source')), findsOneWidget);
    expect(find.byType(AnimatedSize), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
