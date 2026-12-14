import '../../../core/theme/app_tokens.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_schedule.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../missions/shared/mission_display_widgets.dart';
import '../../widgets/app_expansion.dart';

class AssistantScheduleCard extends StatelessWidget {
  const AssistantScheduleCard({
    super.key,
    required this.controller,
    required this.operation,
    required this.onOpenReference,
  });
  final AssistantController controller;
  final AssistantOperation operation;
  final void Function(String, String) onOpenReference;

  bool get _waiting =>
      operation.status == AssistantOperationStatus.waitingConfirmation;

  Future<void> _edit(BuildContext context, Map<String, Object?> row) =>
      showModalBottomSheet<void>(
        context: context,
        sheetAnimationStyle: AppMotion.overlayStyle(context),
        isScrollControlled: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (_) => _PlanItemEditor(
          row: row,
          onSave: (updated) async {
            final items = AssistantScheduleService.rows(operation.input);
            final index = items.indexWhere(
              (item) => item['itemId'] == row['itemId'],
            );
            if (index < 0) {
              return '这项安排已移除';
            }
            items[index] = updated;
            final error = controller.updateProposal(operation.callId, {
              ...operation.input,
              'items': items,
            });
            if (error != null) {
              return error;
            }
            return controller.refreshPlanPreview(operation.callId);
          },
        ),
      );

  Future<void> _remove(BuildContext context, Map<String, Object?> row) async {
    final items = AssistantScheduleService.rows(operation.input)
      ..removeWhere((item) => item['itemId'] == row['itemId']);
    final error = controller.updateProposal(operation.callId, {
      ...operation.input,
      'items': items,
    });
    if (error != null) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    await controller.refreshPlanPreview(operation.callId);
  }

  @override
  Widget build(BuildContext context) {
    final items = AssistantScheduleService.rows(operation.input);
    final totalMinutes = items.fold<int>(
      0,
      (sum, item) =>
          sum +
          (item['kind'] == 'SKIP'
              ? 0
              : (int.tryParse('${item['plannedMinutes']}') ?? 0)),
    );
    final failed = operation.status == AssistantOperationStatus.failed;
    final success = operation.status == AssistantOperationStatus.succeeded;
    final editable = _waiting && !operation.planChecking;
    final status = switch (operation.status) {
      AssistantOperationStatus.waitingConfirmation =>
        operation.planChecking ? '检查安排中' : '待确认',
      AssistantOperationStatus.running => '正在保存',
      AssistantOperationStatus.succeeded => '已保存',
      AssistantOperationStatus.failed => '未保存',
      AssistantOperationStatus.cancelled => '已取消',
      AssistantOperationStatus.unknown => '结果待核对',
    };
    Map<String, dynamic>? result;
    try {
      result = jsonDecode(operation.output ?? '') as Map<String, dynamic>;
    } catch (_) {
      /* 结果可能尚未返回。 */
    }
    final saved = <String, Map<String, dynamic>>{};
    if (success && result?['items'] is List) {
      for (final item in result!['items'] as List<dynamic>) {
        if (item is Map<String, dynamic> && item['itemId'] is String) {
          saved[item['itemId'] as String] = item;
        }
      }
    }
    return Container(
      key: ValueKey('assistant-plan-${operation.callId}'),
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        border: Border.all(
          color: failed
              ? context.appColors.error
              : context.appColors.primary.withValues(alpha: .3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 2, right: AppMetrics.spaceMd),
                child: Icon(
                  Icons.event_note_outlined,
                  color: context.appColors.primary,
                ),
              ),
              Expanded(
                child: Text(
                  '${operation.input['title'] ?? '任务计划'}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceMd,
            runSpacing: AppMetrics.spaceSm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${items.length} 项任务 · $totalMinutes 分钟',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceMd,
                  vertical: AppMetrics.spaceXs,
                ),
                decoration: BoxDecoration(
                  color: failed
                      ? context.appColors.errorSoft
                      : context.appColors.primarySoft,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                ),
                child: Text(
                  status,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: failed
                        ? context.appColors.error
                        : context.appColors.primary,
                  ),
                ),
              ),
            ],
          ),
          if (operation.planningBasis case final basis?) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              decoration: BoxDecoration(
                color: context.appColors.primarySoft,
                borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
              ),
              child: Text(
                _planningBasisLabel(basis),
                key: ValueKey('planning-basis-${operation.callId}'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
          ],
          if (success &&
              result?['page'] is Map &&
              (result!['page'] as Map)['complete'] == false)
            const Padding(
              padding: EdgeInsets.only(top: AppMetrics.spaceSm),
              child: Text('已保存全部条目；当前展示前20项的任务入口，其余可通过操作回执查看。'),
            ),
          const SizedBox(height: AppMetrics.spaceLg),
          for (var index = 0; index < items.length; index++) ...[
            if (index > 0) const SizedBox(height: AppMetrics.spaceMd),
            _item(context, items[index], index, editable, saved),
          ],
          if (operation.planChecking)
            const Padding(
              padding: EdgeInsets.only(top: AppMetrics.spaceMd),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (failed &&
              result?['status'] == 'blocked' &&
              result?['issues'] is List)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '存在时间冲突，本次没有保存任何任务。',
                    style: TextStyle(color: context.appColors.error),
                  ),
                  for (final issue in result!['issues'] as List)
                    if (issue is Map)
                      Text(
                        '${issue['itemId']}：${issue['message']}',
                        style: TextStyle(color: context.appColors.error),
                      ),
                  if (result['page'] is Map &&
                      (result['page'] as Map)['complete'] == false)
                    const Text('其余冲突可通过操作回执继续查看。'),
                ],
              ),
            )
          else if (operation.planPreviewError != null || failed)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
              child: Text(
                operation.planPreviewError ??
                    '${result?['message'] ?? operation.output ?? '计划未保存，请重新检查'}',
                style: TextStyle(color: context.appColors.error),
              ),
            ),
          if (operation.planPreviewError != null && _waiting)
            TextButton.icon(
              onPressed: operation.planChecking
                  ? null
                  : () => controller.refreshPlanPreview(operation.callId),
              icon: const Icon(Icons.refresh, size: AppMetrics.iconSm),
              label: const Text('重新检查安排'),
            ),
          if (failed)
            TextButton.icon(
              onPressed: controller.isBusy
                  ? null
                  : () => controller.send(
                      '请重新查询相关任务与排期，核对并调整下面这份未保存的计划，继续使用计划卡提出，不直接重放旧操作。\n${jsonEncode(operation.input)}',
                    ),
              icon: const Icon(Icons.refresh, size: AppMetrics.iconSm),
              label: const Text('重新核对这份计划'),
            ),
          if (_waiting) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            Text(
              '整份计划一起保存。时间冲突或任务已变化时，整份计划都不会保存。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            LayoutBuilder(
              builder: (context, constraints) {
                final confirm = FilledButton.icon(
                  key: ValueKey('confirm-plan-${operation.callId}'),
                  onPressed:
                      editable &&
                          operation.planPreviewReady &&
                          operation.planConflicts.isEmpty
                      ? () {
                          final error = controller.confirmProposal(
                            operation.callId,
                          );
                          if (error != null) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(SnackBar(content: Text(error)));
                          }
                        }
                      : null,
                  icon: const Icon(Icons.check, size: AppMetrics.iconSm),
                  label: Text('确认保存 ${items.length} 项'),
                );
                final cancel = TextButton(
                  onPressed: () => controller.cancelProposal(operation.callId),
                  child: const Text('取消计划'),
                );
                return constraints.maxWidth < 400
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [confirm, cancel],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          cancel,
                          const SizedBox(width: AppMetrics.spaceSm),
                          confirm,
                        ],
                      );
              },
            ),
          ],
          if (operation.status == AssistantOperationStatus.unknown) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            const Text('保存结果尚未确认，请先核对，避免重复创建任务。'),
            TextButton.icon(
              onPressed: () =>
                  controller.resolveUnknownOutcome(operation.callId),
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('核对真实保存结果'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _item(
    BuildContext context,
    Map<String, Object?> item,
    int index,
    bool editable,
    Map<String, Map<String, dynamic>> saved,
  ) {
    final id = '${item['itemId'] ?? index}';
    final kind = item['kind'] as String? ?? 'CREATE';
    final isNew = kind == 'CREATE';
    final isSkip = kind == 'SKIP';
    final isUpdate = kind == 'UPDATE';
    final kindLabel = switch (kind) {
      'CREATE' => '新建',
      'UPDATE' => '调整',
      'SKIP' => '跳过',
      _ => '改期',
    };
    final messages = operation.planConflicts.where(
      (conflict) => conflict.itemId == id,
    );
    final before = operation.planOriginals[id];
    final oldStart = before?.schedule.fixedStartAt;
    final oldLocal = oldStart == null
        ? null
        : tz.TZDateTime.from(
            oldStart,
            tz.getLocation(before!.schedule.timeZone),
          );
    final objective = item['objective'] is String
        ? item['objective'] as String
        : null;
    final skipReason = item['reason'] is String
        ? (item['reason'] as String).trim()
        : null;
    final time = Text(
      isSkip ? '将取消原任务（不占当日时长）' : _timeLabel(item),
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: isSkip
            ? context.appColors.textSecondary
            : context.appColors.primary,
      ),
    );
    final location = isNew
        ? item['location'] as String?
        : before?.mission.location;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${item['title'] ?? before?.mission.title ?? '任务'}',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            decoration: isSkip ? TextDecoration.lineThrough : null,
            color: isSkip ? context.appColors.textSecondary : null,
          ),
        ),
        if (isSkip && skipReason != null && skipReason.isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '原因：$skipReason',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ],
        if (location != null && location.trim().isNotEmpty) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          MissionLocationLabel(
            location: location,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (!isSkip && objective != null && objective != item['title']) ...[
          const SizedBox(height: AppMetrics.spaceXs),
          Text(objective, style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
    return Container(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(
          color: messages.isEmpty
              ? context.appColors.hairline
              : context.appColors.warning.withValues(alpha: .4),
        ),
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceMd,
            runSpacing: AppMetrics.spaceXs,
            children: [
              Text(
                '${item['scheduledDate'] ?? before?.schedule.scheduledDate ?? ''}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    kindLabel,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: isSkip
                          ? context.appColors.textSecondary
                          : isUpdate
                          ? context.appColors.warning
                          : context.appColors.primary,
                    ),
                  ),
                  if (_waiting) ...[
                    const SizedBox(width: AppMetrics.spaceXs),
                    if (!isSkip)
                      IconButton(
                        key: ValueKey('edit-plan-$id'),
                        tooltip: '修改第 ${index + 1} 项安排',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: AppMetrics.iconSm,
                        ),
                        onPressed: editable ? () => _edit(context, item) : null,
                      ),
                    IconButton(
                      key: ValueKey('remove-plan-$id'),
                      tooltip:
                          AssistantScheduleService.rows(
                                operation.input,
                              ).length >
                              1
                          ? '移除这项安排'
                          : '最后一项可通过取消计划移除',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      onPressed:
                          editable &&
                              AssistantScheduleService.rows(
                                    operation.input,
                                  ).length >
                                  1
                          ? () => _remove(context, item)
                          : null,
                    ),
                  ],
                ],
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) =>
                constraints.maxWidth >= AppLayout.mediumBreakpoint &&
                    MediaQuery.textScalerOf(context).scale(14) <= 18
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 220, child: time),
                      const SizedBox(width: AppMetrics.spaceLg),
                      Expanded(child: content),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      time,
                      const SizedBox(height: AppMetrics.spaceSm),
                      content,
                    ],
                  ),
          ),
          if (before != null)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Text(
                '原安排：${before.schedule.scheduledDate} · ${oldLocal == null ? '自选时间' : '${_two(oldLocal.hour)}:${_two(oldLocal.minute)}'} · ${before.schedule.plannedDurationMinutes} 分钟',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
          if (item['steps'] is List && (item['steps'] as List).isNotEmpty)
            AppExpansionTile(
              insetHeader: false,
              headerPadding: const EdgeInsets.symmetric(
                vertical: AppMetrics.spaceXs,
              ),
              childrenPadding: EdgeInsets.zero,
              title: Text(
                '行动步骤',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              children: [
                for (final step in item['steps'] as List)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        bottom: AppMetrics.spaceSm,
                      ),
                      child: Text('• $step'),
                    ),
                  ),
              ],
            ),
          if (item['notes'] is String && (item['notes'] as String).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Text(
                '${item['notes']}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (_waiting)
            for (final conflict in messages)
              Container(
                margin: const EdgeInsets.only(top: AppMetrics.spaceSm),
                padding: const EdgeInsets.all(AppMetrics.spaceSm),
                decoration: BoxDecoration(
                  color: context.appColors.warningSoft,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
                ),
                child: Text(
                  conflict.message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ),
          if (saved[id]?['missionId'] is String)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => onOpenReference(
                  'mission',
                  saved[id]!['missionId'] as String,
                ),
                icon: const Icon(Icons.open_in_new, size: AppMetrics.iconSm),
                label: const Text('打开任务'),
              ),
            ),
        ],
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
  static String _timeLabel(Map<String, Object?> item) {
    final minutes = int.tryParse('${item['plannedMinutes']}') ?? 0;
    final time = item['fixedStartLocal'] is String
        ? item['fixedStartLocal'] as String
        : null;
    if (item['timePolicy'] != 'FIXED' || time == null) {
      return '自选时间 · $minutes 分钟';
    }
    if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      return '开始时间需要修正';
    }
    final parts = time.split(':').map(int.parse).toList();
    final end = parts[0] * 60 + parts[1] + minutes;
    return '$time–${_two(end ~/ 60 % 24)}:${_two(end % 60)}${end >= 1440 ? '（次日）' : ''} · $minutes 分钟';
  }

  static String _planningBasisLabel(Map<String, Object?> basis) {
    final mode = switch (basis['mode']) {
      'initial' => '首轮 7 天',
      'adaptive' => '动态重排 1–2 周',
      _ => '下一段 7 天',
    };
    final review = (basis['reviewMissionIds'] as List?)?.length ?? 0;
    final missing = (basis['missingAnalysisIds'] as List?)?.length ?? 0;
    final stale = (basis['staleMissionIds'] as List?)?.length ?? 0;
    final parts = <String>[
      mode,
      '${basis['windowStartDate']} 至 ${basis['windowEndDate']}',
      review > 0 ? '依据评价 $review 条' : '未使用任务评价（依据目标与当前任务事实）',
    ];
    if (missing > 0) {
      parts.add('$missing 条已结束任务暂无评价');
    }
    if (stale > 0) {
      parts.add('$stale 条评价已过期，未采用');
    }
    return parts.join(' · ');
  }
}

class _PlanItemEditor extends StatefulWidget {
  const _PlanItemEditor({required this.row, required this.onSave});
  final Map<String, Object?> row;
  final Future<String?> Function(Map<String, Object?>) onSave;
  @override
  State<_PlanItemEditor> createState() => _PlanItemEditorState();
}

class _PlanItemEditorState extends State<_PlanItemEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.row['title'] as String? ?? '',
  );
  late final _objective = TextEditingController(
    text: widget.row['objective'] as String? ?? '',
  );
  late final _location = TextEditingController(
    text: widget.row['location'] as String? ?? '',
  );
  late final _date = TextEditingController(
    text: widget.row['scheduledDate'] as String,
  );
  late final _minutes = TextEditingController(
    text: '${widget.row['plannedMinutes']}',
  );
  late final _time = TextEditingController(
    text: widget.row['fixedStartLocal'] as String? ?? '09:00',
  );
  late var _fixed = widget.row['timePolicy'] == 'FIXED';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _title,
      _objective,
      _location,
      _date,
      _minutes,
      _time,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final input = {
      ...widget.row,
      'scheduledDate': _date.text.trim(),
      'plannedMinutes': int.parse(_minutes.text),
      'timePolicy': _fixed ? 'FIXED' : 'FLEXIBLE',
    };
    if (widget.row['kind'] == 'CREATE' || widget.row['kind'] == 'UPDATE') {
      input['title'] = _title.text.trim();
      if (_objective.text.trim().isNotEmpty) {
        input['objective'] = _objective.text.trim();
      } else if (widget.row['kind'] == 'CREATE') {
        input.remove('objective');
      }
    }
    if (widget.row['kind'] == 'CREATE') {
      if (_location.text.trim().isEmpty) {
        input.remove('location');
      } else {
        input['location'] = _location.text;
      }
    }
    if (_fixed) {
      input['fixedStartLocal'] = _time.text.trim();
    } else {
      input.remove('fixedStartLocal');
    }
    final error = await widget.onSave(input);
    if (!mounted) {
      return;
    }
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppMetrics.spaceXl),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('修改安排', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppMetrics.spaceLg),
              TextFormField(
                controller: _title,
                enabled:
                    !_saving &&
                    (widget.row['kind'] == 'CREATE' ||
                        widget.row['kind'] == 'UPDATE'),
                decoration: const InputDecoration(labelText: '任务名称'),
                validator: (value) => value!.trim().isEmpty ? '请填写名称' : null,
              ),
              if (widget.row['kind'] == 'CREATE' ||
                  widget.row['kind'] == 'UPDATE') ...[
                const SizedBox(height: AppMetrics.spaceMd),
                TextFormField(
                  controller: _objective,
                  enabled: !_saving,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: '具体目标（可选）'),
                ),
              ],
              if (widget.row['kind'] == 'CREATE') ...[
                const SizedBox(height: AppMetrics.spaceMd),
                TextFormField(
                  key: const Key('plan-item-location'),
                  controller: _location,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: '地点（可选）'),
                ),
              ],
              const SizedBox(height: AppMetrics.spaceMd),
              TextFormField(
                controller: _date,
                enabled: !_saving,
                decoration: InputDecoration(
                  labelText: '计划日期',
                  hintText: 'YYYY-MM-DD',
                  suffixIcon: IconButton(
                    tooltip: '选择日期',
                    icon: const Icon(
                      Icons.calendar_today_outlined,
                      size: AppMetrics.iconMd,
                    ),
                    onPressed: _saving
                        ? null
                        : () async {
                            final initial =
                                DateTime.tryParse(_date.text) ?? DateTime.now();
                            final selected = await showDatePicker(
                              context: context,
                              initialDate: initial,
                              firstDate: DateTime(1900),
                              lastDate: DateTime(9999, 12, 31),
                            );
                            if (selected != null && mounted) {
                              _date.text =
                                  '${selected.year.toString().padLeft(4, '0')}-${AssistantScheduleCard._two(selected.month)}-${AssistantScheduleCard._two(selected.day)}';
                            }
                          },
                  ),
                ),
                validator: (value) {
                  try {
                    validateScheduledDate(value!.trim());
                    return null;
                  } on ArgumentError {
                    return '请输入有效的 YYYY-MM-DD 日期';
                  }
                },
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              TextFormField(
                controller: _minutes,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '计划分钟数'),
                validator: (value) {
                  final number = int.tryParse(value ?? '');
                  return number == null || number < 1 || number > 1440
                      ? '请填写 1–1440 分钟'
                      : null;
                },
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('固定开始时间'),
                subtitle: const Text('关闭后可在当天自行选择时间'),
                value: _fixed,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _fixed = value),
              ),
              if (_fixed)
                TextFormField(
                  controller: _time,
                  enabled: !_saving,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: '开始时间',
                    hintText: 'HH:mm',
                  ),
                  validator: (value) =>
                      RegExp(
                        r'^(?:[01]\d|2[0-3]):[0-5]\d$',
                      ).hasMatch(value?.trim() ?? '')
                      ? null
                      : '请填写 24 小时制时间，例如 09:30',
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                  child: Text(
                    _error!,
                    style: TextStyle(color: context.appColors.error),
                  ),
                ),
              const SizedBox(height: AppMetrics.spaceXl),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '检查安排中…' : '更新预览'),
              ),
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('返回计划'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
