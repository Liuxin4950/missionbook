import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_provider_catalog.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_common_widgets.dart';

/// 模型协议的统一展示名，与开发模式 DSH `llm-pi-ai` 保持一致。
String assistantProtocolLabel(ModelProtocol protocol) => switch (protocol) {
  ModelProtocol.chatCompletions => 'OpenAI Chat Completions',
  ModelProtocol.responses => 'OpenAI Responses',
  ModelProtocol.messages => 'Anthropic Messages',
};

/// 用于列表副标题、分组标签和徽章的简短协议名。
String assistantProtocolShortLabel(ModelProtocol protocol) => switch (protocol) {
  ModelProtocol.chatCompletions => 'Chat Completions',
  ModelProtocol.responses => 'Responses',
  ModelProtocol.messages => 'Anthropic Messages',
};

/// 协议对应的服务地址示例。
String assistantProtocolBaseUrlHint(ModelProtocol protocol) =>
    switch (protocol) {
      ModelProtocol.chatCompletions => 'https://api.openai.com/v1',
      ModelProtocol.responses => 'https://api.openai.com/v1',
      ModelProtocol.messages => 'https://api.anthropic.com',
    };

/// 协议对应的端点说明，提示实际调用路径与开发模式映射方式。
String assistantProtocolDescription(ModelProtocol protocol) =>
    switch (protocol) {
      ModelProtocol.chatCompletions =>
        '兼容 /v1/chat/completions；同步到开发模式时映射为 openai-completions',
      ModelProtocol.responses =>
        '兼容 /v1/responses；同步到开发模式时映射为 openai-responses',
      ModelProtocol.messages =>
        '兼容 /v1/messages；同步到开发模式时映射为 anthropic-messages',
    };

/// 统一的容量缩写（K/M），用于模型卡片、选择器和发现弹层。
String assistantFormatTokens(int tokens) {
  if (tokens >= 1000000 && tokens % 1000000 == 0) {
    return '${tokens ~/ 1000000}M';
  }
  if (tokens >= 1048576 && tokens % 1048576 == 0) {
    return '${tokens ~/ 1048576}M';
  }
  if (tokens >= 1024 && tokens % 1024 == 0) {
    return '${tokens ~/ 1024}K';
  }
  if (tokens >= 1000 && tokens % 1000 == 0) {
    return '${tokens ~/ 1000}K';
  }
  return '$tokens';
}

enum AssistantChipTone { neutral, highlight, warning, error }

/// 统一的能力与状态标签，全部使用语义令牌。
class AssistantCapabilityChip extends StatelessWidget {
  const AssistantCapabilityChip({
    super.key,
    required this.label,
    this.icon,
    this.tone = AssistantChipTone.neutral,
  });

  final String label;
  final IconData? icon;
  final AssistantChipTone tone;

  @override
  Widget build(BuildContext context) {
    final palette = context.appColors;
    final (background, foreground) = switch (tone) {
      AssistantChipTone.highlight => (palette.primarySoft, palette.primary),
      AssistantChipTone.warning => (palette.warningSoft, palette.warning),
      AssistantChipTone.error => (palette.errorSoft, palette.error),
      AssistantChipTone.neutral => (palette.surfaceMuted, palette.textSecondary),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: 3,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: AppMetrics.iconXs, color: foreground),
              const SizedBox(width: AppMetrics.spaceXs),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单个模型的能力摘要芯片组：输入类型、上下文/输出额度、思考档位与状态。
class AssistantModelCapabilityChips extends StatelessWidget {
  const AssistantModelCapabilityChips({super.key, required this.model});

  final ProviderModel model;

  @override
  Widget build(BuildContext context) {
    final efforts = model.offeredEfforts;
    return Wrap(
      spacing: AppMetrics.spaceXs,
      runSpacing: AppMetrics.spaceXs,
      children: [
        if (model.archived)
          const AssistantCapabilityChip(
            label: '已停用',
            tone: AssistantChipTone.warning,
          ),
        AssistantCapabilityChip(
          icon: model.supportsImages
              ? Icons.image_outlined
              : Icons.text_fields_rounded,
          label: model.supportsImages ? '文本 · 图片' : '仅文本',
          tone: model.supportsImages
              ? AssistantChipTone.highlight
              : AssistantChipTone.neutral,
        ),
        AssistantCapabilityChip(
          icon: Icons.data_usage_rounded,
          label:
              '${assistantFormatTokens(model.contextWindowTokens)} / ${assistantFormatTokens(model.maxOutputTokens)}',
        ),
        AssistantCapabilityChip(
          icon: Icons.psychology_outlined,
          label: efforts.isEmpty ? '不思考' : '思考 · ${efforts.length}档',
        ),
        if (model.temperature != null)
          AssistantCapabilityChip(label: '温度 ${model.temperature}'),
      ],
    );
  }
}

/// 对齐 DSH `ModelInputTypes` 的输入类型声明控件：文本始终保留，图片按模型能力开关。
class AssistantModelInputTypesField extends StatelessWidget {
  const AssistantModelInputTypesField({
    super.key,
    required this.supportsImages,
    required this.onChanged,
  });

  final bool supportsImages;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '输入类型',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        Text(
          '同时作用于规划助手与开发模式；未勾选「图片」时会在发送前拦截图片输入。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.textSecondary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Wrap(
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceSm,
          children: [
            AppInteractiveSurface(
              key: const Key('assistant-model-input-text'),
              selected: true,
              enabled: false,
              borderRadius: AppMetrics.radiusMd,
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_box_rounded,
                    size: AppMetrics.iconMd,
                    color: colors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  const Text('文本'),
                ],
              ),
            ),
            AppInteractiveSurface(
              key: const Key('assistant-model-input-image'),
              selected: supportsImages,
              onTap: () => onChanged(!supportsImages),
              borderRadius: AppMetrics.radiusMd,
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    supportsImages
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: AppMetrics.iconMd,
                    color: supportsImages
                        ? colors.primary
                        : colors.textSecondary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  const Text('图片'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
