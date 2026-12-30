import 'dart:math' as math;

import '../../domain/calendar_date.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/colors.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import 'app_chrome.dart';
import 'app_sheets.dart';

/// 统一时间选择弹窗：走 [showAppDialog] 与 [AppTheme.timePickerTheme]，遵循全局动效与减少动效。
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? helpText,
  String? cancelText,
  String? confirmText,
  TimePickerEntryMode initialEntryMode = TimePickerEntryMode.dial,
}) => showAppDialog<TimeOfDay>(
  context: context,
  builder: (_) => Builder(
    builder: (dialogContext) {
      final baseTheme = Theme.of(dialogContext);
      // Flutter 内置 TimePickerDialog 给模式切换 IconButton 传了 foregroundColor，
      // 会额外绘制一层 48dp 外圆悬停层；这里屏蔽主题内嵌反馈层，避免双重圆。
      final patchedIconStyle = baseTheme.iconButtonTheme.style?.copyWith(
        foregroundBuilder: (_, _, child) => child ?? const SizedBox.shrink(),
      );
      return Theme(
        data: baseTheme.copyWith(
          iconButtonTheme: IconButtonThemeData(style: patchedIconStyle),
        ),
        child: TimePickerDialog(
          initialTime: initialTime,
          helpText: helpText,
          cancelText: cancelText,
          confirmText: confirmText,
          initialEntryMode: initialEntryMode,
        ),
      );
    },
  ),
);

/// 在手机使用底部弹层，较宽窗口使用居中对话框；确认后才返回日期。
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime currentDate,
  required DateTime firstDate,
  required DateTime lastDate,
  required String title,
}) => showAdaptiveSheet<DateTime>(
  context: context,
  backgroundColor: context.appColors.card,
  dialogMaxWidth: AppMetrics.dialogDatePickerMaxWidth,
  builder: (sheetContext) => Padding(
    padding: EdgeInsets.only(
      bottom: AppLayout.windowClassOf(sheetContext) == WindowClass.compact
          ? MediaQuery.viewInsetsOf(sheetContext).bottom +
                MediaQuery.paddingOf(sheetContext).bottom
          : 0,
    ),
    child: _DatePickerContent(
      initialDate: initialDate,
      currentDate: currentDate,
      firstDate: firstDate,
      lastDate: lastDate,
      title: title,
    ),
  ),
);

/// 统一限制日历宽度、单层紧凑悬停与圆角年份网格，替代自带超大矩形悬停和双层圆的 CalendarDatePicker。
class AppCalendar extends StatefulWidget {
  AppCalendar({
    super.key,
    required DateTime initialDate,
    required DateTime firstDate,
    required DateTime lastDate,
    required this.onDateChanged,
    DateTime? currentDate,
  }) : initialDate = DateUtils.dateOnly(initialDate),
       firstDate = DateUtils.dateOnly(firstDate),
       lastDate = DateUtils.dateOnly(lastDate),
       currentDate = currentDate == null ? null : DateUtils.dateOnly(currentDate);
  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final DateTime? currentDate;
  final ValueChanged<DateTime> onDateChanged;

  @override
  State<AppCalendar> createState() => _AppCalendarState();
}

class _AppCalendarState extends State<AppCalendar> {
  static const _yearColumns = 3;
  static const _yearAspectRatio = 2.2;

  late DateTime _selected = _clampDate(DateUtils.dateOnly(widget.initialDate));
  late DateTime _displayedMonth = DateTime(_selected.year, _selected.month);
  bool _pickingYear = false;
  ScrollController? _yearScrollController;

  DateTime get _first => DateUtils.dateOnly(widget.firstDate);
  DateTime get _last => DateUtils.dateOnly(widget.lastDate);
  DateTime get _today => DateUtils.dateOnly(widget.currentDate ?? DateTime.now());

  DateTime _clampDate(DateTime date) {
    if (date.isBefore(_first)) return _first;
    if (date.isAfter(_last)) return _last;
    return date;
  }

  DateTime _clampMonth(int year, int month) {
    final firstMonth = DateTime(_first.year, _first.month);
    final lastMonth = DateTime(_last.year, _last.month);
    final candidate = DateTime(year, month);
    if (candidate.isBefore(firstMonth)) return firstMonth;
    if (candidate.isAfter(lastMonth)) return lastMonth;
    return candidate;
  }

  bool get _canGoPrevious =>
      _displayedMonth.year > _first.year ||
      (_displayedMonth.year == _first.year &&
          _displayedMonth.month > _first.month);

  bool get _canGoNext =>
      _displayedMonth.year < _last.year ||
      (_displayedMonth.year == _last.year &&
          _displayedMonth.month < _last.month);

  void _previousMonth() {
    if (!_canGoPrevious) return;
    setState(() {
      _displayedMonth = _displayedMonth.month == 1
          ? DateTime(_displayedMonth.year - 1, 12)
          : DateTime(_displayedMonth.year, _displayedMonth.month - 1);
    });
  }

  void _nextMonth() {
    if (!_canGoNext) return;
    setState(() {
      _displayedMonth = _displayedMonth.month == 12
          ? DateTime(_displayedMonth.year + 1, 1)
          : DateTime(_displayedMonth.year, _displayedMonth.month + 1);
    });
  }

  void _selectDay(DateTime day) {
    setState(() {
      _selected = day;
      _displayedMonth = DateTime(day.year, day.month);
    });
    widget.onDateChanged(day);
  }

  void _toggleYearPicker(double gridWidth, double yearGridHeight) {
    setState(() {
      _pickingYear = !_pickingYear;
      if (_pickingYear) {
        final yearIndex = (_displayedMonth.year - _first.year).clamp(
          0,
          (_last.year - _first.year).clamp(0, 10000),
        );
        final row = yearIndex ~/ _yearColumns;
        final cellWidth =
            (gridWidth - AppMetrics.spaceSm * (_yearColumns - 1)) /
            _yearColumns;
        final rowHeight = cellWidth / _yearAspectRatio + AppMetrics.spaceXs;
        final initialOffset =
            (row * rowHeight - yearGridHeight / 2 + rowHeight / 2).clamp(
              0.0,
              double.infinity,
            );
        _yearScrollController?.dispose();
        _yearScrollController = ScrollController(
          initialScrollOffset: initialOffset,
        );
      } else {
        _yearScrollController?.dispose();
        _yearScrollController = null;
      }
    });
  }

  void _selectYear(int year) {
    final nextMonth = _clampMonth(year, _displayedMonth.month);
    setState(() {
      _displayedMonth = nextMonth;
      _pickingYear = false;
      _yearScrollController?.dispose();
      _yearScrollController = null;
    });
  }

  @override
  void didUpdateWidget(covariant AppCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!DateUtils.isSameDay(oldWidget.initialDate, widget.initialDate)) {
      _selected = _clampDate(DateUtils.dateOnly(widget.initialDate));
      _displayedMonth = DateTime(_selected.year, _selected.month);
    }
  }

  @override
  void dispose() {
    _yearScrollController?.dispose();
    super.dispose();
  }

  Widget _buildDayGrid(
    BuildContext context,
    MaterialLocalizations localizations, {
    required double weekdayHeaderHeight,
    required double dayRowHeight,
    required double dayCircleSize,
  }) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final firstDayOfWeek = localizations.firstDayOfWeekIndex;
    final narrowWeekdays = localizations.narrowWeekdays;
    final year = _displayedMonth.year;
    final month = _displayedMonth.month;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final leadingOffset =
        (DateTime(year, month, 1).weekday % 7 - firstDayOfWeek + 7) % 7;
    final weekCount = ((leadingOffset + daysInMonth) / 7).ceil();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: weekdayHeaderHeight,
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(
                      narrowWeekdays[(firstDayOfWeek + i) % 7],
                      style: text.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        for (var row = 0; row < weekCount; row++)
          SizedBox(
            height: dayRowHeight,
            child: Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: () {
                      final dayNumber = row * 7 + col - leadingOffset + 1;
                      if (dayNumber < 1 || dayNumber > daysInMonth) {
                        return const SizedBox.shrink();
                      }
                      final day = DateTime(year, month, dayNumber);
                      final disabled =
                          day.isBefore(_first) || day.isAfter(_last);
                      final isSelected = DateUtils.isSameDay(day, _selected);
                      final isToday = DateUtils.isSameDay(day, _today);
                      final labelColor = disabled
                          ? colors.onDisabled
                          : isSelected
                          ? colors.onPrimary
                          : isToday
                          ? colors.primary
                          : colors.textPrimary;
                      return Semantics(
                        button: true,
                        selected: isSelected,
                        enabled: !disabled,
                        label: localizations.formatFullDate(day),
                        excludeSemantics: true,
                        child: Center(
                          child: SizedBox.square(
                            dimension: dayCircleSize,
                            child: Material(
                              color: isSelected
                                  ? colors.primary
                                  : Colors.transparent,
                              shape: CircleBorder(
                                side: isToday && !isSelected
                                    ? BorderSide(color: colors.primary)
                                    : BorderSide.none,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: disabled ? null : () => _selectDay(day),
                                child: Center(
                                  child: Text(
                                    '$dayNumber',
                                    style: text.bodyMedium?.copyWith(
                                      color: labelColor,
                                      fontWeight: isSelected || isToday
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      fontFeatures:
                                          AppTypography.tabularFigures,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }(),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildYearGrid(BuildContext context, double yearGridHeight) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final yearCount = _last.year - _first.year + 1;
    final currentYear = _displayedMonth.year;
    return SizedBox(
      height: yearGridHeight,
      child: GridView.builder(
        controller: _yearScrollController,
        itemCount: yearCount,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: _yearColumns,
          mainAxisSpacing: AppMetrics.spaceXs,
          crossAxisSpacing: AppMetrics.spaceSm,
          childAspectRatio: _yearAspectRatio,
        ),
        itemBuilder: (context, index) {
          final year = _first.year + index;
          final isCurrent = year == currentYear;
          return Material(
            color: isCurrent ? colors.primary : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
              onTap: () => _selectYear(year),
              child: Center(
                child: Text(
                  '$year',
                  style: text.bodyMedium?.copyWith(
                    color: isCurrent ? colors.onPrimary : colors.textPrimary,
                    fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final localizations = MaterialLocalizations.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final dayRowHeight = math.max(34.0, 24.0 * textScale + 10.0);
    final weekdayHeaderHeight = math.max(22.0, 16.0 * textScale + 6.0);
    final dayCircleSize = math.max(
      AppMetrics.iconButtonFeedback,
      dayRowHeight - 2.0,
    );
    final yearGridHeight = weekdayHeaderHeight + dayRowHeight * 5;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(0.0, 420.0).floorToDouble();
        return Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: AppMetrics.touchTargetMin,
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: const Key('app-calendar-mode-toggle'),
                            style: AppTheme.textActionStyle(
                              foregroundColor: colors.textPrimary,
                              textStyle: Theme.of(context).textTheme.titleMedium,
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceSm,
                                vertical: AppMetrics.spaceSm,
                              ),
                            ),
                            onPressed: () =>
                                _toggleYearPicker(width, yearGridHeight),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    localizations.formatMonthYear(
                                      _displayedMonth,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: AppMetrics.spaceXs),
                                Icon(
                                  _pickingYear
                                      ? Icons.arrow_drop_up_rounded
                                      : Icons.arrow_drop_down_rounded,
                                  size: AppMetrics.iconSm,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (!_pickingYear) ...[
                        const SizedBox(width: AppMetrics.spaceXs),
                        IconButton(
                          key: const Key('app-calendar-prev'),
                          tooltip: _canGoPrevious
                              ? localizations.previousMonthTooltip
                              : null,
                          onPressed: _canGoPrevious ? _previousMonth : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        IconButton(
                          key: const Key('app-calendar-next'),
                          tooltip: _canGoNext
                              ? localizations.nextMonthTooltip
                              : null,
                          onPressed: _canGoNext ? _nextMonth : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ],
                  ),
                ),
                AppAnimatedSize(
                  duration: AppMotion.quick,
                  child: _pickingYear
                      ? _buildYearGrid(context, yearGridHeight)
                      : _buildDayGrid(
                          context,
                          localizations,
                          weekdayHeaderHeight: weekdayHeaderHeight,
                          dayRowHeight: dayRowHeight,
                          dayCircleSize: dayCircleSize,
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DatePickerContent extends StatefulWidget {
  const _DatePickerContent({
    required this.initialDate,
    required this.currentDate,
    required this.firstDate,
    required this.lastDate,
    required this.title,
  });
  final DateTime initialDate, currentDate, firstDate, lastDate;
  final String title;
  @override
  State<_DatePickerContent> createState() => _DatePickerContentState();
}

class _DatePickerContentState extends State<_DatePickerContent> {
  late DateTime _selected = DateUtils.dateOnly(widget.initialDate);
  late final _input = TextEditingController();
  int _calendarRevision = 0;
  bool _typing = false;
  String? _inputError;

  bool _allowed(DateTime date) =>
      !date.isBefore(DateUtils.dateOnly(widget.firstDate)) &&
      !date.isAfter(DateUtils.dateOnly(widget.lastDate));

  void _choose(DateTime date) {
    setState(() {
      _selected = DateUtils.dateOnly(date);
      _calendarRevision++; // 快捷选择也同步切换日历所在月份。
    });
  }

  void _confirm() {
    if (_typing) {
      final match = RegExp(
        r'^(\d{1,4})-(\d{1,2})-(\d{1,2})$',
      ).firstMatch(_input.text.trim());
      DateTime? date;
      if (match != null) {
        final year = int.parse(match[1]!);
        final month = int.parse(match[2]!);
        final day = int.parse(match[3]!);
        final candidate = DateTime(year, month, day);
        if (candidate.year == year &&
            candidate.month == month &&
            candidate.day == day &&
            _allowed(candidate)) {
          date = candidate;
        }
      }
      if (date == null) {
        setState(() => _inputError = '请输入范围内的有效日期，例如 2026-10-27');
        return;
      }
      Navigator.pop(context, date);
      return;
    }
    Navigator.pop(context, _selected);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final today = DateUtils.dateOnly(widget.currentDate);
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final activeStyle = AppTheme.outlinedActionStyle(
      foregroundColor: colors.primary,
      borderColor: colors.primary,
      backgroundColor: colors.primarySoft,
    );
    final todaySelected = !_typing && DateUtils.isSameDay(_selected, today);
    final tomorrowSelected =
        !_typing && DateUtils.isSameDay(_selected, tomorrow);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            (MediaQuery.sizeOf(context).height -
                (AppLayout.windowClassOf(context) == WindowClass.compact
                    ? MediaQuery.viewInsetsOf(context).bottom
                    : 0)) *
            .85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppDialogHeader(
            title: Text(widget.title),
            trailing: Text(
              '${_selected.year}年${_selected.month}月${_selected.day}日',
              key: const Key('app-date-selected'),
              style: text.bodySmall?.copyWith(
                color: colors.textSecondary,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
            bottomGap:
                AppMetrics.dialogTitleGap - AppMetrics.dialogButtonPaddedInset,
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.dialogHorizontalPadding,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceXs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton(
                        key: const Key('app-date-today'),
                        style: todaySelected ? activeStyle : null,
                        onPressed: _allowed(today)
                            ? () {
                                setState(() => _typing = false);
                                _choose(today);
                              }
                            : null,
                        child: const Text('今天'),
                      ),
                      OutlinedButton(
                        key: const Key('app-date-tomorrow'),
                        style: tomorrowSelected ? activeStyle : null,
                        onPressed: _allowed(tomorrow)
                            ? () {
                                setState(() => _typing = false);
                                _choose(tomorrow);
                              }
                            : null,
                        child: const Text('明天'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('app-date-input-toggle'),
                        style: _typing ? activeStyle : null,
                        onPressed: () => setState(() {
                          _typing = !_typing;
                          _inputError = null;
                          _input.text = calendarDate(_selected);
                        }),
                        icon: Icon(
                          _typing
                              ? Icons.calendar_month_outlined
                              : Icons.edit_outlined,
                          size: AppMetrics.iconSm,
                        ),
                        label: Text(_typing ? '选择日历' : '输入日期'),
                      ),
                    ],
                  ),
                  if (_typing) ...[
                    const SizedBox(height: AppMetrics.spaceSm),
                    TextField(
                      key: const Key('app-date-input'),
                      controller: _input,
                      keyboardType: TextInputType.datetime,
                      decoration: InputDecoration(
                        labelText: '日期（年-月-日）',
                        errorText: _inputError,
                      ),
                      onSubmitted: (_) => _confirm(),
                    ),
                  ] else
                    AppCalendar(
                      key: ValueKey(_calendarRevision),
                      initialDate: _selected,
                      currentDate: today,
                      firstDate: widget.firstDate,
                      lastDate: widget.lastDate,
                      onDateChanged: (date) => setState(() => _selected = date),
                    ),
                ],
              ),
            ),
          ),
          AppDialogActions(
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('app-date-confirm'),
                onPressed: _confirm,
                child: const Text('确定'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
