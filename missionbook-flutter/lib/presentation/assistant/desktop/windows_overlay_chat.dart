part of 'windows_assistant_overlay.dart';

class _WindowsOverlayChat extends StatelessWidget {
  static const _toolbarVisualSize = 36.0;

  const _WindowsOverlayChat({required this.host});

  final _WindowsOverlayState host;

  @override
  Widget build(BuildContext context) {
    final state = host._snapshot;
    final key = host._key;
    final voice = host._voiceState;
    final showVoice = windowsOverlayVoiceVisible(voice);
    final ready = key.isNotEmpty;
    final isShort = MediaQuery.sizeOf(context).height < 340;
    final title = _text(state, 'title');
    final name = _text(state, 'name');
    return Material(
      color: context.appColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: context.appColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final narrow = bounds.maxWidth < 285;
          final short = isShort || bounds.maxHeight < 340;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(
                  left: AppMetrics.spaceMd,
                  right: AppMetrics.spaceXs,
                ),
                child: Row(
                  children: [
                    if (!narrow) ...[
                      CircleAvatar(
                        radius: 11,
                        backgroundColor: context.appColors.primary,
                        child: host._avatar(22),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                    ],
                    Expanded(
                      child: Text(
                        title.isEmpty || title == '新会话'
                            ? (name.isEmpty ? '书祺' : name)
                            : title,
                        style: AppTypography.sectionTitle.copyWith(
                          color: context.appColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _icon(
                      '截图',
                      Icons.screenshot_monitor_outlined,
                      host._working || showVoice ? null : host._capture,
                    ),
                    ChatComposerMenu<String>(
                      tooltip: '会话选项',
                      icon: const Icon(
                        Icons.more_horiz_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      onSelected: (choice) async {
                        if (choice == 'main') {
                          await host._openMain();
                        } else {
                          await host._saveDraft();
                          await host._action('newSession');
                        }
                      },
                      items: [
                        ChatComposerMenuItem<String>(
                          value: 'new',
                          enabled: ready && !host._busy && !showVoice,
                          label: '新会话',
                        ),
                        const ChatComposerMenuItem<String>(
                          value: 'main',
                          label: '打开完整会话',
                        ),
                      ],
                    ),
                    _icon(
                      '收起聊天',
                      Icons.close_rounded,
                      () => host._mode('closed'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              _statusBar(context),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: bounds.maxHeight * .32),
                child: SingleChildScrollView(
                  primary: false,
                  child: _pendingStrip(context),
                ),
              ),
              if (host._preview case final preview?)
                Expanded(child: _preview(preview))
              else ...[
                Expanded(child: _conversation(context)),
                if (showVoice) ...[
                  if (host._images.isNotEmpty) _imageStrip(),
                  _voice(voice),
                ] else
                  _composer(context, ready: ready, short: short),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _statusBar(BuildContext context) {
    final phase = _text(host._snapshot, 'phase');
    final thinking = _text(host._snapshot, 'thinking').trim();
    final label = windowsOverlayPhaseLabel(phase);
    if (label.isEmpty && thinking.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.spaceMd,
        AppMetrics.spaceXs,
        AppMetrics.spaceMd,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty)
            Row(
              children: [
                SizedBox.square(
                  dimension: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    value: phase == 'failed' ? 1 : null,
                    color: phase == 'failed'
                        ? context.appColors.error
                        : context.appColors.primary,
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceXs),
                Expanded(
                  child: Text(
                    label,
                    style: AppTypography.metadata.copyWith(
                      color: phase == 'failed'
                          ? context.appColors.error
                          : context.appColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          if (thinking.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(
                bottom: AppMetrics.spaceXs,
              ),
              minTileHeight: 28,
              title: Text('思考过程', style: AppTypography.metadata),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    thinking,
                    style: AppTypography.metadata.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _pendingStrip(BuildContext context) {
    final operations = _items(host._snapshot['operations']);
    final operationIds = {for (final item in operations) _text(item, 'id')};
    final unrepresented = host._pendingRequests
        .where(
          (request) =>
              request.target?.operationId == null ||
              !operationIds.contains(request.target!.operationId),
        )
        .take(3)
        .toList();
    if (unrepresented.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.spaceMd,
        AppMetrics.spaceXs,
        AppMetrics.spaceMd,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final request in unrepresented) ...[
            PendingRequestActionCard(
              summary: request,
              busy: host._working,
              compact: true,
              onOpen: host._working
                  ? () {}
                  : () => unawaited(host._openPendingRequest(request.id)),
              onAct: (summary, spec) => host._actPendingRequest(summary, spec),
            ),
            const SizedBox(height: AppMetrics.spaceXs),
          ],
        ],
      ),
    );
  }

  Widget _conversation(BuildContext context) {
    final entries = _items(host._snapshot['messages']);
    final operations = _items(host._snapshot['operations']);
    final partial = _text(host._snapshot, 'partial');
    final error = host._error ?? host._snapshot['error'] as String?;
    final showProgress =
        host._running &&
        partial.isEmpty &&
        !operations.any((item) => item['status'] == 'waitingConfirmation');
    final content = <Widget>[
      for (final message in entries)
        KeyedSubtree(
          key: ValueKey(message['id']),
          child: _message(
            _text(message, 'text'),
            isUser: message['user'] == true,
            imageCount: _number(message, 'images'),
          ),
        ),
      if (partial.isNotEmpty) _message(partial, streaming: true),
      for (final operation in operations)
        if (operation['status'] == 'waitingConfirmation' ||
            operation['status'] == 'unknown' ||
            operation['missionId'] is String)
          _operation(operation),
      if (showProgress)
        const Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.all(AppMetrics.spaceSm),
            child: SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '正在回复',
              ),
            ),
          ),
        ),
      if (!host._hasChat || host._key.isEmpty)
        const Text('正在打开会话…', style: AppTypography.metadata),
      if (host._snapshot['canUseImages'] == false && host._images.isNotEmpty)
        const Text('当前模型无法接收图片，可在完整会话切换模型。', style: AppTypography.metadata),
      if (host._draftConflict)
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('草稿已在另一窗口修改', style: AppTypography.metadata),
            TextButton(
              onPressed: () =>
                  host._acceptState(host._snapshot, replaceDraft: true),
              child: const Text('载入共享草稿'),
            ),
          ],
        ),
      if (error != null && error.isNotEmpty)
        Semantics(
          liveRegion: true,
          child: Text(
            error,
            style: AppTypography.metadata.copyWith(
              color: context.appColors.error,
            ),
          ),
        ),
    ];
    return NotificationListener<UserScrollNotification>(
      onNotification: host._scroll.userScrolled,
      child: Stack(
        children: [
          SelectionArea(
            child: ListView.separated(
              reverse: true,
              controller: host._scroll,
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              itemBuilder: (_, index) => content[content.length - index - 1],
              separatorBuilder: (_, index) =>
                  const SizedBox(height: AppMetrics.spaceSm),
              itemCount: content.length,
            ),
          ),
          if (host._scroll.showJump)
            Positioned(
              right: AppMetrics.spaceSm,
              bottom: AppMetrics.spaceSm,
              child: KeyedSubtree(
                key: const Key('windows-overlay-jump-to-latest'),
                child: _circleAction(
                  label: '回到最新消息',
                  icon: Icons.south_rounded,
                  action: () => host._scroll.follow(animateIn: context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _message(
    String text, {
    bool isUser = false,
    bool streaming = false,
    int imageCount = 0,
  }) => Align(
    alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: EdgeInsets.only(
        left: isUser ? AppMetrics.spaceXl : 0,
        right: isUser ? 0 : AppMetrics.spaceXl,
      ),
      padding: const EdgeInsets.symmetric(
        vertical: AppMetrics.spaceSm,
        horizontal: AppMetrics.spaceMd,
      ),
      decoration: BoxDecoration(
        color: isUser
            ? host.context.appColors.primarySoft
            : host.context.appColors.background,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text.isNotEmpty)
            if (isUser)
              Text(
                text,
                style: AppTypography.itemTitle.copyWith(
                  color: host.context.appColors.textPrimary,
                ),
              )
            else
              AssistantMarkdown(
                text: text,
                compact: true,
                streaming: streaming,
              ),
          if (imageCount > 0)
            Text('图片 × $imageCount', style: AppTypography.metadata),
        ],
      ),
    ),
  );

  Widget _operation(_Fields item) {
    final id = _text(item, 'id');
    final pendingRequestId = _text(item, 'pendingRequestId');
    final reviewRequestId = pendingRequestId.isEmpty ? id : pendingRequestId;
    final preview = _text(item, 'preview');
    final detail = _text(item, 'detail');
    final status = item['status'];
    final mission = _text(item, 'missionId');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: host.context.appColors.background,
        border: Border.all(color: host.context.appColors.hairline),
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceMd,
          AppMetrics.spaceSm,
          AppMetrics.spaceMd,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _text(item, 'label'),
              style: AppTypography.itemTitle.copyWith(
                color: host.context.appColors.textPrimary,
              ),
            ),
            if (preview.isNotEmpty)
              Text(preview, style: AppTypography.metadata),
            if (detail.isNotEmpty) Text(detail, style: AppTypography.metadata),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppMetrics.spaceXs,
              children: [
                if (status == 'waitingConfirmation') ...[
                  TextButton(
                    style: requestActionStyle(
                      host.context,
                      PendingRequestAction.reject,
                    ),
                    onPressed: host._working
                        ? null
                        : () => host._action('reject', {'operation': id}),
                    child: const Text('取消'),
                  ),
                  if (item['confirmable'] == true)
                    TextButton(
                      style: requestActionStyle(
                        host.context,
                        PendingRequestAction.approve,
                      ),
                      onPressed: host._working
                          ? null
                          : () => host._action('confirm', {
                              'operation': id,
                              'version': item['version'],
                            }),
                      child: Text(item['writes'] == true ? '确认保存' : '允许读取'),
                    )
                  else if (item['reviewRequired'] != true)
                    TextButton(
                      style: requestActionStyle(host.context),
                      onPressed: host._working
                          ? null
                          : () => host._openPendingRequest(reviewRequestId),
                      child: const Text('查看完整提案'),
                    ),
                  if (item['reviewRequired'] == true)
                    TextButton(
                      style: requestActionStyle(host.context),
                      onPressed: host._working
                          ? null
                          : () => host._openPendingRequest(reviewRequestId),
                      child: const Text('查看完整审查'),
                    ),
                ],
                if (status == 'unknown')
                  TextButton(
                    style: requestActionStyle(host.context),
                    onPressed: host._working
                        ? null
                        : () => host._action('checkOutcome', {'operation': id}),
                    child: const Text('核对操作结果'),
                  ),
                if (mission.isNotEmpty)
                  TextButton(
                    style: requestActionStyle(host.context),
                    onPressed: () => host._openMain(missionId: mission),
                    child: const Text('查看日程'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _imageStrip() => SizedBox(
    height: 40,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
      itemBuilder: (_, index) {
        final item = host._images[index];
        return _icon(
          '预览${_text(item, 'name')}',
          Icons.image_outlined,
          host._working
              ? null
              : () => host._perform(() async {
                  final bytes = await host._workspace('image', {
                    'image': item['id'],
                  });
                  if (host.mounted && bytes is Uint8List && host._hasChat) {
                    host._showPreview((item: item, bytes: bytes));
                  }
                }),
        );
      },
      separatorBuilder: (_, index) => const SizedBox(width: AppMetrics.spaceXs),
      itemCount: host._images.length,
    ),
  );

  Widget _preview(({_Fields item, Uint8List bytes}) preview) => Column(
    children: [
      Row(
        children: [
          _icon(
            '返回聊天',
            Icons.arrow_back_rounded,
            () => host._showPreview(null),
          ),
          Expanded(
            child: Text(
              _text(preview.item, 'name'),
              style: AppTypography.itemTitle.copyWith(
                color: host.context.appColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _icon(
            '保存为记录',
            Icons.bookmark_add_outlined,
            host._working
                ? null
                : () => host._perform(() async {
                    final id = await host._workspace('stageRecord', {
                      'image': preview.item['id'],
                    });
                    if (id is String) await host._openMain(recordId: id);
                  }),
          ),
          _icon(
            '移除图片',
            Icons.delete_outline_rounded,
            host._working
                ? null
                : () => host._perform(() async {
                    final next = await host._workspace('removeImage', {
                      'image': preview.item['id'],
                    });
                    if (host.mounted) {
                      host._acceptState(_fields(next));
                      host._showPreview(null);
                    }
                  }),
          ),
        ],
      ),
      Expanded(
        child: InteractiveViewer(
          child: Center(
            child: Image.memory(preview.bytes, fit: BoxFit.contain),
          ),
        ),
      ),
    ],
  );

  Widget _voice(_Fields voice) {
    final phase =
        assistantVoicePhaseFromWire(voice['phase']) ?? AssistantVoicePhase.idle;
    final seconds = math.max(0, _number(voice, 'seconds'));
    final managed = voice['managed'] == true;
    final error = _text(voice, 'error');
    final active = phase.active;
    Future<void> cancel() async {
      await host
          ._workspace('voiceCancel', {'session': voice['session']})
          .catchError((Object _) => null);
    }

    Future<void> finish() => host._perform(() async {
      final key = host._key;
      final snapshot = _fields(
        await host._workspace('voiceFinish', {'session': voice['session']}),
      );
      if (!host.mounted || host._key != key || snapshot['key'] != key) return;
      host._acceptState(snapshot);
      if (host.mounted && host._hasChat) {
        host._inputFocus.requestFocus();
      }
    });

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceXs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              decoration: BoxDecoration(
                color: host.context.appColors.primarySoft,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Row(
                children: [
                  if (phase == AssistantVoicePhase.listening)
                    Icon(
                      Icons.mic_rounded,
                      size: AppMetrics.iconMd,
                      color: host.context.appColors.primary,
                    )
                  else
                    SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: host.context.appColors.primary,
                      ),
                    ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      assistantVoicePhaseTitle(phase),
                      style: Theme.of(host.context).textTheme.bodyMedium,
                    ),
                  ),
                  if (phase == AssistantVoicePhase.listening)
                    Text(
                      assistantVoiceElapsedLabel(seconds),
                      key: const Key('windows-overlay-voice-time'),
                      style: Theme.of(host.context).textTheme.labelMedium,
                    ),
                ],
              ),
            ),
          if (error.isNotEmpty)
            AssistantVoiceErrorNotice(
              error: error,
              onOpenSettings: managed
                  ? () async {
                      await cancel();
                      await host._openMain();
                    }
                  : null,
              settingsKey: const Key('windows-overlay-voice-settings'),
            ),
          if (managed && active)
            AssistantVoiceActions(
              cancelKey: const Key('windows-overlay-voice-cancel'),
              finishKey: const Key('windows-overlay-voice-finish'),
              onCancel: cancel,
              onFinish: phase == AssistantVoicePhase.listening && !host._working
                  ? finish
                  : null,
            )
          else if (managed)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('windows-overlay-voice-cancel'),
                    onPressed: cancel,
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _composer(
    BuildContext context, {
    required bool ready,
    required bool short,
  }) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: host._input,
    builder: (context, value, _) {
      final hasContent =
          value.text.trim().isNotEmpty || host._images.isNotEmpty;
      final blockedImages =
          host._images.isNotEmpty && host._snapshot['canUseImages'] == false;
      final canSubmit =
          ready &&
          hasContent &&
          !host._working &&
          !host._busy &&
          !blockedImages &&
          !host._draftConflict &&
          value.composing.isCollapsed;
      Future<void> send() => host._perform(() async {
        if (!canSubmit) return;
        host._draftTimer?.cancel();
        if (host._draftSaving case final pending?) await pending;
        if (!host.mounted || host._draftConflict) return;
        host._scroll.follow();
        final state = await host._workspace('send', {
          'previous': host._syncedDraft,
          'text': host._input.text,
        });
        host._acceptState(_fields(state), replaceDraft: true);
      });
      void submit() {
        if (host._input.value.composing.isCollapsed) unawaited(send());
      }

      return ChatComposerSurface(
        outerKey: const Key('windows-overlay-composer'),
        outerPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceSm,
          AppMetrics.spaceXs,
          AppMetrics.spaceSm,
          AppMetrics.spaceSm,
        ),
        contentPadding: EdgeInsets.fromLTRB(
          AppMetrics.spaceMd,
          short ? AppMetrics.spaceXs : AppMetrics.spaceSm,
          AppMetrics.spaceMd,
          AppMetrics.spaceXs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (host._images.isNotEmpty) _imageStrip(),
            CallbackShortcuts(
              bindings: canSubmit
                  ? {
                      const SingleActivator(LogicalKeyboardKey.enter): submit,
                      const SingleActivator(
                        LogicalKeyboardKey.enter,
                        control: true,
                      ): submit,
                    }
                  : const {},
              child: TextField(
                controller: host._input,
                focusNode: host._inputFocus,
                maxLines: short ? 1 : 3,
                minLines: 1,
                textInputAction: TextInputAction.newline,
                readOnly: !ready || host._working,
                inputFormatters: [LengthLimitingTextInputFormatter(16000)],
                style: AppTypography.itemTitle.copyWith(
                  color: context.appColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '问${_assistantName(host)}…',
                  hintStyle: AppTypography.metadata.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceXs,
                    vertical: short ? AppMetrics.spaceXs : AppMetrics.spaceSm,
                  ),
                ),
                onChanged: host._edited,
              ),
            ),
            Row(
              children: [
                _icon(
                  '语音输入',
                  Icons.mic_none_rounded,
                  ready && !host._busy && !host._working
                      ? host._startVoice
                      : null,
                ),
                const Spacer(),
                ChatSendButton(
                  buttonKey: const Key('windows-overlay-send'),
                  surfaceKey: const Key('windows-overlay-send-surface'),
                  running: host._running,
                  onPressed: host._working
                      ? null
                      : host._running
                      ? () => host._action('stop')
                      : canSubmit
                      ? send
                      : null,
                ),
              ],
            ),
          ],
        ),
      );
    },
  );

  Widget _circleAction({
    required String label,
    required IconData icon,
    required VoidCallback? action,
    bool filled = false,
  }) {
    final colors = host.context.appColors;
    final background = !filled
        ? colors.surfaceMuted
        : action == null
        ? colors.disabled
        : colors.primary;
    return IconButton(
      tooltip: label,
      onPressed: action,
      style:
          chatComposerToolStyle(
            host.context,
            send: true,
            feedback: filled ? colors.onPrimary : null,
          ).copyWith(
            backgroundBuilder: (context, states, child) => Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: _toolbarVisualSize,
                  height: _toolbarVisualSize,
                  decoration: BoxDecoration(
                    color: background,
                    shape: BoxShape.circle,
                  ),
                ),
                ?child,
              ],
            ),
          ),
      icon: Icon(
        icon,
        size: AppMetrics.iconMd,
        color: !filled
            ? colors.textPrimary
            : action == null
            ? colors.onDisabled
            : colors.onPrimary,
      ),
    );
  }

  Widget _icon(String label, IconData icon, VoidCallback? action) => IconButton(
    tooltip: label,
    onPressed: action,
    style: chatComposerToolStyle(host.context),
    icon: Icon(icon),
  );
}

/// 待处理条最多展示的条目数；其余仅在总数中体现。
const windowsOverlayPendingPreviewLimit = 3;

/// 悬浮窗语音状态是否处于占用资源的阶段（starting/listening/transcribing）。
bool windowsOverlayVoiceActive(Object? voice) =>
    assistantVoicePhaseFromWire(_fields(voice)['phase'])?.active ?? false;

/// 悬浮窗是否展示语音面板：活动阶段，或悬浮窗发起但失败的待关闭错误。
bool windowsOverlayVoiceVisible(Object? voice) {
  final fields = _fields(voice);
  if (windowsOverlayVoiceActive(fields)) return true;
  final error = fields['error'];
  return fields['managed'] == true && error is String && error.isNotEmpty;
}

/// 悬浮球旁短提示的统一文案；空闲、取消中或未知阶段不显示。
String windowsOverlayVoiceLabel(Object? voice) {
  final fields = _fields(voice);
  final phase = assistantVoicePhaseFromWire(fields['phase']);
  if (phase == null || !phase.active) return '';
  if (phase == AssistantVoicePhase.listening) {
    return '${assistantVoicePhaseTitle(phase)} '
        '${assistantVoiceElapsedLabel(_number(fields, 'seconds'))}';
  }
  return assistantVoicePhaseTitle(phase);
}

/// 悬浮窗仅展示阶段文案，不暴露内部枚举名；未知/空闲阶段返回空串。
String windowsOverlayPhaseLabel(String phase) => switch (phase) {
  'failed' => '处理失败',
  'waitingConfirmation' => '等待确认',
  'waitingAnswer' => '等待回答',
  'executingTool' => '正在执行工具',
  'receivingOutput' => '正在接收输出',
  'requestingModel' => '正在请求模型',
  _ => '',
};

/// 读取待处理摘要列表的展示投影，超过 [limit] 的条目被截断。
List<Map<Object?, Object?>> windowsOverlayPendingPreviewList(
  Object? value, {
  int limit = windowsOverlayPendingPreviewLimit,
}) => [
  for (final item in (value is List ? value : const []))
    if (item is Map) Map<Object?, Object?>.of(item),
].take(limit).toList();

/// 读取待处理总数取原始列表长度，与展示条目的截断无关。
int windowsOverlayPendingTotal(Object? value) =>
    value is List ? value.length : 0;

String _assistantName(_WindowsOverlayState host) => host._personaName();
