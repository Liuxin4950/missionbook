import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/goals/goal_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';

/// Planning behavior is user-facing policy, separate from tool permission mode.
class AssistantPlanningSettings extends StatefulWidget {
  const AssistantPlanningSettings({
    super.key,
    required this.controller,
    this.goals,
  });

  final AssistantController controller;
  final GoalService? goals;

  @override
  State<AssistantPlanningSettings> createState() =>
      _AssistantPlanningSettingsState();
}

class _AssistantPlanningSettingsState extends State<AssistantPlanningSettings> {
  bool _saving = false;
  String? _error;

  Future<void> _saveStrategy(AssistantPlanningStrategy strategy) async {
    if (_saving || strategy == widget.controller.planningStrategy) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.savePlanningStrategy(strategy);
    } catch (error) {
      if (mounted) setState(() => _error = '规划策略保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editAuthorization() async {
    if (_saving) return;
    final authorization = await showDialog<AssistantPlanningAuthorization>(
      context: context,
      builder: (_) => _PlanningAuthorizationDialog(
        current: widget.controller.planningAuthorization,
        goals: widget.goals,
      ),
    );
    if (!mounted || authorization == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.savePlanningAuthorization(authorization);
    } catch (error) {
      if (mounted) setState(() => _error = '授权保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _revokeAuthorization() async {
    if (_saving) return;
    final current = widget.controller.planningAuthorization;
    if (current == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.savePlanningAuthorization(
        current.copyWith(revoked: true, updatedAt: DateTime.now().toUtc()),
      );
    } catch (error) {
      if (mounted) setState(() => _error = '撤回授权失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final strategy = widget.controller.planningStrategy;
      final authorization = widget.controller.planningAuthorization;
      final canManage = !_saving && !widget.controller.isBusy;
      return AppSectionCard(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('规划策略', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppMetrics.spaceXs),
            for (final option in AssistantPlanningStrategy.values)
              AppInteractiveSurface(
                key: Key('planning-strategy-${option.name}'),
                semanticsLabel: '${option.label}，${option.description}',
                selected: strategy == option,
                enabled: canManage,
                onTap: canManage
                    ? () => unawaited(_saveStrategy(option))
                    : null,
                child: Row(
                  children: [
                    Icon(
                      strategy == option
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: AppMetrics.iconMd,
                      color: strategy == option
                          ? context.appColors.primary
                          : context.appColors.textSecondary,
                    ),
                    const SizedBox(width: AppMetrics.spaceSm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(option.label),
                          Text(
                            option.description,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.appColors.textSecondary,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: AppMetrics.spaceLg),
            Text('自主调整授权', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              _authorizationSummary(authorization),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              children: [
                OutlinedButton(
                  key: const Key('planning-authorization-edit'),
                  onPressed: canManage ? _editAuthorization : null,
                  child: Text(authorization == null ? '设置授权' : '查看或修改授权'),
                ),
                if (authorization != null && !authorization.revoked)
                  TextButton(
                    key: const Key('planning-authorization-revoke'),
                    onPressed: canManage ? _revokeAuthorization : null,
                    child: const Text('立即撤回'),
                  ),
              ],
            ),
            if (strategy == AssistantPlanningStrategy.autonomous &&
                widget.controller.permissionMode !=
                    AssistantPermissionMode.full)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                child: Text(
                  '还需在“操作权限”中启用完全权限，且授权仍在有效期内，才会自动重排。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                child: Text(
                  _error!,
                  key: const Key('planning-settings-error'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.error,
                  ),
                ),
              ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(top: AppMetrics.spaceSm),
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      );
    },
  );

  String _authorizationSummary(AssistantPlanningAuthorization? value) {
    if (value == null) return '未授权。默认由你确认排期提案。';
    final expiry = value.expiresAt;
    final scope = value.goalId == null ? '所有目标与独立任务' : '指定目标';
    final load = value.dailyNewLoadLimitMinutes == null
        ? '未设置每日上限'
        : '每日最多安排 ${value.dailyNewLoadLimitMinutes} 分钟';
    final windows = value.forbiddenWindows.isEmpty
        ? '无禁止时段'
        : '禁止时段 ${value.forbiddenWindows.join('、')}';
    final state = value.revoked
        ? '已撤回'
        : !value.confirmed
        ? '等待确认'
        : expiry != null && !expiry.isAfter(DateTime.now())
        ? '已过期'
        : '已确认';
    final expiryText = expiry == null
        ? '无到期日'
        : '有效至 ${expiry.toLocal().year}-${expiry.toLocal().month.toString().padLeft(2, '0')}-${expiry.toLocal().day.toString().padLeft(2, '0')}';
    return '$state · $scope · $load · $windows · $expiryText。'
        '仅允许调整未开始的自选任务，不会取消或新建任务。';
  }
}

class _PlanningAuthorizationDialog extends StatefulWidget {
  const _PlanningAuthorizationDialog({required this.current, this.goals});

  final AssistantPlanningAuthorization? current;
  final GoalService? goals;

  @override
  State<_PlanningAuthorizationDialog> createState() =>
      _PlanningAuthorizationDialogState();
}

class _PlanningAuthorizationDialogState
    extends State<_PlanningAuthorizationDialog> {
  late DateTime _expiryDate =
      (widget.current?.expiresAt?.toLocal() ??
              DateTime.now().add(const Duration(days: 30)))
          .toLocal();
  late final _loadLimit = TextEditingController(
    text: (widget.current?.dailyNewLoadLimitMinutes ?? 60).toString(),
  );
  late final _forbiddenWindows = TextEditingController(
    text: widget.current?.forbiddenWindows.join(', ') ?? '',
  );
  String? _goalId;
  List<Goal> _availableGoals = const [];
  String? _error;
  late final Future<void> _goalsLoad = _loadGoals();

  Future<void> _loadGoals() async {
    final service = widget.goals;
    if (service == null) return;
    try {
      final goals = await service.reader.findGoals(filter: GoalFilter.current);
      if (!mounted) return;
      setState(() {
        _availableGoals = goals;
        _goalId = widget.current?.goalId;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '目标列表读取失败，可稍后重试');
    }
  }

  @override
  void dispose() {
    _loadLimit.dispose();
    _forbiddenWindows.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiryDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
      helpText: '选择授权到期日',
    );
    if (!mounted || picked == null) return;
    setState(() => _expiryDate = picked);
  }

  void _confirm() {
    final cap = int.tryParse(_loadLimit.text.trim());
    if (cap == null || cap < 1 || cap > 1440) {
      setState(() => _error = '每日安排上限需为 1–1440 分钟');
      return;
    }
    final now = DateTime.now();
    final expiresAt = DateTime(
      _expiryDate.year,
      _expiryDate.month,
      _expiryDate.day,
      23,
      59,
      59,
    ).toUtc();
    if (!expiresAt.isAfter(now.toUtc())) {
      setState(() => _error = '到期日必须晚于当前时间');
      return;
    }
    final windows = _forbiddenWindows.text
        .split(',')
        .map((window) => window.trim())
        .where((window) => window.isNotEmpty)
        .toList();
    final authorization = AssistantPlanningAuthorization(
      id: widget.current?.id ?? const Uuid().v4(),
      goalId: _goalId,
      expiresAt: expiresAt,
      dailyNewLoadLimitMinutes: cap,
      forbiddenWindows: windows,
      confirmed: true,
      sourceText: widget.current?.sourceText,
      updatedAt: now.toUtc(),
    );
    try {
      authorization.validate();
    } on ArgumentError catch (error) {
      setState(() => _error = error.message.toString());
      return;
    }
    Navigator.of(context).pop(authorization);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('自主调整授权'),
    content: SizedBox(
      width: 420,
      child: FutureBuilder<void>(
        future: _goalsLoad,
        builder: (context, _) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('确认后，助手可在授权范围内重排未开始的自选任务。它不会新建、取消任务或修改固定时间安排。'),
              const SizedBox(height: AppMetrics.spaceMd),
              DropdownButtonFormField<String?>(
                key: const Key('planning-authorization-scope'),
                initialValue: _goalId,
                decoration: const InputDecoration(labelText: '任务范围'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('所有目标与独立任务'),
                  ),
                  for (final goal in _availableGoals)
                    DropdownMenuItem<String?>(
                      value: goal.id,
                      child: Text(goal.title, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => _goalId = value),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              TextField(
                key: const Key('planning-authorization-load'),
                controller: _loadLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '每日最多安排分钟数',
                  helperText: '将重排到同一天的任务时长计入上限。',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              TextField(
                key: const Key('planning-authorization-windows'),
                controller: _forbiddenWindows,
                decoration: const InputDecoration(
                  labelText: '禁止自动处理时段',
                  hintText: '例如 22:00-07:00',
                  helperText: '可填多个时段，用逗号分隔。',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              OutlinedButton.icon(
                key: const Key('planning-authorization-expiry'),
                onPressed: _pickExpiry,
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  '到期日 ${_expiryDate.year}-${_expiryDate.month.toString().padLeft(2, '0')}-${_expiryDate.day.toString().padLeft(2, '0')}',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                  child: Text(
                    _error!,
                    style: TextStyle(color: context.appColors.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('planning-authorization-confirm'),
        onPressed: _confirm,
        child: const Text('确认授权'),
      ),
    ],
  );
}
