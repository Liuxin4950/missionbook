import '../../widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../../application/assistant/fixed_schedule_import.dart';
import '../../../application/assistant/missionbook_bridge.dart';
import '../../../application/assistant/bridge_business.dart';
import '../operations/assistant_operation_card.dart' show assistantToolLabel;
import '../../../core/theme/app_tokens.dart';
import '../../widgets/app_sheets.dart';

/// Shared by the native transcript and the full DSH surface.
class DevelopmentReview extends StatelessWidget {
  const DevelopmentReview({
    super.key,
    required this.bridge,
    required this.child,
  });
  final MissionBookBridge bridge;
  final Widget child;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: bridge,
    child: child,
    builder: (context, child) {
      final plan = bridge.pending;
      final unresolved = bridge.uncertainProposal;
      return Column(
        children: [
          Expanded(child: child!),
          if (plan != null)
            Material(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        plan.business == null
                            ? 'DSH · ${plan.schedule!.items.length} 项固定任务待确认'
                            : 'DSH · ${assistantToolLabel(plan.business!.name, plan.business!.input)}待确认',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: bridge.saving
                          ? null
                          : () => _review(context, plan),
                      child: Text(plan.business == null ? '查看安排' : '核对操作'),
                    ),
                  ],
                ),
              ),
            ),
          if (unresolved != null)
            Material(
              color: Theme.of(context).colorScheme.errorContainer,
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'DSH 写入结果未确认，请先核对应用数据',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: bridge.saving
                          ? null
                          : () => _reconcile(context, unresolved),
                      child: const Text('核对结果'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _reconcile(BuildContext context, BridgeProposal proposal) async {
    final operation = proposal.business;
    final details = operation == null
        ? [
            for (final item in proposal.schedule!.items)
              '${item.schedule.scheduledDate} ${FixedScheduleImport.localTime(item.schedule.fixedStartAt)} ${item.title}',
          ]
        : [
            assistantToolLabel(operation.name, operation.input),
            ?operation.target,
            ..._fields(operation.input),
          ];
    final applied = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('核对未确认的写入'),
        scrollable: true,
        content: Text('请先在应用内核对以下数据。确认结果后将恢复写入权限。\n\n${details.join('\n')}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('稍后核对'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('确认未执行'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认已执行'),
          ),
        ],
      ),
    );
    if (applied == null ||
        !context.mounted ||
        bridge.uncertainProposal != proposal) {
      return;
    }
    bridge.reconcileUnknown(proposal.id, applied: applied);
    showAppNotice(context, applied ? '已标记为已执行' : '已解除阻断，可以重新发起');
  }

  Future<void> _review(BuildContext context, BridgeProposal plan) async {
    final business = plan.business;
    final choice = await showAppBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => business != null
          ? _BusinessSheet(operation: business)
          : SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .68,
                child: Column(
                  children: [
                    Text(
                      '新增 ${plan.schedule!.items.length} 项固定任务 · 上海时间',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView.builder(
                        itemCount: plan.schedule!.items.length,
                        itemBuilder: (context, index) {
                          final item = plan.schedule!.items[index];
                          final schedule = item.schedule;
                          final start = schedule.fixedStartAt!;
                          final end = start.add(
                            Duration(minutes: schedule.plannedDurationMinutes),
                          );
                          final location = item.creation!.mission.location;
                          return ListTile(
                            title: Text(item.title),
                            subtitle: Text(
                              [
                                '${schedule.scheduledDate}  ${FixedScheduleImport.localTime(start)}–${FixedScheduleImport.localTime(end)}',
                                ?location,
                              ].join('\n'),
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(AppMetrics.spaceMd),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppMetrics.spaceMd,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('拒绝导入'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('确认保存'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
    if (choice == null || !context.mounted) return;
    final status = await bridge.review(
      plan,
      approve: choice,
      confirmedQuote: choice ? business?.quote : null,
      confirmDeletion: choice && business?.irreversible == true,
    );
    if (!context.mounted) return;
    showAppNotice(context, switch (status) {
      'queued' => '已加入分析队列',
      'unchanged' => '相同内容已存在',
      'saved' when business != null =>
        '已完成 · ${assistantToolLabel(business.name, business.input)}',
      'blocked' when business != null => '操作未提交，请核对最新数据和操作回执',
      'cancelled' when business != null => '已拒绝操作',
      'saved' => '已保存 ${plan.schedule!.items.length} 项固定任务',
      'blocked' => '日程已发生冲突，本批未保存',
      'cancelled' => '已拒绝导入',
      'expired' => '提案已失效，请重新预览',
      _ => '结果尚未确认，请核对应用数据，勿重复操作',
    });
  }
}

class _BusinessSheet extends StatefulWidget {
  const _BusinessSheet({required this.operation});
  final BusinessProposal operation;
  @override
  State<_BusinessSheet> createState() => _BusinessSheetState();
}

class _BusinessSheetState extends State<_BusinessSheet> {
  bool verified = false;
  bool delete = false;

  @override
  Widget build(BuildContext context) {
    final op = widget.operation;
    final targets = op.targets;
    final memoryItems = op.memoryItems;
    final input = Map<String, Object?>.from(op.input);
    if (op.canonicalName == 'manageMemory') {
      input.remove('items');
      input.remove('selectionId');
    }
    final rows = _fields(input).toList();
    final ready =
        (op.quote == null || verified) && (!op.irreversible || delete);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .78,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          itemCount: rows.length + targets.length + memoryItems.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'DSH · ${assistantToolLabel(op.name, op.input)}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (memoryItems.isEmpty && op.target != null)
                    Text(op.target!),
                  if (targets.isNotEmpty || op.excluded > 0)
                    Text('涉及 ${targets.length} 项任务，排除 ${op.excluded} 项'),
                  if (op.irreversible)
                    Text(
                      op.canonicalName == 'manageMemory'
                          ? '永久删除所选记忆及版本历史'
                          : '永久删除任务、执行记录和材料',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  const Divider(),
                ],
              );
            }
            if (index <= rows.length) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(rows[index - 1]),
              );
            }
            if (index <= rows.length + targets.length) {
              final row = targets[index - rows.length - 1];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(row.mission.title),
                subtitle: Text(
                  '${row.schedule.scheduledDate} · ${row.mission.id}',
                ),
              );
            }
            if (index <= rows.length + targets.length + memoryItems.length) {
              final item =
                  memoryItems[index - rows.length - targets.length - 1];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${item['itemId']} · ${item['topic'] ?? '未分类'}'),
                subtitle: Text(
                  '${item['layer'] ?? ''}${item['layer'] == null ? '' : ' · '}'
                  '${item['content'] ?? ''}'
                  '${item['contentTruncated'] == true ? '…（正文已截断）' : ''}',
                ),
              );
            }
            return Column(
              children: [
                const Divider(),
                if (op.quote case final quote?)
                  CheckboxListTile(
                    value: verified,
                    title: const Text('我确认这是我的原话，且内容属实'),
                    subtitle: Text(quote),
                    onChanged: (v) => setState(() => verified = v == true),
                  ),
                if (op.irreversible)
                  CheckboxListTile(
                    value: delete,
                    title: const Text('我已核对范围，确认永久删除且无法恢复'),
                    onChanged: (v) => setState(() => delete = v == true),
                  ),
                const SizedBox(height: AppMetrics.spaceSm),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('拒绝操作'),
                    ),
                    FilledButton(
                      onPressed: ready
                          ? () => Navigator.pop(context, true)
                          : null,
                      child: Text(op.irreversible ? '永久删除' : '确认执行'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Iterable<String> _fields(Object? value, [String prefix = '']) sync* {
  if (value is Map && value.isNotEmpty) {
    for (final entry in value.entries) {
      yield* _fields(entry.value, '$prefix${_labels[entry.key] ?? entry.key} ');
    }
  } else if (value is List && value.isNotEmpty) {
    for (final (i, v) in value.indexed) {
      yield* _fields(v, '$prefix${i + 1} · ');
    }
  } else {
    yield '$prefix${value == null || value == '' ? '（空）' : value}';
  }
}

const _labels = {
  'title': '名称',
  'description': '说明',
  'why': '原因',
  'steps': '步骤',
  'notes': '备注',
  'objective': '具体目标',
  'content': '正文',
  'type': '类型',
  'action': '动作',
  'layer': '记忆层',
  'basis': '依据',
  'statement': '原话',
  'report': '执行结果',
  'completed': '已完成',
  'occurrenceDate': '实际日期',
  'actualStart': '实际开始',
  'actualEnd': '实际结束',
  'scheduledDate': '计划日期',
  'plannedMinutes': '时长（分钟）',
  'fixedStartLocal': '开始时刻',
  'timePolicy': '时间方式',
  'location': '地点',
  'items': '条目',
  'goalId': '目标编号',
  'missionId': '任务编号',
  'recordId': '记录编号',
  'missionIds': '任务编号',
  'nodeId': '节点编号',
  'beforeDate': '早于日期',
  'afterDate': '起始日期',
  'kind': '操作',
  'all': '全部任务',
  'phase': '任务阶段',
  'executionBasis': '执行依据',
  'intent': '意图',
};
