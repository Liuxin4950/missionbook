part of 'assistant_page.dart';

/// 助手输入区；页面状态仍由拥有它的 State 统一释放。
class _AssistantComposer {
  _AssistantComposer(this._page);
  // 输入框在短窗时的行数折叠门槛；本页私有布局值。
  static const _compactComposerHeight = 480.0;
  final _AssistantPageState _page;
  BuildContext get context => _page.context;
  AssistantPage get widget => _page.widget;
  bool get mounted => _page.mounted;
  Widget _buildComposer(
    AssistantController controller,
  ) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: _page._input,
    builder: (context, value, _) {
      final desktopKeyboard =
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux;
      final colors = Theme.of(context).colorScheme;
      final factor = UiScaleScope.factorOf(context);
      final canSend =
          (value.text.trim().isNotEmpty || _page._attachments.isNotEmpty) &&
          !controller.isBusy &&
          !controller.needsOutcomeResolution &&
          !controller.compacting &&
          !controller.initializing &&
          !_page._picking &&
          !(_page._voice?.busy ?? false) &&
          !(_page._voice?.listening ?? false);
      final canStop = controller.isRunning;
      final canSubmit = canSend && value.composing.isCollapsed;
      final action = canStop
          ? controller.stop
          : canSubmit
          ? () => unawaited(_send())
          : null;
      final padding = AppLayout.assistantReadingPadding(context);
      return Padding(
        key: const Key('assistant-composer'),
        padding: EdgeInsets.fromLTRB(padding, 8, padding, 12),
        child: Material(
          color: colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
            side: BorderSide(color: context.appColors.hairline),
          ),
          child: Padding(
            // 输入区内部留白随比例调整；外层水平边距已由 AppLayout 处理。
            padding: EdgeInsets.fromLTRB(
              AppMetrics.spaceMd * factor,
              AppMetrics.spaceXs * factor,
              AppMetrics.spaceMd * factor,
              AppMetrics.spaceSm * factor,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (controller.unsentDrafts.isNotEmpty)
                  Row(
                    children: [
                      const Expanded(child: Text('有未发送成功的内容，已保留')),
                      TextButton(
                        onPressed: () {
                          if (_page._input.text.isNotEmpty ||
                              _page._attachments.isNotEmpty) {
                            _showNotice('请先发送或保存当前草稿，再恢复未发送内容');
                            return;
                          }
                          final draft = controller.takeUnsentDraft();
                          if (draft == null) return;
                          _page._input.text = draft.text;
                          controller.saveDraft(_page._draftSession, draft.text);
                          _page._update(
                            () => _page._attachments.addAll(draft.attachments),
                          );
                        },
                        child: const Text('恢复'),
                      ),
                    ],
                  ),
                if (_page._attachments.isNotEmpty)
                  SizedBox(
                    height: AppMetrics.touchTargetMin,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _page._attachments.length,
                      separatorBuilder: (_, index) =>
                          const SizedBox(width: AppMetrics.spaceSm),
                      itemBuilder: (context, index) {
                        final file = _page._attachments[index];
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
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.broken_image_outlined,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }
                        return InputChip(
                          avatar: const Icon(
                            Icons.description_outlined,
                            size: AppMetrics.iconMd,
                          ),
                          label: SizedBox(
                            width: 108,
                            child: Text(
                              file.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onPressed: () => _previewAttachment(file),
                          onDeleted: controller.isBusy
                              ? null
                              : () => _page._update(
                                  () => _page._attachments.removeAt(index),
                                ),
                          deleteButtonTooltipMessage: '移除 ${file.name}',
                        );
                      },
                    ),
                  ),
                if (_page._recordingVoice && _page._voice != null) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  AssistantVoiceStatus(voice: _page._voice!),
                ],
                CallbackShortcuts(
                  bindings: canSubmit
                      ? {
                          const SingleActivator(LogicalKeyboardKey.enter): () {
                            if (_page._input.value.composing.isCollapsed) {
                              unawaited(_send());
                            }
                          },
                          const SingleActivator(
                            LogicalKeyboardKey.enter,
                            control: true,
                          ): () {
                            if (_page._input.value.composing.isCollapsed) {
                              unawaited(_send());
                            }
                          },
                        }
                      : const {},
                  child: TextField(
                    key: const Key('assistant-input'),
                    controller: _page._input,
                    autofocus:
                        widget.showBack &&
                        AppLayout.windowClassOf(context) == WindowClass.compact,
                    focusNode: _page._inputFocus,
                    readOnly:
                        (_page._voice?.listening ?? false) ||
                        (_page._voice?.busy ?? false),
                    onChanged: (text) {
                      _page._voiceInputError = null;
                      controller.saveDraft(_page._draftSession, text);
                    },
                    minLines: 1,
                    maxLines:
                        MediaQuery.sizeOf(context).height -
                                MediaQuery.viewInsetsOf(context).bottom <
                            _compactComposerHeight
                        ? 1
                        : MediaQuery.textScalerOf(context).scale(1) >= 1.5
                        ? 2
                        : 5,
                    textInputAction: desktopKeyboard
                        ? TextInputAction.newline
                        : TextInputAction.send,
                    onSubmitted: !desktopKeyboard && canSubmit
                        ? (_) => _send()
                        : null,
                    decoration: InputDecoration(
                      hintText: '发消息给${controller.persona.name}…',
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceXs * factor,
                        vertical: AppMetrics.spaceMd * factor,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
                if (_page._voiceInputError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceXs,
                      children: [
                        Text(
                          _page._voiceInputError!,
                          style: TextStyle(color: context.appColors.error),
                        ),
                        TextButton.icon(
                          key: const Key('assistant-voice-open-settings'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppMetrics.spaceSm,
                            ),
                          ),
                          onPressed: _page._openSpeechSettings,
                          icon: Icon(
                            _page._voiceInputError!.contains('下载')
                                ? Icons.download_outlined
                                : Icons.settings_voice_outlined,
                            size: AppMetrics.iconSm,
                          ),
                          label: Text(
                            _page._voiceInputError!.contains('下载')
                                ? '去下载模型'
                                : '语音设置',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_page._recordingVoice)
                  _voiceActions()
                else
                  _composerTools(controller, canStop: canStop, action: action),
              ],
            ),
          ),
        ),
      );
    },
  );
  Widget _voiceActions() {
    final voice = _page._voice!;
    return Row(
      children: [
        Tooltip(
          message: '取消本次语音',
          child: TextButton.icon(
            key: const Key('assistant-composer-voice'),
            onPressed: _page._cancelVoiceInput,
            icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
            label: const Text('取消'),
          ),
        ),
        const Spacer(),
        Tooltip(
          message: '结束录音并转文字',
          child: FilledButton.icon(
            key: const Key('assistant-send'),
            onPressed: voice.listening ? voice.stop : null,
            icon: const Icon(Icons.check_rounded, size: AppMetrics.iconMd),
            label: const Text('完成'),
          ),
        ),
      ],
    );
  }

  /// 工具行图标按钮的局部样式：48dp 触控、20dp 图标，不改全局 IconButton 主题。
  ButtonStyle get _toolStyle => IconButton.styleFrom(
    minimumSize: const Size.square(AppMetrics.touchTargetMin),
    iconSize: AppMetrics.iconMd,
    foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
    disabledForegroundColor: context.appColors.onDisabled,
  );

  Widget _composerTools(
    AssistantController controller, {
    required bool canStop,
    required VoidCallback? action,
  }) {
    final enabled = controller.initialized && !controller.isBusy;
    return ChatComposerTools(
      leading: [
        _attachmentMenu(controller),
        if (_page._voice != null) _voiceButton(controller),
        _contextIndicator(controller),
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
        onSelect: enabled
            ? (effort) => _selectReasoning(controller, effort)
            : null,
        modelOptions: _page._selectableModelOptions(),
        selectedProfileId: controller.modelProfileId,
        onSelectModel: enabled
            ? (id) => unawaited(_page._selectPlanningModel(id))
            : null,
        onPickModel: enabled ? _page._switchModel : null,
      ),
      send: ChatSendButton(
        buttonKey: const Key('assistant-send'),
        surfaceKey: const Key('assistant-send-surface'),
        running: canStop,
        onPressed: action,
      ),
    );
  }

  /// 附件菜单保持原动作与可用条件，只把入口放进统一 48dp 工具槽。
  Widget _attachmentMenu(AssistantController controller) =>
      PopupMenuButton<String>(
        popUpAnimationStyle: AppMotion.overlayStyle(context),
        key: const Key('assistant-add-attachment'),
        tooltip: '附件与快捷指令',
        style: _toolStyle,
        constraints: const BoxConstraints(minWidth: 188, maxWidth: 240),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        enabled:
            !controller.isBusy &&
            !controller.compacting &&
            !_page._picking &&
            !(_page._voice?.busy ?? false) &&
            !(_page._voice?.listening ?? false),
        onSelected: _composerAction,
        icon: _page._picking
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.add_rounded, size: AppMetrics.iconMd),
        itemBuilder: (_) => [
          if (kIsWeb || defaultTargetPlatform == TargetPlatform.android)
            _composerMenuItem(
              'camera',
              Icons.photo_camera_outlined,
              '拍照',
              enabled: _page._attachments.length < AssistantAttachment.maxCount,
            ),
          _composerMenuItem(
            'image',
            Icons.image_outlined,
            '添加图片',
            enabled: _page._attachments.length < AssistantAttachment.maxCount,
          ),
          _composerMenuItem(
            'file',
            Icons.attach_file,
            '添加文件',
            enabled: _page._attachments.length < AssistantAttachment.maxCount,
          ),
        ],
      );

  /// 语音入口只在装配了语音服务时出现，可用条件保持原样。
  Widget _voiceButton(AssistantController controller) => IconButton(
    key: const Key('assistant-composer-voice'),
    tooltip: '语音输入',
    style: _toolStyle,
    onPressed:
        controller.isBusy ||
            controller.compacting ||
            controller.initializing ||
            controller.needsOutcomeResolution ||
            _page._picking ||
            _page._voice!.busy ||
            _page._voice!.listening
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
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '思考程度未保存，请重试'));
      }
    }
  }

  PopupMenuItem<String> _composerMenuItem(
    String value,
    IconData icon,
    String label, {
    bool enabled = true,
  }) => PopupMenuItem(
    value: value,
    enabled: enabled,
    height: AppMetrics.touchTargetMin,
    child: Row(
      children: [
        Icon(icon, size: AppMetrics.iconMd),
        const SizedBox(width: AppMetrics.spaceMd),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );
  Future<void> _composerAction(String action) async {
    switch (action) {
      case 'camera':
        await _pickAttachment(true, capture: true);
      case 'image':
        await _pickAttachment(true);
      case 'file':
        await _pickAttachment(false);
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
      onTap: () => _showContextUsage(controller),
      child: ExcludeSemantics(
        child: IconButton(
          key: const Key('assistant-context-usage'),
          tooltip: '查看上下文用量',
          onPressed: () => _showContextUsage(controller),
          onLongPress: () => _showContextUsage(controller),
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

  Future<void> _showContextUsage(AssistantController controller) =>
      showModalBottomSheet<void>(
        context: context,
        sheetAnimationStyle: AppMotion.overlayStyle(context),
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppMetrics.radiusXxl),
          ),
        ),
        builder: (_) => _AssistantContextSheet(controller: controller),
      );

  Future<void> _send() async {
    final text = _page._input.text.trim();
    if ((text.isEmpty && _page._attachments.isEmpty) ||
        widget.controller.isBusy ||
        widget.controller.needsOutcomeResolution) {
      return;
    }
    if (!widget.controller.hasCredential) {
      await _page._openModelSettings();
      return;
    }
    final sourceDraft = widget.controller.draftKey;
    final files = List<AssistantAttachment>.of(_page._attachments);
    final message = UserMessage.withContent(
      content: [
        if (text.isNotEmpty) TextBlock(text: text),
        ...files.map((file) => file.block),
      ],
    );
    _page._input.clear();
    _page._update(() => _page._attachments.clear());
    _page._recordingVoice = false;
    widget.controller.draft = '';
    widget.controller.saveAttachments(_page._draftSession, []);
    _page._followOutput = true;
    _page._hasNewOutput = false;
    _page._showJumpToLatest = false;
    await widget.controller.sendMessage(message);
    if (!widget.controller.transcript.any((item) => item.id == message.id)) {
      if (mounted &&
          widget.controller.draftKey == sourceDraft &&
          _page._input.text.isEmpty &&
          _page._attachments.isEmpty) {
        _page._input.text = text;
        widget.controller.saveDraft(sourceDraft, text);
        _page._update(() => _page._attachments.addAll(files));
      } else {
        widget.controller.retainUnsentDraft(
          sourceDraft,
          AssistantUnsentDraft(text, List.unmodifiable(files)),
        );
      }
    }
    if (mounted && _page._followOutput) _page._scrollToBottom();
  }

  Future<void> _toggleVoice() async {
    final voice = _page._voice!;
    if (voice.busy || voice.listening || widget.controller.isBusy) return;
    final before = _page._input.value;
    final selection = before.selection;
    final start = selection.isValid ? selection.start : before.text.length;
    final end = selection.isValid ? selection.end : before.text.length;
    _page._voiceDraftBefore = before;
    _page._voicePrefix = before.text.substring(0, start);
    _page._voiceSuffix = before.text.substring(end);
    _page._voiceInputError = null;
    _page._inputFocus.unfocus();
    _page._recordingVoice = true;
    await voice.start();
  }

  Future<AssistantAttachment?> _compressImage(
    String name,
    Uint8List bytes,
  ) async {
    if (!mounted) return null;
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '图片超过 4 MiB',
      message:
          '原图 ${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MiB。压缩发送副本后加入草稿，原图不变。文字细节可能降低，请发送前预览。',
      confirmText: '压缩并添加',
      cancelText: '取消',
    );
    if (!accepted || !mounted) return null;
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
                  final file = await pickAssistantAttachment(
                    image: true,
                    onOversizedImage: _compressImage,
                  );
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
    if (image && !widget.controller.supportsImages) {
      _showNotice('当前模型未开启图片能力，请先在助手设置中切换支持图片的模型。');
      return;
    }
    final draftKey = widget.controller.draftKey;
    _page._update(() => _page._picking = true);
    try {
      final captured = capture ? await _captureImage() : null;
      final files = capture
          ? [?captured]
          : await pickAssistantAttachments(
              image: image,
              maxCount:
                  AssistantAttachment.maxCount - _page._attachments.length,
              onOversizedImage: _compressImage,
            );
      if (files.isEmpty) return;
      final current = mounted && draftKey == widget.controller.draftKey;
      final target = current
          ? _page._attachments
          : widget.controller.attachmentsFor(draftKey);
      if (target.length + files.length > AssistantAttachment.maxCount) {
        throw const FormatException('每条消息最多添加 12 个附件');
      }
      if (target.fold<int>(
            files.fold<int>(0, (sum, file) => sum + file.bytes.length),
            (total, file) => total + file.bytes.length,
          ) >
          AssistantAttachment.maxTotalBytes) {
        throw const FormatException('本条消息附件合计不能超过 24 MiB');
      }
      if (target.fold<int>(
            files.fold<int>(
              0,
              (sum, file) =>
                  sum +
                  (file.isImage ? 0 : (file.block as TextBlock).text.length),
            ),
            (total, file) =>
                total +
                (file.isImage ? 0 : (file.block as TextBlock).text.length),
          ) >
          AssistantAttachment.maxTextCharacters) {
        throw const FormatException('本条消息文本附件合计不能超过 32000 字符');
      }
      if (current) {
        _page._update(() => _page._attachments.addAll(files));
      } else {
        widget.controller.saveAttachments(draftKey, [...target, ...files]);
        if (mounted) _showNotice('附件已加入原会话草稿');
      }
    } catch (error) {
      if (mounted) {
        _showNotice(userErrorMessage(error, fallback: '附件未能加入，请重新选择或检查文件'));
      }
    } finally {
      if (mounted) _page._update(() => _page._picking = false);
    }
  }

  void _showNotice(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _previewAttachment(AssistantAttachment file) => showDialog<void>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(file.name),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (file.isImage)
                    IconButton(
                      tooltip: '移除图片',
                      onPressed: widget.controller.isBusy
                          ? null
                          : () {
                              _page._update(
                                () => _page._attachments.remove(file),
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
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(AppMetrics.spaceXl),
                      child: SelectableText(
                        AssistantAttachment.textFile(file.block)!.text,
                      ),
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}
