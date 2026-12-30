import 'package:flutter/material.dart';

import '../../../core/theme/app_tokens.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_date_picker.dart';
import '../../widgets/app_inputs.dart';
import 'mission_schedule_fields.dart';

/// 任务材料要求输入区。只管理日历展开；草稿值由父页面持有并统一保存。
class MissionEvidenceFields extends StatefulWidget {
  const MissionEvidenceFields({
    super.key,
    required this.policy, // 父页面持有的材料策略草稿。
    required this.criteriaController, // 材料要求正文，由父页面读取与释放。
    required this.deadlineDate, // 当前截止年月日；实际保存时再结合时区和时分。
    required this.suggestedDate, // 尚未选择截止日期时，日历定位到任务排期日。
    required this.deadline,
    required this.timeZone, // 沿用任务排期时区，不使用设备时区猜测截止。
    required this.enabled, // 保存或关闭期间禁止继续改草稿。
    required this.onPolicyChanged, // 将策略选择交回父页面，不在本组件写库。
    required this.onDateChanged,
  });

  final VerificationPolicy policy;
  final TextEditingController criteriaController;
  final DateTime? deadlineDate;
  final DateTime suggestedDate;
  final MissionClockInput deadline;
  final String timeZone;
  final bool enabled;
  final ValueChanged<VerificationPolicy> onPolicyChanged;
  final ValueChanged<DateTime> onDateChanged;

  @override
  State<MissionEvidenceFields> createState() => _MissionEvidenceFieldsState();
}

class _MissionEvidenceFieldsState extends State<MissionEvidenceFields> {
  bool _calendarExpanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final requiredEvidence =
        widget.policy == VerificationPolicy.requiredEvidence;
    final date = widget.deadlineDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('完成后的材料', style: theme.textTheme.titleSmall),
        const SizedBox(height: AppMetrics.spaceSm),
        Wrap(
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceSm,
          children: [
            _policyChip(VerificationPolicy.optionalEvidence, '可选提交'),
            _policyChip(VerificationPolicy.requiredEvidence, '必须提交'),
            _policyChip(VerificationPolicy.selfReport, '仅自报'),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Text(switch (widget.policy) {
          VerificationPolicy.optionalEvidence => '可以留下文本或图片，也可以不交。结束时由你决定。',
          VerificationPolicy.requiredEvidence => '报告完成后需要提交材料；未提交时，任务项会提示待补。',
          VerificationPolicy.selfReport => '报告完成情况即可结束，不安排材料环节。',
        }, style: theme.textTheme.bodyMedium),
        AppAnimatedSize(
          duration: AppMotion.quick,
          alignment: Alignment.topCenter,
          child: widget.policy != VerificationPolicy.selfReport
              ? Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.sectionGap),
                  child: AppLabeledField(
                    label: requiredEvidence ? '材料要求' : '材料说明（选填）',
                    isRequired: requiredEvidence,
                    child: TextField(
                      key: const ValueKey('mission-evidence-criteria'),
                      controller: widget.criteriaController,
                      enabled: widget.enabled,
                      minLines: 2,
                      maxLines: 4,
                      style: theme.textTheme.bodyLarge,
                      decoration: InputDecoration(
                        hintText: requiredEvidence
                            ? '例如：提交运行结果截图，展示事务回滚'
                            : '需要时再写，留空也可以',
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        AppAnimatedSize(
          duration: AppMotion.quick,
          alignment: Alignment.topCenter,
          child: requiredEvidence
              ? Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.sectionGap),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSelectorField(
                        label: '提交截止日期',
                        isRequired: true,
                        fieldKey: const ValueKey(
                          'mission-evidence-deadline-date',
                        ),
                        value: date == null
                            ? ''
                            : '${date.year}年${date.month}月${date.day}日',
                        placeholder: '选择截止日期',
                        prefixIcon: Icons.calendar_today_outlined,
                        trailingIcon: _calendarExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        enabled: widget.enabled,
                        onTap: () {
                          FocusScope.of(context).unfocus();
                          setState(
                            () => _calendarExpanded = !_calendarExpanded,
                          );
                        },
                      ),
                      AppAnimatedSize(
                        duration: AppMotion.quick,
                        alignment: Alignment.topCenter,
                        child: _calendarExpanded
                            ? Padding(
                                padding: const EdgeInsets.only(
                                  top: AppMetrics.spaceMd,
                                ),
                                child: AppCalendar(
                                  key: ValueKey(
                                    'evidence-calendar-${date ?? widget.suggestedDate}',
                                  ),
                                  initialDate: date ?? widget.suggestedDate,
                                  firstDate: DateTime(1),
                                  lastDate: DateTime(9999, 12, 31),
                                  onDateChanged: (selected) {
                                    if (!widget.enabled) return;
                                    widget.onDateChanged(
                                      selected,
                                    ); // 选中的年月日交回父页面草稿。
                                    setState(() => _calendarExpanded = false);
                                  },
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      const SizedBox(height: AppMetrics.sectionGap),
                      Text(
                        '截止时间 · 24小时制',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      MissionClockFields(
                        input: widget.deadline,
                        enabled: widget.enabled,
                        deadline: true,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      Text(
                        '按任务时区 ${widget.timeZone} 记录，此处是材料截止；固定日程按计划结束时间停止计时。',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _policyChip(VerificationPolicy value, String label) => ChoiceChip(
    key: ValueKey('mission-evidence-policy-${value.name}'),
    label: Text(label),
    selected: widget.policy == value,
    onSelected: widget.enabled ? (_) => widget.onPolicyChanged(value) : null,
  );
}
