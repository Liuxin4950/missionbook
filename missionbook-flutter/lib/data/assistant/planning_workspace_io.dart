import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../application/assistant/planning_library.dart';
import '../../application/assistant/planning_workspace.dart';

PlanningWorkspacePort createPlanningWorkspacePort() =>
    NativePlanningWorkspacePort();

/// 本机规划任务工作区实现：
/// - 默认在 `<appSupport>/planning_workspaces/<slug>-<shortId>/` 创建独立四分目录
///   （`inputs/`、`workspace/`、`deliverables/`、`verification/`）；
/// - 用户显式指定已有项目路径时，校验目录存在后直接以该项目目录作为工作区。
class NativePlanningWorkspacePort implements PlanningWorkspacePort {
  NativePlanningWorkspacePort({Future<Directory> Function()? baseDirResolver})
    : _baseDirResolver = baseDirResolver;

  final Future<Directory> Function()? _baseDirResolver;

  @override
  bool get supported =>
      Platform.isWindows || Platform.isAndroid || Platform.isLinux || Platform.isMacOS;

  Future<Directory> _workspacesRoot() async {
    if (_baseDirResolver != null) return _baseDirResolver();
    final support = await getApplicationSupportDirectory();
    final dir = Directory(
      '${support.path}${Platform.pathSeparator}planning_workspaces',
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// 清理超过 [maxAge] 的孤立任务工作区目录，避免长期运行磁盘无限膨胀。
  Future<void> cleanupStaleWorkspaces({
    Duration maxAge = const Duration(days: 14),
    String? activeTaskId,
  }) async {
    try {
      final root = await _workspacesRoot();
      final cutoff = DateTime.now().subtract(maxAge);
      final activeSuffix = activeTaskId != null && activeTaskId.length >= 8
          ? '-${activeTaskId.substring(0, 8)}'
          : null;
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        if (activeSuffix != null && name.endsWith(activeSuffix)) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete(recursive: true);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String _slug(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    if (cleaned.isEmpty) return 'task';
    final runes = cleaned.runes.take(28);
    return String.fromCharCodes(runes);
  }

  static String _safeFileName(String raw) {
    final base = raw.split(RegExp(r'[\\/]')).last.trim();
    final cleaned = base.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    return cleaned.isEmpty ? 'file.txt' : cleaned;
  }

  @override
  Future<PlanningTaskWorkspace> prepare({
    required String taskId,
    required String taskTitle,
    List<String> inputFileIds = const [],
    String? explicitProjectPath,
    PlanningLibrary? library,
  }) async {
    final sep = Platform.pathSeparator;
    final explicit = explicitProjectPath?.trim();
    final String rootPath;
    final String workingDir;
    final String inputsPath;
    final String deliverablesPath;
    final String verificationPath;
    final bool isIsolated;

    if (explicit != null && explicit.isNotEmpty) {
      final projectDir = Directory(explicit);
      if (!await projectDir.exists()) {
        throw FormatException('指定的项目目录不存在：$explicit');
      }
      isIsolated = false;
      rootPath = projectDir.absolute.path;
      workingDir = rootPath;
      final stagingRoot = Directory(
        '${(await _workspacesRoot()).path}$sep${_slug(taskTitle)}-${taskId.substring(0, 8)}',
      );
      inputsPath = '${stagingRoot.path}${sep}inputs';
      deliverablesPath = '${stagingRoot.path}${sep}deliverables';
      verificationPath = '${stagingRoot.path}${sep}verification';
    } else {
      isIsolated = true;
      final base = await _workspacesRoot();
      final shortId = taskId.length >= 8 ? taskId.substring(0, 8) : taskId;
      rootPath = '${base.path}$sep${_slug(taskTitle)}-$shortId';
      workingDir = '$rootPath${sep}workspace';
      inputsPath = '$rootPath${sep}inputs';
      deliverablesPath = '$rootPath${sep}deliverables';
      verificationPath = '$rootPath${sep}verification';
    }

    for (final path in [workingDir, inputsPath, deliverablesPath, verificationPath]) {
      await Directory(path).create(recursive: true);
    }
    // 后台低开销回收 14 天前的过期独立工作区。
    cleanupStaleWorkspaces(activeTaskId: taskId).ignore();

    final materialized = <({String fileId, String name, String path})>[];
    if (library != null && inputFileIds.isNotEmpty) {
      for (final fileId in inputFileIds) {
        try {
          final info = await library.describe(fileId);
          final name = _safeFileName(info['name'] as String? ?? '$fileId.txt');
          final bytes = await library.readOriginalBytes(
            fileId,
            maxBytes: 64 * 1024 * 1024,
          );
          if (bytes == null) continue;
          final target = File('$inputsPath$sep$name');
          await target.writeAsBytes(bytes, flush: true);
          materialized.add((fileId: fileId, name: name, path: target.path));
        } catch (_) {
          // 单个缺失原件不阻塞整个工作区准备。
        }
      }
    }

    return PlanningTaskWorkspace(
      taskId: taskId,
      taskTitle: taskTitle,
      rootPath: rootPath,
      workingDirectory: workingDir,
      inputsPath: inputsPath,
      deliverablesPath: deliverablesPath,
      verificationPath: verificationPath,
      isIsolated: isIsolated,
      materializedInputs: List.unmodifiable(materialized),
    );
  }

  @override
  Future<List<Map<String, Object?>>> collectDeliverables({
    required PlanningTaskWorkspace workspace,
    required PlanningLibrary library,
    List<String> extraRelativePaths = const [],
  }) async {
    final sep = Platform.pathSeparator;
    final candidates = <File>[];
    final seenPaths = <String>{};

    void addCandidate(File file) {
      final norm = file.absolute.path;
      if (seenPaths.add(norm)) candidates.add(file);
    }

    final deliverablesDir = Directory(workspace.deliverablesPath);
    if (await deliverablesDir.exists()) {
      await for (final entity in deliverablesDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) addCandidate(entity);
      }
    }

    for (final rel in extraRelativePaths) {
      final clean = rel.trim().replaceAll('\\', '/');
      if (clean.isEmpty || clean.contains('..')) continue;
      final direct = File(
        '${workspace.workingDirectory}$sep${clean.split('/').join(sep)}',
      );
      if (await direct.exists()) addCandidate(direct);
    }

    final collected = <Map<String, Object?>>[];
    for (final file in candidates) {
      final size = await file.length();
      if (size <= 0 || size > 64 * 1024 * 1024) continue;
      final name = _safeFileName(file.path);
      final ext = planningFileExtension(name);
      final bytes = await file.readAsBytes();
      final isLikelyText =
          !bytes.contains(0) &&
          (isHtmlLibraryFile(ext, name) ||
              isPlanningCodeExtension(ext) ||
              const {'txt', 'md', 'markdown', 'csv', 'tsv', 'log', 'svg'}
                  .contains(ext));
      if (isLikelyText) {
        final text = utf8.decode(bytes, allowMalformed: true);
        final saved = await library.saveTextFile(
          name,
          text,
          overwrite: true,
          provenance: {
            'source': 'development_delegate',
            'taskId': workspace.taskId,
            'taskTitle': workspace.taskTitle,
          },
        );
        collected.add(saved);
      } else {
        final imported = await library.importSource((
          name: name,
          length: bytes.length,
          openRead: () => Stream.value(bytes),
        ));
        collected.add(imported);
      }
    }
    return collected;
  }
}
