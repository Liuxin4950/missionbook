import 'dart:async';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' as dsh;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'assistant_ports.dart';
import 'assistant_settings.dart';
import 'development_mode_controller.dart';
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
}

/// 规划助手 → 开发助手（DSH）独立执行编排器：
/// - 规划助手作为任务负责人，DSH 拥有独立上下文与会话；
/// - 默认独立任务工作区，用户显式指定已有项目时允许直接修改；
/// - 完全控制下若开发环境未安装/未启动，自动安装（Android PRoot / Windows 独立便携 Node + DSH）并连接；
/// - 实时透传进度、引导消息与取消，执行结束后将产物回收入规划资料库供直接预览。
class PlanningExecutionOrchestrator {
  PlanningExecutionOrchestrator({
    required this.library,
    required this.workspacePort,
    required DevelopmentModeController? Function() development,
    required AssistantPermissionMode Function() permissionMode,
  }) : _development = development,
       _permissionMode = permissionMode;

  final PlanningLibrary library;
  final PlanningWorkspacePort workspacePort;
  final DevelopmentModeController? Function() _development;
  final AssistantPermissionMode Function() _permissionMode;

  final ValueNotifier<PlanningExecutionProgress?> progress = ValueNotifier(null);
  final Map<String, _ManagedTaskRecord> _tasks = {};
  _ManagedTaskRecord? _activeTask;
  CancellationToken? _activeToken;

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
      if (_activeTask?.taskId == taskId) _activeTask = null;
      if (identical(_activeToken, token)) _activeToken = null;
    }
  }

  /// 在同一任务工作区与独立 DSH 会话中要求返工修复验收发现的问题。
  Future<Map<String, Object?>> reworkTask({
    required String planningSessionId,
    required String taskId,
    required String instruction,
    required CancellationToken cancellation,
    List<String> expectedDeliverables = const [],
    int timeoutMinutes = 20,
  }) async {
    final record = _tasks[taskId];
    if (record == null) {
      throw ToolRejected('task_not_found', '找不到任务编号 $taskId，请重新发起执行。');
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
    } finally {
      deadline.cancel();
      if (_activeTask?.taskId == taskId) _activeTask = null;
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
    final completed = Completer<String>();
    completed.future.ignore();
    var seenPrompt = false;
    var lastReply = '';
    var cursor = -1;

    progress.value = PlanningExecutionProgress(
      taskId: record.taskId,
      taskTitle: record.workspace.taskTitle,
      stage: PlanningExecutionStage.executing,
      detail: '开发助手正在独立上下文中执行任务…',
      isIsolatedWorkspace: record.workspace.isIsolated,
      workspacePath: record.workspace.workingDirectory,
      dshSessionId: record.dshSessionId,
    );

    void consume(dsh.SessionLogEvent event) {
      if (event.seq <= cursor || completed.isCompleted) return;
      cursor = event.seq;
      if (event is dsh.UserMessageEvent && event.requestId == requestId) {
        seenPrompt = true;
      }
      if (!seenPrompt) return;
      if (event is dsh.AssistantMessageEvent &&
          event.message.text.trim().isNotEmpty) {
        lastReply = event.message.text;
        final preview = lastReply.trim().replaceAll(RegExp(r'\s+'), ' ');
        progress.value = PlanningExecutionProgress(
          taskId: record.taskId,
          taskTitle: record.workspace.taskTitle,
          stage: PlanningExecutionStage.executing,
          detail: preview.length > 72 ? '${preview.substring(0, 72)}…' : preview,
          isIsolatedWorkspace: record.workspace.isIsolated,
          workspacePath: record.workspace.workingDirectory,
          dshSessionId: record.dshSessionId,
        );
      }
      if (event is dsh.TurnEndedEvent) {
        if (event.reason.isCompleted) {
          completed.complete(lastReply);
        } else {
          completed.completeError(
            const ToolRejected(
              'development_failed',
              '开发助手本轮未完整结束，现场已保留可要求返工。',
            ),
          );
        }
      }
    }

    final snapshotReady = Completer<void>();
    final subscription = host
        .watch(record.dshSessionId)
        .listen(
          (event) {
            if (event is dsh.SessionSnapshotEvent) {
              event.events.forEach(consume);
              if (!snapshotReady.isCompleted) snapshotReady.complete();
            } else if (event is dsh.SessionLogEvent) {
              consume(event);
            } else if (event is dsh.ApprovalRequestedEvent) {
              if (_permissionMode() == AssistantPermissionMode.full) {
                unawaited(
                  host
                      .respondApproval(
                        event.request,
                        dsh.ApprovalDecision.allowOnce,
                      )
                      .catchError((Object _) {}),
                );
              } else {
                progress.value = PlanningExecutionProgress(
                  taskId: record.taskId,
                  taskTitle: record.workspace.taskTitle,
                  stage: PlanningExecutionStage.executing,
                  detail: '开发助手等待权限审批（请在开发模式或待处理中心确认）…',
                  isIsolatedWorkspace: record.workspace.isIsolated,
                  workspacePath: record.workspace.workingDirectory,
                  dshSessionId: record.dshSessionId,
                );
              }
            }
          },
          onError: (Object error) {
            if (!completed.isCompleted) {
              completed.completeError(
                const ToolRejected('development_disconnected', '开发环境连接已断开'),
              );
            }
          },
        );
    try {
      await token.wait(snapshotReady.future);
      await token.wait(
        host.prompt(record.dshSessionId, prompt, requestId: requestId),
      );
      return await token.wait(completed.future);
    } on AgentCancelled {
      unawaited(host.cancel(record.dshSessionId).catchError((Object _) {}));
      throw const ToolRejected('cancelled', '已取消开发委托执行。');
    } finally {
      await subscription.cancel();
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

  void dispose() {
    progress.dispose();
  }
}
