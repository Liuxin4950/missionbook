import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/assistant_provider_catalog.dart'
    show ProviderCatalog;
import '../../../core/layout/app_layout.dart';
import '../../../core/layout/ui_scale_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../shared/assistant_display_widgets.dart';
import 'chat_composer_controls.dart';
import '../../motion/app_motion_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_menu.dart';
import '../../widgets/app_sheets.dart';

bool get isDesktopKeyboardPlatform => usesDesktopMenus;

class ChatComposerSurface extends StatelessWidget {
  const ChatComposerSurface({
    super.key,
    this.outerKey,
    this.maxWidth,
    this.header,
    this.outerPadding,
    this.contentPadding,
    required this.child,
  });

  final Key? outerKey;
  final double? maxWidth;
  final Widget? header;
  final EdgeInsetsGeometry? outerPadding;
  final EdgeInsetsGeometry? contentPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final factor = UiScaleScope.factorOf(context);
    final padding = AppLayout.assistantReadingPadding(context);
    final header = this.header;
    Widget card = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppAnimatedSize(
          duration: AppMotion.quick,
          alignment: Alignment.bottomCenter,
          child: header == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                  child: header,
                ),
        ),
        Material(
          color: colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
            side: BorderSide(color: context.appColors.hairline),
          ),
          child: Padding(
            padding:
                contentPadding ??
                EdgeInsets.fromLTRB(
                  AppMetrics.spaceMd * factor,
                  AppMetrics.spaceXs * factor,
                  AppMetrics.spaceMd * factor,
                  AppMetrics.spaceSm * factor,
                ),
            child: child,
          ),
        ),
      ],
    );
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
      padding: outerPadding ?? EdgeInsets.fromLTRB(padding, 8, padding, 12),
      child: card,
    );
  }
}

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
  if (height < AppLayout.compactHeight) {
    return 1;
  }
  return MediaQuery.textScalerOf(context).scale(1) >= 1.5 ? 2 : 5;
}

/// 规划与开发模式共用厂商分组、搜索副标题和档案编号。
List<ChatModelOption> chatModelOptions(ProviderCatalog? catalog) {
  if (catalog == null) return const [];
  return [
    for (final (:model, :provider) in catalog.choices)
      (
        profileId: model.profileId,
        label: model.label,
        subtitle: model.label == model.modelId ? null : model.modelId,
        groupName: provider.displayName,
      ),
  ];
}

typedef ChatModelOption = ({
  String profileId,
  String label,
  String? subtitle,
  String groupName,
});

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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const slot = AppMetrics.touchTargetMin;
      final leadingWidth = (leading.length + trailing.length) * slot;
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
  final Future<bool> Function(ReasoningEffort)? onSelect;

  final VoidCallback? onPickModel;
  final List<ChatModelOption> modelOptions;
  final String? selectedProfileId;
  final ValueChanged<String>? onSelectModel;

  @override
  State<ChatModelControl> createState() => ChatModelControlState();
}

/// 输入栏上方浮层共用的动画锚点：统一接入 AppMotion 曲线、Esc 关闭与减少动效。
class ComposerPopoverAnchor extends StatefulWidget {
  const ComposerPopoverAnchor({
    super.key,
    required this.controller,
    required this.overlayBuilder,
    required this.builder,
    this.alignment = Alignment.bottomRight,
  });

  final MenuController controller;
  final Widget Function(
    BuildContext context,
    RawMenuOverlayInfo info,
    double availableAbove,
  )
  overlayBuilder;
  final RawMenuAnchorChildBuilder builder;
  final Alignment alignment;

  @override
  State<ComposerPopoverAnchor> createState() => ComposerPopoverAnchorState();
}

class ComposerPopoverAnchorState extends State<ComposerPopoverAnchor>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this);

  bool get isReversing => _motion.status == AnimationStatus.reverse;

  void reveal() {
    final duration = AppMotion.resolve(context, AppMotion.standard);
    if (duration == Duration.zero) {
      _motion.value = 1;
      return;
    }
    _motion.animateTo(
      1,
      duration: duration,
      curve: AppMotion.curveOf(context),
    );
  }

  void _dismiss(VoidCallback hide) {
    final duration = AppMotion.resolve(context, AppMotion.exit);
    if (duration == Duration.zero) {
      _motion.value = 0;
      hide();
      return;
    }
    if (_motion.status == AnimationStatus.reverse) return;
    _motion
        .animateBack(
          0,
          duration: duration,
          curve: AppMotion.exitCurveOf(context),
        )
        .then((_) => hide());
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: widget.controller,
    onOpenRequested: (_, show) {
      show();
      reveal();
    },
    onCloseRequested: _dismiss,
    consumeOutsideTaps: true,
    overlayBuilder: (context, info) {
      final viewPadding = MediaQuery.viewPaddingOf(context);
      final viewInsets = MediaQuery.viewInsetsOf(context);
      final safeTop = viewPadding.top;
      final safeBottom = math.max(viewPadding.bottom, viewInsets.bottom);
      final availableAbove =
          info.anchorRect.top -
          safeTop -
          ComposerPopoverLayoutDelegate.margin -
          ComposerPopoverLayoutDelegate.gap;
      return CustomSingleChildLayout(
        delegate: ComposerPopoverLayoutDelegate(
          anchorRect: info.anchorRect,
          safeTop: safeTop,
          safeBottom: safeBottom,
        ),
        child: FadeTransition(
          opacity: _motion,
          child: ScaleTransition(
            alignment: widget.alignment,
            scale: _motion.drive(Tween(begin: .96, end: 1.0)),
            child: FocusScope(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  widget.controller.close();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: widget.overlayBuilder(context, info, availableAbove),
            ),
          ),
        ),
      );
    },
    builder: widget.builder,
  );
}

class ChatModelControlState extends State<ChatModelControl> {
  final _menu = MenuController();
  final _anchor = GlobalKey<ComposerPopoverAnchorState>();

  void toggleMenu() {
    if (_menu.isOpen && (_anchor.currentState?.isReversing ?? false)) {
      _anchor.currentState?.reveal();
    } else if (_menu.isOpen) {
      _menu.close();
    } else if (usesDesktopMenus) {
      _menu.open();
    } else {
      final control = widget;
      showAppBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheet).bottom,
            ),
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                child: _panel(
                  control,
                  null,
                  box.maxHeight - 2 * AppMetrics.spaceMd,
                  () => Navigator.of(sheet).pop(),
                ),
              ),
            ),
          ),
        ),
      );
    }
  }

  static Widget _panel(
    ChatModelControl widget,
    Object? group,
    double available,
    VoidCallback close,
  ) {
    final current = widget.current;
    return _ChatModelPopover(
      tapRegionGroupId: group,
      availableAbove: available,
      modelName: widget.modelName,
      efforts: widget.efforts,
      selectedEffort: widget.efforts.contains(current) ? current : null,
      onSelectEffort: widget.onSelect,
      modelOptions: widget.modelOptions,
      selectedProfileId: widget.selectedProfileId,
      onSelectModel: widget.onSelectModel,
      onPickModel: widget.onPickModel,
      onClose: close,
    );
  }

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
    return ComposerPopoverAnchor(
      key: _anchor,
      controller: _menu,
      overlayBuilder: (context, info, availableAbove) => SingleChildScrollView(
        primary: false,
        child: _panel(widget, info.tapRegionGroupId, availableAbove, _menu.close),
      ),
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
              child: TextButton(
                onPressed: !enabled
                    ? null
                    : !canOpenPopover
                    ? widget.onPickModel
                    : toggleMenu,
                style: chatComposerToolStyle(
                  context,
                  active: menu.isOpen,
                  labeled: !iconOnly,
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
                            const Icon(
                              Icons.expand_more_rounded,
                              size: AppMetrics.iconXs,
                            ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class ComposerPopoverLayoutDelegate extends SingleChildLayoutDelegate {
  const ComposerPopoverLayoutDelegate({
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
  bool shouldRelayout(ComposerPopoverLayoutDelegate oldDelegate) =>
      oldDelegate.anchorRect != anchorRect ||
      oldDelegate.safeTop != safeTop ||
      oldDelegate.safeBottom != safeBottom;
}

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

  final Object? tapRegionGroupId;
  final double availableAbove;
  final String modelName;
  final List<ReasoningEffort> efforts;
  final ReasoningEffort? selectedEffort;
  final Future<bool> Function(ReasoningEffort)? onSelectEffort;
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
  late ReasoningEffort? _saved = widget.selectedEffort;
  ReasoningEffort? _preview;
  bool _saving = false;

  Future<void> _commit(ReasoningEffort next) async {
    final select = widget.onSelectEffort;
    if (_saving || select == null || next == _saved) return;
    setState(() => _saving = true);
    final saved = await select(next);
    if (!mounted) return;
    setState(() {
      if (saved) _saved = next;
      _preview = null;
      _saving = false;
    });
  }

  bool _showModels = false;
  String _query = '';

  Widget _modelOption(BuildContext context, ChatModelOption option) {
    final selected = option.profileId == widget.selectedProfileId;
    final colors = context.appColors;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: widget.onSelectModel == null
            ? null
            : () {
                widget.onClose();
                widget.onSelectModel!(option.profileId);
              },
        style: AppTheme.textActionStyle(
          foregroundColor: selected ? colors.primary : colors.textPrimary,
          backgroundColor: selected ? colors.primarySoft : null,
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.rowHorizontalInset,
            vertical: AppMetrics.spaceXs,
          ),
        ),
        child: AppMenuLabel(label: option.label, selected: selected),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final choices = widget.efforts;
    final selected = choices.contains(_saved) ? _saved : widget.selectedEffort;
    final level = choices.contains(_preview) ? _preview : selected;
    final adjustable = choices.length > 1;
    final hasModelList =
        widget.modelOptions.isNotEmpty &&
        (widget.onSelectModel != null || _saving);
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
          if (!hit) {
            continue;
          }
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
      enabled: widget.tapRegionGroupId != null,
      consumeOutsideTaps: true,
      onTapOutside: (_) => widget.onClose(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final popoverWidth = widget.tapRegionGroupId == null
              ? constraints.maxWidth
              : math.min(desiredWidth, constraints.maxWidth);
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
                AppAnimatedSwitcher(
                  duration: AppMotion.quick,
                  transitionBuilder: (child, animation) => SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.bottomCenter,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: !showModelList
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: EdgeInsets.only(
                            bottom: adjustable
                                ? ComposerPopoverLayoutDelegate.gap
                                : 0,
                          ),
                          child: surfaceCard(
                            key: const Key('chat-model-list-card'),
                            padding: const EdgeInsets.fromLTRB(
                              AppMetrics.spaceSm,
                              AppMetrics.spaceSm,
                              AppMetrics.spaceSm,
                              AppMetrics.spaceSm -
                                  AppMetrics.dialogButtonPaddedInset,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: AppMetrics.spaceXs,
                                  ),
                                  child: AppSearchField(
                                    fieldKey: const Key(
                                      'chat-model-search-input',
                                    ),
                                    hintText: '搜索模型',
                                    controller: _searchController,
                                    onChanged: (value) =>
                                        setState(() => _query = value.trim()),
                                    onClear: () {
                                      _searchController.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                                ),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: listMaxHeight,
                                  ),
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
                                              for (
                                                var i = 0;
                                                i < groups.length;
                                                i++
                                              ) ...[
                                                Padding(
                                                  padding: EdgeInsets.fromLTRB(
                                                    AppMetrics
                                                        .rowHorizontalInset,
                                                    i == 0
                                                        ? AppMetrics.spaceXs
                                                        : AppMetrics.spaceSm,
                                                    AppMetrics
                                                        .rowHorizontalInset,
                                                    0,
                                                  ),
                                                  child: Text(
                                                    groups[i].key,
                                                    style: text.bodySmall
                                                        ?.copyWith(
                                                          color: appColors
                                                              .textSecondary,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                  ),
                                                ),
                                                for (final option
                                                    in groups[i].value)
                                                  _modelOption(context, option),
                                              ],
                                            ],
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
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
                                  style:
                                      AppTheme.textActionStyle(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppMetrics.spaceSm,
                                          vertical: AppMetrics.spaceXs,
                                        ),
                                        backgroundColor: _showModels
                                            ? appColors.primarySoft
                                            : appColors.surfaceMuted,
                                        foregroundColor: _showModels
                                            ? appColors.primary
                                            : colors.onSurfaceVariant,
                                        textStyle: text.labelSmall,
                                      ).copyWith(
                                        minimumSize:
                                            const WidgetStatePropertyAll(
                                              Size(
                                                0,
                                                AppMetrics
                                                    .controlSurfaceMinHeight,
                                              ),
                                            ),
                                        shape: const WidgetStatePropertyAll(
                                          StadiumBorder(),
                                        ),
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
                                          widget.onPickModel != null) ...[
                                        const SizedBox(
                                          width: AppMetrics.spaceXs,
                                        ),
                                        Icon(
                                          _showModels
                                              ? Icons.expand_more_rounded
                                              : Icons.expand_less_rounded,
                                          size: AppMetrics.iconXs,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            AppAnimatedSwitcher(
                              duration: AppMotion.quick,
                              child: Text(
                                level == null
                                    ? '默认'
                                    : assistantReasoningLabel(level),
                                key: ValueKey(level),
                                style: text.labelLarge,
                              ),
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
                            child: IgnorePointer(
                              ignoring: _saving,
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
                                onChanged:
                                    widget.onSelectEffort == null && !_saving
                                    ? null
                                    : (v) => setState(
                                        () => _preview = choices[v.round()],
                                      ),
                                onChangeEnd: (v) => _commit(choices[v.round()]),
                              ),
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
      surfaceColor = context.appColors.primarySoft;
      iconColor = context.appColors.primary;
    } else if (onPressed != null) {
      surfaceColor = context.appColors.primary;
      iconColor = context.appColors.onPrimary;
    } else {
      surfaceColor = context.appColors.surfaceMuted;
      iconColor = context.appColors.textSecondary;
    }
    return SizedBox.square(
      dimension: AppMetrics.touchTargetMin,
      child: Stack(
        alignment: Alignment.center,
        children: [
          IgnorePointer(
            child: SizedBox.square(
              dimension: AppMetrics.iconButtonSurface,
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
            style: chatComposerToolStyle(
              context,
              feedback: onPressed != null && !running
                  ? context.appColors.onPrimary
                  : null,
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

/// 在当前光标或选区位置插入文本（安全处理无效选区）。
void insertTextAtCursor(
  TextEditingController controller,
  String inserted, {
  ValueChanged<String>? onChanged,
}) {
  final value = controller.value;
  final text = value.text;
  final selection = value.selection;
  final start = selection.isValid
      ? selection.start.clamp(0, text.length)
      : text.length;
  final end = selection.isValid
      ? selection.end.clamp(start, text.length)
      : text.length;
  final nextText = text.replaceRange(start, end, inserted);
  final nextOffset = start + inserted.length;
  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
  onChanged?.call(nextText);
}

/// 统一的硬件键盘处理：兼容 Windows 桌面端与 Android/iOS 平板外接物理键盘。
/// 挂载在输入框的 `FocusNode.onKeyEvent` 上，优先于 `EditableText` 默认快捷键。
KeyEventResult handleComposerHardwareKey({
  required KeyEvent event,
  required TextEditingController controller,
  ValueChanged<String>? onTextChanged,
  bool overlayOpen = false,
  ValueChanged<int>? onMoveOverlay,
  VoidCallback? onAcceptOverlay,
  bool Function()? onOverlayArrowRight,
  VoidCallback? onSubmit,
  bool Function()? onEscape,
  VoidCallback? onRecallPrevious,
  void Function({required bool pasteAsText})? onSmartPaste,
}) {
  final isDown = event is KeyDownEvent;
  final isRepeat = event is KeyRepeatEvent;
  if (!isDown && !isRepeat) return KeyEventResult.ignored;

  final keyboard = HardwareKeyboard.instance;
  final shift = keyboard.isShiftPressed;
  final control = keyboard.isControlPressed;
  final meta = keyboard.isMetaPressed;
  final alt = keyboard.isAltPressed;
  final key = event.logicalKey;

  if (key == LogicalKeyboardKey.escape && isDown) {
    if (onEscape != null && onEscape()) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  if (overlayOpen) {
    if (key == LogicalKeyboardKey.arrowDown && onMoveOverlay != null) {
      onMoveOverlay(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && onMoveOverlay != null) {
      onMoveOverlay(-1);
      return KeyEventResult.handled;
    }
    if (isDown &&
        key == LogicalKeyboardKey.arrowRight &&
        onOverlayArrowRight != null &&
        onOverlayArrowRight()) {
      return KeyEventResult.handled;
    }
    if (isDown &&
        (key == LogicalKeyboardKey.tab ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        onAcceptOverlay != null &&
        controller.value.composing.isCollapsed) {
      onAcceptOverlay();
      return KeyEventResult.handled;
    }
  }

  if (isDown &&
      key == LogicalKeyboardKey.keyV &&
      control &&
      !alt &&
      !meta &&
      onSmartPaste != null) {
    onSmartPaste(pasteAsText: shift);
    return KeyEventResult.handled;
  }

  if (isDown &&
      (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter)) {
    if (!controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (shift || alt) {
      insertTextAtCursor(controller, '\n', onChanged: onTextChanged);
      return KeyEventResult.handled;
    }
    if (onSubmit != null) {
      onSubmit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  if (isDown && key == LogicalKeyboardKey.arrowUp && onRecallPrevious != null) {
    final sel = controller.value.selection;
    final atEmptyStart =
        controller.text.isEmpty && (!sel.isValid || sel.baseOffset <= 0);
    if (alt || atEmptyStart) {
      onRecallPrevious();
      return KeyEventResult.handled;
    }
  }

  return KeyEventResult.ignored;
}

Future<void> showAssistantShortcutsDialog(BuildContext context) {
  final text = Theme.of(context).textTheme;
  final colors = context.appColors;
  const rows = <(String, String)>[
    ('Enter / Ctrl+Enter', '发送消息或确认高亮选项（支持平板外接键盘）'),
    ('Shift+Enter / Alt+Enter', '在输入框内换行'),
    ('Esc', '关闭浮层 / 取消语音 / 停止正在生成'),
    ('↑ / ↓', '在 / 指令、@ 引用、+ 菜单或问题选项中移动高亮'),
    ('→', '在 @ 文件选择器中进入高亮目录'),
    ('Tab', '接受当前高亮的 / 指令或 @ 引用'),
    ('空框 ↑ / Alt+↑', '召回上一条已发送的用户消息'),
    ('1–9（问题卡片）', '快捷选中对应编号选项，Ctrl+Enter 提交'),
    ('Ctrl+V', '粘贴文字；Windows 下支持直接粘贴剪贴板截图或文件'),
    ('Ctrl+Shift+V', 'Windows 下将剪贴板文件内容提取文字粘贴入输入框'),
    ('Ctrl+U', '快速添加任意格式文件'),
    ('Ctrl+L', '打开个人资料库工作空间'),
    ('Ctrl+N', '新建对话'),
    ('Ctrl+B', '宽屏下折叠/展开会话侧栏'),
    ('Ctrl+/', '打开本快捷键说明'),
    ('拖放文件（Windows）', '拖到对话任意位置（含输入框）统一作为附件添加；按住 Shift 松手可提取文字粘贴'),
  ];
  return showAppDialog<void>(
    context: context,
    builder: (context) => AppDialog(
      title: '快捷键与拖放操作',
      maxWidth: 520,
      maxHeight: 560,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (keys, desc) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 170,
                    child: Text(
                      keys,
                      style: text.labelMedium?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      desc,
                      style: text.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
