import 'dart:async';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' hide ReasoningEffort;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_session_features.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import 'assistant_chat_helpers.dart';
import '../../widgets/app_chrome.dart';
import 'chat_composer_tools.dart';
import '../shared/assistant_display_widgets.dart';
import '../shared/assistant_session_list.dart';
import 'development_composer_overlays.dart';
import 'development_dock.dart';
import 'development_question_card.dart';
import 'development_transcript.dart';

/// 共用助手外壳里的开发会话正文；环境安装、会话、工具结果和审批都在这里。
class DevelopmentModeView extends StatelessWidget {
  const DevelopmentModeView({
    super.key,
    required this.controller,
    required this.scrollController,
    required this.onUsePrompt,
    required this.onOpenSettings,
    required this.onPickWorkspace,
  });

  final DevelopmentModeController controller;
  final ScrollController scrollController;
  final ValueChanged<String> onUsePrompt;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickWorkspace;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.supported) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(AppMetrics.spaceXl),
            child: Text(
              '本机开发环境目前支持 Android 与 Windows。',
              textAlign: TextAlign.center,
            ),
          ),
        );
      }
      if (controller.loading && !controller.connected) {
        return const Center(
          child: CircularProgressIndicator(semanticsLabel: '正在检查开发环境'),
        );
      }
      if (!controller.connected) {
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppLayout.assistantReadingPadding(context),
              AppMetrics.spaceLg,
              AppLayout.assistantReadingPadding(context),
              AppMetrics.spaceXl,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: _EnvironmentSetup(
                controller: controller,
                onOpenSettings: onOpenSettings,
                onPickWorkspace: onPickWorkspace,
              ),
            ),
          ),
        );
      }
      return _DevelopmentConversation(
        controller: controller,
        scrollController: scrollController,
        onUsePrompt: onUsePrompt,
        onOpenSettings: onOpenSettings,
        onPickWorkspace: onPickWorkspace,
      );
    },
  );
}

class _DevelopmentConversation extends StatelessWidget {
  const _DevelopmentConversation({
    required this.controller,
    required this.scrollController,
    required this.onUsePrompt,
    required this.onOpenSettings,
    required this.onPickWorkspace,
  });

  final DevelopmentModeController controller;
  final ScrollController scrollController;
  final ValueChanged<String> onUsePrompt;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickWorkspace;

  @override
  Widget build(BuildContext context) {
    final items = controller.transcript.items;
    final approvals = controller.pendingApprovals;
    final questions = controller.pendingQuestions;
    final todos = controller.todos;
    final goal = controller.transcript.goal;
    final queued = controller.queuedPrompts;
    final hasDock = todos.isNotEmpty || goal != null || queued.isNotEmpty;
    final showError = !controller.sessionReconnecting && controller.error != null;
    final showNotice = showError || controller.modelWarning != null;
    final padding = AppLayout.assistantReadingPadding(context);
    return Column(
      children: [
        if (controller.sessionReconnecting)
          Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              AppMetrics.spaceSm,
              padding,
              0,
            ),
            child: _readingColumn(
              const _DevelopmentNotice(text: '正在重连开发会话…', isError: false),
            ),
          ),
        if (showNotice)
          Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              AppMetrics.spaceSm,
              padding,
              0,
            ),
            child: _readingColumn(
              _DevelopmentNotice(
                text: showError ? controller.error! : controller.modelWarning!,
                isError: showError,
                action: showError
                    ? TextButton(
                        onPressed: () => unawaited(controller.restart()),
                        child: const Text('重试'),
                      )
                    : TextButton(
                        onPressed: onOpenSettings,
                        child: const Text('模型设置'),
                      ),
              ),
            ),
          ),
        if (controller.sandboxUnavailable)
          Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              AppMetrics.spaceSm,
              padding,
              0,
            ),
            child: _readingColumn(
              _DevelopmentNotice(
                text: controller.isWindowsNative
                    ? 'DSH 的受限沙箱在当前本机环境中不可用，命令被拒绝执行。可以逐次批准工具请求，或在权限设置中显式切换预设。'
                    : 'DSH 的受限沙箱在当前 PRoot 环境中不可用，命令被拒绝执行。可以逐次批准工具请求，或在权限设置中显式切换预设。',
                isError: false,
                action: TextButton(
                  key: const Key('development-sandbox-settings'),
                  onPressed: onOpenSettings,
                  child: const Text('权限设置'),
                ),
              ),
            ),
          ),
        Expanded(
          child:
              items.isEmpty &&
                  approvals.isEmpty &&
                  questions.isEmpty &&
                  !controller.isRunning
              ? _DevelopmentWelcome(
                  controller: controller,
                  onUsePrompt: onUsePrompt,
                  onPickWorkspace: onPickWorkspace,
                )
              : SelectionArea(
                  child: ListView(
                    key: const Key('development-conversation-list'),
                    controller: scrollController,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(padding, 16, padding, 20),
                    children: [
                      DevelopmentTranscript(
                        items: items,
                        running: controller.isRunning,
                        onRetry: () => unawaited(controller.restart()),
                        onOpenSettings: onOpenSettings,
                      ),
                      for (final approval in approvals)
                        _readingColumn(
                          DevelopmentApprovalCard(
                            request: approval,
                            answering: controller.isAnsweringApproval(
                              approval.eventId,
                            ),
                            onDecision: (decision) => unawaited(
                              controller.answerApproval(approval, decision),
                            ),
                          ),
                        ),
                      for (final question in questions)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppMetrics.spaceSm,
                          ),
                          child: _readingColumn(
                            DevelopmentQuestionCard(
                              request: question,
                              answering: controller.isAnsweringQuestion(
                                question.eventId,
                              ),
                              onSubmit: (answers) => unawaited(
                                controller.answerQuestion(question, answers),
                              ),
                              onReject: () => unawaited(
                                controller.rejectQuestion(question),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        if (hasDock)
          Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              AppMetrics.spaceXs,
              padding,
              0,
            ),
            child: _readingColumn(
              DevelopmentDock(
                todos: todos,
                goal: goal,
                queued: queued,
                onSteerQueued: (prompt) =>
                    unawaited(controller.steerQueuedPrompt(prompt)),
                onWithdrawQueued: (prompt) =>
                    unawaited(controller.withdrawQueuedPrompt(prompt)),
                onTapGoal: () =>
                    unawaited(showDevelopmentGoalSheet(context, controller)),
              ),
            ),
          ),
      ],
    );
  }
}

/// 居中的开发阅读列：正文、空态和通知都不铺满超宽窗口。
Widget _readingColumn(Widget child) => Align(
  alignment: Alignment.topCenter,
  child: ConstrainedBox(
    constraints: const BoxConstraints(
      maxWidth: AppLayout.assistantReadingMaxWidth,
    ),
    child: child,
  ),
);

class _EnvironmentSetup extends StatelessWidget {
  const _EnvironmentSetup({
    required this.controller,
    required this.onOpenSettings,
    required this.onPickWorkspace,
  });

  final DevelopmentModeController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickWorkspace;

  @override
  Widget build(BuildContext context) {
    final progress = controller.progress;
    final installed = controller.isInstalled;
    final corrupt = controller.runtimeCorrupt;
    final busy =
        controller.installing || controller.starting || controller.connecting;
    final totalMiB = progress == null || progress.total <= 0
        ? 233
        : (progress.total / 1048576).round();
    final versionLabel = _formatVersionLabel(controller);
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final title = controller.isWindowsNative
        ? (corrupt
              ? '本机 DSH 环境不完整'
              : installed
              ? '本机 DSH 环境已就绪'
              : '首次使用开发模式')
        : (corrupt
              ? '本机 Linux 环境不完整'
              : installed
              ? '本机 Linux 环境已安装'
              : '首次使用开发模式');
    final description = controller.isWindowsNative
        ? (corrupt
              ? '本机 DSH 安装不完整。重新安装不会影响你的 Windows 项目目录。'
              : installed
              ? '启动后可在所选 Windows 项目目录中直接运行 DSH。'
              : '自动检测本机 Node.js 并安装 @deepseek-ai/dsh，直接操作你选择的项目目录。')
        : (corrupt
              ? '运行环境缺少 DSH 或 Node.js。重新安装会保留 /root 下的项目与会话。'
              : installed
              ? '启动后将在本机独立 Linux 环境中运行 DSH。'
              : '将在应用私有目录下载安装 Linux、Node.js、Python、Git 与 DSH（约 $totalMiB MiB）。');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: corrupt ? colors.errorSoft : colors.primarySoft,
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          ),
          alignment: Alignment.center,
          child: Icon(
            corrupt ? Icons.error_outline_rounded : Icons.terminal_rounded,
            size: 30,
            color: corrupt ? colors.error : colors.primary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceMd),
        Text(title, textAlign: TextAlign.center, style: textTheme.headlineSmall),
        if (installed && versionLabel.isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceSm,
              vertical: 4,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceMuted,
              borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              border: Border.all(color: colors.hairline),
            ),
            child: Text(
              versionLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
        const SizedBox(height: AppMetrics.spaceSm),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            description,
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
        ),
        if (controller.installing ||
            (installed && controller.update?.updateAvailable == true) ||
            controller.error != null) ...[
          const SizedBox(height: AppMetrics.spaceLg),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (controller.installing)
                  AppSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(
                          value: controller.isWindowsNative ||
                                  progress == null ||
                                  progress.total <= 0 ||
                                  progress.received <= 0
                              ? null
                              : (progress.received / progress.total).clamp(
                                  0.0,
                                  1.0,
                                ),
                        ),
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text(
                          controller.isWindowsNative
                              ? (progress == null ||
                                        progress.phase == 'preparing'
                                    ? '正在检查本机 Node.js 与 npm…'
                                    : progress.phase == 'installed'
                                    ? '安装完成，正在启动…'
                                    : '正在通过 npm 安装 @deepseek-ai/dsh…')
                              : (progress == null ||
                                        progress.phase == 'preparing'
                                    ? '正在获取运行环境清单…'
                                    : progress.extracting
                                    ? (progress.phase == 'installed'
                                          ? '安装完成，正在启动…'
                                          : '下载完成，正在解压安装…')
                                    : '已下载 ${(progress.received / 1048576).toStringAsFixed(0)} / ${(progress.total / 1048576).toStringAsFixed(0)} MiB'),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppMetrics.spaceXs),
                        Center(
                          child: TextButton.icon(
                            key: const Key('development-cancel-install'),
                            onPressed: controller.cancelling
                                ? null
                                : () => unawaited(controller.cancelInstall()),
                            icon: const Icon(Icons.close_rounded),
                            label: Text(
                              controller.cancelling ? '正在取消' : '取消安装',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (controller.update case final update?
                    when installed && update.updateAvailable) ...[
                  if (controller.installing)
                    const SizedBox(height: AppMetrics.spaceSm),
                  _DevelopmentNotice(
                    text: controller.isWindowsNative
                        ? '发现新版本 ${update.remoteVersion ?? ''}（当前 ${update.installedVersion ?? (controller.dshVersion.isNotEmpty ? controller.dshVersion : controller.runtimeVersion)}）。升级会更新 @deepseek-ai/dsh，不影响你的 Windows 项目目录。'
                        : '发现新运行环境 ${update.remoteVersion ?? ''}（当前 ${update.installedVersion ?? controller.runtimeVersion}）。升级会保留 /root 下的项目文件与开发会话。'
                              '${_outsideRootWorkspaceWarning(controller)}',
                    isError: false,
                  ),
                ],
                if (controller.error != null) ...[
                  if (controller.installing ||
                      (installed && controller.update?.updateAvailable == true))
                    const SizedBox(height: AppMetrics.spaceSm),
                  _DevelopmentNotice(text: controller.error!, isError: true),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: AppMetrics.spaceLg),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceSm,
          children: [
            FilledButton.icon(
              key: const Key('assistant-development-primary'),
              onPressed: busy
                  ? null
                  : corrupt
                  ? () => unawaited(controller.install())
                  : (installed && controller.error != null)
                  ? () => unawaited(controller.restart())
                  : installed
                  ? () => unawaited(controller.activate())
                  : () => unawaited(controller.install()),
              icon: busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      corrupt || (installed && controller.error != null)
                          ? Icons.refresh_rounded
                          : installed
                          ? Icons.play_arrow_rounded
                          : Icons.download_rounded,
                    ),
              label: Text(
                controller.installing
                    ? '安装中'
                    : controller.starting
                    ? '启动中'
                    : controller.connecting
                    ? '连接中'
                    : corrupt
                    ? '重新安装'
                    : (installed && controller.error != null)
                    ? '重试启动'
                    : installed
                    ? '启动并进入'
                    : '下载并安装',
              ),
            ),
            if (installed && controller.update?.updateAvailable == true)
              FilledButton.tonalIcon(
                key: const Key('development-upgrade'),
                onPressed: busy ? null : () => unawaited(controller.upgrade()),
                icon: const Icon(Icons.upgrade_rounded),
                label: const Text('升级环境'),
              ),
            if (installed)
              OutlinedButton.icon(
                onPressed: busy ? null : onPickWorkspace,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('选择项目目录'),
              ),
            if (installed)
              TextButton.icon(
                key: const Key('development-check-update'),
                onPressed: busy
                    ? null
                    : () => unawaited(controller.checkUpdate()),
                icon: controller.checkingUpdate
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.system_update_alt_rounded),
                label: Text(controller.checkingUpdate ? '检查中' : '检查更新'),
              ),
            TextButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.tune_outlined),
              label: const Text('环境设置'),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceLg),
        Text(
          '模型与 Key 复用助手设置，无需重复配置。',
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }

  static String _formatVersionLabel(DevelopmentModeController controller) {
    final parts = <String>[
      if (controller.dshVersion.isNotEmpty) 'DSH ${controller.dshVersion}',
      if (controller.nodeVersion.isNotEmpty) 'Node ${controller.nodeVersion}',
    ];
    if (parts.isNotEmpty) return parts.join(' · ');
    return controller.runtimeVersion;
  }
}

class _DevelopmentWelcome extends StatelessWidget {
  const _DevelopmentWelcome({
    required this.controller,
    required this.onUsePrompt,
    required this.onPickWorkspace,
  });

  final DevelopmentModeController controller;
  final ValueChanged<String> onUsePrompt;
  final VoidCallback onPickWorkspace;

  @override
  Widget build(BuildContext context) {
    final workspace = controller.workspacePath.isEmpty
        ? '尚未选择工作目录'
        : controller.workspacePath;
    return ChatWelcome(
      leading: Icon(
        Icons.terminal_rounded,
        size: 44,
        color: context.appColors.primary,
      ),
      title: '开发环境已连接',
      detail: workspace,
      actions: [
        OutlinedButton.icon(
          onPressed: () => onUsePrompt('先运行 pwd，并说明当前工作目录。'),
          icon: const Icon(Icons.folder_outlined, size: AppMetrics.iconMd),
          label: const Text('查看当前目录'),
        ),
        OutlinedButton.icon(
          onPressed: onPickWorkspace,
          icon: const Icon(
            Icons.drive_folder_upload_outlined,
            size: AppMetrics.iconMd,
          ),
          label: const Text('选择项目目录'),
        ),
      ],
    );
  }
}

class _DevelopmentNotice extends StatelessWidget {
  const _DevelopmentNotice({
    required this.text,
    required this.isError,
    this.action,
  });

  final String text;
  final bool isError;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceMd,
      vertical: AppMetrics.spaceSm,
    ),
    decoration: BoxDecoration(
      color: isError
          ? Theme.of(context).colorScheme.errorContainer
          : Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    ),
    child: Row(
      children: [
        Icon(
          isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
          size: AppMetrics.iconSm,
        ),
        const SizedBox(width: AppMetrics.spaceSm),
        Expanded(child: Text(text)),
        ?action,
      ],
    ),
  );
}

/// 开发模式侧栏：搜索框与按工作区分组的会话列表。
class DevelopmentSidebar extends StatelessWidget {
  const DevelopmentSidebar({
    super.key,
    required this.controller,
    required this.search,
    required this.onNewSession,
    required this.onOpenSession,
    this.onRenameSession,
  });

  final DevelopmentModeController controller;
  final TextEditingController search;
  final VoidCallback onNewSession;
  final ValueChanged<String> onOpenSession;
  final ValueChanged<SessionSummary>? onRenameSession;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchRow(context),
        const SizedBox(height: AppMetrics.spaceSm),
        Expanded(
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: search,
            builder: (context, value, _) => _sessionList(context, value.text),
          ),
        ),
      ],
    ),
  );

  Widget _searchRow(BuildContext context) => AssistantSessionToolbar(
    search: search,
    searchKey: const Key('development-sidebar-search-input'),
    onNew: controller.canChangeModel ? onNewSession : null,
  );

  Widget _sessionList(BuildContext context, String query) {
    final sessions = controller.sessionsMatching(query);
    final byPath = <String, List<SessionSummary>>{};
    for (final session in sessions) {
      final path = controller.sessionPath(session);
      byPath.putIfAbsent(path.isEmpty ? '未选择目录' : path, () => []).add(session);
    }
    return AssistantSessionList(
      itemKeyPrefix: 'development-sidebar',
      searching: query.trim().isNotEmpty,
      emptyLabel: query.trim().isEmpty ? '还没有开发会话' : '没有匹配的会话',
      groups: [
        for (final group in byPath.entries)
          AssistantSessionGroup(
            id: group.key,
            label: _groupLabel(group.key),
            tooltip: group.key == '未选择目录' ? null : group.key,
            entries: [
              for (final session in group.value)
                AssistantSessionEntry(
                  id: session.sessionId,
                  title: controller.sessionTitle(session),
                  timeLabel: _timeLabel(session.updatedAt),
                  icon: Icons.terminal_rounded,
                  selected: session.sessionId == controller.currentSessionId,
                  running: session.running,
                  onTap: () => onOpenSession(session.sessionId),
                  onRename: onRenameSession == null
                      ? null
                      : () => onRenameSession!(session),
                ),
            ],
          ),
      ],
    );
  }

  /// 目录层级只显示最后一段（兼容 Windows 与 POSIX 路径分隔符），完整路径由 Tooltip 保留。
  String _groupLabel(String path) {
    final segments = path
        .split(RegExp(r'[/\\]'))
        .where((item) => item.isNotEmpty)
        .toList();
    return segments.isEmpty ? path : segments.last;
  }

  String _timeLabel(DateTime time) {
    final local = time.toLocal();
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
    }
    return '${local.month}/${local.day}';
  }
}

/// 开发会话的模态抽屉：窄屏或高度不足时替代常驻侧栏。
class DevelopmentSidebarDrawer extends StatelessWidget {
  const DevelopmentSidebarDrawer({
    super.key,
    required this.controller,
    required this.search,
    required this.onNewSession,
    required this.onOpenSession,
    this.onRenameSession,
  });

  final DevelopmentModeController controller;
  final TextEditingController search;
  final VoidCallback onNewSession;
  final ValueChanged<String> onOpenSession;
  final ValueChanged<SessionSummary>? onRenameSession;

  @override
  Widget build(BuildContext context) => Drawer(
    key: const Key('development-sidebar-drawer'),
    width: (MediaQuery.sizeOf(context).width * .86).clamp(280.0, 360.0),
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceXl,
          AppMetrics.spaceLg,
          AppMetrics.spaceMd,
          AppMetrics.spaceXl,
        ),
        child: DevelopmentSidebar(
          controller: controller,
          search: search,
          onNewSession: onNewSession,
          onOpenSession: onOpenSession,
          onRenameSession: onRenameSession,
        ),
      ),
    ),
  );
}

/// 轮次运行中的发送方式：插话并入当前轮次、排队进入下一轮，或直接中断。
enum DevelopmentSendMode { steer, queue, interrupt }

/// 共用助手输入区外观的开发模式版本；完整支持 + 面板、/ 指令与技能、@ 引用、计划模式、语音与附件。
class DevelopmentComposer extends StatefulWidget {
  const DevelopmentComposer({
    super.key,
    required this.controller,
    required this.input,
    required this.focusNode,
    required this.onSend,
    required this.onStop,
    required this.onOpenSettings,
    required this.onPickWorkspace,
    this.onPickModel,
    this.modelOptions = const [],
    this.selectedProfileId,
    this.onSelectModel,
    this.reasoningEfforts = const [],
    this.reasoningEffort,
    this.onSelectReasoningEffort,
    this.attachments = const [],
    this.onPickCamera,
    this.onPickImage,
    this.onPickFile,
    this.onRemoveAttachment,
    this.onExportLog,
    this.onNewSession,
    this.onOpenWorkbench,
    this.voice,
    this.recordingVoice = false,
    this.voiceError,
    this.onStartVoice,
    this.onCancelVoice,
    this.onOpenSpeechSettings,
  });

  final DevelopmentModeController controller;
  final TextEditingController input;
  final FocusNode focusNode;
  final Future<void> Function() onSend;
  final VoidCallback onStop;
  final VoidCallback onOpenSettings;
  final VoidCallback onPickWorkspace;

  /// 无可用模型列表时的兜底入口；未提供时模型只读显示。
  final VoidCallback? onPickModel;
  final List<ChatModelOption> modelOptions;
  final String? selectedProfileId;
  final ValueChanged<String>? onSelectModel;

  /// 当前模型提供的思考档位；少于两个时不显示选择器。
  final List<ReasoningEffort> reasoningEfforts;
  final ReasoningEffort? reasoningEffort;
  final ValueChanged<ReasoningEffort>? onSelectReasoningEffort;

  /// 待发附件与页面级交互能力（由 AssistantPage 注入，独立测试可省略）。
  final List<DevelopmentPendingAttachment> attachments;
  final Future<void> Function()? onPickCamera;
  final Future<void> Function()? onPickImage;
  final Future<void> Function()? onPickFile;
  final ValueChanged<int>? onRemoveAttachment;
  final Future<void> Function()? onExportLog;
  final Future<void> Function()? onNewSession;
  final VoidCallback? onOpenWorkbench;

  final AssistantVoiceController? voice;
  final bool recordingVoice;
  final String? voiceError;
  final Future<void> Function()? onStartVoice;
  final Future<void> Function()? onCancelVoice;
  final VoidCallback? onOpenSpeechSettings;

  @override
  State<DevelopmentComposer> createState() => _DevelopmentComposerState();
}

class _DevelopmentComposerState extends State<DevelopmentComposer> {
  final _modelMenu = MenuController();
  final _permissionMenuKey = GlobalKey<PopupMenuButtonState<String>>();

  DevelopmentSendMode _mode = DevelopmentSendMode.steer;
  bool _sendingDuringRun = false;
  bool _plusOpen = false;
  String? _dismissedSlashText;
  String? _dismissedMentionKey;
  int _slashHighlight = 0;

  Timer? _mentionDebounce;
  int _mentionRequestId = 0;
  bool _mentionLoading = false;
  DevelopmentMentionTrigger? _activeMention;
  List<FileReferenceCandidate> _mentionFiles = const [];
  List<SessionReferenceCandidate> _mentionSessions = const [];
  int _mentionHighlight = 0;

  @override
  void initState() {
    super.initState();
    widget.input.addListener(_onInputChanged);
  }

  @override
  void didUpdateWidget(covariant DevelopmentComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.input, widget.input)) {
      oldWidget.input.removeListener(_onInputChanged);
      widget.input.addListener(_onInputChanged);
    }
  }

  @override
  void dispose() {
    widget.input.removeListener(_onInputChanged);
    _mentionDebounce?.cancel();
    super.dispose();
  }

  void _onInputChanged() {
    final value = widget.input.value;
    if (_plusOpen && value.text.isNotEmpty) {
      _plusOpen = false;
    }
    if (_dismissedSlashText != null && value.text != _dismissedSlashText) {
      _dismissedSlashText = null;
    }
    final slash = parseDevelopmentSlashInput(value.text);
    if (slash != null && !slash.hasArgs) {
      _slashHighlight = 0;
    }

    final mention = detectDevelopmentMention(value);
    if (mention == null) {
      _mentionDebounce?.cancel();
      if (_activeMention != null ||
          _mentionFiles.isNotEmpty ||
          _mentionSessions.isNotEmpty ||
          _mentionLoading) {
        setState(() {
          _activeMention = null;
          _mentionFiles = const [];
          _mentionSessions = const [];
          _mentionLoading = false;
          _mentionHighlight = 0;
          _dismissedMentionKey = null;
        });
      }
      return;
    }
    final key = '${mention.start}:${mention.query}';
    if (_dismissedMentionKey == key) return;
    _dismissedMentionKey = null;
    if (_activeMention?.query == mention.query &&
        _activeMention?.start == mention.start) {
      return;
    }
    setState(() {
      _activeMention = mention;
      _mentionLoading = true;
      _mentionHighlight = 0;
    });
    _mentionDebounce?.cancel();
    final requestId = ++_mentionRequestId;
    _mentionDebounce = Timer(
      const Duration(milliseconds: 150),
      () => unawaited(_fetchMentions(mention.query, requestId)),
    );
  }

  Future<void> _fetchMentions(String query, int requestId) async {
    try {
      final results = await Future.wait([
        widget.controller.searchFileReferences(query),
        widget.controller.searchSessionReferences(query),
      ]);
      if (!mounted || requestId != _mentionRequestId) return;
      setState(() {
        _mentionFiles = results[0] as List<FileReferenceCandidate>;
        _mentionSessions = results[1] as List<SessionReferenceCandidate>;
        _mentionLoading = false;
        _mentionHighlight = 0;
      });
    } catch (_) {
      if (!mounted || requestId != _mentionRequestId) return;
      setState(() => _mentionLoading = false);
    }
  }

  bool get _slashPaletteOpen {
    if (!widget.controller.connected || widget.recordingVoice || _plusOpen) {
      return false;
    }
    final text = widget.input.text;
    if (_dismissedSlashText == text) return false;
    final parsed = parseDevelopmentSlashInput(text);
    return parsed != null && !parsed.hasArgs;
  }

  bool get _mentionPickerOpen {
    if (!widget.controller.connected ||
        widget.recordingVoice ||
        _plusOpen ||
        _slashPaletteOpen) {
      return false;
    }
    return _activeMention != null;
  }

  List<DevelopmentSlashCommand> _filteredSlashCommands() {
    final parsed = parseDevelopmentSlashInput(widget.input.text);
    return filterDevelopmentSlashCommands(
      widget.controller.slashCommands,
      parsed?.token ?? '',
    );
  }

  Future<void> _submitSlashOrPrompt() async {
    final raw = widget.input.text.trim();
    final parsed = parseDevelopmentSlashInput(raw);
    if (parsed == null || raw.contains('\n')) {
      await widget.onSend();
      return;
    }
    final resolved = resolveDevelopmentSlashCommand(
      widget.controller.slashCommands,
      parsed.token,
    );
    if (resolved == null) {
      await widget.onSend();
      return;
    }
    if (resolved.kind == DevelopmentSlashCommandKind.skill) {
      await widget.onSend();
      return;
    }
    if (resolved.kind == DevelopmentSlashCommandKind.app) {
      widget.input.clear();
      widget.controller.saveDraft('');
      await _runAppSlashCommand(resolved.name);
      return;
    }
    final args = parsed.rest?.trim() ?? '';
    if (resolved.name == 'goal' && args.isEmpty) {
      widget.input.clear();
      widget.controller.saveDraft('');
      if (mounted) await showDevelopmentGoalSheet(context, widget.controller);
      return;
    }
    if (resolved.name == 'feedback' && args.isEmpty) {
      widget.input.clear();
      widget.controller.saveDraft('');
      if (mounted) {
        await showDevelopmentFeedbackDialog(context, widget.controller);
      }
      return;
    }
    widget.input.clear();
    widget.controller.saveDraft('');
    try {
      final result = await widget.controller.executeSlashCommand(
        args.isEmpty ? '/${resolved.name}' : '/${resolved.name} $args',
      );
      if (mounted && (result.text?.trim().isNotEmpty ?? false)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.text!.trim())));
      }
    } catch (error) {
      if (mounted) {
        if (widget.input.text.isEmpty) {
          widget.input.value = TextEditingValue(
            text: raw,
            selection: TextSelection.collapsed(offset: raw.length),
          );
          widget.controller.saveDraft(raw);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.describeError(error))),
        );
      }
    }
  }

  Future<void> _runAppSlashCommand(String name) async {
    switch (name) {
      case 'new':
        if (widget.onNewSession != null) {
          await widget.onNewSession!();
        } else {
          await widget.controller.startNewSession();
        }
      case 'model':
        _openModelSelector();
      case 'export':
        await _exportLog();
      case 'workbench':
        widget.onOpenWorkbench?.call();
    }
  }

  void _openModelSelector() {
    if (_modelMenu.isOpen) {
      _modelMenu.close();
    } else if (widget.modelOptions.isNotEmpty ||
        widget.reasoningEfforts.length > 1) {
      _modelMenu.open();
    } else {
      widget.onPickModel?.call();
    }
  }

  Future<void> _exportLog() async {
    if (widget.onExportLog != null) {
      await widget.onExportLog!();
      return;
    }
    try {
      final exported = await widget.controller.exportCurrentSessionLog();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已生成会话日志 ${exported.fileName}')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.describeError(error))),
        );
      }
    }
  }

  Future<void> _selectSlashCommand(DevelopmentSlashCommand command) async {
    if (command.takesInput) {
      final nextText = '/${command.name} ';
      widget.input.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
      widget.controller.saveDraft(nextText);
      widget.focusNode.requestFocus();
      return;
    }
    widget.input.clear();
    widget.controller.saveDraft('');
    if (command.kind == DevelopmentSlashCommandKind.app) {
      await _runAppSlashCommand(command.name);
      return;
    }
    try {
      final result = await widget.controller.executeSlashCommand(
        '/${command.name}',
      );
      if (mounted && (result.text?.trim().isNotEmpty ?? false)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.text!.trim())));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.describeError(error))),
        );
      }
    }
  }

  void _applyMentionText(String text, {bool keepPicker = false}) {
    final trigger = _activeMention;
    if (trigger == null) return;
    final next = keepPicker
        ? TextEditingValue(
            text: widget.input.value.text.replaceRange(
              trigger.start,
              trigger.end,
              text,
            ),
            selection: TextSelection.collapsed(
              offset: trigger.start + text.length,
            ),
          )
        : applyDevelopmentMention(widget.input.value, trigger, text);
    if (!keepPicker) {
      setState(() {
        _activeMention = null;
        _mentionFiles = const [];
        _mentionSessions = const [];
      });
    }
    widget.input.value = next;
    widget.controller.saveDraft(next.text);
    widget.focusNode.requestFocus();
  }

  void _selectFileMention(FileReferenceCandidate file) {
    final mention = formatFileMention(file.path, directory: file.isDirectory);
    if (mention == null) return;
    _applyMentionText(mention);
  }

  void _drillDirectory(FileReferenceCandidate dir) {
    final mention = formatFileMention(dir.path, directory: true);
    if (mention == null) return;
    _applyMentionText(mention, keepPicker: true);
  }

  void _selectSessionMention(SessionReferenceCandidate session) {
    _applyMentionText(session.mention);
  }

  Future<void> _handlePlusAction(DevelopmentPlusAction action) async {
    switch (action) {
      case DevelopmentPlusAction.camera:
        await widget.onPickCamera?.call();
      case DevelopmentPlusAction.image:
        await widget.onPickImage?.call();
      case DevelopmentPlusAction.file:
        await widget.onPickFile?.call();
      case DevelopmentPlusAction.mention:
        final value = widget.input.value;
        final cursor = value.selection.isValid
            ? value.selection.baseOffset
            : value.text.length;
        final prefix = value.text.substring(0, cursor);
        final needsSpace = prefix.isNotEmpty && !RegExp(r'\s$').hasMatch(prefix);
        final insert = needsSpace ? ' @' : '@';
        final nextText = value.text.replaceRange(cursor, cursor, insert);
        widget.input.value = TextEditingValue(
          text: nextText,
          selection: TextSelection.collapsed(offset: cursor + insert.length),
        );
        widget.controller.saveDraft(nextText);
        widget.focusNode.requestFocus();
      case DevelopmentPlusAction.goal:
        if (mounted) await showDevelopmentGoalSheet(context, widget.controller);
      case DevelopmentPlusAction.plan:
        try {
          await widget.controller.togglePlanMode();
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(widget.controller.describeError(error))),
            );
          }
        }
      case DevelopmentPlusAction.feedback:
        if (mounted) {
          await showDevelopmentFeedbackDialog(context, widget.controller);
        }
      case DevelopmentPlusAction.compact:
        try {
          await widget.controller.executeSlashCommand('/compact');
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(widget.controller.describeError(error))),
            );
          }
        }
      case DevelopmentPlusAction.permission:
        _permissionMenuKey.currentState?.showButtonMenu();
      case DevelopmentPlusAction.model:
        _openModelSelector();
      case DevelopmentPlusAction.exportLog:
        await _exportLog();
      case DevelopmentPlusAction.workbench:
        widget.onOpenWorkbench?.call();
    }
  }

  /// 运行中按当前模式插话或排队；成功后清空输入与草稿，防重复提交。
  Future<void> _sendDuringRun() async {
    if (_sendingDuringRun) return;
    final text = widget.input.text.trim();
    if (text.isEmpty) return;
    setState(() => _sendingDuringRun = true);
    try {
      if (_mode == DevelopmentSendMode.queue) {
        await widget.controller.sendQueued(text);
      } else {
        await widget.controller.sendSteer(text);
      }
      if (mounted) {
        widget.input.clear();
        widget.controller.saveDraft('');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.describeError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingDuringRun = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.input,
      builder: (context, value, _) {
        final controller = widget.controller;
        final running = controller.isRunning;
        final desktopKeyboard = isDesktopKeyboardPlatform;
        final hasText =
            (value.text.trim().isNotEmpty || widget.attachments.isNotEmpty) &&
            value.composing.isCollapsed;
        final canSend =
            controller.canChangeModel &&
            !controller.runningCommand &&
            hasText &&
            !(widget.voice?.busy ?? false) &&
            !(widget.voice?.listening ?? false);
        final canSendDuringRun =
            running &&
            controller.connected &&
            _mode != DevelopmentSendMode.interrupt &&
            value.text.trim().isNotEmpty &&
            value.composing.isCollapsed &&
            !_sendingDuringRun;
        final submitAction = canSendDuringRun
            ? _sendDuringRun
            : canSend
            ? _submitSlashOrPrompt
            : null;

        final showSlash = _slashPaletteOpen;
        final slashCommands = showSlash
            ? _filteredSlashCommands()
            : const <DevelopmentSlashCommand>[];
        final slashQuery = showSlash
            ? (parseDevelopmentSlashInput(value.text)?.token ?? '')
            : '';
        final showMention = _mentionPickerOpen;
        final mentionTotal = _mentionFiles.length + _mentionSessions.length;

        final parsedSlash = parseDevelopmentSlashInput(value.text);
        final activeSlashHint = parsedSlash != null && parsedSlash.hasArgs
            ? resolveDevelopmentSlashCommand(
                controller.slashCommands,
                parsedSlash.token,
              )
            : null;

        Widget? header;
        if (_plusOpen && controller.connected) {
          header = TapRegion(
            onTapOutside: (_) {
              if (_plusOpen) setState(() => _plusOpen = false);
            },
            child: DevelopmentPlusPanel(
              showCamera:
                  kIsWeb || defaultTargetPlatform == TargetPlatform.android,
              planModeActive: controller.planModeActive,
              hasGoal: controller.transcript.goal != null,
              canExport: controller.canExportSessionLog,
              canChangeModel: controller.canChangeModel,
              onSelect: (action) => unawaited(_handlePlusAction(action)),
              onClose: () => setState(() => _plusOpen = false),
            ),
          );
        } else if (showSlash) {
          final safeIndex = slashCommands.isEmpty
              ? 0
              : _slashHighlight.clamp(0, slashCommands.length - 1);
          header = DevelopmentSlashPalette(
            commands: slashCommands,
            query: slashQuery,
            highlightedIndex: safeIndex,
            onSelect: (command) => unawaited(_selectSlashCommand(command)),
          );
        } else if (showMention) {
          final safeIndex = mentionTotal == 0
              ? 0
              : _mentionHighlight.clamp(0, mentionTotal - 1);
          header = DevelopmentMentionPicker(
            loading: _mentionLoading,
            files: _mentionFiles,
            sessions: _mentionSessions,
            highlightedIndex: safeIndex,
            onSelectFile: _selectFileMention,
            onDrillDirectory: _drillDirectory,
            onSelectSession: _selectSessionMention,
          );
        }

        final Map<ShortcutActivator, VoidCallback> shortcuts;
        if (showSlash && slashCommands.isNotEmpty) {
          shortcuts = {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(
              () =>
                  _slashHighlight = (_slashHighlight + 1) % slashCommands.length,
            ),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(
              () => _slashHighlight =
                  (_slashHighlight - 1 + slashCommands.length) %
                  slashCommands.length,
            ),
            const SingleActivator(LogicalKeyboardKey.tab): () {
              final idx = _slashHighlight.clamp(0, slashCommands.length - 1);
              unawaited(_selectSlashCommand(slashCommands[idx]));
            },
            const SingleActivator(LogicalKeyboardKey.enter): () {
              final idx = _slashHighlight.clamp(0, slashCommands.length - 1);
              unawaited(_selectSlashCommand(slashCommands[idx]));
            },
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                setState(() => _dismissedSlashText = value.text),
          };
        } else if (showMention && mentionTotal > 0) {
          shortcuts = {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(
              () => _mentionHighlight = (_mentionHighlight + 1) % mentionTotal,
            ),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(
              () => _mentionHighlight =
                  (_mentionHighlight - 1 + mentionTotal) % mentionTotal,
            ),
            const SingleActivator(LogicalKeyboardKey.tab): () =>
                _acceptHighlightedMention(),
            const SingleActivator(LogicalKeyboardKey.enter): () =>
                _acceptHighlightedMention(),
            const SingleActivator(LogicalKeyboardKey.escape): () => setState(() {
              _dismissedMentionKey =
                  '${_activeMention!.start}:${_activeMention!.query}';
              _activeMention = null;
            }),
          };
        } else if (submitAction != null) {
          shortcuts = {
            const SingleActivator(LogicalKeyboardKey.enter): () {
              if (widget.input.value.composing.isCollapsed) {
                unawaited(submitAction());
              }
            },
            const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
              if (widget.input.value.composing.isCollapsed) {
                unawaited(submitAction());
              }
            },
          };
        } else {
          shortcuts = const {};
        }

        return ChatComposerSurface(
          outerKey: const Key('development-composer'),
          maxWidth: AppLayout.assistantReadingMaxWidth,
          header: header,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (controller.planModeActive)
                _planModeBanner(context, controller),
              if (activeSlashHint != null &&
                  (activeSlashHint.hint?.trim().isNotEmpty ?? false))
                Padding(
                  padding: const EdgeInsets.only(
                    top: AppMetrics.spaceXs,
                    bottom: AppMetrics.spaceXs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.terminal_rounded,
                        size: 14,
                        color: context.appColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '/${activeSlashHint.name} · ${activeSlashHint.hint}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: context.appColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (widget.attachments.isNotEmpty) _attachmentsTray(context),
              if (widget.recordingVoice && widget.voice != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                AssistantVoiceStatus(voice: widget.voice!),
              ],
              if (running) _modeSelector(context),
              CallbackShortcuts(
                bindings: shortcuts,
                child: TextField(
                  key: const Key('development-input'),
                  controller: widget.input,
                  focusNode: widget.focusNode,
                  readOnly:
                      (widget.voice?.listening ?? false) ||
                      (widget.voice?.busy ?? false),
                  minLines: 1,
                  maxLines: chatComposerMaxLines(context),
                  textInputAction: desktopKeyboard
                      ? TextInputAction.newline
                      : TextInputAction.send,
                  onChanged: controller.saveDraft,
                  onSubmitted: !desktopKeyboard && submitAction != null
                      ? (_) => unawaited(submitAction())
                      : null,
                  decoration: InputDecoration(
                    hintText: !controller.connected
                        ? '先安装并启动本机开发环境'
                        : running && _mode == DevelopmentSendMode.queue
                        ? '输入下一条要排队发送的任务…'
                        : running && _mode == DevelopmentSendMode.steer
                        ? '输入要补充给当前轮次的指示…'
                        : '描述要在项目中完成的工作，/ 调用指令，@ 文件或对话',
                    filled: false,
                    contentPadding: chatComposerInputPadding(context),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              if (widget.voiceError != null) _voiceErrorRow(context),
              if (widget.recordingVoice && widget.voice != null)
                _voiceActions(context)
              else
                _toolsRow(
                  context,
                  controller,
                  running: running,
                  canSend: canSend,
                  canSendDuringRun: canSendDuringRun,
                ),
            ],
          ),
        );
      },
    ),
  );

  void _acceptHighlightedMention() {
    final total = _mentionFiles.length + _mentionSessions.length;
    if (total == 0) return;
    final idx = _mentionHighlight.clamp(0, total - 1);
    if (idx < _mentionFiles.length) {
      _selectFileMention(_mentionFiles[idx]);
    } else {
      _selectSessionMention(_mentionSessions[idx - _mentionFiles.length]);
    }
  }

  Widget _planModeBanner(
    BuildContext context,
    DevelopmentModeController controller,
  ) => Container(
    key: const Key('development-plan-banner'),
    margin: const EdgeInsets.only(top: AppMetrics.spaceXs),
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceSm,
      vertical: 4,
    ),
    decoration: BoxDecoration(
      color: context.appColors.primarySoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    ),
    child: Row(
      children: [
        Icon(
          Icons.edit_note_rounded,
          size: AppMetrics.iconSm,
          color: context.appColors.primary,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '计划模式 · 只读调研与方案设计',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.appColors.primary),
          ),
        ),
        TextButton(
          onPressed: controller.runningCommand
              ? null
              : () => unawaited(controller.togglePlanMode()),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('退出'),
        ),
      ],
    ),
  );

  Widget _attachmentsTray(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: AppMetrics.touchTargetMin,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: widget.attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppMetrics.spaceSm),
        itemBuilder: (context, index) {
          final file = widget.attachments[index];
          return InputChip(
            avatar: Icon(
              file.isImage
                  ? Icons.image_outlined
                  : Icons.description_outlined,
              size: AppMetrics.iconMd,
              color: colors.primary,
            ),
            label: SizedBox(
              width: 108,
              child: Text(file.name, overflow: TextOverflow.ellipsis),
            ),
            onDeleted:
                (widget.controller.isRunning || widget.controller.sending) ||
                    widget.onRemoveAttachment == null
                ? null
                : () => widget.onRemoveAttachment!(index),
            deleteButtonTooltipMessage: '移除 ${file.name}',
          );
        },
      ),
    );
  }

  Widget _voiceErrorRow(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppMetrics.spaceSm,
      runSpacing: AppMetrics.spaceXs,
      children: [
        Text(
          widget.voiceError!,
          style: TextStyle(color: context.appColors.error),
        ),
        if (widget.onOpenSpeechSettings != null)
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
              ),
            ),
            onPressed: widget.onOpenSpeechSettings,
            icon: Icon(
              widget.voiceError!.contains('下载')
                  ? Icons.download_outlined
                  : Icons.settings_voice_outlined,
              size: AppMetrics.iconSm,
            ),
            label: Text(widget.voiceError!.contains('下载') ? '去下载模型' : '语音设置'),
          ),
      ],
    ),
  );

  Widget _voiceActions(BuildContext context) {
    final voice = widget.voice!;
    return Row(
      children: [
        Tooltip(
          message: '取消本次语音',
          child: TextButton.icon(
            key: const Key('development-composer-voice'),
            onPressed: widget.onCancelVoice,
            icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
            label: const Text('取消'),
          ),
        ),
        const Spacer(),
        Tooltip(
          message: '结束录音并转文字',
          child: FilledButton.icon(
            key: const Key('development-send'),
            onPressed: voice.listening ? voice.stop : null,
            icon: const Icon(Icons.check_rounded, size: AppMetrics.iconMd),
            label: const Text('完成'),
          ),
        ),
      ],
    );
  }

  Widget _toolsRow(
    BuildContext context,
    DevelopmentModeController controller, {
    required bool running,
    required bool canSend,
    required bool canSendDuringRun,
  }) {
    final toolStyle = chatComposerToolStyle(context);
    final colors = Theme.of(context).colorScheme;
    final usage = controller.sessionUsage;
    final ratio = usage.contextFraction ?? 0.0;
    final wideTools = MediaQuery.sizeOf(context).width >= 560;

    final contextUsageButton = controller.connected
        ? IconButton(
            key: const Key('development-context-usage'),
            tooltip: '查看上下文用量',
            style: toolStyle,
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              sheetAnimationStyle: AppMotion.overlayStyle(context),
              isScrollControlled: true,
              useSafeArea: true,
              backgroundColor: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppMetrics.radiusXxl),
                ),
              ),
              builder: (_) => DevelopmentContextSheet(controller: controller),
            ),
            icon: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                value: ratio,
                strokeWidth: 3,
                backgroundColor: colors.surfaceContainerHighest,
                color: ratio >= .9
                    ? colors.error
                    : ratio >= .75
                    ? context.appColors.warning
                    : colors.primary,
              ),
            ),
          )
        : null;

    return ChatComposerTools(
      leading: [
        IconButton(
          key: const Key('development-plus-button'),
          tooltip: '添加与指令',
          style: toolStyle,
          onPressed: controller.connected && !controller.runningCommand
              ? () => setState(() => _plusOpen = !_plusOpen)
              : null,
          icon: controller.runningCommand
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  _plusOpen ? Icons.close_rounded : Icons.add_rounded,
                  size: AppMetrics.iconMd,
                ),
        ),
        if (widget.voice != null)
          IconButton(
            key: const Key('development-composer-voice'),
            tooltip: '语音输入',
            style: toolStyle,
            onPressed:
                !controller.connected ||
                    running ||
                    controller.sending ||
                    (widget.voice?.busy ?? false) ||
                    (widget.voice?.listening ?? false)
                ? null
                : widget.onStartVoice,
            icon: const Icon(Icons.mic_none_rounded, size: AppMetrics.iconMd),
          ),
        IconButton(
          key: const Key('development-pick-workspace'),
          tooltip: controller.workspacePath.isEmpty
              ? '选择项目目录'
              : controller.workspacePath,
          style: toolStyle,
          onPressed: controller.connected ? widget.onPickWorkspace : null,
          icon: const Icon(
            Icons.folder_open_rounded,
            size: AppMetrics.iconMd,
          ),
        ),
        if (controller.connected && controller.permissionOptions.length > 1)
          _permissionChip(
            context,
            controller,
            toolStyle: toolStyle,
            showLabel: wideTools,
          ),
      ],
      trailing: [?contextUsageButton],
      model: controller.connected
          ? ChatModelControl(
              key: ValueKey((
                'development',
                controller.currentSessionId,
                controller.selectedProfileId,
              )),
              menuController: _modelMenu,
              modelName: controller.modelDisplayName,
              efforts: widget.reasoningEfforts,
              current: widget.reasoningEffort,
              modelOptions: widget.modelOptions,
              selectedProfileId: widget.selectedProfileId,
              onSelectModel: controller.canChangeModel
                  ? widget.onSelectModel
                  : null,
              onPickModel: controller.canChangeModel
                  ? widget.onPickModel
                  : null,
              onSelect: controller.canChangeModel
                  ? widget.onSelectReasoningEffort
                  : null,
            )
          : TextButton(
              onPressed: widget.onOpenSettings,
              child: const Text('环境设置'),
            ),
      send: _sendButton(
        running: running,
        canSend: canSend,
        canSendDuringRun: canSendDuringRun,
      ),
    );
  }

  Widget _modeSelector(BuildContext context) {
    final options = [
      (
        mode: DevelopmentSendMode.steer,
        label: '插话',
        icon: Icons.bolt_rounded,
      ),
      (
        mode: DevelopmentSendMode.queue,
        label: '排队',
        icon: Icons.queue_rounded,
      ),
      (
        mode: DevelopmentSendMode.interrupt,
        label: '中断',
        icon: Icons.stop_circle_outlined,
      ),
    ];
    return Padding(
      key: const Key('development-send-mode-bar'),
      padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
      child: Wrap(
        spacing: AppMetrics.spaceXs,
        runSpacing: AppMetrics.spaceXs,
        children: [
          for (final item in options)
            ChoiceChip(
              key: Key('development-send-mode-${item.mode.name}'),
              selected: _mode == item.mode,
              visualDensity: VisualDensity.compact,
              avatar: Icon(item.icon, size: AppMetrics.iconSm),
              label: Text(item.label),
              onSelected: (_) => setState(() => _mode = item.mode),
            ),
        ],
      ),
    );
  }

  /// 运行中：有正文且处于插话/排队模式时发送，否则保持一键停止。
  Widget _sendButton({
    required bool running,
    required bool canSend,
    required bool canSendDuringRun,
  }) {
    if (canSendDuringRun) {
      return ChatSendButton(
        buttonKey: const Key('development-send'),
        surfaceKey: const Key('development-send-surface'),
        running: false,
        onPressed: () => unawaited(_sendDuringRun()),
      );
    }
    if (running) {
      return ChatSendButton(
        buttonKey: const Key('development-send'),
        surfaceKey: const Key('development-send-surface'),
        running: true,
        onPressed: widget.onStop,
      );
    }
    return ChatSendButton(
      buttonKey: const Key('development-send'),
      surfaceKey: const Key('development-send-surface'),
      running: false,
      onPressed: canSend ? () => unawaited(_submitSlashOrPrompt()) : null,
    );
  }

  /// 权限预设入口：宽屏显示“盾牌 + 预设名称”药丸，窄屏自动收敛为盾牌图标。
  Widget _permissionChip(
    BuildContext context,
    DevelopmentModeController controller, {
    required ButtonStyle toolStyle,
    required bool showLabel,
  }) {
    final options = controller.permissionOptions;
    String? currentName;
    for (final option in options) {
      if (option.value == controller.permissionPreset) {
        currentName = option.name;
      }
    }
    final label = developmentPermissionLabel(
      controller.permissionPreset,
      currentName,
    );
    final colors = Theme.of(context).colorScheme;
    return KeyedSubtree(
      key: const Key('development-permission-menu'),
      child: PopupMenuButton<String>(
        key: _permissionMenuKey,
        popUpAnimationStyle: AppMotion.overlayStyle(context),
        tooltip: '模型权限-$label',
        style: toolStyle,
        onSelected: (value) => unawaited(controller.setPermissionPreset(value)),
      itemBuilder: (_) => [
        for (final option in options)
          PopupMenuItem(
            value: option.value,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    developmentPermissionLabel(option.value, option.name),
                  ),
                ),
                if (option.value == controller.permissionPreset) ...[
                  const SizedBox(width: AppMetrics.spaceSm),
                  Icon(
                    Icons.check_rounded,
                    size: AppMetrics.iconSm,
                    color: context.appColors.primary,
                  ),
                ],
              ],
            ),
          ),
      ],
      child: showLabel
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Icon(
                    Icons.expand_more,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            )
          : SizedBox.square(
              dimension: AppMetrics.touchTargetMin,
              child: Center(
                child: Icon(
                  Icons.shield_outlined,
                  size: AppMetrics.iconMd,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
      ),
    );
  }
}

/// 新建文件夹名称；输入框由对话框自身持有并释放。
class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog();

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('新建文件夹'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: const InputDecoration(labelText: '文件夹名称'),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('创建'),
      ),
    ],
  );
}

/// 选择已有工作区或浏览新目录。
Future<Workspace?> showDevelopmentWorkspacePicker(
  BuildContext context,
  DevelopmentModeController controller,
) async {
  final workspaces = controller.workspaces;
  final selected = await showDialog<Workspace>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: (context) {
      return AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        title: const Text('选择项目目录'),
        content: SizedBox(
          width: _developmentDialogContentWidth(context, 520),
          height: _developmentDialogContentHeight(context, 420),
          child: workspaces.isEmpty
              ? const Center(child: Text('还没有工作区，可以直接浏览本机目录。'))
              : ListView.separated(
                  itemCount: workspaces.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final workspace = workspaces[index];
                    return ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(workspace.title),
                      subtitle: Text(workspace.path),
                      trailing:
                          controller.preferredWorkspace?.workspaceId ==
                              workspace.workspaceId
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => Navigator.pop(context, workspace),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton.icon(
            onPressed: () async {
              final path = await showDialog<String>(
                context: context,
                animationStyle: AppMotion.overlayStyle(context),
                builder: (_) => _DirectoryBrowserDialog(controller: controller),
              );
              if (path == null || !context.mounted) return;
              try {
                final workspace = await controller.createWorkspace(path);
                if (context.mounted) Navigator.pop(context, workspace);
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(controller.describeError(error))),
                  );
                }
              }
            },
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('浏览其他目录'),
          ),
        ],
      );
    },
  );
  if (selected != null) {
    await controller.selectPreferredWorkspace(selected);
  }
  return selected;
}

class _DirectoryBrowserDialog extends StatefulWidget {
  const _DirectoryBrowserDialog({required this.controller});
  final DevelopmentModeController controller;

  @override
  State<_DirectoryBrowserDialog> createState() =>
      _DirectoryBrowserDialogState();
}

class _DirectoryBrowserDialogState extends State<_DirectoryBrowserDialog> {
  DirectoryLevel? _level;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load(widget.controller.preferredWorkspace?.path));
  }

  Future<void> _load(String? path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final level = await widget.controller.browseDirectory(path);
      if (mounted) setState(() => _level = level);
    } catch (error) {
      if (mounted) {
        setState(() => _error = widget.controller.describeError(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createFolder() async {
    final level = _level;
    if (level == null) return;
    final name = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: (_) => const _CreateFolderDialog(),
    );
    if (name == null || name.isEmpty) return;
    try {
      final path = await widget.controller.createDirectory(level.path, name);
      await _load(path);
    } catch (error) {
      if (mounted) {
        setState(() => _error = widget.controller.describeError(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = _level;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: Text(level?.path ?? '选择目录'),
      content: SizedBox(
        width: _developmentDialogContentWidth(context, 560),
        height: _developmentDialogContentHeight(context, 460),
        child: Column(
          children: [
            if (level != null)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final crumb in level.crumbs)
                      TextButton(
                        onPressed: () => unawaited(_load(crumb.path)),
                        child: Text(crumb.name),
                      ),
                  ],
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppMetrics.spaceSm,
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: context.appColors.error),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : level == null
                  ? const Center(child: Text('目录不可读'))
                  : ListView.separated(
                      itemCount: level.entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = level.entries[index];
                        return ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(entry.name),
                          onTap: () => unawaited(_load(entry.path)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: level == null ? null : _createFolder,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('新建文件夹'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: level == null
              ? null
              : () => Navigator.pop(context, level.path),
          child: const Text('选择此目录'),
        ),
      ],
    );
  }
}

/// 安装事务只迁移 /root；其余工作区在升级后会随旧 rootfs 删除。
String _outsideRootWorkspaceWarning(DevelopmentModeController controller) {
  final outside = controller.workspaces
      .map((workspace) => workspace.path)
      .where((path) => path != '/root' && !path.startsWith('/root/'))
      .take(2)
      .toList();
  if (outside.isEmpty) return '';
  return ' 注意：工作区 ${outside.join('、')} 位于 /root 外，升级前请先备份。';
}

double _developmentDialogContentWidth(BuildContext context, double maximum) {
  final width = MediaQuery.sizeOf(context).width - 120;
  return math.max(120, math.min(maximum, width));
}

double _developmentDialogContentHeight(BuildContext context, double maximum) {
  final size = MediaQuery.sizeOf(context);
  final viewInsets = MediaQuery.viewInsetsOf(context);
  final available = size.height - viewInsets.vertical - 220;
  return math.max(100, math.min(maximum, available));
}
