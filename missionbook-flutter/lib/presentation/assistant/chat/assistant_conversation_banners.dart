part of 'assistant_page.dart';

class _OutcomePendingBanner extends StatelessWidget {
  const _OutcomePendingBanner({required this.onNewSession});
  final VoidCallback? onNewSession;

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('assistant-outcome-pending'),
    color: context.appColors.accentSoft,
    borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              '这条聊天有操作结果待核对，暂不能发送新消息。可核对原操作，或开启新会话；当前草稿会保留在原聊天。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onNewSession,
              child: const Text('新会话继续'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ReferenceBanner extends StatelessWidget {
  const _ReferenceBanner({required this.controller});
  final AssistantController controller;
  @override
  Widget build(BuildContext context) {
    final reference = controller.reference!;
    return Container(
      width: double.infinity,
      color: context.appColors.primarySoft,
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceSm,
      ),
      child: Text(
        '当前${reference.label} · ${reference.title}${reference.path == null ? '' : '\n${reference.path}'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.appColors.primary),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.controller, required this.onSettings});
  final AssistantController controller;
  final VoidCallback onSettings;
  @override
  Widget build(BuildContext context) {
    final recovering = controller.recoveryPending;
    final colors = context.appColors;
    final action = !controller.hasCredential
        ? TextButton(onPressed: onSettings, child: const Text('去设置'))
        : recovering
        ? TextButton(onPressed: controller.stop, child: const Text('停止续接'))
        : controller.canContinueInterrupted
        ? TextButton(
            onPressed: controller.continueInterrupted,
            child: const Text('继续本轮'),
          )
        : null;
    return Material(
      color: recovering ? colors.primarySoft : colors.errorSoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppMetrics.spaceLg,
          AppMetrics.spaceXs,
          AppMetrics.spaceXs,
          AppMetrics.spaceXs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppMetrics.spaceMd,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        controller.errorMessage!,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: recovering ? colors.primary : colors.error,
                        ),
                      ),
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
            if (!recovering)
              IconButton(
                tooltip: '关闭错误提示',
                onPressed: controller.clearError,
                icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
              ),
          ],
        ),
      ),
    );
  }
}

class _CredentialBanner extends StatelessWidget {
  const _CredentialBanner({required this.hasModel, required this.onPressed});
  final bool hasModel;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceSm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              hasModel ? '当前模型缺少服务凭据' : '请选择可用模型',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          TextButton(onPressed: onPressed, child: const Text('配置模型')),
        ],
      ),
    ),
  );
}

class _ProactiveInboxBanner extends StatelessWidget {
  const _ProactiveInboxBanner({
    required this.controller,
    required this.padding,
  });

  final AssistantController controller;
  final double padding;

  Future<void> _open(
    BuildContext context,
    ProactiveInboxItem item, {
    String? quickReply,
  }) async {
    final result = await controller.openProactiveInbox(
      item.id,
      quickReply: quickReply,
    );
    if (!context.mounted) {
      return;
    }
    final message = result.message;
    if (message != null) {
      showAppNotice(context, message);
    }
  }

  Future<void> _apply(BuildContext context, ProactiveInboxItem item) async {
    final result = await controller.applyProactivePlanInPlace(item.id);
    if (!context.mounted) {
      return;
    }
    final message = result.message;
    if (message != null) {
      showAppNotice(context, message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<ProactiveInboxItem>>(
      valueListenable: controller.proactiveInboxListenable,
      builder: (context, items, _) {
        final visible = [
          for (final item in items)
            if (item.status == ProactiveInboxStatus.ready ||
                item.status == ProactiveInboxStatus.seen)
              item,
        ];
        if (visible.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: AssistantProactiveHintPanel(
            items: visible,
            onOpen: (item) => unawaited(_open(context, item)),
            onQuickReply: (item, reply) =>
                unawaited(_open(context, item, quickReply: reply)),
            onApply: (item) => unawaited(_apply(context, item)),
            onDismiss: (id) => unawaited(controller.dismissProactiveInbox(id)),
          ),
        );
      },
    );
  }
}

class _LocalScheduleCard extends StatelessWidget {
  const _LocalScheduleCard({required this.controller, required this.onOpen});
  final AssistantController controller;
  final void Function(String, String) onOpen;
  @override
  Widget build(BuildContext context) {
    final missions = controller.localSchedule!;
    return Padding(
      padding: EdgeInsets.zero,
      child: AppSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${controller.localScheduleDate} · 本地快照',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '收起本地日程',
                  onPressed: controller.clearLocalSchedule,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (missions.isEmpty)
              Text('这一天还没有任务', style: Theme.of(context).textTheme.bodyMedium)
            else
              for (final item in missions)
                ListTile(
                  title: Text(
                    item.mission.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    '${item.schedule.plannedDurationMinutes} 分钟 · ${phaseLabel(item.phase)}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpen('mission', item.mission.id),
                ),
          ],
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onLocalSchedule, required this.onPrompt});
  final Future<void> Function() onLocalSchedule;
  final ValueChanged<String> onPrompt;
  @override
  Widget build(BuildContext context) {
    final prompts = [
      (
        const Key('assistant-local-today'),
        Icons.today_outlined,
        '查看今天安排',
        () {
          onLocalSchedule();
        },
      ),
      (
        null,
        Icons.event_available_outlined,
        '帮我安排今天',
        () => onPrompt('结合我的目标与已有安排，为今天制定可执行计划。'),
      ),
      (null, Icons.add_task, '创建一个任务', () => onPrompt('创建一个任务：')),
      (
        const Key('assistant-outline-prompt'),
        Icons.account_tree_outlined,
        '拆解学习目标',
        () => onPrompt('我想创建一个目标并拆成阶段大纲：\n目标：\n目前基础：\n预期达成：'),
      ),
      (
        const Key('assistant-retry-prompt'),
        Icons.replay_outlined,
        '复盘并重新安排',
        () => onPrompt('帮我复盘已结束或未完成的任务，分析原因并重新安排。\n任务名称：\n新安排：'),
      ),
      (
        const Key('assistant-adjust-prompt'),
        Icons.edit_calendar_outlined,
        '调整一组安排',
        () => onPrompt('请先核对相关任务和日期，用计划卡集中调整。\n需要调整的任务：\n可用时间：'),
      ),
      (
        const Key('assistant-goal-prompt'),
        Icons.track_changes_rounded,
        '开启持续目标',
        () => onPrompt('/goal '),
      ),
      (
        const Key('assistant-library-prompt'),
        Icons.library_books_outlined,
        '解读资料文件',
        () => onPrompt('请帮我查看资料空间里的文件，提炼核心要点并整理成可执行清单。'),
      ),
      (
        const Key('assistant-schedule-prompt'),
        Icons.schedule_send_outlined,
        '设置定时跟进',
        () => onPrompt('帮我创建一个定时任务：每天晚上 21:00 检查今日任务完成情况并给出明日建议。'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final padding = AppLayout.assistantReadingPadding(context);
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final innerWidth = (box.maxWidth - 2 * padding).clamp(0.0, 580.0);
        final columns = textScale <= 1.25
            ? (innerWidth >= 500
                  ? 3
                  : innerWidth >= 340
                  ? 2
                  : 0)
            : 0;
        final buttonWidth = columns > 0
            ? (innerWidth - (columns - 1) * AppMetrics.spaceSm) / columns
            : null;
        return ChatWelcome(
          leading: const AppIllustration(
            asset: 'assets/illustrations/assistant-notebook.png',
            width: 64,
            height: 64,
          ),
          title: '今天要推进什么？',
          actions: [
            for (final item in prompts)
              if (buttonWidth != null)
                SizedBox(
                  width: buttonWidth,
                  child: OutlinedButton.icon(
                    key: item.$1,
                    onPressed: item.$4,
                    icon: Icon(item.$2, size: AppMetrics.iconSm),
                    label: Text(
                      item.$3,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
              else
                OutlinedButton.icon(
                  key: item.$1,
                  onPressed: item.$4,
                  icon: Icon(item.$2, size: AppMetrics.iconSm),
                  label: Text(item.$3),
                ),
          ],
        );
      },
    );
  }
}
