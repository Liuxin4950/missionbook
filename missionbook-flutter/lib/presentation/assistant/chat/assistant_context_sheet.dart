import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_menu.dart';
import '../../widgets/app_notice.dart';
import '../../widgets/app_sheets.dart';
import 'chat_composer_tools.dart';

/// 根据上下文占用比例返回一致的语义颜色。
Color usageToneColor(BuildContext context, double ratio) {
  final colors = Theme.of(context).colorScheme;
  if (ratio >= .9) return colors.error;
  if (ratio >= .75) return context.appColors.warning;
  return colors.primary;
}

String _formatTokens(int value) {
  if (value >= 1000000) {
    final text = (value / 1000000)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    return '${text}M';
  }
  if (value >= 1000) {
    final text = (value / 1000)
        .toStringAsFixed(1)
        .replaceFirst(RegExp(r'\.0$'), '');
    return '${text}K';
  }
  return '$value';
}

/// 规划与开发输入栏共用的轻量用量入口：桌面在圆环上方弹出二级面板，手机使用紧凑底栏。
class ChatUsageControl extends StatefulWidget {
  const ChatUsageControl({
    super.key,
    this.buttonKey,
    required this.listenable,
    required this.ratio,
    required this.panelBuilder,
    this.tooltip,
    this.semanticsLabel,
    this.style,
    this.supportLongPress = false,
  });

  final Key? buttonKey;
  final Listenable listenable;
  final double Function() ratio;
  final Widget Function(BuildContext context, VoidCallback onClose)
  panelBuilder;
  final String? tooltip;
  final String Function()? semanticsLabel;
  final ButtonStyle? style;
  final bool supportLongPress;

  @override
  State<ChatUsageControl> createState() => _ChatUsageControlState();
}

class _ChatUsageControlState extends State<ChatUsageControl> {
  final _menu = MenuController();

  void _toggle() {
    if (_menu.isOpen) {
      _menu.close();
    } else if (usesDesktopMenus) {
      _menu.open();
    } else {
      showAppBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: context.appColors.card,
        builder: (sheetContext) => SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: widget.listenable,
            builder: (context, _) => widget.panelBuilder(
              sheetContext,
              () => Navigator.of(sheetContext).pop(),
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ratio = widget.ratio().clamp(0.0, 1.0);
    return RawMenuAnchor(
      controller: _menu,
      consumeOutsideTaps: true,
      overlayBuilder: (context, info) {
        final viewPadding = MediaQuery.viewPaddingOf(context);
        final viewInsets = MediaQuery.viewInsetsOf(context);
        final safeTop = viewPadding.top;
        final safeBottom = math.max(viewPadding.bottom, viewInsets.bottom);
        final appColors = context.appColors;
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final desiredWidth = (288.0 * textScale.clamp(1.0, 1.25)).clamp(
          288.0,
          340.0,
        );
        return CustomSingleChildLayout(
          delegate: ComposerPopoverLayoutDelegate(
            anchorRect: info.anchorRect,
            safeTop: safeTop,
            safeBottom: safeBottom,
          ),
          child: FocusScope(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                _menu.close();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TapRegion(
              groupId: info.tapRegionGroupId,
              consumeOutsideTaps: true,
              onTapOutside: (_) => _menu.close(),
              child: LayoutBuilder(
                builder: (context, constraints) => Material(
                  color: appColors.card,
                  surfaceTintColor: Colors.transparent,
                  elevation: 6,
                  shadowColor: appColors.shadow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                    side: BorderSide(color: appColors.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: math.min(desiredWidth, constraints.maxWidth),
                    child: ListenableBuilder(
                      listenable: widget.listenable,
                      builder: (context, _) =>
                          widget.panelBuilder(context, _menu.close),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      builder: (context, _, _) {
        final button = IconButton(
          key: widget.buttonKey,
          style: widget.style,
          tooltip: widget.tooltip,
          onPressed: _toggle,
          onLongPress: widget.supportLongPress ? _toggle : null,
          icon: SizedBox.square(
            dimension: AppMetrics.iconMd,
            child: CircularProgressIndicator(
              value: ratio,
              strokeWidth: 3,
              backgroundColor: colors.surfaceContainerHighest,
              color: usageToneColor(context, ratio),
              semanticsValue: '${(ratio * 100).round()}%',
            ),
          ),
        );
        final labelBuilder = widget.semanticsLabel;
        if (labelBuilder == null) return button;
        return Semantics(
          label: labelBuilder(),
          button: true,
          onTap: _toggle,
          child: ExcludeSemantics(child: button),
        );
      },
    );
  }
}

Widget buildAssistantUsagePanel(
  BuildContext context,
  AssistantController controller, {
  required VoidCallback onClose,
}) {
  final used = controller.estimatedContextTokens;
  final limit = controller.contextInputLimit;
  final usage = controller.sessionUsage;
  return _UsagePanel(
    title: '上下文与用量',
    budgetLabel: '当前输入预算占用',
    ratio: limit <= 0 ? 1 : used / limit,
    onClose: onClose,
    children: [
      _metric(
        context,
        '当前输入估算',
        '${_formatTokens(used)} / ${_formatTokens(limit)}',
      ),
      _metric(context, '本次输出预留', _formatTokens(controller.reservedOutputTokens)),
      _metric(context, '模型总窗口', _formatTokens(controller.contextWindowTokens)),
      _compactButton(
        controller.compacting ? '正在压缩' : '压缩早期对话',
        controller.isBusy ||
                controller.initializing ||
                controller.needsOutcomeResolution
            ? null
            : () async {
                String message;
                try {
                  final result = await controller.compactConversation();
                  message = result == null ? '当前没有需要压缩的早期对话' : '已压缩早期对话';
                } catch (error) {
                  message = userErrorMessage(error, fallback: '压缩未完成，请重试');
                }
                if (context.mounted) {
                  showAppNotice(context, message);
                }
              },
      ),
      if (usage.hasUsage) ...[
        ..._totals(
          context,
          '本会话实际用量',
          usage.usage.inputTokens,
          usage.usage.outputTokens,
          '正文缓存命中',
          usage.cacheHitRate,
        ),
        if (usage.cacheHitRate != null && !usage.cacheComplete)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Text(
              '仅统计已报告缓存的请求。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (usage.hasIncompleteUsage)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${usage.incompleteReports} 次请求未完整报告，用量可能偏低。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    ],
  );
}

Widget buildDevelopmentUsagePanel(
  BuildContext context,
  DevelopmentModeController controller, {
  required VoidCallback onClose,
}) {
  final usage = controller.sessionUsage;
  final used = usage.contextTokens;
  return _UsagePanel(
    title: '开发会话用量',
    budgetLabel: '上下文占用',
    ratio: usage.contextFraction ?? 0,
    onClose: onClose,
    children: [
      _metric(
        context,
        '上下文占用',
        used == null
            ? '尚未统计'
            : usage.contextWindow == null
            ? _formatTokens(used)
            : '${_formatTokens(used)} / ${_formatTokens(usage.contextWindow!)}',
      ),
      if (usage.systemTokens != null)
        _metric(
          context,
          '系统提示 / 工具 / 对话',
          '${_formatTokens(usage.systemTokens!)} / '
              '${_formatTokens(usage.toolsTokens ?? 0)} / '
              '${_formatTokens(usage.messageTokens ?? 0)}',
        ),
      if (usage.turns != null) _metric(context, '已执行轮次', '${usage.turns} 轮'),
      _compactButton(
        controller.runningCommand ? '正在压缩…' : '压缩对话 (/compact)',
        controller.isRunning ||
                controller.runningCommand ||
                !controller.connected
            ? null
            : () async {
                final messenger = AppNotice.maybeOf(context);
                onClose();
                try {
                  await controller.executeSlashCommand('/compact');
                } catch (error) {
                  if (messenger != null) {
                    messenger.show(controller.describeError(error));
                  }
                }
              },
        key: const Key('development-context-compact'),
      ),
      if (usage.hasTokens)
        ..._totals(
          context,
          '本会话累计 Token',
          usage.input,
          usage.output,
          '提示词缓存命中率',
          usage.cacheHitRate,
        ),
    ],
  );
}

Future<void> showAssistantUsage(
  BuildContext context,
  AssistantController controller,
) => showAdaptiveSheet<void>(
  context: context,
  backgroundColor: context.appColors.card,
  dialogMaxWidth: 340,
  builder: (sheetContext) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => buildAssistantUsagePanel(
        sheetContext,
        controller,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  ),
);

Future<void> showDevelopmentUsage(
  BuildContext context,
  DevelopmentModeController controller,
) => showAdaptiveSheet<void>(
  context: context,
  backgroundColor: context.appColors.card,
  dialogMaxWidth: 340,
  builder: (sheetContext) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => buildDevelopmentUsagePanel(
        sheetContext,
        controller,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  ),
);

Widget _compactButton(String label, VoidCallback? onPressed, {Key? key}) =>
    Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
      child: OutlinedButton.icon(
        key: key,
        onPressed: onPressed,
        icon: const Icon(Icons.compress_rounded, size: AppMetrics.iconSm),
        label: Text(label),
      ),
    );

List<Widget> _totals(
  BuildContext context,
  String title,
  int input,
  int output,
  String cacheLabel,
  double? cache,
) {
  final colors = Theme.of(context).colorScheme;
  return [
    const Divider(height: AppMetrics.spaceLg),
    Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.appColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    _metric(context, '累计输入', _formatTokens(input)),
    _metric(context, '累计输出', _formatTokens(output)),
    if (cache != null) ...[
      const SizedBox(height: AppMetrics.spaceXs),
      _metric(context, cacheLabel, '${(cache * 100).toStringAsFixed(1)}%'),
      const SizedBox(height: 2),
      LinearProgressIndicator(
        value: cache.clamp(0.0, 1.0),
        minHeight: 4,
        backgroundColor: colors.surfaceContainerHighest,
        color: colors.primary,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        semanticsLabel: cacheLabel,
      ),
    ],
  ];
}

class _UsagePanel extends StatelessWidget {
  const _UsagePanel({
    required this.title,
    required this.budgetLabel,
    required this.ratio,
    required this.children,
    required this.onClose,
  });

  final String title;
  final String budgetLabel;
  final double ratio;
  final List<Widget> children;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final text = Theme.of(context).textTheme;
    final clamped = ratio.clamp(0.0, 1.0);
    final barColor = usageToneColor(context, clamped);
    final percentText = '${(clamped * 100).toStringAsFixed(1)}%';
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceXs,
              AppMetrics.spaceXs,
              0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(
                      color: appColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Text(
                  percentText,
                  style: text.labelMedium?.copyWith(
                    color: barColor,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
                IconButton(
                  tooltip: '关闭用量面板',
                  onPressed: onClose,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: AppMetrics.iconSm,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              0,
              AppMetrics.spaceLg,
              AppMetrics.spaceLg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  value: clamped,
                  minHeight: 4,
                  backgroundColor: colors.surfaceContainerHighest,
                  color: barColor,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                  semanticsLabel: budgetLabel,
                  semanticsValue: percentText,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _metric(BuildContext context, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: AppMetrics.spaceMd,
    runSpacing: 2,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(
        value,
        textAlign: TextAlign.end,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.appColors.textPrimary,
          fontFeatures: AppTypography.tabularFigures,
        ),
      ),
    ],
  ),
);
