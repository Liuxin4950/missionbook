import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../entities/execution_entities.dart';
import '../entities/mission_entities.dart';
import 'mission_misc_rules.dart';
import 'record_rules.dart';

String? missionText(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}

String missionDigest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

String cancellationFingerprint(String id) =>
    sha256.convert(utf8.encode('cancelMission:$id')).toString();

/// 仅比较可编辑的业务值。编号和提交时刻另作并发检查。
extension MissionValues on MissionDetail {
  MissionValuesSnapshot get editable => _values(mission, executionPlan);

  /// 工具恢复时可以重建业务内容，但不能重建首次提交的时刻。
  bool matchesCreation(MissionCreation request) =>
      mission.id == request.mission.id &&
      mission.sourceMissionId == request.mission.sourceMissionId &&
      mission.relationType == request.mission.relationType &&
      schedule.sameTiming(request.schedule) &&
      editable == _values(request.mission, request.plan);

  /// 表单和仓储持有首次请求，除内容外还要核对原始编号和时间。
  bool matchesSavedCreation(MissionCreation request) {
    final created = request.mission.createdAt.millisecondsSinceEpoch;
    return matchesCreation(request) &&
        mission.createdAt.millisecondsSinceEpoch == created &&
        mission.updatedAt.millisecondsSinceEpoch ==
            request.mission.updatedAt.millisecondsSinceEpoch &&
        mission.cancelledAt == request.mission.cancelledAt &&
        mission.evidenceWaivedAt == request.mission.evidenceWaivedAt &&
        schedule.id == request.schedule.id &&
        schedule.revisionNumber == request.schedule.revisionNumber &&
        schedule.changedAt.millisecondsSinceEpoch == created &&
        schedule.changeReason == request.schedule.changeReason &&
        executionPlan.id == request.plan.id &&
        executionPlan.createdAt.millisecondsSinceEpoch == created &&
        executionPlan.updatedAt.millisecondsSinceEpoch == created;
  }

  String get editBase => missionDigest([
    schedule.id,
    mission.updatedAt.millisecondsSinceEpoch,
    executionPlan.id,
    executionPlan.updatedAt.millisecondsSinceEpoch,
  ]);
}

typedef MissionValuesSnapshot = ({
  String title,
  String? description,
  String? location,
  String? why,
  MissionOwnership ownership,
  VerificationPolicy policy,
  String objective,
  String? criteria,
  ExecutionPlanContent content,
});

extension ScheduleValues on MissionScheduleRevision {
  bool sameTiming(MissionScheduleRevision other) =>
      scheduledDate == other.scheduledDate &&
      timeZone == other.timeZone &&
      timePolicy == other.timePolicy &&
      fixedStartAt == other.fixedStartAt &&
      plannedDurationMinutes == other.plannedDurationMinutes &&
      evidenceDeadlineAt == other.evidenceDeadlineAt;
}

/// 同一结果同时供写入、无变化判断、回执与响应丢失后的核对使用。
/// 恢复只保存旧版本摘要，用户正文留在任务和授权日志中。
String editFingerprint(
  String id,
  String base,
  String? request,
  MissionValuesSnapshot values,
  MissionScheduleRevision schedule,
) => missionDigest([
  id,
  base,
  request,
  values.title,
  values.description,
  values.location,
  values.why,
  values.ownership.goalId,
  values.ownership.goalNodeId,
  values.policy.name,
  values.objective,
  values.criteria,
  values.content.steps,
  values.content.notes,
  schedule.scheduledDate,
  schedule.timeZone,
  schedule.timePolicy.name,
  schedule.plannedDurationMinutes,
  schedule.fixedStartAt?.millisecondsSinceEpoch,
  schedule.evidenceDeadlineAt?.millisecondsSinceEpoch,
]);

extension MissionEdit on MissionEditInput {
  MissionScheduleRevision scheduleFor(MissionDetail original, DateTime now) {
    if (verificationPolicy == null &&
        evidenceDeadlineAt is! KeepValue<DateTime>) {
      throw ArgumentError('保留原验证策略时不能单独修改材料截止时间');
    }
    final previous = original.schedule;
    return MissionScheduleRevision(
      id: const Uuid().v4(),
      missionId: original.mission.id,
      revisionNumber: previous.revisionNumber + 1,
      scheduledDate: scheduledDate,
      timeZone: previous.timeZone,
      plannedDurationMinutes: plannedDurationMinutes,
      timePolicy: timePolicy,
      fixedStartAt: fixedStartAt?.toUtc(),
      evidenceDeadlineAt: evidenceDeadlineAt
          .resolve(previous.evidenceDeadlineAt)
          ?.toUtc(),
      changedAt: now,
    );
  }

  MissionValuesSnapshot resolve(MissionDetail original) {
    final old = original.editable;
    return (
      title: title.trim(),
      objective: objective.trim(),
      content: content ?? old.content,
      description: missionText(description.resolve(old.description)),
      why: missionText(why.resolve(old.why)),
      location: normalizeMissionLocation(location.resolve(old.location)),
      ownership: ownership.resolve(old.ownership) ?? const MissionOwnership(),
      policy: verificationPolicy ?? old.policy,
      criteria: missionText(verificationCriteria.resolve(old.criteria)),
    );
  }
}

void validateEdit(
  MissionDetail original,
  MissionValuesSnapshot values,
  MissionScheduleRevision schedule,
) {
  if (original.mission.id.trim().isEmpty ||
      values.title.isEmpty ||
      values.objective.isEmpty ||
      schedule.missionId != original.mission.id) {
    throw ArgumentError('任务编号、名称、具体目标或排期关联无效');
  }
  values.ownership.validate();
  validateExecutionPlanContent(values.content.steps, values.content.notes);
  validateMissionScheduleForWrite(
    schedule,
    unchangedExistingDurationMinutes: original.schedule.plannedDurationMinutes,
  );
  validateEvidenceRequirement(
    policy: values.policy,
    criteria: values.criteria,
    schedule: schedule,
  );
}

MissionValuesSnapshot _values(Mission mission, ExecutionPlan plan) => (
  title: mission.title,
  description: mission.description,
  location: mission.location,
  why: mission.why,
  ownership: mission.ownership,
  policy: mission.verificationPolicy,
  objective: plan.objective,
  criteria: plan.verificationCriteria,
  content: ExecutionPlanContent(steps: plan.steps, notes: plan.notes),
);

/// 计划提交和撤销核对使用同一份预期值。未改排期时仓储不会追加新版本。
extension PlannedMission on ScheduleProposalItem {
  MissionValuesSnapshot get plannedValues {
    if (creation case final request?) {
      return _values(request.mission, request.plan);
    }
    final old = original!.editable;
    return (
      title: updatedTitle?.trim() ?? old.title,
      objective: updatedObjective?.trim() ?? old.objective,
      content: updatedContent ?? old.content,
      criteria: old.criteria,
      ownership: old.ownership,
      policy: old.policy,
      description: missionText(updatedDescription.resolve(old.description)),
      location: old.location,
      why: old.why,
    );
  }

  String get plannedFingerprint {
    final previous = original?.schedule;
    final revision = previous != null && schedule.sameTiming(previous)
        ? previous
        : schedule;
    return editFingerprint(
      missionId,
      revision.id,
      null,
      plannedValues,
      revision,
    );
  }
}

extension PlanUndoCheck on MissionDetail {
  String get planFingerprint =>
      editFingerprint(mission.id, schedule.id, null, editable, schedule);
}
