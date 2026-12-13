import 'package:flutter/material.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../application/backup/backup_models.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/shared/assistant_display_widgets.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';


/// 助手会话导出范围细化页：四种范围与搜索多选，空选时禁止提交。
class AssistantScopePage extends StatefulWidget {
  const AssistantScopePage({
    super.key,
    this.initial = const AssistantScope(),
    this.conversations = const [],
  });

  final AssistantScope initial;
  final List<AssistantConversationSummary> conversations;

  @override
  State<AssistantScopePage> createState() => _AssistantScopePageState();
}

class _AssistantScopePageState extends State<AssistantScopePage> {
  late AssistantScopeMode _mode = widget.initial.mode;
  late final Set<String> _sessionIds = {...widget.initial.sessionIds};
  late final Set<String> _folders = {...widget.initial.folders};
  late DateTime? _from = widget.initial.from;
  late DateTime? _to = widget.initial.to;
  String _query = '';

  bool get _canSubmit {
    if (_mode == AssistantScopeMode.sessions && _sessionIds.isEmpty) {
      return false;
    }
    if (_mode == AssistantScopeMode.range &&
        _from != null &&
        _to != null &&
        _from!.isAfter(_to!)) {
      return false;
    }
    return true;
  }

  List<AssistantConversationSummary> get _matchingConversations =>
      widget.conversations
          .where((item) => assistantConversationMatches(item, _query))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<String> get _folderNames {
    final names = <String>{};
    for (final conversation in widget.conversations) {
      names.add(conversation.folderName ?? '');
    }
    final hasUngrouped = names.remove('');
    final folders = names.toList()..sort();
    if (hasUngrouped) folders.add('');
    return folders;
  }

  String _modeLabel(AssistantScopeMode mode) => switch (mode) {
    AssistantScopeMode.all => '全部会话',
    AssistantScopeMode.range => '最近时段',
    AssistantScopeMode.folders => '按文件夹',
    AssistantScopeMode.sessions => '指定会话',
  };

  String _modeDescription(AssistantScopeMode mode) => switch (mode) {
    AssistantScopeMode.all => '导出全部已保存的会话及其记录',
    AssistantScopeMode.range => '按会话更新时间闭区间筛选',
    AssistantScopeMode.folders => '只导出所选文件夹中的会话',
    AssistantScopeMode.sessions => '搜索标题或工作区路径并多选',
  };

  String _dateLabel(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  Future<void> _pickDate({required bool from}) async {
    final initial = (from ? _from : _to) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2010),
      lastDate: DateTime(2100),
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (from) {
        _from = DateUtils.dateOnly(picked);
      } else {
        // 截止日期按整天闭区间处理，避免当天的会话被 00:00 截掉。
        _to = DateTime(picked.year, picked.month, picked.day, 23, 59, 59, 999);
      }
    });
  }

  void _submit() => Navigator.of(context).pop(
    AssistantScope(
      mode: _mode,
      sessionIds: _mode == AssistantScopeMode.sessions
          ? {..._sessionIds}
          : const {},
      folders: _mode == AssistantScopeMode.folders ? {..._folders} : const {},
      from: _mode == AssistantScopeMode.range ? _from : null,
      to: _mode == AssistantScopeMode.range ? _to : null,
      includeAttachments: widget.initial.includeAttachments,
      includeReadableLog: widget.initial.includeReadableLog,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: const AppTopBar(
        title: '助手会话范围',
        maxContentWidth: AppLayout.settingsFormMaxWidth,
        useDashboardWidthWhenFullScreen: false,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppLayout.settingsFormMaxWidth,
                  ),
                  child: ListView(
                    padding: AppLayout.pagePadding(context),
                    children: [
                      AppSectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppSectionHeader('会话范围'),
                            for (final mode in AssistantScopeMode.values)
                              ListTile(
                                key: Key('assistant-scope-mode-${mode.name}'),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: AppMetrics.spaceSm,
                                ),
                                leading: Icon(
                                  _mode == mode
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                  color: _mode == mode
                                      ? Theme.of(context).colorScheme.primary
                                      : null,
                                ),
                                title: Text(_modeLabel(mode)),
                                subtitle: Text(_modeDescription(mode)),
                                onTap: () => setState(() => _mode = mode),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      if (_mode == AssistantScopeMode.all)
                        AppSectionCard(
                          child: Text(
                            '将导出全部已保存的会话，以及它们的记录与可读日志。',
                            style: text.bodyMedium,
                          ),
                        ),
                      if (_mode == AssistantScopeMode.range)
                        _rangeCard(context, text),
                      if (_mode == AssistantScopeMode.folders)
                        _foldersCard(context, text),
                      if (_mode == AssistantScopeMode.sessions)
                        _sessionsCard(context, text),
                    ],
                  ),
                ),
              ),
            ),
            PageFooterBar(
              useDashboardWidthWhenFullScreen: false,
              child: AppSettingsFooterAction(
                child: FilledButton(
                  key: const Key('assistant-scope-confirm'),
                  onPressed: _canSubmit ? _submit : null,
                  child: Text(
                    _mode == AssistantScopeMode.sessions
                        ? '保存指定会话（${_sessionIds.length}）'
                        : '保存会话范围',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rangeCard(BuildContext context, TextTheme text) {
    final invalid = _from != null && _to != null && _from!.isAfter(_to!);
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionHeader('按更新时间筛选'),
          const SizedBox(height: AppMetrics.spaceSm),
          Text('闭区间；未设置的一端不设限。', style: text.bodyMedium),
          _dateTile(from: true),
          _dateTile(from: false),
          if (invalid)
            Text(
              '起始时间不能晚于截止时间。',
              style: text.bodyMedium?.copyWith(color: context.appColors.error),
            ),
        ],
      ),
    );
  }

  Widget _dateTile({required bool from}) {
    final value = from ? _from : _to;
    final name = from ? 'from' : 'to';
    return ListTile(
      key: Key('assistant-scope-$name'),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
      ),
      title: Text(from ? '起始时间' : '截止时间'),
      subtitle: Text(value == null ? '不设限' : _dateLabel(value)),
      trailing: value == null
          ? const Icon(Icons.calendar_today_outlined)
          : IconButton(
              key: Key('assistant-scope-$name-clear'),
              tooltip: '清除',
              onPressed: () => setState(() {
                if (from) {
                  _from = null;
                } else {
                  _to = null;
                }
              }),
              icon: const Icon(Icons.close_rounded),
            ),
      onTap: () => _pickDate(from: from),
    );
  }

  Widget _foldersCard(BuildContext context, TextTheme text) {
    final names = _folderNames;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionHeader('按文件夹'),
          const SizedBox(height: AppMetrics.spaceSm),
          if (names.isEmpty)
            Text('当前没有可选的会话文件夹。', style: text.bodyMedium)
          else
            Text('未分组会话单独列出。', style: text.bodyMedium),
          for (final name in names)
            CheckboxListTile(
              key: Key(
                'assistant-scope-folder-${name.isEmpty ? 'ungrouped' : name}',
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
              ),
              title: Text(name.isEmpty ? '未分组' : name),
              value: _folders.contains(name),
              onChanged: (checked) => setState(() {
                if (checked == true) {
                  _folders.add(name);
                } else {
                  _folders.remove(name);
                }
              }),
            ),
        ],
      ),
    );
  }

  Widget _sessionsCard(BuildContext context, TextTheme text) {
    final matches = _matchingConversations;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionHeader('指定会话'),
          const SizedBox(height: AppMetrics.spaceSm),
          TextField(
            key: const Key('assistant-scope-search'),
            decoration: const InputDecoration(
              hintText: '搜索标题或工作区路径',
              prefixIcon: Icon(Icons.search_rounded, size: AppMetrics.iconSm),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            _sessionIds.isEmpty
                ? '至少选择一个会话才能提交。'
                : '已选 ${_sessionIds.length} 个会话',
            style: text.bodyMedium?.copyWith(
              color: _sessionIds.isEmpty ? context.appColors.warning : null,
            ),
          ),
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
              child: Text('没有匹配的会话。', style: text.bodyMedium),
            ),
          for (final conversation in matches)
            CheckboxListTile(
              key: Key('assistant-scope-session-${conversation.id}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
              ),
              title: Text(
                conversation.title.isEmpty ? '未命名会话' : conversation.title,
              ),
              subtitle: Text(
                '${conversation.folderName ?? '未分组'} · '
                '${assistantConversationContextLabel(conversation)} · '
                '${assistantConversationTimeLabel(conversation)}',
              ),
              value: _sessionIds.contains(conversation.id),
              onChanged: (checked) => setState(() {
                if (checked == true) {
                  _sessionIds.add(conversation.id);
                } else {
                  _sessionIds.remove(conversation.id);
                }
              }),
            ),
        ],
      ),
    );
  }
}
