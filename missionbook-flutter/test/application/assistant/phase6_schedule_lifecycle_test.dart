import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_tool_router.dart';
import 'package:mission_book/application/assistant/planning_schedule.dart';

void main() {
  group('computeNextScheduleRun', () {
    test('computes after, at, every, daily and weekly slots', () {
      final base = DateTime(2026, 6, 15, 10, 0); // Monday

      final after = computeNextScheduleRun(
        kind: PlanningScheduleKind.after,
        after: base,
        intervalMinutes: 15,
      );
      expect(after, base.toUtc().add(const Duration(minutes: 15)));

      final atFuture = computeNextScheduleRun(
        kind: PlanningScheduleKind.at,
        after: base,
        oneShotAt: base.add(const Duration(hours: 2)),
      );
      expect(atFuture, base.add(const Duration(hours: 2)).toUtc());

      final atPast = computeNextScheduleRun(
        kind: PlanningScheduleKind.at,
        after: base,
        oneShotAt: base.subtract(const Duration(minutes: 1)),
      );
      expect(atPast, isNull);

      final every = computeNextScheduleRun(
        kind: PlanningScheduleKind.every,
        after: base,
        intervalMinutes: 30,
      );
      expect(every, base.toUtc().add(const Duration(minutes: 30)));

      final dailyLaterToday = computeNextScheduleRun(
        kind: PlanningScheduleKind.daily,
        after: base,
        hour: 18,
        minute: 30,
      );
      expect(dailyLaterToday?.toLocal(), DateTime(2026, 6, 15, 18, 30));

      final dailyTomorrow = computeNextScheduleRun(
        kind: PlanningScheduleKind.daily,
        after: base,
        hour: 9,
        minute: 0,
      );
      expect(dailyTomorrow?.toLocal(), DateTime(2026, 6, 16, 9, 0));

      final weeklyWednesday = computeNextScheduleRun(
        kind: PlanningScheduleKind.weekly,
        after: base,
        hour: 8,
        minute: 0,
        weekdays: const [3],
      );
      expect(weeklyWednesday?.toLocal(), DateTime(2026, 6, 17, 8, 0));
    });
  });

  group('PlanningScheduleService', () {
    test(
      'coalesces missed recurring runs and disables one-shot after firing',
      () async {
        var now = DateTime.utc(2026, 6, 15, 8, 0);
        final delivered = <String>[];
        final store = MemoryPlanningScheduleStore();
        final service = PlanningScheduleService(
          store: store,
          clock: () => now,
          onDeliver: (task) async {
            delivered.add(task.title);
          },
        );
        addTearDown(service.dispose);
        await service.start();

        final recurring = await service.create(
          sessionId: 'sess-1',
          title: '每小时检查',
          prompt: '检查进度',
          kind: PlanningScheduleKind.every,
          intervalMinutes: 60,
        );
        final oneShot = await service.create(
          sessionId: 'sess-1',
          title: '半小时后提醒',
          prompt: '收尾',
          kind: PlanningScheduleKind.after,
          intervalMinutes: 30,
        );
        expect(service.hasEnabledTasks, isTrue);

        // Simulate app asleep for 5 hours: recurring must coalesce into ONE run
        // and advance to a future slot (> now).
        now = now.add(const Duration(hours: 5));
        await service.checkDueTasks();

        expect(delivered, containsAll(['每小时检查', '半小时后提醒']));
        expect(delivered.where((t) => t == '每小时检查').length, 1);

        final refreshedRecurring = service.tasks.firstWhere(
          (t) => t.id == recurring.id,
        );
        expect(refreshedRecurring.enabled, isTrue);
        expect(refreshedRecurring.nextRunAt!.isAfter(now), isTrue);
        expect(refreshedRecurring.history, hasLength(1));
        expect(refreshedRecurring.history.single.succeeded, isTrue);

        final refreshedOneShot = service.tasks.firstWhere(
          (t) => t.id == oneShot.id,
        );
        expect(refreshedOneShot.enabled, isFalse);
        expect(refreshedOneShot.nextRunAt, isNull);
      },
    );

    test(
      'supports runNow, toggle, delete and caps delivery history at 50',
      () async {
        var now = DateTime.utc(2026, 6, 15, 8, 0);
        final service = PlanningScheduleService(
          store: MemoryPlanningScheduleStore(),
          clock: () => now,
          onDeliver: (_) async {},
        );
        addTearDown(service.dispose);
        await service.start();

        final task = await service.create(
          sessionId: 'sess-1',
          title: '定时巡检',
          prompt: '巡检',
          kind: PlanningScheduleKind.every,
          intervalMinutes: 120,
        );

        for (var i = 0; i < 55; i++) {
          now = now.add(const Duration(seconds: 1));
          await service.runNow(task.id);
        }
        expect(service.tasks.single.history.length, 50);

        await service.setEnabled(task.id, false);
        expect(service.tasks.single.enabled, isFalse);
        expect(service.hasEnabledTasks, isFalse);

        await service.setEnabled(task.id, true);
        expect(service.tasks.single.enabled, isTrue);

        await service.delete(task.id);
        expect(service.tasks, isEmpty);
      },
    );
  });

  group('planningSchedule router & tray policy', () {
    test('审核显示有效规则，旧版不完整输入不会导致界面异常', () {
      expect(PlanningScheduledTask.describeProposal({'kind': 'daily'}), isNull);
      expect(
        PlanningScheduledTask.describeProposal({
          'kind': 'weekly',
          'hour': 20,
          'weekdays': [1, 5],
        }),
        '每周 周一、周五 20:00',
      );
      expect(
        PlanningScheduledTask.describeProposal({
          'kind': 'after',
          'intervalMinutes': 10,
        }),
        '延后 10 分钟（单次）',
      );
    });

    test('routes planningSchedule CRUD and resolves Chinese action labels', () {
      expect(
        resolveToolCall('planningSchedule', {'method': 'get'}).legacyName,
        'listPlanningSchedules',
      );
      expect(
        resolveToolCall('planningSchedule', {
          'method': 'post',
          'title': '日报',
          'prompt': '汇总进度',
          'kind': 'daily',
          'hour': 20,
        }).legacyName,
        'createPlanningSchedule',
      );
      expect(
        assistantToolActionLabel('planningSchedule', {
          'method': 'post',
          'title': '日报',
          'prompt': '汇总',
          'kind': 'daily',
          'hour': 20,
        }, isWrite: true),
        '创建定时任务',
      );
    });

    test('AssistantExecutionPolicy persists minimizeToTrayWhenActive', () {
      const defaults = AssistantExecutionPolicy();
      expect(defaults.minimizeToTrayWhenActive, isTrue);

      final custom = defaults.copyWith(minimizeToTrayWhenActive: false);
      final restored = AssistantExecutionPolicy.fromJson(custom.toJson());
      expect(restored.minimizeToTrayWhenActive, isFalse);
    });

    test('AssistantExecutionPolicy persists larger configurable budgets', () {
      const defaults = AssistantExecutionPolicy();
      expect(defaults.summaryMaxTokens, 8192);
      expect(defaults.backgroundAnalysisMaxTokens, 8192);

      final custom = defaults.copyWith(
        summaryMaxTokens: 32768,
        backgroundAnalysisMaxTokens: 16384,
      );
      final restored = AssistantExecutionPolicy.fromJson(custom.toJson());
      expect(restored.summaryMaxTokens, 32768);
      expect(restored.backgroundAnalysisMaxTokens, 16384);
      expect(
        () => const AssistantExecutionPolicy(
          backgroundAnalysisMaxTokens: 100,
        ).validate(),
        throwsArgumentError,
      );
      expect(
        () =>
            const AssistantExecutionPolicy(summaryMaxTokens: 100000).validate(),
        throwsArgumentError,
      );
    });
  });
}
