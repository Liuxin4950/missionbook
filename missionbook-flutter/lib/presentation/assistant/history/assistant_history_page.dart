import '../../../core/theme/app_motion.dart';
import '../../../application/errors/user_error_message.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_metrics.dart';
import '../../../application/assistant/assistant_conversation_store.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_empty_state.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/app_interactive_surface.dart';
import '../../widgets/app_search_field.dart';
import '../../widgets/page_surface.dart';
import '../shared/assistant_conversation_label.dart';
import '../shared/assistant_session_list.dart';

class AssistantHistoryPage extends StatefulWidget {
  const AssistantHistoryPage({super.key, required this.controller});
  final AssistantController controller;

  @override
  State<AssistantHistoryPage> createState() => _AssistantHistoryPageState();
}

class _AssistantHistoryPageState extends State<AssistantHistoryPage> {
  final _search = TextEditingController();
  String _folder = '';
  AssistantController get controller => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(
      title: _folder.isEmpty ? '会话记录' : _folder,
      maxContentWidth: 960,
      actions: [
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => PopupMenuButton<String>(
            tooltip: '筛选文件夹',
            icon: const Icon(Icons.folder_open_rounded),
            onSelected: (value) => setState(() => _folder = value),
            itemBuilder: (_) => [
              const PopupMenuItem(value: '', child: Text('所有会话')),
              for (final name
                  in controller.conversations
                      .map((item) => item.folderName)
                      .nonNulls
                      .toSet()
                      .toList()
                    ..sort())
                PopupMenuItem(value: name, child: Text(name)),
            ],
          ),
        ),
        if (_folder.isNotEmpty)
          IconButton(
            tooltip: '在$_folder中新建会话',
            icon: const Icon(Icons.add_rounded),
            onPressed: () async {
              try {
                await controller.startNewSession(folderName: _folder);
                if (context.mounted) Navigator.of(context).pop();
              } catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        userErrorMessage(error, fallback: '新建会话失败，请重试'),
                      ),
                    ),
                  );
                }
              }
            },
          ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          // 整窗呈现时铺满工作区；并排右栏保留列表限宽。
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, 960),
          ),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppLayout.horizontalPadding(context),
                  12,
                  AppLayout.horizontalPadding(context),
                  8,
                ),
                child: AppSearchField(
                  fieldKey: const Key('assistant-history-search'),
                  hintText: '搜索会话',
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  onClear: _search.text.isEmpty
                      ? null
                      : () => setState(_search.clear),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => _buildList(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildList(BuildContext context) {
    final query = _search.text;
    final conversations =
        controller.conversations
            .where(
              (item) =>
                  (_folder.isEmpty || item.folderName == _folder) &&
                  assistantConversationMatches(item, query),
            )
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (conversations.isEmpty) {
      return Center(
        child: AppEmptyState(
          title: query.trim().isEmpty ? '还没有保存的会话' : '没有匹配的会话',
          asset: 'assets/illustrations/chat-history-empty.png',
        ),
      );
    }
    final today = DateUtils.dateOnly(DateTime.now());
    // 先扁平化为「分组头 / 会话」行描述，Widget 交给 ListView.builder 按需构建，
    // 避免一次会话数量大时在首帧构造全部 tile。
    final rows = <_HistoryRow>[];
    String? previousGroup;
    for (final conversation in conversations) {
      final day = DateUtils.dateOnly(conversation.updatedAt.toLocal());
      final group = day == today
          ? '今天'
          : day == DateTime(today.year, today.month, today.day - 1)
          ? '昨天'
          : '更早';
      if (group != previousGroup) {
        rows.add(_HistoryRow.header(group));
        previousGroup = group;
      }
      rows.add(_HistoryRow.entry(conversation));
    }
    return ListView.builder(
      key: const Key('assistant-history-list'),
      padding: EdgeInsets.fromLTRB(
        AppLayout.horizontalPadding(context),
        0,
        AppLayout.horizontalPadding(context),
        24,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows.length,
      itemBuilder: (context, index) => _buildRow(context, rows[index]),
    );
  }

  Widget _buildRow(BuildContext context, _HistoryRow row) {
    final conversation = row.conversation;
    if (conversation == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceXs,
          AppMetrics.spaceXl,
          AppMetrics.spaceXs,
          AppMetrics.spaceSm,
        ),
        child: Text(
          row.label!,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
      );
    }
    final selected = conversation.id == controller.currentSessionId;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
      child: AppInteractiveSurface(
        key: ValueKey('assistant-conversation-${conversation.id}'),
        selected: selected,
        enabled: !controller.isBusy,
        onTap: controller.isBusy ? null : () => _open(context, conversation),
        semanticsLabel: conversation.title,
        borderRadius: AppMetrics.radiusMd,
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceMd,
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: context.appColors.primarySoft,
              foregroundColor: context.appColors.primary,
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: AppMetrics.iconMd,
              ),
            ),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    conversation.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceXs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${conversation.folderName == null ? '' : '${conversation.folderName} · '}'
                        '${assistantConversationContextLabel(conversation)} · '
                        '${assistantConversationTimeLabel(conversation)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (selected)
                        Text(
                          '当前',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: context.appColors.primary),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              popUpAnimationStyle: AppMotion.overlayStyle(context),
              tooltip: '会话操作 ${conversation.title}',
              enabled: !controller.isBusy,
              icon: const Icon(Icons.more_horiz),
              onSelected: (value) {
                if (value == 'move') {
                  moveAssistantConversation(context, controller, conversation);
                } else if (value == 'rename') {
                  _rename(context, conversation);
                } else if (value == 'delete') {
                  _delete(context, conversation);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'move', child: Text('移动到文件夹')),
                PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(value: 'delete', child: Text('删除会话')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    AssistantConversationSummary conversation,
  ) async {
    try {
      await controller.openConversation(conversation.id);
      if (context.mounted) Navigator.of(context).pop();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '会话操作未完成，请重试')),
          ),
        );
      }
    }
  }

  Future<void> _rename(
    BuildContext context,
    AssistantConversationSummary conversation,
  ) async {
    final title = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: (_) => _RenameConversationDialog(title: conversation.title),
    );
    if (title == null || title.isEmpty || !context.mounted) return;
    try {
      await controller.renameConversation(conversation.id, title);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '会话操作未完成，请重试')),
          ),
        );
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    AssistantConversationSummary conversation,
  ) async {
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除这段会话？',
      message: '只删除“${conversation.title}”的聊天记录，不会删除任务、目标或执行事实。',
      cancelText: '保留会话',
      confirmText: '删除会话',
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await controller.deleteConversation(conversation.id);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userErrorMessage(error, fallback: '会话操作未完成，请重试')),
          ),
        );
      }
    }
  }
}

/// 历史页的行描述：分组头（label）或一条会话（conversation）。
class _HistoryRow {
  const _HistoryRow.header(this.label) : conversation = null;
  const _HistoryRow.entry(this.conversation) : label = null;

  final String? label;
  final AssistantConversationSummary? conversation;
}

// 输入控制器随弹窗 State 释放，避免返回动画期间仍被 TextField 使用。
class _RenameConversationDialog extends StatefulWidget {
  const _RenameConversationDialog({required this.title});

  final String title;
  @override
  State<_RenameConversationDialog> createState() =>
      _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<_RenameConversationDialog> {
  late final _input = TextEditingController(text: widget.title);
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('重命名会话'),
    content: TextField(
      controller: _input,
      autofocus: true,
      maxLength: 120,
      decoration: const InputDecoration(labelText: '会话名称'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _input,
        builder: (context, value, _) => FilledButton(
          onPressed:
              value.text.trim().isEmpty || value.text.trim() == widget.title
              ? null
              : () => Navigator.of(context).pop(value.text.trim()),
          child: const Text('保存'),
        ),
      ),
    ],
  );
}
