import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/domain/entities/execution_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/rules/mission_history_summary_rules.dart';
import 'package:mission_book/presentation/me/me_activity_display.dart';
import 'package:timezone/data/latest.dart' as tzdata;

MissionHistoryFacts _finishedFacts({
  required String id,
  required String scheduledDate,
  required DateTime endAt,
  DateTime? startAt,
  bool retrospective = false,
  UserExecutionReport? report,
}) {
  final revisionId = 'schedule-$id';
  final createdAt = DateTime.utc(2026, 1, 1);
  final events = retrospective
      ? [
          ExecutionEvent(
            id: 'end-$id',
            missionId: id,
            sequence: 1,
            type: ExecutionEventType.end,
            occurredAt: endAt,
            scheduleRevisionId: revisionId,
            userReportedResult: UserReportedResult.completed,
            isRetrospective: true,
            reason: '历史补记',
          ),
        ]
      : [
          ExecutionEvent(
            id: 'start-$id',
            missionId: id,
            sequence: 1,
            type: ExecutionEventType.start,
            occurredAt: startAt!,
            scheduleRevisionId: revisionId,
          ),
          ExecutionEvent(
            id: 'end-$id',
            missionId: id,
            sequence: 2,
            type: ExecutionEventType.end,
            occurredAt: endAt,
            userReportedResult: UserReportedResult.completed,
          ),
        ];
  return MissionHistoryFacts(
    mission: Mission(
      id: id,
      title: id,
      createdAt: createdAt,
      updatedAt: createdAt,
    ),
    schedule: MissionScheduleRevision(
      id: revisionId,
      missionId: id,
      revisionNumber: 1,
      scheduledDate: scheduledDate,
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
      changedAt: createdAt,
    ),
    events: events,
    userReports: [?report],
  );
}

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('近七日按上海日历日统计应用 Focus，保留补记与自报日期口径', () {
    final reported = UserExecutionReport(
      id: 'report-reported-date',
      missionId: 'reported-date',
      occurrenceDate: '2026-11-29',
      timeZoneId: 'Asia/Shanghai',
      basis: '用户报告的实际发生日期',
      actualStart: DateTime.utc(2026, 11, 28, 16),
      actualEnd: DateTime.utc(2026, 11, 28, 17, 15),
    );
    final week = summarizeActivityWeek([
      _finishedFacts(
        id: 'december-first',
        scheduledDate: '2026-12-01',
        startAt: DateTime.utc(2026, 12, 1, 15),
        endAt: DateTime.utc(2026, 12, 1, 15, 30),
      ),
      _finishedFacts(
        id: 'after-midnight-shanghai',
        scheduledDate: '2026-12-02',
        startAt: DateTime.utc(2026, 12, 1, 16),
        endAt: DateTime.utc(2026, 12, 1, 16, 30),
      ),
      _finishedFacts(
        id: 'retrospective',
        scheduledDate: '2026-11-27',
        endAt: DateTime.utc(2026, 12, 2, 1),
        retrospective: true,
      ),
      _finishedFacts(
        id: 'reported-date',
        scheduledDate: '2026-12-01',
        startAt: DateTime.utc(2026, 12, 1, 17),
        endAt: DateTime.utc(2026, 12, 1, 17, 10),
        report: reported,
      ),
      _finishedFacts(
        id: 'too-old',
        scheduledDate: '2026-11-25',
        startAt: DateTime.utc(2026, 11, 25, 15),
        endAt: DateTime.utc(2026, 11, 25, 15, 30),
      ),
    ], now: DateTime.utc(2026, 12, 2, 2));

    expect(week.days, hasLength(7));
    expect(week.days.first.accessibleDateLabel, '11月26日');
    expect(week.days[1].accessibleDateLabel, '11月27日');
    expect(week.days[1].endedCount, 1);
    expect(week.days[1].focusMinutes, 0);
    expect(week.days[3].accessibleDateLabel, '11月29日');
    expect(week.days[3].focusMinutes, 10);
    expect(week.days[3].endedCount, 1);
    expect(week.days[5].accessibleDateLabel, '12月1日');
    expect(week.days[5].focusMinutes, 30);
    expect(week.days[6].accessibleDateLabel, '12月2日');
    expect(week.days[6].focusMinutes, 30);
    expect(week.activeDays, 4);
    expect(week.totalFocusMinutes, 70);
    expect(reported.duration!.inMinutes, 75);
  });

  test('零时长与时长格式精简且不合并用户自报时间', () {
    final week = summarizeActivityWeek(
      const [],
      now: DateTime.utc(2026, 12, 1),
    );

    expect(week.totalFocusMinutes, 0);
    expect(week.activeDays, 0);
    expect(activityDurationLabel(0), '0 分钟');
    expect(activityDurationLabel(60), '1 小时');
    expect(activityDurationLabel(75), '1 小时 15 分钟');
  });
}
