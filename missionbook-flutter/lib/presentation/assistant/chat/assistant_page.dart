import '../../../application/errors/user_error_message.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;
import '../../../application/assistant/assistant_controller.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_model_sync.dart';
import '../../../application/assistant/development_runtime.dart';
import '../../../application/assistant/development_session_features.dart';
import '../../../application/assistant/assistant_media.dart';
import '../../attachments/photo_capture_panel.dart';
import '../../widgets/app_sheets.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../domain/entities/proactive_inbox.dart';

import '../../../application/platform/platform_ports.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/layout/ui_scale_scope.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import 'chat_composer_tools.dart';
import 'assistant_chat_helpers.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';
import '../../missions/shared/mission_display_widgets.dart';
import '../../../application/assistant/assistant_ports.dart';
import '../shared/assistant_display_widgets.dart';
import '../shared/assistant_session_list.dart';
import '../shared/assistant_markdown.dart';
import '../entry/assistant_scope.dart';
import '../settings/assistant_model_settings_page.dart';
import '../shared/assistant_turn_content.dart';
import '../shared/assistant_thinking.dart';
import '../settings/assistant_settings_page.dart';
import '../settings/assistant_speech_settings_page.dart';
import '../settings/development_mode_settings_page.dart';
import '../workbench/development_workbench_page.dart';
import 'development_mode_view.dart';
import 'development_web_pill.dart';
import 'development_web_surface.dart';
part 'assistant_conversation_banners.dart';
part 'assistant_message_bubble.dart';
part 'assistant_composer.dart';
part 'assistant_context_sheet.dart';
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

class _AssistantPageState extends State<AssistantPage>
    implements AssistantComposerHost {
  late final _composer = _AssistantComposer(this);
  void _update(VoidCallback update) {
    setState(update);
    widget.controller.saveAttachments(_draftSession, _attachments);
  }

  void _refresh([VoidCallback? update]) => setState(update ?? () {});

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  late final _imageCache = widget.imageCache ?? AssistantImageCache();
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _sidebarSearch = TextEditingController();
  final _scroll = ScrollController(keepScrollOffset: false);
  String? _draftSession;
  bool _followOutput = true;
  bool _hasNewOutput = false;
  bool _showJumpToLatest = false;
  bool _scrollScheduled = false;
  bool _developmentModeSelected = false;
  bool _sidebarCollapsed = false;
  late final DevelopmentModeController _development = widget.development;
  final _developmentScroll = ScrollController();
  final _developmentWebController = DevelopmentWebSurfaceController();
  bool _developmentWebSurfaceMounted = false;
  String? _developmentWebMountedUrl;
  String? _developmentDraftSession;
  String _lastDevelopmentStructure = '';
  bool _developmentFollowOutput = true;
  bool _developmentScrollScheduled = false;
  final _readingPositions =
      <String?, ({double offset, bool follow, bool hasNewOutput})>{};
  SessionActivity? _lastActivity;
  String _lastOutputStructure = '';
  bool _hasOutputStructure = false;

  String _lastChromeSignature = '';

  void _pauseFollowing() {
    if (_followOutput && mounted) {
      setState(() {
        _followOutput = false;
        _showJumpToLatest = AssistantOutputScroll.shouldShowJumpToLatest(
          following: _followOutput,
          hasNewOutput: _hasNewOutput,
        );
      });
    }
  }

  void _resumeFollowingIfAtLatest() {
    if (_followOutput || !mounted) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _followOutput || !_scroll.hasClients) {
        return;
      }
      if (!AssistantOutputScroll.isAtLatest(_scroll.position, reverse: false)) {
        return;
      }
      setState(() {
        _followOutput = true;
        _hasNewOutput = false;
        _showJumpToLatest = false;
      });
    });
  }

  static const _contentWidth = AppLayout.assistantPaneMaxWidth;
  static const _overlayCompactHeight = 440.0;
  final _attachments = <AssistantAttachment>[];
  final _developmentAttachments = <DevelopmentPendingAttachment>[];
  bool _picking = false;
  AssistantVoiceController? _voice;
  bool _recordingVoice = false;
  String _voicePrefix = '';
  String _voiceSuffix = '';
  TextEditingValue? _voiceDraftBefore;
  String? _voiceInputError;
  void _controllerChanged() {
    if (_developmentModeSelected) {
      _development.updateModelConfig(_developmentModelConfig());
      return;
    }
    final id = widget.controller.draftKey;
    final sessionChanged = id != _draftSession;
    if (sessionChanged) {
      if (_scroll.hasClients) {
        _readingPositions[_draftSession] = (
          offset: _scroll.offset,
          follow: _followOutput,
          hasNewOutput: _hasNewOutput,
        );
      }
      if (_recordingVoice) {
        unawaited(_cancelVoiceInput());
      }
      _draftSession = id;
      _voiceInputError = null;
      _input.text = widget.controller.draftFor(id);
      _attachments
        ..clear()
        ..addAll(widget.controller.attachmentsFor(id));
      final reading = _readingPositions[id];
      _followOutput = reading?.follow ?? true;
      _hasNewOutput = reading?.hasNewOutput ?? false;
      _showJumpToLatest = AssistantOutputScroll.shouldShowJumpToLatest(
        following: _followOutput,
        hasNewOutput: _hasNewOutput,
      );
      if (!_followOutput && reading != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              widget.controller.draftKey != id ||
              !_scroll.hasClients) {
            return;
          }
          _scroll.jumpTo(
            reading.offset
                .clamp(
                  _scroll.position.minScrollExtent,
                  _scroll.position.maxScrollExtent,
                )
                .toDouble(),
          );
        });
      }
    }
    final outputStructure = _currentOutputStructure();
    final outputChanged =
        _hasOutputStructure &&
        !sessionChanged &&
        outputStructure != _lastOutputStructure;
    _lastOutputStructure = outputStructure;
    _hasOutputStructure = true;
    _lastActivity = widget.controller.activity;
    if (outputChanged && !_followOutput && !_hasNewOutput) {
      setState(() {
        _hasNewOutput = true;
        _showJumpToLatest = true;
      });
    }
    _syncDraft();
    if (_followOutput) {
      _scrollToBottom(animate: false);
    }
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

  String _chromeSignature() {
    final controller = widget.controller;
    final conversations = Object.hashAll(
      controller.conversations.map(
        (item) =>
            Object.hash(item.id, item.title, item.folderName, item.updatedAt),
      ),
    );
    return Object.hash(
      controller.currentSessionId,
      conversations,
      controller.isBusy,
      controller.isRunning,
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
      controller.unsentDrafts.length,
    ).toString();
  }

  String _currentOutputStructure() {
    final messages = widget.controller.transcript
        .map((message) => '${message.runtimeType}:${message.id}')
        .join('|');
    final operations = widget.controller.operations
        .map(
          (operation) =>
              '${operation.callId}:${operation.status.name}:${operation.output?.hashCode}:${operation.error?.hashCode}:${operation.planChecking}:${operation.planPreviewReady}:${operation.planPreviewError?.hashCode}:${operation.planConflicts.length}:${operation.historyMissions.length}',
        )
        .join('|');
    return '$messages/$operations';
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
    if (!listEquals(_attachments, files)) {
      setState(
        () => _attachments
          ..clear()
          ..addAll(files),
      );
    }
  }

  void _liveActivityChanged() {
    if (!mounted || _developmentModeSelected) {
      return;
    }
    final activity = widget.controller.activity;
    final previous = _lastActivity;
    _lastActivity = activity;
    if (_followOutput) {
      _scrollToBottom(animate: false);
    } else if (!_hasNewOutput &&
        widget.controller.draftKey == _draftSession &&
        previous != null &&
        ((activity.text != previous.text && activity.text.isNotEmpty) ||
            (activity.thinking != previous.thinking &&
                activity.thinking.isNotEmpty) ||
            (activity.toolName != previous.toolName &&
                activity.toolName != null) ||
            activity.attempt > previous.attempt)) {
      setState(() {
        _hasNewOutput = true;
        _showJumpToLatest = true;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _draftSession = widget.controller.draftKey;
    _lastActivity = widget.controller.activity;
    _lastOutputStructure = _currentOutputStructure();
    _hasOutputStructure = true;
    _lastChromeSignature = _chromeSignature();
    widget.controller.addListener(_controllerChanged);
    widget.controller.liveActivity.addListener(_liveActivityChanged);
    _development.addListener(_developmentChanged);
    _development.updateModelConfig(_developmentModelConfig());
    _developmentScroll.addListener(_developmentScrollChanged);
    _input.text = widget.initialText ?? widget.controller.draft;
    if (widget.initialText != null) {
      widget.controller.saveDraft(_draftSession, _input.text);
    }
    widget.controller.draftChanges.addListener(_syncDraft);
    _attachments.addAll(widget.controller.attachmentsFor(_draftSession));
    unawaited(widget.controller.initialize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final voice = AssistantScope.maybeOf(context)?.voice;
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
    widget.controller.removeListener(_controllerChanged);
    widget.controller.liveActivity.removeListener(_liveActivityChanged);
    widget.controller.draftChanges.removeListener(_syncDraft);
    if (_developmentModeSelected) {
      _development.saveDraft(_input.text);
    } else if (_input.text != widget.controller.draftFor(_draftSession)) {
      widget.controller.saveDraft(_draftSession, _input.text);
    }
    _development.removeListener(_developmentChanged);
    _developmentScroll.removeListener(_developmentScrollChanged);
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
    return Scaffold(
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
                      AnimatedContainer(
                        key: const Key('assistant-sidebar-pane'),
                        duration: AppMotion.resolve(
                          context,
                          AppMotion.navigation,
                        ),
                        curve: AppMotion.curve,
                        width: sidebarVisible
                            ? _sidebarWidth(box.maxWidth)
                            : AppMetrics.touchTargetMin,
                        child: sidebarVisible
                            ? _buildSidebar(controller)
                            : _buildCollapsedSidebar(),
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          if (!webActive)
                            if (widget.showBack)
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
                                        title: _developmentModeSelected
                                            ? '开发'
                                            : controller.persona.name,
                                        subtitle: _pageSubtitle(controller),
                                        action: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (!wide)
                                              _buildSidebarDrawerButton(),
                                            if (!wide || _sidebarCollapsed)
                                              _buildCompactModeMenu(),
                                            ..._activeHeaderActions(
                                              showNew:
                                                  !wide || _sidebarCollapsed,
                                              compact: headerBox.maxWidth < 520,
                                            ),
                                          ],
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
                                          onReload:
                                              _developmentWebController.reload,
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
    );
  }

  Widget _buildTopBar({required bool wide, required bool compactActions}) {
    return AppTopBar(
      title: _developmentModeSelected
          ? (_development.currentSessionTitle ?? '开发')
          : widget.controller.currentSessionId == null
          ? widget.controller.persona.name
          : widget.controller.sessionTitle,
      showBackButton: !wide,
      onBack: _handleBack,
      maxContentWidth: _pageMaxWidth(context),
      actions: [
        if (!wide) _buildSidebarDrawerButton(),
        if (!wide || _sidebarCollapsed) _buildCompactModeMenu(),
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
            listenable: controller,
            builder: (context, _) {
              if (controller.initializing && controller.transcript.isEmpty) {
                return const Center(
                  child: CircularProgressIndicator(semanticsLabel: '正在初始化助手'),
                );
              }
              return _buildConversation(controller);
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
        _ProactiveInboxBanner(controller: controller, padding: padding),
        _buildComposer(controller),
      ],
    );
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppLayout.assistantReadingMaxWidth + 2 * padding,
        ),
        child: conversation,
      ),
    );
  }

  List<Widget> _activeHeaderActions({
    required bool showNew,
    required bool compact,
  }) => _developmentModeSelected
      ? _developmentHeaderActions(showNew, compact)
      : _headerActions(showNew);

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
            12,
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
            12,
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
    final appColors = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: Row(
            children: [
              if (!inDrawer && widget.showBack)
                _buildSidebarBackButton(appColors),
              if (inDrawer)
                Padding(
                  padding: const EdgeInsets.only(left: AppMetrics.spaceXs),
                  child: Text(
                    '会话',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              const Spacer(),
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
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(36),
                  padding: EdgeInsets.zero,
                  foregroundColor: appColors.textSecondary,
                ),
                icon: const Icon(
                  Icons.keyboard_double_arrow_left_rounded,
                  size: AppMetrics.iconMd,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        SizedBox(height: AppMetrics.touchTargetMin, child: _buildModePill()),
        const SizedBox(height: AppMetrics.spaceMd),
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
          const SizedBox(height: AppMetrics.spaceSm),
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

  Widget _buildModePill() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;
    final scaler = MediaQuery.textScalerOf(context);
    const inset = AppMetrics.spaceXs;
    const verticalInset = 7.0;
    final track = appColors.surfaceMuted;
    final selection = appColors.card;
    final hoveredLabel = Color.alphaBlend(
      colors.onSurface.withValues(alpha: .4),
      colors.onSurfaceVariant,
    );

    return Align(
      alignment: AlignmentDirectional.center,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: double.infinity),
        child: LayoutBuilder(
          builder: (context, box) {
            final showIcons = box.maxWidth >= 62 + 2 * scaler.scale(32);

            Widget option(bool development) {
              final selected = development == _developmentModeSelected;
              return Expanded(
                child: Semantics(
                  selected: selected,
                  inMutuallyExclusiveGroup: true,
                  child: AppPillButton(
                    onPressed: () => _selectMode(development),
                    foreground: selected
                        ? appColors.primary
                        : colors.onSurfaceVariant,
                    highlightForeground: selected
                        ? appColors.primary
                        : hoveredLabel,
                    textStyle: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    hitPadding: const EdgeInsets.symmetric(
                      horizontal: inset,
                      vertical: verticalInset,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 30),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (showIcons) ...[
                            Icon(
                              development
                                  ? Icons.code_rounded
                                  : Icons.event_note_rounded,
                              size: AppMetrics.iconMd,
                            ),
                            const SizedBox(width: AppMetrics.spaceXs),
                          ],
                          Flexible(
                            child: Text(
                              development ? '开发' : '规划',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            return Stack(
              key: const Key('assistant-mode-switch'),
              children: [
                Positioned.fill(
                  top: inset,
                  bottom: inset,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: track,
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
                Positioned.fill(
                  top: verticalInset,
                  bottom: verticalInset,
                  child: AnimatedAlign(
                    alignment: _developmentModeSelected
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    duration: AppMotion.resolve(context, AppMotion.quick),
                    curve: AppMotion.curve,
                    child: FractionallySizedBox(
                      widthFactor: .5,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: inset),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: selection,
                            shape: StadiumBorder(
                              side: BorderSide(color: appColors.hairline),
                            ),
                            shadows: [
                              BoxShadow(
                                color: appColors.shadow.withValues(alpha: .08),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(children: [option(false), option(true)]),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCompactModeMenu() => PopupMenuButton<bool>(
    key: const Key('assistant-mode-switch-compact'),
    tooltip: _developmentModeSelected ? '当前模式：开发' : '当前模式：规划',
    onSelected: _selectMode,
    itemBuilder: (context) => [
      PopupMenuItem<bool>(
        value: false,
        child: Row(
          children: [
            const Icon(Icons.route_outlined),
            const SizedBox(width: AppMetrics.spaceSm),
            const Expanded(child: Text('规划')),
            if (!_developmentModeSelected) const Icon(Icons.check_rounded),
          ],
        ),
      ),
      PopupMenuItem<bool>(
        value: true,
        child: Row(
          children: [
            const Icon(Icons.code_rounded),
            const SizedBox(width: AppMetrics.spaceSm),
            const Expanded(child: Text('开发')),
            if (_developmentModeSelected) const Icon(Icons.check_rounded),
          ],
        ),
      ),
    ],
    style: IconButton.styleFrom(
      minimumSize: const Size.square(AppMetrics.touchTargetMin),
    ),
    icon: Icon(
      _developmentModeSelected ? Icons.code_rounded : Icons.route_outlined,
    ),
  );

  void _selectMode(bool selected) {
    if (selected == _developmentModeSelected) {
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
      _developmentModeSelected = selected;
      _sidebarSearch.clear();
      if (selected) {
        _developmentDraftSession = _development.currentSessionId;
        _loadDevelopmentDraft();
        _development.updateModelConfig(_developmentModelConfig());
        _developmentFollowOutput = true;
        _lastDevelopmentStructure = '';
      } else {
        _developmentAttachments.clear();
        _draftSession = widget.controller.draftKey;
        _input.value = TextEditingValue(
          text: widget.controller.draftFor(_draftSession),
          selection: TextSelection.collapsed(
            offset: widget.controller.draftFor(_draftSession).length,
          ),
        );
        _attachments
          ..clear()
          ..addAll(widget.controller.attachmentsFor(_draftSession));
      }
    });
    if (selected) {
      unawaited(_development.activate(config: _developmentModelConfig()));
      _scrollDevelopmentToBottom();
    } else {
      _scrollToBottom(animate: false);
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
                AssistantSessionEntry(
                  id: item.id,
                  title: item.title,
                  timeLabel: assistantConversationTimeLabel(item),
                  selected: item.id == controller.currentSessionId,
                  enabled: !controller.isBusy,
                  onTap: controller.isBusy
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
                ),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '会话操作未完成，请重试')),
        ),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '会话操作未完成，请重试')),
        ),
      );
    }
  }

  Future<void> _selectConversation(String id) async {
    try {
      await widget.controller.openConversation(id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('会话暂时无法打开，请重试')));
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

  Widget _buildSidebarBackButton(AppColors appColors) => IconButton(
    tooltip: '返回',
    onPressed: _handleBack,
    style: IconButton.styleFrom(
      fixedSize: const Size.square(36),
      padding: EdgeInsets.zero,
      foregroundColor: appColors.textSecondary,
    ),
    icon: const Icon(Icons.arrow_back_rounded, size: AppMetrics.iconMd),
  );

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
              if (widget.showBack) _buildSidebarBackButton(appColors),
              const SizedBox(height: AppMetrics.spaceXs),
              IconButton(
                key: const Key('assistant-sidebar-expand'),
                tooltip: '展开会话侧栏',
                onPressed: () => setState(() => _sidebarCollapsed = false),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(36),
                  padding: EdgeInsets.zero,
                  foregroundColor: appColors.textSecondary,
                ),
                icon: const Icon(
                  Icons.keyboard_double_arrow_right_rounded,
                  size: AppMetrics.iconMd,
                ),
              ),
              const Divider(height: AppMetrics.spaceLg),
              Icon(
                _developmentModeSelected
                    ? Icons.code_rounded
                    : Icons.route_outlined,
                size: AppMetrics.iconMd,
                color: appColors.primary,
              ),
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

  List<ChatModelOption> _selectableModelOptions() {
    final catalog = widget.controller.providerCatalog;
    return [
      for (final model in catalog.models)
        if (catalog.isSelectable(model.profileId))
          if (catalog.providerForProfile(model.profileId) case final provider?)
            (
              profileId: model.profileId,
              label: model.label,
              subtitle: model.label == model.modelId ? null : model.modelId,
              groupName: provider.displayName,
            ),
    ];
  }

  Future<void> _selectPlanningModel(String selected) async {
    final controller = widget.controller;
    final sessionId = controller.currentSessionId;
    if (!mounted ||
        _developmentModeSelected ||
        sessionId != controller.currentSessionId ||
        controller.isBusy) {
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
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '模型切换未完成，请重试')),
          ),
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
  ) => _MessageBubble(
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
        ? () => _showMessageActions(message)
        : null,
  );

  String? get _latestAssistantId {
    String? id;
    for (final message in widget.controller.transcript) {
      if (message is AssistantMessage) {
        id = message.id;
      }
    }
    return id;
  }

  Future<void> _showMessageActions(AgentMessage message) async {
    final controller = widget.controller;
    if (controller.isBusy) {
      return;
    }
    final isUser = message is UserMessage;
    final isLatestAssistant =
        message is AssistantMessage && message.id == _latestAssistantId;
    final choice = await showAdaptiveSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('assistant-copy-message'),
                leading: const Icon(Icons.copy_rounded),
                title: const Text('复制内容'),
                onTap: () => Navigator.of(context).pop('copy'),
              ),
              if (isUser)
                ListTile(
                  key: const Key('assistant-edit-resend'),
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('编辑后重发'),
                  onTap: () => Navigator.of(context).pop('edit'),
                ),
              if (isLatestAssistant)
                ListTile(
                  key: const Key('assistant-regenerate'),
                  leading: const Icon(Icons.refresh),
                  title: const Text('重新回答'),
                  onTap: () => Navigator.of(context).pop('regenerate'),
                ),
              ListTile(
                key: const Key('assistant-branch-message'),
                leading: const Icon(Icons.call_split),
                title: const Text('从这里分支'),
                subtitle: const Text('保留原会话'),
                onTap: () => Navigator.of(context).pop('branch'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) {
      return;
    }
    if (choice == 'copy') {
      await _copyMessageText(message);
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

  Future<void> _copyMessageText(AgentMessage message) async {
    final text = message.content
        .whereType<TextBlock>()
        .map((block) => block.text)
        .join('\n');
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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(feedback)));
  }

  Future<void> _editUserMessage(UserMessage message) async {
    final originalText = message.content
        .whereType<TextBlock>()
        .where((block) => AssistantAttachment.textFile(block) == null)
        .map((block) => block.text)
        .join('\n');
    final text = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userErrorMessage(error, fallback: '操作未完成，请重试'))),
      );
    }
  }

  List<Widget> _headerActions(bool showNew) {
    return [
      if (showNew)
        IconButton(
          key: const Key('assistant-new-session'),
          tooltip: '新会话',
          onPressed: widget.controller.isBusy ? null : _newSession,
          icon: const Icon(Icons.add_comment_outlined),
        ),
      IconButton(
        key: const Key('assistant-settings'),
        tooltip: '助手设置',
        onPressed: _openSettings,
        icon: const Icon(Icons.tune_outlined),
      ),
    ];
  }

  Widget _buildConversation(AssistantController controller) {
    final padding = AppLayout.assistantReadingPadding(context);
    final transcript = controller.transcript;
    final operations = {
      for (final operation in controller.operations)
        operation.callId: operation,
    };
    final entries = <_ConversationEntry>[];
    void addWidget(Widget widget, {bool tightJoin = false}) => entries.add(
      _ConversationEntry(builder: (_) => widget, tightJoin: tightJoin),
    );
    if (transcript.isEmpty && controller.localSchedule == null) {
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
    var messages = <AssistantMessage>[];
    var turnKey = '${controller.currentSessionId}:initial';
    void appendTurn({bool running = false}) {
      final active =
          running && controller.activity.turnUserMessageId == turnKey;
      final attempts = controller.interruptedAttempts
          .where((item) => item.userMessageId == turnKey)
          .toList();
      if (messages.isEmpty && !active && attempts.isEmpty) {
        return;
      }
      if (!active &&
          messages.any(
            (message) => message.content.whereType<TextBlock>().any(
              (block) => block.text.length >= 4000,
            ),
          )) {
        final sliced = AssistantTurnContent(
          identity: turnKey,
          messages: List.of(messages),
          attempts: attempts,
          operations: operations,
          controller: controller,
          focusOperationCallId: widget.initialOperationCallId,
          onOpenReference: _openReference,
          replyBuilder: _replyBubble,
        ).buildEntries(context, splitReplies: true);
        for (final child in sliced) {
          addWidget(
            child,
            tightJoin: child is _MessageBubble && !child.firstSlice,
          );
        }
        messages = [];
        return;
      }
      final turnMessages = List.of(messages);
      final userMessageId = turnKey;
      entries.add(
        _ConversationEntry(
          builder: (context) => _AssistantTurn(
            key: ValueKey('turn-$userMessageId'),
            imageCache: _imageCache,
            messages: turnMessages,
            userMessageId: userMessageId,
            operations: operations,
            controller: controller,
            onOpenReference: _openReference,
            running: active,
            focusOperationCallId: widget.initialOperationCallId,
            replyBuilder: _replyBubble,
          ),
        ),
      );
      messages = [];
    }

    for (final message in transcript) {
      if (message is UserMessage) {
        appendTurn();
        addWidget(
          _MessageBubble(
            key: ValueKey(message.id),
            message: message,
            imageCache: _imageCache,
            isUser: true,
            onShowActions: controller.isBusy
                ? null
                : () => _showMessageActions(message),
          ),
        );
        turnKey = message.id;
      } else if (message is AssistantMessage) {
        messages.add(message);
      } else if (message is ContextSummaryMessage) {
        appendTurn();
        addWidget(
          Text('较早对话已压缩，原始记录仍保留', style: Theme.of(context).textTheme.bodySmall),
        );
        turnKey = message.id;
      }
    }
    appendTurn(running: controller.isRunning);
    return NotificationListener<AssistantExpansionNotification>(
      onNotification: (notification) {
        if (notification.expanded) {
          _pauseFollowing();
        } else {
          _resumeFollowingIfAtLatest();
        }
        return false;
      },
      child: NotificationListener<UserScrollNotification>(
        onNotification: (notification) {
          if (AssistantOutputScroll.isUserScroll(notification) &&
              _scroll.hasClients) {
            final atLatest = AssistantOutputScroll.isAtLatest(
              notification.metrics,
              reverse: false,
            );
            final hasNewOutput = atLatest ? false : _hasNewOutput;
            final showJump = AssistantOutputScroll.shouldShowJumpToLatest(
              following: atLatest,
              hasNewOutput: hasNewOutput,
            );
            if (_followOutput != atLatest ||
                _hasNewOutput != hasNewOutput ||
                _showJumpToLatest != showJump) {
              setState(() {
                _followOutput = atLatest;
                _hasNewOutput = hasNewOutput;
                _showJumpToLatest = showJump;
              });
            }
            _readingPositions[_draftSession] = (
              offset: notification.metrics.pixels,
              follow: atLatest,
              hasNewOutput: hasNewOutput,
            );
          }
          return false;
        },
        child: Stack(
          children: [
            SelectionArea(
              contextMenuBuilder: (context, state) =>
                  AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: state.contextMenuAnchors,
                    buttonItems: state.contextMenuButtonItems
                        .where(
                          (item) => item.type == ContextMenuButtonType.copy,
                        )
                        .toList(),
                  ),
              child: ListView.separated(
                key: const Key('assistant-conversation-list'),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(padding, 16, padding, 20),
                itemCount: entries.length,
                separatorBuilder: (_, index) => entries[index + 1].tightJoin
                    ? const SizedBox.shrink()
                    : const SizedBox(height: AppMetrics.spaceMd),
                itemBuilder: (context, index) =>
                    entries[index].builder(context),
              ),
            ),
            if (_showJumpToLatest)
              Positioned(
                right: padding,
                bottom: AppMetrics.spaceMd,
                child: Semantics(
                  button: true,
                  label: '回到最新消息',
                  child: IconButton.filledTonal(
                    key: const Key('assistant-jump-to-latest'),
                    tooltip: '回到最新消息',
                    onPressed: _jumpToLatest,
                    icon: const Icon(Icons.south_rounded),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildComposer(AssistantController controller) =>
      _composer._buildComposer(controller);

  void _jumpToLatest() {
    if (!mounted) {
      return;
    }
    setState(() {
      _followOutput = true;
      _hasNewOutput = false;
      _showJumpToLatest = false;
    });
    _scrollToBottom();
  }

  void _scrollToBottom({bool animate = true}) {
    if (_scrollScheduled) {
      return;
    }
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scroll.hasClients || !_followOutput) {
        return;
      }
      final position = _scroll.position;
      final target = position.maxScrollExtent;
      if ((position.pixels - target).abs() < 0.5) {
        if (_showJumpToLatest) setState(() => _showJumpToLatest = false);
        return;
      }
      if (!animate || MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: AppMotion.quick,
          curve: AppMotion.curve,
        );
      }
      if (_showJumpToLatest) setState(() => _showJumpToLatest = false);
    });
  }

  void _usePrompt(String prompt) {
    _input.text = prompt;
    widget.controller.saveDraft(_draftSession, prompt);
    _inputFocus.requestFocus();
  }

  Future<void> _newSession({String? folderName}) async {
    try {
      await widget.controller.startNewSession(
        clearReference: folderName != null,
        folderName: folderName,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
            ),
          ),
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

  void _openReference(String type, String id) {
    if (type == 'goal') {
      unawaited(openAssistantGoal(context, id));
    } else {
      unawaited(openAssistantMission(context, id));
    }
  }

  @override
  TextEditingController get composerInput => _input;

  @override
  FocusNode get composerInputFocus => _inputFocus;

  @override
  List<AssistantAttachment> get composerAttachments => _attachments;

  @override
  String? get composerDraftSession => _draftSession;

  @override
  bool get composerPicking => _picking;

  @override
  void composerSetPicking(bool value) => setState(() => _picking = value);

  @override
  AssistantVoiceController? get composerVoice => _voice;

  @override
  bool get composerRecordingVoice => _recordingVoice;

  @override
  void composerSetRecordingVoice(bool value) => _recordingVoice = value;

  @override
  String? get composerVoiceInputError => _voiceInputError;

  @override
  void composerSetVoiceInputError(String? value) => _voiceInputError = value;

  @override
  bool get composerFollowOutput => _followOutput;

  @override
  void composerSetFollowOutput(bool value) => _followOutput = value;

  @override
  bool get composerHasNewOutput => _hasNewOutput;

  @override
  void composerSetHasNewOutput(bool value) => _hasNewOutput = value;

  @override
  bool get composerShowJumpToLatest => _showJumpToLatest;

  @override
  void composerSetShowJumpToLatest(bool value) => _showJumpToLatest = value;

  @override
  void composerUpdate(VoidCallback update) => _update(update);

  @override
  void composerScrollToBottom({bool animate = true}) =>
      _scrollToBottom(animate: animate);

  @override
  Future<void> composerOpenSpeechSettings() => _openSpeechSettings();

  @override
  Future<void> composerOpenModelSettings() => _openModelSettings();

  @override
  Future<void> composerSelectPlanningModel(String profileId) =>
      _selectPlanningModel(profileId);

  @override
  Future<void> composerSwitchModel() => _switchModel();

  @override
  Future<void> composerCancelVoiceInput() => _cancelVoiceInput();

  @override
  Future<void> composerStartVoiceFor({required bool busy}) =>
      _startVoiceFor(busy: busy);

  @override
  List<ChatModelOption> composerSelectableModelOptions() =>
      _selectableModelOptions();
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
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('编辑后重发'),
    scrollable: true,
    insetPadding: const EdgeInsets.all(AppMetrics.spaceLg),
    content: SizedBox(
      width: 560,
      child: TextField(
        key: const Key('assistant-edit-message-input'),
        controller: _controller,
        minLines: 3,
        maxLines: 6,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: '消息内容'),
      ),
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
