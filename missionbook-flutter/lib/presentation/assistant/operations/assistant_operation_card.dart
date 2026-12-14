import '../../widgets/app_inputs.dart';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/rules/mission_misc_rules.dart';
import 'assistant_schedule_card.dart';
import 'assistant_outline_editor.dart';
import '../../../application/assistant/assistant_goal_outline.dart';
import '../../../core/theme/app_tokens.dart';
import '../../widgets/app_expansion.dart';

part 'assistant_operation_result.dart';
part 'assistant_proposal_editor.dart';

class AssistantOperationCard extends StatefulWidget {
  const AssistantOperationCard({
    super.key,
    required this.controller,
    required this.operation,
    required this.onOpenReference,
    this.initiallyExpanded = false,
  });

  final AssistantController controller;
  final AssistantOperation operation;
  final void Function(String type, String id) onOpenReference;
  final bool initiallyExpanded;

  @override
  State<AssistantOperationCard> createState() => _AssistantOperationCardState();
}

class _AssistantOperationCardState extends State<AssistantOperationCard> {
  bool _editing = false;
  String? _parsedOutput;
  Map<String, Object?>? _decodedOutput;
  bool _parsed = false;

  Map<String, Object?>? get _receipt {
    final output = widget.operation.output;
    if (!_parsed || !identical(output, _parsedOutput)) {
      _parsed = true;
      _parsedOutput = output;
      _decodedOutput = _ResultDetails._decode(output);
    }
    return _decodedOutput;
  }

  @override
  Widget build(BuildContext context) {
    final operation = widget.operation;
    final receiptCounts = _receipt?['counts'];
    final skippedCount = operation.historyExcluded.isNotEmpty
        ? operation.historyExcluded.length
        : receiptCounts is Map
        ? (receiptCounts['skipped'] as int? ?? 0)
        : 0;
    if (operation.toolName == 'planMissions') {
      return AssistantScheduleCard(
        controller: widget.controller,
        operation: operation,
        onOpenReference: widget.onOpenReference,
      );
    }
    if (!operation.isWrite) {
      if (operation.status == AssistantOperationStatus.waitingConfirmation) {
        return Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceLg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(operation: operation),
                  const SizedBox(height: AppMetrics.spaceSm),
                  const Text('询问权限下，查询应用数据也需要你确认。查询结果会提供给当前模型。'),
                  if (operation.input.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppMetrics.spaceSm,
                      ),
                      child: Text(jsonEncode(operation.input)),
                    ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: AppMetrics.spaceSm,
                    children: [
                      TextButton(
                        onPressed: () =>
                            widget.controller.cancelProposal(operation.callId),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            widget.controller.confirmProposal(operation.callId),
                        child: const Text('允许查询'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return _ReadResultCard(
        decoded: _receipt,
        operation: operation,
        onOpenReference: widget.onOpenReference,
        initiallyExpanded: widget.initiallyExpanded,
      );
    }
    if (operation.status == AssistantOperationStatus.succeeded ||
        operation.status == AssistantOperationStatus.cancelled) {
      return _settledCard(operation, skippedCount);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceLg),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(
            color: operation.status == AssistantOperationStatus.failed
                ? context.appColors.error
                : context.appColors.primary.withValues(alpha: .45),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(operation: operation),
              const SizedBox(height: AppMetrics.spaceMd),
              if (_editing &&
                  operation.status ==
                      AssistantOperationStatus.waitingConfirmation)
                AssistantProposalEditor(
                  operation: operation,
                  onSave: (input) {
                    final error = widget.controller.updateProposal(
                      operation.callId,
                      input,
                    );
                    if (error == null && mounted) {
                      setState(() => _editing = false);
                    }
                    return error;
                  },
                  onCancel: () => setState(() => _editing = false),
                )
              else ...[
                if (const [
                  AssistantOperationStatus.succeeded,
                  AssistantOperationStatus.failed,
                  AssistantOperationStatus.cancelled,
                ].contains(operation.status))
                  AppExpansionTile(
                    insetHeader: false,
                    headerPadding: const EdgeInsets.symmetric(
                      vertical: AppMetrics.spaceXs,
                    ),
                    childrenPadding: EdgeInsets.zero,
                    title: Text(
                      operation.missionBefore?.mission.title ??
                          operation.targetTitle ??
                          '操作详情',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    children: _summaryRows(operation),
                  )
                else
                  ..._summaryRows(operation),
                ..._historySummary(operation, skippedCount),
                if (operation.status ==
                    AssistantOperationStatus.waitingConfirmation)
                  _WaitingActions(
                    onEdit: () => setState(() => _editing = true),
                    onCancel: () =>
                        widget.controller.cancelProposal(operation.callId),
                    onConfirm: () {
                      final error = widget.controller.confirmProposal(
                        operation.callId,
                      );
                      if (error != null && mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text(error)));
                      }
                    },
                  ),
              ],
              if (operation.status == AssistantOperationStatus.unknown)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                  child: FilledButton.icon(
                    onPressed: () => widget.controller.resolveUnknownOutcome(
                      operation.callId,
                    ),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('按真实记录核对结果'),
                  ),
                ),
              if (operation.output != null &&
                  operation.status !=
                      AssistantOperationStatus.waitingConfirmation)
                _ResultDetails(
                  decoded: _receipt,
                  operation: operation,
                  onOpenReference: widget.onOpenReference,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settledCard(AssistantOperation operation, int skippedCount) {
    final succeeded = operation.status == AssistantOperationStatus.succeeded;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(color: context.appColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: AppExpansionTile(
        key: PageStorageKey('operation-result-${operation.callId}'),
        initiallyExpanded: widget.initiallyExpanded,
        insetHeader: false,
        headerPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceMd,
          0,
          AppMetrics.spaceMd,
          AppMetrics.spaceMd,
        ),
        leading: Icon(
          succeeded ? Icons.check_circle_outline : Icons.close_rounded,
          size: AppMetrics.iconSm,
          color: succeeded
              ? context.appColors.primary
              : context.appColors.textSecondary,
        ),
        title: _Header(operation: operation, compact: true),
        children: [
          if (!succeeded)
            Padding(
              padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
              child: Text(
                '本次操作已取消，未写入数据',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ..._summaryRows(operation),
          ..._historySummary(operation, skippedCount),
          if (operation.output != null)
            _ResultDetails(
              decoded: _receipt,
              operation: operation,
              onOpenReference: widget.onOpenReference,
            ),
        ],
      ),
    );
  }

  List<Widget> _historySummary(AssistantOperation operation, int skippedCount) {
    if (operation.toolName != 'completeHistory') {
      return const [];
    }
    return [
      const SizedBox(height: AppMetrics.spaceSm),
      Wrap(
        spacing: AppMetrics.spaceSm,
        runSpacing: AppMetrics.spaceSm,
        children: [
          Chip(
            avatar: const Icon(Icons.task_alt, size: AppMetrics.iconSm),
            label: Text(switch (operation.status) {
              AssistantOperationStatus.succeeded =>
                '${_receipt?['completedCount'] ?? 0} 项已补记',
              AssistantOperationStatus.waitingConfirmation =>
                '${operation.historyMissions.length} 项待补记',
              AssistantOperationStatus.running =>
                '${operation.historyMissions.length} 项正在补记',
              AssistantOperationStatus.unknown => '补记结果待核对',
              AssistantOperationStatus.failed => '未能补记',
              AssistantOperationStatus.cancelled => '已取消补记',
            }),
          ),
          if (skippedCount > 0) Chip(label: Text('$skippedCount 项保留原记录')),
        ],
      ),
      if (operation.historyMissions.isNotEmpty)
        AppExpansionTile(
          insetHeader: false,
          headerPadding: const EdgeInsets.symmetric(
            vertical: AppMetrics.spaceXs,
          ),
          childrenPadding: const EdgeInsets.only(top: AppMetrics.spaceSm),
          title: const Text('查看本批任务'),
          children: [_historyList(operation.historyMissions)],
        ),
      if (operation.historyExcluded.isNotEmpty)
        AppExpansionTile(
          insetHeader: false,
          title: const Text('查看跳过原因'),
          children: [_historyList(operation.historyExcluded, skipped: true)],
        ),
    ];
  }

  Widget _historyList(List<MissionDetail> details, {bool skipped = false}) =>
      SizedBox(
        height: details.length < 4 ? details.length * 72.0 : 288,
        child: ListView.builder(
          primary: false,
          itemCount: details.length,
          itemBuilder: (context, index) {
            final detail = details[index];
            final reason = switch (historicalCompletionSkipReason(detail)) {
              'cancelled' => '已取消',
              'already_ended' => '已结束',
              'required_evidence' => '要求材料',
              'optional_evidence' => '需处理可选材料',
              _ => '当前阶段不支持补记',
            };
            return ListTile(
              dense: true,
              title: Text(detail.mission.title),
              subtitle: Text(skipped ? reason : detail.schedule.scheduledDate),
            );
          },
        ),
      );

  List<Widget> _summaryRows(AssistantOperation operation) {
    final rows = <(String, String)>[];
    final before = operation.missionBefore;
    if (operation.targetTitle != null) {
      rows.add((
        operation.toolName == 'manageMemory' ? '所选记忆' : '原名称',
        operation.targetTitle!,
      ));
    }
    if (before != null) {
      rows.add(('任务', before.mission.title));
    }
    if (before != null &&
        ['rescheduleMission', 'updateMission'].contains(operation.toolName)) {
      rows.add((
        '原安排',
        '${before.schedule.scheduledDate} · ${before.schedule.plannedDurationMinutes} 分钟',
      ));
    }
    final labels = {
      'title': '名称',
      'scheduledDate': '新日期',
      'plannedMinutes': '计划分钟',
      'fixedStartLocal': '开始时间',
      'objective': '具体目标',
      'timePolicy': '时间方式',
      'type': '执行动作',
      'minutes': '增加分钟',
      'reason': '原因',
      'report': '用户报告',
      'description': '说明',
      'why': '为什么',
      'notes': '备注',
      'evidenceDeadlineLocal': '材料截止',
      'beforeDate': '早于日期',
      'statement': '补记依据',
      'content': '记录内容',
      'recordId': '记录',
      'missionId': '任务编号',
      'id': '条目编号',
      'occurrenceDate': '实际发生日期',
      'actualStart': '实际开始',
      'actualEnd': '实际结束',
      'basis': '用户依据',
      'completed': '用户完成报告',
      'evidenceDeadlineAt': '补做材料截止',
      'desireLevel': '希望程度',
      'kind': '记忆类型',
      'certainty': '确认性质',
      'expiresAt': '适用期限',
      'closing': '阶段收尾总结',
    };
    for (final entry in operation.input.entries) {
      final label = labels[entry.key];
      final value = entry.value;
      if (label != null && value != null && value is! List) {
        final display = switch (entry.key) {
          'timePolicy' => value == 'FIXED' ? '固定时间' : '自选时间',
          'report' => value == 'COMPLETED' ? '已完成' : '未完成',
          'type' => switch (value) {
            'START' => '开始',
            'PAUSE' => '暂停',
            'RESUME' => '继续',
            'EXTEND' => '延长',
            'END' => '结束',
            _ => '$value',
          },
          _ => '$value',
        };
        rows.add((label, display));
      }
    }
    final steps = operation.input['steps'];
    if (steps is List && steps.isNotEmpty) {
      rows.add(('行动步骤', steps.join(' → ')));
    }
    if (operation.toolName == 'cancelMission') {
      rows.add(('影响', '保留排期和方案；不新增执行或失败事实'));
    }
    if (operation.toolName == 'retryMission') {
      rows.add(('影响', '创建关联的新尝试，保留原任务的结果、记录及材料要求'));
    }
    if (operation.toolName == 'createGoalOutline') {
      final nodes = AssistantGoalOutline.rows(operation.input);
      final paths = <String, String>{};
      final counts = <String?, int>{};
      for (final node in nodes) {
        final parent = node['parentKey'] as String?;
        final number = counts.update(
          parent,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        final path = parent == null ? '$number' : '${paths[parent]}.$number';
        paths[node['key'] as String] = path;
        rows.add((
          path,
          '${node['title']}${node['description'] == null || node['description'] == '' ? '' : '\n${node['description']}'}',
        ));
      }
      rows.add(('保存范围', '新建1个目标、${nodes.length}个大纲节点；不创建任务或标记掌握'));
    }
    return [
      for (final row in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 76,
                child: Text(
                  row.$1,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Expanded(
                child: Text(
                  row.$2,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.appColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}
