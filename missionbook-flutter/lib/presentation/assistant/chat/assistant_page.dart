import '../../widgets/app_notice.dart';
import '../../../application/errors/user_error_message.dart';
import 'dart:async';
import 'development_review.dart';

import 'package:flutter/foundation.dart';
import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'planning_execution_banner.dart';
import 'planning_goal_panel.dart';
import 'planning_library_page.dart';
import 'planning_queue_bar.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/pending_request_service.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_runtime.dart';
import '../../../application/assistant/development_session_features.dart';
import '../../../application/assistant/assistant_file_ingestion.dart';
import '../../../application/assistant/assistant_media.dart';
import '../../../application/platform/desktop_input.dart';
import '../../attachments/photo_capture_panel.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_menu.dart';
import '../../widgets/desktop_drop_overlay.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../application/assistant/assistant_voice_call.dart';
import '../../../application/assistant/assistant_chat_read_aloud.dart';
import '../../../domain/entities/proactive_inbox.dart';
import '../../../domain/rules/interaction_rules.dart';

import '../../../application/platform/platform_ports.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/layout/ui_scale_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import 'chat_composer_controls.dart';
import 'assistant_copy_reply_button.dart';
import 'chat_composer_tools.dart';
import 'assistant_chat_helpers.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';
import '../../missions/shared/mission_display_widgets.dart';
import '../../../application/assistant/assistant_ports.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../shared/assistant_display_widgets.dart';
import '../shared/capability_request_action.dart';
import '../shared/pending_request_center.dart';
import '../../../domain/entities/pending_request.dart';
import '../shared/assistant_session_list.dart';
import '../shared/assistant_markdown.dart';
import '../entry/assistant_scope.dart';
import '../settings/assistant_model_settings_page.dart';
import '../shared/assistant_turn_content.dart';
import '../shared/assistant_thinking.dart';
import '../settings/assistant_settings_page.dart';
import '../settings/assistant_speech_settings_page.dart';
import '../settings/development_mode_settings_page.dart';
import '../settings/planning_schedules_page.dart';
import '../workbench/development_workbench_page.dart';
import 'assistant_context_sheet.dart';
import 'development_mode_view.dart';
import 'development_web_pill.dart';
import 'development_web_surface.dart';
part 'assistant_conversation_banners.dart';
part 'assistant_message_bubble.dart';
part 'assistant_composer.dart';
part 'assistant_page_development.dart';

class AssistantPage extends StatefulWidget {
  const AssistantPage({
    super.key,
    required this.controller,
    required this.development,
    this.showBack = false,
    this.initialText,
    this.initialOperationCallId,
    this.imageCache,
  });
  final AssistantController controller;

  final DevelopmentModeController development;
  final bool showBack;
  final String? initialText;
  final String? initialOperationCallId;

  /// 图片解码缓存；页面预览或性能测试可注入确定性解码器，生产使用默认解码。
  final AssistantImageCache? imageCache;
  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

enum _AssistantSidebarSection { chat, library, schedules }

class _AssistantPageState extends State<AssistantPage> {
  void _refresh([VoidCallback? update]) => setState(update ?? () {});

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  late final _imageCache = widget.imageCache ?? AssistantImageCache();
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _sidebarSearch = TextEditingController();
  late final _scroll = AssistantOutputScroll(_refresh);
  String? _draftSession;
  bool _developmentModeSelected = false;
  _AssistantSidebarSection _sidebarSection = _AssistantSidebarSection.chat;
  bool get _librarySpaceSelected =>
      _sidebarSection == _AssistantSidebarSection.library;
  bool get _schedulesSelected =>
      _sidebarSection == _AssistantSidebarSection.schedules;
  bool get _showingSidebarUtility =>
      _sidebarSection != _AssistantSidebarSection.chat;
  bool get _showSchedulesSidebarEntry =>
      widget.controller.planningSchedules != null || _development.supported;
  bool _goalMode = false;
  String? _dismissedSlashText;
  bool _sidebarCollapsed = false;
  bool _planningInspectorCollapsed = false;
  late final DevelopmentModeController _development = widget.development;
  late final _developmentScroll = AssistantOutputScroll(
    _refresh,
    threshold: 80,
  );
  final _developmentWebController = DevelopmentWebSurfaceController();
  String? _developmentWebMountedUrl;
  String? _developmentDraftSession;
  SessionActivity? _lastActivity;
  late int _lastOutputRevision;

  late int _lastChromeSignature;

  static const _contentWidth = AppLayout.assistantPaneMaxWidth;
  static const _overlayCompactHeight = 440.0;
  List<AssistantAttachment> _attachments = const [];
  final _developmentAttachments = <DevelopmentPendingAttachment>[];
  bool _picking = false;
  PlanningMessageMode? _nextMessageMode;
  PlanningMessageMode get _sendingMode =>
      _nextMessageMode ?? widget.controller.planningMessageMode;
  AssistantVoiceController? _voice;
  AssistantChatReadAloud? _readAloud;
  bool _recordingVoice = false;
  String _voicePrefix = '';
  String _voiceSuffix = '';
  TextEditingValue? _voiceDraftBefore;
  String? _voiceInputError;
  String? _selectedConversationText;
  ValueChanged<bool>? _conversationVisibilityCallback;
  PendingRequestService? _pending;
  String _followUpVersion = '';

  List<PendingRequestSummary> get _followUps => [
    if (_pending case final pending?)
      for (final item in pending.summaries)
        if (_isFollowUp(item) && widget.controller.matchesConversation(item))
          item,
  ];

  void _pendingChanged() {
    final next = _followUps
        .map((item) => '${item.id}:${item.version}')
        .join('|');
    if (_followUpVersion == next) return;
    _followUpVersion = next;
    _scroll.output(changed: next.isNotEmpty);
  }

  void _controllerChanged() {
    if (_developmentModeSelected) {
      _development.updateModelConfig(widget.controller.providerCatalog);
      return;
    }
    final id = widget.controller.draftKey;
    final sessionChanged = id != _draftSession;
    if (sessionChanged || !widget.controller.isRunning) _nextMessageMode = null;
    if (sessionChanged) {
      _scroll.select(id);
      if (_recordingVoice) {
        unawaited(_cancelVoiceInput());
      }
      _draftSession = id;
      _voiceInputError = null;
      _input.text = widget.controller.draftFor(id);
      _attachments = widget.controller.attachmentsFor(id);
      if (_goalMode) {
        _goalMode = false;
        _dismissedSlashText = null;
        _refresh();
      }
    }
    final outputStructure = widget.controller.outputRevision;
    final outputChanged =
        !sessionChanged && outputStructure != _lastOutputRevision;
    _lastOutputRevision = outputStructure;
    _lastActivity = widget.controller.activity;
    _syncDraft();
    _scroll.output(changed: outputChanged);
    _syncChrome();
  }

  void _syncChrome() {
    final signature = _chromeSignature();
    if (signature == _lastChromeSignature) {
      return;
    }
    _lastChromeSignature = signature;
    setState(() {});
  }

  int _chromeSignature() {
    final controller = widget.controller;
    return Object.hash(
      controller.currentSessionId,
      controller.conversations,
      controller.pendingQueueCount,
      controller.isBusy,
      controller.isRunning,
      controller.planningMessageMode,
      controller.persona.name,
      controller.sessionTitle,
      Object.hash(
        controller.modelProfileId,
        controller.modelDisplayName,
        controller.reasoningEffort,
        Object.hashAll(controller.reasoningEfforts),
        controller.initialized,
      ),
      controller.errorMessage,
      controller.hasCredential,
      controller.memoryWarning,
      controller.unavailableReference,
      controller.reference,
      controller.needsOutcomeResolution,
      controller.compacting,
      controller.initializing,
      controller.hasUnsentDrafts,
    );
  }

  void _syncDraft() {
    if (_developmentModeSelected) {
      return;
    }
    final controller = widget.controller;
    if (!mounted || _draftSession != controller.draftKey) {
      return;
    }
    final draft = controller.draftFor(_draftSession);
    if (!_recordingVoice && _input.text != draft) {
      _input.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
    final files = controller.attachmentsFor(_draftSession);
    if (!identical(_attachments, files)) setState(() => _attachments = files);
  }

  void _liveActivityChanged() {
    if (!mounted || _developmentModeSelected) {
      return;
    }
    final activity = widget.controller.activity;
    final previous = _lastActivity;
    _lastActivity = activity;
    _scroll.output(
      changed:
          widget.controller.draftKey == _draftSession &&
          previous != null &&
          ((activity.text != previous.text && activity.text.isNotEmpty) ||
              (activity.thinking != previous.thinking &&
                  activity.thinking.isNotEmpty) ||
              (activity.toolName != previous.toolName &&
                  activity.toolName != null) ||
              activity.attempt > previous.attempt),
    );
  }

  @override
  void initState() {
    super.initState();
    _draftSession = widget.controller.draftKey;
    _lastActivity = widget.controller.activity;
    _lastOutputRevision = widget.controller.outputRevision;
    _lastChromeSignature = _chromeSignature();
    widget.controller.addListener(_controllerChanged);
    widget.controller.liveActivity.addListener(_liveActivityChanged);
    _development.addListener(_developmentChanged);
    _development.updateModelConfig(widget.controller.providerCatalog);
    _scroll.select(_draftSession);
    _input.text = widget.initialText ?? widget.controller.draft;
    if (widget.initialText != null) {
      widget.controller.saveDraft(_draftSession, _input.text);
    }
    widget.controller.draftChanges.addListener(_syncDraft);
    _attachments = widget.controller.attachmentsFor(_draftSession);
    _inputFocus.onKeyEvent = _handlePlanningKeyEvent;
    unawaited(widget.controller.initialize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AssistantScope.maybeOf(context);
    if (_pending != scope?.pendingRequests) {
      _pending?.removeListener(_pendingChanged);
      _pending = scope?.pendingRequests;
      _pending?.addListener(_pendingChanged);
    }
    final voice = scope?.voice;
    _readAloud = scope?.readAloud;
    if (_voice != voice) {
      _voice?.removeListener(_voiceChanged);
      _voice = voice;
      _voice?.addListener(_voiceChanged);
    }
  }

  void _saveActiveVoiceDraft(String text) {
    if (_developmentModeSelected) {
      _development.saveDraft(text);
    } else {
      widget.controller.saveDraft(_draftSession, text);
    }
  }

  Future<void> _startVoiceFor({required bool busy}) async {
    final voice = _voice;
    if (voice == null || voice.busy || voice.listening || busy) {
      return;
    }
    final before = _input.value;
    final selection = before.selection;
    final start = selection.isValid ? selection.start : before.text.length;
    final end = selection.isValid ? selection.end : before.text.length;
    _voiceDraftBefore = before;
    _voicePrefix = before.text.substring(0, start);
    _voiceSuffix = before.text.substring(end);
    _voiceInputError = null;
    _inputFocus.unfocus();
    _recordingVoice = true;
    await voice.start();
  }

  void _voiceChanged() {
    if (!mounted) {
      return;
    }
    final voice = _voice!;
    if (_recordingVoice) {
      final text = voice.text;
      if (text.isNotEmpty) {
        _input.value = TextEditingValue(
          text: '$_voicePrefix$text$_voiceSuffix',
          selection: TextSelection.collapsed(
            offset: _voicePrefix.length + text.length,
          ),
        );
        _saveActiveVoiceDraft(_input.text);
      }
      if (!voice.listening && !voice.busy) {
        _recordingVoice = false;
        _voiceInputError = voice.error;
        if (text.isEmpty) {
          _input.value = _voiceDraftBefore ?? _input.value;
        }
        _voiceDraftBefore = null;
        _saveActiveVoiceDraft(_input.text);
      }
    }
    setState(() {});
  }

  Future<void> _cancelVoiceInput() async {
    if (!_recordingVoice) {
      return;
    }
    _recordingVoice = false;
    _input.value = _voiceDraftBefore ?? _input.value;
    _voiceDraftBefore = null;
    _voiceInputError = null;
    _saveActiveVoiceDraft(_input.text);
    setState(() {});
    await _voice?.cancel();
  }

  @override
  void dispose() {
    _pending?.removeListener(_pendingChanged);
    _conversationVisibilityCallback?.call(false);
    widget.controller.removeListener(_controllerChanged);
    widget.controller.liveActivity.removeListener(_liveActivityChanged);
    widget.controller.draftChanges.removeListener(_syncDraft);
    if (_developmentModeSelected) {
      _development.saveDraft(_input.text);
    }
    _development.removeListener(_developmentChanged);
    _developmentWebController.dispose();
    _developmentScroll.dispose();
    if (_recordingVoice && _voiceDraftBefore != null) {
      _saveActiveVoiceDraft(_voiceDraftBefore!.text);
    }
    _voice?.removeListener(_voiceChanged);
    if (_recordingVoice) {
      unawaited(_voice?.cancel());
    }
    _input.dispose();
    _inputFocus.dispose();
    _sidebarSearch.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final visible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        !_showingSidebarUtility &&
        !_developmentModeSelected;
    final callback = visible
        ? AssistantScope.maybeOf(
            context,
          )?.onAssistantConversationVisibilityChanged
        : null;
    if (callback != _conversationVisibilityCallback) {
      _conversationVisibilityCallback?.call(false);
      _conversationVisibilityCallback = callback;
      callback?.call(true);
    }
    return CallbackShortcuts(
      bindings: _pageShortcuts(controller),
      child: Scaffold(
        key: _scaffoldKey,
        drawerEnableOpenDragGesture: false,
        drawer: _buildSidebarDrawer(controller),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              key: const Key('assistant-page-content'),
              constraints: BoxConstraints(maxWidth: _pageMaxWidth(context)),
              child: LayoutBuilder(
                builder: (context, box) {
                  final webActive = _developmentWebViewActive;
                  final wide = webActive
                      ? false
                      : _developmentModeSelected
                      ? _developmentSidebarFits(box.maxWidth)
                      : _useSidebar(box.maxWidth);
                  final sidebarVisible = wide && !_sidebarCollapsed;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wide)
                        AppAnimatedSize(
                          key: const Key('assistant-sidebar-pane'),
                          duration: AppMotion.navigation,
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            width: sidebarVisible
                                ? _sidebarWidth(box.maxWidth)
                                : AppMetrics.touchTargetMin,
                            child: sidebarVisible
                                ? _buildSidebar(controller)
                                : _buildCollapsedSidebar(),
                          ),
                        ),
                      Expanded(
                        child: Column(
                          children: [
                            if (!webActive)
                              if (widget.showBack || !wide)
                                _buildTopBar(
                                  wide: wide,
                                  compactActions: box.maxWidth < 520,
                                )
                              else
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    AppLayout.horizontalPadding(context),
                                    AppLayout.horizontalPadding(context),
                                    AppLayout.horizontalPadding(context),
                                    0,
                                  ),
                                  child: LayoutBuilder(
                                    builder: (context, headerBox) =>
                                        AppPageHeader(
                                          title: _librarySpaceSelected
                                              ? '资料空间'
                                              : _schedulesSelected
                                              ? '定时任务'
                                              : _developmentModeSelected
                                              ? '开发'
                                              : controller.persona.name,
                                          subtitle: _librarySpaceSelected
                                              ? const Text(
                                                  '支持存储任意格式文件与文档',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                )
                                              : _schedulesSelected
                                              ? const Text(
                                                  '规划与开发定时任务统一管理',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                )
                                              : _pageSubtitle(controller),
                                          action: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: _activeHeaderActions(
                                              showNew: _sidebarCollapsed,
                                              compact: headerBox.maxWidth < 520,
                                            ),
                                          ),
                                        ),
                                  ),
                                ),
                            Expanded(
                              child: SafeArea(
                                top: webActive,
                                left: false,
                                right: false,
                                bottom: false,
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      top:
                                          webActive &&
                                              developmentWebSurfaceUsesNativeWindow
                                          ? 64
                                          : 0,
                                      child: _buildConversationSlot(controller),
                                    ),
                                    if (webActive)
                                      Positioned(
                                        top: AppMetrics.spaceSm,
                                        left: AppMetrics.spaceSm,
                                        right: AppMetrics.spaceSm,
                                        child: Center(
                                          child: DevelopmentWebPill(
                                            onBack: widget.showBack
                                                ? _handleBack
                                                : null,
                                            onSwitchToNative: () =>
                                                _setDevelopmentViewMode(
                                                  DevelopmentViewMode.native,
                                                ),
                                            onReload: _developmentWebController
                                                .reload,
                                            onOpenExternal: () => unawaited(
                                              _openDevelopmentExternalBrowser(),
                                            ),
                                            onOpenSettings: _openSettings,
                                            modeMenu: _buildCompactModeMenu(),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar({required bool wide, required bool compactActions}) {
    final title = _librarySpaceSelected
        ? '资料空间'
        : _schedulesSelected
        ? '定时任务'
        : _developmentModeSelected
        ? (_development.currentSessionTitle ?? '开发')
        : widget.controller.currentSessionId == null
        ? widget.controller.persona.name
        : widget.controller.sessionTitle;
    return AppTopBar(
      title: title,
      titleWidget: wide
          ? null
          : Row(
              children: [
                _buildSidebarDrawerButton(),
                // 文字入口只包住标题和模式，长标题仍可在剩余宽度内省略。
                Flexible(child: _buildCompactModeMenu(title: title)),
              ],
            ),
      showBackButton: widget.showBack && !wide,
      onBack: _handleBack,
      maxContentWidth: _pageMaxWidth(context),
      actions: [
        ..._activeHeaderActions(
          showNew: !wide || _sidebarCollapsed,
          compact: compactActions,
        ),
      ],
    );
  }

  Widget _pageSubtitle(AssistantController controller) {
    final text = _developmentModeSelected
        ? [
            if (_development.currentSessionTitle != null)
              _development.currentSessionTitle!,
            if (_development.workspacePath.isNotEmpty)
              _development.workspacePath,
            _development.modelDisplayName,
          ].join(' · ')
        : '${controller.sessionTitle} · ${controller.modelDisplayName}';
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium,
    );
  }

  Widget _buildPlanningConversation(AssistantController controller) {
    final padding = AppLayout.assistantReadingPadding(context);
    final pending = AssistantScope.maybeOf(context)?.pendingRequests;
    return DesktopDropOverlay(
      onDropFiles: (paths, {required pasteAsText}) =>
          unawaited(_ingestFilePaths(paths, pasteTextIntoInput: pasteAsText)),
      onDropText: (text) {
        insertTextAtCursor(
          _input,
          text,
          onChanged: (next) {
            _voiceInputError = null;
            controller.saveDraft(_draftSession, next);
          },
        );
        _inputFocus.requestFocus();
      },
      child: LayoutBuilder(
        builder: (context, viewport) {
          final hasInspector =
              controller.activePlanningGoal != null ||
              controller.pendingQueueCount > 0;
          final widePanelAvailable = viewport.maxWidth >= 1040 && hasInspector;
          final showWidePanel =
              widePanelAvailable && !_planningInspectorCollapsed;
          final conversation = Column(
            children: [
              if (controller.reference != null)
                _ReferenceBanner(controller: controller),
              if (controller.unavailableReference != null)
                Padding(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  child: Text(
                    controller.unavailableReference!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (controller.memoryWarning != null)
                Semantics(
                  key: const Key('assistant-memory-warning'),
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceMd),
                    child: Text(
                      controller.memoryWarning!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              if (controller.errorMessage != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    AppMetrics.spaceSm,
                    padding,
                    0,
                  ),
                  child: _ErrorBanner(
                    controller: controller,
                    onSettings: _openSettings,
                  ),
                ),
              if (controller.initialized && !controller.hasCredential)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    AppMetrics.spaceSm,
                    padding,
                    0,
                  ),
                  child: _CredentialBanner(
                    hasModel: controller.isProfileSelectable(
                      controller.modelProfileId,
                    ),
                    onPressed: _openModelSettings,
                  ),
                ),
              Expanded(
                child: ListenableBuilder(
                  listenable: pending == null
                      ? controller
                      : Listenable.merge([controller, pending]),
                  builder: (context, _) {
                    if (controller.initializing &&
                        controller.transcript.isEmpty) {
                      return const Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: '正在初始化助手',
                        ),
                      );
                    }
                    return _buildConversation(controller, _followUps);
                  },
                ),
              ),
              if (controller.needsOutcomeResolution)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: _OutcomePendingBanner(
                    onNewSession: controller.isBusy ? null : _newSession,
                  ),
                ),
              if (pending == null)
                _ProactiveInboxBanner(controller: controller, padding: padding),
              if (pending != null)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: PendingRequestStrip(
                    service: pending,
                    matches: (item) =>
                        !_isFollowUp(item) &&
                        controller.matchesConversation(item),
                    onOpen: () => _openPendingCenter(context),
                    onReview: (item) =>
                        unawaited(_openPendingTarget(context, item)),
                  ),
                ),
              if (controller.executionProgressListenable case final exec?)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: PlanningExecutionBanner(
                    progressListenable: exec,
                    onCancel: controller.cancelDelegatedExecution,
                  ),
                ),
              if (!showWidePanel && hasInspector)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: padding),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlanningGoalCard(
                        controller: controller,
                        collapsible: true,
                        onEditGoal: () =>
                            _editPlanningGoalInComposer(controller),
                      ),
                      PlanningQueueBar(controller: controller),
                    ],
                  ),
                ),
              _buildComposer(controller),
            ],
          );

          final centeredConversation = Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: AppLayout.assistantReadingMaxWidth + 2 * padding,
              ),
              child: conversation,
            ),
          );

          if (!widePanelAvailable) return centeredConversation;

          final appColors = context.appColors;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: centeredConversation),
              VerticalDivider(width: 1, color: appColors.hairline),
              if (showWidePanel)
                SizedBox(
                  key: const Key('planning-wide-inspector'),
                  width: 332,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppMetrics.spaceMd,
                          AppMetrics.spaceSm,
                          AppMetrics.spaceSm,
                          AppMetrics.spaceXs,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '任务推进与队列',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const Spacer(),
                            IconButton(
                              key: const Key(
                                'planning-wide-inspector-collapse',
                              ),
                              tooltip: '收起侧栏',
                              icon: const Icon(Icons.chevron_right_rounded),
                              onPressed: () => setState(
                                () => _planningInspectorCollapsed = true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(
                            AppMetrics.spaceMd,
                            0,
                            AppMetrics.spaceMd,
                            AppMetrics.spaceMd,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PlanningGoalCard(
                                controller: controller,
                                collapsible: false,
                                onEditGoal: () =>
                                    _editPlanningGoalInComposer(controller),
                              ),
                              PlanningQueueBar(
                                controller: controller,
                                initiallyExpanded: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: IconButton(
                      key: const Key('planning-wide-inspector-expand'),
                      tooltip: '展开目标与队列侧栏',
                      icon: const Icon(Icons.chevron_left_rounded),
                      onPressed: () =>
                          setState(() => _planningInspectorCollapsed = false),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _activeHeaderActions({
    required bool showNew,
    required bool compact,
  }) => _developmentModeSelected && !_showingSidebarUtility
      ? _developmentHeaderActions(showNew, compact)
      : _headerActions(showNew, compact);

  Widget _buildSidebar(AssistantController controller) {
    final appColors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: appColors.card,
        border: Border(
          right: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: SafeArea(
        top: true,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceMd,
            AppMetrics.spaceSm,
            AppMetrics.spaceMd,
            AppMetrics.spaceXl,
          ),
          child: _buildSidebarBody(controller, inDrawer: false),
        ),
      ),
    );
  }

  Widget _buildSidebarDrawer(AssistantController controller) {
    final appColors = context.appColors;
    final width = (MediaQuery.sizeOf(context).width * .84).clamp(272.0, 340.0);
    return Drawer(
      key: const Key('assistant-sidebar-drawer'),
      width: width,
      backgroundColor: appColors.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceMd,
            AppMetrics.spaceSm,
            AppMetrics.spaceMd,
            AppMetrics.spaceXl,
          ),
          child: _buildSidebarBody(controller, inDrawer: true),
        ),
      ),
    );
  }

  Widget _buildSidebarBody(
    AssistantController controller, {
    required bool inDrawer,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: AppMetrics.touchTargetMin,
          child: Row(
            children: [
              if (!inDrawer && widget.showBack)
                AppBackButton(onPressed: _handleBack),
              if (inDrawer)
                Padding(
                  padding: const EdgeInsets.only(left: AppMetrics.spaceXs),
                  child: Text(
                    '会话',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              const Spacer(),
              if (inDrawer && !_developmentModeSelected && _readAloud != null)
                _assistantSettingsButton(inDrawer: true),
              IconButton(
                key: Key(
                  inDrawer
                      ? 'assistant-sidebar-drawer-close'
                      : 'assistant-sidebar-collapse',
                ),
                tooltip: '收起会话侧栏',
                onPressed: inDrawer
                    ? _closeSidebarDrawer
                    : () => setState(() => _sidebarCollapsed = true),
                icon: const Icon(Icons.keyboard_double_arrow_left_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        SizedBox(height: AppMetrics.touchTargetMin, child: _buildModePill()),
        if (controller.library != null || _showSchedulesSidebarEntry) ...[
          const SizedBox(height: AppMetrics.spaceSm),
          if (controller.library != null)
            _buildSidebarNavItem(
              key: const Key('assistant-sidebar-library'),
              icon: Icons.folder_copy_outlined,
              label: '资料空间',
              selected: _librarySpaceSelected,
              onTap: () {
                if (inDrawer) _closeSidebarDrawer();
                _inputFocus.unfocus();
                setState(
                  () => _sidebarSection = _librarySpaceSelected
                      ? _AssistantSidebarSection.chat
                      : _AssistantSidebarSection.library,
                );
              },
            ),
          if (controller.library != null && _showSchedulesSidebarEntry)
            const SizedBox(height: 2),
          if (_showSchedulesSidebarEntry)
            _buildSidebarNavItem(
              key: const Key('assistant-sidebar-schedules'),
              icon: Icons.schedule_send_outlined,
              label: '定时任务',
              selected: _schedulesSelected,
              onTap: () {
                if (inDrawer) _closeSidebarDrawer();
                _inputFocus.unfocus();
                setState(
                  () => _sidebarSection = _schedulesSelected
                      ? _AssistantSidebarSection.chat
                      : _AssistantSidebarSection.schedules,
                );
              },
            ),
          const SizedBox(height: AppMetrics.spaceXs),
        ] else
          const SizedBox(height: AppMetrics.spaceSm),
        if (_developmentModeSelected)
          Expanded(
            child: _buildDevelopmentSidebarContent(closeDrawer: inDrawer),
          )
        else ...[
          AssistantSessionToolbar(
            search: _sidebarSearch,
            searchKey: const Key('assistant-sidebar-search-input'),
            onNew: controller.isBusy
                ? null
                : () {
                    if (inDrawer) {
                      _closeSidebarDrawer();
                    }
                    unawaited(_newSession());
                  },
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _sidebarSearch,
              builder: (context, value, _) => _sidebarConversations(
                controller,
                value.text,
                closeDrawer: inDrawer,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSidebarDrawerButton() => IconButton(
    key: const Key('assistant-sidebar-open'),
    tooltip: '会话侧栏',
    onPressed: _openSidebarDrawer,
    icon: const Icon(Icons.menu_open_rounded),
  );

  void _openSidebarDrawer() {
    _inputFocus.unfocus();
    _scaffoldKey.currentState?.openDrawer();
  }

  void _closeSidebarDrawer() {
    final scaffold = _scaffoldKey.currentState;
    if (scaffold != null && scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
    }
  }

  static const _modeLabels = {false: '规划', true: '开发'};
  static const _modeIcons = {
    false: Icons.event_note_rounded,
    true: Icons.code_rounded,
  };

  Widget _buildModePill() {
    return SizedBox(
      height: AppMetrics.touchTargetMin,
      child: AppSegmentedControl<bool>(
        key: const Key('assistant-mode-switch'),
        pill: true,
        options: _modeLabels,
        icons: _modeIcons,
        selected: _developmentModeSelected,
        onSelected: _selectMode,
      ),
    );
  }

  Widget _buildCompactModeMenu({Key? key, ButtonStyle? style, String? title}) {
    final selected = _developmentModeSelected;
    final label = _modeLabels[selected]!;
    final theme = Theme.of(context);
    return AppMenuButton<bool>(
      key: key ?? const Key('assistant-mode-switch-compact'),
      tooltip: '当前模式：$label',
      onSelected: _selectMode,
      itemBuilder: (context) => [
        for (final entry in _modeLabels.entries)
          AppMenuItem<bool>(
            value: entry.key,
            selected: selected == entry.key,
            label: entry.value,
            icon: _modeIcons[entry.key],
          ),
      ],
      style: style,
      icon: title == null ? Icon(_modeIcons[selected]) : null,
      child: title == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: context.appColors.primary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(
                        Icons.expand_more_rounded,
                        size: AppMetrics.iconSm,
                        color: context.appColors.primary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildSidebarNavItem({
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final appColors = context.appColors;
    return AppInteractiveSurface(
      key: key,
      selected: selected,
      selectedColor: appColors.primarySoft.withValues(alpha: .65),
      showHoverWhenSelected: false,
      minHeight: AppMetrics.controlSurfaceMinHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      borderRadius: AppMetrics.radiusSm,
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            icon,
            size: AppMetrics.iconSm,
            color: selected ? appColors.primary : appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: selected ? appColors.primary : appColors.textPrimary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _referenceLibraryFileFromSpace(Map<String, Object?> file) =>
      _referenceLibraryFilesFromSpace([file]);

  void _referenceLibraryFilesFromSpace(List<Map<String, Object?>> files) {
    if (files.isEmpty) return;
    final controller = widget.controller;
    if (_developmentModeSelected) {
      _selectMode(false);
    }
    setState(() => _sidebarSection = _AssistantSidebarSection.chat);
    controller.addAttachments([
      for (final file in files) libraryReference(file),
    ], target: controller.draftKey);
    _inputFocus.requestFocus();
    final label = files.length == 1
        ? '已引用到对话：${files.first['name']}'
        : '已引用 ${files.length} 个文件到对话';
    showAppNotice(context, label);
  }

  void _selectMode(bool selected) {
    if (selected == _developmentModeSelected && !_showingSidebarUtility) {
      return;
    }
    if (selected == _developmentModeSelected && _showingSidebarUtility) {
      setState(() => _sidebarSection = _AssistantSidebarSection.chat);
      return;
    }
    if (_recordingVoice) {
      unawaited(_cancelVoiceInput());
    }
    if (_developmentModeSelected) {
      _development.saveDraft(_input.text);
    } else {
      widget.controller.saveDraft(_draftSession, _input.text);
    }
    _inputFocus.unfocus();
    setState(() {
      _nextMessageMode = null;
      _developmentModeSelected = selected;
      _sidebarSection = _AssistantSidebarSection.chat;
      _goalMode = false;
      _dismissedSlashText = null;
      _sidebarSearch.clear();
      if (selected) {
        _developmentDraftSession = _development.currentSessionId;
        _loadDevelopmentDraft();
        _development.updateModelConfig(widget.controller.providerCatalog);
        _developmentScroll.select(_developmentDraftSession);
      } else {
        _developmentAttachments.clear();
        _draftSession = widget.controller.draftKey;
        _input.value = TextEditingValue(
          text: widget.controller.draftFor(_draftSession),
          selection: TextSelection.collapsed(
            offset: widget.controller.draftFor(_draftSession).length,
          ),
        );
        _attachments = widget.controller.attachmentsFor(_draftSession);
      }
    });
    if (selected) {
      unawaited(
        _development.activate(config: widget.controller.providerCatalog),
      );
      _developmentScroll.restore();
    } else {
      _scroll.select(_draftSession);
    }
  }

  Widget _sidebarConversations(
    AssistantController controller,
    String query, {
    bool closeDrawer = false,
  }) {
    final conversations = controller.conversations
        .where((item) => assistantConversationMatches(item, query))
        .toList();
    final folders = <String?, List<AssistantConversationSummary>>{};
    for (final item in conversations) {
      folders.putIfAbsent(item.folderName, () => []).add(item);
    }
    return AssistantSessionList(
      itemKeyPrefix: 'assistant-sidebar',
      searching: query.trim().isNotEmpty,
      emptyLabel: query.trim().isEmpty ? '还没有会话' : '没有匹配的会话',
      groups: [
        for (final group in folders.entries)
          AssistantSessionGroup(
            id: group.key ?? '',
            label: group.key ?? '未分组会话',
            onNew: group.key == null || controller.isBusy
                ? null
                : () {
                    if (closeDrawer) {
                      _closeSidebarDrawer();
                    }
                    unawaited(_newSession(folderName: group.key));
                  },
            entries: [
              for (final item in group.value)
                () {
                  final isCurrent = item.id == controller.currentSessionId;
                  final canTap =
                      !controller.isBusy ||
                      (_showingSidebarUtility && isCurrent);
                  return AssistantSessionEntry(
                    id: item.id,
                    title: item.title,
                    timeLabel: assistantConversationTimeLabel(item),
                    selected: !_showingSidebarUtility && isCurrent,
                    enabled: canTap,
                    onTap: !canTap
                        ? null
                        : () {
                            if (closeDrawer) {
                              _closeSidebarDrawer();
                            }
                            unawaited(_selectConversation(item.id));
                          },
                    onMove: () =>
                        moveAssistantConversation(context, controller, item),
                    onRename: () => _renameConversation(item),
                    onDelete: () => _deleteConversation(item),
                  );
                }(),
            ],
          ),
      ],
    );
  }

  Future<void> _renameConversation(
    AssistantConversationSummary conversation,
  ) async {
    final title = await showAssistantRenameDialog(
      context,
      initialTitle: conversation.title,
    );
    if (title == null || !mounted) {
      return;
    }
    try {
      await widget.controller.renameConversation(conversation.id, title);
    } catch (error) {
      if (!mounted) {
        return;
      }
      showAppNotice(context, userErrorMessage(error, fallback: '会话操作未完成，请重试'));
    }
  }

  Future<void> _deleteConversation(
    AssistantConversationSummary conversation,
  ) async {
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除这段会话？',
      message: '只删除“${conversation.title}”的聊天记录，不会删除任务、目标或执行事实。',
      cancelText: '保留会话',
      confirmText: '删除会话',
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      await widget.controller.deleteConversation(conversation.id);
    } catch (error) {
      if (!mounted) {
        return;
      }
      showAppNotice(context, userErrorMessage(error, fallback: '会话操作未完成，请重试'));
    }
  }

  Future<void> _selectConversation(String id) async {
    if (_showingSidebarUtility) {
      setState(() => _sidebarSection = _AssistantSidebarSection.chat);
    }
    if (id == widget.controller.currentSessionId) return;
    try {
      await widget.controller.openConversation(id);
    } catch (_) {
      if (mounted) {
        showAppNotice(context, '会话暂时无法打开，请重试');
      }
    }
  }

  bool _useSidebar(double width) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    if (defaultTargetPlatform == TargetPlatform.windows &&
        size.height < _overlayCompactHeight) {
      return false;
    }
    return width >= AppLayout.assistantSidebarBreakpoint * textScale;
  }

  Widget _buildCollapsedSidebar() {
    final appColors = context.appColors;
    return DecoratedBox(
      key: const Key('assistant-sidebar-collapsed'),
      decoration: BoxDecoration(
        color: appColors.card,
        border: Border(
          right: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: SafeArea(
        top: true,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
          child: Column(
            children: [
              if (widget.showBack) AppBackButton(onPressed: _handleBack),
              const SizedBox(height: AppMetrics.spaceXs),
              IconButton(
                key: const Key('assistant-sidebar-expand'),
                tooltip: '展开会话侧栏',
                onPressed: () => setState(() => _sidebarCollapsed = false),
                icon: const Icon(Icons.keyboard_double_arrow_right_rounded),
              ),
              const Divider(height: AppMetrics.spaceLg),
              _buildCompactModeMenu(
                key: const Key('assistant-sidebar-collapsed-mode'),
                style: AppTheme.surfaceIconButtonStyle(
                  context,
                  backgroundColor: _showingSidebarUtility
                      ? null
                      : appColors.primarySoft,
                  foregroundColor: _showingSidebarUtility
                      ? appColors.textSecondary
                      : appColors.primary,
                ),
              ),
              if (widget.controller.library != null) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                IconButton(
                  key: const Key('assistant-sidebar-collapsed-library'),
                  tooltip: '资料空间',
                  onPressed: () {
                    _inputFocus.unfocus();
                    setState(
                      () => _sidebarSection = _librarySpaceSelected
                          ? _AssistantSidebarSection.chat
                          : _AssistantSidebarSection.library,
                    );
                  },
                  style: AppTheme.surfaceIconButtonStyle(
                    context,
                    backgroundColor: _librarySpaceSelected
                        ? appColors.primarySoft
                        : null,
                    foregroundColor: _librarySpaceSelected
                        ? appColors.primary
                        : appColors.textSecondary,
                  ),
                  icon: const Icon(
                    Icons.folder_copy_outlined,
                    size: AppMetrics.iconMd,
                  ),
                ),
              ],
              if (_showSchedulesSidebarEntry) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                IconButton(
                  key: const Key('assistant-sidebar-collapsed-schedules'),
                  tooltip: '定时任务',
                  onPressed: () {
                    _inputFocus.unfocus();
                    setState(
                      () => _sidebarSection = _schedulesSelected
                          ? _AssistantSidebarSection.chat
                          : _AssistantSidebarSection.schedules,
                    );
                  },
                  style: AppTheme.surfaceIconButtonStyle(
                    context,
                    backgroundColor: _schedulesSelected
                        ? appColors.primarySoft
                        : null,
                    foregroundColor: _schedulesSelected
                        ? appColors.primary
                        : appColors.textSecondary,
                  ),
                  icon: const Icon(
                    Icons.schedule_send_outlined,
                    size: AppMetrics.iconMd,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  double _pageMaxWidth(BuildContext context) => _developmentWebViewActive
      ? double.infinity
      : pageContentMaxWidth(context, _contentWidth);

  double _sidebarWidth(double availableWidth) {
    final factor = UiScaleScope.factorOf(context);
    final scaled = (availableWidth * .18).clamp(248.0 * factor, 288.0 * factor);
    return scaled.clamp(240.0, 400.0).toDouble();
  }

  Future<void> _selectPlanningModel(String selected) async {
    final controller = widget.controller;
    final sessionId = controller.currentSessionId;
    if (!mounted ||
        _developmentModeSelected ||
        sessionId != controller.currentSessionId ||
        controller.configuring ||
        controller.needsOutcomeResolution) {
      return;
    }
    try {
      if (sessionId == null) {
        await controller.setDefaultModels(
          main: selected,
          summary: controller.providerCatalog.selection.summaryProfileId,
        );
      } else {
        await controller.selectSessionModel(selected);
      }
      if (mounted && controller.isRunning) {
        _showNotice('模型已选好，将在当前生成结束后用于下一轮');
      }
    } catch (error) {
      if (mounted) {
        showAppNotice(
          context,
          userErrorMessage(error, fallback: '模型切换未完成，请重试'),
        );
      }
    }
  }

  Future<void> _switchModel() async {
    await _openModelSettings();
  }

  Widget _replyBubble(
    AssistantMessage message,
    ContentBlock block,
    String key,
    bool streaming,
    AssistantMarkdownSlice? slice,
    bool first,
    bool last,
    Widget? interaction,
  ) => _MessageBubble(
    interaction: interaction,
    replyText: interaction == null
        ? null
        : widget.controller.readableReply(message),
    key: ValueKey(key),
    message: message,
    imageCache: _imageCache,
    visibleContent: [block],
    isUser: false,
    streaming: streaming,
    markdownSlice: slice,
    firstSlice: first,
    lastSlice: last,
    onShowActions: last && !widget.controller.isBusy
        ? (anchor) => _showMessageActions(anchor, message)
        : null,
    onDownloadText: last
        ? (value) => unawaited(_downloadTextAsFile(value, extension: 'txt'))
        : null,
    onLinkTap: widget.controller.library != null ? _handleChatLink : null,
    onOpenLibraryFile: widget.controller.library != null
        ? _openLibraryFile
        : null,
    onExportLibraryFile: widget.controller.library != null
        ? _exportLibraryFile
        : null,
  );

  String? get _latestAssistantId => widget.controller.transcript.reversed
      .whereType<AssistantMessage>()
      .firstOrNull
      ?.id;

  Future<void> _showMessageActions(
    BuildContext anchor,
    AgentMessage message,
  ) async {
    final controller = widget.controller;
    if (controller.isBusy) {
      return;
    }
    final isUser = message is UserMessage;
    final isLatestAssistant =
        message is AssistantMessage && message.id == _latestAssistantId;
    final choice = await showAppActions<String>(anchor, [
      const AppMenuAction(
        'copy',
        '复制内容',
        Icons.copy_rounded,
        key: Key('assistant-copy-message'),
      ),
      const AppMenuAction(
        'download_txt',
        '下载为文本 (.txt)',
        Icons.download_outlined,
        key: Key('assistant-download-txt'),
      ),
      const AppMenuAction(
        'download_md',
        '下载为 Markdown (.md)',
        Icons.article_outlined,
        key: Key('assistant-download-md'),
      ),
      if (isUser)
        const AppMenuAction(
          'edit',
          '编辑后重发',
          Icons.edit_outlined,
          key: Key('assistant-edit-resend'),
        ),
      if (isLatestAssistant)
        const AppMenuAction(
          'regenerate',
          '重新回答',
          Icons.refresh_rounded,
          key: Key('assistant-regenerate'),
        ),
      const AppMenuAction(
        'branch',
        '从这里分支',
        Icons.call_split,
        key: Key('assistant-branch-message'),
        subtitle: '保留原会话',
      ),
    ]);
    if (!mounted || choice == null) {
      return;
    }
    if (choice == 'copy') {
      await _copyMessageText(message);
      return;
    }
    if (choice == 'download_txt' || choice == 'download_md') {
      final text = _messageText(message);
      await _downloadTextAsFile(
        text,
        extension: choice == 'download_md' ? 'md' : 'txt',
      );
      return;
    }
    if (choice == 'edit' && message is UserMessage) {
      await _editUserMessage(message);
    } else if (choice == 'regenerate') {
      await _runAssistantAction(controller.regenerateLastAnswer);
    } else if (choice == 'branch') {
      await _runAssistantAction(() async {
        await controller.branchFromMessage(message.id);
        return null;
      });
    }
  }

  Future<void> _downloadTextAsFile(
    String text, {
    required String extension,
  }) async {
    final content = text.trim();
    if (content.isEmpty) return;
    final ports = PlatformPortsScope.maybeOf(context);
    final messenger = AppNotice.maybeOf(context);
    if (ports == null) {
      messenger?.show('当前环境不支持导出文件');
      return;
    }
    final firstLine = content
        .split('\n')
        .map((line) => line.replaceFirst(RegExp(r'^#+\s*'), '').trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '书祺回复');
    final safeBase = firstLine
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    final shortBase = safeBase.runes.length > 36
        ? String.fromCharCodes(safeBase.runes.take(36))
        : safeBase;
    final fileName = '${shortBase.isEmpty ? '书祺回复' : shortBase}.$extension';
    try {
      final saved = await ports.fileExport.saveText(fileName, content);
      if (saved != null && messenger != null) {
        messenger.show(saved);
      }
    } catch (error) {
      messenger?.show(userErrorMessage(error, fallback: '导出失败，请重试'));
    }
  }

  Future<bool> _handleChatLink(String href) async {
    final trimmed = href.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return false;
    }
    final library = widget.controller.library;
    if (library == null) return false;
    var decoded = trimmed;
    try {
      decoded = Uri.decodeFull(trimmed);
    } catch (_) {}
    var candidate = decoded;
    for (final prefix in [
      'library://',
      'sandbox://',
      'sandbox:/',
      'file:///',
    ]) {
      if (candidate.toLowerCase().startsWith(prefix)) {
        candidate = candidate.substring(prefix.length);
        break;
      }
    }
    candidate = candidate.split('?').first.split('#').first.trim();
    if (candidate.isEmpty) return false;
    final basename = candidate.split(RegExp(r'[/\\]')).last.trim();
    try {
      final info = await library.describe(candidate);
      final fileId = info['fileId'];
      final name = info['name'];
      if (fileId is String && fileId.isNotEmpty && mounted) {
        _openLibraryFile(
          fileId,
          name is String && name.isNotEmpty ? name : fileId,
        );
        return true;
      }
    } catch (_) {}
    if (basename.isNotEmpty) {
      try {
        final page = await library.list(0, query: basename);
        final files = (page['files'] as List? ?? const [])
            .whereType<Map<Object?, Object?>>();
        for (final file in files) {
          final fileId = file['fileId'];
          final name = file['name'];
          if (fileId is String &&
              name is String &&
              (fileId == candidate ||
                  name.toLowerCase() == basename.toLowerCase())) {
            if (mounted) _openLibraryFile(fileId, name);
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }

  void _openLibraryFile(String fileId, String name) {
    final library = widget.controller.library;
    if (library == null) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlanningLibraryReaderPage(
            library: library,
            id: fileId,
            title: name,
          ),
        ),
      ),
    );
  }

  void _exportLibraryFile(String fileId) {
    final library = widget.controller.library;
    if (library == null) return;
    unawaited(exportLibraryFileWithFeedback(context, library, fileId));
  }

  String _messageText(AgentMessage message) {
    if (message is AssistantMessage) {
      return widget.controller.readableReply(message);
    }
    return stripInteractionAnswerEnvelope(
      message.content
          .whereType<TextBlock>()
          .where((block) => AssistantAttachment.textFile(block) == null)
          .map((block) => block.text)
          .join('\n'),
    );
  }

  Future<void> _copyMessageText(AgentMessage message) async {
    final text = _messageText(message);
    if (text.isEmpty) {
      return;
    }
    var feedback = '已复制内容';
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      feedback = '复制失败，请重试';
    }
    if (!mounted) {
      return;
    }
    showAppNotice(context, feedback);
  }

  Future<void> _editUserMessage(UserMessage message) async {
    final originalText = _messageText(message);
    final text = await showAppDialog<String>(
      context: context,
      builder: (_) => _EditMessageDialog(initialText: originalText),
    );
    if (!mounted || text == null || text.trim().isEmpty) {
      return;
    }
    final blocks = <ContentBlock>[
      for (final block in message.content)
        if (block is! TextBlock || AssistantAttachment.textFile(block) != null)
          block,
      TextBlock(text: text.trim()),
    ];
    await _runAssistantAction(
      () => widget.controller.editAndResend(
        message.id,
        UserMessage.withContent(content: blocks),
      ),
    );
  }

  Future<void> _runAssistantAction(
    Future<AgentRunResult?> Function() action,
  ) async {
    try {
      await action();
      if (!mounted) {
        return;
      }
      final error = widget.controller.errorMessage;
      if (error != null) {
        showAppNotice(context, error);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      showAppNotice(context, userErrorMessage(error, fallback: '操作未完成，请重试'));
    }
  }

  Widget _assistantSettingsButton({bool inDrawer = false}) => IconButton(
    key: Key(inDrawer ? 'assistant-drawer-settings' : 'assistant-settings'),
    tooltip: '助手设置',
    onPressed: () {
      if (inDrawer) _closeSidebarDrawer();
      _openSettings();
    },
    icon: const Icon(Icons.settings_outlined),
  );

  List<Widget> _headerActions(bool showNew, bool compact) {
    final reader = _showingSidebarUtility ? null : _readAloud;
    final voiceCall = _showingSidebarUtility
        ? null
        : AssistantScope.maybeOf(context)?.voiceCall;
    return [
      if (showNew)
        IconButton(
          key: const Key('assistant-new-session'),
          tooltip: '新会话',
          onPressed: widget.controller.isBusy ? null : _newSession,
          icon: const Icon(Icons.add_comment_outlined),
        ),
      if (voiceCall != null)
        ListenableBuilder(
          listenable: voiceCall,
          builder: (context, _) => IconButton(
            key: const Key('assistant-voice-call-button'),
            tooltip: voiceCall.active ? '查看语音通话' : '语音通话',
            isSelected: voiceCall.active,
            onPressed: () => unawaited(_openVoiceCallSheet(voiceCall)),
            selectedIcon: Icon(
              Icons.phone_in_talk_rounded,
              color: context.appColors.primary,
            ),
            icon: const Icon(Icons.phone_in_talk_outlined),
          ),
        ),
      if (reader == null || !compact) _assistantSettingsButton(),
      if (reader != null)
        ListenableBuilder(
          listenable: reader,
          builder: (context, _) => IconButton(
            key: const Key('assistant-read-aloud'),
            tooltip: reader.enabled ? '关闭语音朗读' : '开启语音朗读',
            isSelected: reader.enabled,
            onPressed: () => unawaited(reader.setEnabled(!reader.enabled)),
            selectedIcon: Icon(
              Icons.volume_up_rounded,
              color: context.appColors.primary,
            ),
            icon: const Icon(Icons.volume_off_rounded),
          ),
        ),
    ];
  }

  Future<void> _openVoiceCallSheet(AssistantVoiceCall call) async {
    if (!call.active) {
      unawaited(call.start());
    }
    if (!mounted) return;
    await showAdaptiveSheet<void>(
      context: context,
      backgroundColor: context.appColors.card,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: call,
          builder: (context, _) {
            final theme = Theme.of(context);
            final statusLabel = switch (call.phase) {
              AssistantCallPhase.idle => '已挂断',
              AssistantCallPhase.starting => '正在连接…',
              AssistantCallPhase.listening => '正在聆听…',
              AssistantCallPhase.transcribing => '正在识别语音…',
              AssistantCallPhase.speaking => '正在播报回复…',
              AssistantCallPhase.error => call.error ?? '通话发生异常',
            };
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AppDialogHeader(
                  title: Text('语音通话'),
                  bottomGap: AppMetrics.spaceSm,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.dialogHorizontalPadding,
                    0,
                    AppMetrics.dialogHorizontalPadding,
                    AppMetrics.dialogBottomPadding,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        statusLabel,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: call.phase == AssistantCallPhase.error
                              ? context.appColors.error
                              : context.appColors.textSecondary,
                        ),
                      ),
                      if (call.transcript.trim().isNotEmpty) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        Text(
                          '你：${call.transcript}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (call.reply.trim().isNotEmpty) ...[
                        const SizedBox(height: AppMetrics.spaceXs),
                        Text(
                          '助手：${call.reply}',
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: AppMetrics.spaceLg),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceEvenly,
                        spacing: AppMetrics.spaceMd,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          OutlinedButton.icon(
                            onPressed: call.active
                                ? () => unawaited(call.setMuted(!call.muted))
                                : null,
                            icon: Icon(
                              call.muted
                                  ? Icons.mic_off_outlined
                                  : Icons.mic_outlined,
                            ),
                            label: Text(call.muted ? '取消静音' : '静音'),
                          ),
                          OutlinedButton.icon(
                            onPressed: call.active
                                ? () =>
                                      unawaited(call.setSpeaker(!call.speaker))
                                : null,
                            icon: Icon(
                              call.speaker
                                  ? Icons.volume_up_outlined
                                  : Icons.volume_off_outlined,
                            ),
                            label: Text(call.speaker ? '扬声器' : '听筒'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              if (call.active) {
                                await call.hangUp();
                              }
                              if (sheetContext.mounted) {
                                Navigator.of(sheetContext).pop();
                              }
                            },
                            icon: Icon(
                              call.active
                                  ? Icons.call_end_rounded
                                  : Icons.close_rounded,
                            ),
                            label: Text(call.active ? '挂断' : '关闭'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  bool _isFollowUp(PendingRequestSummary item) =>
      item.source == PendingRequestSource.proactive ||
      item.source == PendingRequestSource.supervision;

  Widget _buildConversation(
    AssistantController controller,
    List<PendingRequestSummary> followUps,
  ) {
    final padding = AppLayout.assistantReadingPadding(context);
    final entries = <_ConversationEntry>[];
    void addWidget(Widget widget, {bool tightJoin = false}) => entries.add(
      _ConversationEntry(builder: (_) => widget, tightJoin: tightJoin),
    );
    if (controller.transcript.isEmpty &&
        controller.localSchedule == null &&
        followUps.isEmpty) {
      return KeyedSubtree(
        key: const Key('assistant-conversation-list'),
        child: _Welcome(
          onLocalSchedule: controller.loadLocalSchedule,
          onPrompt: _usePrompt,
        ),
      );
    }
    if (controller.localSchedule != null) {
      addWidget(
        _LocalScheduleCard(controller: controller, onOpen: _openReference),
      );
    }
    final activeId = controller.isRunning
        ? controller.activity.turnUserMessageId
        : null;
    for (final turn in controller.turns) {
      final prompt = turn.prompt;
      if (prompt is UserMessage) {
        entries.add(
          _ConversationEntry(
            builder: (_) => _MessageBubble(
              key: ValueKey(prompt.id),
              message: prompt,
              imageCache: _imageCache,
              isUser: true,
              onShowActions: controller.isBusy
                  ? null
                  : (anchor) => _showMessageActions(anchor, prompt),
              onOpenLibraryFile: controller.library != null
                  ? _openLibraryFile
                  : null,
              onExportLibraryFile: controller.library != null
                  ? _exportLibraryFile
                  : null,
            ),
          ),
        );
      } else if (prompt is ContextSummaryMessage) {
        addWidget(
          Text('较早对话已压缩，原始记录仍保留', style: Theme.of(context).textTheme.bodySmall),
        );
      }
      final running = turn.id == activeId;
      if (!running && turn.messages.isEmpty && turn.attempts.isEmpty) continue;
      AssistantTurnContent content([SessionActivity? activity]) =>
          AssistantTurnContent(
            key: ValueKey('turn-${turn.id}'),
            identity: turn.id,
            messages: turn.messages,
            attempts: turn.attempts,
            controller: controller,
            running: running,
            activity: activity,
            splitReplies: !running && turn.hasLongReply,
            tightJoin: (child) => child is _MessageBubble && !child.firstSlice,
            focusOperationCallId: widget.initialOperationCallId,
            onOpenReference: _openReference,
            onOpenLibraryFile: controller.library != null
                ? _openLibraryFile
                : null,
            onExportLibraryFile: controller.library != null
                ? _exportLibraryFile
                : null,
            replyBuilder: _replyBubble,
          );
      entries.add(
        _ConversationEntry(
          builder: (_) => running
              ? ValueListenableBuilder<SessionActivity>(
                  valueListenable: controller.liveActivity,
                  builder: (_, activity, _) => content(activity),
                )
              : content(),
        ),
      );
    }
    // 跟进由待办队列持有，不写入伪造的模型消息；问题随列表滚动。
    for (final item in followUps) {
      addWidget(
        Material(
          key: ValueKey(('follow-up', item.id, item.version)),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
            side: BorderSide(color: context.appColors.hairline),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceLg,
              vertical: AppMetrics.spaceMd,
            ),
            child: PendingRequestPrompt(
              summary: item,
              inConversation: true,
              onAct: (request, spec) =>
                  _actPendingRequest(context, request, spec),
            ),
          ),
        ),
      );
    }
    return NotificationListener<AssistantExpansionNotification>(
      onNotification: (notification) {
        _scroll.expansionChanged(notification.expanded);
        return false;
      },
      child: NotificationListener<UserScrollNotification>(
        onNotification: _scroll.userScrolled,
        child: Column(
          children: [
            Expanded(
              child: SelectionArea(
                onSelectionChanged: (content) {
                  _selectedConversationText = content?.plainText;
                },
                contextMenuBuilder: (context, state) {
                  final items = state.contextMenuButtonItems
                      .where((item) => item.type == ContextMenuButtonType.copy)
                      .toList();
                  final selected = _selectedConversationText?.trim() ?? '';
                  if (selected.isNotEmpty) {
                    items.add(
                      ContextMenuButtonItem(
                        label: '下载',
                        onPressed: () {
                          ContextMenuController.removeAny();
                          unawaited(
                            _downloadTextAsFile(selected, extension: 'txt'),
                          );
                        },
                      ),
                    );
                  }
                  return AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: state.contextMenuAnchors,
                    buttonItems: items,
                  );
                },
                child: ListView.separated(
                  key: const Key('assistant-conversation-list'),
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    AppMetrics.spaceLg,
                    padding,
                    AppMetrics.spaceXl,
                  ),
                  itemCount: entries.length,
                  separatorBuilder: (_, index) => entries[index + 1].tightJoin
                      ? const SizedBox.shrink()
                      : const SizedBox(height: AppMetrics.spaceMd),
                  itemBuilder: (context, index) =>
                      entries[index].builder(context),
                ),
              ),
            ),
            if (_scroll.showJump)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(end: padding),
                  child: Semantics(
                    button: true,
                    label: '回到最新消息',
                    child: IconButton.filledTonal(
                      key: const Key('assistant-jump-to-latest'),
                      tooltip: '回到最新消息',
                      style: AppTheme.surfaceIconButtonStyle(context),
                      onPressed: () => _scroll.follow(animateIn: context),
                      icon: const Icon(Icons.south_rounded),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _usePrompt(String prompt) {
    _input.text = prompt;
    widget.controller.saveDraft(_draftSession, prompt);
    _inputFocus.requestFocus();
  }

  /// 进入目标输入态：在输入框内容前显示「目标」标签，发送时创建或更新持续目标。
  void _activateGoalMode({bool fromSlash = false}) {
    final controller = widget.controller;
    if (controller.isBusy) return;
    final current = _input.text;
    var text = current;
    if (fromSlash || planningSlashQuery(_input.value) != null) {
      text = '';
    } else if (text.trim().isEmpty) {
      final existing = controller.activePlanningGoal;
      if (existing != null) text = existing.objective;
    }
    if (text != current) {
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    controller.saveDraft(_draftSession, text);
    setState(() {
      _goalMode = true;
      _dismissedSlashText = null;
    });
    _inputFocus.requestFocus();
  }

  void _cancelGoalMode() {
    if (!_goalMode) return;
    setState(() => _goalMode = false);
    _inputFocus.requestFocus();
  }

  void _editPlanningGoalInComposer(AssistantController controller) {
    final goal = controller.activePlanningGoal;
    if (goal == null) return;
    _input.value = TextEditingValue(
      text: goal.objective,
      selection: TextSelection.collapsed(offset: goal.objective.length),
    );
    controller.saveDraft(_draftSession, goal.objective);
    setState(() {
      _goalMode = true;
      _dismissedSlashText = null;
    });
    _inputFocus.requestFocus();
  }

  Future<void> _newSession({String? folderName}) async {
    if (_showingSidebarUtility) {
      setState(() => _sidebarSection = _AssistantSidebarSection.chat);
    }
    try {
      await widget.controller.startNewSession(
        clearReference: folderName != null,
        folderName: folderName,
      );
    } catch (error) {
      if (mounted) {
        showAppNotice(
          context,
          userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
        );
      }
    }
  }

  void _handleBack() {
    _performNativeBack();
  }

  void _performNativeBack() {
    final pane = DetailPaneScope.maybeOf(context);
    if (pane != null &&
        pane.isPaneFullScreen &&
        pane.shouldRestorePaneOnBack &&
        pane.isAssistantConversationVisibleTop &&
        AppLayout.canShowSplitPaneForWindow(MediaQuery.sizeOf(context).width)) {
      pane.restorePaneSplit();
      return;
    }
    Navigator.of(context).maybePop();
  }

  Future<void> _openModelSettings() async {
    await _cancelVoiceInput();
    if (!mounted) {
      return;
    }
    await openDetailPane<void>(
      context,
      label: 'AI 模型',
      builder: (_) => AssistantModelSettingsPage(controller: widget.controller),
    );
  }

  Future<void> _openSpeechSettings() async {
    await _cancelVoiceInput();
    if (!mounted) {
      return;
    }
    setState(() => _voiceInputError = null);
    await openDetailPane<void>(
      context,
      label: '语音输入',
      builder: (_) => AssistantSpeechSettingsPage(
        controller: widget.controller,
        createVoiceTest: AssistantScope.maybeOf(context)?.createVoiceTest,
      ),
    );
  }

  Future<void> _openSettings() async {
    await _cancelVoiceInput();
    if (!mounted) {
      return;
    }
    await openDetailPane<void>(
      context,
      label: _developmentModeSelected ? '开发模式' : '助手设置',
      builder: (_) => _developmentModeSelected
          ? DevelopmentModeSettingsPage(controller: _development)
          : AssistantSettingsPage(
              controller: widget.controller,
              development: _development,
            ),
    );
  }

  void _openPendingCenter(BuildContext context) {
    final service = AssistantScope.maybeOf(context)?.pendingRequests;
    if (service == null) {
      return;
    }
    showAdaptiveSheet<void>(
      context: context,
      builder: (_) => PendingRequestSheet(
        service: service,
        onOpen: (request) => unawaited(_openPendingTarget(context, request)),
        onAct: (request, spec) => _actPendingRequest(context, request, spec),
      ),
    );
  }

  /// 统一待处理动作入口：交给服务执行并回显来源返回的提示。
  Future<void> _actPendingRequest(
    BuildContext context,
    PendingRequestSummary request,
    PendingRequestActionSpec spec,
  ) async {
    final service = AssistantScope.maybeOf(context)?.pendingRequests;
    if (service == null) {
      return;
    }
    if (spec.requiresUi) {
      await _openPendingTarget(context, request);
      return;
    }
    await submitPendingRequest(
      context,
      service,
      request,
      spec,
      () => unawaited(_openPendingTarget(context, request)),
    );
  }

  /// 会话内摘要条只优先展示与当前会话/任务相关的请求；其余仍在待处理中心可见。
  /// 统一打开请求目标：审查操作、开发问题或系统能力设置。
  Future<void> _openPendingTarget(
    BuildContext context,
    PendingRequestSummary request,
  ) async {
    final target = request.target;
    if (target?.inboxId case final inboxId? when inboxId.isNotEmpty) {
      await openProactiveInboxUi(context, inboxId);
      return;
    }
    if (request.kind == PendingRequestKind.capability) {
      await openCapabilityPendingRequest(context, request);
      return;
    }
    if (target?.operationId != null && target!.operationId!.isNotEmpty) {
      await showAssistantOperationReview(
        context,
        widget.controller,
        target.operationId!,
      );
      return;
    }
    if (request.kind == PendingRequestKind.dshApproval ||
        request.kind == PendingRequestKind.dshQuestion) {
      final sessionId = target?.developmentSessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        await _development.openSession(sessionId);
      }
      if (mounted) {
        setState(() {
          _developmentModeSelected = true;
          _sidebarSection = _AssistantSidebarSection.chat;
        });
      }
      if (!context.mounted) return;
      await showAssistantConversation(context);
      return;
    }
    if (request.source == PendingRequestSource.supervision &&
        target?.missionId != null &&
        target!.missionId!.isNotEmpty) {
      final controller = AssistantScope.maybeOf(context)?.controller;
      if (controller != null) {
        await controller.openMissionReference(target.missionId!);
      }
      if (!context.mounted) return;
      await showAssistantConversation(context);
      return;
    }
    if (!context.mounted) return;
    await showAssistantConversation(context);
  }

  void _openReference(String type, String id) {
    if (type == 'goal') {
      unawaited(openAssistantGoal(context, id));
    } else {
      unawaited(openAssistantMission(context, id));
    }
  }
}

class _EditMessageDialog extends StatefulWidget {
  const _EditMessageDialog({required this.initialText});
  final String initialText;

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: '编辑后重发',
    scrollable: true,
    maxWidth: 560,
    content: TextField(
      key: const Key('assistant-edit-message-input'),
      controller: _controller,
      minLines: 3,
      maxLines: 6,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: '消息内容'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('assistant-edit-message-send'),
        onPressed: _controller.text.trim().isEmpty
            ? null
            : () => Navigator.of(context).pop(_controller.text),
        child: const Text('新分支发送'),
      ),
    ],
  );
}
