import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';

/// 渲染 `user-questions/request` 并收集 [QuestionAnswer] 的提问卡。
///
/// 纯展示组件，无 I/O；选择与自定义回答状态按 `request.eventId` 隔离。
class DevelopmentQuestionCard extends StatefulWidget {
  const DevelopmentQuestionCard({
    super.key,
    required this.request,
    required this.answering,
    required this.onSubmit,
    required this.onReject,
  });

  final UserQuestionRequest request;
  final bool answering;
  final ValueChanged<List<QuestionAnswer>> onSubmit;
  final VoidCallback onReject;

  @override
  State<DevelopmentQuestionCard> createState() =>
      _DevelopmentQuestionCardState();
}

class _DevelopmentQuestionCardState extends State<DevelopmentQuestionCard> {
  final Map<String, TextEditingController> _custom = {};
  final Map<String, Set<String>> _selected = {};

  @override
  void initState() {
    super.initState();
    _syncControllers(resetSelection: true);
  }

  @override
  void didUpdateWidget(covariant DevelopmentQuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.eventId != widget.request.eventId) {
      _syncControllers(resetSelection: true);
    } else if (oldWidget.request.questions != widget.request.questions) {
      _syncControllers(resetSelection: false);
    }
  }

  void _syncControllers({required bool resetSelection}) {
    if (resetSelection) {
      for (final controller in _custom.values) {
        controller.dispose();
      }
      _custom.clear();
      _selected.clear();
    }
    final activeIds = <String>{
      for (final question in widget.request.questions) question.id,
    };
    final staleIds = [
      for (final id in _custom.keys)
        if (!activeIds.contains(id)) id,
    ];
    for (final id in staleIds) {
      _custom.remove(id)?.dispose();
      _selected.remove(id);
    }
    for (final id in activeIds) {
      _custom.putIfAbsent(id, TextEditingController.new);
    }
  }

  @override
  void dispose() {
    for (final controller in _custom.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _toggle(UserQuestion question, String label) {
    setState(() {
      final set = _selected.putIfAbsent(question.id, () => <String>{});
      if (question.multiSelect) {
        if (!set.remove(label)) set.add(label);
      } else if (!set.remove(label)) {
        set
          ..clear()
          ..add(label);
      }
    });
  }

  void _submit() {
    final answers = <QuestionAnswer>[];
    for (final question in widget.request.questions) {
      final custom = (_custom[question.id]?.text ?? '').trim();
      if (custom.isNotEmpty) {
        answers.add(QuestionAnswer(question.id, custom: custom));
      } else {
        answers.add(
          QuestionAnswer(
            question.id,
            selected:
                _selected[question.id]?.toList(growable: false) ??
                const <String>[],
          ),
        );
      }
    }
    widget.onSubmit(answers);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Material(
      key: Key('development-question-card-${widget.request.eventId}'),
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        side: BorderSide(color: colors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final question in widget.request.questions) ...[
              _buildQuestion(context, question),
              const SizedBox(height: AppMetrics.spaceMd),
            ],
            Row(
              children: [
                FilledButton(
                  key: Key(
                    'development-question-submit-${widget.request.eventId}',
                  ),
                  onPressed: widget.answering ? null : _submit,
                  child: const Text('提交'),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                TextButton(
                  key: Key(
                    'development-question-reject-${widget.request.eventId}',
                  ),
                  onPressed: widget.answering ? null : widget.onReject,
                  child: const Text('拒绝'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuestion(BuildContext context, UserQuestion question) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final selected = _selected[question.id] ?? const <String>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (question.header != null && question.header!.trim().isNotEmpty) ...[
          Text(
            question.header!,
            style: textTheme.labelMedium?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
        ],
        Text(
          question.question,
          style: textTheme.titleSmall?.copyWith(color: colors.textPrimary),
        ),
        if (question.detail != null && question.detail!.trim().isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            question.detail!,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
        for (final option in question.options) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          _OptionRow(
            key: Key(
              'development-question-option-${question.id}-${option.label}',
            ),
            multiSelect: question.multiSelect,
            checked: selected.contains(option.label),
            label: option.label,
            description: option.description,
            onTap: widget.answering
                ? null
                : () => _toggle(question, option.label),
          ),
        ],
        const SizedBox(height: AppMetrics.spaceSm),
        TextField(
          key: Key('development-question-custom-${question.id}'),
          controller: _custom[question.id],
          enabled: !widget.answering,
          decoration: InputDecoration(
            hintText: '其他回答',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd,
              vertical: AppMetrics.spaceSm,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            ),
          ),
        ),
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.multiSelect,
    required this.checked,
    required this.label,
    required this.onTap,
    this.description,
  });

  final bool multiSelect;
  final bool checked;
  final String label;
  final String? description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final icon = multiSelect
        ? (checked
              ? Icons.check_box_rounded
              : Icons.check_box_outline_blank_rounded)
        : (checked
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceXs,
          vertical: AppMetrics.spaceXs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: AppMetrics.iconMd,
              color: checked ? colors.primary : colors.outline,
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                  if (description != null && description!.trim().isNotEmpty)
                    Text(
                      description!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
