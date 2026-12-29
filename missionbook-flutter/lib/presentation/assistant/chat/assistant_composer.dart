part of 'assistant_page.dart';

/// 输入区与会话页面共用同一份草稿、焦点和语音状态。
extension _AssistantComposer on _AssistantPageState {
  bool _canSubmitDraft(
    AssistantController controller,
    TextEditingValue value,
  ) =>
      (value.text.trim().isNotEmpty ||
          (!_goalMode && _attachments.isNotEmpty)) &&
      (controller.isRunning ? !_goalMode : !controller.isBusy) &&
      !controller.needsOutcomeResolution &&
      !controller.compacting &&
      !controller.initializing &&
      !_picking &&
      !(_voice?.busy ?? false) &&
      !(_voice?.listening ?? false) &&
      value.composing.isCollapsed;

  Widget _buildComposer(
    AssistantController controller,
  ) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _input,
    builder: (context, value, _) {
      final desktopKeyboard = isDesktopKeyboardPlatform;
      final colors = Theme.of(context).colorScheme;
      final goalMode = _goalMode;
      final slashOpen =
          !goalMode &&
          !controller.isBusy &&
          planningSlashQuery(value) != null &&
          _dismissedSlashText != value.text;
      final hasDraftContent = goalMode
          ? value.text.trim().isNotEmpty
          : value.text.trim().isNotEmpty || _attachments.isNotEmpty;
      final canStop = controller.isRunning;
      final canSubmit = _canSubmitDraft(controller, value);
      final action = canSubmit
          ? () => unawaited(_send())
          : canStop && !hasDraftContent
          ? controller.stop
          : null;
      return ChatComposerSurface(
        outerKey: const Key('assistant-composer'),
        header: slashOpen
            ? _PlanningSlashPalette(
                onSelectGoal: () => _activateGoalMode(fromSlash: true),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (controller.hasUnsentDrafts)
              Row(
                children: [
                  const Expanded(child: Text('有未发送成功的内容，已保留')),
                  TextButton(
                    onPressed: () {
                      if (_input.text.isNotEmpty || _attachments.isNotEmpty) {
                        _showNotice('请先发送或保存当前草稿，再恢复未发送内容');
                        return;
                      }
                      controller.restoreUnsentDraft();
                    },
                    child: const Text('恢复'),
                  ),
                ],
              ),
            if (_attachments.isNotEmpty)
              SizedBox(
                height: AppMetrics.touchTargetMin,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _attachments.length,
                  separatorBuilder: (_, index) =>
                      const SizedBox(width: AppMetrics.spaceSm),
                  itemBuilder: (context, index) {
                    final file = _attachments[index];
                    if (file.isImage) {
                      return Material(
                        color: colors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Tooltip(
                          message: '预览图片 ${file.name}',
                          child: InkWell(
                            onTap: () => _previewAttachment(file),
                            child: SizedBox.square(
                              dimension: AppMetrics.touchTargetMin,
                              child: Padding(
                                padding: const EdgeInsets.all(
                                  AppMetrics.spaceXs,
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusSm,
                                  ),
                                  child: Image.memory(
                                    file.bytes,
                                    cacheWidth: 80,
                                    fit: BoxFit.cover,
                                    semanticLabel: '预览图片 ${file.name}',
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    final libraryRef = parseLibraryReference(file);
                    final chipName =
                        libraryRef?['name'] as String? ?? file.name;
                    return InputChip(
                      avatar: Icon(
                        libraryRef != null
                            ? Icons.library_books_outlined
                            : Icons.description_outlined,
                        size: AppMetrics.iconMd,
                      ),
                      label: SizedBox(
                        width: 108,
                        child: Text(chipName, overflow: TextOverflow.ellipsis),
                      ),
                      onPressed: () => _previewAttachment(file),
                      onDeleted: controller.isBusy
                          ? null
                          : () => controller.saveAttachments(
                              _draftSession,
                              [..._attachments]..remove(file),
                            ),
                      deleteButtonTooltipMessage: '移除 $chipName',
                    );
                  },
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (goalMode)
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppMetrics.spaceMd,
                      right: AppMetrics.spaceSm,
                    ),
                    child: _GoalTag(onRemove: _cancelGoalMode),
                  ),
                Expanded(
                  child: _recordingVoice && _voice != null
                      ? AssistantVoiceStatus(voice: _voice!, draft: _input.text)
                      : TextField(
                          key: const Key('assistant-input'),
                          controller: _input,
                          autofocus:
                              widget.showBack &&
                              AppLayout.windowClassOf(context) ==
                                  WindowClass.compact,
                          focusNode: _inputFocus,
                          readOnly:
                              (_voice?.listening ?? false) ||
                              (_voice?.busy ?? false),
                          onChanged: (text) {
                            _voiceInputError = null;
                            if (_dismissedSlashText != null &&
                                _dismissedSlashText != text) {
                              _dismissedSlashText = null;
                            }
                            controller.saveDraft(_draftSession, text);
                          },
                          minLines: 1,
                          maxLines: chatComposerMaxLines(context),
                          textInputAction: desktopKeyboard
                              ? TextInputAction.newline
                              : TextInputAction.send,
                          // 输入法「发送」动作默认会让输入框失焦，接管完成回调只清理组合态，
                          // 发送后保持焦点，用户可以直接继续输入下一条。
                          onEditingComplete: _input.clearComposing,
                          onSubmitted: !desktopKeyboard && slashOpen
                              ? (_) => _activateGoalMode(fromSlash: true)
                              : !desktopKeyboard && canSubmit
                              ? (_) => _send()
                              : null,
                          decoration: InputDecoration(
                            hintText: goalMode
                                ? '描述要持续推进的目标…'
                                : canStop
                                ? _sendingMode == PlanningMessageMode.queue
                                      ? '继续发消息，发送后自动排队…'
                                      : '继续发消息，引导当前轮…'
                                : '发消息给${controller.persona.name}…',
                            filled: false,
                            contentPadding: chatComposerInputPadding(context),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                ),
              ],
            ),
            if (_voiceInputError != null)
              AssistantVoiceErrorNotice(
                error: _voiceInputError!,
                onOpenSettings: _openSpeechSettings,
                settingsKey: const Key('assistant-voice-open-settings'),
              ),
            if (_readAloud case final reader?)
              ListenableBuilder(
                listenable: reader,
                builder: (context, _) => reader.error == null
                    ? const SizedBox.shrink()
                    : Text(
                        reader.error!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.error,
                        ),
                      ),
              ),
            if (_recordingVoice)
              AssistantVoiceActions(
                cancelKey: const Key('assistant-composer-voice'),
                finishKey: const Key('assistant-send'),
                onCancel: _cancelVoiceInput,
                onFinish: _voice!.listening ? _voice!.stop : null,
              )
            else
              _composerTools(
                controller,
                canStop: canStop,
                hasDraftContent: hasDraftContent,
                action: action,
              ),
          ],
        ),
      );
    },
  );

  ButtonStyle get _toolStyle => chatComposerToolStyle(context);

  Widget _composerTools(
    AssistantController controller, {
    required bool canStop,
    required bool hasDraftContent,
    required VoidCallback? action,
  }) {
    final enabled = controller.initialized && !controller.isBusy;
    final modelControlEnabled =
        controller.initialized &&
        !controller.initializing &&
        !controller.configuring &&
        !controller.compacting &&
        !controller.needsOutcomeResolution;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄屏优先保证附件、权限、语音与发送同排可点，用量入口提前收进菜单。
        final composingDuringRun = canStop && hasDraftContent;
        final slots =
            5 + (_voice == null ? 0 : 1) + (composingDuringRun ? 2 : 0);
        final steer = _sendingMode == PlanningMessageMode.steer;
        final usageInMenu =
            constraints.maxWidth < slots * AppMetrics.touchTargetMin;
        return ChatComposerTools(
          leading: [
            _attachmentMenu(controller, usageInMenu: usageInMenu),
            _permissionMenu(
              controller,
              enabled: enabled,
              showLabel: constraints.maxWidth >= 460,
            ),
            if (_voice != null) _voiceButton(controller),
          ],

          trailing: [
            if (!usageInMenu) _contextIndicator(controller),
            if (composingDuringRun) ...[
              IconButton(
                key: const Key('assistant-queue-steer-toggle'),
                tooltip: steer ? '本条将引导当前轮，点击改为排队' : '本条将排队，点击改为引导当前轮',
                style: chatComposerToolStyle(context, active: steer),
                icon: Icon(
                  steer
                      ? Icons.subdirectory_arrow_right_rounded
                      : Icons.playlist_add_rounded,
                  size: AppMetrics.iconMd,
                ),
                onPressed: () => _refresh(() {
                  _nextMessageMode = steer
                      ? PlanningMessageMode.queue
                      : PlanningMessageMode.steer;
                }),
              ),
              IconButton(
                key: const Key('assistant-stop'),
                tooltip: '停止本轮',
                style: _toolStyle,
                onPressed: controller.stop,
                icon: const Icon(Icons.stop_rounded, size: AppMetrics.iconMd),
              ),
            ],
          ],

          model: ChatModelControl(
            key: ValueKey((
              'planning',
              controller.draftKey,
              controller.modelProfileId,
            )),
            modelName: controller.modelDisplayName,
            efforts: controller.reasoningEfforts,
            current: controller.reasoningEffort,
            onSelect: modelControlEnabled
                ? (effort) => _selectReasoning(controller, effort)
                : null,
            modelOptions: chatModelOptions(widget.controller.providerCatalog),
            selectedProfileId: controller.modelProfileId,
            onSelectModel: modelControlEnabled
                ? (id) => unawaited(_selectPlanningModel(id))
                : null,
            onPickModel: modelControlEnabled ? _switchModel : null,
          ),

          send: ChatSendButton(
            buttonKey: const Key('assistant-send'),
            surfaceKey: const Key('assistant-send-surface'),
            running: canStop && !hasDraftContent,
            onPressed: action,
          ),
        );
      },
    );
  }

  Widget _permissionMenu(
    AssistantController controller, {
    required bool enabled,
    required bool showLabel,
  }) {
    final mode = controller.permissionMode;
    return ChatComposerMenu<AssistantPermissionMode>(
      key: const Key('assistant-permission-menu'),
      tooltip: '操作权限 · ${mode.label}',
      enabled: enabled,
      label: showLabel ? mode.label : null,
      icon: Icon(
        Icons.shield_outlined,
        size: showLabel ? AppMetrics.iconSm : AppMetrics.iconMd,
      ),
      onSelected: (value) async {
        try {
          await controller.setPermissionMode(value);
        } catch (error) {
          if (mounted) {
            _showNotice(userErrorMessage(error, fallback: '操作权限未保存，请重试'));
          }
        }
      },
      items: [
        for (final option in AssistantPermissionMode.values)
          ChatComposerMenuItem(
            key: ValueKey('assistant-permission-${option.name}'),
            value: option,
            label: option.label,
            subtitle: option.description,
            selected: option == mode,
          ),
      ],
    );
  }

  Widget _attachmentMenu(
    AssistantController controller, {
    required bool usageInMenu,
  }) => ChatComposerMenu<String>(
    key: const Key('assistant-add-attachment'),
    tooltip: '附件、目标与快捷指令',
    enabled:
        !controller.compacting &&
        !controller.initializing &&
        !controller.needsOutcomeResolution &&
        !_picking &&
        !(_voice?.busy ?? false) &&
        !(_voice?.listening ?? false),
    onSelected: _composerAction,
    icon: _picking
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.add_rounded, size: AppMetrics.iconMd),
    items: [
      _composerMenuItem(
        'goal',
        Icons.track_changes_rounded,
        controller.activePlanningGoal == null ? '设定目标' : '更新目标',
        key: const Key('assistant-goal-menu-item'),
        subtitle: '把这条消息设为持续目标，自动跨轮推进',
        enabled: !controller.isBusy,
      ),
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        _composerMenuItem(
          'camera',
          Icons.photo_camera_outlined,
          '拍照',
          enabled: _attachments.length < AssistantAttachment.maxCount,
        ),
      _composerMenuItem(
        'image',
        Icons.image_outlined,
        '添加图片',
        enabled: _attachments.length < AssistantAttachment.maxCount,
      ),
      if (widget.controller.library != null)
        _composerMenuItem(
          'library',
          Icons.library_books_outlined,
          '个人资料库',
          enabled: _attachments.length < AssistantAttachment.maxCount,
        ),
      _composerMenuItem(
        'file',
        Icons.attach_file,
        '添加文件',
        subtitle: widget.controller.library != null
            ? '任意格式，大文件自动存入资料库'
            : '支持文本、代码与图片附件',
        enabled: _attachments.length < AssistantAttachment.maxCount,
      ),
      if (isDesktopKeyboardPlatform)
        _composerMenuItem('shortcuts', Icons.keyboard_outlined, '快捷键说明'),
      if (usageInMenu)
        _composerMenuItem('usage', Icons.data_usage_outlined, '用量'),
    ],
  );

  Widget _voiceButton(AssistantController controller) => IconButton(
    key: const Key('assistant-composer-voice'),
    tooltip: '语音输入',
    style: _toolStyle,
    onPressed:
        controller.isBusy ||
            controller.compacting ||
            controller.initializing ||
            controller.needsOutcomeResolution ||
            _picking ||
            _voice!.busy ||
            _voice!.listening
        ? null
        : _toggleVoice,
    icon: const Icon(Icons.mic_none_rounded, size: AppMetrics.iconMd),
  );

  Future<void> _selectReasoning(
    AssistantController controller,
    ReasoningEffort effort,
  ) async {
    try {
      await controller.setReasoningEffort(effort);
      if (mounted && controller.isRunning) {
        _showNotice('思考档位已保存，将在当前生成结束后用于下一轮');
      }
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '思考程度未保存，请重试'));
      }
    }
  }

  ChatComposerMenuItem<String> _composerMenuItem(
    String value,
    IconData icon,
    String label, {
    Key? key,
    String? subtitle,
    bool enabled = true,
  }) => ChatComposerMenuItem(
    key: key,
    value: value,
    icon: icon,
    label: label,
    subtitle: subtitle,
    enabled: enabled,
  );

  Map<ShortcutActivator, VoidCallback> _pageShortcuts(
    AssistantController controller,
  ) => {
    const SingleActivator(LogicalKeyboardKey.keyU, control: true): () {
      if (_developmentModeSelected) {
        if (_development.connected && !_picking) {
          unawaited(_pickDevelopmentWorkspaceFiles());
        }
      } else if (!controller.isBusy && !_picking) {
        unawaited(_composerAction('file'));
      }
    },
    const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
      if (!_developmentModeSelected &&
          controller.library != null &&
          !controller.isBusy &&
          !_picking) {
        unawaited(_composerAction('library'));
      }
    },
    const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
      if (_developmentModeSelected) {
        if (_development.canChangeModel &&
            !_development.isRunning &&
            !_development.sending) {
          unawaited(_newDevelopmentSession());
        }
      } else if (!controller.isBusy) {
        unawaited(_newSession());
      }
    },
    const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
      _refresh(() => _sidebarCollapsed = !_sidebarCollapsed);
    },
    const SingleActivator(LogicalKeyboardKey.slash, control: true): () {
      unawaited(showAssistantShortcutsDialog(context));
    },
  };

  KeyEventResult _handlePlanningKeyEvent(FocusNode node, KeyEvent event) {
    final controller = widget.controller;
    final slashOpen =
        !_goalMode &&
        !controller.isBusy &&
        planningSlashQuery(_input.value) != null &&
        _dismissedSlashText != _input.text;
    if (slashOpen) {
      return handleComposerHardwareKey(
        event: event,
        controller: _input,
        onTextChanged: (text) {
          _voiceInputError = null;
          controller.saveDraft(_draftSession, text);
        },
        overlayOpen: true,
        onAcceptOverlay: () => _activateGoalMode(fromSlash: true),
        onEscape: () {
          _refresh(() => _dismissedSlashText = _input.text);
          return true;
        },
      );
    }
    final canSubmit = _canSubmitDraft(controller, _input.value);
    return handleComposerHardwareKey(
      event: event,
      controller: _input,
      onTextChanged: (text) {
        _voiceInputError = null;
        controller.saveDraft(_draftSession, text);
      },
      onSubmit: canSubmit ? () => unawaited(_send()) : null,
      onEscape: () {
        if (_recordingVoice) {
          unawaited(_cancelVoiceInput());
          return true;
        }
        if (controller.isRunning) {
          controller.stop();
          return true;
        }
        if (_inputFocus.hasFocus) {
          _inputFocus.unfocus();
          return true;
        }
        return false;
      },
      onRecallPrevious: () => _recallLastUserMessage(controller),
      onSmartPaste:
          PlatformPortsScope.maybeOf(context)?.desktopInput.supported == true
          ? ({required pasteAsText}) =>
                unawaited(_handlePlanningSmartPaste(pasteAsText: pasteAsText))
          : null,
    );
  }

  void _recallLastUserMessage(AssistantController controller) {
    final lastUser = controller.transcript.whereType<UserMessage>().lastOrNull;
    if (lastUser == null) return;
    final parts = [
      for (final block in lastUser.content)
        if (block is TextBlock && AssistantAttachment.textFile(block) == null)
          block.text.trim(),
    ].where((s) => s.isNotEmpty);
    final text = parts.join('\n');
    if (text.isEmpty) return;
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    controller.saveDraft(_draftSession, text);
  }

  Future<void> _handlePlanningSmartPaste({required bool pasteAsText}) async {
    final input = PlatformPortsScope.maybeOf(context)?.desktopInput;
    if (input == null) return;
    final clip = await input.readClipboard();
    if (!mounted) return;
    switch (clip) {
      case DesktopClipboardFiles(:final paths):
        await _ingestFilePaths(paths, pasteTextIntoInput: pasteAsText);
      case DesktopClipboardImage(:final name, :final bytes):
        if (!widget.controller.supportsImages) {
          final result = await AssistantFileIngestion.ingestSourcesForPlanning(
            sources: [
              (
                name: name,
                length: bytes.length,
                openRead: () => Stream.value(bytes),
              ),
            ],
            library: widget.controller.library,
            supportsImages: false,
            remainingSlots: AssistantAttachment.maxCount - _attachments.length,
            existingTotalBytes: _existingAttachmentsBytes,
            existingTextCharacters: _existingAttachmentsTextChars,
            onOversizedImage: _compressImage,
          );
          _applyPlanningIngestionResult(
            result,
            targetKey: widget.controller.draftKey,
          );
          return;
        }
        if (_attachments.length >= AssistantAttachment.maxCount) {
          _showNotice('一次最多添加 ${AssistantAttachment.maxCount} 个附件');
          return;
        }
        try {
          final file = bytes.length > AssistantAttachment.maxImageBytes
              ? await _compressImage(name, bytes)
              : AssistantAttachment.fromBytes(name, bytes);
          if (file != null && mounted) {
            widget.controller.addAttachments([file], target: _draftSession);
            _showNotice('已粘贴剪贴板图片');
          }
        } catch (error) {
          if (mounted) {
            _showNotice(userErrorMessage(error, fallback: '剪贴板图片未能加入'));
          }
        }
      case null:
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final text = data?.text;
        if (mounted && text != null && text.isNotEmpty) {
          insertTextAtCursor(
            _input,
            text,
            onChanged: (next) {
              _voiceInputError = null;
              widget.controller.saveDraft(_draftSession, next);
            },
          );
        }
    }
  }

  Future<void> _composerAction(String action) async {
    switch (action) {
      case 'goal':
        if (!widget.controller.isBusy) _activateGoalMode();
      case 'camera':
        await _pickAttachment(true, capture: true);
      case 'image':
        await _pickAttachment(true);
      case 'library':
        final controller = widget.controller;
        final target = controller.draftKey;
        _refresh(() => _picking = true);
        try {
          final result = await Navigator.of(context).push<Object?>(
            MaterialPageRoute<Object?>(
              builder: (_) => PlanningLibraryPage(library: controller.library!),
            ),
          );
          final selected = switch (result) {
            final Map<String, Object?> one => [one],
            final List<Map<String, Object?>> many => many,
            final List<Object?> raw => [
              for (final item in raw)
                if (item is Map) item.cast<String, Object?>(),
            ],
            _ => const <Map<String, Object?>>[],
          };
          if (selected.isEmpty) return;
          controller.addAttachments([
            for (final info in selected) libraryReference(info),
          ], target: target);
          if (mounted) {
            _showNotice(
              selected.length == 1 ? '已添加资料引用' : '已添加 ${selected.length} 个资料引用',
            );
          }
        } catch (e) {
          if (mounted) {
            _showNotice(userErrorMessage(e, fallback: '资料导入失败，请检查文件'));
          }
        } finally {
          if (mounted) _refresh(() => _picking = false);
        }
      case 'file':
        await _pickAnyFiles();
      case 'shortcuts':
        await showAssistantShortcutsDialog(context);
      case 'usage':
        await showAssistantUsage(context, widget.controller);
    }
  }

  int get _existingAttachmentsBytes =>
      _attachments.fold<int>(0, (sum, file) => sum + file.bytes.length);

  int get _existingAttachmentsTextChars =>
      _attachments.fold<int>(0, (sum, file) {
        final block = file.block;
        return sum + (block is TextBlock ? block.text.length : 0);
      });

  void _applyPlanningIngestionResult(
    PlanningFileIngestionResult result, {
    required String targetKey,
  }) {
    final controller = widget.controller;
    if (result.extractedTexts.isNotEmpty && mounted) {
      final joined = result.extractedTexts.join('\n\n');
      final prefix = _input.text.isNotEmpty && !_input.text.endsWith('\n')
          ? '\n'
          : '';
      insertTextAtCursor(
        _input,
        '$prefix$joined',
        onChanged: (next) {
          _voiceInputError = null;
          controller.saveDraft(targetKey, next);
        },
      );
      _inputFocus.requestFocus();
    }
    if (result.attachments.isNotEmpty) {
      controller.addAttachments(result.attachments, target: targetKey);
    }
    if (!mounted) return;
    final notes = <String>[
      if (result.extractedTexts.isNotEmpty)
        '已提取 ${result.extractedTexts.length} 个文件的文字到输入框',
      if (result.storedLibraryNames.isNotEmpty)
        result.storedLibraryNames.length == 1
            ? '已存入个人资料库并引用：${result.storedLibraryNames.first}'
            : '已存入个人资料库并引用 ${result.storedLibraryNames.length} 个文件',
      if (result.skippedCount > 0) '超出单条消息上限，已跳过 ${result.skippedCount} 个文件',
      if (result.skippedNonFileCount > 0)
        '暂不支持拖入文件夹，已跳过 ${result.skippedNonFileCount} 项',
      if (result.extractedTexts.isEmpty &&
          result.storedLibraryNames.isEmpty &&
          result.attachments.isNotEmpty &&
          targetKey != controller.draftKey)
        '附件已加入原会话草稿',
    ];
    if (notes.isNotEmpty) {
      _showNotice(notes.join('；'));
    }
  }

  Future<void> _pickAnyFiles() async {
    final controller = widget.controller;
    final remaining = AssistantAttachment.maxCount - _attachments.length;
    if (remaining <= 0) {
      _showNotice('一次最多添加 ${AssistantAttachment.maxCount} 个附件');
      return;
    }
    final targetKey = controller.draftKey;
    final ports = PlatformPortsScope.of(context);
    final picker = ports.attachments;
    _refresh(() => _picking = true);
    try {
      final sources = await picker.pickAnyFiles(maxCount: remaining);
      if (sources.isEmpty) return;
      final result = await AssistantFileIngestion.ingestSourcesForPlanning(
        sources: sources,
        library: controller.library,
        supportsImages: controller.supportsImages,
        remainingSlots: remaining,
        existingTotalBytes: _existingAttachmentsBytes,
        existingTextCharacters: _existingAttachmentsTextChars,
        onOversizedImage: _compressImage,
        releaseSource: ports.fileSources.release,
      );
      _applyPlanningIngestionResult(result, targetKey: targetKey);
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '文件未能加入，请重试'));
      }
    } finally {
      if (mounted) _refresh(() => _picking = false);
    }
  }

  Future<void> _ingestFilePaths(
    List<String> paths, {
    bool pasteTextIntoInput = false,
  }) async {
    if (paths.isEmpty) return;
    final controller = widget.controller;
    final targetKey = controller.draftKey;
    final remaining = AssistantAttachment.maxCount - _attachments.length;
    if (!pasteTextIntoInput && remaining <= 0) {
      _showNotice('一次最多添加 ${AssistantAttachment.maxCount} 个附件');
      return;
    }
    final fileSources = PlatformPortsScope.of(context).fileSources;
    _refresh(() => _picking = true);
    try {
      final result = await AssistantFileIngestion.ingestPathsForPlanning(
        paths: paths,
        library: controller.library,
        supportsImages: controller.supportsImages,
        remainingSlots: remaining,
        existingTotalBytes: _existingAttachmentsBytes,
        existingTextCharacters: _existingAttachmentsTextChars,
        extractTextOnly: pasteTextIntoInput,
        openPath: fileSources.openPath,
        onOversizedImage: _compressImage,
        releaseSource: fileSources.release,
      );
      _applyPlanningIngestionResult(result, targetKey: targetKey);
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '文件处理失败，请重试'));
      }
    } finally {
      if (mounted) _refresh(() => _picking = false);
    }
  }

  Widget _contextIndicator(AssistantController controller) {
    final used = controller.estimatedContextTokens;
    final limit = controller.contextInputLimit;
    final ratio = (limit <= 0 ? 1.0 : used / limit).clamp(0.0, 1.0);
    final session = controller.sessionUsage;
    final cacheRate = session.cacheHitRate;
    final last = session.lastConversationUsage;
    final label = [
      '输入占用约 ${(ratio * 100).toStringAsFixed(1)}%',
      '输入估算 $used / 可用输入 $limit tokens',
      '输出预留 ${controller.reservedOutputTokens} tokens',
      '上下文总窗口 ${controller.contextWindowTokens} tokens',
      if (session.hasUsage)
        '会话累计输入 ${session.usage.inputTokens} / 输出 ${session.usage.outputTokens} tokens',
      if (cacheRate != null) '正文缓存命中率 ${(cacheRate * 100).toStringAsFixed(1)}%',
      if (last != null) '最近一次正文输入 ${last.inputTokens} tokens',
      if (session.hasIncompleteUsage)
        '${session.incompleteReports} 次请求未完整结束，用量可能偏低',
      '点按或长按查看图表和详细用量',
    ].join('；');
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      button: true,
      onTap: () => showAssistantUsage(context, controller),
      child: ExcludeSemantics(
        child: IconButton(
          key: const Key('assistant-context-usage'),
          style: _toolStyle,
          tooltip: '用量',
          onPressed: () => showAssistantUsage(context, controller),
          onLongPress: () => showAssistantUsage(context, controller),
          icon: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              value: ratio,
              strokeWidth: 3,
              backgroundColor: colors.surfaceContainerHighest,
              color: ratio >= .9
                  ? colors.error
                  : ratio >= .75
                  ? context.appColors.warning
                  : colors.primary,
              semanticsValue: '${(ratio * 100).round()}%',
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _send() async {
    final controller = widget.controller;
    if (!_canSubmitDraft(controller, _input.value)) return;
    if (controller.isRunning) {
      final mode = _nextMessageMode;
      controller.saveDraft(_draftSession, _input.text);
      _nextMessageMode = null;
      await controller.sendDraft(messageMode: mode);
      if (mounted) _inputFocus.requestFocus();
      return;
    }
    if (!_goalMode &&
        _dismissedSlashText != _input.text &&
        planningSlashQuery(_input.value) != null) {
      _activateGoalMode(fromSlash: true);
      return;
    }
    final raw = _input.text.trim();
    final command = parsePlanningGoalCommand(_input.text);
    if (command != null && command.objective.isEmpty) {
      _activateGoalMode(fromSlash: true);
      return;
    }
    final goalMode = _goalMode || command != null;
    final text = command?.objective ?? raw;
    if (goalMode) {
      if (text.isEmpty) {
        _showNotice('请先输入要持续推进的目标内容');
        return;
      }
      if (controller.isBusy || controller.needsOutcomeResolution) return;
      if (!controller.hasCredential) {
        await _openModelSettings();
        return;
      }
      if (command != null) {
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
      controller.saveDraft(_draftSession, text);
      _recordingVoice = false;
      _scroll.follow(animateIn: context);
      _refresh(() => _goalMode = false);
      try {
        await controller.sendDraftAsPlanningGoal();
        if (mounted && controller.draft.trim() == text) {
          _refresh(() => _goalMode = true);
        }
      } catch (error) {
        if (mounted) {
          _showNotice(userErrorMessage(error, fallback: '持续目标未能开启，请重试'));
          _refresh(() => _goalMode = true);
        }
      }
      return;
    }
    if ((text.isEmpty && _attachments.isEmpty) ||
        controller.isBusy ||
        controller.needsOutcomeResolution) {
      return;
    }
    if (!controller.hasCredential) {
      await _openModelSettings();
      return;
    }
    controller.saveDraft(_draftSession, _input.text);
    _recordingVoice = false;
    _scroll.follow(animateIn: context);
    await controller.sendDraft();
  }

  Future<void> _toggleVoice() => _startVoiceFor(busy: widget.controller.isBusy);

  Future<AssistantAttachment?> _compressImage(
    String name,
    Uint8List bytes,
  ) async {
    if (!mounted) {
      return null;
    }
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '图片超过 4 MiB',
      message:
          '原图 ${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MiB。压缩发送副本后加入草稿，原图不变。文字细节可能降低，请发送前预览。',
      confirmText: '压缩并添加',
      cancelText: '取消',
    );
    if (!accepted || !mounted) {
      return null;
    }
    return compressAssistantImage(name, bytes);
  }

  Future<AssistantAttachment?> _captureImage() =>
      openDetailPane<AssistantAttachment>(
        context,
        label: '拍摄助手图片',
        builder: (cameraContext) => Scaffold(
          body: SafeArea(
            child: PhotoCapturePanel(
              title: '拍照发给助手',
              fullScreen: true,
              onBack: () => Navigator.pop(cameraContext),
              onCancel: () => Navigator.pop(cameraContext),
              onChooseFile: () async {
                try {
                  final file = await PlatformPortsScope.of(
                    cameraContext,
                  ).attachments.pickImage(onOversizedImage: _compressImage);
                  if (cameraContext.mounted && file != null) {
                    Navigator.pop(cameraContext, file);
                  }
                } catch (error) {
                  if (mounted) {
                    _showNotice(
                      userErrorMessage(error, fallback: '图片未能加入，请重新选择'),
                    );
                  }
                }
              },
              onConfirmed: (bytes, capturedAt) async {
                final name = 'photo-${capturedAt.millisecondsSinceEpoch}.jpg';
                final file = bytes.length > AssistantAttachment.maxImageBytes
                    ? await _compressImage(name, bytes)
                    : AssistantAttachment.fromBytes(name, bytes);
                if (cameraContext.mounted && file != null) {
                  Navigator.pop(cameraContext, file);
                }
              },
            ),
          ),
        ),
      );

  Future<void> _pickAttachment(bool image, {bool capture = false}) async {
    final controller = widget.controller;
    if (image && !controller.supportsImages && controller.library == null) {
      _showNotice('当前模型未开启图片能力，请先在助手设置中切换支持图片的模型。');
      return;
    }
    final draftKey = controller.draftKey;
    final attachmentsPort = PlatformPortsScope.of(context).attachments;
    _refresh(() => _picking = true);
    try {
      final captured = capture ? await _captureImage() : null;
      final files = capture
          ? [?captured]
          : await attachmentsPort.pickAttachments(
              image: image,
              maxCount: AssistantAttachment.maxCount - _attachments.length,
              onOversizedImage: _compressImage,
            );
      if (files.isEmpty) {
        return;
      }
      if (image && !controller.supportsImages && controller.library != null) {
        final result = await AssistantFileIngestion.ingestSourcesForPlanning(
          sources: [
            for (final file in files)
              (
                name: file.name,
                length: file.bytes.length,
                openRead: () => Stream.value(file.bytes),
              ),
          ],
          library: controller.library,
          supportsImages: false,
          remainingSlots: AssistantAttachment.maxCount - _attachments.length,
          existingTotalBytes: _existingAttachmentsBytes,
          existingTextCharacters: _existingAttachmentsTextChars,
          onOversizedImage: _compressImage,
        );
        _applyPlanningIngestionResult(result, targetKey: draftKey);
        return;
      }
      controller.addAttachments(files, target: draftKey);
      if (mounted && draftKey != controller.draftKey) {
        _showNotice('附件已加入原会话草稿');
      }
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '附件未能加入，请重新选择或检查文件'));
      }
    } finally {
      if (mounted) {
        _refresh(() => _picking = false);
      }
    }
  }

  void _showNotice(String text) => showAppNotice(context, text);
  Future<void> _previewAttachment(AssistantAttachment file) {
    final libraryRef = parseLibraryReference(file);
    final library = widget.controller.library;
    if (libraryRef != null && library != null) {
      final fileId = libraryRef['fileId'] as String?;
      final name = libraryRef['name'] as String? ?? file.name;
      final kind = libraryRef['kind'] as String?;
      final position = libraryRef['position'] as int?;
      if (fileId != null && fileId.isNotEmpty) {
        final isPaged = kind == 'pdf' || kind == 'image';
        return Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => PlanningLibraryReaderPage(
              library: library,
              id: fileId,
              title: name,
              initialPage: isPaged && position != null ? position + 1 : null,
              initialLine: !isPaged && position != null && position > 0
                  ? position + 1
                  : null,
            ),
          ),
        );
      }
    }
    return showAppDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: libraryRef != null
                    ? const Icon(Icons.library_books_outlined)
                    : null,
                title: Text(libraryRef?['name'] as String? ?? file.name),
                subtitle: libraryRef != null
                    ? Text(
                        [
                          planningFileKindLabel(libraryRef['kind'] as String?),
                          if (libraryRef['bytes'] is int)
                            formatPlanningBytes(libraryRef['bytes'] as int),
                          if (libraryRef['pages'] is int)
                            '共 ${libraryRef['pages']} 页',
                        ].join(' · '),
                      )
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (file.isImage || libraryRef != null)
                      IconButton(
                        tooltip: libraryRef != null ? '移除引用' : '移除图片',
                        onPressed: widget.controller.isBusy
                            ? null
                            : () {
                                widget.controller.saveAttachments(
                                  _draftSession,
                                  [..._attachments]..remove(file),
                                );
                                Navigator.pop(context);
                              },
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    IconButton(
                      tooltip: '关闭预览',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: file.isImage
                    ? InteractiveViewer(
                        child: Image.memory(file.bytes, fit: BoxFit.contain),
                      )
                    : libraryRef != null
                    ? Padding(
                        padding: const EdgeInsets.all(AppMetrics.spaceXl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('此文件已存入个人资料库工作空间，将以稳定编号引用给规划助手。'),
                            if (libraryRef['position'] is int) ...[
                              const SizedBox(height: AppMetrics.spaceSm),
                              Text(
                                libraryRef['pages'] is int
                                    ? '当前位置：第 ${(libraryRef['position'] as int) + 1} 页'
                                    : '当前位置：第 ${(libraryRef['position'] as int) + 1} 段',
                              ),
                            ],
                            if (widget.controller.library != null) ...[
                              const SizedBox(height: AppMetrics.spaceLg),
                              FilledButton.icon(
                                onPressed: () {
                                  Navigator.pop(context);
                                  unawaited(
                                    Navigator.of(this.context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => PlanningLibraryPage(
                                          library: widget.controller.library!,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.library_books_outlined),
                                label: const Text('打开资料库'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(AppMetrics.spaceXl),
                        child: SelectableText(
                          AssistantAttachment.textFile(file.block)!.text,
                          style: AppTypography.proseStyle(context),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 输入框内容前的目标标签；移除后回到普通消息模式。
class _GoalTag extends StatelessWidget {
  const _GoalTag({required this.onRemove});

  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return InputChip(
      key: const Key('assistant-goal-tag'),
      avatar: Icon(
        Icons.track_changes_rounded,
        size: AppMetrics.iconSm,
        color: colors.primary,
      ),
      label: const Text('目标'),
      labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: colors.primary,
        fontWeight: FontWeight.w600,
      ),
      backgroundColor: colors.primarySoft,
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      deleteIconColor: colors.primary,
      deleteButtonTooltipMessage: '取消目标模式',
      padding: EdgeInsets.zero,
      labelPadding: const EdgeInsets.symmetric(horizontal: 2),
      onDeleted: onRemove,
    );
  }
}

/// 规划模式 `/` 指令面板；当前提供目标模式入口，选择后输入框变为目标标签态。
class _PlanningSlashPalette extends StatelessWidget {
  const _PlanningSlashPalette({required this.onSelectGoal});

  final VoidCallback onSelectGoal;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Material(
      key: const Key('planning-slash-palette'),
      color: colors.card,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: colors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceSm),
        child: ChatComposerOption(
          key: const Key('planning-slash-item-goal'),
          selected: true,
          onTap: onSelectGoal,
          child: const AppMenuLabel(
            label: '目标  /goal',
            icon: Icons.track_changes_rounded,
            subtitle: '把这条消息设为持续目标，自动跨轮推进',
            selected: true,
          ),
        ),
      ),
    );
  }
}
