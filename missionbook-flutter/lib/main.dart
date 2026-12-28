import 'dart:async';

import 'package:flutter/material.dart';

import 'core/diagnostics/diagnostic_log.dart';
import 'core/diagnostics/diagnostic_log_platform.dart';
import 'data/notifications/android_planned_mission_background.dart';
import 'data/notifications/android_widget_bridges.dart';
import 'data/settings/local_settings_stores.dart';
import 'presentation/assistant/desktop/windows_assistant_overlay.dart';
import 'app.dart';

// 主入口：先安装诊断捕获，再装配应用。
void main() => bootstrapMissionBook();

/// 统一启动入口：诊断日志先于工作区装配，未捕获的同步与异步错误都写同一日志。
/// 写日志失败只丢弃该条记录，不会阻止应用启动。
void bootstrapMissionBook({
  DiagnosticReporter? diagnostics,
  void Function()? launch,
}) {
  final reporter =
      diagnostics ?? DiagnosticReporter(writer: createDiagnosticLogWriter());
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    reporter.install();
    (launch ?? runMissionBook)();
  }, (error, stack) => reporter.record(error, stack, source: 'zone'));
}

/// Android 的无界面 FlutterEngine 按此名字调用；release 树摇不能移除入口。
@pragma('vm:entry-point')
Future<void> plannedMissionBackgroundMain() =>
    runAndroidPlannedMissionBackground();

/// Android Launcher refresh: read the committed schedule without running UI or task maintenance.
@pragma('vm:entry-point')
Future<void> todayWidgetBackgroundMain() => runAndroidTodayWidgetBackground();

/// Android 使用统计小组件的无界面入口：复用使用记录仓库生成当日快照。
@pragma('vm:entry-point')
Future<void> usageWidgetBackgroundMain() => runAndroidUsageWidgetBackground();

/// Windows 的小窗只负责界面，所有请求交回已经运行的主工作区。
@pragma('vm:entry-point')
void windowsAssistantOverlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('Windows overlay isolate started');
  final themeSettings = createThemeSettings();
  final uiScaleSettings = createUiScaleSettings();
  final motionSettings = createMotionSettings();
  unawaited(themeSettings.load());
  unawaited(uiScaleSettings.load());
  unawaited(motionSettings.load());
  runApp(
    WindowsAssistantOverlayApp(
      themeSettings: themeSettings,
      uiScaleSettings: uiScaleSettings,
      motionSettings: motionSettings,
    ),
  );
}
