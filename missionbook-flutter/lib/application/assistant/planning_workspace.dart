import 'planning_library.dart';

/// 一次复杂开发委托对应的任务工作区描述符。
class PlanningTaskWorkspace {
  const PlanningTaskWorkspace({
    required this.taskId,
    required this.taskTitle,
    required this.rootPath,
    required this.workingDirectory,
    required this.inputsPath,
    required this.deliverablesPath,
    required this.verificationPath,
    required this.isIsolated,
    this.materializedInputs = const [],
  });

  final String taskId;
  final String taskTitle;
  final String rootPath;
  final String workingDirectory;
  final String inputsPath;
  final String deliverablesPath;
  final String verificationPath;
  final bool isIsolated;
  final List<({String fileId, String name, String path})> materializedInputs;
}

/// 规划模式独立任务工作区端口（默认独立目录，用户显式指定已有项目时允许直接修改）。
abstract interface class PlanningWorkspacePort {
  bool get supported;

  Future<PlanningTaskWorkspace> prepare({
    required String taskId,
    required String taskTitle,
    List<String> inputFileIds = const [],
    String? explicitProjectPath,
    PlanningLibrary? library,
  });

  Future<List<Map<String, Object?>>> collectDeliverables({
    required PlanningTaskWorkspace workspace,
    required PlanningLibrary library,
    List<String> extraRelativePaths = const [],
  });
}

final class UnsupportedPlanningWorkspacePort implements PlanningWorkspacePort {
  const UnsupportedPlanningWorkspacePort();

  @override
  bool get supported => false;

  @override
  Future<PlanningTaskWorkspace> prepare({
    required String taskId,
    required String taskTitle,
    List<String> inputFileIds = const [],
    String? explicitProjectPath,
    PlanningLibrary? library,
  }) => Future.error(UnsupportedError('当前平台不支持本地任务工作区'));

  @override
  Future<List<Map<String, Object?>>> collectDeliverables({
    required PlanningTaskWorkspace workspace,
    required PlanningLibrary library,
    List<String> extraRelativePaths = const [],
  }) async => const [];
}
