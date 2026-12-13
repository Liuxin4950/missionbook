import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_ports.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/proactive_inbox.dart';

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

/// 按角色选择显示书祺头像或线性图标，尺寸由所在控件决定。
class AssistantPersonaAvatar extends StatefulWidget {
  const AssistantPersonaAvatar({
    super.key,
    required this.avatar,
    required this.size,
    this.color,
    this.customAvatarBase64,
  });

  final AssistantAvatar avatar;
  final double size;
  final Color? color;
  final String? customAvatarBase64;

  @override
  State<AssistantPersonaAvatar> createState() => _AssistantPersonaAvatarState();
}

class _AssistantPersonaAvatarState extends State<AssistantPersonaAvatar> {
  MemoryImage? _customImage;

  @override
  void initState() {
    super.initState();
    _readImage();
  }

  @override
  void didUpdateWidget(AssistantPersonaAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customAvatarBase64 != widget.customAvatarBase64) _readImage();
  }

  void _readImage() {
    final value = widget.customAvatarBase64;
    try {
      _customImage = value == null ? null : MemoryImage(base64Decode(value));
    } on FormatException {
      _customImage = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_customImage case final image?) {
      return ClipOval(
        child: Image(
          image: image,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => _builtInAvatar(context),
        ),
      );
    }
    return _builtInAvatar(context);
  }

  Widget _builtInAvatar(BuildContext context) {
    if (widget.avatar == AssistantAvatar.spark) {
      return ClipOval(
        child: Image.asset(
          'assets/branding/shuqi-avatar.png',
          width: widget.size,
          height: widget.size,
          fit: BoxFit.contain,
          cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context))
              .ceil(),
          excludeFromSemantics: true,
        ),
      );
    }
    return Icon(
      widget.avatar == AssistantAvatar.book
          ? Icons.menu_book_outlined
          : Icons.explore_outlined,
      size: widget.size,
      color: widget.color,
    );
  }
}

/// 主动待办条目的统一展示；空列表不占位，由各入口决定放置位置。
class AssistantProactiveHintPanel extends StatelessWidget {
  const AssistantProactiveHintPanel({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onQuickReply,
    required this.onDismiss,
    this.onApply,
    this.maxItems = 2,
  });

  final List<ProactiveInboxItem> items;
  final void Function(ProactiveInboxItem item) onOpen;
  final void Function(ProactiveInboxItem item, String reply) onQuickReply;
  final void Function(String id) onDismiss;
  final void Function(ProactiveInboxItem item)? onApply;
  final int maxItems;

  static String fallbackText(ProactiveInboxKind kind) => switch (kind) {
    ProactiveInboxKind.review => '任务复盘已完成，查看复盘与下一步建议',
    ProactiveInboxKind.recover => '上次记录信息不足，查看如何补全',
    ProactiveInboxKind.plan => '有新的计划建议，查看并确认',
  };

  @override
  Widget build(BuildContext context) {
    // failed 由任务复盘区展示错误与重试，不进入普通卡片。
    final visible = [
      for (final item in items)
        if (item.status == ProactiveInboxStatus.ready ||
            item.status == ProactiveInboxStatus.seen)
          item,
    ];
    if (visible.isEmpty) return const SizedBox.shrink();
    final shown = visible.take(maxItems).toList();
    final textStyle = Theme.of(context).textTheme.bodySmall;
    return Material(
      color: context.appColors.accentSoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceSm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < shown.length; index++) ...[
              if (index > 0) const Divider(height: AppMetrics.spaceLg),
              _buildItem(context, shown[index], textStyle),
            ],
          ],
        ),
      ),
    );
  }

  static bool hasPendingDraft(ProactiveInboxItem item) {
    final raw = item.draftPlanJson?.trim() ?? '';
    if (raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded['autoApplied'] != true;
    } catch (_) {
      return false;
    }
  }

  Widget _buildItem(
    BuildContext context,
    ProactiveInboxItem item,
    TextStyle? textStyle,
  ) {
    final question = item.question?.trim() ?? '';
    final replies = item.quickReplies;
    final canApply = onApply != null && hasPendingDraft(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          question.isEmpty ? fallbackText(item.kind) : question,
          style: textStyle,
        ),
        if (replies.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              children: [
                for (final reply in replies)
                  ActionChip(
                    key: Key('proactive-reply-${item.id}-$reply'),
                    label: Text(reply),
                    onPressed: () => onQuickReply(item, reply),
                  ),
              ],
            ),
          ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppMetrics.spaceXs,
          runSpacing: AppMetrics.spaceXs,
          children: [
            if (canApply)
              FilledButton.tonal(
                key: Key('proactive-apply-${item.id}'),
                onPressed: () => onApply!(item),
                child: const Text('一键应用'),
              ),
            TextButton(
              key: Key('proactive-open-${item.id}'),
              onPressed: () => onOpen(item),
              child: Text(canApply ? '微调' : '查看'),
            ),
            TextButton(
              key: Key('proactive-dismiss-${item.id}'),
              onPressed: () => onDismiss(item.id),
              child: const Text('忽略'),
            ),
          ],
        ),
      ],
    );
  }
}

/// 浮层与对话输入共用的真实录音状态，不以装饰波形模拟音量。
class AssistantVoiceStatus extends StatelessWidget {
  const AssistantVoiceStatus({super.key, required this.voice, this.onCancel});
  final AssistantVoiceController voice;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final pending = voice.busy;
    final recording = voice.listening;
    final title = voice.starting
        ? '正在准备麦克风'
        : voice.stopping
        ? '正在识别语音'
        : pending
        ? '正在取消'
        : recording
        ? '正在录音'
        : voice.error != null
        ? '语音未完成'
        : voice.text.trim().isNotEmpty
        ? '检查文字后发送'
        : '可以开始说话';
    final elapsed =
        '${voice.elapsedSeconds ~/ 60}:${(voice.elapsedSeconds % 60).toString().padLeft(2, '0')}';
    return Semantics(
      liveRegion: !recording,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceSm,
        ),
        decoration: BoxDecoration(
          color: voice.error == null
              ? context.appColors.primarySoft
              : Theme.of(context).colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        child: Row(
          children: [
            if (pending)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                voice.error != null
                    ? Icons.info_outline
                    : recording
                    ? Icons.mic_rounded
                    : Icons.check_circle_outline,
                size: AppMetrics.iconMd,
                color: voice.error == null
                    ? context.appColors.primary
                    : context.appColors.error,
              ),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
            ),
            if (recording)
              Text(
                elapsed,
                key: const Key('assistant-recording-time'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            if (onCancel != null)
              IconButton(
                tooltip: '取消本次语音',
                onPressed: onCancel,
                icon: const Icon(Icons.close_rounded, size: AppMetrics.iconSm),
              ),
          ],
        ),
      ),
    );
  }
}

/// 转写完成后可原位修正；识别过程不弹出键盘。
class AssistantVoiceDraft extends StatefulWidget {
  const AssistantVoiceDraft({super.key, required this.voice});
  final AssistantVoiceController voice;
  @override
  State<AssistantVoiceDraft> createState() => _AssistantVoiceDraftState();
}

class _AssistantVoiceDraftState extends State<AssistantVoiceDraft> {
  late final _text = TextEditingController(text: widget.voice.text);
  @override
  void didUpdateWidget(AssistantVoiceDraft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_text.text != widget.voice.text) {
      _text.value = TextEditingValue(
        text: widget.voice.text,
        selection: TextSelection.collapsed(offset: widget.voice.text.length),
      );
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('assistant-voice-transcript'),
    controller: _text,
    readOnly: widget.voice.listening || widget.voice.busy,
    minLines: 2,
    maxLines: 5,
    onChanged: widget.voice.editText,
    decoration: const InputDecoration(
      labelText: '识别文字',
      hintText: '可以修改后再发送',
      contentPadding: EdgeInsets.all(AppMetrics.spaceMd),
    ),
  );
}
