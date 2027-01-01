import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:dsh_client/dsh_client.dart' as dsh;
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_date_picker.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';

/// 定时任务分类标签。
enum PlanningScheduleTab { planning, development }

/// 规划模式与开发环境（DSH）统一查看与管理定时任务的响应式页面。
class PlanningSchedulesPage extends StatefulWidget {
  const PlanningSchedulesPage({
    super.key,
    required this.controller,
    this.development,
    this.embedded = false,
    this.initialTab = PlanningScheduleTab.planning,
  });

  final AssistantController controller;
  final DevelopmentModeController? development;
  final bool embedded;
  final PlanningScheduleTab initialTab;

  @override
  State<PlanningSchedulesPage> createState() => _PlanningSchedulesPageState();
}

class _PlanningSchedulesPageState extends State<PlanningSchedulesPage>
    with SingleTickerProviderStateMixin {
  List<dsh.ScheduleTask> _dshTasks = const [];
  bool _loadingDsh = false;
  String? _dshError;
  String? _busyTaskId;
  late PlanningScheduleTab _tab =
      widget.initialTab == PlanningScheduleTab.development &&
          widget.development != null
      ? PlanningScheduleTab.development
      : PlanningScheduleTab.planning;
  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
    initialIndex: _tab == PlanningScheduleTab.development ? 1 : 0,
  )..addListener(_onTabChanged);

  PlanningScheduleService? get _service => widget.controller.planningSchedules;

  dsh.DshClient? _lastDevClient;

  @override
  void initState() {
    super.initState();
    _lastDevClient = widget.development?.client;
    _service?.addListener(_onChanged);
    final service = _service;
    if (service != null && !service.loaded && service.error == null) {
      unawaited(service.start());
    }
    widget.development?.addListener(_onDevChanged);
    unawaited(_refreshDsh());
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _service?.removeListener(_onChanged);
    widget.development?.removeListener(_onDevChanged);
    super.dispose();
  }

  void _onTabChanged() {
    final next = _tabController.index == 1
        ? PlanningScheduleTab.development
        : PlanningScheduleTab.planning;
    if (next == _tab || !mounted) return;
    setState(() => _tab = next);
    if (next == PlanningScheduleTab.development &&
        widget.development?.client != null &&
        _dshTasks.isEmpty &&
        !_loadingDsh) {
      unawaited(_refreshDsh());
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onDevChanged() {
    final nextClient = widget.development?.client;
    if (identical(nextClient, _lastDevClient)) return;
    _lastDevClient = nextClient;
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
    final created = await showAppDialog<bool>(
      context: context,
      builder: (_) => _PlanningScheduleDialog(
        service: service,
        controller: widget.controller,
        sessionId: widget.controller.currentSessionId ?? 'default',
      ),
    );
    if (created == true && mounted) {
      showAppNotice(context, '已创建规划定时任务');
    }
  }

  Future<void> _openEditDialog(PlanningScheduledTask task) async {
    final service = _service;
    if (service == null) return;
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (_) => _PlanningScheduleDialog(
        service: service,
        controller: widget.controller,
        sessionId: task.sessionId,
        existing: task,
      ),
    );
    if (saved == true && mounted) {
      showAppNotice(context, '已更新规划定时任务');
    }
  }

  Future<void> _runNow(PlanningScheduledTask task) async {
    final service = _service;
    if (service == null || _busyTaskId != null) return;
    setState(() => _busyTaskId = task.id);
    try {
      await service.runNow(task.id);
      if (mounted) {
        showAppNotice(context, '已立即投递「${task.title}」');
      }
    } catch (error) {
      if (mounted) {
        showAppNotice(context, userErrorMessage(error, fallback: '投递失败'));
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _confirmDeletePlanningTask(PlanningScheduledTask task) async {
    final service = _service;
    if (service == null) return;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除定时任务？',
      message: '确定删除「${task.title}」吗？删除后不会再自动触发。',
      cancelText: '保留',
      confirmText: '删除',
      destructive: true,
    );
    if (confirmed && mounted) {
      await _changeTask(() => service.delete(task.id, expected: task));
    }
  }

  Future<void> _changeTask(Future<void> Function() change) async {
    try {
      await change();
    } catch (error) {
      if (mounted) {
        showAppNotice(context, userErrorMessage(error, fallback: '修改定时任务失败'));
      }
    }
  }

  Future<void> _runDshTask(dsh.ScheduleTask task) async {
    final client = widget.development?.client;
    if (client == null || _busyTaskId != null) return;
    setState(() => _busyTaskId = task.id);
    try {
      await client.runScheduledTask(task);
      if (mounted) {
        showAppNotice(context, '已触发开发定时任务「${task.title}」');
      }
    } catch (error) {
      if (mounted) {
        showAppNotice(context, userErrorMessage(error, fallback: '触发失败'));
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _deleteDshTask(dsh.ScheduleTask task) async {
    final client = widget.development?.client;
    if (client == null || _busyTaskId != null) return;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除开发定时任务？',
      message: '确定删除「${task.title}」吗？',
      cancelText: '保留',
      confirmText: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyTaskId = task.id);
    try {
      await client.deleteSchedule(task);
      await _refreshDsh();
    } catch (error) {
      if (mounted) {
        showAppNotice(context, userErrorMessage(error, fallback: '删除失败'));
      }
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    final tasks = service?.tasks ?? const <PlanningScheduledTask>[];
    final devClient = widget.development?.client;
    final enabledCount = tasks.where((task) => task.enabled).length;

    final planningSection = AppSettingsSection(
      title: '规划模式定时任务',
      help: '按设定时间自动将指令投递到规划会话队列；停机错过多次时仅合并投递一次。',
      child: service == null
          ? const AppSettingsRow(
              icon: Icons.schedule_send_outlined,
              title: '规划定时任务未启用',
              help: '当前环境未启用规划定时任务服务',
              enabled: false,
            )
          : service.error != null
          ? AppSettingsRow(
              icon: Icons.refresh_outlined,
              title: service.error!,
              value: '重试',
              onTap: service.start,
            )
          : !service.loaded
          ? const AppSettingsRow(
              icon: Icons.schedule_outlined,
              title: '正在读取定时任务',
            )
          : AppSettingsCardColumn(
              children: [
                AppSettingsRow(
                  key: const Key('planning-schedule-create-row'),
                  icon: Icons.add_alarm_outlined,
                  title: '新建规划定时任务',
                  help: '按设定时间自动发送指令；也可在对话中直接让规划助手创建',
                  value: tasks.isEmpty
                      ? '暂无任务'
                      : '$enabledCount 个启用 / ${tasks.length} 个',
                  onTap: _openCreateDialog,
                ),
                if (tasks.isEmpty)
                  const AppSettingsRow(
                    icon: Icons.inbox_outlined,
                    title: '还没有规划定时任务',
                    help: '点击上方「新建规划定时任务」，或在对话中直接让规划助手帮你创建',
                  )
                else
                  for (final task in tasks)
                    _PlanningScheduleCard(
                      task: task,
                      busy: _busyTaskId == task.id,
                      onToggle: (v) =>
                          _changeTask(() => service.setEnabled(task.id, v)),
                      onEdit: () => _openEditDialog(task),
                      onRunNow: () => _runNow(task),
                      onDelete: () => _confirmDeletePlanningTask(task),
                    ),
              ],
            ),
    );
    final developmentSection = AppSettingsSection(
      title: '开发环境（DSH）定时任务',
      help: '开发环境未连接时仅展示状态；启动开发模式后可同步查看与管理 DSH 托管的定时任务。',
      child: AppSettingsCardColumn(
        children: [
          AppSettingsRow(
            icon: Icons.dns_outlined,
            title: 'DSH 实例',
            help: devClient == null
                ? '启动开发模式并连接 DSH 后，可查看与管理其托管的定时任务'
                : '已连接当前 DSH 实例的定时任务目录',
            value: devClient == null
                ? '未连接'
                : _loadingDsh
                ? '读取中…'
                : '已连接 · ${_dshTasks.length} 个任务',
            trailing: devClient == null
                ? null
                : IconButton(
                    tooltip: '刷新 DSH 定时任务',
                    onPressed: _loadingDsh ? null : _refreshDsh,
                    icon: const Icon(
                      Icons.refresh_rounded,
                      size: AppMetrics.iconMd,
                    ),
                  ),
          ),
          if (_dshError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.rowHorizontalInset,
                vertical: AppMetrics.spaceSm,
              ),
              child: Text(
                _dshError!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
              ),
            )
          else if (_loadingDsh)
            const Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppMetrics.rowHorizontalInset,
                vertical: AppMetrics.spaceMd,
              ),
              child: LinearProgressIndicator(),
            )
          else if (devClient != null && _dshTasks.isEmpty)
            const AppSettingsRow(
              icon: Icons.inbox_outlined,
              title: '暂无 DSH 定时任务',
              help: '当前 DSH 实例没有托管的定时任务',
            )
          else
            for (final task in _dshTasks)
              _DshScheduleCard(
                task: task,
                busy: _busyTaskId == task.id,
                onRunNow: () => _runDshTask(task),
                onDelete: () => _deleteDshTask(task),
              ),
        ],
      ),
    );
    final showTabs = widget.development != null;
    final horizontalPadding = AppLayout.horizontalPadding(context);

    final content = PageContentFrame(
      maxWidth: AppLayout.settingsMaxWidth,
      child: showTabs
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    AppMetrics.spaceSm,
                    horizontalPadding,
                    0,
                  ),
                  child: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: [
                      Tab(
                        key: const Key('schedules-tab-planning'),
                        text: tasks.isEmpty ? '规划模式' : '规划模式 (${tasks.length})',
                      ),
                      Tab(
                        key: const Key('schedules-tab-development'),
                        text: devClient == null
                            ? '开发环境（DSH）'
                            : '开发环境（DSH · ${_dshTasks.length}）',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: AppLayout.pagePadding(context),
                    children: [
                      _tab == PlanningScheduleTab.planning
                          ? planningSection
                          : developmentSection,
                    ],
                  ),
                ),
              ],
            )
          : ListView(
              padding: AppLayout.pagePadding(context),
              children: [planningSection],
            ),
    );
    if (widget.embedded) return content;

    return Scaffold(
      appBar: AppTopBar(
        title: '定时任务',
        maxContentWidth: AppLayout.settingsMaxWidth,
        actions: [
          if (service != null && _tab == PlanningScheduleTab.planning)
            IconButton(
              key: const Key('planning-schedule-add-button'),
              tooltip: '新建规划定时任务',
              icon: const Icon(Icons.add_alarm_outlined),
              onPressed: _openCreateDialog,
            ),
          if (devClient != null && _tab == PlanningScheduleTab.development)
            IconButton(
              tooltip: '刷新 DSH 定时任务',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _loadingDsh ? null : _refreshDsh,
            ),
        ],
      ),
      body: content,
    );
  }
}

class _PlanningScheduleCard extends StatefulWidget {
  const _PlanningScheduleCard({
    required this.task,
    required this.busy,
    required this.onToggle,
    required this.onEdit,
    required this.onRunNow,
    required this.onDelete,
  });

  final PlanningScheduledTask task;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          icon: Icons.schedule_send_outlined,
          title: task.title,
          help: '${task.scheduleSummary}\n触发指令：${task.prompt}',
          value: '下次 ${_formatLocal(task.nextRunAt)}',
          trailing: Switch(
            value: task.enabled,
            onChanged: widget.busy ? null : widget.onToggle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.rowHorizontalInset,
            0,
            AppMetrics.rowHorizontalInset,
            AppMetrics.spaceSm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                task.scheduleSummary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  TextButton.icon(
                    key: Key('schedule-edit-${task.id}'),
                    onPressed: widget.busy ? null : widget.onEdit,
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('编辑'),
                  ),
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
                        _showHistory ? Icons.expand_less_rounded : Icons.history,
                        size: AppMetrics.iconSm,
                      ),
                      label: Text('历史 (${task.history.length})'),
                    ),
                  TextButton.icon(
                    onPressed: widget.busy ? null : widget.onDelete,
                    style: AppTheme.textActionStyle(
                      foregroundColor: colors.error,
                    ),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_showHistory && task.history.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.rowHorizontalInset,
              0,
              AppMetrics.rowHorizontalInset,
              AppMetrics.spaceSm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
            ),
          ),
      ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          icon: Icons.event_repeat_outlined,
          title: task.title,
          help: task.prompt,
          value: task.active ? '启用中' : '已结束',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.rowHorizontalInset,
            0,
            AppMetrics.rowHorizontalInset,
            AppMetrics.spaceSm,
          ),
          child: Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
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
                  style: AppTheme.textActionStyle(
                    foregroundColor: colors.error,
                  ),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('删除'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PlanningScheduleDialog extends StatefulWidget {
  const _PlanningScheduleDialog({
    required this.service,
    required this.controller,
    required this.sessionId,
    this.existing,
  });

  final PlanningScheduleService service;
  final AssistantController controller;
  final String sessionId;
  final PlanningScheduledTask? existing;

  @override
  State<_PlanningScheduleDialog> createState() =>
      _PlanningScheduleDialogState();
}

class _PlanningScheduleDialogState extends State<_PlanningScheduleDialog> {
  late final TextEditingController _title;
  late final TextEditingController _prompt;
  late final TextEditingController _interval;
  late String _sessionId;
  late PlanningScheduleKind _kind;
  late TimeOfDay _time;
  late DateTime _date;
  late final Set<int> _weekdays;
  String? _error;
  bool _saving = false;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final defaultOneShot = DateTime.now().add(const Duration(hours: 1));
    final initialAt = existing?.oneShotAt?.toLocal() ?? defaultOneShot;
    _title = TextEditingController(text: existing?.title ?? '');
    _prompt = TextEditingController(text: existing?.prompt ?? '');
    _interval = TextEditingController(
      text: '${existing?.intervalMinutes ?? 60}',
    );
    _sessionId = existing?.sessionId ?? widget.sessionId;
    _kind = existing?.kind ?? PlanningScheduleKind.daily;
    _date = DateTime(initialAt.year, initialAt.month, initialAt.day);
    _time =
        existing != null && (existing.hour != null || existing.minute != null)
        ? TimeOfDay(hour: existing.hour ?? 9, minute: existing.minute ?? 0)
        : TimeOfDay(hour: initialAt.hour, minute: initialAt.minute);
    _weekdays = existing != null && existing.weekdays.isNotEmpty
        ? existing.weekdays.toSet()
        : {1, 3, 5};
  }

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showAppDatePicker(
      context: context,
      initialDate: _date.isBefore(DateTime(now.year, now.month, now.day))
          ? now
          : _date,
      currentDate: now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5, 12, 31),
      title: '选择触发日期',
    );
    if (picked != null && mounted) {
      setState(() => _date = DateTime(picked.year, picked.month, picked.day));
    }
  }

  Future<void> _pickTime() async {
    final picked = await showAppTimePicker(
      context: context,
      initialTime: _time,
    );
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
      final interval =
          _kind == PlanningScheduleKind.after ||
              _kind == PlanningScheduleKind.every
          ? int.tryParse(_interval.text.trim())
          : null;
      final dailyTime =
          _kind == PlanningScheduleKind.daily ||
          _kind == PlanningScheduleKind.weekly;
      final weekdays = _kind == PlanningScheduleKind.weekly
          ? _weekdays.toList()
          : const <int>[];
      final oneShotAt = _kind == PlanningScheduleKind.at
          ? DateTime(
              _date.year,
              _date.month,
              _date.day,
              _time.hour,
              _time.minute,
            )
          : null;
      final existing = widget.existing;
      if (existing != null) {
        await widget.service.update(
          taskId: existing.id,
          expected: existing,
          sessionId: _sessionId,
          title: _title.text,
          prompt: _prompt.text,
          kind: _kind,
          intervalMinutes: interval,
          hour: dailyTime ? _time.hour : null,
          minute: dailyTime ? _time.minute : null,
          weekdays: weekdays,
          oneShotAt: oneShotAt,
        );
      } else {
        await widget.service.create(
          sessionId: _sessionId,
          title: _title.text,
          prompt: _prompt.text,
          kind: _kind,
          intervalMinutes: interval,
          hour: dailyTime ? _time.hour : null,
          minute: dailyTime ? _time.minute : null,
          weekdays: weekdays,
          oneShotAt: oneShotAt,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = userErrorMessage(
            error,
            fallback: _isEditing ? '保存失败，请检查输入' : '创建失败，请检查输入',
          );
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
    final sessionItems = <String, String>{
      for (final item in widget.controller.conversations)
        item.id: item.title.trim().isEmpty ? '未命名会话' : item.title,
    };
    sessionItems.putIfAbsent(
      _sessionId,
      () => _sessionId == 'default' ? '当前默认会话' : _sessionId,
    );

    return AppDialog(
      title: _isEditing ? '编辑规划定时任务' : '新建规划定时任务',
      scrollable: true,
      content: Column(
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
              AppDropdownFormField<String>(
                key: const Key('schedule-session-picker'),
                initialValue: _sessionId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '目标会话'),
                items: [
                  for (final entry in sessionItems.entries)
                    DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(
                        entry.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) {
                        if (value != null) setState(() => _sessionId = value);
                      },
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
                    PlanningScheduleKind.at,
                  ])
                    ChoiceChip(
                      key: Key('schedule-kind-${kind.name}'),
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
                if (_kind == PlanningScheduleKind.at) ...[
                  OutlinedButton.icon(
                    key: const Key('schedule-pick-date'),
                    onPressed: _saving ? null : _pickDate,
                    icon: const Icon(
                      Icons.calendar_today_outlined,
                      size: AppMetrics.iconSm,
                    ),
                    label: Text(
                      '触发日期：${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                OutlinedButton.icon(
                  key: const Key('schedule-pick-time'),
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
