import '../../../domain/calendar_date.dart';
import '../../widgets/app_date_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../core/theme/app_tokens.dart';

/// 日期、时长和时间安排；只管理日历展开，排期草稿仍由页面保存。
class MissionScheduleFields extends StatefulWidget {
  const MissionScheduleFields({
    super.key,
    required this.selectedDate, // 页面当前选择的日历日期。
    required this.timePolicy, // 当前选择自选或固定时间。
    required this.timeZone, // 当前排期时区，用于说明。
    required this.durationController, // 页面持有的时长输入。
    required this.start,
    required this.enabled, // 页面保存或关闭期间禁用输入。
    required this.onDateChanged, // 把选中的日期交回页面。
    required this.onTimePolicyChanged, // 把时间策略交回页面。
  });

  final DateTime selectedDate;
  final TimePolicy timePolicy;
  final String timeZone;
  final TextEditingController durationController;
  final MissionClockInput start;
  final bool enabled;
  final ValueChanged<DateTime> onDateChanged;
  final ValueChanged<TimePolicy> onTimePolicyChanged;

  @override
  State<MissionScheduleFields> createState() => _MissionScheduleFieldsState();
}

class _MissionScheduleFieldsState extends State<MissionScheduleFields> {
  bool _calendarExpanded = false; // 只影响本区域显示，不参与保存和丢弃判断。

  Widget _dateField() {
    final colors = Theme.of(context).colorScheme;
    return MissionInputLabel(
      label: '计划日期',
      fieldSemantics: false,
      child: Semantics(
        label: '计划日期',
        value: calendarDate(widget.selectedDate),
        button: true,
        expanded: _calendarExpanded,
        enabled: widget.enabled,
        child: Material(
          color: colors.primaryContainer.withValues(alpha: 0.45),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('mission-date'),
            onTap: widget.enabled
                ? () {
                    FocusScope.of(context).unfocus();
                    setState(() {
                      _calendarExpanded = !_calendarExpanded;
                    });
                  }
                : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: missionInputHeight(context),
              ),
              child: ExcludeSemantics(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(18) / 18;
                    final showCalendarIcon =
                        constraints.maxWidth >= 240 * scale;
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceMd,
                        vertical: AppMetrics.spaceMd,
                      ),
                      child: Row(
                        children: [
                          if (showCalendarIcon) ...[
                            Icon(
                              Icons.calendar_today_outlined,
                              color: colors.onSurface,
                              size: AppMetrics.iconLg,
                            ),
                            const SizedBox(width: AppMetrics.spaceMd),
                          ],
                          Expanded(
                            child: Text(
                              '${widget.selectedDate.year}年${widget.selectedDate.month}月${widget.selectedDate.day}日',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          ),
                          Icon(
                            _calendarExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: AppMetrics.iconMd,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _durationField() {
    return MissionInputLabel(
      label: '计划时长',
      child: SizedBox(
        height: missionInputHeight(context),
        child: TextField(
          key: const ValueKey('mission-duration'),
          expands: true,
          minLines: null,
          maxLines: null,
          textAlignVertical: TextAlignVertical.center,
          controller: widget.durationController,
          enabled: widget.enabled,
          style: Theme.of(context).textTheme.bodyLarge,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: missionInputDecoration(context, hint: '30', suffix: '分钟'),
        ),
      ),
    );
  }

  Widget _scheduleFields() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(18) / 18;
        if (constraints.maxWidth < 340 * scale) {
          return Column(
            children: [
              _dateField(),
              const SizedBox(height: AppMetrics.spaceXl),
              _durationField(),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: _dateField()),
            const SizedBox(width: AppMetrics.spaceLg),
            Expanded(flex: 2, child: _durationField()),
          ],
        );
      },
    );
  }

  Widget _timeFields() {
    final colors = Theme.of(context).colorScheme;
    final selection = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _timeOption(TimePolicy.flexible, '自选'),
          _timeOption(TimePolicy.fixed, '固定'),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final label = Text(
              '时间安排',
              style: Theme.of(context).textTheme.titleMedium,
            );
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            if (constraints.maxWidth < 340 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: AppMetrics.spaceMd),
                  selection,
                ],
              );
            }
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [label, selection],
            );
          },
        ),
        const SizedBox(height: AppMetrics.spaceLg),
        if (widget.timePolicy == TimePolicy.fixed) ...[
          Text('开始时间 · 24小时制', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppMetrics.spaceSm),
          MissionClockFields(input: widget.start, enabled: widget.enabled),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            '到点自动开始，计划结束后停止待确认；加时顺延，暂停不顺延。开始前可改期。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ] else
          Text(
            '当天自行安排，无固定开始时刻。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        const SizedBox(height: AppMetrics.spaceSm),
        Text(
          widget.timeZone == defaultScheduleTimeZone
              ? '排期时区：上海（Asia/Shanghai）'
              : '排期时区：${widget.timeZone}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _timeOption(TimePolicy policy, String label) {
    final colors = Theme.of(context).colorScheme;
    final selected = widget.timePolicy == policy;
    return Semantics(
      selected: selected,
      child: TextButton(
        key: ValueKey(policy),
        onPressed: widget.enabled
            ? () {
                FocusScope.of(context).unfocus();
                widget.onTimePolicyChanged(policy);
              }
            : null,
        style: TextButton.styleFrom(
          backgroundColor: selected
              ? colors.secondaryContainer
              : colors.primaryContainer,
          foregroundColor: colors.onSurface,
          disabledForegroundColor: colors.onSurfaceVariant,
          minimumSize: const Size(72, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceLg,
            vertical: AppMetrics.spaceMd,
          ),
          shape: const StadiumBorder(),
          textStyle: Theme.of(context).textTheme.labelMedium,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _scheduleFields(),
      if (_calendarExpanded) ...[
        const SizedBox(height: AppMetrics.spaceMd),
        IgnorePointer(
          ignoring: !widget.enabled,
          child: AppCalendar(
            initialDate: widget.selectedDate,
            firstDate: DateTime.utc(1),
            lastDate: DateTime.utc(9999, 12, 31),
            onDateChanged: (date) {
              if (!widget.enabled) return;
              setState(() => _calendarExpanded = false);
              widget.onDateChanged(
                DateTime.utc(date.year, date.month, date.day),
              );
            },
          ),
        ),
      ],
      const Padding(
        padding: EdgeInsets.symmetric(vertical: AppMetrics.sectionGap),
        child: Divider(height: 1),
      ),
      _timeFields(),
    ],
  );
}

double missionInputHeight(BuildContext context) =>
    22 * (MediaQuery.textScalerOf(context).scale(15) / 15) + 30;

InputDecoration missionInputDecoration(
  BuildContext context, {
  String? hint,
  String? suffix,
}) {
  return InputDecoration(
    hintText: hint,
    suffixIcon: suffix == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(right: AppMetrics.spaceMd),
            child: Center(
              widthFactor: 1,
              child: Text(
                suffix,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
    suffixIconConstraints: const BoxConstraints(minWidth: 40),
  );
}

class MissionInputLabel extends StatelessWidget {
  const MissionInputLabel({
    super.key,
    required this.label,
    required this.child,
    this.fieldSemantics = true,
    this.isRequired = true,
  });
  final String label;
  final Widget child;
  final bool fieldSemantics;
  final bool isRequired;

  @override
  Widget build(BuildContext context) {
    Widget field = child;
    if (fieldSemantics) field = Semantics(label: label, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            isRequired ? '$label *' : label,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        field,
      ],
    );
  }
}

/// 时分允许暂时留空或只输入一位，保存时再按任务时区解析。
class MissionClockInput {
  final hour = TextEditingController();
  final minute = TextEditingController();

  ({String hour, String minute}) get value =>
      (hour: hour.text, minute: minute.text);

  void setTime(DateTime local) {
    hour.text = local.hour.toString().padLeft(2, '0');
    minute.text = local.minute.toString().padLeft(2, '0');
  }
}

class MissionClockFields extends StatelessWidget {
  const MissionClockFields({
    super.key,
    required this.input,
    required this.enabled,
    this.deadline = false,
  });

  final MissionClockInput input;
  final bool enabled;
  final bool deadline;

  @override
  Widget build(BuildContext context) {
    final prefix = deadline ? 'mission-evidence-deadline' : 'mission';
    Widget field(
      TextEditingController controller,
      String key,
      String label,
      String hint,
    ) {
      final child = TextField(
        key: ValueKey('$prefix-$key'),
        controller: controller,
        enabled: enabled,
        keyboardType: TextInputType.number,
        textInputAction: deadline ? null : TextInputAction.next,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(2),
        ],
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: missionInputDecoration(
          context,
          hint: deadline ? hint : '00',
          suffix: deadline ? null : (key == 'hour' ? '时' : '分'),
        ),
      );
      return deadline
          ? MissionInputLabel(label: label, child: child)
          : Semantics(
              label: '开始$label',
              child: SizedBox(
                height: missionInputHeight(context),
                child: child,
              ),
            );
    }

    final hour = field(input.hour, 'hour', '小时', '00–23');
    final minute = field(input.minute, 'minute', '分钟', '00–59');
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(18) / 18;
        if (constraints.maxWidth < 240 * scale) {
          return Column(
            children: [
              hour,
              const SizedBox(height: AppMetrics.spaceMd),
              minute,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: hour),
            if (deadline)
              const SizedBox(width: AppMetrics.spaceLg)
            else
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd),
                child: Text(':'),
              ),
            Expanded(child: minute),
          ],
        );
      },
    );
  }
}
