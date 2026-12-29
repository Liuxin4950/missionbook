import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/calendar_date.dart';
import '../../../domain/entities/interaction_entities.dart';
import '../../../domain/rules/interaction_rules.dart';
import '../../widgets/app_date_picker.dart';
import '../../widgets/app_chrome.dart';

/// 普通回复与主动提示共用的选项渲染；推荐只做标记，不默认选中或提交。
class AssistantInteractionOptions extends StatelessWidget {
  const AssistantInteractionOptions({
    super.key,
    required this.options,
    required this.enabled,
    required this.onSelected,
    this.selectedIds = const {},
    this.keyFor,
  });

  final List<InteractionOption> options;
  final bool enabled;
  final ValueChanged<InteractionOption> onSelected;
  final Set<String> selectedIds;
  final Key Function(InteractionOption option)? keyFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppMetrics.spaceSm,
      runSpacing: AppMetrics.spaceXs,
      children: [
        for (final option in options)
          Builder(
            builder: (context) {
              final selected = selectedIds.contains(option.id);
              final label = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (selected) ...[
                        Icon(
                          Icons.check_rounded,
                          size: AppMetrics.iconSm,
                          color: colors.primary,
                        ),
                        const SizedBox(width: AppMetrics.spaceXs),
                      ],
                      Flexible(
                        child: Text(
                          option.label,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if (option.recommended) ...[
                        const SizedBox(width: AppMetrics.spaceXs),
                        Text(
                          '推荐',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: context.appColors.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (option.description case final description?) ...[
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              );
              final key = keyFor?.call(option) ?? ValueKey(option.id);
              final onTap = enabled ? () => onSelected(option) : null;
              return Semantics(
                button: true,
                selected: selected,
                label: [
                  option.label,
                  if (option.recommended) '推荐',
                  if (option.description != null) option.description!,
                ].join('，'),
                child: selected
                    ? FilledButton.tonal(
                        key: key,
                        onPressed: onTap,
                        child: label,
                      )
                    : OutlinedButton(key: key, onPressed: onTap, child: label),
              );
            },
          ),
      ],
    );
  }
}

/// 消息正文下方的类型化交互卡片；普通选择一次即答，多选先编辑再提交。
class AssistantInteractionCard extends StatefulWidget {
  const AssistantInteractionCard({
    super.key,
    required this.controller,
    required this.view,
  });

  final AssistantController controller;
  final AssistantInteractionView view;

  @override
  State<AssistantInteractionCard> createState() =>
      _AssistantInteractionCardState();
}

class _AssistantInteractionCardState extends State<AssistantInteractionCard> {
  bool _submitting = false;
  bool _stale = false;
  String? _message;
  InteractionAnswer? _submittedAnswer;
  final _selected = <String>{};
  DateTime? _date;
  TimeOfDay? _time;
  late final TextEditingController _duration;
  late final TextEditingController _freeText;

  InteractionRequest get _request => widget.view.request;

  @override
  void initState() {
    super.initState();
    _duration = TextEditingController();
    _freeText = TextEditingController();
    _syncRequestInputs(_request);
  }

  void _syncRequestInputs(InteractionRequest request) {
    _duration.text = request.suggestedMinutes?.toString() ?? '';
    _freeText.clear();
    _selected.clear();
    _date = null;
    _time = null;
    if (request.suggestedDate case final date?) {
      _date = DateTime.tryParse('${date}T00:00:00Z');
    }
    if (request.suggestedTime case final time?) {
      final parts = time.split(':').map(int.tryParse).toList();
      if (parts.length == 2 && parts[0] != null && parts[1] != null) {
        _time = TimeOfDay(hour: parts[0]!, minute: parts[1]!);
      }
    }
  }

  @override
  void didUpdateWidget(covariant AssistantInteractionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldRequest = oldWidget.view.request;
    final request = _request;
    if (oldRequest.id == request.id && oldRequest.version == request.version) {
      return;
    }
    _syncRequestInputs(request);
    _submitting = false;
    _stale = false;
    _message = null;
    _submittedAnswer = null;
  }

  @override
  void dispose() {
    _duration.dispose();
    _freeText.dispose();
    super.dispose();
  }

  Future<void> _submit(InteractionAnswer answer) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _message = null;
    });
    final result = await widget.controller.submitInteraction(answer);
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _message = result.message;
      if (result.status == InteractionResultStatus.stale) _stale = true;
      if (result.isSuccess) _submittedAnswer = answer;
    });
  }

  Future<void> _submitOption(InteractionOption option) => _submit(
    InteractionAnswer(
      requestId: _request.id,
      version: _request.version,
      optionIds: [option.id],
    ),
  );

  Future<void> _submitMulti() async {
    if (_selected.isEmpty) return;
    final ordered = [
      for (final option in _request.options)
        if (_selected.contains(option.id)) option.id,
    ];
    await _submit(
      InteractionAnswer(
        requestId: _request.id,
        version: _request.version,
        optionIds: ordered,
      ),
    );
  }

  Future<void> _submitDate() async {
    final date = _date;
    final time = _time;
    if (date == null || time == null) return;
    await _submit(
      InteractionAnswer(
        requestId: _request.id,
        version: _request.version,
        input: InteractionDateInput(
          date: calendarDate(date),
          time:
              '${time.hour.toString().padLeft(2, '0')}:'
              '${time.minute.toString().padLeft(2, '0')}',
          timeZone: _request.timeZone,
        ),
      ),
    );
  }

  Future<void> _submitDuration() async {
    final minutes = int.tryParse(_duration.text.trim());
    if (minutes == null) {
      setState(() => _message = '请填写整数分钟数');
      return;
    }
    await _submit(
      InteractionAnswer(
        requestId: _request.id,
        version: _request.version,
        input: InteractionDurationInput(minutes),
      ),
    );
  }

  Future<void> _submitFreeText() async {
    final text = _freeText.text.trim();
    if (text.isEmpty) {
      setState(() => _message = '请输入回答内容');
      return;
    }
    await _submit(
      InteractionAnswer(
        requestId: _request.id,
        version: _request.version,
        input: InteractionTextInput(text),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showAppDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      currentDate: DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      title: '选择日期',
    );
    if (!mounted || picked == null) return;
    setState(() => _date = DateTime.utc(picked.year, picked.month, picked.day));
  }

  Future<void> _pickTime() async {
    final picked = await showAppTimePicker(
      context: context,
      initialTime: _time ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (!mounted || picked == null) return;
    setState(() => _time = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final view = widget.view;
    final request = view.request;
    final submittedAnswer = _submittedAnswer;
    final answer =
        view.answer ??
        (submittedAnswer?.requestId == request.id &&
                submittedAnswer?.version == request.version
            ? submittedAnswer
            : null);
    final answered = view.state == InteractionState.answered || answer != null;
    if (answered && answer != null) {
      return _shell(
        context,
        key: ValueKey('interaction-card-${request.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: AppMetrics.iconMd,
                  color: context.appColors.primary,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    '已回答：${formatInteractionAnswerValue(request, answer)}',
                    key: ValueKey('interaction-answered-${request.id}'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            if (view.resultMessage case final resultMessage?)
              Padding(
                padding: const EdgeInsets.only(
                  left: AppMetrics.iconMd + AppMetrics.spaceSm,
                  top: AppMetrics.spaceXs,
                ),
                child: Text(
                  resultMessage,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    final disabled = view.state != InteractionState.open || _stale;
    if (disabled) {
      return _shell(
        context,
        key: ValueKey('interaction-card-${request.id}'),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.history_rounded,
              size: AppMetrics.iconMd,
              color: context.appColors.textSecondary,
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(request.question, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    _message ?? '该问题已过期，可在输入框重新提问或重新规划',
                    key: ValueKey('interaction-stale-${request.id}'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final enabled = !_submitting;
    final children = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.question_answer_outlined,
            size: AppMetrics.iconMd,
            color: context.appColors.primary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              request.question,
              key: ValueKey('interaction-question-${request.id}'),
              style: theme.textTheme.titleSmall,
            ),
          ),
        ],
      ),
      if (request.proposal?.summary case final summary?)
        Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
          child: Text(
            summary,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
      const SizedBox(height: AppMetrics.spaceSm),
      ..._body(context, request, enabled),
      if (request.recommendedOptionId case final recommended?)
        if (request.optionById(recommended) case final option?)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Text(
              '推荐选项：${option.label}（需要你确认）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ),
      if (request.allowFreeText)
        Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('interaction-free-${request.id}'),
                  controller: _freeText,
                  enabled: enabled,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '自由输入回答',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              OutlinedButton(
                key: ValueKey('interaction-free-submit-${request.id}'),
                onPressed: enabled ? _submitFreeText : null,
                child: const Text('发送'),
              ),
            ],
          ),
        ),
      if (_message case final message?)
        Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
          child: Text(
            message,
            key: ValueKey('interaction-message-${request.id}'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: _stale
                  ? context.appColors.error
                  : context.appColors.textSecondary,
            ),
          ),
        ),
      if (_submitting)
        const Padding(
          padding: EdgeInsets.only(top: AppMetrics.spaceSm),
          child: LinearProgressIndicator(minHeight: 2),
        ),
    ];
    return _shell(
      context,
      key: ValueKey('interaction-card-${request.id}'),
      border: context.appColors.primary.withValues(alpha: .3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    InteractionRequest request,
    bool enabled,
  ) {
    final theme = Theme.of(context);
    switch (request.kind) {
      case InteractionKind.singleChoice:
      case InteractionKind.quickReplies:
      case InteractionKind.confirm:
      case InteractionKind.scheduleProposal:
        return [
          AssistantInteractionOptions(
            options: request.options,
            enabled: enabled,
            keyFor: (option) =>
                ValueKey('interaction-option-${request.id}-${option.id}'),
            onSelected: (option) => _submitOption(option),
          ),
        ];
      case InteractionKind.multiChoice:
        return [
          AssistantInteractionOptions(
            options: request.options,
            enabled: enabled,
            selectedIds: _selected,
            keyFor: (option) =>
                ValueKey('interaction-option-${request.id}-${option.id}'),
            onSelected: (option) => setState(() {
              if (!_selected.remove(option.id)) _selected.add(option.id);
            }),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              key: ValueKey('interaction-submit-${request.id}'),
              onPressed: enabled && _selected.isNotEmpty ? _submitMulti : null,
              child: Text('提交（${_selected.length}）'),
            ),
          ),
        ];
      case InteractionKind.dateTime:
        final dateLabel = _date == null ? '选择日期' : calendarDate(_date!);
        final timeLabel = _time == null
            ? '选择时间'
            : '${_time!.hour.toString().padLeft(2, '0')}:'
                  '${_time!.minute.toString().padLeft(2, '0')}';
        final zone = request.timeZone;
        final local = _date != null && _time != null
            ? tz.TZDateTime(
                tz.getLocation(zone),
                _date!.year,
                _date!.month,
                _date!.day,
                _time!.hour,
                _time!.minute,
              )
            : null;
        return [
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: ValueKey('interaction-date-${request.id}'),
                onPressed: enabled ? _pickDate : null,
                icon: const Icon(
                  Icons.calendar_today_outlined,
                  size: AppMetrics.iconSm,
                ),
                label: Text(dateLabel),
              ),
              OutlinedButton.icon(
                key: ValueKey('interaction-time-${request.id}'),
                onPressed: enabled ? _pickTime : null,
                icon: const Icon(
                  Icons.schedule_outlined,
                  size: AppMetrics.iconSm,
                ),
                label: Text(timeLabel),
              ),
              Text(zone, style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            local == null ? '请选择日期与时间（$zone）' : '$dateLabel $timeLabel（$zone）',
            key: ValueKey('interaction-datetime-preview-${request.id}'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              key: ValueKey('interaction-submit-${request.id}'),
              onPressed: enabled && _date != null && _time != null
                  ? _submitDate
                  : null,
              child: const Text('提交时间'),
            ),
          ),
        ];
      case InteractionKind.duration:
        return [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('interaction-duration-${request.id}'),
                  controller: _duration,
                  enabled: enabled,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    hintText: request.suggestedMinutes?.toString() ?? '30',
                    suffixText: '分钟',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              FilledButton(
                key: ValueKey('interaction-submit-${request.id}'),
                onPressed: enabled ? _submitDuration : null,
                child: const Text('提交'),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '可填 ${request.minMinutes}–${request.maxMinutes} 分钟',
            style: theme.textTheme.bodySmall,
          ),
        ];
    }
  }

  Widget _shell(
    BuildContext context, {
    required Key key,
    required Widget child,
    Color? border,
  }) => AppSectionCard(
    key: key,
    padding: const EdgeInsets.all(AppMetrics.spaceLg),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
      side: BorderSide(color: border ?? context.appColors.hairline),
    ),
    child: child,
  );
}
