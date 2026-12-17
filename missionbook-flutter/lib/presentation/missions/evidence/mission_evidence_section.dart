import '../../../domain/entities/record_entities.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../domain/entities/mission_entities.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../widgets/detail_pane.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

import '../../../application/missions/mission_service.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/adaptive_columns.dart';
import '../shared/mission_execution_display.dart';
import '../../attachments/attachment_image_widgets.dart';
import 'formal_evidence_section.dart';
import '../../attachments/photo_capture_panel.dart';
import '../../../core/theme/app_tokens.dart';

/// 同一任务上下文内的材料区域：编辑草稿、一次提交、查看正式材料。
/// 页面刷新必须保留本组件的 key；草稿只在提交成功或明确丢弃后清除。
class MissionEvidenceSection extends StatefulWidget {
  const MissionEvidenceSection({
    super.key,
    required this.detail,
    required this.service,
    this.onChanged,
    this.initiallyExpanded = false,
    this.protectNavigation = true,
    this.compact = false,
    this.embeddedInReport = false,
    this.readOnly = false,
  });

  final MissionDetail detail;
  final MissionService service;
  final VoidCallback? onChanged;
  final bool initiallyExpanded;
  final bool protectNavigation;
  final bool compact; // 历史行只读摘要用小图；待补材料仍保留完整编辑区。

  /// 嵌入报告时由“确认结束”统一提交当前草稿，不再要求先跳材料页。
  final bool embeddedInReport;

  /// 执行记录只展示正式材料，不创建草稿、离开守卫或修正入口。
  final bool readOnly;

  @override
  State<MissionEvidenceSection> createState() => MissionEvidenceSectionState();
}

class MissionEvidenceSectionState extends State<MissionEvidenceSection>
    with AutomaticKeepAliveClientMixin<MissionEvidenceSection> {
  late MissionDetail _detail;
  late bool _expanded;
  final _drafts = <EvidenceDraft, TextEditingController>{};
  final _images = <String, Future<Uint8List>>{};
  final _formalKey = GlobalKey<FormalEvidenceSectionState>();
  EvidenceSubmission? _pending;
  bool _busy = false;
  bool _confirming = false;
  bool _allowPop = false;
  String? _error;
  String? _receipt;
  bool _imagesReady = false;
  bool _preparingImages = false;
  bool _cameraOpen = false;
  bool _draftsExpanded = false;
  String? _imageError;

  bool get hasDraft => _drafts.isNotEmpty || _cameraOpen;
  bool get hasUnsubmittedWork => hasDraft || _pending != null;
  bool get _cameraAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get busy => _busy;
  bool get _locked => _busy || _pending != null || _cameraOpen;
  bool get _canSubmit => true;
  bool get _isPending => _detail.phase == MissionPhase.evidencePending;
  @override
  bool get wantKeepAlive => hasDraft || _busy || _pending != null;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // 历史/今天列表滚出屏幕时，正在整理的材料仍属于当前页面，不能被回收。
    updateKeepAlive();
  }

  @override
  void initState() {
    super.initState();
    _detail = widget.detail;
    _expanded =
        widget.initiallyExpanded && (_isPending || widget.embeddedInReport);
    if (_canSubmit && !widget.readOnly) {
      unawaited(_prepareImages());
    }
  }

  // 独立材料区自行注册离开守卫；嵌入报告后由页面统一保护报告与材料草稿。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.protectNavigation && !widget.readOnly) {
      DetailPaneScope.maybeOf(
        context,
      )?.registerTopGuard(prepareToLeave, route: ModalRoute.of(context));
    }
  }

  @override
  void didUpdateWidget(covariant MissionEvidenceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 同任务重读只替换正式事实；本组件拥有的草稿与提交身份继续保留。
    _detail = widget.detail;
    if (_canSubmit &&
        !widget.readOnly &&
        !_imagesReady &&
        !_preparingImages &&
        _imageError == null) {
      unawaited(_prepareImages());
    }
  }

  Future<void> _prepareImages() async {
    if (_preparingImages) return;
    _preparingImages = true;
    _imageError = null;
    try {
      // 提前完成存储恢复；之后用户点击“添加图片”即可直接打开系统选择器。
      await widget.service.attachments.initialize();
      if (mounted) setState(() => _imagesReady = true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _imageError = userErrorMessage(error, fallback: '图片存储准备失败，请重试'),
        );
      }
    } finally {
      _preparingImages = false;
      if (mounted) setState(() {});
    }
  }

  /// 所属页面主动切换列表或上下文前调用，沿用同一份草稿丢弃确认。
  Future<bool> prepareToLeave() async {
    final formal = _formalKey.currentState;
    if (formal != null && !await formal.prepareToLeave()) return false;
    return _confirmDiscard(leave: true);
  }

  void _addText([ContentType type = ContentType.text]) =>
      _addDraft(widget.service.createTextEvidence('', type: type));

  void _addDraft(EvidenceDraft draft) {
    setState(() {
      _drafts[draft] = TextEditingController(text: draft.content);
      _cameraOpen = false;
      _error = null;
      // 刚添加的草稿必须立刻可见，不能被折叠藏起来。
      _draftsExpanded = true;
    });
  }

  /// 存储未就绪时先准备；准备失败返回 false，由调用方停止本次添加。
  Future<bool> _ensureImagesReady() async {
    if (_imagesReady || _preparingImages) return true;
    await _prepareImages();
    return _imagesReady;
  }

  Future<void> _addAttachment({bool file = false}) async {
    final service = widget.service;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 按需准备存储；失败时已显示错误与重试入口，不再继续打开系统选择器。
      if (!await _ensureImagesReady()) return;
      // 等待系统选择、真实解码与私有副本准备完成，再把相对引用放入草稿。
      final draft = await service.pickEvidence(_detail.mission.id, file: file);
      if (!mounted) {
        if (draft != null) await service.attachments.discard([draft]);
        return;
      }
      if (draft != null) _addDraft(draft);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(
            error,
            fallback: file ? '文件添加失败，请重新选择' : '图片添加失败，请重新选择',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmCameraImage(Uint8List bytes, DateTime capturedAt) async {
    final service = widget.service;
    if (!await _ensureImagesReady()) return;
    final draft = await service.prepareEvidenceCameraImage(
      _detail.mission.id,
      bytes,
      capturedAt: capturedAt,
    );
    if (!mounted) {
      await service.attachments.discard([draft]);
      return;
    }
    _addDraft(draft);
  }

  Future<void> _remove(EvidenceDraft draft) async {
    setState(() => _busy = true);
    try {
      await widget.service.attachments.discard([draft]);
      if (!mounted) return;
      setState(() {
        _drafts.remove(draft)?.dispose();
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '移除失败，请重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearDrafts() {
    for (final controller in _drafts.values) {
      controller.dispose();
    }
    _drafts.clear();
    _cameraOpen = false;
    _pending = null;
  }

  /// 报告确认复用同一提交身份；只有材料保存已确认才允许页面继续写入 END。
  Future<bool> submitDraftsForReport() async {
    if (_busy || _confirming || _cameraOpen) return false;
    if (!hasUnsubmittedWork) return true;
    return _submit();
  }

  Future<bool> _submit() async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 第一次点击固定整批输入；保存结果未确认时，重试复用这一批的编号和内容。
      _pending ??= widget.service.prepareEvidenceSubmission(
        detail: _detail,
        // Controller 是输入的当前值；辅助输入可能直接更新它而不触发 onChanged。
        // 只在首次提交时读取，结果未知后的重试仍使用已固定的 _pending。
        items: [
          for (final entry in _drafts.entries)
            entry.key.withEditorText(entry.value.text),
        ],
      );
      final result = await widget.service.submitEvidence(_pending!);
      if (!mounted) return false;
      if (result == EvidenceSubmissionResult.deadlineMissed) {
        setState(() {
          _clearDrafts();
          _receipt = '材料已保存，但已超过提交期限。';
          _expanded = false;
        });
      } else {
        setState(() {
          _clearDrafts();
          _receipt = result == EvidenceSubmissionResult.noDeadline
              ? '材料已提交，当前任务没有材料截止时间。'
              : '材料已提交，原始内容已保存。';
          _expanded = false;
        });
      }
      await _readLatest();
      return true;
    } on ArgumentError catch (error) {
      _pending = null;
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '材料输入无效，请检查后重试'),
        );
      }
      return false;
    } on EvidenceConflict catch (error) {
      _pending = null;
      if (mounted) setState(() => _error = error.message);
      await _readLatest(clearError: false);
      return false;
    } catch (error, stack) {
      debugPrint('材料提交结果未确认：$error\n$stack');
      if (mounted) {
        setState(() => _error = '保存结果未确认，草稿已保留。请重试本次提交，或读取最新记录确认。');
      }
      return false;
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
          latest.evidence.any((item) => item.submissionId == _pending!.id);
      setState(() {
        _detail = latest;
        if (saved) {
          _clearDrafts();
          _receipt = '已确认本次材料提交成功。';
        } else {
          // 一致查询没有这批正式材料：恢复草稿编辑，下一次提交重新固定输入。
          _pending = null;
        }
        if (clearError) _error = null;
      });
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) setState(() => _error = '最新记录读取失败，请重试；当前输入已保留。');
    }
  }

  Future<bool> _confirmDiscard({bool leave = false}) async {
    if (_busy || _confirming) return false;
    if (!hasDraft && _pending == null) return true;
    // 结果未知时先读取确认，避免把已经正式保存的副本当作草稿删除。
    if (_pending != null) {
      await _readLatest();
      if (!mounted || _pending != null) return false;
      if (!hasDraft) return true;
    }
    _confirming = true;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: leave ? '离开并丢弃材料草稿？' : '丢弃材料草稿？',
      message: '尚未提交的材料将被丢弃，已经保存的执行记录保持不变。',
      cancelText: '继续整理',
      confirmText: '丢弃草稿',
    );
    _confirming = false;
    if (!mounted || !confirmed) return false;
    try {
      await widget.service.attachments.discard(_drafts.keys);
      if (!mounted) return false;
      setState(_clearDrafts);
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

  Future<void> _skip() async {
    if (_busy || _confirming || _pending != null) return;
    _confirming = true;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '放弃提交并结束？',
      message: hasDraft
          ? '放弃后丢弃当前材料草稿，保留完成报告。任务结束后不能再补交首批材料。'
          : '本次完成报告会保留，任务结束后不能再补交首批材料。',
      cancelText: '继续整理',
      confirmText: '放弃提交',
    );
    _confirming = false;
    if (!mounted || !confirmed) return;
    setState(() => _busy = true);
    try {
      // 先等用户决定正式保存；写入失败时草稿仍然保留。
      await widget.service.skipOptionalEvidence(_detail.mission.id);
      try {
        await widget.service.attachments.discard(_drafts.keys);
        if (mounted) setState(_clearDrafts);
      } catch (error) {
        if (mounted) setState(() => _error = '任务已结束，草稿副本清理失败，可稍后明确丢弃。');
      }
      await _readLatest();
      if (mounted) setState(() => _receipt = '已放弃提交，任务已结束。');
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '结束材料环节失败，请刷新后重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    if (!await _confirmDiscard(leave: true) || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).maybePop();
      }
    });
  }

  Widget _image(String key, String name, {double height = 148}) {
    // Future 按键缓存，输入说明或重绘时不重新读取图片文件。
    final image = _images.putIfAbsent(
      key,
      () => widget.service.attachments.read(key),
    );
    return AttachmentImageLoader(
      future: image,
      name: name,
      height: height,
      onRetry: () => setState(() {
        _images.remove(key);
      }),
    );
  }

  /// 单条草稿卡片：与正式材料同样按内容高度流入瀑布流，不再独占整行。
  Widget _draftCard(BuildContext context, EvidenceDraft draft) {
    final theme = Theme.of(context);
    final header = Row(
      children: [
        Expanded(
          child: Tooltip(
            message: draft.attachmentFileName ?? evidenceTypeLabel(draft.type),
            child: Text(
              draft.attachmentFileName ?? evidenceTypeLabel(draft.type),
              // 超长文件名不能换行把卡片撑高。
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
        ),
        IconButton(
          tooltip: '移除这份材料',
          onPressed: _locked ? null : () => _remove(draft),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
    final field = Semantics(
      container: true,
      explicitChildNodes: true,
      child: TextField(
        key: Key('evidence-content-${draft.id}'),
        controller: _drafts[draft],
        enabled: !_locked && _canSubmit,
        minLines: draft.attachmentStorageKey == null ? 3 : 1,
        maxLines: draft.attachmentStorageKey == null ? 10 : 4,
        decoration: InputDecoration(
          labelText: draft.attachmentStorageKey == null
              ? draft.type == ContentType.text
                    ? '文本内容'
                    : '${evidenceTypeLabel(draft.type)}内容'
              : '附件说明（选填）',
          alignLabelWithHint: true,
        ),
      ),
    );
    final image = draft.type == ContentType.image
        ? _image(draft.attachmentStorageKey!, draft.attachmentFileName ?? '图片')
        : null;
    return Container(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: context.appColors.background,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // 卡片够宽时图片靠右、输入框靠左：长图不再把说明输入挤到下面。
          if (draft.type == ContentType.image &&
              box.maxWidth >= evidenceSideBySideWidth) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      const SizedBox(height: AppMetrics.spaceSm),
                      field,
                    ],
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceMd),
                SizedBox(
                  width: evidencePreviewWidth(box.maxWidth),
                  child: image!,
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const SizedBox(height: AppMetrics.spaceSm),
              if (draft.type == ContentType.image) ...[
                image!,
                const SizedBox(height: AppMetrics.spaceMd),
              ],
              field,
            ],
          );
        },
      ),
    );
  }

  /// 读取和修正正式材料由独立组件管理；首次提交草稿仍留在本任务区。
  Widget _formalMaterials(BuildContext context) => FormalEvidenceSection(
    key: _formalKey,
    detail: _detail,
    service: widget.service,
    compact: widget.compact,
    onChanged: widget.onChanged,
  );
  @override
  void dispose() {
    _clearDrafts();
    // 非正常销毁不猜测保存结果，也不删除文件；下次启动按正式引用安全清理。
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.readOnly) {
      if (_detail.effectiveEvidence.isEmpty) {
        return AppSectionCard(
          key: Key('record-evidence-empty-${_detail.mission.id}'),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.perm_media_outlined),
            title: Text('任务材料'),
            subtitle: Text('本次未提交材料'),
          ),
        );
      }
      return FormalEvidenceSection(
        key: ValueKey('record-formal-evidence-${_detail.mission.id}'),
        detail: _detail,
        service: widget.service,
        readOnly: true,
      );
    }
    final theme = Theme.of(context);
    final draftKeys = _drafts.keys.toList();
    final foldableDrafts = draftKeys.length > evidenceCollapsedCount;
    final visibleDrafts = !foldableDrafts || _draftsExpanded
        ? draftKeys
        : draftKeys.take(evidenceCollapsedCount).toList();
    final requiredEvidence =
        _detail.mission.verificationPolicy ==
        VerificationPolicy.requiredEvidence;
    final deadline = _detail.schedule.evidenceDeadlineAt;
    final timedOut = _detail.failures.any(
      (item) => item.trigger == evidenceDeadlineMissedTrigger,
    );
    final hasFormal = _detail.evidence.isNotEmpty;
    // 收起后草稿仍留在状态里，再展开可以继续编辑。
    if (!_isPending && !_expanded && _pending == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (timedOut) const Text('材料超时'),
          if (timedOut) const SizedBox(height: AppMetrics.spaceMd),
          if (hasFormal) _formalMaterials(context),
          if (hasFormal) const SizedBox(height: AppMetrics.spaceMd),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: AppSettingsRow(
              key: Key('evidence-open-${_detail.mission.id}'),
              onTap: () => setState(() => _expanded = true),
              icon: Icons.attach_file_outlined,
              title: hasFormal ? '补充材料' : '添加材料',
              subtitle: hasDraft ? '有未提交的草稿' : null,
            ),
          ),
        ],
      );
    }
    if (!_canSubmit &&
        !hasFormal &&
        !hasDraft &&
        !timedOut &&
        _receipt == null) {
      return const SizedBox.shrink();
    }
    final content = Semantics(
      container: true,
      explicitChildNodes: true,
      child: AppSectionCard(
        key: Key('evidence-section-${_detail.mission.id}'),
        padding: const EdgeInsets.all(AppMetrics.spaceXl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isPending
                        ? '执行已结束 · 待提交材料'
                        : timedOut
                        ? '材料超时'
                        : '任务材料',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (!_isPending && _pending == null)
                  IconButton(
                    key: const Key('evidence-collapse'),
                    tooltip: '收起材料区',
                    onPressed: _locked
                        ? null
                        : () => setState(() => _expanded = false),
                    icon: const Icon(Icons.expand_less_rounded),
                    iconSize: AppMetrics.iconMd,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: AppMetrics.touchTargetMin,
                      minHeight: AppMetrics.touchTargetMin,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            if (_canSubmit)
              Text(
                widget.embeddedInReport
                    ? '确认结束时自动提交当前草稿，供任务评价与后续安排使用。'
                    : requiredEvidence
                    ? '按要求提交文字、代码、手动记录、文件或图片，可组合提交。'
                    : _isPending
                    ? '材料可选；可以提交适合的记录，也可以放弃提交并结束。'
                    : '补充材料不会更改任务结果。',
              ),
            if (deadline != null && requiredEvidence)
              Text(
                '提交截止：${missionLocalTime(deadline, _detail.schedule.timeZone)}',
              ),
            if (_detail.executionPlan.verificationCriteria?.trim().isNotEmpty ==
                true) ...[
              const SizedBox(height: AppMetrics.spaceSm),
              Text(_detail.executionPlan.verificationCriteria!),
            ],
            if (timedOut) const Text('完成报告已保存，强制材料未按时提交。'),
            if (_receipt != null)
              Semantics(liveRegion: true, child: Text(_receipt!)),
            if (_canSubmit && !_expanded)
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: Key('evidence-open-${_detail.mission.id}'),
                  onPressed: () => setState(() => _expanded = true),
                  icon: const Icon(Icons.attach_file_rounded),
                  label: const Text('提交材料'),
                ),
              ),
            if (_expanded && (_canSubmit || hasDraft)) ...[
              const SizedBox(height: AppMetrics.spaceLg),
              const Text('草稿（未提交）'),
              const SizedBox(height: AppMetrics.spaceMd),
              if (visibleDrafts.isNotEmpty)
                AdaptiveColumns(
                  minColumnWidth: 260,
                  maxColumns: 3,
                  flow: AdaptiveColumnsFlow.masonry,
                  children: [
                    for (final draft in visibleDrafts) _draftCard(context, draft),
                  ],
                ),
              if (foldableDrafts)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('evidence-drafts-expand-all'),
                    onPressed: () =>
                        setState(() => _draftsExpanded = !_draftsExpanded),
                    child: Text(
                      _draftsExpanded ? '收起' : '展开全部 ${_drafts.length} 份',
                    ),
                  ),
                ),
              if (_canSubmit)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                  child: Wrap(
                    spacing: AppMetrics.spaceMd,
                    runSpacing: AppMetrics.spaceSm,
                    children: [
                    OutlinedButton.icon(
                      key: const Key('evidence-add-text'),
                      onPressed: _locked ? null : () => _addText(),
                      icon: const Icon(Icons.notes_rounded),
                      label: const Text('添加文本'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('evidence-add-code'),
                      onPressed: _locked
                          ? null
                          : () => _addText(ContentType.code),
                      icon: const Icon(Icons.code_rounded),
                      label: const Text('添加代码'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('evidence-add-manual'),
                      onPressed: _locked
                          ? null
                          : () => _addText(ContentType.manualRecord),
                      icon: const Icon(Icons.edit_note_rounded),
                      label: const Text('手动记录'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('evidence-add-image'),
                      onPressed: _locked ? null : _addAttachment,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: Text(_preparingImages ? '图片准备中' : '添加图片'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('evidence-add-file'),
                      onPressed: _locked ? null : () => _addAttachment(file: true),
                      icon: const Icon(Icons.attach_file_rounded),
                      label: const Text('添加文件'),
                    ),
                    if (_cameraAvailable)
                      OutlinedButton.icon(
                        key: const Key('evidence-add-camera'),
                        onPressed: _locked
                            ? null
                            : () => setState(() => _cameraOpen = true),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('拍照'),
                      ),
                    ],
                  ),
                ),
              if (_cameraOpen) ...[
                const SizedBox(height: AppMetrics.spaceMd),
                PhotoCapturePanel(
                  title: _detail.mission.title,
                  onConfirmed: _confirmCameraImage,
                  onChooseFile: () {
                    setState(() => _cameraOpen = false);
                    unawaited(_addAttachment());
                  },
                  onCancel: () => setState(() => _cameraOpen = false),
                ),
              ],
              if (_imageError != null) ...[
                Text(
                  _imageError!,
                  style: TextStyle(color: context.appColors.error),
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                OutlinedButton(
                  onPressed: _prepareImages,
                  child: const Text('重试图片准备'),
                ),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: AppMetrics.spaceMd),
                  child: LinearProgressIndicator(),
                ),
              if (_canSubmit && !widget.embeddedInReport)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceLg),
                  child: FilledButton(
                    key: const Key('evidence-submit'),
                    onPressed: _busy || (_drafts.isEmpty && _pending == null)
                        ? null
                        : _submit,
                    child: Text(_pending == null ? '提交材料' : '重试本次提交'),
                  ),
                ),
              if (hasDraft)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            if (await _confirmDiscard() && mounted) {
                              setState(() => _expanded = false);
                            }
                          },
                    child: const Text('丢弃草稿'),
                  ),
                ),
            ],
            if (_isPending && !requiredEvidence)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                child: OutlinedButton(
                  key: const Key('evidence-skip'),
                  onPressed: _locked ? null : _skip,
                  child: const Text('放弃提交并结束'),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: context.appColors.error),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              OutlinedButton(
                onPressed: _busy ? null : _readLatest,
                child: const Text('读取最新记录'),
              ),
            ],
            if (hasFormal) ...[
              const SizedBox(height: AppMetrics.spaceLg),
              _formalMaterials(context),
            ],
          ],
        ),
      ),
    );
    if (!widget.protectNavigation) return content;
    return PopScope<void>(
      canPop: _allowPop || (!_busy && !hasDraft && _pending == null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: content,
    );
  }
}
