import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/assistant/planning_library.dart' show formatPlanningBytes;
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/cloud/sync_preferences.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';
import 'sync_conflict_page.dart';
import 'sync_model_config_card.dart';

/// 同步中心：手动同步、最近成功时间、待处理冲突、同步前快照还原与解除绑定。
class SyncCenterPage extends StatefulWidget {
  const SyncCenterPage({super.key, required this.service, this.account});

  final SnapshotSyncService service;
  final CloudAccountController? account;

  @override
  State<SyncCenterPage> createState() => _SyncCenterPageState();
}

class _SyncCenterPageState extends State<SyncCenterPage> {
  List<PreSyncSnapshotInfo> _snapshots = const [];
  bool _loadingSnapshots = true;
  bool _working = false;
  bool _savingPreferences = false;
  String? _message;
  String? _error;
  String? _modelAccount;

  @override
  void initState() {
    super.initState();
    widget.account?.addListener(_accountChanged);
    unawaited(_initialize());
  }

  void _accountChanged() {
    final account = widget.account;
    final id = account?.syncEnabledForCurrentDevice == true
        ? account?.currentUser?.id
        : null;
    if (id == _modelAccount) return;
    _modelAccount = id;
    if (id != null) unawaited(widget.service.modelConfig?.refresh());
  }

  @override
  void dispose() {
    widget.account?.removeListener(_accountChanged);
    super.dispose();
  }

  Future<void> _initialize() async {
    await widget.service.initialize();
    if (widget.account != null && !widget.account!.initialized) {
      await widget.account!.initialize();
    }
    _accountChanged();
    if (widget.service.signedIn &&
        (widget.account == null || widget.account!.syncEnabledForCurrentDevice)) {
      unawaited(widget.service.refreshHead());
    }
    await _loadSnapshots();
  }

  Future<void> _loadSnapshots() async {
    try {
      final snapshots = await widget.service.listPreSyncSnapshots();
      if (!mounted) return;
      setState(() {
        _snapshots = snapshots;
        _loadingSnapshots = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSnapshots = false);
    }
  }

  Future<void> _syncNow() async {
    if (_working || widget.service.busy) return;
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      final result = await widget.service.syncNow(manual: true);
      if (!mounted) return;
      setState(() {
        if (result.conflicts > 0) {
          _message = '有 ${result.conflicts} 项需要你选择';
        } else if (widget.service.preferences.scope.isEmpty) {
          _message = '未勾选业务同步范围，已跳过业务数据同步';
        } else {
          _message = '已同步（新增 ${result.added} / 更新 ${result.updated}）';
        }
      });
      await _loadSnapshots();
    } on SnapshotSyncException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '同步未完成，请稍后重试');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _savePreferences(SyncPreferences value) async {
    if (_savingPreferences || _working || widget.service.busy) return;
    setState(() {
      _savingPreferences = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.service.updatePreferences(value);
    } catch (_) {
      if (mounted) setState(() => _error = '同步设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingPreferences = false);
    }
  }

  Future<void> _openConflicts() async {
    await openDetailPane<void>(
      context,
      label: '处理同步冲突',
      maxWidth: AppLayout.settingsMaxWidth,
      builder: (_) => SyncConflictPage(service: widget.service),
    );
    if (mounted) {
      await _loadSnapshots();
      setState(() {
        if (widget.service.conflictCount == 0 && _error == null) {
          _message = '冲突已处理';
        }
      });
    }
  }

  Future<void> _restoreSnapshot(PreSyncSnapshotInfo info) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('还原同步前快照？'),
        content: Text(
          '将把本机业务数据还原到 ${_formatTime(info.savedAt.toLocal())} 的同步前状态，'
          '并清空本机同步基线。附件原件不会被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('sync-center-restore-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认还原'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_working || widget.service.busy) return;
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.service.restorePreSyncSnapshot(info.name);
      if (mounted) setState(() => _message = '已还原同步前快照');
    } on SnapshotSyncException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '还原未完成，请稍后重试');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _unbind() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('解除同步绑定？'),
        content: const Text('将解除本机与当前同步账号的绑定并清空本地同步基线；本机任务、记录、会话与附件不会删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('sync-center-unbind-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认解除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_working || widget.service.busy) return;
    setState(() {
      _working = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.service.unbind();
      if (mounted) {
        setState(() {
          _message = '已解除同步绑定，本机数据未删除';
          _snapshots = _snapshots;
        });
      }
    } on SnapshotSyncException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '解除绑定失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.service,
        ?account,
        ?widget.service.modelConfig,
      ]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final colors = context.appColors;
        final text = theme.textTheme;
        final busy = _working || _savingPreferences || widget.service.busy;
        final preferences = widget.service.preferences;
        final lastSuccess = widget.service.lastSuccessAt;
        final conflicts = widget.service.conflictCount;
        return Scaffold(
          appBar: const AppTopBar(
            title: '云端同步',
            maxContentWidth: AppLayout.settingsFormMaxWidth,
          ),
          body: PageContentFrame(
            maxWidth: AppLayout.settingsFormMaxWidth,
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                _StatusCard(
                  icon: widget.service.signedIn
                      ? Icons.cloud_sync_outlined
                      : Icons.account_circle_outlined,
                  title: widget.service.signedIn ? '本机云端同步' : '尚未登录云端账号',
                  subtitle: account != null && account.isSignedIn
                      ? '账号：${account.currentUser?.email ?? ''} · 设备：${account.currentDevice?.deviceName ?? '当前设备'}'
                            '\n同步范围：${preferences.scope.summaryLabel}'
                            '${account.syncEnabledForCurrentDevice ? '' : '\n请先在「云端账号与设备」开启本机同步授权'}'
                      : '当前范围：${preferences.scope.summaryLabel}\n请先在「云端账号与设备」登录并开启本机同步授权，登录不会自动上传本机数据。',
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                AppSettingsSection(
                  title: '同步设置',
                  padding: EdgeInsets.zero,
                  child: AppSettingsCardColumn(
                    children: [
                      AppSettingsRow(
                        icon: Icons.sync_rounded,
                        title: '自动同步',
                        help: '启动或回前台时检查云端，本机更改静默约 90 秒后自动同步；关闭后仍可手动同步。',
                        enabled: !busy && widget.service.initialized,
                        onTap: busy || !widget.service.initialized
                            ? null
                            : () => _savePreferences(
                                preferences.copyWith(
                                  automatic: !preferences.automatic,
                                ),
                              ),
                        trailing: Switch(
                          key: const Key('sync-center-automatic-switch'),
                          value: preferences.automatic,
                          onChanged: busy || !widget.service.initialized
                              ? null
                              : (value) => _savePreferences(
                                  preferences.copyWith(automatic: value),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                if (widget.service.modelConfig case final model?) ...[
                  SyncModelConfigCard(
                    enabled: model.loadedFor(_modelAccount) && model.enabled,
                    busy: model.busy,
                    available:
                        !busy &&
                        model.loadedFor(_modelAccount) &&
                        account?.syncEnabledForCurrentDevice == true,
                    conflict: model.loadedFor(_modelAccount) && model.conflict,
                    error: model.error,
                    onSetEnabled: model.setEnabled,
                    onSync: model.sync,
                    onResolve: model.resolve,
                  ),
                  if (!model.loadedFor(_modelAccount) &&
                      account?.syncEnabledForCurrentDevice == true)
                    TextButton(
                      onPressed: model.busy ? null : model.refresh,
                      child: const Text('重新读取模型同步状态'),
                    ),
                  const SizedBox(height: AppMetrics.spaceLg),
                ],
                _StatusCard(
                  icon: Icons.history_rounded,
                  title: '最近成功同步',
                  subtitle: lastSuccess == null
                      ? '尚未成功同步'
                      : _formatTime(lastSuccess.toLocal()),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                _StatusCard(
                  icon: conflicts > 0
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline_rounded,
                  title: conflicts > 0 ? '有 $conflicts 项需要你选择' : '没有待处理冲突',
                  subtitle: conflicts > 0
                      ? '冲突未处理期间不会自动应用远端内容，也不会自动上传；再次打开会按最新本机状态重新合并。'
                      : '两端修改不同任务或字段会自动合并，无需操作。',
                  trailing: conflicts > 0
                      ? FilledButton.tonal(
                          key: const Key('sync-center-conflicts'),
                          onPressed: busy ? null : _openConflicts,
                          child: const Text('处理冲突'),
                        )
                      : null,
                ),
                if (_error != null || _message != null) ...[
                  const SizedBox(height: AppMetrics.spaceMd),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error ?? _message!,
                      style: text.bodyMedium?.copyWith(
                        color: _error != null
                            ? colors.error
                            : colors.textPrimary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppMetrics.spaceLg),
                Wrap(
                  spacing: AppMetrics.spaceMd,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    FilledButton.icon(
                      key: const Key('sync-center-now'),
                      onPressed: busy || preferences.scope.isEmpty
                          ? null
                          : _syncNow,
                      icon: const Icon(Icons.sync_rounded),
                      label: Text(
                        busy
                            ? '正在同步…'
                            : preferences.scope.isEmpty
                            ? '已暂停业务同步'
                            : '立即同步',
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('sync-center-unbind'),
                      onPressed: busy ? null : _unbind,
                      icon: const Icon(Icons.link_off_rounded),
                      label: const Text('解除绑定'),
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceXxl),
                _buildScopeSection(
                  context,
                  preferences: preferences,
                  enabled: !busy && widget.service.initialized,
                ),
                const SizedBox(height: AppMetrics.spaceXxl),
                const AppSectionHeader('同步前快照（最近 5 份）'),
                const SizedBox(height: AppMetrics.spaceSm),
                if (_loadingSnapshots)
                  const Center(child: CircularProgressIndicator())
                else if (_snapshots.isEmpty)
                  AppSectionCard(
                    child: Text(
                      '暂无同步前快照。每次自动应用云端或合并结果前会在本机保存一份，最多保留 5 份。',
                      style: text.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  )
                else
                  AppSectionCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceMd,
                      vertical: AppMetrics.spaceSm,
                    ),
                    child: Column(
                      children: [
                        for (
                          var index = 0;
                          index < _snapshots.length;
                          index++
                        ) ...[
                          if (index > 0) const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppMetrics.spaceSm,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.history_toggle_off_rounded,
                                  size: AppMetrics.iconMd,
                                ),
                                const SizedBox(width: AppMetrics.spaceMd),
                                Expanded(
                                  child: Text(
                                    _formatTime(
                                      _snapshots[index].savedAt.toLocal(),
                                    ),
                                    style: text.bodyMedium,
                                  ),
                                ),
                                TextButton(
                                  key: ValueKey(
                                    'sync-center-restore-${_snapshots[index].name}',
                                  ),
                                  onPressed: busy
                                      ? null
                                      : () =>
                                            _restoreSnapshot(_snapshots[index]),
                                  child: const Text('还原'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildScopeSection(
    BuildContext context, {
    required SyncPreferences preferences,
    required bool enabled,
  }) {
    final scope = preferences.scope;
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final hasDependents =
        scope.contains(SyncScopeCategory.tasks) ||
        scope.contains(SyncScopeCategory.records) ||
        scope.contains(SyncScopeCategory.memory);

    void applyScope(SyncScope next) {
      if (next == scope) return;
      unawaited(_savePreferences(preferences.copyWith(scope: next)));
    }

    return AppSettingsSection(
      title: '同步范围（仅影响本设备）',
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              AppMetrics.spaceMd,
              AppMetrics.spaceLg,
              AppMetrics.spaceMd,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前同步：${scope.summaryLabel}',
                  key: const Key('sync-center-scope-summary'),
                  style: text.titleSmall,
                ),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '各业务域在云端独立存储版本链：未勾选的类别不会拉取、解析或上传，也不与其他设备同步的其他类别冲突。',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    ChoiceChip(
                      key: const Key('sync-scope-preset-all'),
                      label: const Text('全部同步'),
                      selected: scope == SyncScope.all,
                      onSelected: enabled
                          ? (_) => applyScope(SyncScope.all)
                          : null,
                    ),
                    ChoiceChip(
                      key: const Key('sync-scope-preset-tasks'),
                      label: const Text('仅任务与目标'),
                      selected: scope == SyncScope.tasksAndGoals,
                      onSelected: enabled
                          ? (_) => applyScope(SyncScope.tasksAndGoals)
                          : null,
                    ),
                    ChoiceChip(
                      key: const Key('sync-scope-preset-sessions'),
                      label: const Text('仅 AI 会话'),
                      selected: scope == SyncScope.sessionsOnly,
                      onSelected: enabled
                          ? (_) => applyScope(SyncScope.sessionsOnly)
                          : null,
                    ),
                    ChoiceChip(
                      key: const Key('sync-scope-preset-none'),
                      label: const Text('暂不同步业务'),
                      selected: scope.isEmpty,
                      onSelected: enabled
                          ? (_) => applyScope(SyncScope.none)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
          appSettingsRowDivider,
          AppSettingsCardColumn(
            children: [
              for (final category in SyncScopeCategory.values)
                AppSettingsRow(
                  icon: _scopeCategoryIcon(category),
                  title: category.label,
                  value: _scopeCategoryStatus(
                    category,
                    enabledInScope: scope.contains(category),
                    remoteHead: widget.service.lastRemoteHead,
                  ),
                  wrapValue: true,
                  help: _scopeCategoryHelp(
                    category,
                    scope: scope,
                    hasDependents: hasDependents,
                  ),
                  enabled: enabled,
                  onTap: enabled
                      ? () => applyScope(
                          scope.withCategory(
                            category,
                            !scope.contains(category),
                          ),
                        )
                      : null,
                  trailing: Switch(
                    key: Key('sync-scope-switch-${category.name}'),
                    value: scope.contains(category),
                    onChanged: enabled
                        ? (value) =>
                              applyScope(scope.withCategory(category, value))
                        : null,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  IconData _scopeCategoryIcon(SyncScopeCategory category) => switch (category) {
    SyncScopeCategory.goals => Icons.flag_outlined,
    SyncScopeCategory.tasks => Icons.checklist_rounded,
    SyncScopeCategory.records => Icons.edit_note_rounded,
    SyncScopeCategory.sessions => Icons.forum_outlined,
    SyncScopeCategory.memory => Icons.psychology_outlined,
    SyncScopeCategory.analysis => Icons.insights_outlined,
  };

  String? _scopeCategoryStatus(
    SyncScopeCategory category, {
    required bool enabledInScope,
    required RemoteSyncHead? remoteHead,
  }) {
    final domainHead = remoteHead?.domains[category];
    if (!enabledInScope) {
      if (domainHead == null) return '本机不同步';
      return '本机不同步 · 云端 v${domainHead.version} (${formatPlanningBytes(domainHead.size)})';
    }
    if (remoteHead == null) return null;
    if (domainHead == null) return '云端暂无数据';
    return '云端 v${domainHead.version} · ${formatPlanningBytes(domainHead.size)}';
  }

  String _scopeCategoryHelp(
    SyncScopeCategory category, {
    required SyncScope scope,
    required bool hasDependents,
  }) {
    if (category == SyncScopeCategory.goals && hasDependents) {
      return '${category.description}；关闭时会一并关闭任务、记录与 AI 记忆。';
    }
    if (category.dependsOnGoals && !scope.contains(SyncScopeCategory.goals)) {
      return '${category.description}；开启时会自动包含目标与大纲。';
    }
    return category.description;
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: AppMetrics.iconLg, color: colors.primary),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  subtitle,
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppMetrics.spaceSm),
            trailing!,
          ],
        ],
      ),
    );
  }
}

String _formatTime(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  return '${value.year}-$month-$day $hour:$minute';
}
