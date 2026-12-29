import 'dart:async';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' as dsh;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'assistant_ports.dart';
import 'assistant_settings.dart';
import 'development_mode_controller.dart';
import 'dsh_turn_runner.dart';
import 'planning_library.dart';
import 'planning_workspace.dart';

/// 规划助手委托开发助手（DSH）执行任务时的实时阶段。
enum PlanningExecutionStage {
  preparingEnv('准备开发环境'),
  installingEnv('安装开发环境'),
  startingEnv('启动开发环境'),
  preparingWorkspace('准备工作区'),
  executing('开发助手执行中'),
  collectingDeliverables('回收交付产物'),
  completed('已完成'),
  failed('执行中断');

  const PlanningExecutionStage(this.label);
  final String label;
}

class PlanningExecutionProgress {
  const PlanningExecutionProgress({
    required this.taskId,
    required this.taskTitle,
    required this.stage,
    required this.detail,
    required this.isIsolatedWorkspace,
    this.workspacePath,
    this.dshSessionId,
    this.fraction,
    this.cancellable = true,
  });

  final String taskId;
  final String taskTitle;
  final PlanningExecutionStage stage;
  final String detail;
  final bool isIsolatedWorkspace;
  final String? workspacePath;
  final String? dshSessionId;
  final double? fraction;
  final bool cancellable;

  bool get isActive =>
      stage != PlanningExecutionStage.completed &&
      stage != PlanningExecutionStage.failed;
}

final class _ManagedTaskRecord {
  _ManagedTaskRecord({
    required this.taskId,
    required this.planningSessionId,
    required this.dshSessionId,
    required this.workspace,
  });

  final String taskId;
  final String planningSessionId;
  final String dshSessionId;
  final PlanningTaskWorkspace workspace;

  Map<String, Object?> toJson() => {
    'taskId': taskId,
    'planningSessionId': planningSessionId,
    'dshSessionId': dshSessionId,
    'taskTitle': workspace.taskTitle,
    'rootPath': workspace.rootPath,
    'workingDirectory': workspace.workingDirectory,
    'inputsPath': workspace.inputsPath,
    'deliverablesPath': workspace.deliverablesPath,
    'verificationPath': workspace.verificationPath,
    'isIsolated': workspace.isIsolated,
  };

  static _ManagedTaskRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final taskId = (map['taskId'] as String?)?.trim() ?? '';
    final planningSessionId = (map['planningSessionId'] as String?)?.trim() ?? '';
    final dshSessionId = (map['dshSessionId'] as String?)?.trim() ?? '';
    final rootPath = (map['rootPath'] as String?)?.trim() ?? '';
    final workingDir = (map['workingDirectory'] as String?)?.trim() ?? '';
    if (taskId.isEmpty ||
        dshSessionId.isEmpty ||
        rootPath.isEmpty ||
        workingDir.isEmpty) {
      return null;
    }
    return _ManagedTaskRecord(
      taskId: taskId,
      planningSessionId: planningSessionId,
      dshSessionId: dshSessionId,
      workspace: PlanningTaskWorkspace(
        taskId: taskId,
        taskTitle: (map['taskTitle'] as String?) ?? taskId,
        rootPath: rootPath,
        workingDirectory: workingDir,
        inputsPath: (map['inputsPath'] as String?) ?? '',
        deliverablesPath: (map['deliverablesPath'] as String?) ?? '',
        verificationPath: (map['verificationPath'] as String?) ?? '',
        isIsolated: map['isIsolated'] != false,
      ),
    );
  }
}

/// 规划助手 → 开发助手（DSH）独立执行编排器：
/// - 规划助手作为任务负责人，DSH 拥有独立上下文与会话；
/// - 默认独立任务工作区，用户显式指定已有项目时允许直接修改；
/// - 完全控制下若开发环境未安装/未启动，自动安装（Android PRoot / Windows 独立便携 Node + DSH）并连接；
/// - 实时透传进度、审批/提问（经 PendingRequestService）、引导消息与取消，执行结束后将产物回收入规划资料库供直接预览。
class PlanningExecutionOrchestrator extends ChangeNotifier {
  PlanningExecutionOrchestrator({
    required this.library,
    required this.workspacePort,
    required DevelopmentModeController? Function() development,
    required AssistantPermissionMode Function() permissionMode,
    Future<Map<String, Object?>> Function()? loadTasks,
    Future<void> Function(Map<String, Object?> state)? saveTasks,
  }) : _development = development,
       _permissionMode = permissionMode,
       _loadTasks = loadTasks,
       _saveTasks = saveTasks;

  final PlanningLibrary library;
  final PlanningWorkspacePort workspacePort;
  final DevelopmentModeController? Function() _development;
  final AssistantPermissionMode Function() _permissionMode;
  final Future<Map<String, Object?>> Function()? _loadTasks;
  final Future<void> Function(Map<String, Object?> state)? _saveTasks;

  final ValueNotifier<PlanningExecutionProgress?> progress = ValueNotifier(null);
  final Map<String, _ManagedTaskRecord> _tasks = {};
  final Map<String, dsh.ApprovalRequest> _pendingApprovals = {};
  final Map<String, dsh.UserQuestionRequest> _pendingQuestions = {};
  _ManagedTaskRecord? _activeTask;
  CancellationToken? _activeToken;
  bool _tasksLoaded = false;

  List<dsh.ApprovalRequest> get pendingApprovals =>
      List.unmodifiable(_pendingApprovals.values);

  List<dsh.UserQuestionRequest> get pendingQuestions =>
      List.unmodifiable(_pendingQuestions.values);

  Future<void> _ensureTasksLoaded() async {
    if (_tasksLoaded) return;
    _tasksLoaded = true;
    final loader = _loadTasks;
    if (loader == null) return;
    try {
      final raw = await loader();
      final list = raw['tasks'];
      if (list is List) {
        for (final item in list) {
          final record = _ManagedTaskRecord.fromJson(item);
          if (record != null) _tasks.putIfAbsent(record.taskId, () => record);
        }
      }
    } catch (_) {
      // 读取失败不阻断新任务。
    }
  }

  Future<void> _persistTasks() async {
    final saver = _saveTasks;
    if (saver == null) return;
    try {
      // 仅保留最近 40 条任务现场记录，防止无限增长。
      final entries = _tasks.values.toList();
      final trimmed = entries.length > 40
          ? entries.sublist(entries.length - 40)
          : entries;
      await saver({'tasks': [for (final item in trimmed) item.toJson()]});
    } catch (_) {}
  }

  Future<bool> respondApproval(
    dsh.ApprovalRequest request,
    dsh.ApprovalDecision decision,
  ) async {
    final host = _development()?.client;
    if (host == null) return false;
    await host.respondApproval(request, decision);
    _pendingApprovals.remove('${request.sessionId}:${request.eventId}');
    notifyListeners();
    return true;
  }

  Future<bool> respondQuestion(
    dsh.UserQuestionRequest request, {
    List<dsh.QuestionAnswer>? answers,
    bool reject = false,
  }) async {
    final host = _development()?.client;
    if (host == null) return false;
    if (reject) {
      await host.rejectQuestion(request);
    } else {
      await host.answerQuestion(request, answers ?? const []);
    }
    _pendingQuestions.remove('${request.sessionId}:${request.eventId}');
    notifyListeners();
    return true;
  }

  Map<String, Object?> statusSnapshot() {
    final dev = _development();
    return {
      'supported': (dev?.supported ?? false) && workspacePort.supported,
      'installed': dev?.runtimeStatus.installed ?? false,
      'connected': dev?.client != null,
      'installing': dev?.installing ?? false,
      'starting': dev?.starting ?? false,
      'permissionMode': _permissionMode().name,
      'autoInstallAllowed': _permissionMode() == AssistantPermissionMode.full,
      if (_activeTask != null)
        'activeTask': {
          'taskId': _activeTask!.taskId,
          'taskTitle': _activeTask!.workspace.taskTitle,
          'dshSessionId': _activeTask!.dshSessionId,
          'workspacePath': _activeTask!.workspace.workingDirectory,
          'isIsolated': _activeTask!.workspace.isIsolated,
        },
    };
  }

  /// 将规划对话中用户发送的「引导」消息实时转发给正在执行的独立 DSH 会话。
  void forwardSteering(String planningSessionId, String text) {
    final active = _activeTask;
    final host = _development()?.client;
    if (active == null ||
        active.planningSessionId != planningSessionId ||
        host == null) {
      return;
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    unawaited(
      host
          .prompt(
            active.dshSessionId,
            '用户补充引导要求：$trimmed',
            mode: dsh.PromptMode.steer,
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// 取消当前正在进行的环境安装或 DSH 执行任务。
  Future<void> cancelActive() async {
    _activeToken?.cancel();
    final dev = _development();
    if (dev != null && dev.installing) {
      await dev.cancelInstall();
    }
    final active = _activeTask;
    final host = dev?.client;
    if (active != null && host != null) {
      try {
        await host.cancel(active.dshSessionId);
      } catch (_) {}
    }
  }

  Future<dsh.DshClient> _ensureEnvironment({
    required String taskId,
    required String taskTitle,
    required bool isIsolated,
    required CancellationToken cancellation,
  }) async {
    final dev = _development();
    if (dev == null || !dev.supported) {
      throw const ToolRejected(
        'development_unsupported',
        '当前平台没有可用的本机开发环境（Web 端暂不支持本机执行）。',
      );
    }
    if (dev.client != null) return dev.client!;

    final allowAutoInstall = _permissionMode() == AssistantPermissionMode.full;
    progress.value = PlanningExecutionProgress(
      taskId: taskId,
      taskTitle: taskTitle,
      stage: PlanningExecutionStage.preparingEnv,
      detail: '正在检查开发环境状态…',
      isIsolatedWorkspace: isIsolated,
    );

    if (!dev.runtimeStatus.installed) {
      await dev.refreshStatus();
    }
    cancellation.throwIfCancelled();

    if (!dev.runtimeStatus.installed) {
      if (!allowAutoInstall) {
        throw const ToolRejected(
          'development_not_installed',
          '开发环境尚未安装。请先在「助手设置 → 开发模式」中安装，或开启「完全控制」授权助手自动在独立目录准备环境。',
        );
      }
      void relayInstallProgress() {
        final p = dev.progress;
        final label = switch (p?.phase) {
          'downloading_node' => '正在下载应用独立 Node.js…',
          'extracting_node' => '正在解压应用独立 Node.js…',
          'downloading' => '正在下载并安装开发环境（DSH）…',
          'extracting' => '正在解压运行环境…',
          _ => '正在自动安装开发环境（优先独立目录，不修改全局配置）…',
        };
        progress.value = PlanningExecutionProgress(
          taskId: taskId,
          taskTitle: taskTitle,
          stage: PlanningExecutionStage.installingEnv,
          detail: label,
          isIsolatedWorkspace: isIsolated,
          fraction: p != null && p.total > 0
              ? (p.received / p.total).clamp(0.0, 1.0)
              : null,
        );
      }

      dev.addListener(relayInstallProgress);
      relayInstallProgress();
      try {
        await cancellation.wait(dev.install(connect: true));
      } finally {
        dev.removeListener(relayInstallProgress);
      }
      cancellation.throwIfCancelled();
    }

    if (dev.client == null) {
      progress.value = PlanningExecutionProgress(
        taskId: taskId,
        taskTitle: taskTitle,
        stage: PlanningExecutionStage.startingEnv,
        detail: '正在启动并连接本地开发环境…',
        isIsolatedWorkspace: isIsolated,
      );
      await cancellation.wait(dev.activate());
      cancellation.throwIfCancelled();
    }

    final ready = dev.client;
    if (ready == null) {
      throw ToolRejected(
        'development_unavailable',
        dev.error ?? '开发环境未能成功连接，原任务现场已保留，修复后可重试。',
      );
    }
    return ready;
  }

  Future<Map<String, Object?>> runTask({
    required String planningSessionId,
    required String taskTitle,
    required String instruction,
    required AssistantPersona persona,
    required CancellationToken cancellation,
    List<String> inputFileIds = const [],
    String? explicitProjectPath,
    List<String> expectedDeliverables = const [],
    int timeoutMinutes = 20,
  }) async {
    if (!workspacePort.supported) {
      throw const ToolRejected('workspace_unsupported', '当前平台不支持任务工作区。');
    }
    if (instruction.trim().isEmpty) {
      throw const ToolRejected('invalid_input', '请提供明确的执行任务说明。');
    }
    if (_activeTask != null) {
      throw const ToolRejected('already_running', '已有开发委托任务正在执行，请等待完成或先取消。');
    }
    await _ensureTasksLoaded();
    final taskId = const Uuid().v4();
    final isIsolated =
        explicitProjectPath == null || explicitProjectPath.trim().isEmpty;
    final token = CancellationToken();
    _activeToken = token;
    unawaited(cancellation.whenCancelled.then((_) => token.cancel()));
    final boundedMinutes = math.max(2, math.min(timeoutMinutes, 60));
    final deadline = Timer(Duration(minutes: boundedMinutes), token.cancel);

    try {
      final host = await _ensureEnvironment(
        taskId: taskId,
        taskTitle: taskTitle,
        isIsolated: isIsolated,
        cancellation: token,
      );
      progress.value = PlanningExecutionProgress(
        taskId: taskId,
        taskTitle: taskTitle,
        stage: PlanningExecutionStage.preparingWorkspace,
        detail: isIsolated ? '正在准备独立任务工作区与输入资料…' : '正在校验指定项目目录…',
        isIsolatedWorkspace: isIsolated,
      );
      final workspace = await workspacePort.prepare(
        taskId: taskId,
        taskTitle: taskTitle,
        inputFileIds: inputFileIds,
        explicitProjectPath: explicitProjectPath,
        library: library,
      );
      token.throwIfCancelled();

      final created = await token.wait(
        host.createSession(cwd: workspace.workingDirectory),
      );
      final dshSessionId = created.sessionId;
      if (dshSessionId.isEmpty) {
        throw const ToolRejected('development_unavailable', '开发环境未返回有效会话编号。');
      }
      await _configurePreset(host, dshSessionId, token);
      await token.wait(
        host.renameSession(dshSessionId, '规划委托 · $taskTitle'),
      );

      final record = _ManagedTaskRecord(
        taskId: taskId,
        planningSessionId: planningSessionId,
        dshSessionId: dshSessionId,
        workspace: workspace,
      );
      _tasks[taskId] = record;
      _activeTask = record;
      unawaited(_persistTasks());

      final prompt = _buildInitialPrompt(
        workspace: workspace,
        instruction: instruction,
        persona: persona,
        expectedDeliverables: expectedDeliverables,
      );
      final summary = await _executeTurnOnDsh(
        host: host,
        record: record,
        prompt: prompt,
        token: token,
      );

      return await _finishAndCollect(
        record: record,
        summary: summary,
        expectedDeliverables: expectedDeliverables,
      );
    } catch (error) {
      progress.value = PlanningExecutionProgress(
        taskId: taskId,
        taskTitle: taskTitle,
        stage: PlanningExecutionStage.failed,
        detail: error is ToolRejected ? error.message : '开发委托执行中断，任务现场已保留',
        isIsolatedWorkspace: isIsolated,
        cancellable: false,
      );
      rethrow;
    } finally {
      deadline.cancel();
      if (_activeTask?.taskId == taskId) {
        _activeTask = null;
        _pendingApprovals.clear();
        _pendingQuestions.clear();
        notifyListeners();
      }
      if (identical(_activeToken, token)) _activeToken = null;
    }
  }

  /// 查询已持久化的开发任务归属与工作区信息（供首次执行与返工共用目录授权核对）。
  Future<({String planningSessionId, String workingDirectory, bool isIsolated})?>
  inspectTask(String taskId) async {
    final trimmed = taskId.trim();
    if (trimmed.isEmpty) return null;
    await _ensureTasksLoaded();
    final record = _tasks[trimmed];
    if (record == null) return null;
    return (
      planningSessionId: record.planningSessionId,
      workingDirectory: record.workspace.workingDirectory,
      isIsolated: record.workspace.isIsolated,
    );
  }

  /// 在同一任务工作区与独立 DSH 会话中要求返工修复验收发现的问题。
  Future<Map<String, Object?>> reworkTask({
    required String planningSessionId,
    required String taskId,
    required String instruction,
    required CancellationToken cancellation,
    List<String> expectedDeliverables = const [],
    int timeoutMinutes = 20,
    bool Function(String projectPath)? isExternalProjectAuthorized,
  }) async {
    if (_activeTask != null) {
      throw const ToolRejected('already_running', '已有开发委托任务正在执行，请等待完成或先取消。');
    }
    await _ensureTasksLoaded();
    final record = _tasks[taskId];
    if (record == null) {
      throw ToolRejected('task_not_found', '找不到任务编号 $taskId，请重新发起执行。');
    }
    if (record.planningSessionId.isNotEmpty &&
        record.planningSessionId != planningSessionId) {
      throw const ToolRejected(
        'session_mismatch',
        '该开发任务属于其他规划会话，不能跨会话返工。',
      );
    }
    if (!record.workspace.isIsolated &&
        isExternalProjectAuthorized != null &&
        !isExternalProjectAuthorized(record.workspace.workingDirectory)) {
      throw const ToolRejected(
        'external_project_unauthorized',
        '该返工任务指向的外部项目目录尚未在当前会话获得授权，请确认授权后再执行。',
      );
    }
    final token = CancellationToken();
    _activeToken = token;
    unawaited(cancellation.whenCancelled.then((_) => token.cancel()));
    final boundedMinutes = math.max(2, math.min(timeoutMinutes, 60));
    final deadline = Timer(Duration(minutes: boundedMinutes), token.cancel);
    _activeTask = record;
    try {
      final host = await _ensureEnvironment(
        taskId: taskId,
        taskTitle: record.workspace.taskTitle,
        isIsolated: record.workspace.isIsolated,
        cancellation: token,
      );
      final prompt =
          '规划助手验收后提出以下返工要求，请在同一工作区修复、重新运行验证，'
          '并把更新后的最终产物写入 deliverables 目录（${record.workspace.deliverablesPath}）：\n\n'
          '$instruction';
      final summary = await _executeTurnOnDsh(
        host: host,
        record: record,
        prompt: prompt,
        token: token,
      );
      return await _finishAndCollect(
        record: record,
        summary: summary,
        expectedDeliverables: expectedDeliverables,
      );
    } catch (error) {
      progress.value = PlanningExecutionProgress(
        taskId: taskId,
        taskTitle: record.workspace.taskTitle,
        stage: PlanningExecutionStage.failed,
        detail: error is ToolRejected ? error.message : '开发返工执行中断，任务现场已保留',
        isIsolatedWorkspace: record.workspace.isIsolated,
        workspacePath: record.workspace.workingDirectory,
        dshSessionId: record.dshSessionId,
        cancellable: false,
      );
      rethrow;
    } finally {
      deadline.cancel();
      if (_activeTask?.taskId == taskId) {
        _activeTask = null;
        _pendingApprovals.clear();
        _pendingQuestions.clear();
        notifyListeners();
      }
      if (identical(_activeToken, token)) _activeToken = null;
    }
  }

  Future<void> _configurePreset(
    dsh.DshClient host,
    String dshSessionId,
    CancellationToken token,
  ) async {
    try {
      final presets = await token.wait(host.permissionPresets());
      final fullControl = _permissionMode() == AssistantPermissionMode.full;
      final preferredOrder = fullControl
          ? const [
              'danger-full-access',
              'bypassPermissions',
              'full-access',
              'yolo',
              'auto',
              'default',
            ]
          : const ['default', 'standard', 'workspace-write'];
      for (final name in preferredOrder) {
        if (presets.options.any((opt) => opt.value == name)) {
          await token.wait(host.setPermissionPreset(dshSessionId, name));
          return;
        }
      }
    } catch (_) {
      // 保留 DSH 默认预设。
    }
  }

  Future<String> _executeTurnOnDsh({
    required dsh.DshClient host,
    required _ManagedTaskRecord record,
    required String prompt,
    required CancellationToken token,
  }) async {
    final requestId = const Uuid().v4();

    progress.value = PlanningExecutionProgress(
      taskId: record.taskId,
      taskTitle: record.workspace.taskTitle,
      stage: PlanningExecutionStage.executing,
      detail: '开发助手正在独立上下文中执行任务…',
      isIsolatedWorkspace: record.workspace.isIsolated,
      workspacePath: record.workspace.workingDirectory,
      dshSessionId: record.dshSessionId,
    );

    try {
      return await DshTurnRunner.run(
        host: host,
        sessionId: record.dshSessionId,
        requestId: requestId,
        token: token,
        incompleteMessage: '开发助手本轮未完整结束，现场已保留可要求返工。',
        disconnectedMessage: '开发环境连接已断开，现场已保留可要求返工。',
        buildAndSubmitPrompt: () async {
          await token.wait(
            host.prompt(record.dshSessionId, prompt, requestId: requestId),
          );
          return requestId;
        },
        onAssistantText: (lastReply) {
          final preview = lastReply.trim().replaceAll(RegExp(r'\s+'), ' ');
          progress.value = PlanningExecutionProgress(
            taskId: record.taskId,
            taskTitle: record.workspace.taskTitle,
            stage: PlanningExecutionStage.executing,
            detail: preview.length > 72
                ? '${preview.substring(0, 72)}…'
                : preview,
            isIsolatedWorkspace: record.workspace.isIsolated,
            workspacePath: record.workspace.workingDirectory,
            dshSessionId: record.dshSessionId,
          );
        },
        onApprovalRequested: (request) {
          if (_permissionMode() == AssistantPermissionMode.full) {
            unawaited(
              host
                  .respondApproval(request, dsh.ApprovalDecision.allowOnce)
                  .catchError((Object _) {}),
            );
          } else {
            _pendingApprovals['${request.sessionId}:${request.eventId}'] =
                request;
            notifyListeners();
            progress.value = PlanningExecutionProgress(
              taskId: record.taskId,
              taskTitle: record.workspace.taskTitle,
              stage: PlanningExecutionStage.executing,
              detail: '开发助手等待权限审批（请在待处理中心确认）…',
              isIsolatedWorkspace: record.workspace.isIsolated,
              workspacePath: record.workspace.workingDirectory,
              dshSessionId: record.dshSessionId,
            );
          }
        },
        onQuestionRequested: (request) {
          _pendingQuestions['${request.sessionId}:${request.eventId}'] =
              request;
          notifyListeners();
          progress.value = PlanningExecutionProgress(
            taskId: record.taskId,
            taskTitle: record.workspace.taskTitle,
            stage: PlanningExecutionStage.executing,
            detail: '开发助手等待你的回答（请在待处理中心处理）…',
            isIsolatedWorkspace: record.workspace.isIsolated,
            workspacePath: record.workspace.workingDirectory,
            dshSessionId: record.dshSessionId,
          );
        },
      );
    } on AgentCancelled {
      unawaited(host.cancel(record.dshSessionId).catchError((Object _) {}));
      throw const ToolRejected('cancelled', '已取消开发委托执行。');
    }
  }

  Future<Map<String, Object?>> _finishAndCollect({
    required _ManagedTaskRecord record,
    required String summary,
    required List<String> expectedDeliverables,
  }) async {
    progress.value = PlanningExecutionProgress(
      taskId: record.taskId,
      taskTitle: record.workspace.taskTitle,
      stage: PlanningExecutionStage.collectingDeliverables,
      detail: '正在将交付产物回收入规划资料库…',
      isIsolatedWorkspace: record.workspace.isIsolated,
      workspacePath: record.workspace.workingDirectory,
      dshSessionId: record.dshSessionId,
      cancellable: false,
    );
    final deliverables = await workspacePort.collectDeliverables(
      workspace: record.workspace,
      library: library,
      extraRelativePaths: expectedDeliverables,
    );
    progress.value = PlanningExecutionProgress(
      taskId: record.taskId,
      taskTitle: record.workspace.taskTitle,
      stage: PlanningExecutionStage.completed,
      detail: deliverables.isEmpty
          ? '执行完成'
          : '执行完成，已回收 ${deliverables.length} 个交付文件到资料库',
      isIsolatedWorkspace: record.workspace.isIsolated,
      workspacePath: record.workspace.workingDirectory,
      dshSessionId: record.dshSessionId,
      fraction: 1.0,
      cancellable: false,
    );
    final primary = deliverables.firstOrNull;
    return {
      'operation': 'devExecute',
      'taskId': record.taskId,
      'dshSessionId': record.dshSessionId,
      'workspacePath': record.workspace.workingDirectory,
      'isIsolatedWorkspace': record.workspace.isIsolated,
      'summary': summary.trim().isEmpty ? '开发助手已完成执行。' : summary.trim(),
      'deliverables': deliverables,
      // 便于通用交付卡片解析主产物（如 HTML 阅读器）。
      if (primary != null) ...{
        'fileId': primary['fileId'],
        'name': primary['name'],
        'kind': primary['kind'],
        'extension': ?primary['extension'],
        'characters': ?primary['characters'],
        'lines': ?primary['lines'],
        'bytes': ?primary['bytes'],
      },
    };
  }

  String _buildInitialPrompt({
    required PlanningTaskWorkspace workspace,
    required String instruction,
    required AssistantPersona persona,
    required List<String> expectedDeliverables,
  }) {
    final buffer = StringBuffer()
      ..writeln('你是规划助手委托的独立开发执行助手（DSH）。')
      ..writeln(assistantRoleContext(persona))
      ..writeln('')
      ..writeln('【工作区约定】')
      ..writeln(
        workspace.isIsolated
            ? '- 本次使用独立任务工作区：${workspace.workingDirectory}（请勿修改无关系统目录）'
            : '- 本次已授权直接操作指定项目目录：${workspace.workingDirectory}',
      )
      ..writeln('- 输入资料目录：${workspace.inputsPath}')
      ..writeln('- 最终交付目录：${workspace.deliverablesPath}')
      ..writeln('- 验收记录目录：${workspace.verificationPath}')
      ..writeln('- 安装 Python/Node 依赖时优先使用当前工作区局部虚拟环境（如 .venv / node_modules），避免修改系统全局配置。');
    if (workspace.materializedInputs.isNotEmpty) {
      buffer.writeln('- 已为你物化以下资料库输入文件：');
      for (final item in workspace.materializedInputs) {
        buffer.writeln('  * ${item.name} -> ${item.path}');
      }
    }
    if (expectedDeliverables.isNotEmpty) {
      buffer.writeln('- 预期交付文件：${expectedDeliverables.join("、")}');
    }
    buffer
      ..writeln('')
      ..writeln('【任务目标】')
      ..writeln(instruction.trim())
      ..writeln('')
      ..writeln(
        '【交付与自检要求】\n'
        '1. 编写代码、运行命令并实际验证功能/无报错；\n'
        '2. 将最终要交付给用户的单文件或多文件产物（如独立可预览的 HTML 文件、报告、表格）复制到 ${workspace.deliverablesPath}；\n'
        '3. 总结你执行过的验证命令、实测结果与交付文件清单。',
      );
    return buffer.toString();
  }

  @override
  void dispose() {
    progress.dispose();
    super.dispose();
  }
}
