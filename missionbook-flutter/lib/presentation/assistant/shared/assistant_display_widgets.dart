import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_conversation_store.dart';
import '../../../core/theme/app_metrics.dart';

/// 助手输出滚动的共同判定；主页面正向排列，悬浮聊天可使用反向排列。
abstract final class AssistantOutputScroll {
  static const latestThreshold = 24.0;

  /// 判断当前位置是否在最新消息端。
  static bool isAtLatest(ScrollMetrics metrics, {bool reverse = true}) {
    final latest = reverse ? metrics.minScrollExtent : metrics.maxScrollExtent;
    return (metrics.pixels - latest).abs() <= latestThreshold;
  }

  /// 新内容到达且用户离开最新位置时，才显示回到底部入口。
  static bool shouldShowJumpToLatest({
    required bool following,
    required bool hasNewOutput,
  }) => !following && hasNewOutput;

  /// 只处理用户主动滚动，避免程序化滚动反过来取消跟随状态。
  static bool isUserScroll(ScrollNotification notification) =>
      notification.depth == 0 && notification is UserScrollNotification;
}

/// 档位的中文名；协议词不直接给人看。
String assistantReasoningLabel(ReasoningEffort effort) => switch (effort) {
  ReasoningEffort.off => '不思考',
  ReasoningEffort.minimal => '最少',
  ReasoningEffort.low => '低',
  ReasoningEffort.medium => '中',
  ReasoningEffort.high => '高',
  ReasoningEffort.xhigh => '极高',
  ReasoningEffort.max => '最高',
};

/// 档位说明；实际是否生效仍由供应商决定。
String assistantReasoningDescription(ReasoningEffort effort) =>
    switch (effort) {
      ReasoningEffort.off => '不思考，直接回答。',
      ReasoningEffort.minimal => '几乎不思考，响应最快。',
      ReasoningEffort.low => '少量思考，响应更快。',
      ReasoningEffort.medium => '适度思考，兼顾速度与深度。',
      ReasoningEffort.high => '较深入思考，耗时更长。',
      ReasoningEffort.xhigh => '非常深入地思考，耗时明显更长。',
      ReasoningEffort.max => '尽可能多思考，仅部分服务支持。',
    };

/// 模型编辑页里可以选择提供的档位；「不思考」由单独的开关控制。
const assistantSelectableEfforts = [
  ReasoningEffort.minimal,
  ReasoningEffort.low,
  ReasoningEffort.medium,
  ReasoningEffort.high,
  ReasoningEffort.xhigh,
  ReasoningEffort.max,
];

/// 图表、流程图与块级公式共用的外框；标题可省略。
class AssistantBlockFrame extends StatelessWidget {
  const AssistantBlockFrame({super.key, this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final value?) ...[
            Text(value, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppMetrics.spaceSm),
          ],
          child,
        ],
      ),
    );
  }
}

/// 会话来源标签：侧栏与历史页共用，避免两处各写一份判断。
String assistantConversationContextLabel(AssistantConversationSummary value) =>
    value.nodeId != null
    ? '节点会话'
    : value.missionId != null
    ? '任务会话'
    : value.goalId != null
    ? '目标会话'
    : '通用会话';

/// 搜索匹配：标题与来源标签一起参与，避免命中看不见的内容。
bool assistantConversationMatches(
  AssistantConversationSummary value,
  String query,
) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return true;
  return '${value.title} ${value.folderName ?? ''} ${assistantConversationContextLabel(value)}'
      .toLowerCase()
      .contains(normalized);
}

/// 列表副标题用的时间：今天只显示时刻，更早补上日期。
String assistantConversationTimeLabel(AssistantConversationSummary value) {
  final local = value.updatedAt.toLocal();
  final today = DateUtils.dateOnly(DateTime.now());
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (DateUtils.dateOnly(local) == today) return time;
  final date = '${local.month}月${local.day}日';
  return '${local.year == today.year ? date : '${local.year}年$date'} $time';
}

/// 展示位置引用原消息和内容块，不拼接跨请求的思考，也不改写会话。
class AssistantTurnPart {
  const AssistantTurnPart(this.message, this.block, this.index);
  final AssistantMessage message;
  final ContentBlock block;
  final int index;
  String get key => '${message.id}:$index';
  bool get isReply => message.toolCalls.isEmpty && block is! ThinkingBlock;
}

List<AssistantTurnPart> assistantTurnParts(
  Iterable<AssistantMessage> messages,
) => [
  for (final message in messages)
    for (var index = 0; index < message.content.length; index++)
      AssistantTurnPart(message, message.content[index], index),
];

/// 连续的过程块才合并；不同请求和回答之间保持原始顺序。
class AssistantTurnSection {
  const AssistantTurnSection(this.key, this.process, this.parts);
  final String key;
  final bool process;
  final List<AssistantTurnPart> parts;
}

List<AssistantTurnSection> assistantTurnSections(
  AssistantMessage message,
  String requestKey,
) {
  final sections = <AssistantTurnSection>[];
  for (final part in assistantTurnParts([message])) {
    final process = !part.isReply;
    if (sections.isEmpty || sections.last.process != process) {
      sections.add(
        AssistantTurnSection(
          '$requestKey:section:${sections.length}',
          process,
          [],
        ),
      );
    }
    sections.last.parts.add(part);
  }
  return sections;
}
