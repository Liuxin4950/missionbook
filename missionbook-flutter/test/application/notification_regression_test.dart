import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/notifications/app_notification_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/data/notifications/reminder_store.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';

class StateDispatcher implements NotificationDispatcher {
  final scheduled = <int, ReminderRequest>{};
  final visible = <int, ReminderRequest>{};
  @override
  bool get supportsScheduling => true;
  @override
  Future<void> schedule(ReminderRequest request) async {
    scheduled[request.notificationId] = request;
  }

  @override
  Future<void> show(ReminderRequest request) async {
    visible[request.notificationId] = request;
  }

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
    visible.remove(id);
  }
}

void main() {
  late AppDatabase db;
  late MissionService missions;
  late Directory dir;
  late ReminderStore store;
  late StateDispatcher dispatcher;
  late AppNotificationService service;
  late DateTime now;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mission-review-fixture-');
    db = AppDatabase(executor: NativeDatabase.memory());
    now = DateTime.utc(2026, 10, 25);
    missions = MissionService(
      DriftMissionRepository(db, clock: () => now),
      clock: () => now,
    );
    store = ReminderStore(File('${dir.path}/reminders.json'));
    dispatcher = StateDispatcher();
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
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<String> create({int duration = 30}) async {
    final request = missions.prepareCreation(
      title: 'review',
      scheduledDate: '2026-10-25',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: duration,
      timePolicy: TimePolicy.fixed,
      fixedStartAt: DateTime.utc(2026, 10, 25, 1),
    );
    await missions.createPrepared(request);
    return (await missions.findScheduledOn(
      scheduledDate: '2026-10-25',
    )).single.mission.id;
  }

  Future<void> reschedule(String id, {bool flexible = false}) async {
    final detail = (await missions.findDetail(missionId: id))!;
    await missions.edit(
      original: detail,
      input: MissionEditInput(
        title: detail.mission.title,
        objective: detail.executionPlan.objective,
        scheduledDate: '2026-10-25',
        plannedDurationMinutes: 30,
        timePolicy: flexible ? TimePolicy.flexible : TimePolicy.fixed,
        fixedStartAt: flexible ? null : DateTime.utc(2026, 10, 25, 5),
      ),
    );
  }

  test(
    'reschedule removes the previous revision pending notification',
    () async {
      final id = await create();
      await service.refresh();
      final oldId = dispatcher.scheduled.keys.single;
      await reschedule(id);
      await service.refresh();
      expect(dispatcher.scheduled.containsKey(oldId), isFalse);
    },
  );
  test('FIXED to FLEXIBLE removes the original reminder', () async {
    final id = await create();
    await service.refresh();
    await reschedule(id, flexible: true);
    await service.refresh();
    expect(dispatcher.scheduled, isEmpty);
  });
  test('overdue catch-up remains visible after refresh', () async {
    await create();
    now = DateTime.utc(2026, 10, 25, 3);
    await service.refresh();
    expect(dispatcher.visible.length, 1);
  });
  test('old schedule payload cannot start rescheduled mission', () async {
    final id = await create();
    await service.refresh();
    final oldRequest = dispatcher.scheduled.values.single;
    await reschedule(id);
    expect(
      await service.handleAction(oldRequest, actionId: 'start'),
      NotificationActionResult.stale,
    );
    expect((await missions.findDetail(missionId: id))!.events, isEmpty);
  });
  test(
    'allocated notification id survives restart without collision',
    () async {
      await create();
      await service.refresh();
      final allocated = dispatcher.scheduled.keys.single;
      final reopened = ReminderStore(store.file);
      await reopened.load();
      expect(
        await reopened.notificationIdOf('unrelated-new-key'),
        isNot(allocated),
      );
    },
  );
  test(
    'notification body opens task without writing execution facts',
    () async {
      final id = await create();
      await service.refresh();
      final request = dispatcher.scheduled.values.single;
      expect(
        await service.handleAction(request, actionId: ''),
        NotificationActionResult.openMission,
      );
      expect((await missions.findDetail(missionId: id))!.events, isEmpty);
      expect(
        service.takePendingUiActions().single.result,
        NotificationActionResult.openMission,
      );
    },
  );
  test('未知通知动作无效，不改变自动开始', () async {
    final id = await create();
    await service.refresh();
    final request = dispatcher.scheduled.values.single;
    expect(
      await service.handleAction(request, actionId: 'snooze'),
      NotificationActionResult.stale,
    );
    expect((await missions.findDetail(missionId: id))!.events, isEmpty);
  });
  test('弹性任务暂停后结束，旧版本遗漏的同步记录也能清除', () async {
    final id = await create();
    await reschedule(id, flexible: true);
    for (final type in [
      ExecutionEventType.start,
      ExecutionEventType.pause,
      ExecutionEventType.end,
    ]) {
      final detail = (await missions.findDetail(missionId: id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: type,
          report: type == ExecutionEventType.end
              ? UserReportedResult.completed
              : null,
        ),
      );
      await service.refresh();
      if (type == ExecutionEventType.pause) {
        expect(
          dispatcher.visible.values.single.kind,
          ReminderKind.executionPaused,
        );
        await store.rememberSynchronizedMissions({});
      }
    }
    expect(dispatcher.visible, isEmpty);
  });

  test('执行摘要复用真实时间规则：暂停冻结、延长不恢复、继续累计、END撤销', () async {
    final id = await create(duration: 120);
    await service.refresh();
    now = DateTime.utc(2026, 10, 25, 1);
    await missions.reconcileScheduledMissions();
    now = now.add(const Duration(seconds: 75));
    await service.refresh();
    final running = dispatcher.visible.values.single;
    expect(running.focusMilliseconds, 75000);
    expect(running.body, '执行中 · 01:15 / 120 分钟');
    expect(running.budgetMinutes, 120);
    Future<void> act(
      ExecutionEventType type, {
      int? minutes,
      UserReportedResult? report,
    }) async {
      final detail = (await missions.findDetail(missionId: id))!;
      await missions.execute(
        missions.prepareExecution(
          detail: detail,
          type: type,
          minutes: minutes,
          report: report,
        ),
      );
      await service.refresh();
    }

    await act(ExecutionEventType.pause);
    now = now.add(const Duration(minutes: 10));
    await act(ExecutionEventType.extend, minutes: 5);
    final paused = dispatcher.visible.values.single;
    expect(paused.kind, ReminderKind.executionPaused);
    expect(paused.focusMilliseconds, 75000);
    expect(paused.budgetMinutes, 125);
    expect(paused.notificationId, running.notificationId);
    expect(paused.expectedSequence, 3);
    await act(ExecutionEventType.resume);
    now = now.add(const Duration(seconds: 45));
    await service.refresh();
    expect(dispatcher.visible.values.single.focusMilliseconds, 120000);
    now = now.add(const Duration(hours: 1));
    await service.refresh();
    expect(dispatcher.visible.values.single.body, contains('01:02:00'));
    final correctTime = now;
    now = now.subtract(const Duration(hours: 2));
    await service.refresh();
    expect(dispatcher.visible.values.single.clockBehind, isTrue);
    expect(dispatcher.visible.values.single.body, contains('请校时'));
    now = correctTime;
    await act(ExecutionEventType.end, report: UserReportedResult.completed);
    expect(dispatcher.visible, isEmpty);
  });

  test(
    'concurrent duplicate stop callback emits one confirmation and one PAUSE',
    () async {
      final id = await create();
      await service.refresh();
      now = DateTime.utc(2026, 10, 25, 1);
      await missions.reconcileScheduledMissions();
      await service.refresh();
      final request = dispatcher.visible.values.single;
      final results = await Future.wait([
        service.handleAction(request, actionId: 'stop'),
        service.handleAction(request, actionId: 'stop'),
      ]);
      expect(results, [
        NotificationActionResult.openEndConfirm,
        NotificationActionResult.handled,
      ]);
      expect((await missions.findDetail(missionId: id))!.events, hasLength(2));
      expect(
        service.takePendingUiActions().where(
          (a) => a.result == NotificationActionResult.openEndConfirm,
        ),
        hasLength(1),
      );
    },
  );

  test(
    '弹性任务开始、暂停、结束后重启不残留通知，且不影响另一运行中任务',
    () async {
      final flex = missions.prepareCreation(
        title: '弹性任务',
        scheduledDate: '2026-10-25',
        timeZone: 'Asia/Shanghai',
        timePolicy: TimePolicy.flexible,
        plannedDurationMinutes: 30,
      );
      final other = missions.prepareCreation(
        title: '并行任务',
        scheduledDate: '2026-10-25',
        timeZone: 'Asia/Shanghai',
        timePolicy: TimePolicy.flexible,
        plannedDurationMinutes: 45,
      );
      await missions.createPrepared(flex);
      await missions.createPrepared(other);
      final flexId = flex.mission.id;
      final otherId = other.mission.id;

      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: flexId))!,
          type: ExecutionEventType.start,
        ),
      );
      // 同一时间只允许一个运行中任务：先暂停弹性任务再开始并行任务，测试结束弹性任务不影响并行任务。
      await service.refresh();
      expect(dispatcher.visible, hasLength(1));

      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: flexId))!,
          type: ExecutionEventType.pause,
        ),
      );
      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: otherId))!,
          type: ExecutionEventType.start,
        ),
      );
      await service.refresh();
      expect(dispatcher.visible, hasLength(2));
      final otherBefore = dispatcher.visible.values.singleWhere(
        (r) => r.missionId == otherId,
      );

      await missions.execute(
        missions.prepareExecution(
          detail: (await missions.findDetail(missionId: flexId))!,
          type: ExecutionEventType.end,
          report: UserReportedResult.completed,
        ),
      );
      await service.refresh();
      final otherAfter = dispatcher.visible.values.single;
      expect(otherAfter.missionId, otherId);
      expect(otherAfter.expectedSequence, otherBefore.expectedSequence);

      // 模拟冷启动：重新加载 ReminderStore 与新服务实例。
      final restarted = AppNotificationService(
        missions: missions,
        store: store,
        dispatcher: dispatcher,
        now: () => now,
      );
      await restarted.start();
      expect(dispatcher.visible.values.map((r) => r.missionId), [otherId]);
      expect(
        store.notificationIds.keys.where((k) => k.contains(flexId)),
        isEmpty,
      );
      await restarted.dispose();
    },
  );

  test('任务 reset 撤销执行通知，FIXED 转 FLEXIBLE 清理预分配执行通知编号', () async {
    final fixedId = await create();
    await service.refresh();
    expect(
      store.notificationIds.containsKey('mission-$fixedId-execution'),
      isTrue,
    );
    // 固定转弹性（未开始）：必须遗忘预分配执行编号。
    final detail = (await missions.findDetail(missionId: fixedId))!;
    await missions.edit(
      original: detail,
      input: MissionEditInput(
        title: detail.mission.title,
        objective: detail.executionPlan.objective,
        scheduledDate: detail.schedule.scheduledDate,
        plannedDurationMinutes: detail.schedule.plannedDurationMinutes,
        timePolicy: TimePolicy.flexible,
        fixedStartAt: null,
        operationId: 'fixed-to-flex-1',
      ),
    );
    await service.refresh();
    expect(
      store.notificationIds.containsKey('mission-$fixedId-execution'),
      isFalse,
    );

    // 开始 -> 结束 -> reset：确认通知清理且 reset 不会重新产生通知。
    await missions.execute(
      missions.prepareExecution(
        detail: (await missions.findDetail(missionId: fixedId))!,
        type: ExecutionEventType.start,
      ),
    );
    await service.refresh();
    expect(dispatcher.visible, hasLength(1));

    await missions.execute(
      missions.prepareExecution(
        detail: (await missions.findDetail(missionId: fixedId))!,
        type: ExecutionEventType.end,
        report: UserReportedResult.completed,
      ),
    );
    final proposal = await missions.reader.prepareMaintenance(
      action: MissionMaintenanceAction.reset,
      ids: [fixedId],
    );
    await missions.applyMaintenance(proposal);
    await service.refresh();
    expect(dispatcher.visible, isEmpty);
    expect(
      store.notificationIds.containsKey('mission-$fixedId-execution'),
      isFalse,
    );
  });
}
