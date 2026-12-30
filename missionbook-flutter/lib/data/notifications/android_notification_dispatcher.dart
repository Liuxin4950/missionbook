import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../application/notifications/notification_ports.dart';
import '../../core/brand/brand_colors.dart';
import '../../domain/notifications/notification_models.dart';

/// 将同一执行摘要投影为澎湃 OS 3 的计时模板；系统走秒，不逐秒发送通知。
Map<String, Object?> xiaomiExecutionPayload(ReminderRequest request) {
  final focus = request.focusMilliseconds;
  final at = request.projectedAt;
  if (focus == null || at == null) {
    throw ArgumentError('超级岛计时需要完整的执行摘要');
  }
  final running = request.kind == ReminderKind.executionRunning;
  final advancing = running && !request.clockBehind;
  final state = request.clockBehind
      ? '请校时'
      : running
      ? '执行中'
      : request.kind == ReminderKind.executionStopped
      ? '待确认'
      : '已暂停';
  final seconds = focus ~/ 1000;
  String two(int value) => value.toString().padLeft(2, '0');
  final clock = seconds >= 3600
      ? '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}'
      : '${two(seconds ~/ 60)}:${two(seconds % 60)}';
  final timer = <String, Object?>{
    'timerType': 1, // 官方模板的正计时；起点扣除累计暂停后的专注时长。
    'timerWhen': at.millisecondsSinceEpoch - focus,
    'timerTotal': focus,
    'timerSystemCurrent': at.millisecondsSinceEpoch,
  };
  const icon = 'miui.focus.pic_execution';
  // 岛默认只保留一小时；长课不能在仍计时时提前消失，终态仍由业务主动撤销。
  const minimumLifetimeMinutes = 12 * 60; // 沿用焦点通知默认的十二小时存活期。
  const maximumLifetimeMinutes = 0x7fffffff ~/ 60; // 岛的秒数是 32 位整数。
  final lifetimeMinutes = ((request.budgetMinutes ?? 0) + 60).clamp(
    minimumLifetimeMinutes,
    maximumLifetimeMinutes,
  );
  final hasAction =
      request.kind == ReminderKind.executionRunning ||
      request.kind == ReminderKind.executionPaused;
  return {
    'param_v2': {
      'protocol': 1,
      'business': 'mission_execution',
      'updatable': true,
      'timeout': lifetimeMinutes,
      'reopen': 'reopen',
      'enableFloat': false,
      'islandFirstFloat': false,
      'filterWhenNoPermission': false,
      'aodTitle': '${request.title} · $state',
      'ticker': '$state · $clock',
      'highlightInfo': {
        if (advancing) 'timerInfo': timer else 'title': clock,
        'picFunction': icon,
        'content': request.title,
        'subContent': state,
      },
      'picInfo': {'type': 1},
      if (hasAction)
        'actions': [
          {'action': 'miui.focus.action_primary'},
        ],
      'param_island': {
        'islandProperty': 1,
        'islandTimeout': lifetimeMinutes * 60,
        'bigIslandArea': {
          'imageTextInfoLeft': {
            'type': 1,
            'picInfo': {'type': 1, 'pic': icon},
            'textInfo': {'title': state},
          },
          'sameWidthDigitInfo': {
            if (advancing) 'timerInfo': timer else 'digit': clock,
          },
        },
        'smallIslandArea': {
          'picInfo': {'type': 1, 'pic': icon},
        },
      },
    },
  };
}

/// Android 分发端：fln 的 zonedSchedule/立即显示/撤销。
///
/// 调度精度按 capabilities.exactAlarms 分档：有精确提醒权限用
/// exactAllowWhileIdle，否则退回 inexact 并由 Me 页提示可能延迟（§7.3）。
class AndroidNotificationDispatcher implements NotificationDispatcher {
  AndroidNotificationDispatcher({
    required FlutterLocalNotificationsPlugin plugin,
    required bool exactAlarmsAllowed,
  }) : _plugin = plugin,
       _exactAlarmsAllowed = exactAlarmsAllowed;

  final FlutterLocalNotificationsPlugin _plugin;
  bool _exactAlarmsAllowed;
  void updateExactAlarmPermission(bool allowed) =>
      _exactAlarmsAllowed = allowed;

  static const _appearance = MethodChannel(
    'mission_book/notification_appearance',
  );

  // 提前预告打开详情；执行中「停止」、暂停中「继续」经业务服务处理。
  NotificationDetails _detailsFor(ReminderRequest request) {
    final kind = request.kind;
    final executing =
        kind == ReminderKind.executionRunning ||
        kind == ReminderKind.executionPaused ||
        kind == ReminderKind.executionStopped;
    final running = kind == ReminderKind.executionRunning;
    final advancing =
        running &&
        !request.clockBehind &&
        request.focusMilliseconds != null &&
        request.projectedAt != null;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        executing ? 'mission_execution_v2' : 'mission_reminders',
        executing ? '执行状态' : '任务提醒',
        channelDescription: executing ? '专注计时与暂停任务，静默更新' : '固定任务开始前的提醒',
        icon: running
            ? 'ic_stat_running'
            : kind == ReminderKind.executionPaused
            ? 'ic_stat_paused'
            : 'ic_stat_mission',
        importance: executing ? Importance.low : Importance.high,
        priority: executing ? Priority.low : Priority.high,
        playSound: !executing,
        enableVibration: !executing,
        silent: executing,
        onlyAlertOnce: true,
        // 未处理的课前提醒、暂停和待确认也保留；统一由任务事实撤销。
        ongoing: true,
        autoCancel: false,
        // 标准通知也带系统秒表：外观扩展不可用时，退后台仍能显示累计 Focus。
        showWhen: !executing || advancing,
        usesChronometer: advancing,
        when: advancing
            ? request.projectedAt!.millisecondsSinceEpoch -
                  request.focusMilliseconds!
            : null,
        channelShowBadge: !executing,
        // 通知由系统绘制，固定使用品牌森林绿，不随应用主题变化。
        color: Color(BrandColors.forestGreenArgb),
        styleInformation: BigTextStyleInformation(
          request.body,
          contentTitle: request.title,
        ),
        actions: switch (kind) {
          ReminderKind.executionStopped => [],
          ReminderKind.upcomingReminder => [],
          ReminderKind.executionRunning => [
            AndroidNotificationAction(
              'stop',
              '停止',
              showsUserInterface: true,
              cancelNotification: false,
            ),
          ],
          ReminderKind.executionPaused => [
            AndroidNotificationAction(
              'resume',
              '继续',
              showsUserInterface: true,
              cancelNotification: false,
            ),
          ],
        },
      ),
    );
  }

  @override
  bool get supportsScheduling => true;

  @override
  Future<void> schedule(ReminderRequest request) async {
    final at = request.scheduledFor;
    if (at == null) return show(request);
    await _plugin.zonedSchedule(
      id: request.notificationId,
      title: request.title,
      body: request.body,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: _detailsFor(request),
      androidScheduleMode: _exactAlarmsAllowed
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      payload: request.toPayload(),
    );
  }

  @override
  Future<void> cancel(int notificationId) async {
    // 先取消待呈现的自定义内容，再撤系统通知，避免通知入队等待期间被补绘。
    try {
      await _appearance.invokeMethod<void>('invalidate', {
        'id': notificationId,
      });
    } on PlatformException catch (error) {
      debugPrint('通知外观通道不可用，继续撤销系统通知：$error');
    } on MissingPluginException {
      debugPrint('通知外观通道未注册，继续撤销系统通知');
    }
    await _plugin.cancel(id: notificationId);
  }

  @override
  Future<void> show(ReminderRequest request) async {
    int? appearanceToken;
    if (request.focusMilliseconds != null) {
      try {
        appearanceToken = await _appearance.invokeMethod<int>('prepare', {
          'id': request.notificationId,
        });
      } on PlatformException catch (error) {
        debugPrint('通知外观准备失败，保留标准计时通知：$error');
      } on MissingPluginException {
        debugPrint('通知外观通道未注册，保留标准计时通知');
      }
    }
    await _plugin.show(
      id: request.notificationId,
      title: request.title,
      body: request.body,
      notificationDetails: _detailsFor(request),
      payload: request.toPayload(),
    );
    if (appearanceToken != null) {
      // 保留插件生成的 PendingIntent、payload 和按钮，只定制系统内容区域。
      // 主引擎与计划任务后台引擎都注册此通道，通知动作仍回到统一业务入口。
      try {
        await _appearance.invokeMethod<void>('decorateExecution', {
          'id': request.notificationId,
          'token': appearanceToken,
          'title': request.title,
          'body': request.body,
          'running': request.kind == ReminderKind.executionRunning,
          'stopped': request.kind == ReminderKind.executionStopped,
          'focusMilliseconds': request.focusMilliseconds,
          'projectedAt': request.projectedAt?.millisecondsSinceEpoch,
          'budgetMinutes': request.budgetMinutes,
          'clockBehind': request.clockBehind,
          'focusParams': jsonEncode(xiaomiExecutionPayload(request)),
        });
      } on PlatformException catch (error) {
        debugPrint('通知外观不可用，保留标准计时通知：$error');
      } on MissingPluginException {
        debugPrint('通知外观通道未注册，保留标准计时通知');
      }
    }
  }
}

class AndroidPendingRequestNotificationPort implements PendingRequestNotificationPort {
  const AndroidPendingRequestNotificationPort();

  static const _channel = MethodChannel('mission_book/assistant_workspace');

  @override
  bool get supported => true;

  @override
  Future<void> show(PendingRequestNotification notification) async {
    final shown = await _channel
        .invokeMethod<bool>('showRequestNotification', {
          'id': notification.requestId,
          'version': notification.requestVersion,
          'openPayload': notification.toPayload(),
          'notificationId': PendingRequestNotification.notificationIdFor(
            notification.requestId,
          ),
          'title': notification.title,
          'body': notification.body,
          'assistantName': notification.assistantName,
          'actions': [
            for (final action in notification.actions)
              {
                'payload': action.actionId,
                'label': action.label,
                'text': action.takesText,
              },
          ],
        })
        .timeout(notificationRuntimeTimeout);
    if (shown != true) throw StateError('助手通知渠道不可用');
  }

  @override
  Future<void> cancel(String requestId) => _channel.invokeMethod<void>('cancelRequestNotification', {
    'id': requestId,
    'notificationId': PendingRequestNotification.notificationIdFor(requestId),
  }).timeout(notificationRuntimeTimeout);
}
