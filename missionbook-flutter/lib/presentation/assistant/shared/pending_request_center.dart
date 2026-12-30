import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/pending_request_service.dart';
import '../../../application/notifications/pending_request_notifications.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/pending_request.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';
import '../chat/chat_composer_controls.dart';

/// 待处理动作分发回调：由调用方接入具体来源与路由。
typedef PendingRequestActCallback =
    Future<void> Function(
      PendingRequestSummary request,
      PendingRequestActionSpec spec,
    );

String _kindLabel(PendingRequestKind kind) => switch (kind) {
  PendingRequestKind.question => '待回答',
  PendingRequestKind.operationApproval => '待确认',
  PendingRequestKind.planReview => '待审查计划',
  PendingRequestKind.proactive => '主动建议',
  PendingRequestKind.dshApproval => '开发审批',
  PendingRequestKind.dshQuestion => '开发提问',
  PendingRequestKind.capability => '需要权限',
  PendingRequestKind.recovery => '待恢复',
};

/// 悬浮入口角标：仅在存在待处理请求时显示计数。
class PendingRequestBadge extends StatelessWidget {
  const PendingRequestBadge({
    super.key,
    required this.service,
    required this.onTap,
  });

  final PendingRequestService service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final count = service.pendingCount;
        if (count <= 0) {
          return const SizedBox.shrink();
        }
        return Semantics(
          button: true,
          label: '有 $count 项待处理，点击查看',
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(
                minWidth: AppMetrics.iconSm,
                minHeight: AppMetrics.iconSm,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceXs,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.appColors.error,
                borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
              ),
              child: Text(
                count > 99 ? '99+' : '$count',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.appColors.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 审批等已有独立界面的请求仅保留中心入口，不能再复制一组操作。
class PendingRequestStrip extends StatelessWidget {
  const PendingRequestStrip({
    super.key,
    required this.service,
    required this.onOpen,
    this.matches,
    this.onReview,
  });

  final PendingRequestService service;
  final bool Function(PendingRequestSummary)? matches;
  final ValueChanged<PendingRequestSummary>? onReview;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) {
      final items = service.summaries
          .where((item) => matches?.call(item) ?? true)
          .toList();
      if (items.isEmpty) return const SizedBox.shrink();
      final review = [
        for (final item in items)
          if (item.target?.operationId != null)
            for (final spec in item.actions)
              if (spec.action == PendingRequestAction.openReview &&
                  spec.enabled)
                (request: item, label: spec.label),
      ].firstOrNull;
      return Row(
        children: [
          Icon(
            Icons.notifications_outlined,
            size: AppMetrics.iconMd,
            color: context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              '待处理 ${items.length} 项',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ),
          if (onReview != null && review != null)
            Flexible(
              child: TextButton(
                onPressed: () => onReview!(review.request),
                child: Text(review.label, textAlign: TextAlign.center),
              ),
            ),
          TextButton(onPressed: onOpen, child: const Text('查看')),
        ],
      );
    },
  );
}

/// 待处理请求列表弹层：逐条展示摘要、阻塞原因与可执行动作。
class PendingRequestSheet extends StatelessWidget {
  const PendingRequestSheet({
    super.key,
    required this.service,
    required this.onOpen,
    required this.onAct,
  });

  final PendingRequestService service;
  final ValueChanged<PendingRequestSummary> onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final summaries = service.summaries;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.spaceLg,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceSm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '待处理中心',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${summaries.length} 项',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (summaries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceXl),
                    child: Text(
                      '暂无待处理请求',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(
                        AppMetrics.spaceLg,
                        AppMetrics.spaceSm,
                        AppMetrics.spaceLg,
                        AppMetrics.spaceLg,
                      ),
                      itemCount: summaries.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppMetrics.spaceSm),
                      itemBuilder: (context, index) => _PendingRequestTile(
                        summary: summaries[index],
                        onOpen: onOpen,
                        onAct: onAct,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

ButtonStyle requestActionStyle(
  BuildContext context, [
  PendingRequestAction? action,
]) {
  final colors = context.appColors;
  final (fill, foreground) = switch (action) {
    PendingRequestAction.approve ||
    PendingRequestAction.answer => (colors.primarySoft, colors.primary),
    PendingRequestAction.reject => (colors.errorSoft, colors.error),
    _ => (colors.surfaceMuted, colors.textPrimary),
  };
  return AppTheme.textActionStyle(
    backgroundColor: fill,
    foregroundColor: foreground,
    disabledBackgroundColor: colors.disabled,
    disabledForegroundColor: colors.onDisabled,
    textStyle: Theme.of(context).textTheme.labelMedium,
  );
}

/// 与原生气泡一致，短选项横排、长选项自动换行。按钮自身已留出上下触控空间。
class RequestActions extends StatelessWidget {
  const RequestActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppMetrics.spaceXs,
    runSpacing: AppMetrics.spaceXs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
}

/// 共用待处理卡片：聊天摘要、审查列表和 Windows 悬浮提示保持同一动作顺序与文案。
class PendingRequestActionCard extends StatelessWidget {
  const PendingRequestActionCard({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onAct,
    this.busy = false,
    this.compact = false,
  });

  final PendingRequestSummary summary;
  final VoidCallback onOpen;
  final PendingRequestActCallback onAct;
  final bool compact;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final status = switch (summary.status) {
      PendingRequestStatus.pending => '待处理',
      PendingRequestStatus.submitting => '正在提交',
      PendingRequestStatus.executing => '正在执行',
      PendingRequestStatus.succeeded => '已完成',
      PendingRequestStatus.failed => '未完成',
      PendingRequestStatus.cancelled => '已取消',
      PendingRequestStatus.stale => '已更新',
      PendingRequestStatus.unknown => '待核对',
    };
    return AppSectionCard.action(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(color: context.appColors.hairline),
      ),
      onTap: busy ? null : onOpen,
      padding: EdgeInsets.all(
        compact ? AppMetrics.spaceSm : AppMetrics.spaceMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppMetrics.spaceXs,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceSm,
                    vertical: AppMetrics.radiusXxs,
                  ),
                  decoration: BoxDecoration(
                    color: context.appColors.primarySoft,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                  ),
                  child: Text(
                    _kindLabel(summary.kind),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: context.appColors.primary,
                    ),
                  ),
                ),
                Text(
                  status,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: summary.status == PendingRequestStatus.failed
                        ? context.appColors.error
                        : context.appColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          PendingRequestPrompt(
            summary: summary,
            onAct: onAct,
            busy: busy,
            compact: compact,
          ),
        ],
      ),
    );
  }
}

/// 同一份问题正文和动作嵌入会话、入口气泡或待处理中心，外层负责各自的容器。
class PendingRequestPrompt extends StatelessWidget {
  const PendingRequestPrompt({
    super.key,
    required this.summary,
    required this.onAct,
    this.busy = false,
    this.compact = false,
    this.inConversation = false,
  });

  final bool inConversation;
  final PendingRequestSummary summary;
  final PendingRequestActCallback onAct;
  final bool busy, compact;

  @override
  Widget build(BuildContext context) {
    final canAct = !busy && summary.status == PendingRequestStatus.pending;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(summary.summary, style: AppTypography.proseStyle(context)),
        if ((summary.blockingReason ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            summary.blockingReason!,
            maxLines: compact ? 2 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ],
        if (summary.actions.isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          RequestActions(
            children: [
              for (final spec in summary.actions)
                if (!(inConversation &&
                    summary.source == PendingRequestSource.proactive &&
                    summary.kind == PendingRequestKind.proactive &&
                    spec.action == PendingRequestAction.openReview))
                  TextButton(
                    style: requestActionStyle(
                      context,
                      spec.takesText ? null : spec.action,
                    ),
                    onPressed: canAct && spec.enabled
                        ? () => unawaited(onAct(summary, spec))
                        : null,
                    child: Text(spec.label, textAlign: TextAlign.center),
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

class _PendingRequestTile extends StatelessWidget {
  const _PendingRequestTile({
    required this.summary,
    required this.onOpen,
    required this.onAct,
  });

  final PendingRequestSummary summary;
  final ValueChanged<PendingRequestSummary> onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) {
    return PendingRequestActionCard(
      summary: summary,
      onOpen: () => onOpen(summary),
      onAct: onAct,
    );
  }
}

/// 应用内会话、底部气泡和待处理列表走同一个提交入口。
Future<void> submitPendingRequest(
  BuildContext context,
  PendingRequestService service,
  PendingRequestSummary summary,
  PendingRequestActionSpec spec,
  VoidCallback open,
) async {
  String? text;
  if (spec.takesText) {
    text = await requestSupplement(context);
    if (text == null || !context.mounted) return;
  }
  final result = await service.act(
    summary.id,
    summary.version,
    spec.action,
    actionId: spec.identity,
    input: text == null ? null : {'text': text},
  );
  if (!context.mounted) return;
  if (result.status == PendingRequestActionResultStatus.opened) {
    open();
    return;
  }
  final message =
      result.message ??
      switch (result.status) {
        PendingRequestActionResultStatus.stale => '请求已更新，请重新查看',
        PendingRequestActionResultStatus.retryable => '提交未完成，请重试',
        PendingRequestActionResultStatus.unsupported => '该动作暂不可用',
        _ => null,
      };
  if (message != null) {
    showAppNotice(context, message);
  }
}

Future<String?> requestSupplement(
  BuildContext context, {
  int maxLength = 1000,
}) {
  return showAppTextInputDialog(
    context: context,
    title: '补充情况',
    hint: '告诉助手实际情况',
    minLines: 2,
    maxLines: 4,
    maxLength: maxLength,
    confirmText: '提交',
  );
}

/// 与导航入口共用当前路由。弹层或键盘暂时占用操作区域时，保留尚未处理的请求。
class AssistantRequestOverlay extends StatelessWidget {
  const AssistantRequestOverlay({
    super.key,
    required this.link,
    required this.editing,
    required this.delivery,
    required this.assistantName,
    required this.onOpen,
  });

  final LayerLink link;
  final bool editing;
  final PendingRequestNotifier delivery;
  final String assistantName;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final blocked = editing || ModalRoute.isCurrentOf(context) == false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) delivery.setInputBlocked(blocked);
    });
    if (blocked) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: delivery.bubble,
      builder: (_, summary, _) {
        if (summary == null) return const SizedBox.shrink();
        void open() {
          delivery.dismissBubble();
          onOpen(summary.id);
        }

        return AssistantRequestPosition(
          key: ValueKey((summary.id, summary.version)),
          link: link,
          child: AssistantRequestBubble(
            summary: summary,
            assistantName: assistantName,
            onDismiss: delivery.dismissBubble,
            onOpen: open,
            onAct: (request, spec) => submitPendingRequest(
              context,
              delivery.service,
              request,
              spec,
              open,
            ),
          ),
        );
      },
    );
  }
}

/// 主导航可见时跟随真实头像；全屏子页没有锚点时仍可在安全区底部回答。
class AssistantRequestPosition extends StatelessWidget {
  const AssistantRequestPosition({
    super.key,
    required this.link,
    required this.child,
  });

  final LayerLink link;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact =
        AppLayout.windowClassForWidth(size.width) == WindowClass.compact;
    final origin = compact ? Alignment.bottomCenter : Alignment.bottomLeft;
    return SafeArea(
      minimum: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: CompositedTransformFollower(
          link: link,
          targetAnchor: compact ? Alignment.topCenter : Alignment.bottomRight,
          followerAnchor: origin,
          offset: compact
              ? const Offset(0, -AppMetrics.spaceLg)
              : const Offset(AppMetrics.spaceLg, 0),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 380,
              maxHeight: size.height * .62,
            ),
            child: TweenAnimationBuilder<double>(
              duration: AppMotion.resolve(context, AppMotion.standard),
              curve: AppMotion.curveOf(context),
              tween: Tween(begin: .94, end: 1),
              builder: (context, value, child) => Transform.scale(
                alignment: origin,
                scale: value,
                child: child,
              ),
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class AssistantRequestBubble extends StatelessWidget {
  const AssistantRequestBubble({
    super.key,
    required this.summary,
    required this.onDismiss,
    required this.onOpen,
    required this.onAct,
    required this.assistantName,
  });

  final PendingRequestSummary summary;
  final String assistantName;
  final VoidCallback onDismiss, onOpen;
  final PendingRequestActCallback onAct;

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('assistant-request-bubble'),
    elevation: Theme.of(context).popupMenuTheme.elevation ?? 0,
    shadowColor: context.appColors.shadow,
    color: context.appColors.card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      side: BorderSide(color: context.appColors.hairline),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceSm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: AppMetrics.spaceSm),
              Icon(
                Icons.auto_awesome_rounded,
                color: context.appColors.primary,
                size: AppMetrics.iconMd,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  assistantName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (!summary.actions.any(
                (spec) => spec.action == PendingRequestAction.openReview,
              ))
                IconButton(
                  tooltip: '查看详情',
                  style: chatComposerToolStyle(context),
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new_rounded),
                ),
              IconButton(
                tooltip: '收起提醒',
                style: chatComposerToolStyle(context),
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
            child: PendingRequestPrompt(
              summary: summary,
              compact: true,
              onAct: onAct,
            ),
          ),
        ],
      ),
    ),
  );
}
