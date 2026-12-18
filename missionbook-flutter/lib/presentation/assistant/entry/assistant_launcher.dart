import '../../../application/errors/user_error_message.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:agent_core/agent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/colors.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_planning_scope.dart';
import '../../../application/assistant/assistant_media.dart';
import '../shared/assistant_turn_content.dart';
import '../shared/assistant_display_widgets.dart';
import '../shared/pending_request_center.dart';
import 'assistant_scope.dart';
import '../settings/assistant_speech_settings_page.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/layout/app_layout.dart';
import '../../../application/assistant/pending_request_service.dart';
import '../../../domain/entities/pending_request.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/detail_pane.dart';

class AssistantEntryScope extends InheritedWidget {
  const AssistantEntryScope({
    super.key,
    required this.openNode,
    required super.child,
  });
  final void Function(String) openNode;
  static AssistantEntryScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssistantEntryScope>();
  @override
  bool updateShouldNotify(AssistantEntryScope oldWidget) =>
      openNode != oldWidget.openNode;
}

/// 底部 AI 快捷操作：点击只把提示词预填进输入框并打开会话，不立即发送。
class AssistantQuickAction {
  const AssistantQuickAction({
    required this.id,
    required this.label,
    required this.prompt,
  });

  final String id;
  final String label;
  final String prompt;
}

class AssistantSurface extends StatefulWidget {
  const AssistantSurface({
    super.key,
    required this.child,
    this.missionId,
    this.goalId,
    this.nodeId,
    this.planningMode,
    this.extraQuickActions = const [],
    this.bottomActions,
  });
  final Widget child;
  final String? missionId;
  final String? goalId;
  final String? nodeId;
  final AssistantPlanningMode? planningMode;

  /// 页面补充的任务快捷操作（如结束后的复盘），与默认求助入口并排。
  final List<AssistantQuickAction> extraQuickActions;

  /// 页面底部操作按钮：固定在助手入口同一水平线，不随正文滚动。
  final Widget? bottomActions;
  @override
  State<AssistantSurface> createState() => _AssistantSurfaceState();
}

class _AssistantSurfaceState extends State<AssistantSurface> {
  final _entry = GlobalKey<AssistantLauncherState>();
  @override
  Widget build(BuildContext context) {
    final hasAssistant = AssistantScope.maybeOf(context) != null;
    final actions = widget.bottomActions;
    // 没有助手也没有底部操作时保持原样，不给页面加任何外层结构。
    if (!hasAssistant && actions == null) {
      return widget.child;
    }
    final bottom = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 按任务面板实际宽度分档，宽屏左下展示快捷消息，窄右栏不强行塞入横向按钮。
        final expanded = constraints.maxWidth >= AppLayout.expandedBreakpoint;
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final showQuickActions =
            hasAssistant &&
            expanded &&
            widget.missionId != null &&
            constraints.maxWidth >= 720 * textScale;
        final launcher = hasAssistant
            ? AssistantLauncher(
                key: _entry,
                missionId: widget.missionId,
                goalId: widget.goalId,
                nodeId: widget.nodeId,
                planningMode: widget.planningMode,
              )
            : null;
        final entry = launcher == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  launcher,
                  if (showQuickActions) ...[
                    const SizedBox(width: AppMetrics.spaceMd),
                    _MissionAssistantQuickAction(
                      missionId: widget.missionId!,
                      key: const Key('assistant-quick-help'),
                      label: '我需要帮助',
                      prompt:
                          '我需要帮助。请结合当前任务和这次执行记录，先指出最关键的疑点或卡点，再给出可选择的恢复方案；不要替我提交报告或修改历史。',
                    ),
                    for (final action in widget.extraQuickActions) ...[
                      const SizedBox(width: AppMetrics.spaceSm),
                      _MissionAssistantQuickAction(
                        missionId: widget.missionId!,
                        key: Key('assistant-quick-${action.id}'),
                        label: action.label,
                        prompt: action.prompt,
                      ),
                    ],
                  ],
                ],
              );
        // 底部带固定高度：正文让出这一条，助手入口与页面操作按钮始终可见。
        final band = Padding(
          padding: EdgeInsets.fromLTRB(
            expanded ? AppLayout.horizontalPadding(context) : 0,
            AppMetrics.spaceSm,
            expanded ? AppLayout.horizontalPadding(context) : 0,
            12 + bottom,
          ),
          child: expanded
              ? Material(
                  // 快捷消息 ActionChip 需要 Material 祖先；入口悬浮在页面 Scaffold 之外。
                  type: MaterialType.transparency,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (entry != null) Flexible(child: entry),
                      if (actions != null) ...[
                        if (entry != null) const SizedBox(width: AppMetrics.spaceMd),
                        Flexible(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: actions,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (actions != null) ...[
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppLayout.horizontalPadding(context),
                        ),
                        child: actions,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                    ],
                    if (launcher != null) Center(child: launcher),
                  ],
                ),
        );
        return AssistantEntryScope(
          openNode: (id) => _entry.currentState?.openNodeMenu(id),
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Column(
              children: [Expanded(child: widget.child), band],
            ),
          ),
        );
      },
    );
  }
}

class _MissionAssistantQuickAction extends StatelessWidget {
  const _MissionAssistantQuickAction({
    super.key,
    required this.missionId,
    required this.label,
    required this.prompt,
  });

  final String missionId;
  final String label;
  final String prompt;

  @override
  Widget build(BuildContext context) => ActionChip(
    avatar: const Icon(Icons.auto_awesome_outlined, size: AppMetrics.iconSm),
    label: Text(label),
    // 只预填草稿并打开会话，由用户确认后再发送。
    onPressed: () => unawaited(
      openAssistant(context, missionId: missionId, prompt: prompt),
    ),
  );
}

class AssistantLauncher extends StatefulWidget {
  const AssistantLauncher({
    super.key,
    this.missionId,
    this.goalId,
    this.nodeId,
    this.planningMode,
    this.navigationRailWidth,
    this.size = 56,
  });
  final String? missionId;
  final String? goalId;
  final String? nodeId;
  final AssistantPlanningMode? planningMode;
  final double? navigationRailWidth;
  final double size;

  @override
  State<AssistantLauncher> createState() => AssistantLauncherState();
}

class AssistantLauncherState extends State<AssistantLauncher>
    with SingleTickerProviderStateMixin {
  String? _selectedNodeId;

  void openNodeMenu(String id) {
    _selectedNodeId = id;
    _showMenu();
  }

  void resetContext() {
    _selectedNodeId = null;
    if (_recording) {
      unawaited(_scope?.voice.cancel());
      _recording = false;
    }
    _hide();
  }

  Future<void> openGlobalAssistant() async {
    if (_opening || !mounted) {
      return;
    }
    _opening = true;
    try {
      _selectedNodeId = null;
      await _scope!.controller.prepareExternalEntry();
      if (!mounted) {
        return;
      }
      _bubbleIdentity = _scope!.controller.draftKey;
      _sentMessage = null;
      await _expand();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '暂时无法打开助手，请重试')),
          ),
        );
      }
    } finally {
      _opening = false;
    }
  }

  Future<bool> openCapturedScreen(Uint8List bytes) async {
    if (!mounted) {
      return false;
    }
    try {
      final screenshot = AssistantAttachment.fromBytes(
        'screen-${DateTime.now().millisecondsSinceEpoch}.jpg',
        bytes,
      );
      await _scope!.controller.prepareExternalEntry();
      if (!mounted) {
        return false;
      }
      _scope!.controller.addAttachments([screenshot]);
      _bubbleIdentity = _scope!.controller.draftKey;
      _sentMessage = null;
      unawaited(_expand());
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '截屏未能载入助手，请重试')),
          ),
        );
      }
      return false;
    }
  }

  final _target = GlobalKey();
  final _portal = OverlayPortalController();
  late final _menuAnimation = AnimationController(vsync: this)
    ..addStatusListener(_menuStatusChanged);
  bool _menu = false;
  bool _bubble = false;
  bool _opening = false;
  bool _recording = false;
  String? _bubbleIdentity;
  UserMessage? _sentMessage;
  bool _transitioning = false;
  int? _hover;
  AssistantScope? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _menuAnimation.duration = AppMotion.resolve(context, AppMotion.standard);
    _menuAnimation.reverseDuration = AppMotion.resolve(context, AppMotion.exit);
    if (_menuAnimation.duration == Duration.zero) {
      _menuAnimation.value = _menu ? 1 : 0;
    }
    final scope = AssistantScope.of(context);
    if (_scope?.controller != scope.controller) {
      _scope?.controller.removeListener(_changed);
      _scope?.controller.liveActivity.removeListener(_changed);
      scope.controller.addListener(_changed);
      scope.controller.liveActivity.addListener(_changed);
    }
    if (_scope?.voice != scope.voice) {
      _scope?.voice.removeListener(_changed);
      scope.voice.addListener(_changed);
    }
    _scope = scope;
  }

  void _changed() {
    if (!mounted) {
      return;
    }
    final controller = _scope?.controller;
    if (_bubble &&
        _sentMessage != null &&
        (_bubbleIdentity?.startsWith('draft:') ?? false) &&
        controller != null &&
        controller.isRunning &&
        controller.currentSessionId != null) {
      _bubbleIdentity = controller.draftKey;
    }
    setState(() {});
  }

  Future<void> _prepare() async {
    final controller = _scope!.controller;
    await controller.initialize();
    final nodeId = _selectedNodeId ?? widget.nodeId;
    if (nodeId != null) {
      await controller.openNodeReference(nodeId);
    } else if (widget.missionId != null) {
      await controller.openMissionReference(widget.missionId!);
    } else if (widget.goalId != null && widget.planningMode != null) {
      await controller.beginGoalPlanning(
        widget.goalId!,
        mode: widget.planningMode!,
      );
    } else if (widget.goalId != null) {
      await controller.openGoalReference(widget.goalId!);
    } else {
      await controller.openGlobalConversation();
    }
  }

  void _showMenu() {
    if (_opening || _transitioning) {
      return;
    }
    if (_bubble) {
      unawaited(_closeBubble());
      return;
    }
    if (_menu) {
      _hide();
      return;
    }
    setState(() {
      _menu = true;
      _hover = null;
    });
    _portal.show();
    if (_menuAnimation.duration == Duration.zero) {
      _menuAnimation.value = 1;
    } else {
      _menuAnimation.forward();
    }
  }

  void _hide() {
    setState(() {
      _menu = false;
      _bubble = false;
      _hover = null;
      _selectedNodeId = null;
    });
    if (_menuAnimation.reverseDuration == Duration.zero) {
      _menuAnimation.value = 0;
    } else {
      unawaited(_menuAnimation.reverse());
    }
    if (_menuAnimation.isDismissed && _portal.isShowing) {
      _portal.hide();
    }
  }

  void _menuStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !_menu &&
        !_bubble &&
        _portal.isShowing) {
      _portal.hide();
    }
  }

  Rect _safeBounds(BuildContext context) {
    final media = MediaQuery.of(context);
    return Rect.fromLTRB(
      media.padding.left + 12,
      media.padding.top + 12,
      media.size.width - media.padding.right - 12,
      media.size.height -
          math.max(media.viewInsets.bottom, media.padding.bottom) -
          12,
    );
  }

  Rect _anchor() {
    final box = _target.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) {
      return Offset.zero & Size(widget.size, widget.size);
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  List<Rect> _choices(BuildContext context, Rect anchor) {
    final bounds = _safeBounds(context);
    final rail = widget.navigationRailWidth;
    final choiceSize = math.max(
      56.0,
      MediaQuery.textScalerOf(context).scale(12) * 1.4 +
          AppMetrics.iconMd +
          AppMetrics.spaceSm * 2,
    );
    const choiceGap = 32.0;
    const anchorGap = AppMetrics.spaceXxl;
    const choiceCount = 2;
    final columns = bounds.width >= choiceSize * 2 + choiceGap ? 2 : 1;
    final rows = (choiceCount / columns).ceil();
    final groupWidth = choiceSize * columns + choiceGap * (columns - 1);
    final groupHeight = choiceSize * rows + choiceGap * (rows - 1);
    final requestedLeft = rail == null
        ? anchor.center.dx - groupWidth / 2
        : rail + MediaQuery.paddingOf(context).left + 12;
    final groupLeft = requestedLeft.clamp(
      bounds.left,
      math.max(bounds.left, bounds.right - groupWidth),
    );
    final requestedTop = rail == null
        ? anchor.top - groupHeight - anchorGap
        : anchor.center.dy - groupHeight / 2;
    final top = requestedTop.clamp(
      bounds.top,
      math.max(bounds.top, bounds.bottom - groupHeight),
    );
    return [
      for (var index = 0; index < choiceCount; index++)
        Rect.fromLTWH(
          (groupLeft + (index % columns) * (choiceSize + choiceGap)).toDouble(),
          (top + (index ~/ columns) * (choiceSize + choiceGap)).toDouble(),
          choiceSize,
          choiceSize,
        ),
    ];
  }

  void _move(Offset position) {
    int? selected;
    final choices = _choices(context, _anchor());
    for (var index = 0; index < choices.length; index++) {
      if (choices[index].inflate(AppMetrics.spaceSm).contains(position)) {
        selected = index;
      }
    }
    if (_hover != selected) setState(() => _hover = selected);
  }

  Future<void> _select(int mode) async {
    if (_opening) {
      return;
    }
    _opening = true;
    try {
      await _prepare();
      _selectedNodeId = null;
      if (!mounted) {
        return;
      }
      _opening = false;
      _bubbleIdentity = _scope!.controller.draftKey;
      _sentMessage = null;
      if (mode == 0) {
        await _expand();
      } else {
        if (!_scope!.voice.canStart) {
          _hide();
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('已有语音输入正在进行，请先结束当前录音')));
          return;
        }
        setState(() {
          _menu = false;
          _bubble = true;
          _recording = true;
        });
        _menuAnimation.value = 0;
        _portal.show();
        unawaited(_scope!.voice.start());
      }
    } catch (error) {
      if (mounted) {
        _hide();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
            ),
          ),
        );
      }
    } finally {
      _opening = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _preserveVoiceDraft() {
    final text = _scope!.voice.text.trim();
    if (!_recording || text.isEmpty) {
      return;
    }
    final controller = _scope!.controller;
    final existing = controller.draft.trimRight();
    controller.draft = existing.isEmpty ? text : '$existing\n$text';
  }

  Future<void> _closeBubble() async {
    if (_transitioning) {
      return;
    }
    _transitioning = true;
    try {
      final wasRecording = _recording;
      _preserveVoiceDraft();
      _recording = false;
      _hide();
      if (wasRecording) await _scope!.voice.cancel();
    } catch (error, stack) {
      _reportTransitionError(error, stack);
    } finally {
      _transitioning = false;
    }
  }

  Future<void> _expand({String? operationCallId}) async {
    if (_transitioning) {
      return;
    }
    _transitioning = true;
    try {
      _preserveVoiceDraft();
      if (_recording) {
        await _scope!.voice.cancel();
      }
      _recording = false;
      if (!mounted) {
        return;
      }
      _hide();
      _transitioning = false;
      await showAssistantConversation(
        context,
        initialOperationCallId: operationCallId,
      );
    } catch (error, stack) {
      _reportTransitionError(error, stack);
    } finally {
      _transitioning = false;
    }
  }

  void _reportTransitionError(Object error, StackTrace stack) {
    debugPrint('助手入口切换失败：${error.runtimeType}\n$stack');
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('助手打开失败，草稿已保留，请重试')));
    }
  }

  Future<void> _sendVoice() async {
    final scope = _scope!;
    if (_transitioning ||
        !_recording ||
        scope.voice.busy ||
        scope.voice.listening ||
        scope.controller.isBusy) {
      return;
    }
    final text = scope.voice.text.trim();
    if (text.isEmpty) {
      return;
    }
    if (scope.controller.draftKey != _bubbleIdentity) {
      await _closeBubble();
      return;
    }
    if (!scope.controller.hasCredential) {
      await _expand();
      return;
    }
    FocusScope.of(context).unfocus();
    final message = UserMessage(text: text);
    setState(() {
      _recording = false;
      _sentMessage = message;
    });
    await scope.controller.sendMessage(message);
    if (mounted &&
        _bubble &&
        _sentMessage == message &&
        scope.controller.turnFor(message.id) == null) {
      setState(() => _recording = true);
    }
  }

  @override
  void dispose() {
    _menuAnimation.dispose();
    _scope?.controller.removeListener(_changed);
    _scope?.controller.liveActivity.removeListener(_changed);
    _scope?.voice.removeListener(_changed);
    if (_recording) {
      unawaited(_scope?.voice.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope!;
    final controller = scope.controller;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (context, layout) {
        final anchor = MatrixUtils.transformRect(
          layout.childPaintTransform,
          Offset.zero & layout.childSize,
        );
        final choices = _choices(context, anchor);
        final bounds = _safeBounds(context);
        return AnimatedBuilder(
          animation: _menuAnimation,
          builder: (context, _) => Stack(
            children: [
              if (_menu || !_menuAnimation.isDismissed)
                Positioned.fill(
                  child: GestureDetector(
                    onTap: _hide,
                    behavior: HitTestBehavior.opaque,
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ),
              if (_menu || !_menuAnimation.isDismissed)
                for (var index = 0; index < choices.length; index++)
                  Positioned.fromRect(
                    rect: choices[index],
                    child: _animatedModeBubble(index, choices[index], anchor),
                  ),
              if (_bubble && controller.draftKey == _bubbleIdentity)
                Positioned.fill(
                  child: CustomSingleChildLayout(
                    delegate: _AssistantBubbleLayout(
                      anchor: anchor,
                      bounds: bounds,
                      railWidth: widget.navigationRailWidth,
                    ),
                    child: Material(
                      key: const Key('assistant-voice-bubble'),
                      elevation: 4,
                      shadowColor: context.appColors.shadow,
                      color: context.appColors.card,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
                      clipBehavior: Clip.antiAlias,
                      child: _bubbleContent(),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
      child: FocusableActionDetector(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _showMenu();
              return null;
            },
          ),
        },
        child: Semantics(
          label: 'AI 助手，打开快捷菜单',
          hint: '长按后滑动可选择文字对话或语音输入',
          excludeSemantics: true,
          button: true,
          expanded: _menu,
          onTap: _showMenu,
          child: GestureDetector(
            key: _target,
            onTap: _showMenu,
            onLongPressStart: (_) => _showMenu(),
            onLongPressMoveUpdate: (details) => _move(details.globalPosition),
            onLongPressEnd: (_) {
              final choice = _hover;
              if (choice != null) {
                unawaited(_select(choice));
              }
            },
            child: Tooltip(
              triggerMode: TooltipTriggerMode.manual,
              message: '打开助手',
              child: SizedBox(
                key: const Key('assistant-launcher'),
                width: widget.size,
                height: widget.size,
                child: ValueListenableBuilder<List<ProactiveInboxItem>>(
                  valueListenable: controller.proactiveInboxListenable,
                  builder: (context, items, child) {
                    final count = items
                        .where(
                          (item) =>
                              item.status == ProactiveInboxStatus.ready ||
                              item.status == ProactiveInboxStatus.seen,
                        )
                        .length;
                    return Stack(
                      fit: StackFit.expand,
                      alignment: Alignment.center,
                      children: [
                        child!,
                        if (count > 0)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: _ProactiveHintBadge(count: count),
                          ),
                        if (scope.pendingRequests != null)
                          Positioned(
                            top: 0,
                            left: 0,
                            child: PendingRequestBadge(
                              service: scope.pendingRequests!,
                              onTap: () => _openPendingSheet(
                                context,
                                scope.pendingRequests!,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                  child: AnimatedScale(
                    scale: _menu ? .94 : 1,
                    duration: AppMotion.resolve(context, AppMotion.quick),
                    curve: AppMotion.curve,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.appColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: _opening
                          ? Padding(
                              padding: EdgeInsets.all(AppMetrics.spaceLg),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.appColors.onPrimary,
                              ),
                            )
                          : scope.voice.listening && _recording ||
                                controller.isRunning
                          ? Icon(
                              scope.voice.listening && _recording
                                  ? Icons.mic_rounded
                                  : Icons.auto_awesome,
                              color: context.appColors.onPrimary,
                              size: AppMetrics.iconLg,
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) => Center(
                                child: AssistantPersonaAvatar(
                                  avatar: controller.persona.avatar,
                                  customAvatarBase64:
                                      controller.persona.customAvatarBase64,
                                  size:
                                      controller.persona.avatar ==
                                          AssistantAvatar.spark
                                      ? constraints.biggest.shortestSide
                                      : AppMetrics.iconLg,
                                  color: context.appColors.onPrimary,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openPendingSheet(BuildContext context, PendingRequestService service) {
    showAdaptiveSheet<void>(
      context: context,
      builder: (_) => PendingRequestSheet(
        service: service,
        onOpen: (request) => unawaited(_openPendingTarget(context, request)),
        onAct: (request, spec) =>
            _actPendingRequest(context, service, request, spec),
      ),
    );
  }

  /// 统一待处理动作分发：交给服务执行并回显来源提示。
  Future<void> _actPendingRequest(
    BuildContext context,
    PendingRequestService service,
    PendingRequestSummary request,
    PendingRequestActionSpec spec,
  ) async {
    if (spec.requiresUi) {
      await _openPendingTarget(context, request);
      return;
    }
    try {
      final result = await service.act(
        request.id,
        request.version,
        spec.action,
        actionId: spec.identity,
        input: spec.optionId == null ? null : {'optionId': spec.optionId},
      );
      if (!context.mounted) {
        return;
      }
      if (result.status == PendingRequestActionResultStatus.opened) {
        await _openPendingTarget(context, request);
        return;
      }
      final message = result.message;
      if (message != null && message.isNotEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '待处理操作未完成，请重试')),
        ),
      );
    }
  }

  Future<void> _openPendingTarget(
    BuildContext context,
    PendingRequestSummary request,
  ) async {
    final scope = AssistantScope.maybeOf(context);
    final target = request.target;
    if (request.kind == PendingRequestKind.capability) {
      await scope?.device?.openSettings(exactAlarms: false);
      return;
    }
    if (target?.operationId != null && target!.operationId!.isNotEmpty) {
      if (!context.mounted) return;
      await showAssistantConversation(
        context,
        initialOperationCallId: target.operationId,
      );
      return;
    }
    if (request.kind == PendingRequestKind.dshApproval ||
        request.kind == PendingRequestKind.dshQuestion) {
      final sessionId = target?.developmentSessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        await scope?.development.openSession(sessionId);
      }
      if (!context.mounted) return;
      await showAssistantConversation(context);
      return;
    }
    if (!context.mounted) return;
    await showAssistantConversation(context);
  }

  Widget _animatedModeBubble(int index, Rect target, Rect anchor) {
    final progress = Interval(
      index * .12,
      1,
      curve: AppMotion.curve,
    ).transform(_menuAnimation.value);
    return IgnorePointer(
      ignoring: !_menu || _opening,
      child: ExcludeSemantics(
        excluding: !_menu,
        child: Opacity(
          key: ValueKey('assistant-mode-opacity-$index'),
          opacity: progress,
          child: Transform.translate(
            offset: (anchor.center - target.center) * (1 - progress),
            child: Transform.scale(
              scale: .72 + .28 * progress,
              child: _modeBubble(index),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeBubble(int index) {
    final label = index == 0 ? '文字对话' : '语音输入';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => _select(index),
      child: AnimatedScale(
        scale: _hover == index ? 1.06 : 1,
        duration: AppMotion.resolve(context, AppMotion.quick),
        curve: AppMotion.curve,
        child: Material(
          key: Key('assistant-mode-bubble-$index'),
          color: _hover == index
              ? context.appColors.surfaceMuted
              : context.appColors.card,
          animationDuration: AppMotion.resolve(context, AppMotion.quick),
          elevation: 4,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onHover: (hovered) => _highlightMode(index, hovered),
            onFocusChange: (focused) => _highlightMode(index, focused),
            onTap: () => _select(index),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    index == 0 ? Icons.keyboard_outlined : Icons.mic_none,
                    color: context.appColors.primary,
                    size: AppMetrics.iconMd,
                  ),
                  Text(
                    index == 0 ? '文字' : '语音',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: context.appColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _highlightMode(int index, bool highlighted) {
    if (!_menu || _opening) {
      return;
    }
    setState(() {
      if (highlighted) {
        _hover = index;
      } else if (_hover == index) {
        _hover = null;
      }
    });
  }

  Widget _bubbleContent() {
    final controller = _scope!.controller;
    final voice = _scope!.voice;
    final turn = controller.turnFor(_sentMessage?.id);
    final messages = turn?.messages ?? const <AssistantMessage>[];
    final timeline = AssistantTurnContent(
      identity: _sentMessage?.id ?? 'voice',
      messages: messages,
      attempts: turn?.attempts ?? const [],
      controller: controller,
      activity: controller.activity,
      running:
          controller.isRunning &&
          controller.activity.turnUserMessageId == _sentMessage?.id,
      onOpenReference: (type, id) {
        if (type == 'goal') {
          unawaited(openAssistantGoal(context, id));
        } else {
          unawaited(openAssistantMission(context, id));
        }
      },
      onOpenOperation: (id) => _expand(operationCallId: id),
    );
    final text = Theme.of(context).textTheme;
    return Column(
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
            children: [
              if (_recording)
                Icon(
                  Icons.mic_none_rounded,
                  color: context.appColors.primary,
                  size: AppMetrics.iconMd,
                )
              else
                AssistantPersonaAvatar(
                  avatar: controller.persona.avatar,
                  customAvatarBase64: controller.persona.customAvatarBase64,
                  color: context.appColors.primary,
                  size: AppMetrics.iconMd,
                ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  _recording ? '语音输入' : controller.persona.name,
                  style: text.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: '展开同一对话',
                onPressed: _transitioning ? null : _expand,
                icon: const Icon(Icons.open_in_full, size: AppMetrics.iconSm),
              ),
              IconButton(
                tooltip: '收起气泡',
                onPressed: _closeBubble,
                icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            key: const Key('assistant-bubble-scroll'),
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceSm,
              AppMetrics.spaceLg,
              AppMetrics.spaceMd,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_recording) ...[
                  AssistantVoiceStatus(voice: voice),
                  const SizedBox(height: AppMetrics.spaceMd),
                  if (voice.text.isNotEmpty ||
                      (!voice.busy && !voice.listening && voice.error == null))
                    AssistantVoiceDraft(voice: voice)
                  else if (voice.error == null)
                    Text(
                      voice.starting
                          ? '正在准备，请稍候。'
                          : voice.stopping
                          ? '录音已结束，识别完成后可以修改文字。'
                          : '说完后点击“结束录音”，检查文字后再发送。',
                      style: text.bodyMedium,
                    ),
                  if (voice.error != null) ...[
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      voice.error!,
                      style: text.bodyMedium?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('assistant-launcher-voice-settings'),
                        onPressed: () async {
                          final createVoiceTest = _scope?.createVoiceTest;
                          await _closeBubble();
                          if (!mounted) {
                            return;
                          }
                          await openDetailPane<void>(
                            context,
                            label: '语音输入',
                            builder: (_) => AssistantSpeechSettingsPage(
                              controller: controller,
                              createVoiceTest: createVoiceTest,
                            ),
                          );
                        },
                        icon: Icon(
                          voice.error!.contains('下载')
                              ? Icons.download_outlined
                              : Icons.settings_voice_outlined,
                          size: AppMetrics.iconSm,
                        ),
                        label: Text(
                          voice.error!.contains('下载') ? '去下载模型' : '语音设置',
                        ),
                      ),
                    ),
                  ],
                  if (controller.errorMessage != null)
                    Text(
                      controller.errorMessage!,
                      style: text.bodySmall?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                ] else ...[
                  if (_sentMessage != null)
                    Container(
                      padding: const EdgeInsets.all(AppMetrics.spaceMd),
                      decoration: BoxDecoration(
                        color: context.appColors.primarySoft,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusMd,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '你说',
                            style: text.labelSmall?.copyWith(
                              color: context.appColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppMetrics.spaceXs),
                          Text(
                            _sentMessage!.text,
                            key: const Key('assistant-bubble-request'),
                            style: text.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  timeline,
                  if (controller.errorMessage != null) ...[
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      controller.errorMessage!,
                      style: text.bodyMedium?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                  ] else if (!controller.isRunning &&
                      !messages.any(
                        (m) =>
                            m.text.trim().isNotEmpty ||
                            m.toolCalls.any(
                              (call) =>
                                  controller.operationFor(call.id) != null,
                            ),
                      ))
                    Text('本轮已结束，可展开对话查看详情。', style: text.bodyMedium),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceMd,
            AppMetrics.spaceSm,
            AppMetrics.spaceMd,
            AppMetrics.spaceSm,
          ),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              if (_recording) ...[
                TextButton(
                  onPressed: _transitioning ? null : _expand,
                  child: const Text('改用文字'),
                ),
                if (voice.listening)
                  FilledButton.icon(
                    key: const Key('assistant-voice-stop'),
                    onPressed: voice.stop,
                    icon: const Icon(
                      Icons.stop_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('结束录音'),
                  )
                else if (voice.busy)
                  TextButton(onPressed: voice.cancel, child: const Text('取消识别'))
                else ...[
                  IconButton.outlined(
                    tooltip: '重试语音',
                    onPressed: voice.start,
                    icon: const Icon(Icons.mic_none_rounded),
                  ),
                  FilledButton.icon(
                    key: const Key('assistant-voice-send'),
                    onPressed:
                        voice.text.trim().isEmpty ||
                            controller.isBusy ||
                            _transitioning
                        ? null
                        : _sendVoice,
                    icon: const Icon(
                      Icons.arrow_upward_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('发送'),
                  ),
                ],
              ] else ...[
                TextButton(onPressed: _expand, child: const Text('展开对话')),
                if (controller.isRunning)
                  FilledButton.tonal(
                    onPressed: controller.stop,
                    child: const Text('停止回复'),
                  )
                else
                  FilledButton.tonal(
                    onPressed: controller.isBusy || !voice.canStart
                        ? null
                        : () {
                            setState(() => _recording = true);
                            unawaited(voice.start());
                          },
                    child: const Text('继续说'),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AssistantBubbleLayout extends SingleChildLayoutDelegate {
  _AssistantBubbleLayout({
    required this.anchor,
    required this.bounds,
    this.railWidth,
  });
  final Rect anchor;
  final Rect bounds;
  final double? railWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: math.min(400, bounds.width),
        maxWidth: math.min(400, bounds.width),
        maxHeight: math.max(0, math.min(560, bounds.height - 8)),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = railWidth == null
        ? anchor.center.dx - childSize.width / 2
        : bounds.left + railWidth!;
    final above = anchor.top - 12 - childSize.height;
    final top = railWidth == null
        ? above
        : anchor.center.dy - childSize.height / 2;
    return Offset(
      left.clamp(
        bounds.left,
        math.max(bounds.left, bounds.right - childSize.width),
      ),
      top.clamp(
        bounds.top,
        math.max(bounds.top, bounds.bottom - childSize.height),
      ),
    );
  }

  @override
  bool shouldRelayout(_AssistantBubbleLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      bounds != oldDelegate.bounds ||
      railWidth != oldDelegate.railWidth;
}

class _ProactiveHintBadge extends StatelessWidget {
  const _ProactiveHintBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '有 $count 条主动建议',
      child: Container(
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceXs),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.appColors.error,
          borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
        ),
        child: Text(
          count > 1 ? '$count' : '',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: context.appColors.onPrimary),
        ),
      ),
    );
  }
}
