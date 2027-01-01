import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_schedule.dart';
import 'package:mission_book/data/assistant/device_state_planning_schedule_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/local/assistant_device_state.dart';

class _ControlledStore extends MemoryPlanningScheduleStore {
  bool fail = false;
  Completer<void>? pause;
  final saving = Completer<void>();

  @override
  Future<void> saveAll(List<PlanningScheduledTask> tasks) async {
    if (!saving.isCompleted) saving.complete();
    await pause?.future;
    if (fail) throw StateError('模拟写入失败');
    await super.saveAll(tasks);
  }
}

void main() {
  var now = DateTime.utc(2026, 12, 21);
  PlanningScheduleService createService(
    PlanningScheduleStore store, {
    PlanningScheduleDeliveryHandler? onDeliver,
  }) {
    final service = PlanningScheduleService(
      store: store,
      clock: () => now,
      onDeliver: onDeliver ?? (_) async {},
    );
    addTearDown(service.dispose);
    return service;
  }

  Future<PlanningScheduledTask> add(PlanningScheduleService s, String name) =>
      s.create(
        sessionId: 'session',
        title: name,
        prompt: '提醒我',
        kind: PlanningScheduleKind.after,
        intervalMinutes: 10,
      );

  test('读取旧设备键并迁移，新键损坏不回退或覆盖，重试可以恢复', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    final state = AssistantDeviceState(db);
    const key = DeviceStatePlanningScheduleStore.stateKey;
    final store = DeviceStatePlanningScheduleStore(state);
    final old = await add(createService(MemoryPlanningScheduleStore()), '旧任务');
    await state.save(key, {
      'tasks': [old.toJson()],
    });
    expect((await store.loadAll()).single.id, old.id);
    final invalid = {
      'tasks': [
        old.toJson(),
        {...old.toJson(), 'id': 'broken', 'kind': 'invalid'},
      ],
    };
    await state.saveSetting(key, invalid);
    final service = createService(store);
    await service.start();
    expect(service.loaded, isFalse);
    expect(service.error, contains('读取失败'));
    await expectLater(add(service, '不能覆盖'), throwsStateError);
    expect(await state.readSetting(key), invalid);
    await store.saveAll([old]);
    await service.start();
    expect(service.error, isNull);
    await service.delete(old.id);
    expect(await store.loadAll(), isEmpty);
  });
  test('旧任务保留历史默认规则与已存的触发时刻', () async {
    final old = await add(createService(MemoryPlanningScheduleStore()), '旧任务');
    final raw = old.toJson()..remove('intervalMinutes');
    expect(PlanningScheduledTask.fromJson(raw)!.intervalMinutes, 1);
    raw['kind'] = 'every';
    expect(PlanningScheduledTask.fromJson(raw)!.intervalMinutes, 60);
    raw['kind'] = 'weekly';
    final weekly = PlanningScheduledTask.fromJson(raw)!;
    expect(weekly.hour, 9);
    expect(weekly.weekdays, [DateTime.monday]);
    expect(weekly.nextRunAt, old.nextRunAt);
  });
  test('未完成写入不发布，交叠新建均落盘，保存异常不污染内存', () async {
    final store = _ControlledStore()..pause = Completer<void>();
    final service = createService(store);
    final first = add(service, '先');
    await store.saving.future;
    final second = add(service, '后');
    expect(service.tasks, isEmpty);
    store.pause!.complete();
    await Future.wait([first, second]);
    expect((await store.loadAll()).map((e) => e.title), ['先', '后']);
    store.fail = true;
    await expectLater(service.delete(service.tasks.first.id), throwsStateError);
    expect(service.tasks.map((e) => e.title), ['先', '后']);
  });
  test('投递前保存失败不发送，重试后合并执行，前一任务执行期间允许停用后一任务', () async {
    final store = _ControlledStore();
    final entered = Completer<void>();
    final release = Completer<void>();
    final delivered = <String>[];
    final service = createService(
      store,
      onDeliver: (task) async {
        delivered.add(task.title);
        if (!entered.isCompleted) entered.complete();
        await release.future;
      },
    );
    await add(service, '一');
    final second = await add(service, '二');
    now = now.add(const Duration(hours: 1));
    store.fail = true;
    await service.checkDueTasks();
    expect(service.error, isNotNull);
    expect(delivered, isEmpty);
    store.fail = false;
    final retry = service.start();
    await entered.future;
    await service.setEnabled(second.id, false);
    release.complete();
    await retry;
    await service.checkDueTasks();
    expect(delivered, ['一']);
    expect(service.tasks.first.history.single.succeeded, isTrue);
    expect(service.tasks.last.history, isEmpty);
  });
  test('立即投递失败传回管理界面并记录原因，保持下次触发时间', () async {
    final service = createService(
      MemoryPlanningScheduleStore(),
      onDeliver: (_) async => throw StateError('未配置可用模型'),
    );
    final task = await add(service, '检查');
    await expectLater(service.runNow(task.id), throwsStateError);
    final current = service.tasks.single;
    expect(current.history.single.succeeded, isFalse);
    expect(current.history.single.summary, contains('未配置可用模型'));
    expect(current.nextRunAt, task.nextRunAt);
  });
  test('不接受缺失或越界的时间，也不回退成默认九点或每小时', () async {
    final service = createService(MemoryPlanningScheduleStore());
    for (final kind in PlanningScheduleKind.values) {
      await expectLater(
        service.create(
          sessionId: 'session',
          title: '检查',
          prompt: '提醒',
          kind: kind,
        ),
        throwsArgumentError,
      );
    }
    final task = await add(service, '检查');
    await expectLater(
      service.update(
        taskId: task.id,
        kind: PlanningScheduleKind.weekly,
        hour: 8,
        weekdays: [0, 2],
      ),
      throwsArgumentError,
    );
    await expectLater(
      service.update(
        taskId: task.id,
        kind: PlanningScheduleKind.every,
        intervalMinutes: 0,
      ),
      throwsArgumentError,
    );
    expect(service.tasks.single, task);
  });
}
