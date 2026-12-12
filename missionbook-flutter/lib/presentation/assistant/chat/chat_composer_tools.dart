import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_interactive_surface.dart';
import '../../widgets/app_pill_button.dart';
import '../../widgets/app_search_field.dart';
import '../shared/assistant_reasoning_display.dart';

/// 模型浮层列表的轻量选项，按服务名分组展示。
typedef ChatModelOption = ({
  String profileId,
  String label,
  String? subtitle,
  String groupName,
});

/// 两种对话模式共用工具行。模型栏占据剩余空间，发送始终靠右。
class ChatComposerTools extends StatelessWidget {
  const ChatComposerTools({
    super.key,
    required this.leading,
    required this.model,
    required this.send,
  });

  final List<Widget> leading;
  final Widget model;
  final Widget send;

  /// 低于该窗口宽度时模型独占上一行：只有 320 档窄窗触发，390 及以上保持单行。
  static const _stackedWindowMaxWidth = 360.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const slot = AppMetrics.touchTargetMin;
      final leadingWidth = leading.length * slot;
      // 极窄窗口：模型独占上一行，工具与发送保持同一主行。
      if (MediaQuery.sizeOf(context).width < _stackedWindowMaxWidth) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: model,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Row(
              children: [
                ...leading,
                const Spacer(),
                send,
              ],
            ),
          ],
        );
      }
      // 先缩短模型标签。连图标都放不下时，左侧工具可以横向滚动。
      if (box.maxWidth < leadingWidth + 2 * slot) {
        return Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: leading),
              ),
            ),
            SizedBox(width: slot, child: model),
            send,
          ],
        );
      }
      return Row(
        children: [
          ...leading,
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: model,
            ),
          ),
          send,
        ],
      );
    },
  );
}

/// 模型与思考共用一个锚定浮层入口。滑动仅预览，松手后提交一次；模型直接在浮层列表切换。
class ChatModelControl extends StatefulWidget {
  const ChatModelControl({
    super.key,
    required this.modelName,
    required this.efforts,
    required this.current,
    required this.onSelect,
    this.onPickModel,
    this.modelOptions = const [],
    this.selectedProfileId,
    this.onSelectModel,
  });

  final String modelName;
  final List<ReasoningEffort> efforts;
  final ReasoningEffort? current;
  final ValueChanged<ReasoningEffort>? onSelect;

  /// 无可用模型列表时的兜底入口（例如跳转模型设置）。
  final VoidCallback? onPickModel;
  final List<ChatModelOption> modelOptions;
  final String? selectedProfileId;
  final ValueChanged<String>? onSelectModel;

  @override
  State<ChatModelControl> createState() => _ChatModelControlState();
}

class _ChatModelControlState extends State<ChatModelControl> {
  final _menu = MenuController();
  ReasoningEffort? _preview;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final choices = widget.efforts;
    final selected = choices.contains(widget.current) ? widget.current : null;
    final level = choices.contains(_preview) ? _preview : selected;
    final adjustable = choices.length > 1;
    final hasModelList =
        widget.modelOptions.isNotEmpty && widget.onSelectModel != null;
    final canOpenPopover =
        hasModelList || (adjustable && widget.onSelect != null);
    final enabled = canOpenPopover || widget.onPickModel != null;
    final caption = [
      widget.modelName,
      if (adjustable)
        selected == null ? '默认' : assistantReasoningLabel(selected),
    ].join(' · ');
    final colors = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final text = Theme.of(context).textTheme;
    final showSearch = widget.modelOptions.length > 6;
    final normalized = _query.toLowerCase();
    final groupedModels = <String, List<ChatModelOption>>{};
    if (hasModelList) {
      for (final option in widget.modelOptions) {
        if (normalized.isNotEmpty) {
          final hit =
              option.label.toLowerCase().contains(normalized) ||
              (option.subtitle?.toLowerCase().contains(normalized) ?? false) ||
              option.groupName.toLowerCase().contains(normalized);
          if (!hit) continue;
        }
        groupedModels.putIfAbsent(option.groupName, () => []).add(option);
      }
    }
    final groups = groupedModels.entries.toList(growable: false);

    return MenuAnchor(
      controller: _menu,
      consumeOutsideTap: true,
      onClose: () {
        if (mounted && (_preview != null || _query.isNotEmpty)) {
          setState(() {
            _preview = null;
            _query = '';
          });
        }
      },
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(appColors.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(4),
        shadowColor: WidgetStatePropertyAll(appColors.shadow),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceMd,
            vertical: AppMetrics.spaceMd,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            side: BorderSide(color: appColors.hairline),
          ),
        ),
      ),
      menuChildren: [
        SizedBox(
          width: hasModelList ? 280 : 224,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (adjustable) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceXs,
                  ),
                  child: Row(
                    children: [
                      Text(
                        '思考强度',
                        style: text.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        level == null ? '默认' : assistantReasoningLabel(level),
                        style: text.labelLarge,
                      ),
                    ],
                  ),
                ),
                Semantics(
                  label: '思考程度',
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 16,
                      activeTrackColor: colors.primary,
                      inactiveTrackColor: colors.outlineVariant,
                      thumbColor: colors.primary,
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 13,
                      ),
                      activeTickMarkColor: colors.onPrimary.withValues(
                        alpha: .5,
                      ),
                      inactiveTickMarkColor: colors.onSurfaceVariant.withValues(
                        alpha: .45,
                      ),
                      trackShape: const RoundedRectSliderTrackShape(),
                      thumbShape: _EffortThumb(fill: colors.onPrimary),
                      tickMarkShape: const RoundSliderTickMarkShape(
                        tickMarkRadius: 1.5,
                      ),
                    ),
                    child: Slider(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      value: level == null
                          ? 0
                          : choices.indexOf(level).toDouble(),
                      max: (choices.length - 1).toDouble(),
                      divisions: choices.length - 1,
                      semanticFormatterCallback: (v) =>
                          assistantReasoningLabel(choices[v.round()]),
                      onChanged: widget.onSelect == null
                          ? null
                          : (v) =>
                                setState(() => _preview = choices[v.round()]),
                      onChangeEnd: widget.onSelect == null
                          ? null
                          : (v) {
                              final next = choices[v.round()];
                              _menu.close();
                              if (next != selected) widget.onSelect!(next);
                            },
                    ),
                  ),
                ),
              ],
              if (adjustable && hasModelList)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
                  child: Divider(height: 1),
                ),
              if (hasModelList) ...[
                if (showSearch) ...[
                  AppSearchField(
                    hintText: '搜索模型',
                    onChanged: (value) => setState(() => _query = value.trim()),
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: groups.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppMetrics.spaceLg,
                          ),
                          child: Text(
                            '没有匹配的模型',
                            textAlign: TextAlign.center,
                            style: text.bodySmall?.copyWith(
                              color: appColors.textSecondary,
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          primary: false,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < groups.length; i++) ...[
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    10,
                                    i == 0 ? 2 : 10,
                                    10,
                                    4,
                                  ),
                                  child: Text(
                                    groups[i].key,
                                    style: text.bodySmall?.copyWith(
                                      color: appColors.textSecondary,
                                    ),
                                  ),
                                ),
                                for (final option in groups[i].value)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 2),
                                    child: AppInteractiveSurface(
                                      selected:
                                          option.profileId ==
                                          widget.selectedProfileId,
                                      borderRadius: 10,
                                      minHeight: 40,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      semanticsLabel: option.label,
                                      onTap: () {
                                        _menu.close();
                                        widget.onSelectModel!(option.profileId);
                                      },
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  option.label,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: text.bodyMedium,
                                                ),
                                                if (option.subtitle != null)
                                                  Text(
                                                    option.subtitle!,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: text.bodySmall
                                                        ?.copyWith(
                                                          color: appColors
                                                              .textSecondary,
                                                        ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (option.profileId ==
                                              widget.selectedProfileId) ...[
                                            const SizedBox(
                                              width: AppMetrics.spaceSm,
                                            ),
                                            Icon(
                                              Icons.check_rounded,
                                              size: AppMetrics.iconSm,
                                              color: appColors.primary,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ],
          ),
        ),
      ],
      builder: (context, menu, _) => LayoutBuilder(
        builder: (context, box) {
          final scaler = MediaQuery.textScalerOf(context);
          final iconOnly = box.maxWidth < scaler.scale(54) + 16;
          final compact = box.maxWidth < scaler.scale(126) + 16;
          final shortLabel = !adjustable || selected == null
              ? '模型'
              : box.maxWidth >= scaler.scale(76) + 26
              ? '模型 · ${assistantReasoningLabel(selected)}'
              : assistantReasoningLabel(selected);
          return Tooltip(
            message: adjustable ? '模型与思考程度' : '选择模型',
            child: Semantics(
              label: compact ? caption : null,
              child: AppPillButton(
                onPressed: !enabled
                    ? null
                    : !canOpenPopover
                    ? widget.onPickModel
                    : () {
                        if (menu.isOpen) {
                          menu.close();
                        } else {
                          menu.open();
                        }
                      },
                background: colors.surfaceContainerHigh,
                foreground: colors.onSurfaceVariant,
                hitPadding: EdgeInsets.symmetric(
                  horizontal: iconOnly ? 0 : AppMetrics.spaceSm,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: iconOnly ? 6 : 8,
                    vertical: 4,
                  ),
                  child: iconOnly
                      ? const Icon(Icons.tune_rounded, size: AppMetrics.iconSm)
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                compact ? shortLabel : caption,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (enabled)
                              const Icon(Icons.expand_more, size: 14),
                          ],
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 主色描边让滑块在空轨道和已填充轨道上都清晰可见。
class _EffortThumb extends RoundSliderThumbShape {
  const _EffortThumb({required this.fill}) : super(enabledThumbRadius: 10);

  final Color fill;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(
      center,
      enabledThumbRadius,
      Paint()
        ..color = Color.lerp(
          sliderTheme.disabledThumbColor,
          sliderTheme.thumbColor,
          enableAnimation.value,
        )!,
    );
    canvas.drawCircle(center, enabledThumbRadius - 2, Paint()..color = fill);
  }
}

class ChatSendButton extends StatelessWidget {
  const ChatSendButton({
    super.key,
    required this.buttonKey,
    required this.surfaceKey,
    required this.running,
    required this.onPressed,
  });
  final Key buttonKey;
  final Key surfaceKey;
  final bool running;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final Color surfaceColor;
    final Color iconColor;
    if (running) {
      // 生成中：原位浅绿圆面配深绿停止图标，读屏仍只报“停止本轮”。
      surfaceColor = context.appColors.primarySoft;
      iconColor = context.appColors.primary;
    } else if (onPressed != null) {
      surfaceColor = context.appColors.primary;
      iconColor = context.appColors.onPrimary;
    } else {
      // 空输入或不可发：浅中性底配次级文字色，不冒充可发送。
      surfaceColor = context.appColors.surfaceMuted;
      iconColor = context.appColors.textSecondary;
    }
    return SizedBox.square(
      dimension: AppMetrics.touchTargetMin,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 圆面不参与命中和读屏，触控全部交给 48dp 的按钮。
          IgnorePointer(
            child: SizedBox.square(
              dimension: 36,
              child: DecoratedBox(
                key: surfaceKey,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
          IconButton(
            key: buttonKey,
            tooltip: running ? '停止本轮' : '发送',
            onPressed: onPressed,
            style: IconButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size.square(AppMetrics.touchTargetMin),
              maximumSize: const Size.square(AppMetrics.touchTargetMin),
              backgroundColor: Colors.transparent,
              // 森林绿圆面上用主色内容色提供按压/焦点反馈；浅色状态沿用
              // 全局主题的浅绿反馈，不新增或覆盖全局 IconButton 主题。
              overlayColor: onPressed != null && !running
                  ? context.appColors.onPrimary
                  : null,
              shape: const CircleBorder(),
            ),
            icon: Icon(
              running ? Icons.stop_rounded : Icons.arrow_upward_rounded,
              size: AppMetrics.iconMd,
              color: iconColor,
            ),
          ),
        ],
      ),
    );
  }
}
