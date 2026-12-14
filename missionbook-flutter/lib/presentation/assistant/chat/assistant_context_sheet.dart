import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

Future<void> showAssistantUsage(
  BuildContext context,
  AssistantController controller,
) => _showUsage(context, controller, (context) {
  final used = controller.estimatedContextTokens;
  final limit = controller.contextInputLimit;
  final usage = controller.sessionUsage;
  return _panel(
    context,
    title: '上下文与用量',
    budgetLabel: '当前输入预算占用',
    ratio: limit <= 0 ? 1 : used / limit,
    children: [
      _metric(context, '当前输入估算', '$used / $limit tokens'),
      _metric(context, '本次输出预留', '${controller.reservedOutputTokens} tokens'),
      _metric(context, '模型总窗口', '${controller.contextWindowTokens} tokens'),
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
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(message)));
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
          Text('仅统计已报告缓存的请求。', style: Theme.of(context).textTheme.bodySmall),
        if (usage.hasIncompleteUsage)
          Text(
            '${usage.incompleteReports} 次请求未完整报告，用量可能偏低。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    ],
  );
});

Future<void> showDevelopmentUsage(
  BuildContext context,
  DevelopmentModeController controller,
) => _showUsage(context, controller, (context) {
  final usage = controller.sessionUsage;
  final used = usage.contextTokens;
  return _panel(
    context,
    title: '开发会话用量',
    budgetLabel: '上下文占用',
    ratio: usage.contextFraction ?? 0,
    children: [
      _metric(
        context,
        '上下文占用',
        used == null
            ? '尚未统计'
            : usage.contextWindow == null
            ? '$used tokens'
            : '$used / ${usage.contextWindow} tokens',
      ),
      if (usage.systemTokens != null)
        _metric(
          context,
          '系统提示 / 工具 / 对话',
          '${usage.systemTokens} / ${usage.toolsTokens ?? 0} / ${usage.messageTokens ?? 0}',
        ),
      if (usage.turns != null) _metric(context, '已执行轮次', '${usage.turns} 轮'),
      _compactButton(
        controller.runningCommand ? '正在压缩…' : '压缩对话 (/compact)',
        controller.isRunning ||
                controller.runningCommand ||
                !controller.connected
            ? null
            : () async {
                final messenger = ScaffoldMessenger.of(context);
                Navigator.pop(context);
                try {
                  await controller.executeSlashCommand('/compact');
                } catch (error) {
                  if (messenger.mounted) {
                    messenger.showSnackBar(
                      SnackBar(content: Text(controller.describeError(error))),
                    );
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
});

Future<void> _showUsage(
  BuildContext context,
  Listenable session,
  WidgetBuilder build,
) => showModalBottomSheet<void>(
  context: context,
  sheetAnimationStyle: AppMotion.overlayStyle(context),
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(AppMetrics.radiusXxl),
    ),
  ),
  builder: (_) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => build(context),
  ),
);

Widget _compactButton(String label, VoidCallback? onPressed, {Key? key}) =>
    Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
      child: OutlinedButton.icon(
        key: key,
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, AppMetrics.touchTargetMin),
        ),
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
) => [
  const Divider(height: AppMetrics.sectionGap),
  Text(title, style: Theme.of(context).textTheme.titleMedium),
  _metric(context, '累计输入', '$input tokens'),
  _metric(context, '累计输出', '$output tokens'),
  if (cache != null) ...[
    const SizedBox(height: AppMetrics.spaceSm),
    _metric(context, cacheLabel, '${(cache * 100).toStringAsFixed(1)}%'),
    LinearProgressIndicator(
      value: cache.clamp(0.0, 1.0),
      minHeight: AppMetrics.spaceXs,
      semanticsLabel: cacheLabel,
    ),
  ],
];

Widget _panel(
  BuildContext context, {
  required String title,
  required String budgetLabel,
  required double ratio,
  required List<Widget> children,
}) {
  final colors = Theme.of(context).colorScheme;
  return ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .8,
    ),
    child: SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceSm,
              AppMetrics.spaceSm,
              0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭用量面板',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppMetrics.spaceLg,
                AppMetrics.spaceSm,
                AppMetrics.spaceLg,
                AppMetrics.spaceLg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: SizedBox.square(
                      dimension: 96,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: ratio.clamp(0.0, 1.0),
                              strokeWidth: 6,
                              backgroundColor: colors.surfaceContainerHighest,
                              color: ratio >= .9
                                  ? colors.error
                                  : ratio >= .75
                                  ? context.appColors.warning
                                  : colors.primary,
                              semanticsLabel: budgetLabel,
                              semanticsValue:
                                  '${(ratio * 100).toStringAsFixed(1)}%',
                            ),
                          ),
                          Text(
                            '${(ratio * 100).toStringAsFixed(1)}%',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _metric(BuildContext context, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
  child: Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: 16,
    runSpacing: 4,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(
        value,
        textAlign: TextAlign.end,
        style: Theme.of(context).textTheme.labelMedium,
      ),
    ],
  ),
);
