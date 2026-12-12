part of 'assistant_page.dart';

/// 开发模式交互与界面装配，从规划会话主状态中解耦，避免两者耦合在同一文件。
extension _AssistantPageDevelopment on _AssistantPageState {
  bool get _developmentWebViewActive =>
      _developmentModeSelected &&
      _development.viewMode == DevelopmentViewMode.web &&
      _development.webReady;

  /// 主对话槽位：一旦打开过「完整 DSH」，在 `dsh web` 运行期间始终通过
  /// [IndexedStack] 保活，避免在「规划 ↔ 开发」或「精简视图 ↔ 完整 DSH」
  /// 之间频繁点击时反复销毁/重建原生 WebView 实例。
  Widget _buildConversationSlot(AssistantController controller) {
    final launchUrl = _development.webLaunchUrl;
    final showWeb = _developmentWebViewActive && launchUrl != null;

    if (!_development.webReady || launchUrl == null) {
      _developmentWebSurfaceMounted = false;
      _developmentWebMountedUrl = null;
    } else if (showWeb) {
      _developmentWebSurfaceMounted = true;
      _developmentWebMountedUrl = launchUrl;
    }

    final activeNativeOrPlanning = _developmentModeSelected
        ? _buildDevelopmentNativeConversation()
        : _buildPlanningConversation(controller);

    if (!_developmentWebSurfaceMounted || _developmentWebMountedUrl == null) {
      return activeNativeOrPlanning;
    }

    return IndexedStack(
      index: showWeb ? 1 : 0,
      children: [
        ExcludeFocus(excluding: showWeb, child: activeNativeOrPlanning),
        ExcludeFocus(
          excluding: !showWeb,
          child: ExcludeSemantics(
            excluding: !showWeb,
            child: DevelopmentWebSurface(
              key: const Key('development-web-surface'),
              launchUrl: _developmentWebMountedUrl!,
              controller: _developmentWebController,
              onOpenExternal: () => unawaited(_openDevelopmentExternalBrowser()),
              onSwitchToNative: () =>
                  _setDevelopmentViewMode(DevelopmentViewMode.native),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDevelopmentNativeConversation() => Column(
    children: [
      Expanded(
        child: DevelopmentModeView(
          controller: _development,
          scrollController: _developmentScroll,
          onUsePrompt: _useDevelopmentPrompt,
          onOpenSettings: _openSettings,
          onPickWorkspace: _pickDevelopmentWorkspace,
        ),
      ),
      if (_development.connected)
        DevelopmentComposer(
          controller: _development,
          input: _input,
          focusNode: _inputFocus,
          onSend: _sendDevelopment,
          onStop: () => unawaited(_development.stop()),
          onOpenSettings: _openSettings,
          onPickWorkspace: () => unawaited(_pickDevelopmentWorkspace()),
          modelOptions: _selectableModelOptions(),
          selectedProfileId: _development.selectedProfileId,
          onSelectModel: (id) => unawaited(_selectDevelopmentModel(id)),
          onPickModel: _openModelSettings,
          reasoningEfforts: _developmentReasoningEfforts(),
          reasoningEffort: _developmentReasoningEffort(),
          onSelectReasoningEffort: _selectDevelopmentReasoningEffort,
        ),
    ],
  );

  void _setDevelopmentViewMode(DevelopmentViewMode mode) {
    if (_development.viewMode == mode) return;
    _inputFocus.unfocus();
    unawaited(_development.setViewMode(mode));
  }

  Future<void> _openDevelopmentExternalBrowser() async {
    final raw = _development.webLaunchUrl;
    if (raw == null) return;
    final uri = Uri.tryParse(raw);
    if (uri == null) return;
    final opened = await url_launcher.launchUrl(
      uri,
      mode: url_launcher.LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法调起系统浏览器打开完整 DSH')),
      );
    }
  }

  List<Widget> _developmentHeaderActions(bool showNew, bool compact) {
    final connected = _development.connected;
    final webReady = _development.webReady;
    final webActive = _developmentWebViewActive;
    // 环境未连接或本轮进行中时，不可用的动作直接隐藏，不占位显示为灰色。
    final idle = connected && !_development.isRunning && !_development.sending;
    final opening = _development.openingSession;
    final canStartNew = _development.canChangeModel;

    if (webActive) {
      if (compact) {
        return [
          IconButton(
            key: const Key('development-view-mode-toggle'),
            tooltip: '切回精简视图',
            onPressed: () => _setDevelopmentViewMode(DevelopmentViewMode.native),
            icon: const Icon(Icons.view_compact_alt_outlined),
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _developmentWebController.reload,
                child: const Text('刷新完整 DSH'),
              ),
              PopupMenuItem(
                value: () => unawaited(_openDevelopmentExternalBrowser()),
                child: const Text('在外部浏览器打开'),
              ),
              PopupMenuItem(value: _openSettings, child: const Text('开发模式设置')),
            ],
          ),
        ];
      }
      return [
        TextButton.icon(
          key: const Key('development-view-mode-toggle'),
          onPressed: () => _setDevelopmentViewMode(DevelopmentViewMode.native),
          icon: const Icon(Icons.view_compact_alt_outlined, size: 18),
          label: const Text('精简视图'),
        ),
        IconButton(
          key: const Key('development-web-reload'),
          tooltip: '刷新完整 DSH',
          onPressed: _developmentWebController.reload,
          icon: const Icon(Icons.refresh_rounded),
        ),
        IconButton(
          key: const Key('development-web-open-external'),
          tooltip: '在外部浏览器打开',
          onPressed: () => unawaited(_openDevelopmentExternalBrowser()),
          icon: const Icon(Icons.open_in_new_rounded),
        ),
        IconButton(
          key: const Key('assistant-settings'),
          tooltip: '开发模式设置',
          onPressed: _openSettings,
          icon: const Icon(Icons.tune_outlined),
        ),
      ];
    }

    if ((connected || webReady) && compact) {
      return [
        PopupMenuButton<VoidCallback>(
          tooltip: '更多开发操作',
          icon: const Icon(Icons.more_horiz_rounded),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            if (webReady)
              PopupMenuItem(
                value: () => _setDevelopmentViewMode(DevelopmentViewMode.web),
                child: const Text('切换到完整 DSH'),
              ),
            if (idle && showNew)
              PopupMenuItem(
                enabled: canStartNew,
                value: _newDevelopmentSession,
                child: Text(opening ? '正在新建会话…' : '新会话'),
              ),
            if (connected)
              PopupMenuItem(
                value: _openDevelopmentWorkbench,
                child: const Text('开发工作台'),
              ),
            PopupMenuItem(value: _openSettings, child: const Text('开发模式设置')),
          ],
        ),
      ];
    }
    return [
      if (webReady)
        TextButton.icon(
          key: const Key('development-view-mode-toggle'),
          onPressed: () => _setDevelopmentViewMode(DevelopmentViewMode.web),
          icon: const Icon(Icons.web_asset_rounded, size: 18),
          label: const Text('完整 DSH'),
        ),
      if (idle && showNew)
        IconButton(
          key: const Key('assistant-new-session'),
          tooltip: opening ? '正在新建会话…' : '新会话',
          onPressed: canStartNew ? _newDevelopmentSession : null,
          icon: opening
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add_comment_outlined),
        ),
      if (connected)
        IconButton(
          key: const Key('assistant-development-workbench'),
          tooltip: '开发工作台',
          onPressed: _openDevelopmentWorkbench,
          icon: const Icon(Icons.widgets_outlined),
        ),
      IconButton(
        key: const Key('assistant-settings'),
        tooltip: '开发模式设置',
        onPressed: _openSettings,
        icon: const Icon(Icons.tune_outlined),
      ),
    ];
  }

  Widget _buildDevelopmentSidebarContent({bool closeDrawer = false}) =>
      DevelopmentSidebar(
        controller: _development,
        search: _sidebarSearch,
        onNewSession: () {
          if (closeDrawer) _closeSidebarDrawer();
          unawaited(_newDevelopmentSession());
        },
        onOpenSession: (id) {
          if (closeDrawer) _closeSidebarDrawer();
          unawaited(_selectDevelopmentSession(id));
        },
        onRenameSession: (session) =>
            unawaited(_renameDevelopmentSession(session)),
      );

  DevelopmentModelConfig _developmentModelConfig() =>
      DevelopmentModelConfig.fromCatalog(widget.controller.providerCatalog);

  List<ReasoningEffort> _developmentReasoningEfforts() => [
    for (final level in _development.offeredReasoningEfforts)
      ReasoningEffort.values.byName(level),
  ];

  ReasoningEffort? _developmentReasoningEffort() => ReasoningEffort.values
      .where((level) => level.name == _development.selectedReasoningEffort)
      .firstOrNull;

  Future<void> _selectDevelopmentReasoningEffort(ReasoningEffort effort) async {
    try {
      await _development.selectReasoningEffort(effort.name);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_development.describeError(error))),
      );
    }
  }

  void _developmentChanged() {
    if (!mounted || !_developmentModeSelected) return;
    final session = _development.currentSessionId;
    if (session != _developmentDraftSession) {
      _developmentDraftSession = session;
      _loadDevelopmentDraft();
      _developmentFollowOutput = true;
      _scrollDevelopmentToBottom();
    }
    final structure = [
      _development.connected,
      _development.webReady,
      _development.viewMode.wireName,
      _development.currentSessionId,
      _development.isRunning,
      _development.pendingApprovals.length,
      _development.transcript.items.map((item) => item.key).join(','),
      _development.modelDisplayName,
      _development.error,
      _development.modelWarning,
    ].join('|');
    final changed = structure != _lastDevelopmentStructure;
    _lastDevelopmentStructure = structure;
    if (changed && _developmentFollowOutput) _scrollDevelopmentToBottom();
    _refresh();
  }

  void _loadDevelopmentDraft() {
    final draft = _development.draft;
    if (!_recordingVoice && _input.text != draft) {
      _input.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
  }

  void _developmentScrollChanged() {
    if (!mounted || !_developmentScroll.hasClients) return;
    final position = _developmentScroll.position;
    final atLatest = position.maxScrollExtent - position.pixels < 80;
    if (atLatest != _developmentFollowOutput) {
      _refresh(() => _developmentFollowOutput = atLatest);
    }
  }

  void _scrollDevelopmentToBottom() {
    if (_developmentScrollScheduled) return;
    _developmentScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _developmentScrollScheduled = false;
      if (!mounted ||
          !_developmentScroll.hasClients ||
          !_developmentFollowOutput) {
        return;
      }
      _developmentScroll.jumpTo(_developmentScroll.position.maxScrollExtent);
    });
  }

  void _useDevelopmentPrompt(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _development.saveDraft(prompt);
    _inputFocus.requestFocus();
  }

  Future<void> _newDevelopmentSession() async {
    if (!_development.connected) {
      await _development.activate(config: _developmentModelConfig());
      return;
    }
    if (_development.isCurrentSessionBlank) {
      _inputFocus.requestFocus();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('当前已经是新会话')));
      }
      return;
    }
    if (!_development.canChangeModel) return;
    _development.saveDraft(_input.text);
    final before = _development.currentSessionId;
    try {
      await _development.startNewSession();
      if (!mounted) return;
      if (_development.currentSessionId != before) {
        _loadDevelopmentDraft();
        _developmentFollowOutput = true;
        _scrollDevelopmentToBottom();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_development.describeError(error))),
      );
    }
  }

  Future<void> _selectDevelopmentSession(String id) async {
    if (id == _development.currentSessionId) return;
    _development.saveDraft(_input.text);
    try {
      await _development.openSession(id);
      if (!mounted) return;
      _loadDevelopmentDraft();
      _developmentFollowOutput = true;
      _scrollDevelopmentToBottom();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_development.describeError(error))),
      );
    }
  }

  Future<void> _renameDevelopmentSession(SessionSummary session) async {
    final title = await showAssistantRenameDialog(
      context,
      initialTitle: _development.sessionTitle(session),
    );
    if (title == null || !mounted) return;
    try {
      await _development.renameSession(session.sessionId, title);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_development.describeError(error))),
      );
    }
  }

  Future<void> _pickDevelopmentWorkspace() async {
    if (!_development.connected) {
      await _development.activate(config: _developmentModelConfig());
      if (!mounted) return;
      if (!_development.connected) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_development.error ?? '请先安装并启动本机开发环境')),
        );
        return;
      }
    }
    final workspace = await showDevelopmentWorkspacePicker(
      context,
      _development,
    );
    if (workspace == null || !mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('新开发会话将使用 ${workspace.path}')));
  }

  Future<void> _sendDevelopment() async {
    final text = _input.text.trim();
    if (text.isEmpty ||
        !_development.connected ||
        _development.isRunning ||
        _development.sending ||
        _development.syncingModels) {
      return;
    }
    _input.clear();
    _development.saveDraft('');
    _developmentFollowOutput = true;
    try {
      await _development.send(text);
    } catch (_) {
      if (!mounted) return;
      if (_input.text.isEmpty) {
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _development.saveDraft(text);
      }
    }
    if (mounted) _scrollDevelopmentToBottom();
  }

  Future<void> _selectDevelopmentModel(String selected) async {
    if (!_development.canChangeModel) return;
    final sessionId = _development.currentSessionId;
    if (!mounted ||
        !_developmentModeSelected ||
        sessionId != _development.currentSessionId) {
      return;
    }
    try {
      await _development.selectModel(selected);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_development.describeError(error))),
      );
    }
  }

  Future<void> _openDevelopmentWorkbench() async {
    _development.saveDraft(_input.text);
    await openDetailPane<void>(
      context,
      label: '开发工作台',
      builder: (_) => DevelopmentWorkbenchPage(
        controller: _development,
        // 技能调用与创建模板都只填入输入框，由用户确认后再发送。
        onUseSkill: _useDevelopmentPrompt,
        onCreateSkill: _useDevelopmentPrompt,
      ),
    );
    if (mounted) {
      _loadDevelopmentDraft();
      _scrollDevelopmentToBottom();
    }
  }

  /// 开发会话的常驻侧栏：expanded、宽度足够且高度不低于 480。
  bool _developmentSidebarFits(double width) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return AppLayout.showsPersistentAssistantSidebar(
      width: width,
      height: size.height,
      textScale: textScale,
    );
  }
}
