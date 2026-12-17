import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/presentation/missions/all/mission_timetable.dart';
import 'package:timezone/data/latest.dart' as tz;

ScheduledMission fixedMission(
  String id,
  String title,
  DateTime start,
  int minutes,
) => ScheduledMission(
  mission: Mission(
    id: id,
    title: title,
    createdAt: start,
    updatedAt: start,
  ),
  schedule: MissionScheduleRevision(
    id: 'schedule-$id',
    missionId: id,
    revisionNumber: 1,
    scheduledDate: '2026-12-16',
    timeZone: 'Asia/Shanghai',
    timePolicy: TimePolicy.fixed,
    fixedStartAt: start,
    plannedDurationMinutes: minutes,
    changedAt: start,
  ),
);

void main() {
  setUpAll(tz.initializeTimeZones);

  testWidgets('可用高度被压缩时，30 分钟任务仍显示标题', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MissionTimetable(
            day: DateTime.utc(2026, 12, 16),
            // 早间 30 分钟任务加一段晚间长任务，窗口被拉到全天，密度随之压缩。
            records: [
              fixedMission(
                'short',
                '精读一段材料',
                DateTime.utc(2026, 12, 16, 1),
                30,
              ),
              fixedMission(
                'long',
                '晚间复习',
                DateTime.utc(2026, 12, 16, 12),
                180,
              ),
            ],
            onOpen: (_) {},
            clock: () => DateTime.utc(2026, 12, 16, 4),
            additionalHeaderExtent: 72,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('精读一段材料'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('timetable-slot-short'))).height,
      greaterThanOrEqualTo(20),
    );
    // 短时段仍提示到列表查看完整信息。
    expect(find.text('1 项较短时段 · 在列表中查看'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
