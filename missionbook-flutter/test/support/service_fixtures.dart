import 'package:mission_book/application/goals/goal_file_picker.dart';
import 'package:mission_book/application/goals/goal_package_import_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/domain/entities/mission_entities.dart';
import 'package:mission_book/domain/repositories/repositories.dart';

/// 目标测试的公共装配：普通用例不经过文件导入，但装配仍是真实的导入服务。
GoalService goalServiceForTest(GoalRepository repository) => GoalService(
  repository,
  filePicker: const CancelledGoalFilePicker(),
  packages: unusedGoalPackageImport(),
);

/// 不导入任何文件时的包导入服务；导入相关用例应自行构建带真实暂存库的实例。
GoalPackageImportService unusedGoalPackageImport() => GoalPackageImportService(
  stage: _UnusedGoalImportStage(),
  repository: _UnusedGoalPackageRepository(),
);

/// 模拟用户在文件选择器中取消：返回 null 是当前契约下唯一合法的“没选文件”。
///
/// 导入用例必须显式换成可控来源，否则忘记提供文件时会表现为“用户取消”。
final class CancelledGoalFilePicker implements GoalFilePicker {
  const CancelledGoalFilePicker();

  @override
  Future<GoalImportSource?> pickSource() async => null;
}

/// 误用导入暂存库时立即失败，避免测试悄悄通过。
final class _UnusedGoalImportStage implements GoalImportStage {
  Never _unused() => throw UnsupportedError('此用例不经过目标导入暂存库');

  @override
  Future<void> begin(String jobId, String goalId) async => _unused();

  @override
  Future<void> append(String jobId, List<GoalImportEntry> entries) async =>
      _unused();

  @override
  Future<void> setRoot(String jobId, Map<String, Object?> root) async =>
      _unused();

  @override
  Future<Map<String, Object?>?> pending() async => _unused();

  @override
  Future<List<GoalImportEntry>> entries(
    String jobId,
    String kind, {
    int offset = 0,
    int limit = 50,
  }) async => _unused();

  @override
  Future<void> resolveBatch(
    String jobId,
    List<GoalImportEntry> entries,
  ) async => _unused();

  @override
  Future<void> seal(String jobId, Map<String, Object?> summary) async =>
      _unused();

  @override
  Future<void> assertReady(String jobId, String hash) async => _unused();

  @override
  Future<void> discard(String jobId) async => _unused();

  @override
  Future<void> close() async {}
}

/// 误用导入仓储时立即失败；导入用例必须传入真实的包导入仓储。
final class _UnusedGoalPackageRepository implements GoalPackageRepository {
  Never _unused() => throw UnsupportedError('此用例不经过目标包导入仓储');

  @override
  Future<GoalImportResult?> receipt(
    String schema,
    String packageId,
    String hash,
  ) async => _unused();

  @override
  Future<String?> duplicateContent(String schema, String hash) async =>
      _unused();

  @override
  Future<void> review(
    GoalImportStage stage,
    GoalImportPreview preview,
    GoalImportOptions options,
  ) async => _unused();

  @override
  Future<GoalImportResult> importPackage(
    GoalImportStage stage,
    GoalImportPreview preview,
    GoalImportOptions options,
    GoalImportCancellation cancellation,
  ) async => _unused();
}

/// 用当前创建入口写入一条任务：固定一次请求内的编号，重试时仍复用同一身份。
Future<MissionDetail> createMissionForTest(
  MissionService service, {
  required String title,
  required String scheduledDate,
  required String timeZone,
  required int plannedDurationMinutes,
  TimePolicy timePolicy = TimePolicy.flexible,
  DateTime? fixedStartAt,
  MissionDetail? retrySource,
  String? objective,
  List<String>? steps,
  String? notes,
  VerificationPolicy verificationPolicy = VerificationPolicy.selfReport,
  String? verificationCriteria,
  DateTime? evidenceDeadlineAt,
  MissionOwnership ownership = const MissionOwnership(),
  String? description,
  String? location,
  String? why,
  String? requestId,
}) async {
  final request = service.prepareCreation(
    title: title,
    scheduledDate: scheduledDate,
    timeZone: timeZone,
    plannedDurationMinutes: plannedDurationMinutes,
    timePolicy: timePolicy,
    fixedStartAt: fixedStartAt,
    retrySource: retrySource,
    objective: objective,
    steps: steps,
    notes: notes,
    verificationPolicy: verificationPolicy,
    verificationCriteria: verificationCriteria,
    evidenceDeadlineAt: evidenceDeadlineAt,
    ownership: ownership,
    description: description,
    location: location,
    why: why,
    requestId: requestId,
  );
  await service.createPrepared(request);
  final detail = await service.reader.findDetail(request.mission.id);
  if (detail == null) throw StateError('创建后读不到任务 ${request.mission.id}');
  return detail;
}
