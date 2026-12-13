import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/entities/mission_entities.dart';

/// 同步协议 v1 只描述可独立导入的自选任务计划。
class MissionSyncTask {
  MissionSyncTask.fromJson(Map<String, dynamic> json)
    : title = json['title'] as String,
      description = json['description'] as String?,
      location = json['location'] as String?,
      why = json['why'] as String?,
      verificationPolicy = switch (json['verificationPolicy']) {
        'SELF_REPORT' => VerificationPolicy.selfReport,
        'OPTIONAL_EVIDENCE' => VerificationPolicy.optionalEvidence,
        _ => throw const FormatException('不支持的同步任务验证策略'),
      },
      scheduledDate = json['scheduledDate'] as String,
      timeZone = json['timeZone'] as String,
      plannedDurationMinutes = json['plannedDurationMinutes'] as int,
      objective = json['objective'] as String,
      steps = List<String>.unmodifiable(json['steps'] as List),
      verificationCriteria = json['verificationCriteria'] as String?,
      notes = json['notes'] as String?,
      createdAt = json['createdAt'] as int,
      cancelledAt = json['cancelledAt'] as int? {
    if (!fitsProtocol) throw const FormatException('同步任务数据超出协议范围');
  }

  MissionSyncTask._fromDetail(MissionDetail detail)
    : title = detail.mission.title,
      description = detail.mission.description,
      location = detail.mission.location,
      why = detail.mission.why,
      verificationPolicy = detail.mission.verificationPolicy,
      scheduledDate = detail.schedule.scheduledDate,
      timeZone = detail.schedule.timeZone,
      plannedDurationMinutes = detail.schedule.plannedDurationMinutes,
      objective = detail.executionPlan.objective,
      steps = detail.executionPlan.steps,
      verificationCriteria = detail.executionPlan.verificationCriteria,
      notes = detail.executionPlan.notes,
      createdAt = detail.mission.createdAt.millisecondsSinceEpoch,
      cancelledAt = detail.mission.cancelledAt?.millisecondsSinceEpoch;

  static final _validId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_:-]{0,127}$');
  static bool validId(String id) => _validId.hasMatch(id);

  static MissionSyncTask? tryFromDetail(MissionDetail detail) {
    final mission = detail.mission;
    if (!validId(mission.id) ||
        mission.goalId != null ||
        mission.sourceMissionId != null ||
        mission.evidenceWaivedAt != null ||
        mission.verificationPolicy == VerificationPolicy.requiredEvidence ||
        detail.schedule.timePolicy != TimePolicy.flexible ||
        detail.events.isNotEmpty ||
        detail.evidence.isNotEmpty ||
        detail.failures.isNotEmpty ||
        detail.userReports.isNotEmpty) {
      return null;
    }
    final task = MissionSyncTask._fromDetail(detail);
    return task.fitsProtocol ? task : null;
  }

  final String title;
  final String? description;
  final String? location;
  final String? why;
  final VerificationPolicy verificationPolicy;
  final String scheduledDate;
  final String timeZone;
  final int plannedDurationMinutes;
  final String objective;
  final List<String> steps;
  final String? verificationCriteria;
  final String? notes;
  final int createdAt;
  final int? cancelledAt;

  bool get fitsProtocol {
    bool bounded(String? text, int length) =>
        text == null || !text.contains('\u0000') && text.runes.length <= length;
    bool timestamp(int value) => value >= 0 && value <= 253402300799999;
    return bounded(title, 2000) &&
        title.trim().isNotEmpty &&
        bounded(description, 20000) &&
        bounded(location, 200) &&
        bounded(why, 20000) &&
        bounded(timeZone, 128) &&
        plannedDurationMinutes >= 1 &&
        plannedDurationMinutes <= maxPlannedDurationMinutes &&
        bounded(objective, 20000) &&
        objective.trim().isNotEmpty &&
        steps.length <= 100 &&
        steps.every((step) => bounded(step, 2000)) &&
        bounded(verificationCriteria, 20000) &&
        bounded(notes, 20000) &&
        timestamp(createdAt) &&
        (cancelledAt == null || timestamp(cancelledAt!));
  }

  Map<String, Object?> toJson() => {
    'title': title,
    'description': description,
    'location': location,
    'why': why,
    'verificationPolicy': switch (verificationPolicy) {
      VerificationPolicy.selfReport => 'SELF_REPORT',
      VerificationPolicy.optionalEvidence => 'OPTIONAL_EVIDENCE',
      VerificationPolicy.requiredEvidence => throw StateError('不支持的同步任务验证策略'),
    },
    'scheduledDate': scheduledDate,
    'timeZone': timeZone,
    'plannedDurationMinutes': plannedDurationMinutes,
    'objective': objective,
    'steps': steps,
    'verificationCriteria': verificationCriteria,
    'notes': notes,
    'createdAt': createdAt,
    'cancelledAt': cancelledAt,
  };

  late final String fingerprint = sha256
      .convert(utf8.encode(jsonEncode(toJson())))
      .toString();
}
