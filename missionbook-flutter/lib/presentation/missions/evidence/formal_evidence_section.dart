import '../../../domain/entities/record_entities.dart';
import '../../records/shared/material_record_source.dart';
import '../../../application/errors/user_error_message.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../application/missions/mission_service.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_expansion.dart';
import '../shared/mission_execution_display.dart';
import '../../attachments/attachment_image_loader.dart';
import '../../../core/theme/app_metrics.dart';

String evidenceTypeLabel(ContentType type) => switch (type) {
  ContentType.text => '文字记录',
  ContentType.code => '代码',
  ContentType.image => '图片',
  ContentType.file => '文件',
  ContentType.manualRecord => '手动记录',
};

/// 正式材料的当前有效项、完整修正历史与单条留痕修正。
class FormalEvidenceSection extends StatefulWidget {
  const FormalEvidenceSection({
    super.key,
    required this.detail,
    required this.service,
    this.compact = false,
    this.onChanged,
  });

  final MissionDetail detail;
  final MissionService service;
  final bool compact;
  final VoidCallback? onChanged;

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
      await widget.service.initializeEvidenceImages();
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
      await widget.service.discardEvidenceDrafts([_draft!]);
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
    try {
      final picked = original.type == ContentType.image
          ? await widget.service.pickEvidenceImage(
              _detail.mission.id,
              supersedesEvidenceId: original.id,
            )
          : await widget.service.pickEvidenceFile(
              _detail.mission.id,
              supersedesEvidenceId: original.id,
            );
      if (!mounted) {
        if (picked != null) {
          await widget.service.discardEvidenceDrafts([picked]);
        }
        return;
      }
      if (picked == null) return;
      final content = _content?.text;
      setState(() {
        _draft = picked.copyWithContent(
          content == null || content.trim().isEmpty ? null : content,
        );
      });
      await widget.service.discardEvidenceDrafts([previous]);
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
        draft: _draft!.copyWithContent(
          _draft!.attachmentStorageKey != null &&
                  (_content?.text.trim().isEmpty ?? true)
              ? null
              : _content?.text,
        ),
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
      () => widget.service.readEvidenceImage(key),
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
      () => widget.service.readEvidenceImage(key),
    );
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.description_outlined),
        title: Text(item.attachmentFileName ?? '文件材料'),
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
                icon: const Icon(Icons.refresh),
              )
            : null,
      ),
    );
  }

  Widget _item(BuildContext context, Evidence item) {
    final theme = Theme.of(context);
    return Container(
      key: Key('formal-evidence-${item.id}'),
      margin: const EdgeInsets.only(top: AppMetrics.spaceMd),
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: context.appColors.background,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (!widget.compact) ...[
                Icon(
                  item.type == ContentType.image
                      ? Icons.image_outlined
                      : item.type == ContentType.file
                      ? Icons.attach_file_rounded
                      : Icons.notes_rounded,
                  size: AppMetrics.iconSm,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
              ],
              Expanded(
                child: Text(
                  evidenceTypeLabel(item.type),
                  maxLines: widget.compact ? 1 : null,
                  overflow: widget.compact ? TextOverflow.ellipsis : null,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (widget.compact)
                IconButton(
                  key: Key('evidence-correct-${item.id}'),
                  tooltip: '修正这份材料',
                  constraints: const BoxConstraints(
                    minWidth: AppMetrics.touchTargetMin,
                    minHeight: AppMetrics.touchTargetMin,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: AppMetrics.iconSm,
                  onPressed:
                      _busy ||
                          (item.attachmentStorageKey != null &&
                              !_attachmentsReady)
                      ? null
                      : () => _begin(item),
                  icon: const Icon(Icons.edit_outlined),
                )
              else
                TextButton(
                  key: Key('evidence-correct-${item.id}'),
                  onPressed:
                      _busy ||
                          (item.attachmentStorageKey != null &&
                              !_attachmentsReady)
                      ? null
                      : () => _begin(item),
                  child: const Text('修正'),
                ),
            ],
          ),
          if (item.type == ContentType.image)
            _image(
              item.attachmentStorageKey!,
              item.attachmentFileName ?? '图片材料',
            ),
          if (item.type == ContentType.file) _file(item),
          if (item.content?.trim().isNotEmpty == true) ...[
            if (item.attachmentStorageKey != null)
              const SizedBox(height: AppMetrics.spaceSm),
            SelectableText(item.content!, style: theme.textTheme.bodyLarge),
          ],
          if (item.sourceRecordId != null)
            MaterialRecordSource(
              recordId: item.sourceRecordId!,
              key: ValueKey(item.id),
            ),
          if (!widget.compact)
            Text(
              '提交于 ${missionLocalTime(item.submittedAt, _detail.schedule.timeZone)}',
              style: theme.textTheme.bodySmall,
            ),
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
    final images = effective.where((item) => item.type == ContentType.image);
    final others = effective.where((item) => item.type != ContentType.image);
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
        color: widget.compact ? context.appColors.background : context.appColors.card,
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
                  style: TextStyle(color: context.appColors.error),
                ),
                TextButton(
                  onPressed: _prepareAttachments,
                  child: const Text('重试附件准备'),
                ),
              ],
              if (images.isNotEmpty)
                LayoutBuilder(
                  builder: (context, box) {
                    final twoColumns =
                        images.length > 1 &&
                        box.maxWidth >=
                            560 * MediaQuery.textScalerOf(context).scale(1);
                    final width = twoColumns
                        ? (box.maxWidth - AppMetrics.spaceMd) / 2
                        : box.maxWidth;
                    return Wrap(
                      spacing: AppMetrics.spaceMd,
                      runSpacing: AppMetrics.spaceMd,
                      children: [
                        for (final item in images)
                          SizedBox(width: width, child: _item(context, item)),
                      ],
                    );
                  },
                ),
              for (final item in others) _item(context, item),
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
                Text(_error!, style: TextStyle(color: context.appColors.error)),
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
