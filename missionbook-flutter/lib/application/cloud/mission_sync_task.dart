import '../../domain/rules/mission_edit.dart';
import '../../domain/entities/mission_entities.dart';

/// 同步协议 v1 只描述可独立导入的自选任务计划。
class MissionSyncTask {
  MissionSyncTask.fromJson(Map<String, dynamic> json)
    : title = _text(json, 'title'),
      description = _textOrNull(json, 'description'),
      location = _textOrNull(json, 'location'),
      why = _textOrNull(json, 'why'),
      verificationPolicy = VerificationPolicy.fromCode(
        json['verificationPolicy'],
      ),
      scheduledDate = _text(json, 'scheduledDate'),
      timeZone = _text(json, 'timeZone'),
      plannedDurationMinutes = _integer(json, 'plannedDurationMinutes'),
      objective = _text(json, 'objective'),
      steps = _textList(json, 'steps'),
      verificationCriteria = _textOrNull(json, 'verificationCriteria'),
      notes = _textOrNull(json, 'notes'),
      createdAt = _integer(json, 'createdAt'),
      cancelledAt = _integerOrNull(json, 'cancelledAt') {
    if (!fitsProtocol) throw const FormatException('同步任务数据超出协议范围');
  }

  static String _text(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String) throw _fieldTypeError(key);
    return value;
  }

  static String? _textOrNull(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! String?) throw _fieldTypeError(key);
    return value;
  }

  static int _integer(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! int) throw _fieldTypeError(key);
    return value;
  }

  static int? _integerOrNull(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! int?) throw _fieldTypeError(key);
    return value;
  }

  static List<String> _textList(Map<String, dynamic> json, String key) {
    final value = json[key];
    if (value is! List || value.any((step) => step is! String)) {
      throw _fieldTypeError(key);
    }
    return List<String>.unmodifiable(value.cast<String>());
  }

  static FormatException _fieldTypeError(String key) =>
      FormatException('同步任务字段类型无效：$key');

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
    return verificationPolicy != VerificationPolicy.requiredEvidence &&
        bounded(title, 2000) &&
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
    'verificationPolicy': verificationPolicy.code,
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

  late final String fingerprint = missionDigest(toJson());
}
