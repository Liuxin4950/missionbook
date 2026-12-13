import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_workbench.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_top_bar.dart';

import '../shared/assistant_markdown.dart';

/// 开发工作台：插件开关与当前会话技能。
///
/// 只消费共享的 [DevelopmentModeController]；技能调用和创建模板通过回调
/// 填回聊天输入框，没有回调时复制到剪贴板，App 不直接写技能文件。
class DevelopmentWorkbenchPage extends StatefulWidget {
  const DevelopmentWorkbenchPage({
    super.key,
    required this.controller,
    this.onUseSkill,
    this.onCreateSkill,
  });

  final DevelopmentModeController controller;

  /// 把 `/技能名 ` 加在当前开发草稿开头；没有聊天回调时只复制调用前缀。
  final ValueChanged<String>? onUseSkill;

  /// 把新建技能的结构化提示填回聊天输入框；为空时复制到剪贴板。
  final ValueChanged<String>? onCreateSkill;

  @override
  State<DevelopmentWorkbenchPage> createState() =>
      _DevelopmentWorkbenchPageState();
}

class _DevelopmentWorkbenchPageState extends State<DevelopmentWorkbenchPage> {
  final _pluginSearch = TextEditingController();
  final _skillSearch = TextEditingController();
  DevelopmentSkillRecord? _selectedSkill;
  bool _restarting = false;
  DevelopmentWorkbenchSnapshot? _indexedSnapshot;
  DevelopmentBundleIndex? _bundleIndex;
  DevelopmentSkillIndex? _skillIndex;

  DevelopmentModeController get _controller => widget.controller;

  DevelopmentBundleIndex _bundleIndexFor(DevelopmentWorkbenchSnapshot snapshot) {
    _ensureIndexes(snapshot);
    return _bundleIndex!;
  }

  DevelopmentSkillIndex _skillIndexFor(DevelopmentWorkbenchSnapshot snapshot) {
    _ensureIndexes(snapshot);
    return _skillIndex!;
  }

  void _ensureIndexes(DevelopmentWorkbenchSnapshot snapshot) {
    if (identical(_indexedSnapshot, snapshot)) return;
    _indexedSnapshot = snapshot;
    _bundleIndex = DevelopmentBundleIndex(snapshot.bundles);
    _skillIndex = DevelopmentSkillIndex(snapshot.skills);
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncSelection);
    unawaited(_controller.loadWorkbench());
  }

  @override
  void dispose() {
    _controller.removeListener(_syncSelection);
    _pluginSearch.dispose();
    _skillSearch.dispose();
    super.dispose();
  }

  /// 会话切换后旧技能可能已不在新列表中，清掉右侧详情避免读取错误文件。
  void _syncSelection() {
    if (!mounted) return;
    final selected = _selectedSkill;
    final snapshot = _controller.workbench;
    if (selected != null && !(snapshot?.skills.contains(selected) ?? false)) {
      setState(() => _selectedSkill = null);
    }
  }

  bool _isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= AppLayout.workbenchSplitMinWidth;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: const AppTopBar(
        title: '开发工作台',
        maxContentWidth: AppLayout.settingsMaxWidth,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.settingsMaxWidth,
            ),
            child: ListenableBuilder(
              listenable: _controller,
              builder: (context, _) => _buildBody(context),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _buildBody(BuildContext context) {
    if (!_controller.supported) {
      return _stateMessage(
        context,
        icon: Icons.devices_other_rounded,
        title: '当前平台不支持本机开发环境',
        details: '开发工作台只能在支持本机 DSH 的平台（Android / Windows）中使用。',
      );
    }
    if (!_controller.connected) return _connectionGuidance(context);
    return Column(
      children: [
        TabBar(
          labelColor: context.appColors.primary,
          unselectedLabelColor: context.appColors.textSecondary,
          indicatorColor: context.appColors.primary,
          tabs: const [
            Tab(text: '插件'),
            Tab(text: '技能'),
          ],
        ),
        Expanded(
          child: TabBarView(
            children: [_buildPlugins(context), _buildSkills(context)],
          ),
        ),
      ],
    );
  }

  Widget _connectionGuidance(BuildContext context) => ListView(
    key: const Key('workbench-connection-guidance'),
    padding: EdgeInsets.all(AppLayout.horizontalPadding(context)),
    children: [
      AppSectionCard(
        padding: const EdgeInsets.all(AppMetrics.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.link_off_rounded,
                  color: context.appColors.textSecondary,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                const Expanded(child: Text('开发环境尚未连接')),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              _controller.workbenchError ??
                  '工作台需要先在本机 DSH 中建立开发会话；请返回聊天页切换到开发模式并连接。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceLg),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const Key('workbench-back-to-chat'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                label: const Text('返回聊天并连接'),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  // ---------------------------------------------------------------------------
  // 插件页

  Widget _buildPlugins(BuildContext context) {
    final snapshot = _controller.workbench;
    if (_controller.workbenchLoading && snapshot == null) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: '正在读取插件'),
      );
    }
    if (snapshot == null) return _failedState(context, '无法读取插件');
    final features = _controller.featureSupport;
    final hasReadEndpoint =
        features.canReadPluginBundles || features.canReadPluginEntries;
    if (!hasReadEndpoint) {
      return _endpointMissingState(
        context,
        title: '当前 DSH 不支持插件工作台',
        details:
            'Host 未提供 pluginManager/listBundles 或 pluginManager/listPlugins 端点；'
            '请升级 DSH 或改用支持插件的运行环境。',
      );
    }
    final query = _pluginSearch.text;
    final groups = _bundleIndexFor(snapshot).groups(query: query);
    final entries = [
      for (final entry in snapshot.plugins)
        if (pluginEntryMatchesSearch(entry, query)) entry,
    ];
    final empty = snapshot.bundles.isEmpty && snapshot.plugins.isEmpty;
    final noMatches = groups.isEmpty && entries.isEmpty;
    return ListView(
      key: const Key('workbench-plugin-list'),
      padding: EdgeInsets.fromLTRB(
        AppLayout.horizontalPadding(context),
        AppMetrics.spaceLg,
        AppLayout.horizontalPadding(context),
        AppMetrics.spaceXxl,
      ),
      children: [
        if (_controller.workbenchNeedsRestart) ...[
          _restartBanner(context),
          const SizedBox(height: AppMetrics.spaceLg),
        ],
        _searchToolbar(
          controller: _pluginSearch,
          key: const Key('workbench-plugin-search'),
          hint: '搜索插件名称、包名或说明',
          onRefresh: _controller.workbenchLoading ? null : _reload,
        ),
        if (_controller.workbenchError != null) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          _errorCard(context, _controller.workbenchError!),
        ],
        const SizedBox(height: AppMetrics.spaceLg),
        if (snapshot.bundleError case final error?)
          _errorCard(
            context,
            '插件包读取失败：${_controller.workbenchErrorText(error)}',
          ),
        if (snapshot.pluginError case final error?)
          _errorCard(
            context,
            'Loader 条目读取失败：${_controller.workbenchErrorText(error)}',
          ),
        if (empty &&
            snapshot.bundleError == null &&
            snapshot.pluginError == null)
          _inlineNotice(context, '当前 Host 没有可管理的插件。')
        else if (noMatches && !empty)
          _inlineNotice(context, '没有匹配的插件。')
        else ...[
          for (final group in groups) ...[
            _groupHeader(context, group.title),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (
                    var index = 0;
                    index < group.bundles.length;
                    index++
                  ) ...[
                    if (index > 0) const Divider(height: 1),
                    _bundleRow(context, group.bundles[index]),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppMetrics.spaceLg),
          ],
          if (!features.canReadPluginBundles)
            _inlineNotice(context, '当前 Host 不提供 bundle 列表端点，只显示 Loader 条目。'),
          if (features.canReadPluginEntries && snapshot.pluginError == null)
            _loaderEntries(context, entries, query),
        ],
      ],
    );
  }

  Widget _bundleRow(BuildContext context, PluginBundle bundle) {
    final features = _controller.featureSupport;
    final busy = _controller.isWorkbenchBusy(
      DevelopmentModeController.workbenchBundleKey(bundle.name),
    );
    final readOnly = bundle.readOnlyReason?.trim();
    final error = bundle.error;
    final canToggle =
        features.canTogglePluginBundles &&
        (readOnly == null || readOnly.isEmpty) &&
        !busy;
    final reason = [
      if (readOnly != null && readOnly.isNotEmpty) '只读：$readOnly',
      if (!features.canTogglePluginBundles) '当前 Host 不支持插件开关端点。',
      if (error != null) '错误：${error.code}',
    ].join(' ');
    return Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pluginBundleDisplayTitle(bundle),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      [
                        bundle.name,
                        if ((bundle.version ?? '').trim().isNotEmpty)
                          bundle.version!,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Switch(
                key: ValueKey('workbench-bundle-toggle-${bundle.name}'),
                value: bundle.enabled,
                onChanged: canToggle
                    ? (value) => unawaited(_toggleBundle(bundle, value))
                    : null,
              ),
            ],
          ),
          if ((bundle.summary() ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              bundle.summary()!,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (reason.isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              reason,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: error != null
                    ? context.appColors.error
                    : context.appColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _loaderEntries(
    BuildContext context,
    List<PluginEntry> entries,
    String query,
  ) => AppSectionCard(
    padding: EdgeInsets.zero,
    child: ExpansionTile(
      key: const Key('workbench-loader-group'),
      initiallyExpanded: true,
      title: Text('Loader 条目（${entries.length}）'),
      children: [
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                query.trim().isEmpty ? '当前没有 Loader 条目。' : '没有匹配的 Loader 条目。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          for (var index = 0; index < entries.length; index++) ...[
            if (index > 0) const Divider(height: 1),
            _pluginEntryRow(context, entries[index]),
          ],
      ],
    ),
  );

  Widget _pluginEntryRow(BuildContext context, PluginEntry entry) {
    final features = _controller.featureSupport;
    final busy = _controller.isWorkbenchBusy(
      DevelopmentModeController.workbenchPluginKey(entry.entryId),
    );
    final readOnly = entry.readOnlyReason?.trim();
    final canToggle =
        features.canTogglePluginEntries &&
        (readOnly == null || readOnly.isEmpty) &&
        !busy;
    final reason = [
      if ((entry.fiberPhase ?? '').trim().isNotEmpty) '状态：${entry.fiberPhase}',
      if (readOnly != null && readOnly.isNotEmpty) '只读：$readOnly',
      if (!features.canTogglePluginEntries) '当前 Host 不支持 Loader 开关端点。',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pluginEntryDisplayTitle(entry),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      entry.moduleName.isEmpty
                          ? entry.entryId
                          : '${entry.entryId} · ${entry.moduleName}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Switch(
                key: ValueKey('workbench-plugin-toggle-${entry.entryId}'),
                value: entry.enabled,
                onChanged: canToggle
                    ? (value) => unawaited(_togglePlugin(entry, value))
                    : null,
              ),
            ],
          ),
          if ((pluginEntrySummary(entry) ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              pluginEntrySummary(entry)!,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (reason.isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              reason,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _toggleBundle(PluginBundle bundle, bool enabled) async {
    final ok = await _controller.setWorkbenchBundleEnabled(
      bundle.name,
      enabled,
    );
    if (!mounted || ok) return;
    _showSnack(_controller.workbenchError ?? '插件开关未生效');
  }

  Future<void> _togglePlugin(PluginEntry entry, bool enabled) async {
    final ok = await _controller.setWorkbenchPluginEnabled(
      entry.entryId,
      enabled,
    );
    if (!mounted || ok) return;
    _showSnack(_controller.workbenchError ?? 'Loader 条目开关未生效');
  }

  Future<void> _restartEnvironment() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      await _controller.restart();
      await _controller.loadWorkbench();
    } catch (error) {
      if (mounted) _showSnack(_controller.workbenchErrorText(error));
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  // ---------------------------------------------------------------------------
  // 技能页

  Widget _buildSkills(BuildContext context) {
    final snapshot = _controller.workbench;
    if (_controller.workbenchLoading && snapshot == null) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: '正在读取技能'),
      );
    }
    if (snapshot == null) return _failedState(context, '无法读取技能');
    if (!_controller.featureSupport.canReadSkills) {
      return _endpointMissingState(
        context,
        title: '当前 DSH 不支持技能工作台',
        details: 'Host 未提供 skills/list 端点；请升级 DSH 或改用支持技能列表的运行环境。',
      );
    }
    final groups = _skillIndexFor(snapshot).groups(query: _skillSearch.text);
    final wide = _isWide(context);
    final list = _skillList(context, snapshot, groups);
    final toolbar = Padding(
      padding: EdgeInsets.fromLTRB(
        AppLayout.horizontalPadding(context),
        AppMetrics.spaceLg,
        AppLayout.horizontalPadding(context),
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _searchToolbar(
            controller: _skillSearch,
            key: const Key('workbench-skill-search'),
            hint: '搜索技能名称、说明或路径',
            onRefresh: _controller.workbenchLoading ? null : _reload,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Align(
            alignment: Alignment.centerLeft,
            child: _createSkillButton(context, snapshot),
          ),
          if (snapshot.sessionId.isNotEmpty)
            if (projectSkillCreationRestriction(_controller.workspacePath)
                case final reason?)
              Text(reason, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
    if (!wide) {
      return Column(
        children: [
          toolbar,
          Expanded(child: list),
        ],
      );
    }
    final selected = _selectedSkill;
    return Column(
      children: [
        toolbar,
        Expanded(
          child: Row(
            key: const Key('workbench-skills-split'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: list),
              const VerticalDivider(width: 1),
              Expanded(
                flex: 4,
                child: selected == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppMetrics.spaceLg),
                          child: Text(
                            '选择左侧技能查看 SKILL.md。',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: context.appColors.textSecondary,
                                ),
                          ),
                        ),
                      )
                    : _detailPanel(selected),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _createSkillButton(
    BuildContext context,
    DevelopmentWorkbenchSnapshot snapshot,
  ) => TextButton.icon(
    key: const Key('workbench-create-skill'),
    onPressed:
        snapshot.sessionId.isEmpty ||
            projectSkillCreationRestriction(_controller.workspacePath) != null
        ? null
        : () => _createSkill(context),
    icon: const Icon(Icons.add_rounded),
    label: const Text('新建项目技能'),
  );

  Widget _skillList(
    BuildContext context,
    DevelopmentWorkbenchSnapshot snapshot,
    List<DevelopmentSkillGroup> groups,
  ) {
    final padding = AppLayout.horizontalPadding(context);
    if (snapshot.sessionId.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          padding,
          AppMetrics.spaceLg,
          padding,
          AppMetrics.spaceXxl,
        ),
        children: [
          _inlineNotice(context, '当前没有开发会话。技能由会话目录决定，请返回聊天页新建或打开一个开发会话。'),
        ],
      );
    }
    if (snapshot.skills.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          padding,
          AppMetrics.spaceLg,
          padding,
          AppMetrics.spaceXxl,
        ),
        children: [
          if (snapshot.skillError case final error?)
            _errorCard(
              context,
              '技能列表读取失败：${_controller.workbenchErrorText(error)}',
            )
          else
            _inlineNotice(context, '当前会话没有可用技能。'),
        ],
      );
    }
    if (groups.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          padding,
          AppMetrics.spaceLg,
          padding,
          AppMetrics.spaceXxl,
        ),
        children: [_inlineNotice(context, '没有匹配的技能。')],
      );
    }
    return ListView(
      key: const Key('workbench-skill-list'),
      padding: EdgeInsets.fromLTRB(
        padding,
        AppMetrics.spaceLg,
        padding,
        AppMetrics.spaceXxl,
      ),
      children: [
        for (final group in groups) ...[
          _groupHeader(context, group.title),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var index = 0; index < group.skills.length; index++) ...[
                  if (index > 0) const Divider(height: 1),
                  _skillRow(context, group.skills[index]),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceLg),
        ],
      ],
    );
  }

  Widget _skillRow(BuildContext context, DevelopmentSkillRecord record) {
    final info = record.info;
    return InkWell(
      key: ValueKey('workbench-skill-${info.name}-${record.source.name}'),
      onTap: () => _openSkill(context, record),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '/${info.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                _badge(context, info.modelInvocable ? '模型可调用' : '仅手动调用'),
              ],
            ),
            if (info.description.trim().isNotEmpty) ...[
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                info.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if ((info.whenToUse ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                '适用：${info.whenToUse}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ],
            if ((info.path ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                info.path!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openSkill(
    BuildContext context,
    DevelopmentSkillRecord record,
  ) async {
    if (_isWide(context)) {
      setState(() => _selectedSkill = record);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .82,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (_, _) =>
              (_controller.workbench?.skills.contains(record) ?? false)
              ? _detailPanel(record, sheetContext: sheetContext)
              : const Center(child: Text('技能列表已更新，请返回重新选择。')),
        ),
      ),
    );
  }

  Widget _detailPanel(
    DevelopmentSkillRecord record, {
    BuildContext? sheetContext,
  }) {
    ValueChanged<String>? action(ValueChanged<String>? callback) {
      if (callback == null) return null;
      return (text) {
        if (!(_controller.workbench?.skills.contains(record) ?? false)) return;
        if (sheetContext != null) Navigator.of(sheetContext).pop();
        _fillDraft(callback, text);
      };
    }

    return _SkillDetailPanel(
      key: ObjectKey(record),
      controller: _controller,
      record: record,
      onUseSkill: action(widget.onUseSkill),
      onCreateSkill: action(widget.onCreateSkill),
      closeOnAction: sheetContext != null,
    );
  }

  void _fillDraft(ValueChanged<String> callback, String text) {
    callback(text);
    if (ModalRoute.of(context)?.isCurrent == true) {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  Future<void> _createSkill(BuildContext context) async {
    final snapshot = _controller.workbench;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _SkillNameDialog(),
    );
    if (name == null || !mounted) return;
    if (!identical(snapshot, _controller.workbench)) {
      _showSnack('技能列表已更新，请重新创建。');
      return;
    }
    final template = buildDevelopmentSkillTemplate(name);
    final callback = widget.onCreateSkill;
    if (callback != null) {
      _fillDraft(callback, template);
      return;
    }
    await _copy(template, '已复制新建技能提示');
  }

  // ---------------------------------------------------------------------------
  // 共用状态与动作

  Future<void> _reload() => _controller.loadWorkbench();

  Widget _failedState(BuildContext context, String title) => ListView(
    padding: EdgeInsets.all(AppLayout.horizontalPadding(context)),
    children: [
      _stateMessage(
        context,
        icon: Icons.error_outline_rounded,
        title: title,
        details: _controller.workbenchError ?? '请重试；仍有问题时检查开发环境连接。',
        action: TextButton(
          key: const Key('workbench-retry'),
          onPressed: _controller.workbenchLoading ? null : _reload,
          child: const Text('重试'),
        ),
      ),
    ],
  );

  Widget _endpointMissingState(
    BuildContext context, {
    required String title,
    required String details,
  }) => ListView(
    padding: EdgeInsets.all(AppLayout.horizontalPadding(context)),
    children: [
      _stateMessage(
        context,
        icon: Icons.extension_off_outlined,
        title: title,
        details: details,
        action: TextButton(
          key: const Key('workbench-retry'),
          onPressed: _controller.workbenchLoading ? null : _reload,
          child: const Text('重新检测'),
        ),
      ),
    ],
  );

  Widget _stateMessage(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String details,
    Widget? action,
  }) => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceLg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: context.appColors.textSecondary),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Text(
          details,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          Align(alignment: Alignment.centerLeft, child: action),
        ],
      ],
    ),
  );

  Widget _restartBanner(BuildContext context) => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceMd),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.restart_alt_rounded, color: context.appColors.warning),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Text(
                '插件改动需要重启开发环境后生效。重启会先停止当前环境，会话与数据保留。',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceMd),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const Key('workbench-restart-environment'),
            onPressed: _restarting
                ? null
                : () => unawaited(_restartEnvironment()),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(_restarting ? '正在重启' : '重启开发环境'),
          ),
        ),
      ],
    ),
  );

  Widget _searchToolbar({
    required TextEditingController controller,
    required Key key,
    required String hint,
    required VoidCallback? onRefresh,
  }) => Row(
    children: [
      Expanded(
        child: TextField(
          key: key,
          controller: controller,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            prefixIcon: const Icon(
              Icons.search_rounded,
              size: AppMetrics.iconSm,
            ),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    onPressed: () {
                      controller.clear();
                      setState(() {});
                    },
                    icon: const Icon(
                      Icons.close_rounded,
                      size: AppMetrics.iconSm,
                    ),
                  ),
          ),
        ),
      ),
      const SizedBox(width: AppMetrics.spaceSm),
      IconButton(
        key: const Key('workbench-refresh'),
        tooltip: '刷新',
        onPressed: onRefresh,
        icon: const Icon(Icons.refresh_rounded),
      ),
    ],
  );

  Widget _groupHeader(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.labelMedium?.copyWith(color: context.appColors.textSecondary),
    ),
  );

  Widget _errorCard(BuildContext context, String message) => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceMd),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline_rounded, color: context.appColors.error),
        const SizedBox(width: AppMetrics.spaceSm),
        Expanded(
          child: Text(
            message,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
          ),
        ),
      ],
    ),
  );

  Widget _inlineNotice(BuildContext context, String message) => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceLg),
    child: Text(
      message,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: context.appColors.textSecondary),
    ),
  );

  Widget _badge(BuildContext context, String label) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceSm,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: context.appColors.primarySoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
    ),
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: context.appColors.primary),
    ),
  );

  Future<void> _copy(String text, String message) async {
    var feedback = message;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      feedback = '复制失败，请重试';
    }
    if (mounted) _showSnack(feedback);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

/// 技能详情：加载并预览 `SKILL.md`，提供调用与创建入口。
class _SkillDetailPanel extends StatefulWidget {
  const _SkillDetailPanel({
    super.key,
    required this.controller,
    required this.record,
    this.onUseSkill,
    this.onCreateSkill,
    this.closeOnAction = false,
  });

  final DevelopmentModeController controller;
  final DevelopmentSkillRecord record;
  final ValueChanged<String>? onUseSkill;
  final ValueChanged<String>? onCreateSkill;

  /// 底部弹层中执行动作后关闭本层，避免遮住聊天输入框。
  final bool closeOnAction;

  @override
  State<_SkillDetailPanel> createState() => _SkillDetailPanelState();
}

class _SkillDetailPanelState extends State<_SkillDetailPanel> {
  String? _content;
  String? _error;
  bool _loading = true;

  /// 快速切换技能时会有多个读取并发返回；只接受最新一次请求的结果。
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _SkillDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.info.path != widget.record.info.path ||
        oldWidget.record.info.name != widget.record.info.name) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final info = widget.record.info;
    if ((info.path ?? '').trim().isEmpty) {
      setState(() {
        _loading = false;
        _content = null;
        _error = '该技能没有可读取的 SKILL.md 路径。';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _content = null;
    });
    try {
      final content = await widget.controller.loadSkillDocument(info);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _content = content;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = widget.controller.workbenchErrorText(error);
      });
    }
  }

  void _useSkill() {
    final text = '/${widget.record.info.name} ';
    final callback = widget.onUseSkill;
    if (callback != null) {
      callback('$text${widget.controller.draft}');
      return;
    }
    unawaited(_copy(text, '已复制技能调用'));
  }

  Future<void> _createSkill() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _SkillNameDialog(),
    );
    if (name == null || !mounted) return;
    final template = buildDevelopmentSkillTemplate(name);
    final callback = widget.onCreateSkill;
    if (callback != null) {
      callback(template);
      return;
    }
    await _copy(template, '已复制新建技能提示');
  }

  Future<void> _copy(String text, String message) async {
    var feedback = message;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      feedback = '复制失败，请重试';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(feedback)));
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.record.info;
    return Container(
      key: const Key('workbench-skill-detail'),
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '/${info.name}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (widget.closeOnAction)
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              _badge(context, widget.record.source.label),
              _badge(context, info.modelInvocable ? '模型可调用' : '仅手动调用'),
            ],
          ),
          if (info.description.trim().isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(info.description),
          ],
          if ((info.whenToUse ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              '适用：${info.whenToUse}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ],
          if ((info.path ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            SelectableText(
              info.path!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          const Divider(height: 1),
          const SizedBox(height: AppMetrics.spaceMd),
          Expanded(
            child: SingleChildScrollView(
              key: const Key('workbench-skill-document'),
              child: _buildDocument(context),
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              FilledButton.icon(
                key: const Key('workbench-use-skill'),
                onPressed: _useSkill,
                icon: const Icon(Icons.playlist_add_check_rounded),
                label: Text(widget.onUseSkill == null ? '复制技能调用' : '使用技能'),
              ),
              OutlinedButton.icon(
                key: const Key('workbench-detail-create-skill'),
                onPressed:
                    projectSkillCreationRestriction(
                          widget.controller.workspacePath,
                        ) ==
                        null
                    ? () => unawaited(_createSkill())
                    : null,
                icon: const Icon(Icons.add_rounded),
                label: const Text('新建项目技能'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDocument(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(AppMetrics.spaceLg),
          child: CircularProgressIndicator(semanticsLabel: '正在读取技能文档'),
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('无法预览 SKILL.md', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            error,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
          ),
          if (widget.controller.featureSupport.canReadSkillFiles &&
              (widget.record.info.path?.trim().isNotEmpty ?? false))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('workbench-skill-document-retry'),
                onPressed: () => unawaited(_load()),
                child: const Text('重试'),
              ),
            ),
        ],
      );
    }
    final content = _content ?? '';
    if (content.trim().isEmpty) {
      return Text(
        'SKILL.md 为空。',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.appColors.textSecondary,
        ),
      );
    }
    return AssistantMarkdown(text: content, compact: true);
  }

  Widget _badge(BuildContext context, String label) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceSm,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: context.appColors.primarySoft,
      borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
    ),
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(color: context.appColors.primary),
    ),
  );
}

/// 新建项目技能的名称输入；名称只作为目录名，不直接写文件。
class _SkillNameDialog extends StatefulWidget {
  const _SkillNameDialog();

  @override
  State<_SkillNameDialog> createState() => _SkillNameDialogState();
}

class _SkillNameDialogState extends State<_SkillNameDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String value) {
    final text = value.trim();
    if (text.isEmpty) return '请输入技能名称';
    if (text.contains('/') || text.contains(r'\')) {
      return '名称不能包含路径分隔符';
    }
    if (text == '.' || text == '..') return '名称不能是 . 或 ..';
    return null;
  }

  void _submit() {
    final error = _validate(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('新建项目技能'),
    scrollable: true,
    insetPadding: const EdgeInsets.all(AppMetrics.spaceLg),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('workbench-create-skill-name'),
            controller: _controller,
            autofocus: true,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: '技能名称',
              helperText: '将生成 .dsh/skills/<名称>/SKILL.md 的创建提示',
              errorText: _error,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            'App 只把结构化提示填入输入框，由 Agent 在现有工具审批下创建文件。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('workbench-create-skill-confirm'),
        onPressed: _submit,
        child: const Text('填入提示'),
      ),
    ],
  );
}
