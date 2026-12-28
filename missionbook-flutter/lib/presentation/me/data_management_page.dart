import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/assistant/planning_library.dart'
    show formatPlanningBytes;
import '../../application/backup/backup_service.dart';
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_common_widgets.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';
import 'cloud_account_page.dart';
import 'data_backup_page.dart';
import 'sync_center_page.dart';

/// 本机、云端与双端数据管理页：支持按类别细分清除或一键统一清空，并提供登录/授权与备份闭环入口。
class DataManagementPage extends StatefulWidget {
  const DataManagementPage({
    super.key,
    required this.service,
    this.account,
    this.snapshotSync,
    this.backup,
    this.device,
    this.initialLocation = DataLocation.local,
  });

  final DataManagementService service;
  final CloudAccountController? account;
  final SnapshotSyncService? snapshotSync;
  final BackupExporter? backup;
  final AppDevice? device;
  final DataLocation initialLocation;

  @override
  State<DataManagementPage> createState() => _DataManagementPageState();
}

class _DataManagementPageState extends State<DataManagementPage> {
  late DataLocation _location = widget.initialLocation;
  StorageReport? _report;
  String? _error;
  bool _deleting = false;
  bool _authorizing = false;
  int _request = 0;
  final _selected = <DataCategory>{};

  bool get _needsCloud => _location != DataLocation.local;
  String get _place => _location.label;
  SnapshotSyncService? get _syncService =>
      widget.snapshotSync ?? widget.service.sync;

  bool get _allSelected {
    final report = _report;
    if (report == null || report.usage.isEmpty) return false;
    return _selected.containsAll(report.usage.keys);
  }

  int get _selectedBytes {
    final report = _report;
    if (report == null) return 0;
    var total = 0;
    for (final category in _selected) {
      total += report.usage[category]?.bytes ?? 0;
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    widget.account?.addListener(_onAccountChanged);
    unawaited(_initAndInspect());
  }

  @override
  void dispose() {
    widget.account?.removeListener(_onAccountChanged);
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _initAndInspect() async {
    final account = widget.account;
    if (account != null && !account.initialized) {
      await account.initialize();
    }
    if (!mounted) return;
    await _refresh(_location);
  }

  Future<void> _refresh(DataLocation location) async {
    if (_deleting) return;
    final request = ++_request;
    setState(() {
      _location = location;
      _report = null;
      _error = null;
      _selected.clear();
    });
    if (location != DataLocation.local) {
      final account = widget.account;
      if (account != null && (!account.isSignedIn || !account.syncEnabledForCurrentDevice)) {
        // 由界面展示引导卡片（去登录 / 一键授权），避免发起必然失败的网络请求。
        return;
      }
    }
    try {
      final report = await widget.service.inspect(location);
      if (mounted && _request == request) setState(() => _report = report);
    } catch (error) {
      if (!mounted || _request != request) return;
      setState(
        () => _error = error is SnapshotSyncException
            ? error.message
            : '无法读取$_place数据，请稍后重试。',
      );
    }
  }

  void _selectAll() {
    final report = _report;
    if (report == null || _deleting) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(report.usage.keys);
    });
  }

  void _selectHistoryOnly() {
    final report = _report;
    if (report == null ||
        _deleting ||
        !report.usage.containsKey(DataCategory.history)) {
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..add(DataCategory.history);
    });
  }

  void _clearSelection() {
    if (_deleting || _selected.isEmpty) return;
    setState(_selected.clear);
  }

  void _toggleCategory(DataCategory category, bool selected) {
    if (_deleting) return;
    setState(() {
      if (selected) {
        _selected.add(category);
      } else {
        _selected.remove(category);
      }
    });
  }

  Future<void> _openCloudAccount() async {
    final account = widget.account;
    if (account == null) return;
    await openDetailPane<void>(
      context,
      label: '云端账号与设备',
      builder: (_) => CloudAccountPage(
        account: account,
        snapshotSync: _syncService,
        dataManagement: widget.service,
      ),
    );
    if (mounted) await _refresh(_location);
  }

  Future<void> _enableCurrentDeviceSync() async {
    final account = widget.account;
    final device = account?.currentDevice;
    if (account == null || device == null || _authorizing || account.busy) {
      return;
    }
    setState(() => _authorizing = true);
    try {
      await account.setDeviceSyncEnabled(device.deviceId, true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已开启本机云端同步授权')),
      );
      await _refresh(_location);
    } on CloudApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.displayMessage)));
      }
    } finally {
      if (mounted) setState(() => _authorizing = false);
    }
  }

  Future<void> _openSyncCenter() async {
    final sync = _syncService;
    if (sync == null) return;
    await openDetailPane<void>(
      context,
      label: '云端同步',
      maxWidth: AppLayout.settingsFormMaxWidth,
      builder: (_) => SyncCenterPage(
        service: sync,
        account: widget.account,
        dataManagement: widget.service,
      ),
    );
    if (mounted) await _refresh(_location);
  }

  Future<void> _openBackup() async {
    final backup = widget.backup;
    final device = widget.device;
    if (backup == null || device == null) return;
    await openDetailPane<void>(
      context,
      label: '数据备份',
      builder: (_) => DataBackupPage(backup: backup, device: device),
    );
  }

  Future<void> _confirm() async {
    final report = _report;
    if (report == null || _selected.isEmpty || _deleting) return;
    final selection = Set<DataCategory>.of(_selected);
    final isAll = selection.containsAll(report.usage.keys);
    final names = selection.map((c) => c.label).join('、');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(isAll ? '统一清空$_place全部数据？' : '删除$_place所选数据？'),
        content: Text(
          [
            isAll
                ? '将永久清空$_place的全部可清理数据（$names）。'
                : '将永久删除$_place的$names。',
            if (_location == DataLocation.both)
              '将按“先更新云端、再清理本机”的顺序执行：若云端检测到其他设备更新，将立即中止且不改动本机任何数据。',
            if (report.usage.containsKey(DataCategory.history) &&
                !selection.contains(DataCategory.history))
              switch (_location) {
                DataLocation.cloud =>
                  '所选业务域的历史快照将同步清除，避免保留旧副本；未选类别的云端历史版本不受影响。',
                DataLocation.local =>
                  '历史快照中也可能包含这些数据，因此会一并清除本机的全部同步历史。',
                DataLocation.both =>
                  '所选业务域的云端历史与本机全部同步历史将一并清除；未选类别的云端历史版本不受影响。',
              },
            switch (_location) {
              DataLocation.cloud =>
                '本机数据保留。其他设备继续同步时可能应用这些删除，或重新上传本地副本。',
              DataLocation.local =>
                '云端数据保留。完成后会重新加载工作区，已导出的备份不受影响。',
              DataLocation.both =>
                '本机与云端将保持一致清空，避免下次同步重新恢复已删内容；完成后会重新加载工作区，已导出的备份不受影响。',
            },
            if (widget.service.sync != null)
              '开始清理时会关闭本机自动同步，便于你核对结果后再按需重新开启。',
            '此操作无法撤销，建议先导出备份。',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('storage-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: context.appColors.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: Text(isAll ? '确认清空$_place数据' : '确认删除$_place数据'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || report != _report) return;
    setState(() => _deleting = true);
    try {
      await widget.service.delete(report, selection);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isAll ? '已清空$_place全部业务数据' : '已删除$_place所选数据'),
        ),
      );
      setState(() => _deleting = false);
      await _refresh(_location);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _selected.clear();
        _report = null;
        _error = error is SnapshotSyncException
            ? error.message
            : '无法确认清理结果，请刷新核对数据和同步状态。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final colors = context.appColors;
    final padding = AppLayout.horizontalPadding(context);
    final account = widget.account;
    final cloudUnavailable = _needsCloud && widget.service.sync == null;
    final needsLogin =
        _needsCloud && !cloudUnavailable && account != null && !account.isSignedIn;
    final needsSyncAuth =
        _needsCloud &&
        !cloudUnavailable &&
        account != null &&
        account.isSignedIn &&
        !account.syncEnabledForCurrentDevice;

    return Scaffold(
      appBar: AppTopBar(
        title: '数据管理',
        maxContentWidth: AppLayout.settingsMaxWidth,
        actions: [
          IconButton(
            key: const Key('storage-refresh'),
            tooltip: '重新检查占用',
            onPressed: _deleting ? null : () => _refresh(_location),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: PageContentFrame(
        maxWidth: AppLayout.settingsMaxWidth,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                key: ValueKey(_location),
                padding: EdgeInsets.fromLTRB(
                  padding,
                  AppMetrics.spaceLg,
                  padding,
                  AppMetrics.spaceLg,
                ),
                children: [
                  AppSegmentedControl<DataLocation>(
                    key: const Key('storage-location-switch'),
                    pill: true,
                    selected: _location,
                    options: const {
                      DataLocation.local: '本机',
                      DataLocation.cloud: '云端',
                      DataLocation.both: '双端',
                    },
                    icons: const {
                      DataLocation.local: Icons.devices_rounded,
                      DataLocation.cloud: Icons.cloud_outlined,
                      DataLocation.both: Icons.layers_clear_outlined,
                    },
                    optionKey: (value) => Key('storage-location-${value.name}'),
                    onSelected: (next) {
                      if (_deleting || next == _location) return;
                      unawaited(_refresh(next));
                    },
                  ),
                  const SizedBox(height: AppMetrics.spaceLg),
                  if (cloudUnavailable)
                    _buildGuideCard(
                      context,
                      icon: Icons.cloud_off_outlined,
                      title: '当前构建未启用云端服务',
                      description: '当前安装包仅运行在本机模式，请切换到「本机」管理本地数据。',
                      action: FilledButton.tonalIcon(
                        onPressed: () => _refresh(DataLocation.local),
                        icon: const Icon(Icons.devices_rounded),
                        label: const Text('查看本机数据'),
                      ),
                    )
                  else if (needsLogin)
                    _buildGuideCard(
                      context,
                      icon: Icons.account_circle_outlined,
                      title: '需要先登录云端账号',
                      description:
                          '登录后并开启本机云端同步授权，即可按类别细分清理或统一清空云端与双端数据。',
                      action: FilledButton.icon(
                        key: const Key('storage-go-login'),
                        onPressed: _openCloudAccount,
                        icon: const Icon(Icons.login_rounded),
                        label: const Text('前往登录 / 注册'),
                      ),
                    )
                  else if (needsSyncAuth)
                    _buildGuideCard(
                      context,
                      icon: Icons.cloud_sync_outlined,
                      title: '本机尚未开启云端同步授权',
                      description:
                          '已登录 ${account.currentUser?.email ?? ''}。开启本机同步授权后，即可查看云端空间占用并按类别或双端统一清理。',
                      action: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          FilledButton.icon(
                            key: const Key('storage-enable-sync'),
                            onPressed: _authorizing || account.busy
                                ? null
                                : _enableCurrentDeviceSync,
                            icon: const Icon(Icons.cloud_done_outlined),
                            label: Text(
                              _authorizing ? '正在开启…' : '开启本机同步授权',
                            ),
                          ),
                          OutlinedButton(
                            onPressed: _openCloudAccount,
                            child: const Text('账号与设备'),
                          ),
                        ],
                      ),
                    )
                  else if (_error case final error?)
                    _buildErrorCard(context, error)
                  else if (report == null)
                    _buildLoadingCard(context)
                  else ...[
                    _buildSummaryCard(context, report),
                    if (report.modelConfigEnabled && _needsCloud) ...[
                      const SizedBox(height: AppMetrics.spaceMd),
                      _buildModelConfigNotice(context),
                    ],
                    const SizedBox(height: AppMetrics.spaceLg),
                    if (report.usage.isEmpty)
                      _buildEmptyCard(context, report)
                    else
                      _buildCategorySection(context, report),
                  ],
                ],
              ),
            ),
            if (report != null && report.usage.isNotEmpty)
              PageFooterBar(
                maxContentWidth: AppLayout.settingsMaxWidth,
                child: FilledButton.icon(
                  key: const Key('storage-delete'),
                  onPressed: _selected.isEmpty || _deleting ? null : _confirm,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(
                      AppMetrics.touchTargetMin,
                      AppMetrics.actionMinHeight,
                    ),
                    backgroundColor: colors.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: Text(
                    _deleting
                        ? '正在清理…'
                        : _allSelected
                        ? '统一清空$_place全部数据（${_selected.length}）'
                        : '删除$_place所选数据${_selected.isEmpty ? '' : '（${_selected.length}）'}',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required Widget action,
  }) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      paperBackground: true,
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: AppMetrics.touchTargetMin,
            height: AppMetrics.touchTargetMin,
            decoration: BoxDecoration(
              color: colors.primarySoft,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            ),
            child: Icon(icon, size: AppMetrics.iconLg, color: colors.primary),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(title, style: text.titleLarge),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            description,
            style: text.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          action,
        ],
      ),
    );
  }

  Widget _buildErrorCard(BuildContext context, String error) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: AppMetrics.iconLg,
                color: colors.error,
              ),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(
                child: Text(
                  error,
                  style: text.bodyLarge?.copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _refresh(_location),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('重新检查'),
              ),
              if (_needsCloud && widget.account != null)
                OutlinedButton(
                  onPressed: _openCloudAccount,
                  child: const Text('查看账号与授权'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingCard(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            switch (_location) {
              DataLocation.local => '正在统计本机数据库、附件与同步历史…',
              DataLocation.cloud => '正在读取云端分域快照、历史版本与去重附件…',
              DataLocation.both => '正在同时检查本机与云端各业务域占用…',
            },
            style: text.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(BuildContext context, StorageReport report) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final canBackup = widget.backup != null && widget.device != null;
    return AppSectionCard(
      paperBackground: true,
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$_place${report.estimated ? '估算用量' : '数据占用'}',
                  style: text.titleSmall?.copyWith(color: colors.textSecondary),
                ),
              ),
              if (canBackup)
                TextButton.icon(
                  key: const Key('storage-open-backup'),
                  onPressed: _deleting ? null : _openBackup,
                  icon: const Icon(
                    Icons.archive_outlined,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('先备份'),
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            formatPlanningBytes(report.total),
            style: text.headlineMedium?.copyWith(color: colors.primary),
          ),
          if (_location == DataLocation.both) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceSm,
              children: [
                _MetricPill(
                  icon: Icons.devices_rounded,
                  label: '本机 ${formatPlanningBytes(report.localTotal)}',
                ),
                _MetricPill(
                  icon: Icons.cloud_outlined,
                  label: '云端 ${formatPlanningBytes(report.cloudTotal)}',
                ),
              ],
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            switch (_location) {
              DataLocation.local =>
                report.estimated
                    ? '仅估算业务数据、附件与同步历史。清理业务数据不会删除开发环境、项目或已导出备份。'
                    : '统计应用数据目录（含数据库、附件与同步历史）。清理业务数据不会删除开发环境、项目或已导出备份。',
              DataLocation.cloud =>
                '包括当前账号的 6 域快照、历史版本与内容寻址去重附件。各业务域可独立清理，互不牵连。',
              DataLocation.both =>
                '同时核对本机与云端：可勾选任意分类双端同步删除，或点击「全选全部」一键统一清空，避免下次同步重新恢复。',
            },
            style: text.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildModelConfigNotice(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.warningSoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceMd,
        ),
        child: Row(
          children: [
            Icon(
              Icons.key_outlined,
              size: AppMetrics.iconMd,
              color: colors.warning,
            ),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: Text(
                '云端模型配置与 API 密钥已开启同步，可在同步中心关闭开关并立即从服务器擦除。',
                style: text.bodySmall?.copyWith(color: colors.textPrimary),
              ),
            ),
            if (_syncService != null) ...[
              const SizedBox(width: AppMetrics.spaceSm),
              TextButton(
                onPressed: _deleting ? null : _openSyncCenter,
                child: const Text('去管理'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyCard(BuildContext context, StorageReport report) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final hasTombstones =
        _needsCloud && report.hasCloudSnapshots && report.cloudTotal > 0;
    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: AppMetrics.iconLg,
            color: colors.primary,
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$_place暂无可清理的数据', style: text.titleSmall),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  hasTombstones
                      ? '云端仅保留极小的同步空状态标记（${formatPlanningBytes(report.cloudTotal)}），用于向其他设备同步删除状态，不含任何业务内容或附件。'
                      : '当前没有可清理的业务数据或同步历史快照。',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategorySection(BuildContext context, StorageReport report) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final availableCount = report.usage.length;
    final hasHistory = report.usage.containsKey(DataCategory.history);

    return AppSettingsSection(
      title: '细分或统一清理',
      help: '分类按原始内容估算，共享附件仅在最后一处引用删除后释放。',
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
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    ChoiceChip(
                      key: const Key('storage-preset-all'),
                      label: const Text('全选全部'),
                      selected: _allSelected,
                      onSelected: _deleting
                          ? null
                          : (selected) =>
                              selected ? _selectAll() : _clearSelection(),
                    ),
                    if (hasHistory)
                      ChoiceChip(
                        key: const Key('storage-preset-history'),
                        label: const Text('仅同步历史'),
                        selected:
                            _selected.length == 1 &&
                            _selected.contains(DataCategory.history),
                        onSelected: _deleting
                            ? null
                            : (selected) => selected
                                  ? _selectHistoryOnly()
                                  : _clearSelection(),
                      ),
                    if (_selected.isNotEmpty)
                      ActionChip(
                        key: const Key('storage-preset-clear'),
                        label: const Text('清空选择'),
                        onPressed: _deleting ? null : _clearSelection,
                      ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  _selected.isEmpty
                      ? '可按类别勾选细分删除，或点「全选全部」统一清空$_place数据。'
                      : '已选 ${_selected.length} / $availableCount 类 · 约 ${formatPlanningBytes(_selectedBytes)}',
                  key: const Key('storage-selection-summary'),
                  style: text.bodySmall?.copyWith(
                    color: _selected.isEmpty
                        ? colors.textSecondary
                        : colors.primary,
                  ),
                ),
              ],
            ),
          ),
          appSettingsRowDivider,
          AppSettingsCardColumn(
            children: [
              for (final category in DataCategory.values)
                if (report.usage[category] case final usage?)
                  _categoryRow(context, report, category, usage),
            ],
          ),
        ],
      ),
    );
  }

  Widget _categoryRow(
    BuildContext context,
    StorageReport report,
    DataCategory category,
    CategoryUsage usage,
  ) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final history = category == DataCategory.history;
    final forcedLocalHistory =
        _location == DataLocation.local &&
        history &&
        _selected.any((c) => c != DataCategory.history);
    final checked = forcedLocalHistory || _selected.contains(category);
    final localPart = report.localUsage[category];
    final cloudPart = report.cloudUsage[category];

    final subtitle = switch ((_location, history, forcedLocalHistory)) {
      (_, _, true) => '随所选本机数据一起清理，避免保留历史副本。',
      (DataLocation.both, true, false) =>
        '清理本机业务数据时会自动清除本机同步历史；勾选本项将同时清理云端全部历史版本。',
      _ => category.detail,
    };

    return AppInteractiveSurface(
      enabled: !_deleting && !forcedLocalHistory,
      selected: checked,
      selectedColor: colors.errorSoft.withValues(alpha: 0.45),
      onTap: _deleting || forcedLocalHistory
          ? null
          : () => _toggleCategory(category, !_selected.contains(category)),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceMd,
        vertical: AppMetrics.spaceSm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: ValueKey('storage-${category.name}'),
            value: checked,
            activeColor: colors.error,
            onChanged: _deleting || forcedLocalHistory
                ? null
                : (value) => _toggleCategory(category, value == true),
          ),
          const SizedBox(width: AppMetrics.spaceXs),
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
            child: Icon(
              _categoryIcon(category),
              size: AppMetrics.iconMd,
              color: checked ? colors.error : colors.textSecondary,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceXs,
                    children: [
                      Text(
                        '${category.label} · ${usage.count}',
                        style: text.titleSmall,
                      ),
                      Text(
                        formatPlanningBytes(usage.bytes),
                        style: text.bodyMedium?.copyWith(
                          color: checked ? colors.error : colors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  if (_location == DataLocation.both) ...[
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      '本机 ${localPart?.count ?? 0}（${formatPlanningBytes(localPart?.bytes ?? 0)}）'
                      ' · 云端 ${cloudPart?.count ?? 0}（${formatPlanningBytes(cloudPart?.bytes ?? 0)}）',
                      style: text.bodySmall?.copyWith(color: colors.primary),
                    ),
                  ],
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _categoryIcon(DataCategory category) => switch (category) {
    DataCategory.sessions => Icons.forum_outlined,
    DataCategory.tasks => Icons.checklist_rounded,
    DataCategory.records => Icons.edit_note_rounded,
    DataCategory.goals => Icons.flag_outlined,
    DataCategory.memory => Icons.psychology_outlined,
    DataCategory.analysis => Icons.insights_outlined,
    DataCategory.receipts => Icons.receipt_long_outlined,
    DataCategory.settings => Icons.tune_rounded,
    DataCategory.history => Icons.history_rounded,
  };
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceXs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppMetrics.iconXs, color: colors.textSecondary),
            const SizedBox(width: AppMetrics.spaceXs),
            Text(label, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
