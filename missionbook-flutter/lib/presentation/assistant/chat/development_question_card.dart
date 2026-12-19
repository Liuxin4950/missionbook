import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_common_widgets.dart';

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
  final Map<String, FocusNode> _customFocus = {};
  final Map<String, Set<String>> _selected = {};
  final _cardFocus = FocusNode();
  final _optionKeys = <int, GlobalKey>{};
  int _highlightedIndex = -1;

  List<({UserQuestion question, String label})> get _flatOptions => [
    for (final question in widget.request.questions)
      for (final option in question.options)
        (question: question, label: option.label),
  ];

  bool get _typingInCustomField =>
      _customFocus.values.any((node) => node.hasFocus);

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
      for (final node in _customFocus.values) {
        node.dispose();
      }
      _custom.clear();
      _customFocus.clear();
      _selected.clear();
      _optionKeys.clear();
      _highlightedIndex = -1;
    }
    final activeIds = <String>{
      for (final question in widget.request.questions) question.id,
    };
    for (final id in [
      for (final id in _custom.keys)
        if (!activeIds.contains(id)) id,
    ]) {
      _custom.remove(id)?.dispose();
      _customFocus.remove(id)?.dispose();
      _selected.remove(id);
    }
    for (final id in activeIds) {
      _custom.putIfAbsent(id, TextEditingController.new);
      _customFocus.putIfAbsent(id, FocusNode.new);
    }
  }

  @override
  void dispose() {
    _cardFocus.dispose();
    for (final controller in _custom.values) {
      controller.dispose();
    }
    for (final node in _customFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _moveHighlight(int delta) {
    final total = _flatOptions.length;
    if (total == 0) return;
    setState(() {
      if (_highlightedIndex < 0) {
        _highlightedIndex = delta > 0 ? 0 : total - 1;
      } else {
        _highlightedIndex = (_highlightedIndex + delta + total) % total;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _optionKeys[_highlightedIndex]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (widget.answering || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final control = keyboard.isControlPressed || keyboard.isMetaPressed;
    final typingCustom = _typingInCustomField;

    if (key == LogicalKeyboardKey.escape) {
      widget.onReject();
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        control) {
      _submit();
      return KeyEventResult.handled;
    }
    if (typingCustom) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.space ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _highlightedIndex >= 0 &&
        _highlightedIndex < _flatOptions.length) {
      final entry = _flatOptions[_highlightedIndex];
      _toggle(entry.question, entry.label);
      return KeyEventResult.handled;
    }
    final digits = <LogicalKeyboardKey, int>{
      LogicalKeyboardKey.digit1: 0,
      LogicalKeyboardKey.digit2: 1,
      LogicalKeyboardKey.digit3: 2,
      LogicalKeyboardKey.digit4: 3,
      LogicalKeyboardKey.digit5: 4,
      LogicalKeyboardKey.digit6: 5,
      LogicalKeyboardKey.digit7: 6,
      LogicalKeyboardKey.digit8: 7,
      LogicalKeyboardKey.digit9: 8,
    };
    final quickIndex = digits[key];
    if (quickIndex != null && quickIndex < _flatOptions.length) {
      final entry = _flatOptions[quickIndex];
      setState(() => _highlightedIndex = quickIndex);
      _toggle(entry.question, entry.label);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _toggle(UserQuestion question, String label) {
    setState(() {
      final set = _selected.putIfAbsent(question.id, () => <String>{});
      if (set.remove(label)) return;
      if (!question.multiSelect) set.clear();
      set.add(label);
    });
  }

  void _submit() {
    final answers = <QuestionAnswer>[];
    for (final question in widget.request.questions) {
      final custom = (_custom[question.id]?.text ?? '').trim();
      answers.add(
        custom.isNotEmpty
            ? QuestionAnswer(question.id, custom: custom)
            : QuestionAnswer(
                question.id,
                selected:
                    _selected[question.id]?.toList(growable: false) ??
                    const <String>[],
              ),
      );
    }
    widget.onSubmit(answers);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final eventId = widget.request.eventId;
    var optionOffset = 0;
    return Focus(
      focusNode: _cardFocus,
      onKeyEvent: _handleKeyEvent,
      child: Material(
        key: Key('development-question-card-$eventId'),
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
                _buildQuestion(context, question, optionOffset),
                Builder(
                  builder: (_) {
                    optionOffset += question.options.length;
                    return const SizedBox(height: AppMetrics.spaceMd);
                  },
                ),
              ],
              Row(
                children: [
                  FilledButton(
                    key: Key('development-question-submit-$eventId'),
                    onPressed: widget.answering ? null : _submit,
                    child: const Text('提交'),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  TextButton(
                    key: Key('development-question-reject-$eventId'),
                    onPressed: widget.answering ? null : widget.onReject,
                    child: const Text('拒绝'),
                  ),
                  const Spacer(),
                  if (_flatOptions.isNotEmpty)
                    Flexible(
                      child: Text(
                        '↑↓ 移动 · Enter/1-9 选择 · Ctrl+Enter 提交',
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuestion(
    BuildContext context,
    UserQuestion question,
    int startIndex,
  ) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final selected = _selected[question.id] ?? const <String>{};
    final header = question.header?.trim();
    final detail = question.detail?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null && header.isNotEmpty) ...[
          Text(
            header,
            style: textTheme.labelMedium?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
        ],
        Text(
          question.question,
          style: textTheme.titleSmall?.copyWith(color: colors.textPrimary),
        ),
        if (detail != null && detail.isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            detail,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
        for (var i = 0; i < question.options.length; i++) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Container(
            key: _optionKeys.putIfAbsent(startIndex + i, GlobalKey.new),
            child: _OptionRow(
              key: Key(
                'development-question-option-${question.id}-${question.options[i].label}',
              ),
              multiSelect: question.multiSelect,
              checked: selected.contains(question.options[i].label),
              highlighted: _highlightedIndex == startIndex + i,
              shortcutNumber: startIndex + i < 9 ? startIndex + i + 1 : null,
              label: question.options[i].label,
              description: question.options[i].description,
              onTap: widget.answering
                  ? null
                  : () {
                      setState(() => _highlightedIndex = startIndex + i);
                      _toggle(question, question.options[i].label);
                    },
            ),
          ),
        ],
        const SizedBox(height: AppMetrics.spaceSm),
        TextField(
          key: Key('development-question-custom-${question.id}'),
          controller: _custom[question.id],
          focusNode: _customFocus[question.id],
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
    this.highlighted = false,
    this.shortcutNumber,
    this.description,
  });

  final bool multiSelect;
  final bool checked;
  final bool highlighted;
  final int? shortcutNumber;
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
    final detail = description?.trim();
    return AppInteractiveSurface(
      selected: highlighted,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.rowHorizontalInset,
        vertical: AppMetrics.spaceXs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shortcutNumber != null) ...[
            Container(
              width: 18,
              height: 18,
              margin: const EdgeInsets.only(top: 1, right: AppMetrics.spaceXs),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: highlighted ? colors.primary : colors.surfaceMuted,
                borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
              ),
              child: Text(
                '$shortcutNumber',
                style: textTheme.labelSmall?.copyWith(
                  color: highlighted ? colors.onPrimary : colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          Icon(
            icon,
            size: AppMetrics.iconMd,
            color: checked || highlighted ? colors.primary : colors.outline,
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
                if (detail != null && detail.isNotEmpty)
                  Text(
                    detail,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
