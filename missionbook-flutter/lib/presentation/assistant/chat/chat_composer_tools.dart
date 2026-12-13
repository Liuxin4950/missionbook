import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/layout/ui_scale_scope.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_common_widgets.dart';
import '../shared/assistant_display_widgets.dart';

bool get isDesktopKeyboardPlatform =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

/// 两种对话模式共用的输入区外壳：统一边距、圆角、描边、阅读限宽与界⾯比例。
class ChatComposerSurface extends StatelessWidget {
  const ChatComposerSurface({
    super.key,
    this.outerKey,
    this.maxWidth,
    this.header,
    required this.child,
  });

  final Key? outerKey;
  final double? maxWidth;
  final Widget? header;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final factor = UiScaleScope.factorOf(context);
    final padding = AppLayout.assistantReadingPadding(context);
    Widget card = Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
        side: BorderSide(color: context.appColors.hairline),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppMetrics.spaceMd * factor,
          AppMetrics.spaceXs * factor,
          AppMetrics.spaceMd * factor,
          AppMetrics.spaceSm * factor,
        ),
        child: child,
      ),
    );
    if (header != null) {
      card = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header!,
          const SizedBox(height: AppMetrics.spaceSm),
          card,
        ],
      );
    }
    if (maxWidth != null) {
      card = Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth!),
          child: card,
        ),
      );
    }
    return Padding(
      key: outerKey,
      padding: EdgeInsets.fromLTRB(padding, 8, padding, 12),
      child: card,
    );
  }
}

/// 输入区工具行图标按钮的统一样式：48dp 触控、20dp 图标，对齐规划与开发模式。
ButtonStyle chatComposerToolStyle(BuildContext context) => IconButton.styleFrom(
  minimumSize: const Size.square(AppMetrics.touchTargetMin),
  iconSize: AppMetrics.iconMd,
  foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
  disabledForegroundColor: context.appColors.onDisabled,
);

EdgeInsets chatComposerInputPadding(BuildContext context) {
  final factor = UiScaleScope.factorOf(context);
  return EdgeInsets.symmetric(
    horizontal: AppMetrics.spaceXs * factor,
    vertical: AppMetrics.spaceMd * factor,
  );
}

int chatComposerMaxLines(BuildContext context) {
  final height =
      MediaQuery.sizeOf(context).height -
      MediaQuery.viewInsetsOf(context).bottom;
  if (height < AppLayout.compactHeight) return 1;
  return MediaQuery.textScalerOf(context).scale(1) >= 1.5 ? 2 : 5;
}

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
    this.trailing = const [],
  });

  final List<Widget> leading;
  final List<Widget> trailing;
  final Widget model;
  final Widget send;

  /// 低于该窗口宽度时模型独占上一行：只有 320 档窄窗触发，390 及以上保持单行。
  static const _stackedWindowMaxWidth = 360.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const slot = AppMetrics.touchTargetMin;
      final leadingWidth = (leading.length + trailing.length) * slot;
      // 极窄窗口：模型独占上一行，工具与发送保持同一主行。
      if (MediaQuery.sizeOf(context).width < _stackedWindowMaxWidth) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ...trailing,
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
            ...trailing,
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
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...trailing,
                  Flexible(child: model),
                ],
              ),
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
    this.menuController,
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
  final MenuController? menuController;

  @override
  State<ChatModelControl> createState() => _ChatModelControlState();
}

class _ChatModelControlState extends State<ChatModelControl> {
  late final MenuController _ownMenu = MenuController();
  MenuController get _menu => widget.menuController ?? _ownMenu;

  @override
  Widget build(BuildContext context) {
    final choices = widget.efforts;
    final selected = choices.contains(widget.current) ? widget.current : null;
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

    return RawMenuAnchor(
      controller: _menu,
      consumeOutsideTaps: true,
      overlayBuilder: (context, info) {
        final viewPadding = MediaQuery.viewPaddingOf(context);
        final viewInsets = MediaQuery.viewInsetsOf(context);
        final safeTop = viewPadding.top;
        final safeBottom = math.max(viewPadding.bottom, viewInsets.bottom);
        final availableAbove =
            info.anchorRect.top -
            safeTop -
            _AnchorAboveDelegate.margin -
            _AnchorAboveDelegate.gap;
        return CustomSingleChildLayout(
          delegate: _AnchorAboveDelegate(
            anchorRect: info.anchorRect,
            safeTop: safeTop,
            safeBottom: safeBottom,
          ),
          child: _ChatModelPopover(
            tapRegionGroupId: info.tapRegionGroupId,
            availableAbove: availableAbove,
            modelName: widget.modelName,
            efforts: choices,
            selectedEffort: selected,
            onSelectEffort: widget.onSelect,
            modelOptions: widget.modelOptions,
            selectedProfileId: widget.selectedProfileId,
            onSelectModel: widget.onSelectModel,
            onPickModel: widget.onPickModel,
            onClose: _menu.close,
          ),
        );
      },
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

/// 将浮层底边锁在触发按钮正上方并适配多端安全区与键盘，上方展开列表时下方滑杆卡片纹丝不动。
class _AnchorAboveDelegate extends SingleChildLayoutDelegate {
  const _AnchorAboveDelegate({
    required this.anchorRect,
    required this.safeTop,
    required this.safeBottom,
  });

  final Rect anchorRect;
  final double safeTop;
  final double safeBottom;

  static const margin = 12.0;
  static const gap = 6.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0.0, constraints.maxWidth - margin * 2),
          math.max(
            0.0,
            constraints.maxHeight - safeTop - safeBottom - margin * 2,
          ),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxDx = math.max(margin, size.width - childSize.width - margin);
    // 常规桌面/手机触发器靠右时右边缘对齐触发器；极窄屏模型独占行靠左时左边缘对齐触发器。
    final preferredDx = anchorRect.center.dx < size.width / 2
        ? anchorRect.left
        : anchorRect.right - childSize.width;
    final dx = preferredDx.clamp(margin, maxDx);

    final topBound = safeTop + margin;
    final bottomBound = math.max(topBound, size.height - safeBottom - margin);
    final aboveY = anchorRect.top - gap - childSize.height;
    final belowY = anchorRect.bottom + gap;
    final double dy;
    if (aboveY >= topBound) {
      dy = aboveY;
    } else if (belowY + childSize.height <= bottomBound) {
      dy = belowY;
    } else {
      final maxDy = math.max(topBound, bottomBound - childSize.height);
      dy = aboveY.clamp(topBound, maxDy);
    }
    return Offset(dx.toDouble(), dy.toDouble());
  }

  @override
  bool shouldRelayout(_AnchorAboveDelegate oldDelegate) =>
      oldDelegate.anchorRect != anchorRect ||
      oldDelegate.safeTop != safeTop ||
      oldDelegate.safeBottom != safeBottom;
}

/// 独立持有弹层内部展开态与搜索态，避免触发外层 MenuAnchor 重建动画造成闪退。
class _ChatModelPopover extends StatefulWidget {
  const _ChatModelPopover({
    required this.tapRegionGroupId,
    required this.availableAbove,
    required this.modelName,
    required this.efforts,
    required this.selectedEffort,
    required this.onSelectEffort,
    required this.modelOptions,
    required this.selectedProfileId,
    required this.onSelectModel,
    required this.onPickModel,
    required this.onClose,
  });

  final Object tapRegionGroupId;
  final double availableAbove;
  final String modelName;
  final List<ReasoningEffort> efforts;
  final ReasoningEffort? selectedEffort;
  final ValueChanged<ReasoningEffort>? onSelectEffort;
  final List<ChatModelOption> modelOptions;
  final String? selectedProfileId;
  final ValueChanged<String>? onSelectModel;
  final VoidCallback? onPickModel;
  final VoidCallback onClose;

  @override
  State<_ChatModelPopover> createState() => _ChatModelPopoverState();
}

class _ChatModelPopoverState extends State<_ChatModelPopover> {
  final _searchController = TextEditingController();
  ReasoningEffort? _preview;
  bool _showModels = false;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final choices = widget.efforts;
    final selected = widget.selectedEffort;
    final level = choices.contains(_preview) ? _preview : selected;
    final adjustable = choices.length > 1;
    final hasModelList =
        widget.modelOptions.isNotEmpty && widget.onSelectModel != null;
    final showModelList = hasModelList && (!adjustable || _showModels);
    final colors = Theme.of(context).colorScheme;
    final appColors = context.appColors;
    final text = Theme.of(context).textTheme;

    final normalized = _query.toLowerCase();
    final groupedModels = <String, List<ChatModelOption>>{};
    if (showModelList) {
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

    Widget surfaceCard({
      required Key key,
      required EdgeInsetsGeometry padding,
      required Widget child,
    }) => Material(
      key: key,
      color: appColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: appColors.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: appColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final desiredWidth = (256.0 * textScale.clamp(1.0, 1.25)).clamp(
      256.0,
      320.0,
    );

    return TapRegion(
      groupId: widget.tapRegionGroupId,
      consumeOutsideTaps: true,
      onTapOutside: (_) => widget.onClose(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 上下两张浮层卡片共用完全一致的宽度，左右边缘严格齐平，窄屏自动收敛。
          final popoverWidth = math.min(desiredWidth, constraints.maxWidth);
          final maxHeightBudget = math.min(
            widget.availableAbove > 0
                ? widget.availableAbove
                : constraints.maxHeight,
            constraints.maxHeight,
          );
          final reservedHeight = (adjustable ? 102.0 : 0.0) + 64.0;
          final listMaxHeight = (maxHeightBudget - reservedHeight).clamp(
            72.0,
            260.0,
          );
          return SizedBox(
            width: popoverWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showModelList)
                  surfaceCard(
                    key: const Key('chat-model-list-card'),
                    padding: const EdgeInsets.all(AppMetrics.spaceSm),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) =>
                                setState(() => _query = value.trim()),
                            style: text.bodyMedium,
                            decoration: InputDecoration(
                              isDense: true,
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 4,
                              ),
                              hintText: '搜索模型...',
                              hintStyle: text.bodyMedium?.copyWith(
                                color: appColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: listMaxHeight),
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (var i = 0; i < groups.length; i++) ...[
                                        Padding(
                                          padding: EdgeInsets.fromLTRB(
                                            10,
                                            i == 0 ? 4 : 12,
                                            10,
                                            4,
                                          ),
                                          child: Text(
                                            groups[i].key,
                                            style: text.bodySmall?.copyWith(
                                              color: appColors.textSecondary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        for (final option in groups[i].value)
                                          AppInteractiveSurface(
                                            selected: false,
                                            borderRadius: 10,
                                            minHeight: 36,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 7,
                                            ),
                                            semanticsLabel: option.label,
                                            onTap: () {
                                              widget.onClose();
                                              widget.onSelectModel!(
                                                option.profileId,
                                              );
                                            },
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    option.label,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: text.bodyMedium
                                                        ?.copyWith(
                                                          color: appColors
                                                              .textPrimary,
                                                        ),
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
                                                    color:
                                                        appColors.textPrimary,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                if (showModelList && adjustable) const SizedBox(height: 6),
                if (adjustable)
                  surfaceCard(
                    key: const Key('chat-reasoning-card'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceMd,
                      vertical: AppMetrics.spaceXs,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text(
                              '思考强度',
                              style: text.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  onPressed: hasModelList
                                      ? () => setState(() {
                                          _showModels = !_showModels;
                                          if (!_showModels) {
                                            _searchController.clear();
                                            _query = '';
                                          }
                                        })
                                      : widget.onPickModel == null
                                      ? null
                                      : () {
                                          widget.onClose();
                                          widget.onPickModel!();
                                        },
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(0, 32),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    backgroundColor: _showModels
                                        ? appColors.primarySoft
                                        : appColors.surfaceMuted,
                                    foregroundColor: _showModels
                                        ? appColors.primary
                                        : colors.onSurfaceVariant,
                                    textStyle: text.labelSmall,
                                    shape: const StadiumBorder(),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          widget.modelName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (hasModelList ||
                                          widget.onPickModel != null)
                                        Icon(
                                          _showModels
                                              ? Icons.expand_more
                                              : Icons.expand_less,
                                          size: 14,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            Text(
                              level == null
                                  ? '默认'
                                  : assistantReasoningLabel(level),
                              style: text.labelLarge,
                            ),
                          ],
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
                              inactiveTickMarkColor: colors.onSurfaceVariant
                                  .withValues(alpha: .45),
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
                              onChanged: widget.onSelectEffort == null
                                  ? null
                                  : (v) => setState(
                                      () => _preview = choices[v.round()],
                                    ),
                              onChangeEnd: widget.onSelectEffort == null
                                  ? null
                                  : (v) {
                                      final next = choices[v.round()];
                                      widget.onClose();
                                      if (next != selected) {
                                        widget.onSelectEffort!(next);
                                      }
                                    },
                            ),
                          ),
                        ),
                      ],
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
