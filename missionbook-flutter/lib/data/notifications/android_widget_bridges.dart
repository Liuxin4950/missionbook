import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import '../../application/missions/mission_service.dart';
import '../../application/usage/app_usage_service.dart';
import '../../application/usage/usage_widget_snapshot.dart';
import '../local/app_database.dart';
import '../repositories/drift_mission_repository.dart';
import '../usage/app_usage_platform.dart';
import 'today_widget_bridge.dart';

/// Android AlarmManager 的窄桥接：系统只保存下一次唤醒，不保存任务阶段。
class PlannedAlarmBridge {
  static const channel = MethodChannel('mission_book/plans');

  int? _token;
  Future<void> beginSync() async {
    _token = await channel.invokeMethod<int>('beginSync');
  }

  Future<void> schedule(DateTime? next) => channel.invokeMethod<void>(
    'schedule',
    {'at': next?.millisecondsSinceEpoch, 'token': _token},
  );

  void listenForCommits(void Function() onCommitted) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'factsChanged') onCommitted();
    });
  }

  void dispose() => channel.setMethodCallHandler(null);
}

/// Android Launcher 后台刷新：只读取已提交的排期快照，不执行任务维护。
Future<void> runAndroidTodayWidgetBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase();
  final missions = MissionService(DriftMissionRepository(database));
  var success = false;
  try {
    await TodayWidgetBridge.publish(missions);
    success = true;
  } catch (error) {
    debugPrint('桌面小组件后台读取失败：${error.runtimeType}');
  } finally {
    try {
      await missions.dispose();
    } finally {
      try {
        await database.close();
      } finally {
        await TodayWidgetBridge.channel.invokeMethod<void>('finished', success);
      }
    }
  }
}

/// Android 使用统计小组件的无界面入口：生成并发布当日快照。
Future<void> runAndroidUsageWidgetBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 后台入口不装配 Drift 仓库，时区库必须在这里初始化，否则日期快照会抛异常。
  tzdata.initializeTimeZones();
  var success = false;
  try {
    final service = AppUsageService(createAppUsageRepository());
    final snapshot = await buildUsageWidgetSnapshot(
      service: service,
      now: DateTime.now(),
    );
    if (snapshot != null) {
      await UsageWidgetBridge.publish(encodeUsageWidgetSnapshot(snapshot));
    }
    // 未授权/感知关闭不是失败：原生会显示对应引导，周期任务继续等待状态变化。
    success = true;
  } catch (error) {
    debugPrint('使用统计小组件后台读取失败：${error.runtimeType}');
  } finally {
    try {
      await UsageWidgetBridge.finished(success);
    } catch (error) {
      debugPrint('使用统计小组件完成回执失败：${error.runtimeType}');
    }
  }
}

/// 使用统计小组件的原生通道：外观、预览、缓存发布与后台完成回执。
///
/// 数据快照由后台 Flutter 入口复用 `FileAppUsageRepository` 生成，原生只缓存与排版，
/// 不在 RemoteViews 里另查 UsageStatsManager，保证与「今天页/使用页」同一口径。
class UsageWidgetBridge {
  static const channel = MethodChannel('mission_book/usage_widget');

  static Future<Map<String, Object?>> getAppearance() =>
      _invoke('getAppearance');

  static Future<Map<String, Object?>> setAppearance(
    Map<String, Object?> appearance,
  ) => _invoke('setAppearance', {'appearance': appearance});

  static Future<Map<String, Object?>> redrawWidgets() =>
      _invoke('redrawWidgets');

  static Future<Map<String, Object?>> previewAppearance({
    required Map<String, Object?> appearance,
    required String sizeClass,
    required String theme,
  }) => _invoke('previewAppearance', {
    'appearance': appearance,
    'sizeClass': sizeClass,
    'theme': theme,
  });

  /// 发布 JSON 快照；原生校验失败会抛 `PlatformException`。
  static Future<void> publish(String json) =>
      channel.invokeMethod<void>('publish', {'json': json});

  /// 无界面入口结束：`success=false` 让 JobScheduler 按退避重试。
  static Future<void> finished(bool success) =>
      channel.invokeMethod<void>('finished', success);

  static Future<Map<String, Object?>> _invoke(
    String method, [
    Object? arguments,
  ]) async {
    final result = await channel.invokeMapMethod<String, Object?>(
      method,
      arguments,
    );
    if (result == null) {
      throw const FormatException('使用统计小组件服务没有返回结果');
    }
    return result;
  }
}
