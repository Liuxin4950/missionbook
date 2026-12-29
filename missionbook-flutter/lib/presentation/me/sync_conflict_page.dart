import '../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/cloud/sync_conflict_view.dart';
import '../../application/cloud/three_way_merge.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_top_bar.dart';

/// git 式冲突页：字段冲突逐字段选，聚合冲突整体选；全部选完才能应用。
class SyncConflictPage extends StatefulWidget {
  const SyncConflictPage({super.key, required this.service});

  final SnapshotSyncService service;

  @override
  State<SyncConflictPage> createState() => _SyncConflictPageState();
}

class _SyncConflictPageState extends State<SyncConflictPage> {
  SyncConflictView? _view;
  final Map<String, SyncChoiceSide> _choices = {};
  bool _loading = true;
  bool _applying = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _view = null;
      _choices.clear();
    });
    try {
      final view = await widget.service.prepareConflictView();
      if (!mounted) return;
      setState(() {
        _view = view;
        _choices.removeWhere((key, _) => !view.allChoiceKeys.contains(key));
        _loading = false;
      });
    } on SnapshotSyncException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '无法计算冲突，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _refreshFromService() async {
    final current = widget.service.currentConflictView;
    if (current != null) {
      setState(() {
        _view = current;
        _choices.removeWhere((key, _) => !current.allChoiceKeys.contains(key));
      });
      return;
    }
    await _load();
  }

  void _choose(String key, SyncChoiceSide side) {
    setState(() => _choices[key] = side);
  }

  void _chooseAll(SyncChoiceSide side) {
    final view = _view;
    if (view == null) return;
    setState(() {
      for (final key in view.allChoiceKeys) {
        _choices[key] = side;
      }
    });
  }

  Future<void> _apply() async {
    final view = _view;
    if (view == null || _applying) return;
    if (!view.allChoiceKeys.every(_choices.containsKey)) return;
    setState(() {
      _applying = true;
      _error = null;
    });
    try {
      await widget.service.applyConflictChoices(Map.of(_choices));
      if (!mounted) return;
      setState(() {
        _view = const SyncConflictView(groups: [], autoMergedCount: 0);
        _choices.clear();
        _error = null;
      });
      showAppNotice(context, '已应用选择');
    } on SnapshotSyncLocalChangedException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
      await _refreshFromService();
    } on SnapshotSyncException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
      await _refreshFromService();
    } catch (_) {
      if (mounted) setState(() => _error = '应用选择失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final allChosen =
        view != null &&
        view.allChoiceKeys.isNotEmpty &&
        view.allChoiceKeys.every(_choices.containsKey);
    return Scaffold(
      appBar: const AppTopBar(
        title: '处理同步冲突',
        maxContentWidth: AppLayout.settingsMaxWidth,
      ),
      body: PageContentFrame(
        maxWidth: AppLayout.settingsMaxWidth,
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : view == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppMetrics.spaceXl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _error ?? '无法加载冲突',
                              style: text.bodyMedium?.copyWith(
                                color: colors.error,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: AppMetrics.spaceLg),
                            OutlinedButton(
                              key: const Key('conflict-retry'),
                              onPressed: _applying ? null : _load,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: AppLayout.pagePadding(context),
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: AppMetrics.spaceMd,
                          runSpacing: AppMetrics.spaceSm,
                          children: [
                            OutlinedButton(
                              key: const Key('conflict-all-local'),
                              onPressed: _applying
                                  ? null
                                  : () => _chooseAll(SyncChoiceSide.local),
                              child: const Text('全部保留本机'),
                            ),
                            OutlinedButton(
                              key: const Key('conflict-all-remote'),
                              onPressed: _applying
                                  ? null
                                  : () => _chooseAll(SyncChoiceSide.remote),
                              child: const Text('全部保留云端'),
                            ),
                          ],
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: AppMetrics.spaceMd),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _error!,
                              style: text.bodyMedium?.copyWith(
                                color: colors.error,
                              ),
                            ),
                          ),
                        ],
                        if (view.isEmpty) ...[
                          const SizedBox(height: AppMetrics.spaceXl),
                          AppSectionCard(
                            child: Text(
                              '当前没有待处理冲突，请返回同步中心重新同步。',
                              style: text.bodyMedium,
                            ),
                          ),
                        ],
                        for (final group in view.groups) ...[
                          const SizedBox(height: AppMetrics.spaceLg),
                          _ConflictGroupCard(
                            group: group,
                            choices: _choices,
                            enabled: !_applying,
                            onChoose: _choose,
                          ),
                        ],
                        if (view.autoMergedCount > 0) ...[
                          const SizedBox(height: AppMetrics.spaceMd),
                          Text(
                            '其余 ${view.autoMergedCount} 项已自动合并',
                            style: text.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: AppMetrics.spaceXl),
                      ],
                    ),
            ),
            PageFooterBar(
              maxContentWidth: AppLayout.settingsMaxWidth,
              child: FilledButton(
                key: const Key('conflict-apply'),
                onPressed: allChosen && !_applying ? _apply : null,
                child: Text(_applying ? '正在应用…' : '应用选择'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConflictGroupCard extends StatelessWidget {
  const _ConflictGroupCard({
    required this.group,
    required this.choices,
    required this.enabled,
    required this.onChoose,
  });

  final SyncConflictGroupView group;
  final Map<String, SyncChoiceSide> choices;
  final bool enabled;
  final void Function(String key, SyncChoiceSide side) onChoose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${group.modelLabel}：${group.title}',
                  style: text.titleSmall,
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Text(
                group.subtitle,
                style: text.bodySmall?.copyWith(
                  color: group.wholeRequired
                      ? colors.warning
                      : colors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          if (group.wholeRequired)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _ChoiceBox(
                    key: ValueKey('conflict-local-${group.aggregateId}'),
                    title: '本机',
                    value: group.localSideLabel,
                    selected:
                        choices[group.wholeChoiceKey] == SyncChoiceSide.local,
                    enabled: enabled,
                    onTap: () =>
                        onChoose(group.wholeChoiceKey, SyncChoiceSide.local),
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(
                  child: _ChoiceBox(
                    key: ValueKey('conflict-remote-${group.aggregateId}'),
                    title: '云端',
                    value: group.remoteSideLabel,
                    selected:
                        choices[group.wholeChoiceKey] == SyncChoiceSide.remote,
                    enabled: enabled,
                    onTap: () =>
                        onChoose(group.wholeChoiceKey, SyncChoiceSide.remote),
                  ),
                ),
              ],
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '字段',
                    style: text.labelMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '本机',
                    style: text.labelMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '云端',
                    style: text.labelMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            for (final field in group.fields) ...[
              const SizedBox(height: AppMetrics.spaceSm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                      child: Text(field.fieldLabel, style: text.bodyMedium),
                    ),
                  ),
                  Expanded(
                    child: _ChoiceBox(
                      key: ValueKey('conflict-local-${field.choiceKey}'),
                      title: '本机',
                      value: field.localValue,
                      selected:
                          choices[field.choiceKey] == SyncChoiceSide.local,
                      enabled: enabled,
                      onTap: () =>
                          onChoose(field.choiceKey, SyncChoiceSide.local),
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: _ChoiceBox(
                      key: ValueKey('conflict-remote-${field.choiceKey}'),
                      title: '云端',
                      value: field.remoteValue,
                      selected:
                          choices[field.choiceKey] == SyncChoiceSide.remote,
                      enabled: enabled,
                      onTap: () =>
                          onChoose(field.choiceKey, SyncChoiceSide.remote),
                    ),
                  ),
                ],
              ),
            ],
            if (group.showSideSummaries) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              Text(
                '本机${group.localSummary}\n云端${group.remoteSummary}',
                style: text.bodySmall?.copyWith(color: colors.textSecondary),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ChoiceBox extends StatelessWidget {
  const _ChoiceBox({
    super.key,
    required this.title,
    required this.value,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String value;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.primarySoft : colors.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(
            color: selected ? colors.primary : colors.hairline,
            width: selected ? AppMetrics.strokeFocus : AppMetrics.strokeThin,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          onTap: enabled ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppMetrics.touchTargetMin,
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: AppMetrics.iconSm,
                        color: selected ? colors.primary : colors.textSecondary,
                      ),
                      const SizedBox(width: AppMetrics.spaceXs),
                      Text(
                        title,
                        style: text.labelMedium?.copyWith(
                          color: selected
                              ? colors.primary
                              : colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(value, style: text.bodyMedium),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
