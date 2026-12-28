part of 'assistant_page.dart';

extension _AssistantPageDevelopment on _AssistantPageState {
  bool get _developmentWebViewActive =>
      _developmentModeSelected &&
      !_librarySpaceSelected &&
      _development.viewMode == DevelopmentViewMode.web &&
      _development.webReady;

  Widget _buildConversationSlot(AssistantController controller) {
    final content = _buildConversationSurface(controller);
    final bridge = _development.bridge;
    if (bridge == null || !_developmentModeSelected || _librarySpaceSelected) {
      return content;
    }
    return DevelopmentReview(bridge: bridge, child: content);
  }

  Widget _buildConversationSurface(AssistantController controller) {
    if (_librarySpaceSelected && controller.library != null) {
      return PlanningLibraryWorkspace(
        library: controller.library!,
        embedded: true,
        onReferenceFile: _referenceLibraryFileFromSpace,
        onReferenceFiles: _referenceLibraryFilesFromSpace,
      );
    }
    final launchUrl = _development.webLaunchUrl;
    final showWeb = _developmentWebViewActive && launchUrl != null;
    if (!_development.webReady || launchUrl == null) {
      _developmentWebMountedUrl = null;
    } else if (showWeb) {
      _developmentWebMountedUrl = launchUrl;
    }
    final activeNativeOrPlanning = _developmentModeSelected
        ? _buildDevelopmentNativeConversation()
        : _buildPlanningConversation(controller);
    if (_developmentWebMountedUrl == null) {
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
              active:
                  showWeb &&
                  (DetailPaneScope.maybeOf(
                        context,
                      )?.isAssistantConversationVisibleTop ??
                      true),
              controller: _developmentWebController,
              onOpenExternal: () =>
                  unawaited(_openDevelopmentExternalBrowser()),
              onSwitchToNative: () =>
                  _setDevelopmentViewMode(DevelopmentViewMode.native),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDevelopmentNativeConversation() => DesktopDropOverlay(
    attachLabel: '松手添加到当前开发对话',
    onDropFiles: (paths, {required pasteAsText}) => unawaited(
      _ingestDevelopmentFilePaths(paths, pasteTextIntoInput: pasteAsText),
    ),
    onDropText: (text) {
      insertTextAtCursor(_input, text, onChanged: _development.saveDraft);
      _inputFocus.requestFocus();
    },
    child: Column(
      children: [
        Expanded(
          child: NotificationListener<UserScrollNotification>(
            onNotification: _developmentScroll.userScrolled,
            child: DevelopmentModeView(
              controller: _development,
              scrollController: _developmentScroll,
              onUsePrompt: _useDevelopmentPrompt,
              onOpenSettings: _openSettings,
              onPickWorkspace: _pickDevelopmentWorkspace,
            ),
          ),
        ),
        if (_development.connected)
          DevelopmentComposer(
            controller: _development,
            input: _input,
            focusNode: _inputFocus,
            onSend: _sendDevelopment,
            onStop: () => unawaited(_development.stop()),
            // 仅在目录为空且用户明确选择配置模型时跳转。
            onOpenSettings: _openModelSettings,
            attachments: _developmentAttachments,
            onRemoveAttachment: (_development.isRunning || _development.sending)
                ? null
                : (index) {
                    if (index < 0 || index >= _developmentAttachments.length) {
                      return;
                    }
                    _refresh(() => _developmentAttachments.removeAt(index));
                  },
            voice: _voice,
            recordingVoice: _recordingVoice,
            voiceError: _voiceInputError,
            onStartVoice:
                (!_development.connected ||
                    _development.isRunning ||
                    _development.sending)
                ? null
                : () => _startVoiceFor(
                    busy: _development.isRunning || _development.sending,
                  ),
            onCancelVoice: _cancelVoiceInput,
            onOpenSpeechSettings: _openSpeechSettings,
            onPickCamera:
                (kIsWeb || defaultTargetPlatform == TargetPlatform.android)
                ? () => _pickDevelopmentMedia(capture: true)
                : null,
            onPickImage: () => _pickDevelopmentMedia(capture: false),
            onPickFile: _pickDevelopmentWorkspaceFiles,
            onExportLog: _development.canExportSessionLog
                ? _exportDevelopmentLog
                : null,
            onSmartPaste:
                PlatformPortsScope.maybeOf(context)?.desktopInput.supported ==
                    true
                ? ({required pasteAsText}) => unawaited(
                    _handleDevelopmentSmartPaste(pasteAsText: pasteAsText),
                  )
                : null,
            voiceActive:
                _recordingVoice ||
                (_voice?.listening ?? false) ||
                (_voice?.busy ?? false),
          ),
      ],
    ),
  );

  Future<void> _handleDevelopmentSmartPaste({required bool pasteAsText}) async {
    final input = PlatformPortsScope.maybeOf(context)?.desktopInput;
    final clip = await input?.readClipboard();
    if (!mounted) return;
    switch (clip) {
      case DesktopClipboardFiles(:final paths):
        await _ingestDevelopmentFilePaths(
          paths,
          pasteTextIntoInput: pasteAsText,
        );
      case DesktopClipboardImage(:final name, :final bytes):
        if (!_development.supportsImages) {
          _showNotice('当前模型未开启图片输入，请先在「AI 模型」中开启图片输入或切换支持图片的模型');
          return;
        }
        if (_developmentAttachments.length >= AssistantAttachment.maxCount) {
          _showNotice('一次最多添加 ${AssistantAttachment.maxCount} 个附件');
          return;
        }
        _refresh(() {
          _developmentAttachments.add(
            DevelopmentPendingAttachment(
              name: name,
              bytes: bytes,
              isImage: true,
            ),
          );
        });
        _showNotice('已粘贴剪贴板图片');
      case null:
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final text = data?.text;
        if (mounted && text != null && text.isNotEmpty) {
          insertTextAtCursor(_input, text, onChanged: _development.saveDraft);
        }
    }
  }

  Future<void> _ingestDevelopmentFilePaths(
    List<String> paths, {
    bool pasteTextIntoInput = false,
  }) async {
    if (paths.isEmpty) return;
    final remaining =
        AssistantAttachment.maxCount - _developmentAttachments.length;
    if (!pasteTextIntoInput && remaining <= 0) {
      _showNotice('一次最多添加 ${AssistantAttachment.maxCount} 个附件');
      return;
    }
    final fileSources = PlatformPortsScope.of(context).fileSources;
    _refresh(() => _picking = true);
    try {
      final result = await AssistantFileIngestion.ingestPathsForDevelopment(
        paths: paths,
        library: widget.controller.library,
        remainingSlots: remaining,
        extractTextOnly: pasteTextIntoInput,
        openPath: fileSources.openPath,
        releaseSource: fileSources.release,
      );
      if (result.extractedTexts.isNotEmpty && mounted) {
        final prefix = _input.text.isNotEmpty && !_input.text.endsWith('\n')
            ? '\n'
            : '';
        insertTextAtCursor(
          _input,
          '$prefix${result.extractedTexts.join('\n\n')}',
          onChanged: _development.saveDraft,
        );
        _inputFocus.requestFocus();
      }
      if (result.files.isNotEmpty && mounted) {
        final allowImages = _development.supportsImages;
        var downgradedImageCount = 0;
        _refresh(() {
          for (final file in result.files) {
            final treatAsImage = file.isImage && allowImages;
            if (file.isImage && !allowImages) downgradedImageCount++;
            _developmentAttachments.add(
              DevelopmentPendingAttachment(
                name: file.name,
                bytes: file.bytes,
                isImage: treatAsImage,
              ),
            );
          }
        });
        if (downgradedImageCount > 0) {
          _showNotice('当前模型未开启图片输入，已将 $downgradedImageCount 张图片作为普通文件上传');
        }
      }
      if (!mounted) return;
      final notes = <String>[
        if (result.extractedTexts.isNotEmpty)
          '已提取 ${result.extractedTexts.length} 个文件的文字到输入框',
        if (result.files.isNotEmpty) '已添加 ${result.files.length} 个文件到开发对话',
        if (result.skippedCount > 0) '超出单条消息上限，已跳过 ${result.skippedCount} 个文件',
        if (result.skippedNonFileCount > 0)
          '暂不支持拖入文件夹，已跳过 ${result.skippedNonFileCount} 项',
      ];
      if (notes.isNotEmpty) _showNotice(notes.join('；'));
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '拖入文件失败'));
      }
    } finally {
      if (mounted) _refresh(() => _picking = false);
    }
  }

  void _setDevelopmentViewMode(DevelopmentViewMode mode) {
    if (_development.viewMode == mode) return;
    _inputFocus.unfocus();
    unawaited(_development.setViewMode(mode));
  }

  Future<void> _openDevelopmentExternalBrowser() async {
    final raw = _development.webLaunchUrl;
    final uri = raw == null ? null : Uri.tryParse(raw);
    if (uri == null) return;
    final opened = await url_launcher.launchUrl(
      uri,
      mode: url_launcher.LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法调起系统浏览器打开完整 DSH')));
    }
  }

  List<Widget> _developmentHeaderActions(bool showNew, bool compact) {
    final connected = _development.connected;
    final webReady = _development.webReady;
    final idle = connected && !_development.isRunning && !_development.sending;
    final opening = _development.openingSession;
    final canStartNew = _development.canChangeModel;
    if ((connected || webReady) && compact) {
      return [
        PopupMenuButton<VoidCallback>(
          popUpAnimationStyle: AppMotion.overlayStyle(context),
          tooltip: '更多开发操作',
          icon: const Icon(Icons.more_horiz_rounded),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            if (webReady)
              PopupMenuItem(
                value: () => _setDevelopmentViewMode(DevelopmentViewMode.web),
                child: const AppMenuLabel(
                  label: '切换到完整 DSH',
                  icon: Icons.web_asset_rounded,
                ),
              ),
            if (idle && showNew)
              PopupMenuItem(
                enabled: canStartNew,
                value: _newDevelopmentSession,
                child: AppMenuLabel(
                  label: opening ? '正在新建会话…' : '新会话',
                  icon: Icons.add_comment_outlined,
                  enabled: canStartNew,
                ),
              ),
            if (connected)
              PopupMenuItem(
                value: _openDevelopmentWorkbench,
                child: const AppMenuLabel(
                  label: '开发工作台',
                  icon: Icons.widgets_outlined,
                ),
              ),
            PopupMenuItem(
              value: _openSettings,
              child: const AppMenuLabel(
                label: '开发模式设置',
                icon: Icons.settings_outlined,
              ),
            ),
          ],
        ),
      ];
    }
    return [
      if (webReady)
        IconButton(
          key: const Key('development-view-mode-toggle'),
          tooltip: '切换到完整 DSH',
          onPressed: () => _setDevelopmentViewMode(DevelopmentViewMode.web),
          icon: const Icon(Icons.web_asset_rounded),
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
        icon: const Icon(Icons.settings_outlined),
      ),
    ];
  }

  Widget _buildDevelopmentSidebarContent({bool closeDrawer = false}) =>
      DevelopmentSidebar(
        controller: _development,
        search: _sidebarSearch,
        onNewSession: () {
          if (closeDrawer) _closeSidebarDrawer();
          if (_librarySpaceSelected) {
            _refresh(() => _librarySpaceSelected = false);
          }
          unawaited(_newDevelopmentSession());
        },
        onOpenSession: (id) {
          if (closeDrawer) _closeSidebarDrawer();
          unawaited(_selectDevelopmentSession(id));
        },
        onRenameSession: (session) =>
            unawaited(_renameDevelopmentSession(session)),
      );

  void _developmentChanged() {
    if (!mounted || !_developmentModeSelected) return;
    final session = _development.currentSessionId;
    if (session != _developmentDraftSession) {
      _developmentDraftSession = session;
      _developmentAttachments.clear();
      _loadDevelopmentDraft();
      _developmentScroll.select(session);
    }
    _developmentScroll.output(changed: false);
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

  void _useDevelopmentPrompt(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _development.saveDraft(prompt);
    _inputFocus.requestFocus();
  }

  void _afterDevelopmentSessionSwitch() {
    _loadDevelopmentDraft();
    _developmentScroll.restore();
  }

  void _showDevelopmentError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(_development.describeError(error))));
  }

  Future<void> _newDevelopmentSession() async {
    if (!_development.connected) {
      await _development.activate(config: widget.controller.providerCatalog);
      return;
    }
    if (_development.canReuseBlankSession) {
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
        _afterDevelopmentSessionSwitch();
      }
    } catch (error) {
      _showDevelopmentError(error);
    }
  }

  Future<void> _selectDevelopmentSession(String id) async {
    if (_librarySpaceSelected) {
      _refresh(() => _librarySpaceSelected = false);
    }
    if (id == _development.currentSessionId) return;
    _development.saveDraft(_input.text);
    try {
      await _development.openSession(id);
      if (!mounted) return;
      _afterDevelopmentSessionSwitch();
    } catch (error) {
      _showDevelopmentError(error);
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
      _showDevelopmentError(error);
    }
  }

  Future<void> _pickDevelopmentWorkspace() async {
    if (!_development.connected) {
      await _development.activate(config: widget.controller.providerCatalog);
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

  String _imageMediaType(AssistantAttachment file) {
    final block = file.block;
    if (block is ImageBlock) {
      final dataMime = Uri.tryParse(block.url)?.data?.mimeType;
      if (dataMime != null && dataMime.isNotEmpty) return dataMime;
    }
    return switch (file.name.split('.').last.toLowerCase()) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      _ => 'image/jpeg',
    };
  }

  DevelopmentPendingAttachment _toDevelopmentAttachment(
    AssistantAttachment file,
  ) => DevelopmentPendingAttachment(
    name: file.name,
    bytes: file.bytes,
    isImage: file.isImage,
    mediaType: file.isImage
        ? _imageMediaType(file)
        : 'application/octet-stream',
  );

  Future<void> _pickDevelopmentAttachments(
    Future<List<DevelopmentPendingAttachment>> Function(int remaining) pick,
  ) async {
    if (_picking) return;
    _refresh(() => _picking = true);
    try {
      final remaining =
          AssistantAttachment.maxCount - _developmentAttachments.length;
      if (remaining <= 0) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('一次最多添加 ${AssistantAttachment.maxCount} 个附件'),
            ),
          );
        }
        return;
      }
      final files = await pick(remaining);
      if (!mounted || files.isEmpty) return;
      _refresh(() => _developmentAttachments.addAll(files));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userErrorMessage(error, fallback: '附件未能加入'))),
        );
      }
    } finally {
      if (mounted) _refresh(() => _picking = false);
    }
  }

  Future<void> _pickDevelopmentMedia({required bool capture}) {
    if (!_development.supportsImages) {
      _showNotice('当前模型未开启图片输入，请先在「AI 模型」中开启图片输入或切换支持图片的模型');
      return Future.value();
    }
    return _pickDevelopmentAttachments((remaining) async {
      final files = capture
          ? [?await _captureImage()]
          : await PlatformPortsScope.of(context).attachments.pickAttachments(
              image: true,
              maxCount: remaining,
              onOversizedImage: _compressImage,
            );
      return files.map(_toDevelopmentAttachment).toList();
    });
  }

  Future<void> _pickDevelopmentWorkspaceFiles() =>
      _pickDevelopmentAttachments((remaining) async {
        final picked = await PlatformPortsScope.of(
          context,
        ).attachments.pickDevelopmentFiles(maxCount: remaining);
        return [
          for (final file in picked)
            DevelopmentPendingAttachment(
              name: file.name,
              bytes: file.bytes,
              isImage: false,
            ),
        ];
      });

  Future<void> _exportDevelopmentLog() async {
    try {
      final exported = await _development.exportCurrentSessionLog();
      if (!mounted) return;
      final saved = await AssistantScope.maybeOf(
        context,
      )?.device?.saveBackup(exported.bytes, exported.fileName);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved == null ? '已取消导出会话日志' : '已导出会话日志 ${exported.fileName}',
          ),
        ),
      );
    } catch (error) {
      _showDevelopmentError(error);
    }
  }

  Future<void> _sendDevelopment() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _developmentAttachments.isEmpty) ||
        !_development.connected ||
        _development.isRunning ||
        _development.sending ||
        _development.syncingModels) {
      return;
    }
    final sessionId = _development.currentSessionId;
    final attachments = List<DevelopmentPendingAttachment>.of(
      _developmentAttachments,
    );
    _input.clear();
    _refresh(() => _developmentAttachments.clear());
    _development.saveDraft('');
    _developmentScroll.follow();
    try {
      await _development.send(text, attachments: attachments);
    } catch (_) {
      if (!mounted || sessionId != _development.currentSessionId) return;
      if (_input.text.isEmpty) {
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _development.saveDraft(text);
      }
      if (_developmentAttachments.isEmpty && attachments.isNotEmpty) {
        _refresh(() => _developmentAttachments.addAll(attachments));
      }
    }
    if (mounted) _developmentScroll.output(changed: false);
  }

  Future<void> _openDevelopmentWorkbench() async {
    _development.saveDraft(_input.text);
    await openDetailPane<void>(
      context,
      label: '开发工作台',
      builder: (_) => DevelopmentWorkbenchPage(
        controller: _development,
        onUseSkill: _useDevelopmentPrompt,
        onCreateSkill: _useDevelopmentPrompt,
      ),
    );
    if (mounted) {
      _loadDevelopmentDraft();
      _developmentScroll.output(changed: false);
    }
  }

  bool _developmentSidebarFits(double width) =>
      AppLayout.showsPersistentAssistantSidebar(
        width: width,
        height: MediaQuery.sizeOf(context).height,
        textScale: MediaQuery.textScalerOf(context).scale(1),
      );
}
