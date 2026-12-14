import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/lifecycle/close_resources.dart';
import '../../application/missions/mission_service.dart';
import '../../application/missions/mission_schedulers.dart';
import '../../application/notifications/notification_ports.dart';
import '../local/app_database.dart';
import '../repositories/drift_mission_repository.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/notifications/notification_models.dart';
import 'android_notification_dispatcher.dart';
import 'android_widget_bridges.dart';
import 'reminder_store.dart';
import 'today_widget_bridge.dart';

/// Android 无界面计划任务引擎的一次性装配、执行与释放。
///
/// 原生层只通过 [plannedMissionBackgroundMain] 进入；这里负责一次唤醒
/// 内的数据库、调度、提醒呈现、桌面快照和资源释放，不创建前台页面。
Future<void> runAndroidPlannedMissionBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bridge = PlannedAlarmBridge();
  final database = AppDatabase();
  final missions = MissionService(DriftMissionRepository(database));
  PlannedMissionScheduler? scheduler;
  bool failed = false;
  try {
    final dir = await getApplicationSupportDirectory();
    final store = ReminderStore(
      File('${dir.path}/reminders.json'),
      recoverCorruption: false,
    );
    await store.load();
    scheduler = PlannedMissionScheduler(
      missions: missions,
      now: DateTime.now,
      beforeRefresh: bridge.beginSync,
      scheduleInSystem: bridge.schedule,
    );
    // 一次唤醒只做一次事务与下一次唤醒安排；不订阅长存的前台变更流。
    await scheduler.refresh();
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mission'),
      ),
    );
    final dispatcher = AndroidNotificationDispatcher(
      plugin: plugin,
      exactAlarmsAllowed: false,
    );
    final details = await missions.reader.findReminderCandidates();
    for (final detail in details) {
      final id = detail.mission.id;
      if (detail.events.isNotEmpty || detail.phase == MissionPhase.cancelled) {
        for (final entry in store.notificationIds.entries) {
          if (entry.key.startsWith('mission-$id-startReminder-')) {
            await dispatcher.cancel(entry.value);
          }
        }
      }
      final notificationId = store.notificationIds['mission-$id-execution'];
      if (notificationId != null &&
          (detail.phase == MissionPhase.running ||
              detail.phase == MissionPhase.paused ||
              detail.phase == MissionPhase.reportPending)) {
        await dispatcher.show(executionReminder(detail, notificationId));
      }
      final start = detail.schedule.fixedStartAt;
      if (detail.phase == MissionPhase.notStarted &&
          start != null &&
          !start.isAfter(DateTime.now()) &&
          start
              .add(Duration(minutes: detail.schedule.plannedDurationMinutes))
              .isAfter(DateTime.now())) {
        // 保留当前执行的冲突策略：明确提醒，不伪装成该计划已经开始。
        final key = 'mission-$id-startReminder-${detail.schedule.id}-waiting';
        final reminderId = store.notificationIds[key];
        if (reminderId != null) {
          await dispatcher.show(
            ReminderRequest(
              idempotencyKey: key,
              notificationId: reminderId,
              missionId: id,
              scheduleRevisionId: detail.schedule.id,
              kind: ReminderKind.upcomingReminder,
              title: '计划任务等待开始：${detail.mission.title}',
              body: '另一个任务正在执行，点击查看并处理',
              expectedSequence: detail.lastSequence,
              candidateEventIds: const {},
            ),
          );
        }
      }
    }
  } catch (error, stack) {
    failed = true;
    debugPrint('计划任务后台执行失败：$error\n$stack');
    await PlannedAlarmBridge.channel.invokeMethod<void>('failed');
    await bridge.beginSync();
    await bridge.schedule(DateTime.now().add(const Duration(seconds: 30)));
  } finally {
    try {
      // STOP may already have committed even if subsequent work failed.
      await TodayWidgetBridge.publish(missions);
    } catch (error) {
      debugPrint('后台桌面快照更新失败：${error.runtimeType}');
    }
    await closeResources(
      [
        (name: 'scheduler', close: () async => scheduler?.dispose()),
        (name: 'missions', close: missions.dispose),
        (name: 'database', close: database.close),
        (
          name: 'finished',
          close: () => PlannedAlarmBridge.channel.invokeMethod<void>(
            'finished',
            {'failed': failed},
          ),
        ),
      ],
      onError: (name, error, stack) {
        failed = true;
        debugPrint('后台资源释放失败 [$name]：${error.runtimeType}\n$stack');
      },
    );
  }
}
