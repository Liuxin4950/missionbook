import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';

void main() {
  final startAt = DateTime.utc(2026, 12, 21, 2);

  Future<({AppDatabase db, DriftMissionRepository repository})> openDevice(
    DateTime now,
  ) async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    final repository = DriftMissionRepository(db, clock: () => now);
    await repository.create(
      MissionCreation(
        mission: Mission(
          id: 'mission-fixed',
          title: '固定任务',
          verificationPolicy: VerificationPolicy.selfReport,
          createdAt: startAt,
          updatedAt: startAt,
        ),
        scheduleId: 'schedule-fixed',
        planId: 'plan-fixed',
        scheduledDate: '2026-12-21',
        timeZone: 'Asia/Shanghai',
        plannedDurationMinutes: 30,
        timePolicy: TimePolicy.fixed,
        fixedStartAt: startAt,
        objective: '完成固定任务',
        steps: const ['开始', '完成'],
      ),
    );
    return (db: db, repository: repository);
  }

  test('固定任务自动 START/STOP 编号跨设备确定一致且保持幂等', () async {
    final now = startAt;
    final phone = await openDevice(now);
    final tablet = await openDevice(now);
    addTearDown(phone.db.close);
    addTearDown(tablet.db.close);

    expect(await phone.repository.reconcileScheduledMissions(), ['mission-fixed']);
    expect(await tablet.repository.reconcileScheduledMissions(), ['mission-fixed']);
    final phoneStart = (await phone.repository.findDetail('mission-fixed'))!.events.single;
    final tabletStart = (await tablet.repository.findDetail('mission-fixed'))!.events.single;
    expect(phoneStart.id, tabletStart.id);
    expect(
      phoneStart.id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    // 再次唤醒保持幂等，不重复写入事件。
    expect(await phone.repository.reconcileScheduledMissions(), isEmpty);

    final endAt = startAt.add(const Duration(minutes: 31));
    final phoneLater = DriftMissionRepository(phone.db, clock: () => endAt);
    final tabletLater = DriftMissionRepository(tablet.db, clock: () => endAt);
    expect(await phoneLater.reconcileScheduledEnds(), ['mission-fixed']);
    expect(await tabletLater.reconcileScheduledEnds(), ['mission-fixed']);
    final phoneStop = (await phoneLater.findDetail('mission-fixed'))!.events.last;
    final tabletStop = (await tabletLater.findDetail('mission-fixed'))!.events.last;
    expect(phoneStop.id, tabletStop.id);
    expect(phoneStop.id, isNot(phoneStart.id));
    expect(phoneStop.id, matches(RegExp(r'[0-9a-f-]{36}$')));
    expect(await phoneLater.reconcileScheduledEnds(), isEmpty);
  });
}
