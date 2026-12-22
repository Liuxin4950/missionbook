import '../../domain/rules/mission_history_summary_rules.dart';
import '../../domain/calendar_date.dart';
import '../../domain/rules/mission_edit.dart';
import '../../domain/rules/record_rules.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/mission_misc_rules.dart';
import 'drift_repository_support.dart';
import '../../domain/entities/execution_entities.dart';
import 'dart:convert';
import 'drift_goal_repository.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';
import '../local/app_database.dart';
import '../local/assistant_device_state.dart';
import 'drift_mappers.dart';
import '../../domain/entities/record_entities.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../../domain/repositories/repositories.dart';
part 'mission_mapping.dart';
part 'mission_queries.dart';
part 'mission_commands.dart';
part 'mission_scheduling.dart';
part 'mission_evidence.dart';
part 'mission_execution.dart';
part 'mission_maintenance.dart';

/// 同一连接、同一事务。各功能直接实现仓储方法，不另建一套转发对象。
class DriftMissionRepository extends _MissionStore
    with
        _MissionQueries,
        _MissionCommands,
        _MissionEvidence,
        _MissionExecution,
        _MissionScheduling,
        _MissionMaintenance {
  DriftMissionRepository(
    AppDatabase database, {
    DateTime Function() clock = DateTime.now,
  }) : super(database, clock);
}

abstract class _MissionStore implements MissionRepository {
  /// 接收应用持有的连接；本仓储不自行创建或关闭数据库。
  _MissionStore(this.database, this.clock) {
    ensureMissionTimeZones();
  }

  /// 创建与查询共用的数据库连接。
  final AppDatabase database;
  // 只用于捕获实际操作时刻；测试注入可控时钟，不允许命令指定 occurredAt。
  final DateTime Function() clock;

  late final _support = DriftRepositorySupport(database, clock: clock);

  DateTime _now() => DateTime.fromMillisecondsSinceEpoch(
    clock().toUtc().millisecondsSinceEpoch,
    isUtc: true,
  );

  Iterable<List<T>> _pages<T>(List<T> rows) sync* {
    for (var offset = 0; offset < rows.length; offset += 200) {
      yield rows.sublist(offset, (offset + 200).clamp(0, rows.length));
    }
  }

  Future<void> _acquireWrite(String missionId) async {
    // 显式在读取事实前执行写语句，字段值不变；同库连接受 SQLite 写锁约束。
    // 当前 Native/Wasm 驱动也使用 BEGIN IMMEDIATE，不能误认为 transaction 默认都为延迟事务。
    await database.customStatement(
      'UPDATE missions SET updated_at = updated_at WHERE id = ? AND 0',
      [missionId],
    );
  }

  /// 补算等“作用于全部任务”的入口用空编号的空更新取得全局写锁，
  /// 与任何单任务的提交/执行串行，双方不会各按旧快照同时判定超时。
  Future<void> _acquireGlobalWrite() => _acquireWrite('');
}

/// 固定任务自动 START/STOP 的稳定命名空间：两台设备各自自动开始/停止时生成同一条事件。
const _scheduledEventNamespace = '2d6f4e1a-8c3b-4f5e-9a7d-1b2c3d4e5f60';

String _scheduledEventId(String missionId, String scheduleId, String action) =>
    const Uuid().v5(_scheduledEventNamespace, '$missionId|$scheduleId|$action');

const _unstartedFixed = '''
FROM missions m JOIN mission_schedule_revisions r ON r.mission_id=m.id
WHERE m.cancelled_at IS NULL AND r.time_policy='FIXED'
 AND NOT EXISTS(SELECT 1 FROM execution_events e WHERE e.mission_id=m.id AND e.type IN ('START','END'))
 AND NOT EXISTS(SELECT 1 FROM mission_schedule_revisions newer
   WHERE newer.mission_id=m.id AND newer.revision_number>r.revision_number)
''';
String _planFingerprint(ScheduleProposal plan) {
  final values = [
    for (final item in plan.items)
      {
        'itemId': item.id,
        'missionId': item.missionId,
        'kind': item.kind.name.toUpperCase(),
        'title': item.title,
        if (item.isUpdate) ...{
          'updatedObjective': item.updatedObjective,
          'updatedSteps': item.updatedContent?.steps,
          'updatedNotes': item.updatedContent?.notes,
          if (item.updatedDescription is! KeepValue<String>)
            'updatedDescription': item.updatedDescription.resolve(null),
        },
        if (item.isSkip) 'skipReason': item.skipReason,
        'date': item.schedule.scheduledDate,
        'timeZone': item.schedule.timeZone,
        'timePolicy': item.schedule.timePolicy.name,
        'minutes': item.schedule.plannedDurationMinutes,
        'start': item.schedule.fixedStartAt?.millisecondsSinceEpoch,
        'deadline': item.schedule.evidenceDeadlineAt?.millisecondsSinceEpoch,
        if (item.creation != null) ...{
          'objective': item.creation!.plan.objective,
          'steps': item.creation!.plan.steps,
          'notes': item.creation!.plan.notes,
          'policy': item.creation!.mission.verificationPolicy.name,
          'criteria': item.creation!.plan.verificationCriteria,
          'goalId': item.creation!.mission.goalId,
          'goalNodeId': item.creation!.mission.goalNodeId,
          'description': item.creation!.mission.description,
          'location': item.creation!.mission.location,
          'why': item.creation!.mission.why,
        },
        if (item.original != null) ...{
          'beforeSchedule': item.original!.schedule.id,
          'beforeLocation': item.original!.mission.location,
          'beforeMissionUpdatedAt':
              item.original!.mission.updatedAt.millisecondsSinceEpoch,
          'beforePlanUpdatedAt':
              item.original!.executionPlan.updatedAt.millisecondsSinceEpoch,
        },
      },
  ];
  return sha256.convert(utf8.encode(jsonEncode(values))).toString();
}

UserExecutionReport userReportFromRow(UserExecutionReportRow r) =>
    UserExecutionReport(
      id: r.id,
      missionId: r.missionId,
      occurrenceDate: r.occurrenceDate,
      timeZoneId: r.timeZoneId,
      basis: r.basis,
      actualStart: r.actualStart == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(r.actualStart!, isUtc: true),
      actualEnd: r.actualEnd == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(r.actualEnd!, isUtc: true),
      reportedAt: DateTime.fromMillisecondsSinceEpoch(
        r.reportedAt,
        isUtc: true,
      ),
      supersedesId: r.supersedesId,
    );
