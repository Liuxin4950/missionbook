import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/assistant/planning_library.dart' show formatPlanningBytes;
import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_top_bar.dart';

/// 一次仅清理一个位置。切换位置、刷新或遇到冲突后必须重新选择。
class DataManagementPage extends StatefulWidget {
  const DataManagementPage({super.key, required this.service});
  final DataManagementService service;

  @override
  State<DataManagementPage> createState() => _DataManagementPageState();
}

class _DataManagementPageState extends State<DataManagementPage> {
  DataLocation _location = DataLocation.local;
  StorageReport? _report;
  String? _error;
  bool _deleting = false;
  int _request = 0;
  final _selected = <DataCategory>{};

  bool get _cloud => _location == DataLocation.cloud;
  String get _place => _cloud ? '云端' : '本机';

  @override
  void initState() {
    super.initState();
    unawaited(_refresh(_location));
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
    try {
      final report = await widget.service.inspect(location);
      if (mounted && _request == request) setState(() => _report = report);
    } catch (error) {
      if (!mounted || _request != request) return;
      setState(() => _error = error is SnapshotSyncException
          ? error.message : '无法读取$_place数据，请稍后重试。');
    }
  }

  Future<void> _confirm() async {
    final report = _report;
    if (report == null || _selected.isEmpty || _deleting) return;
    final selection = Set<DataCategory>.of(_selected);
    final names = selection.map((c) => c.label).join('、');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('删除$_place所选数据？'),
        content: Text([
          '将永久删除$_place的$names。',
          if (report.usage.containsKey(DataCategory.history) && !selection.contains(DataCategory.history))
            _cloud
                ? '所选业务域的历史快照将同步清除，避免保留旧副本；未选类别的云端历史版本不受影响。'
                : '历史快照中也可能包含这些数据，因此会一并清除本机的全部同步历史。',
          if (_cloud)
            '本机数据保留。其他设备继续同步时可能应用这些删除，或重新上传本地副本。'
          else
            '云端数据保留。完成后会重新加载工作区，已导出的备份不受影响。',
          if (widget.service.sync != null)
            '开始清理时会关闭本机自动同步。再次同步可能合并或恢复另一端的数据。',
          '此操作无法撤销，建议先导出备份。',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context,false),child: const Text('取消')),
          FilledButton(
            key: const Key('storage-confirm'),
            onPressed: () => Navigator.pop(context,true),
            style: FilledButton.styleFrom(backgroundColor: context.appColors.error,
                foregroundColor: Theme.of(context).colorScheme.onError),
            child: Text('确认删除$_place数据'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || report != _report) return;
    setState(() => _deleting = true);
    try {
      await widget.service.delete(report, selection);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已删除$_place所选数据')));
      setState(() => _deleting = false);
      await _refresh(_location);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _selected.clear();
        _report = null;
        _error = error is SnapshotSyncException
            ? error.message : '无法确认清理结果，请刷新核对数据和同步状态。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final padding = AppLayout.horizontalPadding(context);
    return Scaffold(
      appBar: const AppTopBar(title: '数据管理'),
      body: SafeArea(top: false, child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: pageContentMaxWidth(context, AppLayout.settingsMaxWidth)),
          child: Column(children: [
            Expanded(child: ListView(
              key: ValueKey(_location),
              padding: EdgeInsets.symmetric(horizontal: padding, vertical: AppMetrics.spaceLg),
              children: [
                SegmentedButton<DataLocation>(
                  selected: {_location},
                  showSelectedIcon: false,
                  onSelectionChanged: _deleting ? null : (next) => _refresh(next.single),
                  segments: const [
                    ButtonSegment(value: DataLocation.local, icon: Icon(Icons.devices_rounded), label: Text('本机')),
                    ButtonSegment(value: DataLocation.cloud, icon: Icon(Icons.cloud_outlined), label: Text('云端')),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                if (_error case final error?) ...[
                  Text(error, style: text.bodyMedium),
                  Align(alignment: Alignment.centerLeft,
                    child: TextButton.icon(onPressed: () => _refresh(_location),
                      icon: const Icon(Icons.refresh_rounded), label: const Text('重新检查'))),
                ] else if (report == null) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: AppMetrics.spaceMd),
                  Text(_cloud ? '正在读取云端快照和附件用量…' : '正在统计本机文件和数据…'),
                ] else ...[
                  AppSectionCard(padding: const EdgeInsets.all(AppMetrics.spaceLg),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('$_place${report.estimated ? '估算用量' : '数据占用'}',style: text.titleSmall)),
                        IconButton(onPressed: _deleting ? null : () => _refresh(_location),
                          tooltip: '刷新用量', icon: const Icon(Icons.refresh_rounded)),
                      ]),
                      Text(formatPlanningBytes(report.total), style: text.headlineMedium?.copyWith(color: colors.primary)),
                      const SizedBox(height: AppMetrics.spaceSm),
                      Text(_cloud ? '包括当前账号的业务快照、历史版本和去重附件。模型配置在同步中心单独管理。'
                          : report.estimated ? '仅估算业务数据、附件和同步历史。'
                          : '统计应用数据目录，包括数据库、附件和独立运行环境。清理业务数据不会删除开发环境或项目。',
                          style: text.bodySmall?.copyWith(color: colors.textSecondary)),
                    ])),
                  const SizedBox(height: AppMetrics.spaceLg),
                  if (report.usage.isEmpty)
                    Text('$_place暂无可清理的数据')
                  else ...[
                    Text('按类别清理', style: text.titleSmall),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text('分类按原始内容估算。共享附件仅在最后一处引用删除后释放。', style: text.bodySmall?.copyWith(color: colors.textSecondary)),
                    const SizedBox(height: AppMetrics.spaceSm),
                    AppSectionCard(padding: EdgeInsets.zero,
                      child: Column(children: [
                        for (final category in DataCategory.values)
                          if (report.usage[category] case final usage?)
                            _categoryRow(context, category, usage),
                      ])),
                  ],
                ],
              ],
            )),
            if (report != null && report.usage.isNotEmpty)
              Padding(padding: EdgeInsets.fromLTRB(padding,AppMetrics.spaceSm,padding,AppMetrics.spaceMd),
                child: SizedBox(width: double.infinity,
                  child: FilledButton.icon(key: const Key('storage-delete'),
                    onPressed: _selected.isEmpty || _deleting ? null : _confirm,
                    style: FilledButton.styleFrom(backgroundColor: colors.error,foregroundColor: Theme.of(context).colorScheme.onError),
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(_deleting ? '正在清理…' : '删除$_place所选数据${_selected.isEmpty ? '' : '（${_selected.length}）'}'),
                  ))),
          ]),
        ),
      )),
    );
  }

  Widget _categoryRow(BuildContext context, DataCategory category, CategoryUsage usage) {
    final history = category == DataCategory.history;
    final forced = !_cloud && history && _selected.any((c) => c != DataCategory.history);
    return CheckboxListTile(
      key: ValueKey('storage-${category.name}'),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceMd, vertical: AppMetrics.spaceXs),
      value: forced || _selected.contains(category),
      onChanged: _deleting || forced ? null : (value) => setState(() {
        if (value == true) {
          _selected.add(category);
        } else {
          _selected.remove(category);
        }
      }),
      title: Wrap(alignment: WrapAlignment.spaceBetween,spacing: AppMetrics.spaceSm,
        children: [
          Text('${category.label} · ${usage.count}'),
          Text(formatPlanningBytes(usage.bytes), style: Theme.of(context).textTheme.bodyMedium),
        ]),
      subtitle: Text(forced ? '随所选数据一起清理，避免保留历史副本。' : category.detail),
    );
  }
}
