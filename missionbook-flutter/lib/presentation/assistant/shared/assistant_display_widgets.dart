import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../../../application/assistant/assistant_ports.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../../domain/rules/interaction_rules.dart';
import 'assistant_interaction_card.dart';

/// 聊天列表共享阅读位置。每帧最多执行一次定位，用户离开末尾后暂停跟随。
class AssistantOutputScroll extends ScrollController {
  AssistantOutputScroll(
    this.onChanged, {
    this.reverse = false,
    this.threshold = 24,
  }) : super(keepScrollOffset: false);

  final VoidCallback onChanged;
  final bool reverse;
  final double threshold;
  final _positions =
      <String?, ({double offset, bool unread, String? version})>{};
  String? _key;
  String? _version;
  bool _following = true;
  bool _towardLatest = false;
  bool _unread = false;
  bool _scheduled = false;
  bool _disposed = false;
  double? _restore;
  bool get showJump => !_following && _unread;

  double _latest(ScrollMetrics m) =>
      reverse ? m.minScrollExtent : m.maxScrollExtent;
  bool _atLatest(ScrollMetrics m) => (m.pixels - _latest(m)).abs() <= threshold;

  void reset() {
    _positions.clear();
    _key = _version = null;
    _following = true;
    _towardLatest = false;
    _unread = false;
    _restore = null;
  }

  void select(String? key, {String? version}) {
    if (_following) {
      _positions.remove(_key);
    } else {
      _positions[_key] = (
        offset:
            _restore ?? (hasClients ? offset : _positions[_key]?.offset ?? 0),
        unread: _unread,
        version: _version,
      );
    }
    _key = key;
    _version = version;
    final saved = _positions[key];
    _following = saved == null;
    _towardLatest = false;
    _unread = saved != null && (saved.unread || saved.version != version);
    _restore = saved?.offset;
    restore();
  }

  @override
  void detach(ScrollPosition position) {
    if (!_following && _restore == null && position.hasPixels) {
      _positions[_key] = (
        offset: position.pixels,
        unread: _unread,
        version: _version,
      );
    }
    super.detach(position);
  }

  void restore() {
    if (!_following) _restore ??= _positions[_key]?.offset;
    _schedule();
  }

  void output({bool changed = true, String? version}) {
    if (version != null) {
      changed = version != _version;
      _version = version;
    }
    if (_following) {
      _schedule();
    } else if (changed && !_unread) {
      _unread = true;
      onChanged();
    }
  }

  bool userScrolled(UserScrollNotification event) {
    if (event.depth != 0) return false;
    final visible = showJump;
    _restore = null;
    if (event.direction != ScrollDirection.idle) {
      // forward 表示偏移减小。普通列表向历史滚动时必须先暂停定位，
      // 回到末尾也只在手势结束后恢复，避免流式输出打断拖动。
      _towardLatest = reverse
          ? event.direction == ScrollDirection.forward
          : event.direction == ScrollDirection.reverse;
      _following = false;
    } else {
      _following = _towardLatest && _atLatest(event.metrics);
    }
    if (_following) {
      _unread = false;
      _positions.remove(_key);
    } else {
      _positions[_key] = (
        offset: event.metrics.pixels,
        unread: _unread,
        version: _version,
      );
    }
    if (visible != showJump) onChanged();
    return false;
  }

  void expansionChanged(bool expanded) {
    if (expanded) {
      _following = false;
      _towardLatest = false;
      _restore = null;
      return;
    }
    final key = _key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && key == _key && hasClients && _atLatest(position)) {
        follow();
      }
    });
  }

  void follow({BuildContext? animateIn}) {
    final visible = showJump;
    _following = true;
    _towardLatest = false;
    _unread = false;
    _restore = null;
    _positions.remove(_key);
    if (visible) onChanged();
    _schedule(animateIn);
  }

  void _schedule([BuildContext? animateIn]) {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed || !hasClients || (!_following && _restore == null)) return;
      final p = position;
      final target = _following
          ? _latest(p)
          : _restore!.clamp(p.minScrollExtent, p.maxScrollExtent).toDouble();
      _restore = null;
      if ((p.pixels - target).abs() < 0.5) return;
      if (animateIn != null &&
          animateIn.mounted &&
          _following &&
          !MediaQuery.disableAnimationsOf(animateIn)) {
        final duration = AppMotion.resolve(animateIn, AppMotion.quick);
        if (duration == Duration.zero) {
          p.jumpTo(target);
        } else {
          p.animateTo(
            target,
            duration: duration,
            curve: AppMotion.curveOf(animateIn),
          );
        }
      } else {
        p.jumpTo(target);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

String assistantReasoningLabel(ReasoningEffort effort) => switch (effort) {
  ReasoningEffort.off => '不思考',
  ReasoningEffort.minimal => '最少',
  ReasoningEffort.low => '低',
  ReasoningEffort.medium => '中',
  ReasoningEffort.high => '高',
  ReasoningEffort.xhigh => '极高',
  ReasoningEffort.max => '最高',
};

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

const assistantSelectableEfforts = [
  ReasoningEffort.minimal,
  ReasoningEffort.low,
  ReasoningEffort.medium,
  ReasoningEffort.high,
  ReasoningEffort.xhigh,
  ReasoningEffort.max,
];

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

String assistantConversationContextLabel(AssistantConversationSummary value) =>
    value.nodeId != null
    ? '节点会话'
    : value.missionId != null
    ? '任务会话'
    : value.goalId != null
    ? '目标会话'
    : '通用会话';

bool assistantConversationMatches(
  AssistantConversationSummary value,
  String query,
) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) {
    return true;
  }
  return '${value.title} ${value.folderName ?? ''} ${assistantConversationContextLabel(value)}'
      .toLowerCase()
      .contains(normalized);
}

String assistantConversationTimeLabel(AssistantConversationSummary value) {
  final local = value.updatedAt.toLocal();
  final today = DateUtils.dateOnly(DateTime.now());
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (DateUtils.dateOnly(local) == today) {
    return time;
  }
  final date = '${local.month}月${local.day}日';
  return '${local.year == today.year ? date : '${local.year}年$date'} $time';
}

class AssistantTurnSection {
  const AssistantTurnSection(this.key, this.process, this.parts);
  final String key;
  final bool process;
  final List<ContentBlock> parts;
}

List<AssistantTurnSection> assistantTurnSections(
  AssistantMessage message,
  String requestKey,
) {
  final sections = <AssistantTurnSection>[];
  for (var index = 0; index < message.content.length; index++) {
    final block = message.content[index];
    final process = message.toolCalls.isNotEmpty || block is ThinkingBlock;
    if (sections.isEmpty || sections.last.process != process) {
      sections.add(
        AssistantTurnSection(
          '$requestKey:section:${sections.length}',
          process,
          [],
        ),
      );
    }
    sections.last.parts.add(block);
  }
  return sections;
}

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
    if (oldWidget.customAvatarBase64 != widget.customAvatarBase64) {
      _readImage();
    }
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
    final visible = [
      for (final item in items)
        if (item.status == ProactiveInboxStatus.ready ||
            item.status == ProactiveInboxStatus.seen)
          item,
    ];
    if (visible.isEmpty) {
      return const SizedBox.shrink();
    }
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

  Widget _buildItem(
    BuildContext context,
    ProactiveInboxItem item,
    TextStyle? textStyle,
  ) {
    final question = item.question?.trim() ?? '';
    final canApply = onApply != null && item.hasPendingDraft;
    final request = proactiveInteractionRequest(item);
    final quickOptions = [
      for (final option in request.options)
        if (option.id != 'apply') option,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          question.isEmpty ? fallbackText(item.kind) : question,
          style: textStyle,
        ),
        if (quickOptions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: AssistantInteractionOptions(
              options: quickOptions,
              enabled: true,
              keyFor: (option) =>
                  Key('proactive-reply-${item.id}-${option.label}'),
              onSelected: (option) => onQuickReply(item, option.label),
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

/// 语音阶段在应用内与悬浮窗共用的文案。
String assistantVoicePhaseTitle(AssistantVoicePhase phase) => switch (phase) {
  AssistantVoicePhase.starting => '正在准备麦克风',
  AssistantVoicePhase.transcribing => '正在识别语音',
  AssistantVoicePhase.cancelling => '正在取消',
  AssistantVoicePhase.listening => '正在录音',
  AssistantVoicePhase.idle => '',
};

/// 录音计时的统一 m:ss 格式。
String assistantVoiceElapsedLabel(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  return '${safe ~/ 60}:${(safe % 60).toString().padLeft(2, '0')}';
}

/// 解析原生悬浮通道收到的阶段名；未知值不作为有效阶段。
AssistantVoicePhase? assistantVoicePhaseFromWire(Object? value) =>
    value is String ? AssistantVoicePhase.values.asNameMap()[value] : null;

class AssistantVoiceStatus extends StatelessWidget {
  const AssistantVoiceStatus({
    super.key,
    required this.voice,
    this.onCancel,
    this.draft,
  });
  final AssistantVoiceController voice;
  final VoidCallback? onCancel;
  final String? draft;

  @override
  Widget build(BuildContext context) {
    final phase = voice.phase;
    final pending = switch (phase) {
      AssistantVoicePhase.starting ||
      AssistantVoicePhase.transcribing ||
      AssistantVoicePhase.cancelling => true,
      _ => false,
    };
    final recording = phase == AssistantVoicePhase.listening;
    final title = switch (phase) {
      AssistantVoicePhase.idle =>
        voice.error != null
            ? '语音未完成'
            : voice.text.trim().isNotEmpty
            ? '检查文字后发送'
            : '可以开始说话',
      _ => assistantVoicePhaseTitle(phase),
    };
    final elapsed = assistantVoiceElapsedLabel(voice.elapsedSeconds);
    return Semantics(
      label: title,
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (draft?.trim().isNotEmpty == true)
                    Text(draft!, style: Theme.of(context).textTheme.bodyMedium),
                  Text(title, style: Theme.of(context).textTheme.labelMedium),
                ],
              ),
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

/// 录音中的取消/完成动作条：普通与开发输入区共用同一尺寸、圆角、间距与主次层级。
class AssistantVoiceActions extends StatelessWidget {
  const AssistantVoiceActions({
    super.key,
    required this.onCancel,
    required this.onFinish,
    this.cancelKey,
    this.finishKey,
  });

  final VoidCallback? onCancel;
  final VoidCallback? onFinish;
  final Key? cancelKey;
  final Key? finishKey;

  ButtonStyle _actionStyle(BuildContext context) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd),
    ),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelLarge),
    iconSize: const WidgetStatePropertyAll(AppMetrics.iconSm),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final style = _actionStyle(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Tooltip(
            message: '取消本次语音',
            child: TextButton.icon(
              key: cancelKey,
              style: style,
              onPressed: onCancel,
              icon: const Icon(Icons.close_rounded),
              label: const Text('取消'),
            ),
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Tooltip(
            message: '结束录音并转文字',
            child: FilledButton.tonalIcon(
              key: finishKey,
              style: style,
              onPressed: onFinish,
              icon: const Icon(Icons.check_rounded),
              label: const Text('完成'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 语音错误与设置入口：两个输入区共用，保持文案、按钮和间距一致。
class AssistantVoiceErrorNotice extends StatelessWidget {
  const AssistantVoiceErrorNotice({
    super.key,
    required this.error,
    this.onOpenSettings,
    this.settingsKey,
  });

  final String error;
  final VoidCallback? onOpenSettings;
  final Key? settingsKey;

  @override
  Widget build(BuildContext context) {
    final opensDownload = error.contains('下载');
    return Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppMetrics.spaceSm,
        runSpacing: AppMetrics.spaceXs,
        children: [
          Text(error, style: TextStyle(color: context.appColors.error)),
          if (onOpenSettings != null)
            TextButton.icon(
              key: settingsKey,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceSm,
                ),
              ),
              onPressed: onOpenSettings,
              icon: Icon(
                opensDownload
                    ? Icons.download_outlined
                    : Icons.settings_voice_outlined,
                size: AppMetrics.iconSm,
              ),
              label: Text(opensDownload ? '去下载模型' : '语音设置'),
            ),
        ],
      ),
    );
  }
}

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
