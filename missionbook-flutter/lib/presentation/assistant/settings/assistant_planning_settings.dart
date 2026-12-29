import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/goals/goal_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_date_picker.dart';
import '../../widgets/app_help_label.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import 'assistant_permission_setting_tile.dart';

const _authorizationHelp =
    '自动排期需要选择「自主管理」、开启完全权限并持有有效授权。'
    '授权只允许在指定范围内调整未开始的自选任务，不会新建、取消任务或修改固定时间安排。';

/// Planning behavior is user-facing policy, separate from tool permission mode.
class AssistantPlanningSettings extends StatefulWidget {
  const AssistantPlanningSettings({
    super.key,
    required this.controller,
    this.goals,
    this.embedded = true,
  });

  final AssistantController controller;
  final GoalService? goals;
  final bool embedded;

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

  Future<void> _saveMessageMode(PlanningMessageMode mode) async {
    if (_saving || mode == widget.controller.planningMessageMode) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.savePlanningMessageMode(mode);
    } catch (error) {
      if (mounted) setState(() => _error = '生成期间消息模式保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editAuthorization() async {
    if (_saving) return;
    final authorization = await showAppDialog<AssistantPlanningAuthorization>(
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
      final now = DateTime.now();
      final authorizationActive = authorization?.isActiveAt(now) ?? false;
      final activeExpiry = authorizationActive
          ? authorization?.expiresAt?.toLocal()
          : null;
      final canManage = !_saving && !widget.controller.isBusy;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AssistantPermissionSettingTile(
            card: !widget.embedded,
            icon: Icons.rule_rounded,
            title: '规划策略',
            summary: strategy.label,
            help: [
              for (final option in AssistantPlanningStrategy.values)
                '${option.label} · ${option.description}',
            ].join('\n'),
            children: [
              for (final option in AssistantPlanningStrategy.values)
                AppInteractiveSurface(
                  key: Key('planning-strategy-${option.name}'),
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
                      Expanded(child: Text(option.label)),
                    ],
                  ),
                ),
            ],
          ),
          if (widget.embedded)
            appSettingsRowDivider
          else
            const SizedBox(height: AppMetrics.spaceMd),
          AssistantPermissionSettingTile(
            card: !widget.embedded,
            icon: Icons.send_outlined,
            title: '生成期间消息模式',
            summary: widget.controller.planningMessageMode.label,
            help: [
              for (final option in PlanningMessageMode.values)
                '${option.label} · ${option.description}',
            ].join('\n'),
            children: [
              for (final option in PlanningMessageMode.values)
                AppInteractiveSurface(
                  key: Key('planning-message-mode-${option.name}'),
                  selected: widget.controller.planningMessageMode == option,
                  enabled: canManage,
                  onTap: canManage
                      ? () => unawaited(_saveMessageMode(option))
                      : null,
                  child: Row(
                    children: [
                      Icon(
                        widget.controller.planningMessageMode == option
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: AppMetrics.iconMd,
                        color: widget.controller.planningMessageMode == option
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
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (widget.embedded)
            appSettingsRowDivider
          else
            const SizedBox(height: AppMetrics.spaceMd),
          AssistantPermissionSettingTile(
            card: !widget.embedded,
            icon: Icons.event_available_outlined,
            title: '排期授权',
            summary: _authorizationSummary(authorization, authorizationActive),
            help: _authorizationHelp,
            children: [
              if (activeExpiry != null) ...[
                Text(
                  '有效至 ${MaterialLocalizations.of(context).formatCompactDate(activeExpiry)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceSm),
              ],
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  OutlinedButton(
                    key: const Key('planning-authorization-edit'),
                    onPressed: canManage ? _editAuthorization : null,
                    child: Text(authorization == null ? '设置授权' : '管理授权'),
                  ),
                  if (authorization != null && !authorization.revoked)
                    TextButton(
                      key: const Key('planning-authorization-revoke'),
                      onPressed: canManage ? _revokeAuthorization : null,
                      child: const Text('立即撤回'),
                    ),
                ],
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: widget.embedded
                  ? const EdgeInsets.fromLTRB(
                      AppMetrics.spaceLg,
                      AppMetrics.spaceSm,
                      AppMetrics.spaceLg,
                      AppMetrics.spaceSm,
                    )
                  : const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: Text(
                _error!,
                key: const Key('planning-settings-error'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
              ),
            ),
          if (_saving)
            Padding(
              padding: widget.embedded
                  ? const EdgeInsets.fromLTRB(
                      AppMetrics.spaceLg,
                      AppMetrics.spaceXs,
                      AppMetrics.spaceLg,
                      AppMetrics.spaceSm,
                    )
                  : const EdgeInsets.only(top: AppMetrics.spaceSm),
              child: const LinearProgressIndicator(minHeight: 2),
            ),
        ],
      );
    },
  );

  String _authorizationSummary(
    AssistantPlanningAuthorization? value,
    bool active,
  ) {
    if (value == null) return '未授权';
    if (value.revoked) return '已撤回';
    if (value.pending) return '待确认';
    return active ? '已授权' : '已过期';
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
    final picked = await showAppDatePicker(
      context: context,
      initialDate: _expiryDate,
      currentDate: now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
      title: '选择授权到期日',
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
    title: const AppHelpLabel(label: '排期授权', message: _authorizationHelp),
    content: SizedBox(
      width: 420,
      child: FutureBuilder<void>(
        future: _goalsLoad,
        builder: (context, _) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppDropdownFormField<String?>(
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
                decoration: const InputDecoration(labelText: '每日排期上限（分钟）'),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              TextField(
                key: const Key('planning-authorization-windows'),
                controller: _forbiddenWindows,
                decoration: const InputDecoration(
                  labelText: '禁止排期时段',
                  hintText: '例如 12:00-13:00, 22:00-07:00',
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
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.error,
                    ),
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
