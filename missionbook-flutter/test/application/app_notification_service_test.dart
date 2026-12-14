import 'dart:io';
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/app_notification_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/data/notifications/reminder_store.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';
import '../support/service_fixtures.dart';

/// 记录全部分发动作，测试按幂等键断言“调度不重复、补发只一次”。
class _FakeDispatcher implements NotificationDispatcher {
  Future<void> Function()? beforeSchedule;
  final scheduled = <String, ReminderRequest>{};
  final shown = <String>[];
  final cancelled = <int>[];
  final visible = <int, ReminderRequest>{};

  @override
  bool get supportsScheduling => true;

  @override
  Future<void> schedule(ReminderRequest request) async {
    await beforeSchedule?.call();
    scheduled[request.idempotencyKey] = request;
  }

  @override
  Future<void> cancel(int notificationId) async {
    cancelled.add(notificationId);
    scheduled.removeWhere(
      (_, request) => request.notificationId == notificationId,
    );
    visible.remove(notificationId);
  }

  @override
  Future<void> show(ReminderRequest request) async {
    shown.add(request.idempotencyKey);
    visible[request.notificationId] = request;
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late Directory tempDir;
  late ReminderStore store;
  late _FakeDispatcher dispatcher;
  late DateTime now;
  late AppNotificationService service;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('reminder_store_test');
    database = AppDatabase(executor: NativeDatabase.memory());
    now = DateTime.utc(2026, 10, 25, 0);
    missions = MissionService(
      DriftMissionRepository(database, clock: () => now),
    );
    store = ReminderStore(File('${tempDir.path}/reminders.json'));
    dispatcher = _FakeDispatcher();
    service = AppNotificationService(
      missions: missions,
      store: store,
      dispatcher: dispatcher,
      now: () => now,
    );
  });

  tearDown(() async {
    await service.dispose();
    await missions.dispose();
    await database.close();
    tempDir.deleteSync(recursive: true);
  });

  test('刷新失败与关闭重叠仍能释放流，关闭后不会重新刷新或接收动作', () async {
    await createMissionForTest(
      missions,
      title: '关闭边界',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: now.add(const Duration(hours: 2)),
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    dispatcher.beforeSchedule = () async {
      entered.complete();
      await release.future;
    };
    final starting = expectLater(service.start(), throwsStateError);
    await entered.future;
    final closing = service.dispose();
    release.completeError(StateError('dispatch failed'));
    await starting;
    await closing;
    dispatcher.beforeSchedule = () async =>
        throw StateError('closed service must not schedule');
    await service.start();
    await service.refresh();
    service.reportFailure('closed');
    expect(service.takePendingUiActions(), isEmpty);
  });

  test('提醒 UI 队列有界并保留最新操作，重复刷新保持当前版本编号', () async {
    await createMissionForTest(
      missions,
      title: '稳定编号',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: now.add(const Duration(hours: 2)),
    );
    await service.start();
    final before = store.notificationIds;
    await service.refresh();
    await service.refresh();
    expect(store.notificationIds, before);
    for (var i = 0; i < 100; i++) {
      service.reportFailure('message $i');
    }
    final pending = service.takePendingUiActions();
    expect(pending, hasLength(64));
    expect(pending.last.message, 'message 99');
  });

  test('通知 UI 队列超过 64 时标记溢出，消费端只提示一次', () async {
    for (var i = 0; i < 65; i++) {
      service.reportFailure('动作 $i');
    }
    expect(service.uiQueueOverflowed, isTrue);
    // 最旧的“动作 0”被丢弃，最新动作仍保留在队列中。
    final pending = service.takePendingUiActions();
    expect(pending, hasLength(64));
    expect(pending.first.message, '动作 1');
    expect(pending.last.message, '动作 64');
    // 消费端只拿到一次提示，之后再读为 null，不会重复弹出。
    expect(service.consumeUiQueueOverflowNotice(), '部分旧通知操作已丢弃，请核对当前任务');
    expect(service.uiQueueOverflowed, isFalse);
    expect(service.consumeUiQueueOverflowNotice(), isNull);
  });

  Future<String> createFixed({
    required String title,
    required DateTime fixedStartAt,
  }) async {
    await createMissionForTest(
      missions,
      title: title,
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: fixedStartAt,
    );
    return (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).singleWhere((detail) => detail.mission.title == title).mission.id;
  }

  test('FIXED 未来任务调度开始提醒；同幂等键重复对账不重复安排', () async {
    final id = await createFixed(
      title: '定时任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 2),
    );
    await service.refresh();
    await service.refresh();
    expect(dispatcher.scheduled.length, 1);
    final request = dispatcher.scheduled.values.single;
    expect(request.kind, ReminderKind.upcomingReminder);
    expect(request.scheduledFor, DateTime.utc(2026, 10, 25, 1, 50));
    // 幂等键绑定排期版本：改期后是新键，不会沿用旧延后。
    expect(
      request.idempotencyKey,
      contains('-startReminder-${request.scheduleRevisionId}'),
    );
    // 仍需提醒的任务必须留在对账集合里，避免远期任务落榜后丢提醒。
    expect(store.synchronizedMissions, contains(id));
  });

  test('FLEXIBLE 与已取消任务不安排开始提醒', () async {
    await createMissionForTest(
      missions,
      title: '自选任务',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    await createFixed(
      title: '将取消',
      fixedStartAt: DateTime.utc(2026, 10, 25, 2),
    );
    final all = await missions.findScheduledOn(scheduledDate: '2026-10-25');
    final cancelledId = all
        .firstWhere((detail) => detail.mission.title == '将取消')
        .mission
        .id;
    await missions.cancel(missionId: cancelledId);
    await service.refresh();
    expect(dispatcher.scheduled, isEmpty);
    // 已取消和没有固定排期的任务不再需要提醒对账，不能永久占住集合。
    expect(store.synchronizedMissions, isEmpty);
  });

  test('修改提前提醒立即重排且不改变排期；关闭后撤销提醒', () async {
    final id = await createFixed(
      title: '提醒设置',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await service.refresh();
    await service.setReminderLeadMinutes(30);
    expect(
      dispatcher.scheduled.values.single.scheduledFor,
      DateTime.utc(2026, 10, 25, 0, 30),
    );
    expect(
      (await missions.findDetail(missionId: id))!.schedule.fixedStartAt,
      DateTime.utc(2026, 10, 25, 1),
    );
    await service.setReminderLeadMinutes(-1);
    expect(dispatcher.scheduled, isEmpty);
  });

  test('过期未送达补发一次并标记；已送达不反复弹出', () async {
    final id = await createFixed(
      title: '过期任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    now = DateTime.utc(2026, 10, 25, 3); // 计划时刻已过
    await service.refresh();
    expect(dispatcher.shown, hasLength(1), reason: '过期未送达补发一次');
    expect(store.preferenceOf(id)!.delivered, isTrue);
    await service.refresh();
    expect(dispatcher.shown, hasLength(1), reason: '已送达不反复弹出');
  });

  test('改期作废旧偏好；已开始任务清理提醒与偏好', () async {
    final id = await createFixed(
      title: '改期任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await service.refresh();
    await store.markDelivered(id);
    // 改期：固定开始时刻变化 → 追加排期版本。
    final before = (await missions.findDetail(missionId: id))!;
    await missions.edit(
      original: before,
      input: MissionEditInput(
        title: '改期任务',
        objective: before.executionPlan.objective,
        scheduledDate: '2026-10-25',
        plannedDurationMinutes: 30,
        timePolicy: TimePolicy.fixed,
        fixedStartAt: DateTime.utc(2026, 10, 25, 5),
      ),
    );
    await service.refresh();
    final pref = store.preferenceOf(id)!;
    expect(pref.delivered, isFalse, reason: '新排期应重新提醒');
    // 新版本按新时刻重排；旧幂等键的调度已撤销，不再生效。
    final rescheduled = dispatcher.scheduled.values
        .where(
          (request) =>
              request.scheduledFor == DateTime.utc(2026, 10, 25, 4, 50),
        )
        .toList();
    expect(rescheduled, hasLength(1));
    expect(
      dispatcher.cancelled,
      isNot(contains(rescheduled.single.notificationId)),
      reason: '旧键撤销、新键生效',
    );
    // 开始执行后提醒与偏好一并清理。
    final started = (await missions.findDetail(missionId: id))!;
    now = DateTime.utc(2026, 10, 25, 5);
    await missions.execute(
      missions.prepareExecution(
        detail: started,
        type: ExecutionEventType.start,
      ),
    );
    await service.refresh();
    expect(store.preferenceOf(id), isNull);
    expect(dispatcher.cancelled, isNotEmpty);
  });

  test('通知动作走 MissionService 工作流；旧 sequence 只回 stale 不写事实', () async {
    final id = await createFixed(
      title: '动作任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await service.refresh();
    final request = dispatcher.scheduled.values.single;
    // 提前提醒只打开详情，不能提前写 START。到点使用统一自动执行入口。
    expect(
      await service.handleAction(request, actionId: ''),
      NotificationActionResult.openMission,
    );
    now = DateTime.utc(2026, 10, 25, 1);
    await missions.reconcileScheduledMissions();
    // 原来的预告点击仍只是打开任务。
    expect(
      await service.handleAction(request, actionId: ''),
      NotificationActionResult.openMission,
    );
    final afterStart = (await missions.findDetail(missionId: id))!;
    expect(afterStart.events, hasLength(1));
    // 已处理的同一候选动作静默幂等，不写事实也不重复提示。
    expect(
      await service.handleAction(request, actionId: ''),
      NotificationActionResult.openMission,
    );
    expect(
      (await missions.findDetail(missionId: id))!.events,
      hasLength(1),
      reason: '延迟的旧按钮不能修改后来状态（§7.2）',
    );
    // 「停止」动作：RUNNING 时写 PAUSE，再交回 UI 打开 END 确认。
    final running = (await missions.findDetail(missionId: id))!;
    final stopRequest = ReminderRequest(
      idempotencyKey: 'mission-$id-executionRunning-${running.schedule.id}',
      notificationId: 99,
      missionId: id,
      scheduleRevisionId: running.schedule.id,
      kind: ReminderKind.executionRunning,
      title: '',
      body: '',
      expectedSequence: running.lastSequence,
      candidateEventIds: const {},
    );
    expect(
      await service.handleAction(stopRequest, actionId: 'stop'),
      NotificationActionResult.openEndConfirm,
    );
    final afterStop = (await missions.findDetail(missionId: id))!;
    expect(afterStop.phase.name, 'paused');
    expect(afterStop.events, hasLength(2));
  });

  test('提醒设置关闭重开仍在', () async {
    await createFixed(
      title: '持久任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await service.refresh();
    await service.setReminderLeadMinutes(15);
    // 重新打开：同一文件读回提醒设置。
    final reopened = ReminderStore(File('${tempDir.path}/reminders.json'));
    await reopened.load();
    expect(reopened.reminderLeadMinutes, 15);
    expect(await reopened.notificationIdOf('any-key'), isPositive);
  });
  test('关闭提前提醒也保留到点冲突提醒，不自动暂停当前任务且反复刷新不重复弹出', () async {
    await createMissionForTest(
      missions,
      title: '当前任务',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    final current = (await missions.reader.findAllDetails()).single;
    await missions.execute(
      missions.prepareExecution(
        detail: current,
        type: ExecutionEventType.start,
      ),
    );
    final id = await createFixed(
      title: '到点任务',
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await service.setReminderLeadMinutes(-1);
    now = DateTime.utc(2026, 10, 25, 1);
    await missions.reconcileScheduledMissions();
    await service.refresh();
    final waiting = dispatcher.visible.values.where(
      (request) => request.body == '待开始 · 其他任务执行中',
    );
    expect(waiting, hasLength(1));
    final shownCount = dispatcher.shown.length;
    await service.refresh();
    expect(
      dispatcher.shown.where((key) => key.endsWith('-waiting')),
      hasLength(1),
    );
    expect(
      dispatcher.visible.values.where(
        (request) => request.body == '待开始 · 其他任务执行中',
      ),
      hasLength(1),
    );
    expect((await missions.findDetail(missionId: id))!.events, isEmpty);
    expect(
      (await missions.findDetail(missionId: current.mission.id))!.events,
      hasLength(1),
    );
    expect(dispatcher.shown.length, greaterThanOrEqualTo(shownCount));
  });
}
