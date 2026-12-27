import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_ports.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_menu.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_inputs.dart';

class AssistantSessionToolbar extends StatelessWidget {
  const AssistantSessionToolbar({
    super.key,
    required this.search,
    required this.searchKey,
    required this.onNew,
  });
  final TextEditingController search;
  final Key searchKey;
  final VoidCallback? onNew;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: search,
          builder: (context, value, _) => AppSearchField(
            fieldKey: searchKey,
            hintText: '搜索会话',
            controller: search,
            onClear: value.text.isEmpty ? null : search.clear,
          ),
        ),
      ),
      const SizedBox(width: AppMetrics.spaceXs),
      IconButton(
        key: const Key('assistant-sidebar-new'),
        tooltip: '开启新会话',
        onPressed: onNew,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(AppMetrics.searchFieldHeight),
          iconSize: AppMetrics.iconSm,
          padding: EdgeInsets.zero,
          foregroundColor: context.appColors.textSecondary,
        ),
        icon: const Icon(Icons.add_rounded),
      ),
    ],
  );
}

class AssistantSessionEntry {
  const AssistantSessionEntry({
    required this.id,
    required this.title,
    required this.timeLabel,
    this.icon = Icons.chat_bubble_outline_rounded,
    this.selected = false,
    this.enabled = true,
    this.running = false,
    this.onTap,
    this.onRename,
    this.onMove,
    this.onDelete,
  });

  final String id;
  final String title;
  final String timeLabel;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final bool running;
  final VoidCallback? onTap;

  final VoidCallback? onRename;
  final VoidCallback? onMove;
  final VoidCallback? onDelete;
}

class AssistantSessionGroup {
  const AssistantSessionGroup({
    required this.id,
    required this.label,
    required this.entries,
    this.tooltip,
    this.icon = Icons.folder_outlined,
    this.onNew,
  });

  final String id;
  final String label;
  final List<AssistantSessionEntry> entries;
  final String? tooltip;
  final IconData icon;
  final VoidCallback? onNew;
}

class AssistantSessionList extends StatefulWidget {
  const AssistantSessionList({
    super.key,
    required this.groups,
    required this.emptyLabel,
    this.itemKeyPrefix = 'assistant-session',
    this.searching = false,
  });

  final bool searching;

  final List<AssistantSessionGroup> groups;
  final String emptyLabel;
  final String itemKeyPrefix;

  @override
  State<AssistantSessionList> createState() => _AssistantSessionListState();
}

class _AssistantSessionListState extends State<AssistantSessionList> {
  final Set<String> _collapsed = <String>{};

  @override
  Widget build(BuildContext context) {
    if (widget.groups.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: AppMetrics.spaceLg),
          child: Text(
            widget.emptyLabel,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    final rows = <Object>[];
    for (final group in widget.groups) {
      rows.add(group);
      if (widget.searching || !_collapsed.contains(group.id)) {
        rows.addAll(group.entries);
      }
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row is AssistantSessionGroup) {
          return _groupHeader(context, row);
        }
        return _sessionTile(context, row as AssistantSessionEntry);
      },
    );
  }

  Widget _groupHeader(BuildContext context, AssistantSessionGroup group) {
    final collapsed = !widget.searching && _collapsed.contains(group.id);
    final header = AppInteractiveSurface(
      key: ValueKey('${widget.itemKeyPrefix}-group-${group.id}'),
      onTap: () => setState(() {
        if (collapsed) {
          _collapsed.remove(group.id);
        } else {
          _collapsed.add(group.id);
        }
      }),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      minHeight: _groupHeaderHeight,
      borderRadius: AppMetrics.radiusSm,
      child: Row(
        children: [
          Icon(
            group.icon,
            size: AppMetrics.iconSm,
            color: context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              group.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppMetrics.spaceXs),
          Text(
            '${group.entries.length}',
            semanticsLabel: '${group.entries.length} 个会话',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
          if (group.onNew != null)
            IconButton(
              tooltip: '在${group.label}中新建会话',
              icon: const Icon(Icons.add_rounded, size: AppMetrics.iconSm),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: group.onNew,
            ),
          Icon(
            collapsed
                ? Icons.keyboard_arrow_right_rounded
                : Icons.keyboard_arrow_down_rounded,
            size: AppMetrics.iconSm,
            color: context.appColors.textSecondary,
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: AppMetrics.spaceXs, bottom: 2),
      child: group.tooltip == null
          ? header
          : Tooltip(message: group.tooltip!, child: header),
    );
  }

  Widget _sessionTile(BuildContext context, AssistantSessionEntry entry) {
    final colors = Theme.of(context).colorScheme;
    final hasMenu =
        entry.selected &&
        (entry.onRename != null ||
            entry.onMove != null ||
            entry.onDelete != null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: AppInteractiveSurface(
        key: ValueKey('${widget.itemKeyPrefix}-${entry.id}'),
        selected: entry.selected,
        enabled: entry.enabled,
        onTap: entry.onTap,
        selectedColor: context.appColors.primarySoft.withValues(alpha: .65),
        padding: EdgeInsets.only(
          left: 10,
          right: hasMenu ? 6 : 10,
          top: 4,
          bottom: 4,
        ),
        minHeight: _sessionTileHeight,
        borderRadius: AppMetrics.radiusSm,
        child: Row(
          children: [
            Icon(
              entry.icon,
              size: AppMetrics.iconSm,
              color: entry.selected ? colors.primary : colors.onSurfaceVariant,
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Expanded(
              child: Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: entry.selected
                      ? context.appColors.primary
                      : context.appColors.textPrimary,
                  fontWeight: entry.selected
                      ? FontWeight.w500
                      : FontWeight.w400,
                ),
              ),
            ),
            if (entry.running) ...[
              const SizedBox(width: AppMetrics.spaceXs),
              Icon(Icons.circle, size: 8, color: context.appColors.primary),
            ],
            const SizedBox(width: AppMetrics.spaceSm),
            if (!hasMenu)
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    entry.timeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            if (hasMenu)
              PopupMenuButton<String>(
                key: ValueKey('${widget.itemKeyPrefix}-menu-${entry.id}'),
                popUpAnimationStyle: AppMotion.overlayStyle(context),
                tooltip: '会话操作',
                padding: EdgeInsets.zero,
                iconSize: AppMetrics.iconSm,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size.square(26),
                  fixedSize: const Size.square(26),
                  padding: EdgeInsets.zero,
                ),
                enabled: entry.enabled,
                onSelected: (value) {
                  if (value == 'move') {
                    entry.onMove?.call();
                  }
                  if (value == 'rename') {
                    entry.onRename?.call();
                  }
                  if (value == 'delete') {
                    entry.onDelete?.call();
                  }
                },
                itemBuilder: (_) => [
                  if (entry.onMove != null)
                    const PopupMenuItem(
                      value: 'move',
                      child: AppMenuLabel(
                        label: '移动到文件夹',
                        icon: Icons.drive_file_move_outline,
                      ),
                    ),
                  if (entry.onRename != null)
                    const PopupMenuItem(
                      value: 'rename',
                      child: AppMenuLabel(
                        label: '重命名',
                        icon: Icons.edit_outlined,
                      ),
                    ),
                  if (entry.onDelete != null)
                    const PopupMenuItem(
                      value: 'delete',
                      child: AppMenuLabel(
                        label: '删除',
                        icon: Icons.delete_outline_rounded,
                        destructive: true,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

const double _groupHeaderHeight = 30.0;
const double _sessionTileHeight = 34.0;

Future<void> moveAssistantConversation(
  BuildContext context,
  AssistantController controller,
  AssistantConversationSummary conversation,
) async {
  final folder = await pickConversationFolder(
    context,
    folders: controller.conversations.map((item) => item.folderName).nonNulls,
    current: conversation.folderName,
  );
  if (folder == null || !context.mounted) {
    return;
  }
  try {
    await controller.moveConversationToFolder(
      conversation.id,
      folder.isEmpty ? null : folder,
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '移动会话失败，请重试')),
        ),
      );
    }
  }
}

Future<String?> pickConversationFolder(
  BuildContext context, {
  required Iterable<String> folders,
  String? current,
}) {
  final names = folders.toSet().toList()..sort();
  String name = '';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        scrollable: true,
        title: const Text('移动到文件夹'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('assistant-folder-name'),
                maxLength: 80,
                decoration: const InputDecoration(labelText: '新文件夹名称'),
                onChanged: (value) => update(() => name = value.trim()),
                onSubmitted: (value) {
                  if (value.trim().isNotEmpty) {
                    Navigator.pop(context, value.trim());
                  }
                },
              ),
              for (final folder in ['', ...names])
                ListTile(
                  title: Text(folder.isEmpty ? '移出文件夹' : folder),
                  selected: folder == (current ?? ''),
                  onTap: () => Navigator.pop(context, folder),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: name.isEmpty ? null : () => Navigator.pop(context, name),
            child: const Text('创建并移入'),
          ),
        ],
      ),
    ),
  );
}

Future<String?> showAssistantRenameDialog(
  BuildContext context, {
  required String initialTitle,
}) async {
  final title = await showDialog<String>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: (_) => _AssistantRenameDialog(initialTitle: initialTitle),
  );
  final value = title?.trim();
  return value == null || value.isEmpty ? null : value;
}

class _AssistantRenameDialog extends StatefulWidget {
  const _AssistantRenameDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_AssistantRenameDialog> createState() => _AssistantRenameDialogState();
}

class _AssistantRenameDialogState extends State<_AssistantRenameDialog> {
  late final _controller = TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('重命名会话'),
    content: TextField(
      key: const Key('assistant-rename-input'),
      controller: _controller,
      autofocus: true,
      maxLength: 80,
      decoration: const InputDecoration(labelText: '会话标题'),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) {
          final next = value.text.trim();
          final enabled = next.isNotEmpty && next != widget.initialTitle.trim();
          return FilledButton(
            onPressed: enabled ? () => Navigator.pop(context, next) : null,
            child: const Text('保存'),
          );
        },
      ),
    ],
  );
}
