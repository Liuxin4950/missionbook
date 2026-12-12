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
  Widget build(BuildContext context) => Material(
    color: context.appColors.errorSoft,
    borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceSm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                controller.errorMessage!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: context.appColors.error,
                ),
              ),
            ),
          ),
          if (!controller.hasCredential)
            TextButton(onPressed: onSettings, child: const Text('去设置')),
          if (controller.canContinueInterrupted)
            TextButton(
              onPressed: controller.continueInterrupted,
              child: const Text('继续本轮'),
            ),
          IconButton(
            tooltip: '关闭错误提示',
            onPressed: controller.clearError,
            icon: const Icon(Icons.close_rounded, size: AppMetrics.iconSm),
          ),
        ],
      ),
    ),
  );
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

/// 助手页内的主动待办入口；只展示 ready/seen，失败项留在任务复盘区。
class _ProactiveInboxBanner extends StatelessWidget {
  const _ProactiveInboxBanner({required this.controller, required this.padding});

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
    if (!context.mounted) return;
    final message = result.message;
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _apply(BuildContext context, ProactiveInboxItem item) async {
    final result = await controller.applyProactivePlanInPlace(item.id);
    if (!context.mounted) return;
    final message = result.message;
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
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
        if (visible.isEmpty) return const SizedBox.shrink();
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
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    item.mission.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    '${item.schedule.plannedDurationMinutes} 分钟 · ${phaseLabel(item.phase)}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => onOpen('mission', item.mission.id),
                ),
          ],
        ),
      ),
    );
  }
}
