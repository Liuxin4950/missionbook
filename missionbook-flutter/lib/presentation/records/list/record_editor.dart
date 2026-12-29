part of 'records_page.dart';

class RecordEditor extends StatefulWidget {
  const RecordEditor({
    super.key,
    this.capture = false,
    this.goalId,
    this.nodeId,
    this.missionId,
    this.initialImage,
  });
  final bool capture;
  final String? goalId, nodeId, missionId;
  final Uint8List? initialImage;
  @override
  State<RecordEditor> createState() => _RecordEditorState();
}

class _RecordEditorState extends State<RecordEditor> {
  final _text = TextEditingController();
  final _id = const Uuid().v4();
  RecordDraft? _attachment;
  Future<Uint8List>? _attachmentImage;
  String? _goal, _node, _mission, _association;
  bool _camera = false, _busy = false, _initialized = false, _saved = false;
  bool _allowPop = false;
  ContentType _type = ContentType.text;
  String? _error;
  late RecordService service;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      service = RecordScope.maybeOf(context)!.service;
      _goal = widget.goalId;
      _node = widget.nodeId;
      _mission = widget.missionId;
      if (widget.initialImage case final image?) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          try {
            await _capture(image, DateTime.now());
          } catch (_) {
            /* 表单已显示具体失败。 */
          }
        });
      } else if (widget.capture &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        _camera = true;
      } else if (widget.capture) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _photo());
      }
    }
  }

  Future<void> _photo() async {
    if (!mounted) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      setState(() => _camera = true);
      return;
    }
    await _pick();
  }

  Future<void> _pick({bool file = false}) =>
      _replaceAttachment(service.attachments.pick(_id, file: file));

  Future<void> _capture(Uint8List bytes, DateTime at) => _replaceAttachment(
    service.attachments.captureImage(_id, bytes, capturedAt: at),
    camera: true,
  );

  Future<void> _replaceAttachment(
    Future<RecordDraft?> pending, {
    bool camera = false,
  }) async {
    setState(() => _busy = true);
    try {
      final draft = await pending;
      if (draft == null) return;
      if (!mounted) {
        await service.attachments.discard([draft]);
        return;
      }
      final old = _attachment;
      setState(() {
        _setAttachment(draft);
        _camera = false;
      });
      if (old != null) await service.attachments.discard([old]);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(e, fallback: '记录未保存，请检查输入后重试'),
        );
      }
      if (camera) rethrow;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final draft =
          _attachment?.copyWithContent(
            _text.text.trim().isEmpty ? null : _text.text.trim(),
          ) ??
          RecordDraft(
            id: _id,
            type: _type,
            source: ContentSource.user,
            content: _text.text.trim(),
          );
      await service.save(
        draft,
        goalId: _goal,
        nodeId: _node,
        missionId: widget.missionId ?? _mission,
      );
      if (!mounted) return;
      setState(() {
        _saved = true;
        _allowPop = true;
        _busy = false;
      });
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(e, fallback: '记录未保存，请检查输入后重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _contentLabel {
    final attachment = _attachment;
    if (attachment != null) {
      return attachment.type == ContentType.image ? '照片说明（选填）' : '文件说明（选填）';
    }
    return switch (_type) {
      ContentType.code => '代码内容',
      ContentType.manualRecord => '手动记录内容',
      _ => '内容或照片说明',
    };
  }

  String get _contentHint {
    final attachment = _attachment;
    if (attachment != null) {
      return attachment.type == ContentType.image
          ? '为这张照片补充说明（选填）'
          : '为这个文件补充说明（选填）';
    }
    return switch (_type) {
      ContentType.code => '粘贴代码或说明',
      ContentType.manualRecord => '写下这次手动记录的内容',
      _ => '例如：今天的午餐、学习笔记、训练记录',
    };
  }

  void _setAttachment(RecordDraft? draft) {
    _attachment = draft;
    _attachmentImage =
        draft != null &&
            draft.type == ContentType.image &&
            draft.attachmentStorageKey != null
        ? service.attachments.read(draft.attachmentStorageKey!)
        : null;
  }

  Future<void> _removeAttachment() async {
    final attachment = _attachment;
    if (attachment == null || _busy) return;
    setState(() => _setAttachment(null));
    try {
      await service.attachments.discard([attachment]);
    } catch (error) {
      if (mounted) {
        setState(() {
          _setAttachment(attachment);
          _error = userErrorMessage(error, fallback: '移除附件失败，请重试');
        });
      }
    }
  }

  Widget _pickerRow() => AdaptiveColumns(
    minColumnWidth: 190,
    maxColumns: 2,
    spacing: AppMetrics.spaceMd,
    children: [
      SizedBox(
        width: double.infinity,
        child: FilledButton.tonalIcon(
          key: const Key('record-pick-photo'),
          onPressed: _busy ? null : _photo,
          icon: Icon(
            kIsWeb ? Icons.photo_library_outlined : Icons.photo_camera_outlined,
          ),
          label: Text(kIsWeb ? '选择图片' : '拍照 / 选图'),
        ),
      ),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const Key('record-pick-file'),
          onPressed: _busy ? null : () => _pick(file: true),
          icon: const Icon(Icons.attach_file_rounded),
          label: const Text('选择文件'),
        ),
      ),
    ],
  );

  Widget _typeSelector(BuildContext context) => AppLabeledField(
    label: '记录类型',
    fieldSemantics: false,
    child: IgnorePointer(
      ignoring: _busy,
      child: AppSegmentedControl<ContentType>(
        options: const {
          ContentType.text: '文字',
          ContentType.code: '代码',
          ContentType.manualRecord: '手动',
        },
        selected: _type,
        onSelected: (value) => setState(() => _type = value),
      ),
    ),
  );

  Widget _attachmentSection(BuildContext context) {
    final attachment = _attachment!;
    final theme = Theme.of(context);
    final image = attachment.type == ContentType.image;
    final name = attachment.attachmentFileName ?? '附件';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              image ? Icons.image_outlined : Icons.description_outlined,
              size: AppMetrics.iconMd,
              color: context.appColors.textSecondary,
            ),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    image ? '照片附件' : '文件附件',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (image) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          AttachmentImageLoader(
            future: _attachmentImage,
            name: name,
            height: 220,
            previewKey: const Key('record-attachment-preview'),
            onRetry: () => setState(() {
              _attachmentImage = RecordScope.maybeOf(
                context,
              )!.service.attachments.read(attachment.attachmentStorageKey!);
            }),
          ),
        ],
        const SizedBox(height: AppMetrics.spaceSm),
        Row(
          children: [
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : (image ? _photo : () => _pick(file: true)),
              icon: const Icon(Icons.refresh_rounded, size: AppMetrics.iconSm),
              label: Text(image ? '更换照片' : '更换文件'),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _busy ? null : () => unawaited(_removeAttachment()),
              icon: const Icon(Icons.delete_outline_rounded, size: AppMetrics.iconSm),
              label: const Text('移除'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickOwnership() async {
    final result = await chooseRecordOwnership(context);
    if (result != null && mounted) {
      setState(() {
        _goal = result['goal'];
        _node = result['node'];
        _association = result['title'];
      });
    }
  }

  Future<void> _pickMaterialTask() async {
    final choice = await chooseRecordMaterialTask(context);
    if (choice != null && mounted) {
      setState(() {
        _mission = choice['mission'];
      });
    }
  }

  Widget _associationRow(BuildContext context) {
    final canChangeOwnership = !_busy && widget.missionId == null;
    final label = widget.missionId != null
        ? '保存后添加到当前任务材料'
        : _association ??
              (_node != null
                  ? '关联当前节点'
                  : _goal != null
                  ? '关联当前目标'
                  : '独立记录 · 可设置目标或节点');
    return AppSelectorField(
      label: '记录归属',
      value: label,
      prefixIcon: Icons.link_rounded,
      trailingIcon: canChangeOwnership ? Icons.chevron_right_rounded : null,
      enabled: !_busy,
      onTap: canChangeOwnership ? _pickOwnership : null,
    );
  }

  @override
  void dispose() {
    if (!_saved && _attachment != null) {
      unawaited(service.attachments.discard([_attachment!]));
    }
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop:
          !_busy && (_allowPop || (_attachment == null && _text.text.isEmpty)),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy) return;
        final discard = await AppConfirmDialog.show(
          context: context,
          title: '丢弃未保存的记录？',
          message: '照片和文字尚未保存。',
          cancelText: '继续编辑',
          confirmText: '丢弃',
        );
        if (discard && context.mounted) {
          setState(() => _allowPop = true);
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: _camera
            ? null
            : AppTopBar(
                title: '添加记录',
                maxContentWidth: AppLayout.formMaxWidth,
                canGoBack: !_busy,
              ),
        body: _camera
            ? PhotoCapturePanel(
                fullScreen: true,
                title: '随手记录',
                onConfirmed: _capture,
                onBack: () {
                  if (widget.capture &&
                      _attachment == null &&
                      _text.text.isEmpty) {
                    Navigator.of(context).maybePop();
                  } else {
                    setState(() => _camera = false);
                  }
                },
                onChooseFile: () {
                  setState(() => _camera = false);
                  _pick();
                },
                onCancel: () => setState(() => _camera = false),
              )
            : SafeArea(
                top: false,
                bottom: false,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: pageContentMaxWidth(
                        context,
                        AppLayout.formMaxWidth,
                      ),
                    ),
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: AppLayout.pagePadding(context),
                      child: AdaptiveColumns(
                        minColumnWidth: 420,
                        maxColumns: 2,
                        children: [
                          AppSectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const AppSectionHeader('记录内容'),
                                const SizedBox(height: AppMetrics.spaceLg),
                                if (_attachment != null)
                                  _attachmentSection(context)
                                else ...[
                                  AppLabeledField(
                                    label: '附件（选填）',
                                    fieldSemantics: false,
                                    child: _pickerRow(),
                                  ),
                                  const SizedBox(height: AppMetrics.spaceLg),
                                  _typeSelector(context),
                                ],
                                const SizedBox(height: AppMetrics.spaceLg),
                                AppTextField(
                                  key: const Key('record-content-input'),
                                  label: _contentLabel,
                                  hint: _contentHint,
                                  controller: _text,
                                  minLines: 6,
                                  maxLines: 14,
                                  readOnly: _busy,
                                  style:
                                      _type == ContentType.code &&
                                          _attachment == null
                                      ? AppTypography.codeStyle(context)
                                      : null,
                                  onChanged: (_) => setState(() {}),
                                ),
                              ],
                            ),
                          ),
                          AppSectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const AppSectionHeader('归属与用途'),
                                const SizedBox(height: AppMetrics.spaceLg),
                                _associationRow(context),
                                if (widget.missionId == null) ...[
                                  const SizedBox(height: AppMetrics.spaceLg),
                                  AppSelectorField(
                                    label: '任务材料（选填）',
                                    value: _mission == null
                                        ? '同时用作任务材料（可选）'
                                        : '保存时同时提交任务材料',
                                    prefixIcon: Icons.attach_file_rounded,
                                    trailingIcon: Icons.chevron_right_rounded,
                                    enabled: !_busy,
                                    onTap: _pickMaterialTask,
                                  ),
                                  if (_mission != null) ...[
                                    const SizedBox(height: AppMetrics.spaceXs),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => setState(
                                                () => _mission = null,
                                              ),
                                        child: const Text('仅保存记录'),
                                      ),
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        bottomNavigationBar: _camera
            ? null
            : SafeArea(
                top: false,
                child: PageFooterBar(
                  maxContentWidth: AppLayout.formMaxWidth,
                  topPadding: AppMetrics.spaceMd,
                  bottomPadding:
                      AppMetrics.spaceLg + MediaQuery.viewInsetsOf(context).bottom,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) ...[
                        Container(
                          padding: const EdgeInsets.all(AppMetrics.spaceMd),
                          decoration: BoxDecoration(
                            color: context.appColors.errorSoft,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                          ),
                          child: Text(
                            _error!,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: context.appColors.error),
                          ),
                        ),
                        const SizedBox(height: AppMetrics.spaceMd),
                      ],
                      FilledButton(
                        onPressed: _busy ? null : _save,
                        style: AppTheme.primaryActionStyle(context),
                        child: Text(_busy ? '正在保存…' : '保存记录'),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

Future<Map<String, String>?> chooseRecordOwnership(BuildContext context) =>
    showAppDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _AssociationDialog(material: false),
    );

Future<Map<String, String>?> chooseRecordMaterialTask(BuildContext context) =>
    showAppDialog<Map<String, String>>(
      context: context,
      builder: (_) => const _AssociationDialog(material: true),
    );
