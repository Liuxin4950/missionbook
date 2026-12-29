import '../../../domain/entities/record_entities.dart';
import '../../records/shared/record_shared.dart';
import '../../../application/errors/user_error_message.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../application/missions/mission_service.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/adaptive_columns.dart';
import '../shared/mission_execution_display.dart';
import '../../attachments/attachment_image_widgets.dart';
import '../../../core/theme/app_tokens.dart';

String evidenceTypeLabel(ContentType type) => switch (type) {
  ContentType.text => '文字记录',
  ContentType.code => '代码',
  ContentType.image => '图片',
  ContentType.file => '文件',
  ContentType.manualRecord => '手动记录',
};

/// 折叠状态下默认只展示前几条材料，避免长列表把下方内容挤出屏幕。
const evidenceCollapsedCount = 3;

/// 卡片宽度达到该值时，图片靠右、文字靠左：长图不再把说明和提交时间挤到下面。
const evidenceSideBySideWidth = 480.0;

/// 侧置图片预览的宽度：随卡片宽度取三分之一，限制在 160~240。
double evidencePreviewWidth(double cardWidth) =>
    (cardWidth * 0.34).clamp(160.0, 240.0);

/// 正式材料的当前有效项、完整修正历史与单条留痕修正。
class FormalEvidenceSection extends StatefulWidget {
  const FormalEvidenceSection({
    super.key,
    required this.detail,
    required this.service,
    this.compact = false,
    this.onChanged,
    this.readOnly = false,
  });

  final MissionDetail detail;
  final MissionService service;
  final bool compact;
  final VoidCallback? onChanged;
  final bool readOnly;

  @override
  State<FormalEvidenceSection> createState() => FormalEvidenceSectionState();
}

class FormalEvidenceSectionState extends State<FormalEvidenceSection>
    with AutomaticKeepAliveClientMixin<FormalEvidenceSection> {
  late MissionDetail _detail;
  final _images = <String, Future<Uint8List>>{};
  Evidence? _original;
  EvidenceDraft? _draft;
  TextEditingController? _content;
  EvidenceCorrection? _pending;
  bool _busy = false;
  bool _confirming = false;
  bool _allowPop = false;
  bool _expanded = false;
  bool _attachmentsReady = false;
  bool _preparingAttachments = false;
  String? _attachmentError;
  String? _error;
  String? _receipt;

  bool get hasDraft => _draft != null || _pending != null;
  @override
  bool get wantKeepAlive => hasDraft || _busy;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    updateKeepAlive();
  }

  @override
  void initState() {
    super.initState();
    _detail = widget.detail;
    if (_detail.effectiveEvidence.any(
      (item) => item.attachmentStorageKey != null,
    )) {
      unawaited(_prepareAttachments());
    }
  }

  @override
  void didUpdateWidget(covariant FormalEvidenceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 撤销执行后材料会移入历史，最新事实也可能比旧快照少。
    _detail = widget.detail;
    // 刚提交的材料要立刻可见，不能被折叠藏起来。
    if (_detail.effectiveEvidence.length >
        oldWidget.detail.effectiveEvidence.length) {
      _expanded = true;
    }
    if (!_attachmentsReady &&
        _attachmentError == null &&
        _detail.effectiveEvidence.any(
          (item) => item.attachmentStorageKey != null,
        )) {
      unawaited(_prepareAttachments());
    }
  }

  Future<void> _prepareAttachments() async {
    if (_preparingAttachments) return;
    _preparingAttachments = true;
    try {
      await widget.service.attachments.initialize();
      if (mounted) setState(() => _attachmentsReady = true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _attachmentError = userErrorMessage(
            error,
            fallback: '附件准备失败，请重试',
          ),
        );
      }
    } finally {
      _preparingAttachments = false;
    }
  }

  void _clearDraft() {
    _content?.dispose();
    _content = null;
    _original = null;
    _draft = null;
    _pending = null;
  }

  Future<bool> prepareToLeave() => _confirmDiscard();

  Future<bool> _confirmDiscard() async {
    if (_busy || _confirming) return false;
    if (!hasDraft) return true;
    if (_pending != null) {
      await _readLatest();
      if (!mounted || _pending != null) return false;
      if (!hasDraft) return true;
    }
    _confirming = true;
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '丢弃材料修正草稿？',
      message: '原正式材料及其他执行记录会保留。',
      cancelText: '继续修改',
      confirmText: '丢弃草稿',
    );
    _confirming = false;
    if (!mounted || !accepted) return false;
    try {
      await widget.service.attachments.discard([_draft!]);
      if (!mounted) return false;
      setState(_clearDraft);
      return true;
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '草稿清理失败，请重试'),
        );
      }
      return false;
    }
  }

  Future<void> _begin(Evidence original) async {
    if (_busy || (_draft != null && !await _confirmDiscard()) || !mounted) {
      return;
    }
    if (original.attachmentStorageKey != null && !_attachmentsReady) return;
    // 文字和附件都先沿用原材料进入草稿：说明可以直接改，
    // 换文件是草稿内的独立动作，不再强迫用户为了改一句话重选一次附件。
    final draft = widget.service.draftCorrection(original);
    setState(() {
      _original = original;
      _draft = draft;
      _content = TextEditingController(text: draft.content);
      _error = null;
    });
  }

  /// 更换附件：保留用户已经改过的说明，上一版草稿交给协调器判断能否清理。
  Future<void> _replaceAttachment() async {
    final original = _original;
    final previous = _draft;
    if (_busy || original == null || previous == null || !_attachmentsReady) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = widget.service;
    try {
      final picked = await service.pickEvidence(
        _detail.mission.id,
        file: original.type != ContentType.image,
        supersedesEvidenceId: original.id,
      );
      if (!mounted) {
        if (picked != null) {
          await service.attachments.discard([picked]);
        }
        return;
      }
      if (picked == null) return;
      setState(() {
        _draft = picked;
      });
      await service.attachments.discard([previous]);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '选择替代附件失败，请重新选择'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || _draft == null || _original == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _pending ??= widget.service.prepareEvidenceCorrection(
        detail: _detail,
        original: _original!,
        draft: _draft!.withEditorText(_content?.text),
      );
      await widget.service.correctEvidence(_pending!);
      if (!mounted) return;
      setState(() {
        _clearDraft();
        _receipt = '修正已保存，原材料仍可在修正历史查看。';
      });
      await _readLatest();
    } on ArgumentError catch (error) {
      _pending = null;
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '材料输入无效，请检查后重试'),
        );
      }
    } on EvidenceConflict catch (error) {
      _pending = null;
      if (mounted) setState(() => _error = error.message);
      await _readLatest(clearError: false);
    } catch (error, stack) {
      debugPrint('材料修正结果未确认：$error\n$stack');
      if (mounted) {
        setState(() => _error = '保存结果未确认，草稿已保留。请重试本次修正或读取最新记录。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readLatest({bool clearError = true}) async {
    try {
      final latest = await widget.service.findDetailAndReconcile(
        missionId: _detail.mission.id,
      );
      if (!mounted || latest == null) return;
      final saved =
          _pending != null &&
          latest.evidence.any((item) => item.id == _pending!.item.id);
      setState(() {
        _detail = latest;
        if (saved) {
          _clearDraft();
          _receipt = '已确认本次修正保存成功。';
        } else {
          _pending = null;
        }
        if (clearError) _error = null;
      });
      widget.onChanged?.call();
    } catch (_) {
      if (mounted) setState(() => _error = '最新材料读取失败，请重试；输入已保留。');
    }
  }

  Future<void> _leave() async {
    if (!await _confirmDiscard() || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Widget _image(String key, String name) {
    final future = _images.putIfAbsent(
      key,
      () => widget.service.attachments.read(key),
    );
    return AttachmentImageLoader(
      future: future,
      name: name,
      height: widget.compact ? 120 : 180,
      onRetry: () => setState(() {
        _images.remove(key);
      }),
    );
  }

  Widget _file(Evidence item) {
    final key = item.attachmentStorageKey!;
    final future = _images.putIfAbsent(
      key,
      () => widget.service.attachments.read(key),
    );
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.description_outlined),
        title: Tooltip(
          message: item.attachmentFileName ?? '文件材料',
          child: Text(
            item.attachmentFileName ?? '文件材料',
            // 超长文件名不能换行把卡片撑高。
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        subtitle: Text(
          snapshot.hasError
              ? '文件无法读取，正式记录仍保留'
              : snapshot.hasData
              ? '${(snapshot.data!.length / 1024).toStringAsFixed(1)} KiB · 已保存在应用内'
              : '读取文件中',
        ),
        trailing: snapshot.hasError
            ? IconButton(
                tooltip: '重新读取文件',
                onPressed: () => setState(() {
                  _images.remove(key);
                }),
                icon: const Icon(Icons.refresh_rounded),
              )
            : null,
      ),
    );
  }

  /// 动作按钮：图标 + tooltip，不为文案单独占位置。
  Widget _action({
    Key? key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => IconButton(
    key: key,
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon, size: AppMetrics.iconSm),
  );

  Widget _item(BuildContext context, Evidence item) {
    final theme = Theme.of(context);
    final image = item.type == ContentType.image
        ? _image(
            item.attachmentStorageKey!,
            item.attachmentFileName ?? '图片材料',
          )
        : null;
    final actions = <Widget>[
      if (item.sourceRecordId != null)
        MaterialRecordSource(
          recordId: item.sourceRecordId!,
          key: ValueKey(item.id),
          compact: true,
        ),
      if (!widget.readOnly)
        _action(
          key: Key('evidence-correct-${item.id}'),
          tooltip: '修正这份材料',
          icon: Icons.edit_outlined,
          onPressed:
              _busy ||
                  (item.attachmentStorageKey != null && !_attachmentsReady)
              ? null
              : () => _begin(item),
        ),
    ];
    final body = <Widget>[
      if (item.type == ContentType.file) _file(item),
      if (item.content?.trim().isNotEmpty == true) ...[
        if (item.attachmentStorageKey != null)
          const SizedBox(height: AppMetrics.spaceSm),
        SelectableText(item.content!, style: theme.textTheme.bodyLarge),
      ],
    ];
    return Container(
      key: Key('formal-evidence-${item.id}'),
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: context.appColors.background,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (image != null)
            // 动作叠加在图片右上角：图片占满卡片，不再为类型、时间和来源文案留行。
            Stack(
              children: [
                image,
                if (actions.isNotEmpty)
                  Positioned(
                    top: AppMetrics.spaceSm,
                    right: AppMetrics.spaceSm,
                    child: Container(
                      decoration: BoxDecoration(
                        color: context.appColors.card.withValues(alpha: 0.86),
                        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (
                            var index = 0;
                            index < actions.length;
                            index++
                          ) ...[
                            if (index > 0)
                              const SizedBox(width: AppMetrics.spaceXs),
                            actions[index],
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else if (actions.isNotEmpty || item.type != ContentType.file)
            Row(
              children: [
                if (item.type != ContentType.file)
                  Icon(
                    switch (item.type) {
                      ContentType.code => Icons.code_rounded,
                      ContentType.manualRecord => Icons.edit_note_rounded,
                      _ => Icons.notes_rounded,
                    },
                    size: AppMetrics.iconSm,
                  ),
                const Spacer(),
                ...actions,
              ],
            ),
          ...body,
        ],
      ),
    );
  }

  Widget _editor(BuildContext context) {
    final draft = _draft!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: AppMetrics.spaceXxl),
        const Text('修正草稿 · 原材料会保留'),
        if (draft.type == ContentType.image)
          _image(
            draft.attachmentStorageKey!,
            draft.attachmentFileName ?? '图片材料',
          ),
        if (draft.type == ContentType.file)
          Text('附件：${draft.attachmentFileName}'),
        const SizedBox(height: AppMetrics.spaceSm),
        TextField(
          key: const Key('evidence-correction-content'),
          controller: _content,
          enabled: !_busy && _pending == null,
          minLines: draft.attachmentStorageKey == null ? 3 : 1,
          maxLines: draft.attachmentStorageKey == null ? 10 : 4,
          decoration: InputDecoration(
            labelText: draft.attachmentStorageKey == null
                ? '${evidenceTypeLabel(draft.type)}内容'
                : '附件说明（选填）',
          ),
        ),
        const SizedBox(height: AppMetrics.spaceMd),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppMetrics.spaceSm,
          children: [
            FilledButton(
              key: const Key('evidence-correction-save'),
              onPressed: _busy ? null : _save,
              child: Text(_pending == null ? '保存修正' : '重试本次修正'),
            ),
            TextButton(
              onPressed: _busy ? null : () => unawaited(_confirmDiscard()),
              child: const Text('丢弃草稿'),
            ),
            if (draft.attachmentStorageKey != null)
              TextButton.icon(
                key: const Key('evidence-correction-replace'),
                onPressed: _busy || _pending != null
                    ? null
                    : _replaceAttachment,
                icon: const Icon(Icons.swap_horiz, size: AppMetrics.iconSm),
                label: Text(draft.type == ContentType.image ? '更换图片' : '更换文件'),
              ),
          ],
        ),
      ],
    );
  }

  @override
  void dispose() {
    _content?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final effective = _detail.effectiveEvidence;
    final foldable = effective.length > evidenceCollapsedCount;
    final visible = !foldable || _expanded
        ? effective
        : effective.take(evidenceCollapsedCount).toList();
    final corrections = _detail.evidence.where(
      (item) => item.supersedesEvidenceId != null,
    );
    return PopScope<void>(
      canPop: _allowPop || (!_busy && !hasDraft),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Material(
        key: Key('evidence-section-${_detail.mission.id}'),
        color: widget.compact
            ? context.appColors.background
            : context.appColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: context.appColors.hairline),
        ),
        child: Padding(
          padding: EdgeInsets.all(AppMetrics.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.perm_media_outlined,
                    size: AppMetrics.iconMd,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      '任务材料 · ${effective.length} 份',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              if (_receipt != null) Text(_receipt!),
              if (_attachmentError != null) ...[
                Text(
                  _attachmentError!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.error,
                  ),
                ),
                TextButton(
                  onPressed: _prepareAttachments,
                  child: const Text('重试附件准备'),
                ),
              ],
              if (visible.isNotEmpty)
                AdaptiveColumns(
                  minColumnWidth: 260,
                  maxColumns: 3,
                  flow: AdaptiveColumnsFlow.masonry,
                  children: [
                    for (final item in visible) _item(context, item),
                  ],
                ),
              if (foldable) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('evidence-expand-all'),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(
                      _expanded ? '收起' : '展开全部 ${effective.length} 份',
                    ),
                  ),
                ),
              ],
              if (_draft != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                  child: _editor(context),
                ),
              if (corrections.isNotEmpty)
                AppExpansionTile(
                  key: const Key('evidence-correction-history'),
                  title: Text('修正历史 · ${corrections.length} 条'),
                  childrenPadding: const EdgeInsets.only(
                    top: AppMetrics.spaceSm,
                  ),
                  children: [
                    for (final item in _detail.evidence)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppMetrics.spaceMd,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${item.supersedesEvidenceId == null ? '原材料' : '修正版本'} · ${evidenceTypeLabel(item.type)}',
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              missionLocalTime(
                                item.submittedAt,
                                _detail.schedule.timeZone,
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                            if (item.type == ContentType.image)
                              _image(
                                item.attachmentStorageKey!,
                                item.attachmentFileName ?? '图片材料',
                              ),
                            if (item.type == ContentType.file) _file(item),
                            if (item.content?.trim().isNotEmpty == true)
                              SelectableText(
                                item.content!,
                                style: theme.textTheme.bodyLarge,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              if (_error != null) ...[
                Text(
                  _error!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.error,
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _readLatest,
                  child: const Text('读取最新材料'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
