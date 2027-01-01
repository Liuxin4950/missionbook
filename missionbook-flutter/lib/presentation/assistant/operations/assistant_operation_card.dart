import '../../widgets/app_notice.dart';
import '../../widgets/app_inputs.dart';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_tool_result.dart';
import '../../../application/assistant/assistant_tool_router.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../../domain/rules/mission_misc_rules.dart';
import '../chat/planning_html_preview_page.dart';
import 'assistant_schedule_card.dart';
import 'assistant_tool_row.dart';

export 'assistant_tool_row.dart' show assistantOperationStatusLabel;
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
    this.onOpenLibraryFile,
    this.onExportLibraryFile,
  });

  final AssistantController controller;
  final AssistantOperation operation;
  final void Function(String type, String id) onOpenReference;
  final bool initiallyExpanded;
  final void Function(String fileId, String name)? onOpenLibraryFile;
  final ValueChanged<String>? onExportLibraryFile;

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
    final canonicalName =
        tryResolveToolCall(operation.toolName, operation.input)?.legacyName ??
        operation.toolName;
    if (canonicalName == 'planMissions') {
      return AssistantScheduleCard(
        controller: widget.controller,
        operation: operation,
        initiallyExpanded: widget.initiallyExpanded,
        onOpenReference: widget.onOpenReference,
      );
    }
    return AssistantToolRow(
      sessionId: widget.controller.currentSessionId,
      operation: operation,
      label: assistantToolLabel(operation.toolName, operation.input),
      initiallyExpanded: widget.initiallyExpanded,
      details: _buildDetails,
    );
  }

  Widget _buildDetails(BuildContext context) {
    final operation = widget.operation;
    final resolved = tryResolveToolCall(operation.toolName, operation.input);
    final canonicalName = resolved?.legacyName ?? operation.toolName;
    final libraryReceipt =
        libraryToolNames.contains(canonicalName) &&
            operation.status == AssistantOperationStatus.succeeded
        ? parsePlanningLibraryToolReceipt(operation.output)
        : null;
    final receiptCounts = _receipt?['counts'];
    final skippedCount = operation.historyExcluded.isNotEmpty
        ? operation.historyExcluded.length
        : receiptCounts is Map
        ? (receiptCounts['skipped'] as int? ?? 0)
        : 0;
    final waiting =
        operation.status == AssistantOperationStatus.waitingConfirmation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!operation.isWrite) ...[
          if (waiting) const Text('查询应用数据需要确认，结果会提供给当前模型。'),
          if (operation.input.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
              child: SelectableText(
                jsonEncode(operation.input),
                style: AppTypography.codeStyle(context),
              ),
            ),
          if (waiting)
            _WaitingActions(
              confirmLabel: '允许查询',
              onCancel: () =>
                  widget.controller.cancelProposal(operation.callId),
              onConfirm: () => _confirm(context),
            ),
        ] else if (_editing && waiting)
          AssistantProposalEditor(
            operation: operation,
            onSave: (input) {
              final error = widget.controller.updateProposal(
                operation.callId,
                input,
              );
              if (error == null && mounted) setState(() => _editing = false);
              return error;
            },
            onCancel: () => setState(() => _editing = false),
          )
        else ...[
          if (operation.status == AssistantOperationStatus.cancelled)
            const Padding(
              padding: EdgeInsets.only(bottom: AppMetrics.spaceSm),
              child: Text('本次操作已取消，未写入数据'),
            ),
          ..._summaryRows(operation),
          ..._historySummary(operation, skippedCount),
          if (waiting)
            _WaitingActions(
              onEdit: assistantEditableKeys(operation).isNotEmpty
                  ? () => setState(() => _editing = true)
                  : null,
              onCancel: () =>
                  widget.controller.cancelProposal(operation.callId),
              onConfirm: () => _confirm(context),
            ),
        ],
        if (operation.status == AssistantOperationStatus.unknown)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceSm,
              children: [
                FilledButton.icon(
                  onPressed: () =>
                      widget.controller.resolveUnknownOutcome(operation.callId),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('按真实记录核对结果'),
                ),
                OutlinedButton(
                  key: ValueKey('outcome-ack-committed-${operation.callId}'),
                  onPressed: () => widget.controller.acknowledgeUnknownOutcome(
                    operation.callId,
                    committed: true,
                  ),
                  child: const Text('已生效，继续'),
                ),
                OutlinedButton(
                  key: ValueKey(
                    'outcome-ack-not-committed-${operation.callId}',
                  ),
                  onPressed: () => widget.controller.acknowledgeUnknownOutcome(
                    operation.callId,
                    committed: false,
                  ),
                  child: const Text('未生效，解锁'),
                ),
              ],
            ),
          ),
        if (!waiting && (operation.output != null || operation.error != null))
          if (libraryReceipt != null)
            AssistantPlanningLibraryResultCard(
              controller: widget.controller,
              input: operation.input,
              scope: planningLibraryScope(operation.toolName, operation.input),
              receipt: libraryReceipt,
              onOpenLibraryFile: widget.onOpenLibraryFile,
              onExportLibraryFile: widget.onExportLibraryFile,
            )
          else
            _ResultDetails(
              decoded: _receipt,
              operation: operation,
              onOpenReference: widget.onOpenReference,
            ),
      ],
    );
  }

  void _confirm(BuildContext context) {
    final error = widget.controller.confirmProposal(widget.operation.callId);
    if (error != null && mounted) {
      showAppNotice(context, error);
    }
  }

  List<Widget> _historySummary(AssistantOperation operation, int skippedCount) {
    final canonicalName =
        tryResolveToolCall(operation.toolName, operation.input)?.legacyName ??
        operation.toolName;
    if (canonicalName != 'completeHistory') {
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
          headerHorizontalPadding: 0,
          headerVerticalPadding: AppMetrics.spaceXs,
          childrenPadding: const EdgeInsets.only(top: AppMetrics.spaceSm),
          title: const Text('查看本批任务'),
          children: [_historyList(operation.historyMissions)],
        ),
      if (operation.historyExcluded.isNotEmpty)
        AppExpansionTile(
          insetHeader: false,
          headerHorizontalPadding: 0,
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
    final resolved = tryResolveToolCall(operation.toolName, operation.input);
    final canonicalName = resolved?.legacyName ?? operation.toolName;
    final canonicalInput = resolved?.input ?? operation.input;
    const headerOnlyTargetTitles = {
      'writeNote',
      'saveSkill',
      'evaluateSkillOutcome',
      'createPlanningFile',
      'appendPlanningFile',
      'replacePlanningFile',
      'startPlanningGoal',
      'updatePlanningGoal',
      'verifyPlanningGoal',
      'blockPlanningGoal',
    };
    if (operation.targetTitle != null &&
        !headerOnlyTargetTitles.contains(canonicalName)) {
      rows.add((
        switch (canonicalName) {
          'manageMemory' => '所选记忆',
          'manageGoal' ||
          'manageGoalNode' ||
          'updateAssistantPersona' ||
          'rollbackAssistantPersona' ||
          'inspectPlanningPage' ||
          'delegatePlanningFile' ||
          'deletePlanningFile' ||
          'deleteRecord' ||
          'forgetNote' ||
          'manageSkill' => '影响范围',
          'createGoalOutline' => '导入范围',
          'updateGoal' => '目标',
          'updateGoalNode' => '节点',
          'loadSkill' || 'getAssistantPersona' => '读取内容',
          _ => '操作对象',
        },
        operation.targetTitle!,
      ));
    }
    if (before != null) {
      rows.add(('任务', before.mission.title));
    }
    if (before != null &&
        ['rescheduleMission', 'updateMission'].contains(canonicalName)) {
      rows.add((
        '原安排',
        '${before.schedule.scheduledDate} · ${before.schedule.plannedDurationMinutes} 分钟',
      ));
    }
    if (canonicalName == 'manageGoal') {
      rows.add((
        '操作',
        switch (canonicalInput['action']) {
          final action when goalMaintenanceAction(action) != null =>
            goalMaintenanceLabel(goalMaintenanceAction(action)!),
          'dropped' => '放弃目标，保留历史',
          'paused' => '搁置目标',
          'active' => '恢复目标',
          'achieved' => '标记已达成',
          _ => '未知操作',
        },
      ));
    }
    if (canonicalName == 'deletePlanningFile') {
      rows.add(('影响', '永久删除本机资料库副本和提取正文，保留原文件和对话记录'));
    }
    if (operation.toolName == 'planningSchedule') {
      final rule = PlanningScheduledTask.describeProposal(canonicalInput);
      if (rule != null) rows.add(('触发时间', rule));
      if (canonicalInput['enabled'] case final bool enabled) {
        rows.add(('调整为', enabled ? '启用' : '暂停'));
      }
      if (canonicalInput['prompt'] case final String prompt) {
        rows.add(('到时执行', prompt));
      }
    }
    final labels = {
      'name': canonicalName == 'updateAssistantPersona' ? '助手名称' : '文件名',
      'fileId': '资料编号',
      'revisionId': '目标版本',
      'page': '页码',
      'offset': '起始位置',
      'question': '提问内容',
      'request': '处理要求',
      'position': '阅读位置',
      'label': '书签说明',
      'executionBasis': '用户授权原话',
      'document': '读取文档',
      'includeHistory': '包含历史版本',
      'userAddress': '对我的称呼',
      'rolePreset': '预设角色',
      'rolePrompt': '角色定位',
      'replyStylePreset': '预设风格',
      'replyStylePrompt': '回答风格',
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
      'origin': '来源权威',
      'expectedOutcome': '预期变化',
      'outcomeStatus': '验证结果',
      'expiresAt': '适用期限',
      'closing': '阶段收尾总结',
    };
    for (final entry in operation.input.entries) {
      final label = labels[entry.key];
      final value = entry.value;
      if (label != null && value != null && value is! List) {
        final display = switch (entry.key) {
          'rolePrompt' || 'replyStylePrompt' when value == '' => '恢复预设',
          'userAddress' when value == '' => '清空',
          'rolePreset' =>
            AssistantRole.values
                    .where((role) => role.name == value)
                    .firstOrNull
                    ?.label ??
                '$value',
          'replyStylePreset' =>
            AssistantReplyStyle.values
                    .where((style) => style.name == value)
                    .firstOrNull
                    ?.label ??
                '$value',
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
      final hasStructured = steps.any((step) => step is Map);
      if (hasStructured) {
        final formatted = [
          for (final step in steps)
            if (step is Map)
              '${step['title'] ?? step['id'] ?? '未命名步骤'}（${switch (step['status']) {
                'done' => '已完成',
                'inProgress' => '进行中',
                'failed' => '需返工',
                'pending' => '待处理',
                final other => '$other',
              }}）'
            else
              '$step',
        ];
        rows.add(('行动步骤', formatted.join('\n')));
      } else {
        rows.add(('行动步骤', steps.join(' → ')));
      }
    }
    if (canonicalName == 'cancelMission') {
      rows.add(('影响', '保留排期和方案；不新增执行或失败事实'));
    }
    if (canonicalName == 'retryMission') {
      rows.add(('影响', '创建关联的新尝试，保留原任务的结果、记录及材料要求'));
    }
    if (canonicalName == 'createGoalOutline') {
      final nodes = AssistantGoalOutline.rows(operation.input);
      final paths = <String, String>{};
      final counts = <String?, int>{};
      for (final node in nodes) {
        final key = node['key'] is String ? node['key'] as String : null;
        final parent = node['parentKey'] is String
            ? node['parentKey'] as String
            : null;
        final number = counts.update(
          parent,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        final path = parent == null || paths[parent] == null
            ? '$number'
            : '${paths[parent]}.$number';
        if (key != null) {
          paths[key] = path;
        }
        rows.add((
          path,
          '${node['title'] ?? '未命名节点'}${node['description'] == null || node['description'] == '' ? '' : '\n${node['description']}'}',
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
