import 'dart:convert';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';
import '../../domain/entities/mission_entities.dart';
import '../missions/mission_service.dart';
import 'assistant_schedule.dart';

typedef JsonMap = Map<String, Object?>;

class FixedScheduleImport {
  FixedScheduleImport(this._missions)
    : _schedule = AssistantScheduleService(
        missions: _missions,
        clock: DateTime.now,
        timeZone: defaultScheduleTimeZone,
      );
  final MissionService _missions;
  final AssistantScheduleService _schedule;

  static const schema = {
    'type': 'object',
    'additionalProperties': false,
    'required': ['items'],
    'properties': {
      'items': {
        'type': 'array',
        'minItems': 1,
        'maxItems': 100,
        'items': {
          'type': 'object',
          'additionalProperties': false,
          'required': ['title', 'date', 'start', 'end'],
          'properties': {
            'title': {'type': 'string', 'minLength': 1, 'maxLength': 120},
            'date': {'type': 'string', 'description': 'YYYY-MM-DD'},
            'start': {'type': 'string', 'description': 'HH:mm，Asia/Shanghai'},
            'end': {'type': 'string', 'description': 'HH:mm，同一天'},
            'location': {'type': 'string', 'maxLength': 200},
          },
        },
      },
    },
  };

  Future<JsonMap> day(String date) async {
    final rows = await _missions.findScheduledOn(scheduledDate: date);
    return {
      'date': date,
      'timeZone': defaultScheduleTimeZone,
      'items': [
        for (final row in rows)
          if (row.phase != MissionPhase.cancelled)
            {
              'title': row.mission.title,
              'start': ?localTime(row.schedule.fixedStartAt),
              'minutes': row.schedule.plannedDurationMinutes,
            },
      ],
    };
  }

  static String? localTime(DateTime? instant) {
    if (instant == null) return null;
    final value = tz.TZDateTime.from(
      instant,
      tz.getLocation(defaultScheduleTimeZone),
    );
    return value.toIso8601String().substring(11, 16);
  }

  Future<({ScheduleProposal? plan, int skipped, List<String> conflicts})>
  prepare(List<Object?> items) async {
    final staged = <ScheduleProposalItem>[];
    final seen = <String>{};
    var skipped = 0;
    for (final (i, raw) in items.indexed) {
      final item = raw as JsonMap;
      final date = item['date'] as String;
      validateScheduledDate(date);
      final start = _schedule.instant(date, item['start'] as String);
      final end = _schedule.instant(date, item['end'] as String);
      final minutes = end.difference(start).inMinutes;
      final title = (item['title'] as String).trim();
      final location = (item['location'] as String?)?.trim() ?? '';
      if (minutes <= 0 ||
          title.isEmpty ||
          RegExp(
            r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]',
          ).hasMatch(title + location)) {
        throw ArgumentError('第 ${i + 1} 项的标题、地点或起止时间无效');
      }
      final key = jsonEncode([
        'missionbook-fixed-v1',
        title,
        date,
        item['start'],
      ]);
      final creation = _missions.prepareCreation(
        title: title,
        scheduledDate: date,
        timeZone: defaultScheduleTimeZone,
        timePolicy: TimePolicy.fixed,
        fixedStartAt: start,
        plannedDurationMinutes: minutes,
        location: location.isEmpty ? null : location,
        requestId: key,
      );
      if (!seen.add(creation.mission.id)) {
        throw ArgumentError('第 ${i + 1} 项在本批重复');
      }
      final existing = await _missions.findDetail(
        missionId: creation.mission.id,
      );
      if (existing != null) {
        if (existing.mission.title != title ||
            existing.mission.cancelledAt != null ||
            (existing.mission.location ?? '') != location ||
            existing.schedule.fixedStartAt != start.toUtc() ||
            existing.schedule.plannedDurationMinutes != minutes) {
          throw ArgumentError('第 ${i + 1} 项曾导入但内容或状态不同，请核对已有任务');
        }
        skipped++;
        continue;
      }
      staged.add(
        ScheduleProposalItem.create(id: 'item-${i + 1}', value: creation),
      );
    }
    final plan = staged.isEmpty
        ? null
        : ScheduleProposal(id: const Uuid().v4(), items: staged);
    final conflicts = plan == null
        ? <ScheduleConflict>[]
        : await _missions.checkPlan(plan);
    return (
      plan: plan,
      skipped: skipped,
      conflicts: [
        for (final c in conflicts.take(20)) '${c.itemId} ${c.message}',
      ],
    );
  }

  Future<bool> commit(ScheduleProposal plan) async {
    final receipt = await _missions.applyPlan(plan);
    final result = jsonDecode(receipt.resultJson) as Map;
    return result['ok'] == true && result['savedCount'] == plan.items.length;
  }
}
