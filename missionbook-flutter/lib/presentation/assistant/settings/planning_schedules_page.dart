import 'dart:async';

import 'package:dsh_client/dsh_client.dart' as dsh;
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';

/// 规划模式与开发环境（DSH）统一查看与管理定时任务的响应式页面。
class PlanningSchedulesPage extends StatefulWidget {
  const PlanningSchedulesPage({
    super.key,
    required this.controller,
    this.development,
  });

  final AssistantController controller;
  final DevelopmentModeController? development;

  @override
  State<PlanningSchedulesPage> createState() => _PlanningSchedulesPageState();
}

class _PlanningSchedulesPageState extends State<PlanningSchedulesPage> {
  List<dsh.ScheduleTask> _dshTasks = const [];
  bool _loadingDsh = false;
  String? _dshError;
  String? _busyTaskId;

  PlanningScheduleService? get _service => widget.controller.planningSchedules;

  @override
  void initState() {
    super.initState();
    _service?.addListener(_onChanged);
    widget.development?.addListener(_onDevChanged);
    unawaited(_refreshDsh());
  }

  @override
  void dispose() {
    _service?.removeListener(_onChanged);
    widget.development?.removeListener(_onDevChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onDevChanged() {
    if (mounted) {
      unawaited(_refreshDsh());
    }
  }

  Future<void> _refreshDsh() async {
    final client = widget.development?.client;
    if (client == null) {
      if (mounted && (_dshTasks.isNotEmpty || _dshError != null)) {
        setState(() {
          _dshTasks = const [];
          _dshError = null;
          _loadingDsh = false;
        });
      }
      return;
    }
    if (_loadingDsh) return;
    setState(() {
      _loadingDsh = true;
      _dshError = null;
    });
    try {
      final tasks = await client.scheduleCatalog();
      if (!mounted) return;
      setState(() {
        _dshTasks = tasks;
        _loadingDsh = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _dshError = userErrorMessage(error, fallback: '读取开发环境定时任务失败');
        _loadingDsh = false;
      });
    }
  }

  Future<void> _openCreateDialog() async {
    final service = _service;
    if (service == null) return;
    final created = await showDialog<bool>(
      context: context,
      builder: (_) => _CreatePlanningScheduleDialog(
        service: service,
        sessionId: widget.controller.currentSessionId ?? 'default',
      ),
    );
    if (created == true && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已创建规划定时任务')));
    }
  }

  Future<void> _runNow(PlanningScheduledTask task) async {
    final service = _service;
    if (service == null || _busyTaskId != null) return;
    setState(() => _busyTaskId = task.id);
    try {
      await service.runNow(task.id);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已立即投递「${task.title}」')));
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _runDshTask(dsh.ScheduleTask task) async {
    final client = widget.development?.client;
    if (client == null || _busyTaskId != null) return;
    setState(() => _busyTaskId = task.id);
    try {
      await client.runScheduledTask(task);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已触发开发定时任务「${task.title}」')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userErrorMessage(error, fallback: '触发失败'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _deleteDshTask(dsh.ScheduleTask task) async {
    final client = widget.development?.client;
    if (client == null || _busyTaskId != null) return;
    setState(() => _busyTaskId = task.id);
    try {
      await client.deleteSchedule(task);
      await _refreshDsh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userErrorMessage(error, fallback: '删除失败'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final service = _service;
    final tasks = service?.tasks ?? const <PlanningScheduledTask>[];
    final devClient = widget.development?.client;

    return Scaffold(
      appBar: AppTopBar(
        title: '定时任务',
        actions: [
          if (service != null)
            IconButton(
              key: const Key('planning-schedule-add-button'),
              tooltip: '新建规划定时任务',
              icon: const Icon(Icons.add_alarm_outlined),
              onPressed: _openCreateDialog,
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          children: [
            AppSettingsGrid(
              children: [
                AppSettingsSection(
                  title: '规划模式定时任务',
                  child: service == null
                      ? Text(
                          '当前环境未启用规划定时任务服务。',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '按设定时间自动将指令投递到规划会话队列；停机错过多次时仅合并投递一次。',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppMetrics.spaceSm),
                                FilledButton.tonalIcon(
                                  onPressed: _openCreateDialog,
                                  icon: const Icon(
                                    Icons.add_rounded,
                                    size: AppMetrics.iconSm,
                                  ),
                                  label: const Text('新建'),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppMetrics.spaceMd),
                            if (tasks.isEmpty)
                              Container(
                                padding: const EdgeInsets.all(
                                  AppMetrics.spaceLg,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceMuted,
                                  borderRadius: BorderRadius.circular(
                                    AppMetrics.radiusMd,
                                  ),
                                ),
                                child: Text(
                                  '还没有规划定时任务。你可以点右上角新建，或在对话中直接让规划助手帮你创建。',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.textSecondary,
                                  ),
                                ),
                              )
                            else
                              for (var i = 0; i < tasks.length; i++) ...[
                                if (i > 0)
                                  const SizedBox(height: AppMetrics.spaceSm),
                                _PlanningScheduleCard(
                                  task: tasks[i],
                                  busy: _busyTaskId == tasks[i].id,
                                  onToggle: (v) =>
                                      service.setEnabled(tasks[i].id, v),
                                  onRunNow: () => _runNow(tasks[i]),
                                  onDelete: () => service.delete(tasks[i].id),
                                ),
                              ],
                          ],
                        ),
                ),
                AppSettingsSection(
                  title: '开发环境（DSH）定时任务',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              devClient == null
                                  ? '开发环境未连接；启动开发模式后可同步查看与管理 DSH 托管的定时任务。'
                                  : '已连接当前 DSH 实例的定时任务目录。',
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                          if (devClient != null)
                            IconButton(
                              tooltip: '刷新 DSH 定时任务',
                              onPressed: _loadingDsh ? null : _refreshDsh,
                              icon: const Icon(
                                Icons.refresh,
                                size: AppMetrics.iconMd,
                              ),
                            ),
                        ],
                      ),
                      if (_dshError != null) ...[
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text(
                          _dshError!,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ] else if (_loadingDsh) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        const LinearProgressIndicator(),
                      ] else if (devClient != null && _dshTasks.isEmpty) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        Container(
                          padding: const EdgeInsets.all(AppMetrics.spaceLg),
                          decoration: BoxDecoration(
                            color: colors.surfaceMuted,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusMd,
                            ),
                          ),
                          child: Text(
                            '当前 DSH 实例暂无定时任务。',
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ] else
                        for (final task in _dshTasks) ...[
                          const SizedBox(height: AppMetrics.spaceSm),
                          _DshScheduleCard(
                            task: task,
                            busy: _busyTaskId == task.id,
                            onRunNow: () => _runDshTask(task),
                            onDelete: () => _deleteDshTask(task),
                          ),
                        ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanningScheduleCard extends StatefulWidget {
  const _PlanningScheduleCard({
    required this.task,
    required this.busy,
    required this.onToggle,
    required this.onRunNow,
    required this.onDelete,
  });

  final PlanningScheduledTask task;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRunNow;
  final VoidCallback onDelete;

  @override
  State<_PlanningScheduleCard> createState() => _PlanningScheduleCardState();
}

class _PlanningScheduleCardState extends State<_PlanningScheduleCard> {
  bool _showHistory = false;

  String _formatLocal(DateTime? dt) {
    if (dt == null) return '未排程';
    final l = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.month}/${l.day} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final task = widget.task;

    return Container(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.title, style: textTheme.titleSmall),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      '${task.scheduleSummary} · 下次：${_formatLocal(task.nextRunAt)}',
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: task.enabled,
                onChanged: widget.busy ? null : widget.onToggle,
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            task.prompt,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              TextButton.icon(
                onPressed: widget.busy ? null : widget.onRunNow,
                icon: const Icon(
                  Icons.play_arrow_outlined,
                  size: AppMetrics.iconSm,
                ),
                label: const Text('立即运行'),
              ),
              if (task.history.isNotEmpty)
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _showHistory = !_showHistory),
                  icon: Icon(
                    _showHistory ? Icons.expand_less : Icons.history,
                    size: AppMetrics.iconSm,
                  ),
                  label: Text('历史 (${task.history.length})'),
                ),
              TextButton.icon(
                onPressed: widget.busy ? null : widget.onDelete,
                icon: Icon(
                  Icons.delete_outline,
                  size: AppMetrics.iconSm,
                  color: colors.error,
                ),
                label: Text('删除', style: TextStyle(color: colors.error)),
              ),
            ],
          ),
          if (_showHistory && task.history.isNotEmpty) ...[
            const Divider(height: AppMetrics.spaceMd),
            for (final item in task.history.reversed.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
                child: Row(
                  children: [
                    Icon(
                      item.succeeded
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      size: AppMetrics.iconXs,
                      color: item.succeeded ? colors.primary : colors.error,
                    ),
                    const SizedBox(width: AppMetrics.spaceXs),
                    Expanded(
                      child: Text(
                        '${_formatLocal(item.triggeredAt)} · ${item.summary}',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _DshScheduleCard extends StatelessWidget {
  const _DshScheduleCard({
    required this.task,
    required this.busy,
    required this.onRunNow,
    required this.onDelete,
  });

  final dsh.ScheduleTask task;
  final bool busy;
  final VoidCallback onRunNow;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(task.title, style: textTheme.titleSmall)),
              Text(
                task.active ? '启用中' : '已结束',
                style: textTheme.labelSmall?.copyWith(
                  color: task.active ? colors.primary : colors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            task.prompt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            children: [
              TextButton.icon(
                onPressed: busy ? null : onRunNow,
                icon: const Icon(
                  Icons.play_arrow_outlined,
                  size: AppMetrics.iconSm,
                ),
                label: const Text('立即触发'),
              ),
              TextButton.icon(
                onPressed: busy ? null : onDelete,
                icon: Icon(
                  Icons.delete_outline,
                  size: AppMetrics.iconSm,
                  color: colors.error,
                ),
                label: Text('删除', style: TextStyle(color: colors.error)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CreatePlanningScheduleDialog extends StatefulWidget {
  const _CreatePlanningScheduleDialog({
    required this.service,
    required this.sessionId,
  });

  final PlanningScheduleService service;
  final String sessionId;

  @override
  State<_CreatePlanningScheduleDialog> createState() =>
      _CreatePlanningScheduleDialogState();
}

class _CreatePlanningScheduleDialogState
    extends State<_CreatePlanningScheduleDialog> {
  final _title = TextEditingController();
  final _prompt = TextEditingController();
  final _interval = TextEditingController(text: '60');
  PlanningScheduleKind _kind = PlanningScheduleKind.daily;
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  final Set<int> _weekdays = {1, 3, 5};
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final interval = int.tryParse(_interval.text.trim());
      await widget.service.create(
        sessionId: widget.sessionId,
        title: _title.text,
        prompt: _prompt.text,
        kind: _kind,
        intervalMinutes:
            _kind == PlanningScheduleKind.after ||
                _kind == PlanningScheduleKind.every
            ? (interval ?? 60)
            : null,
        hour:
            _kind == PlanningScheduleKind.daily ||
                _kind == PlanningScheduleKind.weekly
            ? _time.hour
            : null,
        minute:
            _kind == PlanningScheduleKind.daily ||
                _kind == PlanningScheduleKind.weekly
            ? _time.minute
            : null,
        weekdays: _kind == PlanningScheduleKind.weekly
            ? (_weekdays.toList()..sort())
            : const [],
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = userErrorMessage(error, fallback: '创建失败，请检查输入');
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    const weekdayLabels = {
      1: '一',
      2: '二',
      3: '三',
      4: '四',
      5: '五',
      6: '六',
      7: '日',
    };

    return AlertDialog(
      title: const Text('新建规划定时任务'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: '任务名称',
                  hintText: '例如：每日晚间进度复盘',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              TextField(
                controller: _prompt,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '触发时发送给规划助手的指令',
                  hintText: '例如：检查今天的任务完成情况并整理明日建议',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              Wrap(
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceSm,
                children: [
                  for (final kind in const [
                    PlanningScheduleKind.daily,
                    PlanningScheduleKind.weekly,
                    PlanningScheduleKind.every,
                    PlanningScheduleKind.after,
                  ])
                    ChoiceChip(
                      label: Text(kind.label),
                      selected: _kind == kind,
                      onSelected: _saving
                          ? null
                          : (_) => setState(() => _kind = kind),
                    ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              if (_kind == PlanningScheduleKind.after ||
                  _kind == PlanningScheduleKind.every)
                TextField(
                  controller: _interval,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _kind == PlanningScheduleKind.after
                        ? '延后分钟数'
                        : '循环间隔（分钟）',
                  ),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: _saving ? null : _pickTime,
                  icon: const Icon(
                    Icons.schedule_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: Text(
                    '触发时间：${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
                  ),
                ),
                if (_kind == PlanningScheduleKind.weekly) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  Wrap(
                    spacing: AppMetrics.spaceXs,
                    runSpacing: AppMetrics.spaceXs,
                    children: [
                      for (final entry in weekdayLabels.entries)
                        FilterChip(
                          label: Text('周${entry.value}'),
                          selected: _weekdays.contains(entry.key),
                          onSelected: _saving
                              ? null
                              : (selected) => setState(() {
                                  if (selected) {
                                    _weekdays.add(entry.key);
                                  } else if (_weekdays.length > 1) {
                                    _weekdays.remove(entry.key);
                                  }
                                }),
                        ),
                    ],
                  ),
                ],
              ],
              if (_error != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  _error!,
                  style: textTheme.bodySmall?.copyWith(color: colors.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
