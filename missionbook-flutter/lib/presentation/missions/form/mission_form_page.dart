import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../../application/missions/mission_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/adaptive_columns.dart';
import 'mission_schedule_fields.dart';
import 'mission_evidence_fields.dart';
import 'mission_ownership_field.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../widgets/app_expansion.dart';

class MissionFormPage extends StatefulWidget {
  const MissionFormPage({
    super.key,
    required this.missionService,
    this.initialScheduledDate,
    this.initialTimePolicy,
    this.clock = DateTime.now,
  }) : original = null,
       retrySource = null,
       initialGoal = null,
       initialNode = null;

  const MissionFormPage.forGoal({
    super.key,
    required this.missionService,
    required Goal goal,
    GoalNode? node,
    this.clock = DateTime.now,
  }) : initialGoal = goal,
       initialNode = node,
       original = null,
       retrySource = null,
       initialScheduledDate = null,
       initialTimePolicy = null;

  const MissionFormPage.edit({
    super.key,
    required this.missionService,
    required MissionDetail detail,
    this.clock = DateTime.now,
  }) : original = detail,
       initialGoal = null,
       initialNode = null,
       retrySource = null,
       initialScheduledDate = null,
       initialTimePolicy = null;

  /// 来源仅用于预填新草稿；保存前不建任务，不复制旧执行事实。
  const MissionFormPage.retry({
    super.key,
    required this.missionService,
    required MissionDetail source,
    this.clock = DateTime.now,
  }) : retrySource = source,
       initialGoal = null,
       initialNode = null,
       original = null,
       initialScheduledDate = null,
       initialTimePolicy = null;

  final MissionDetail? original;
  final MissionDetail? retrySource;
  final Goal? initialGoal; // 从目标/节点“建任务”传入，只预填草稿，不会自动创建。
  final GoalNode? initialNode;

  final MissionService missionService;
  final String? initialScheduledDate;

  final TimePolicy? initialTimePolicy;

  final DateTime Function() clock;

  @override
  State<MissionFormPage> createState() {
    return _MissionFormPageState();
  }
}

class _MissionFormPageState extends State<MissionFormPage> {
  String get _timeZone =>
      widget.original?.schedule.timeZone ??
      widget.retrySource?.schedule.timeZone ??
      defaultScheduleTimeZone;
  bool get _isEditing => widget.original != null;
  bool get _isRetry => widget.retrySource != null && !_continuing;
  bool _continuing = false;
  bool _createdAny = false;

  bool _isSaving = false;
  bool _isCreated = false;
  // 防止快速返回时重复打开丢弃确认框。
  bool _isClosing = false;

  String? _errorText;
  final _formScroll = ScrollController();
  final _titleController = TextEditingController();
  final _objectiveController = TextEditingController();
  final _stepsController = TextEditingController();
  final _notesController = TextEditingController();
  bool _objectiveEdited = false; // 用户亲自改过具体目标后，不再用任务名称覆盖它。
  final _descriptionController = TextEditingController();
  final _locationController = TextEditingController();
  final _whyController = TextEditingController();
  late MissionOwnership _ownership;
  late _MissionFormSnapshot _initial;
  MissionCreation? _pendingCreation; // 保存结果未知时保留原请求，重试沿用原任务编号。
  final _durationController = TextEditingController();
  // 只保存用户填写的钟面时间；切回自选可保留草稿，但保存时不会传出。
  final _hourController = TextEditingController();
  final _minuteController = TextEditingController();
  TimePolicy _timePolicy = TimePolicy.flexible;
  VerificationPolicy _verificationPolicy = VerificationPolicy.optionalEvidence;
  final _criteriaController = TextEditingController();
  final _deadlineHourController = TextEditingController();
  final _deadlineMinuteController = TextEditingController();
  DateTime? _deadlineDate; // 只装年月日；保存时再按任务时区转为绝对时刻。

  late DateTime _scheduledDate;

  String get _dateText {
    final year = _scheduledDate.year.toString().padLeft(4, '0');
    final month = _scheduledDate.month.toString().padLeft(2, '0');
    final day = _scheduledDate.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  List<String> _planSteps() {
    final original = widget.original ?? widget.retrySource;
    // 多行步骤未编辑时保留原数组，不能因修改标题而把一个步骤拆成两条。
    if (original != null && _stepsController.text == _initial.steps) {
      return original.executionPlan.steps;
    }
    return _stepsController.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  bool get _canEdit =>
      !_isSaving && !_isCreated && !_isClosing && _pendingCreation == null;

  @override
  void initState() {
    super.initState();
    final today = tz.TZDateTime.from(widget.clock(), tz.getLocation(_timeZone));
    final year = today.year.toString().padLeft(4, '0');
    final month = today.month.toString().padLeft(2, '0');
    final day = today.day.toString().padLeft(2, '0');
    final original = widget.original;
    final initialDateText =
        original?.schedule.scheduledDate ??
        widget.initialScheduledDate ??
        '$year-$month-$day';
    validateScheduledDate(initialDateText);
    final parts = initialDateText.split('-');
    _scheduledDate = DateTime.utc(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
    final seed = original ?? widget.retrySource;
    _timePolicy =
        original?.schedule.timePolicy ??
        (widget.retrySource != null
            ? TimePolicy.flexible
            : widget.initialTimePolicy ?? TimePolicy.flexible);
    _locationController.text = seed?.mission.location ?? '';
    _ownership =
        seed?.mission.ownership ??
        MissionOwnership(
          goalId: widget.initialGoal?.id,
          goalNodeId: widget.initialNode?.id,
        );
    _descriptionController.text =
        seed?.mission.description ?? widget.initialNode?.description ?? '';
    _whyController.text = seed?.mission.why ?? widget.initialGoal?.why ?? '';
    if (seed == null && widget.initialGoal != null) {
      _titleController.text =
          widget.initialNode?.title ?? widget.initialGoal!.title;
      _objectiveController.text = _titleController.text;
    }
    if (seed != null) {
      _verificationPolicy = seed.mission.verificationPolicy;
      _criteriaController.text = seed.executionPlan.verificationCriteria ?? '';
      _titleController.text = seed.mission.title;
      _objectiveController.text = seed.executionPlan.objective;
      _stepsController.text = seed.executionPlan.steps.join('\n');
      _notesController.text = seed.executionPlan.notes ?? '';
      _durationController.text = seed.schedule.plannedDurationMinutes
          .toString();

      final start = original?.schedule.fixedStartAt;
      if (start != null) {
        final local = tz.TZDateTime.from(start, tz.getLocation(_timeZone));
        _hourController.text = local.hour.toString().padLeft(2, '0');
        _minuteController.text = local.minute.toString().padLeft(2, '0');
      }
    }
    final deadline = original?.schedule.evidenceDeadlineAt;
    if (deadline != null) {
      final local = tz.TZDateTime.from(deadline, tz.getLocation(_timeZone));
      _deadlineDate = DateTime.utc(local.year, local.month, local.day);
      _deadlineHourController.text = local.hour.toString().padLeft(2, '0');
      _deadlineMinuteController.text = local.minute.toString().padLeft(2, '0');
    } else if (_verificationPolicy == VerificationPolicy.requiredEvidence) {
      _setDefaultEvidenceDeadline();
    }
    _initial = _snapshot();
    _titleController.addListener(() {
      if (!_isEditing && !_isRetry && !_objectiveEdited) {
        _objectiveController.text = _titleController.text;
      }
    }); // 新任务的默认具体目标跟随名称；监听只整理草稿，不会保存任务。
  }

  /// 默认给到排期日结束；这里只填写可见草稿，用户仍可改日期和钟面时间。
  void _setDefaultEvidenceDeadline() {
    _deadlineDate = DateTime.utc(
      _scheduledDate.year,
      _scheduledDate.month,
      _scheduledDate.day + 1,
    );
    _deadlineHourController.text = '00';
    _deadlineMinuteController.text = '00';
  }

  @override
  void dispose() {
    // 关闭确认框不会销毁创建页，也不会执行这里。
    _formScroll.dispose();
    _titleController.dispose();
    _objectiveController.dispose();
    _stepsController.dispose();
    _notesController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    _whyController.dispose();
    _durationController.dispose();
    _hourController.dispose();
    _minuteController.dispose();
    _criteriaController.dispose();
    _deadlineHourController.dispose();
    _deadlineMinuteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving || _isCreated || _isClosing) return;
    FocusScope.of(context).unfocus();
    final title = _titleController.text.trim();
    final date = _dateText;
    final minutes = int.tryParse(_durationController.text.trim());
    if (minutes == null || minutes <= 0) {
      setState(() {
        _errorText = '计划时长必须是大于 0 的整数分钟';
      });
      return;
    }
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    try {
      DateTime? fixedStartAt;
      if (_timePolicy == TimePolicy.fixed) {
        final hour = int.tryParse(_hourController.text);
        final minute = int.tryParse(_minuteController.text);
        if (hour == null ||
            minute == null ||
            hour < 0 ||
            hour > 23 ||
            minute < 0 ||
            minute > 59) {
          throw ArgumentError('请填写有效的开始时间：小时 00–23，分钟 00–59');
        }
        // 用户提供日期、时和分；TZDateTime 按排期时区解释，不能用设备本地 DateTime。
        final localStart = tz.TZDateTime(
          tz.getLocation(_timeZone),
          _scheduledDate.year,
          _scheduledDate.month,
          _scheduledDate.day,
          hour,
          minute,
        );
        // 夏令时跳过的钟面时间可能被库顺延；不让用户输入被静默改写。
        if (localStart.year != _scheduledDate.year ||
            localStart.month != _scheduledDate.month ||
            localStart.day != _scheduledDate.day ||
            localStart.hour != hour ||
            localStart.minute != minute) {
          throw ArgumentError('所选开始时间在排期时区不存在，请重新填写');
        }
        fixedStartAt = localStart.toUtc();
        final oldStart = widget.original?.schedule.fixedStartAt;
        if (oldStart != null && _dateText == _initial.dateText) {
          final oldLocal = tz.TZDateTime.from(
            oldStart,
            tz.getLocation(_timeZone),
          );
          if (oldLocal.hour == hour && oldLocal.minute == minute) {
            fixedStartAt = oldStart;
          }
        }
      }
      final evidenceDeadlineAt = _readEvidenceDeadline();
      final criteria = _criteriaController.text.trim();
      if (_verificationPolicy == VerificationPolicy.requiredEvidence &&
          criteria.isEmpty) {
        throw ArgumentError('请填写需要提交什么材料，便于之后核对');
      }
      // 切换策略保留页面草稿，但不把当前策略不适用的值写入任务。
      final verificationCriteria =
          _verificationPolicy == VerificationPolicy.selfReport ||
              criteria.isEmpty
          ? null
          : criteria;
      final original = widget.original;
      if (original == null) {
        _pendingCreation ??= widget.missionService.prepareCreation(
          title: title,
          scheduledDate: date,
          timeZone: _timeZone,
          plannedDurationMinutes: minutes,
          timePolicy: _timePolicy,
          fixedStartAt: fixedStartAt,
          retrySource: _isRetry ? widget.retrySource : null,
          objective: _objectiveController.text.trim().isEmpty
              ? null
              : _objectiveController.text,
          steps: _planSteps(),
          notes: _notesController.text,
          ownership: _ownership,
          description: _descriptionController.text,
          location: _locationController.text,
          why: _whyController.text,
          verificationPolicy: _verificationPolicy,
          verificationCriteria: verificationCriteria,
          evidenceDeadlineAt: evidenceDeadlineAt,
        );
        await widget.missionService.createPrepared(_pendingCreation!);
      } else {
        await widget.missionService.edit(
          original: original,
          input: _buildEditInput(
            fixedStartAt: fixedStartAt,
            evidenceDeadlineAt: evidenceDeadlineAt,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _isCreated = true;
      });
      if (_isEditing) {
        Navigator.of(context).pop(true);
      } else {
        await _afterCreation();
      }
    } on MissionEditConflict catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = error.message;
      });
    } on ArgumentError catch (error) {
      if (!mounted) return;
      setState(() {
        _pendingCreation = null; // 明确的业务拒绝没有写入，可以修改归属或其他输入后重新保存。
        _errorText = error.message.toString();
      });
    } catch (error, stackTrace) {
      debugPrint('保存任务失败：$error\n$stackTrace');
      if (!mounted) return;
      setState(() {
        _errorText = '保存失败，输入已保留，请重试';
      });
    } finally {
      // 成功或失败都解除等待状态；页面已销毁时不能再调用 setState。
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _checkCreation() async {
    final request = _pendingCreation;
    if (request == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final saved = await widget.missionService.findDetailAndReconcile(
        missionId: request.mission.id,
      );
      if (!mounted) return;
      if (saved != null) {
        setState(() => _isCreated = true);
        await _afterCreation();
      } else {
        setState(() {
          _pendingCreation = null;
          _errorText = '尚未保存，可继续修改后创建';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _errorText = '暂时无法确认，请保留当前请求，稍后重试或检查保存结果');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// 只有事务确认成功才询问；继续新建会换成全新请求，避免重复沿用幂等编号。
  Future<void> _afterCreation() async {
    _createdAny = true;
    final again = await AppConfirmDialog.show(
      context: context,
      title: '任务已创建',
      message: '要继续新建任务吗？当前任务已经保存。',
      cancelText: '返回原页面',
      confirmText: '继续新建',
    );
    if (!mounted) return;
    if (!again) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _continuing = true;
      _pendingCreation = null;
      _isCreated = false;
      _objectiveEdited = false;
      _titleController.clear();
      _objectiveController.clear();
      _stepsController.clear();
      _notesController.clear();
      _descriptionController.clear();
      _locationController.clear();
      _whyController.clear();
      _durationController.clear();
      _hourController.clear();
      _minuteController.clear();
      _criteriaController.clear();
      _deadlineHourController.clear();
      _deadlineMinuteController.clear();
      _timePolicy = TimePolicy.flexible;
      _verificationPolicy = VerificationPolicy.optionalEvidence;
      _deadlineDate = null;
      _errorText = null;
      // 保留正在安排的日期与归属，作为新草稿初值并重置快照。
      _initial = _snapshot();
    });
    if (_formScroll.hasClients) _formScroll.jumpTo(0);
  }

  /// 将用户选中的截止日期、时分按排期时区解释；非强制策略不带出旧草稿。
  DateTime? _readEvidenceDeadline() {
    if (_verificationPolicy != VerificationPolicy.requiredEvidence) return null;
    final date = _deadlineDate;
    final hour = int.tryParse(_deadlineHourController.text);
    final minute = int.tryParse(_deadlineMinuteController.text);
    if (date == null) throw ArgumentError('请选择材料提交截止日期');
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      throw ArgumentError('请填写有效的截止时间：小时 00–23，分钟 00–59');
    }
    final local = tz.TZDateTime(
      tz.getLocation(_timeZone),
      date.year,
      date.month,
      date.day,
      hour,
      minute,
    );
    // 夏令时不存在的钟面时间不能被静默顺延。
    if (local.year != date.year ||
        local.month != date.month ||
        local.day != date.day ||
        local.hour != hour ||
        local.minute != minute) {
      throw ArgumentError('所选截止时间在任务时区不存在，请重新填写');
    }
    final oldDeadline = widget.original?.schedule.evidenceDeadlineAt;
    if (oldDeadline != null &&
        _deadlineDate == _initial.deadlineDate &&
        _deadlineHourController.text == _initial.deadlineHour &&
        _deadlineMinuteController.text == _initial.deadlineMinute) {
      return oldDeadline; // 未改截止时保留原秒/毫秒，避免无意新增排期版本。
    }
    return local.toUtc();
  }

  /// 依据当前草稿与原始快照构造三态编辑请求；未变化的可空字段用 KeepValue，避免无谓写入。
  MissionEditInput _buildEditInput({
    required DateTime? fixedStartAt,
    required DateTime? evidenceDeadlineAt,
  }) {
    final policyChanged = _verificationPolicy != _initial.verificationPolicy;
    final deadlineChanged =
        _deadlineDate != _initial.deadlineDate ||
        _deadlineHourController.text != _initial.deadlineHour ||
        _deadlineMinuteController.text != _initial.deadlineMinute;
    // 策略与截止都未变时保留原策略与截止；否则按三态写入本次草稿。
    final VerificationPolicy? policy =
        !policyChanged && !deadlineChanged ? null : _verificationPolicy;
    final EditValue<DateTime> deadlineValue = policy == null
        ? const KeepValue<DateTime>()
        : _verificationPolicy == VerificationPolicy.requiredEvidence
        ? SetValue<DateTime>(evidenceDeadlineAt!)
        : const ClearValue<DateTime>();
    final EditValue<String> criteriaValue = _verificationPolicy ==
            VerificationPolicy.selfReport
        ? const ClearValue<String>()
        : _textEditValue(_criteriaController.text, _initial.criteria);
    final contentChanged =
        _stepsController.text != _initial.steps ||
        _notesController.text != _initial.notes;
    return MissionEditInput(
      title: _titleController.text.trim(),
      objective: _objectiveController.text,
      scheduledDate: _dateText,
      plannedDurationMinutes: int.parse(_durationController.text.trim()),
      timePolicy: _timePolicy,
      fixedStartAt: _timePolicy == TimePolicy.fixed ? fixedStartAt : null,
      content: contentChanged
          ? ExecutionPlanContent(
              steps: _planSteps(),
              notes: _notesController.text.trim().isEmpty
                  ? null
                  : _notesController.text.trim(),
            )
          : null,
      verificationPolicy: policy,
      verificationCriteria: criteriaValue,
      ownership: _ownership == _initial.ownership
          ? const KeepValue<MissionOwnership>()
          : SetValue<MissionOwnership>(_ownership),
      description: _textEditValue(
        _descriptionController.text,
        _initial.description,
      ),
      location: _textEditValue(_locationController.text, _initial.location),
      why: _textEditValue(_whyController.text, _initial.why),
      evidenceDeadlineAt: deadlineValue,
    );
  }

  EditValue<String> _textEditValue(String current, String initial) {
    if (current == initial) return const KeepValue<String>();
    if (current.trim().isEmpty) return const ClearValue<String>();
    return SetValue<String>(current);
  }

  /// 采集当前草稿为一份快照，用于与原始快照比较是否有未保存改动。
  _MissionFormSnapshot _snapshot() => _MissionFormSnapshot([
    _titleController.text,
    _objectiveController.text,
    _stepsController.text,
    _notesController.text,
    _descriptionController.text,
    _locationController.text,
    _whyController.text,
    _durationController.text,
    _dateText,
    _timePolicy,
    _hourController.text,
    _minuteController.text,
    _verificationPolicy,
    _criteriaController.text,
    _deadlineDate,
    _deadlineHourController.text,
    _deadlineMinuteController.text,
    _ownership,
  ]);

  bool get _hasChanges => _pendingCreation != null || _snapshot() != _initial;

  // 与顶部返回、系统返回共用同一套未保存确认，不允许绕过。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    DetailPaneScope.maybeOf(
      context,
    )?.registerTopGuard(_mayLeave, route: ModalRoute.of(context));
  }

  // 只回答“现在能不能离开”：不负责关闭，由调用方决定怎么离开。
  Future<bool> _mayLeave() async {
    if (_isSaving || _isClosing) return false;
    if (_isCreated || !_hasChanges) return true;
    FocusScope.of(context).unfocus();
    return _confirmDiscard();
  }

  // 未保存输入的丢弃确认；await 等待用户选择：明确放弃返回 true，其余 false。
  Future<bool> _confirmDiscard() async {
    _isClosing = true;
    try {
      return await AppConfirmDialog.show(
        context: context,
        title: _isEditing ? '放弃本次修改？' : '放弃本次填写？',
        message: _pendingCreation != null
            ? '这次保存结果尚未确认，任务可能已经保存。建议先检查保存结果；现在离开会丢弃当前页面输入。'
            : _isEditing
            ? '返回后，本次修改不会保存，原任务保持不变。'
            : '返回后，已填写的内容不会保存。',
        cancelText: '继续填写',
        confirmText: _isEditing ? '放弃修改' : '放弃填写',
      );
    } finally {
      // 无论用户怎样关闭确认框，都允许后续再次处理返回。
      _isClosing = false;
    }
  }

  Future<void> _requestClose() async {
    // 保存期间不离开，确认框已打开时也不重复弹框。
    if (_isSaving || _isClosing) return;
    if (_isCreated) {
      Navigator.of(context).pop(_createdAny ? true : null);
      return;
    }
    FocusScope.of(context).unfocus();
    // 日期默认就有内容，因此与初始值比较；只修改或清空日期也需要确认丢弃。
    if (_hasChanges) {
      final discard = await _confirmDiscard();
      if (!mounted || discard != true) return;
    }

    if (!mounted) return;

    Navigator.of(context).pop(_createdAny ? true : null);
  }

  Widget _field(
    Key key,
    String label,
    TextEditingController controller,
    String hint, {
    int minLines = 1,
    int maxLines = 5,
    bool emphasized = false,
    ValueChanged<String>? onChanged,
  }) => MissionInputLabel(
    label: label,
    child: TextField(
      key: key,
      controller: controller,
      enabled: _canEdit,
      minLines: minLines,
      maxLines: maxLines,
      onChanged: onChanged,
      style: emphasized ? Theme.of(context).textTheme.bodyLarge : null,
      decoration: missionInputDecoration(context, hint: hint),
    ),
  );

  @override
  Widget build(BuildContext context) {
    String createButtonLabel = _isEditing ? '保存修改' : '创建任务';
    if (_isCreated) {
      createButtonLabel = _isEditing ? '已保存' : '已创建';
    } else if (_isSaving) {
      createButtonLabel = _isEditing ? '正在保存…' : '正在创建…';
    }
    final colors = Theme.of(context).colorScheme;
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _requestClose();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _requestClose,
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        },
        child: Scaffold(
          appBar: AppTopBar(
            maxContentWidth: AppLayout.formMaxWidth,
            title: _isEditing ? '编辑任务' : (_isRetry ? '再次尝试' : '新建任务'),
            // 公共组件只负责点击分发，丢弃确认仍使用本页原来的方法。
            onBack: _requestClose,
            canGoBack: !_isSaving,
          ),
          body: SafeArea(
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
                  controller: _formScroll,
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
                            Text(
                              '任务安排',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceXl),
                            MissionOwnershipField(
                              service: widget.missionService,
                              value: _ownership,
                              enabled: _canEdit,
                              onChanged: (value) => setState(() {
                                _ownership = value;
                                _errorText = null;
                              }),
                            ),
                            MissionInputLabel(
                              label: '任务名称',
                              child: SizedBox(
                                height: missionInputHeight(context),
                                child: TextField(
                                  key: const ValueKey('mission-title'),
                                  expands: true,
                                  minLines: null,
                                  maxLines: null,
                                  textAlignVertical: TextAlignVertical.center,
                                  keyboardType: TextInputType.text,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.singleLineFormatter,
                                  ],
                                  controller: _titleController,
                                  enabled: _canEdit,
                                  style: Theme.of(context).textTheme.bodyLarge,
                                  textInputAction: TextInputAction.next,
                                  decoration: missionInputDecoration(
                                    context,
                                    hint: '例如：阅读 Flutter',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: AppMetrics.sectionGap),
                            MissionInputLabel(
                              label: '地点（可选）',
                              child: TextField(
                                key: const Key('mission-location'),
                                controller: _locationController,
                                enabled: _canEdit,
                                decoration: missionInputDecoration(
                                  context,
                                  hint: '例如：二教 A203、图书馆',
                                ),
                              ),
                            ),
                            const SizedBox(height: AppMetrics.spaceXl),
                            MissionScheduleFields(
                              selectedDate: _scheduledDate,
                              dateText: _dateText,
                              timePolicy: _timePolicy,
                              timeZone: _timeZone,
                              durationController: _durationController,
                              hourController: _hourController,
                              minuteController: _minuteController,
                              enabled: _canEdit,
                              onDateChanged: (date) => setState(() {
                                final changed = date != _scheduledDate;
                                _scheduledDate = date;
                                if (changed &&
                                    _verificationPolicy ==
                                        VerificationPolicy.requiredEvidence) {
                                  _setDefaultEvidenceDeadline();
                                }
                                _errorText = null;
                              }),
                              onTimePolicyChanged: (policy) => setState(() {
                                _timePolicy = policy;
                                _errorText = null;
                              }),
                            ),
                          ],
                        ),
                      ),
                      AppSectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '完成与记录',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceXl),
                            MissionEvidenceFields(
                              policy: _verificationPolicy,
                              criteriaController: _criteriaController,
                              deadlineDate: _deadlineDate,
                              suggestedDate: _scheduledDate,
                              hourController: _deadlineHourController,
                              minuteController: _deadlineMinuteController,
                              timeZone: _timeZone,
                              enabled: _canEdit,
                              onPolicyChanged: (policy) => setState(() {
                                _verificationPolicy = policy;
                                if (policy ==
                                        VerificationPolicy.requiredEvidence &&
                                    _deadlineDate == null) {
                                  _setDefaultEvidenceDeadline();
                                }
                                _errorText = null;
                              }),
                              onDateChanged: (date) => setState(() {
                                _deadlineDate = DateTime.utc(
                                  date.year,
                                  date.month,
                                  date.day,
                                );
                                _errorText = null;
                              }),
                            ),
                            const SizedBox(height: AppMetrics.spaceMd),
                            const Divider(height: 1),
                            AppExpansionTile(
                              key: const Key('mission-plan-toggle'),
                              title: Text(
                                '详细方案（选填）',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              initiallyExpanded: _isEditing || _isRetry,
                              childrenPadding: const EdgeInsets.only(
                                top: AppMetrics.spaceMd,
                              ),
                              expandedCrossAxisAlignment:
                                  CrossAxisAlignment.stretch,
                              children: [
                                if (widget.retrySource != null)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      bottom: AppMetrics.spaceLg,
                                    ),
                                    child: Text(
                                      '来自任务：${widget.retrySource!.mission.title}\n保存后创建新的尝试，原记录保持不变。',
                                    ),
                                  ),
                                _field(
                                  const Key('mission-objective'),
                                  '具体目标',
                                  _objectiveController,
                                  '默认使用任务名称，可以单独修改',
                                  maxLines: 4,
                                  emphasized: true,
                                  onChanged: (_) => _objectiveEdited = true,
                                ),
                                const SizedBox(height: AppMetrics.spaceXl),
                                _field(
                                  const Key('mission-steps'),
                                  '执行步骤',
                                  _stepsController,
                                  '每行一步，可留空',
                                  minLines: 2,
                                  maxLines: 8,
                                ),
                                const SizedBox(height: AppMetrics.spaceXl),
                                _field(
                                  const Key('mission-notes'),
                                  '方案备注',
                                  _notesController,
                                  '补充执行时需要注意的事项',
                                ),
                                const SizedBox(height: AppMetrics.spaceXl),
                                _field(
                                  const Key('mission-description'),
                                  '任务说明',
                                  _descriptionController,
                                  '补充本次行动的范围',
                                  emphasized: true,
                                ),
                                const SizedBox(height: AppMetrics.spaceXl),
                                _field(
                                  const Key('mission-why'),
                                  '为什么做',
                                  _whyController,
                                  '这次行动对你有什么意义',
                                  emphasized: true,
                                ),
                                const SizedBox(height: AppMetrics.sectionGap),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: PageFooterBar(
              maxContentWidth: AppLayout.formMaxWidth,
              topPadding: 12,
              bottomPadding: 16 + MediaQuery.viewInsetsOf(context).bottom,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_errorText != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _errorText!,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: colors.error),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                  ],
                  if (_pendingCreation != null && !_isCreated)
                    TextButton(
                      onPressed: _isSaving ? null : _checkCreation,
                      child: const Text('检查保存结果'),
                    ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppMetrics.touchTargetMin,
                      ),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceXl,
                        vertical: AppMetrics.spaceMd,
                      ),
                      textStyle: Theme.of(context).textTheme.labelLarge,
                    ),
                    onPressed: (!_isSaving && !_isCreated && !_isClosing)
                        ? _save
                        : null,
                    child: Text(createButtonLabel),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MissionFormSnapshot {
  const _MissionFormSnapshot(this.values);

  final List<Object?> values;

  String get title => values[0] as String;
  String get objective => values[1] as String;
  String get steps => values[2] as String;
  String get notes => values[3] as String;
  String get description => values[4] as String;
  String get location => values[5] as String;
  String get why => values[6] as String;
  String get duration => values[7] as String;
  String get dateText => values[8] as String;
  TimePolicy get timePolicy => values[9] as TimePolicy;
  String get hour => values[10] as String;
  String get minute => values[11] as String;
  VerificationPolicy get verificationPolicy =>
      values[12] as VerificationPolicy;
  String get criteria => values[13] as String;
  DateTime? get deadlineDate => values[14] as DateTime?;
  String get deadlineHour => values[15] as String;
  String get deadlineMinute => values[16] as String;
  MissionOwnership get ownership => values[17] as MissionOwnership;

  @override
  bool operator ==(Object other) =>
      other is _MissionFormSnapshot && listEquals(values, other.values);

  @override
  int get hashCode => Object.hashAll(values);
}
