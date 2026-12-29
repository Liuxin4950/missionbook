import '../../widgets/app_notice.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_session_features.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';
import 'chat_composer_controls.dart';

enum DevelopmentPlusAction {
  camera,
  image,
  file,
  exportLog,
  mention,
  goal,
  plan,
  feedback,
  compact,
  permission,
  model,
}

class _ComposerPopoverCard extends StatelessWidget {
  const _ComposerPopoverCard({
    super.key,
    required this.child,
    this.maxHeight = 320,
  });

  final Widget child;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    return Material(
      color: appColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: appColors.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        side: BorderSide(color: appColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.min(
            maxHeight,
            MediaQuery.sizeOf(context).height * 0.45,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceSm),
          child: child,
        ),
      ),
    );
  }
}

Widget _popoverHeader(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
  child: Text(
    title,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: context.appColors.textSecondary,
      fontWeight: FontWeight.w600,
    ),
  ),
);

List<DevelopmentSlashCommand> orderDevelopmentSlashCommands(
  List<DevelopmentSlashCommand> commands,
  String query,
) {
  if (query.trim().isNotEmpty) return commands;
  final regular = <DevelopmentSlashCommand>[];
  final skills = <DevelopmentSlashCommand>[];
  for (final item in commands) {
    if (item.kind == DevelopmentSlashCommandKind.skill) {
      skills.add(item);
    } else {
      regular.add(item);
    }
  }
  return [...regular, ...skills];
}

List<DevelopmentPlusAction> visibleDevelopmentPlusActions({
  required bool showCamera,
  required bool canChangeModel,
  required bool canExport,
}) => [
  if (showCamera) DevelopmentPlusAction.camera,
  DevelopmentPlusAction.image,
  DevelopmentPlusAction.file,
  DevelopmentPlusAction.mention,
  DevelopmentPlusAction.goal,
  DevelopmentPlusAction.plan,
  DevelopmentPlusAction.feedback,
  DevelopmentPlusAction.compact,
  DevelopmentPlusAction.permission,
  if (canChangeModel) DevelopmentPlusAction.model,
  if (canExport) DevelopmentPlusAction.exportLog,
];

class DevelopmentPlusPanel extends StatefulWidget {
  const DevelopmentPlusPanel({
    super.key,
    required this.planModeActive,
    required this.hasGoal,
    required this.canChangeModel,
    this.showCamera = false,
    this.canExport = false,
    this.highlightedIndex = -1,
    required this.onSelect,
  });

  final bool planModeActive;
  final bool hasGoal;
  final bool canChangeModel;
  final bool showCamera;
  final bool canExport;
  final int highlightedIndex;
  final ValueChanged<DevelopmentPlusAction> onSelect;

  @override
  State<DevelopmentPlusPanel> createState() => _DevelopmentPlusPanelState();
}

class _DevelopmentPlusPanelState extends State<DevelopmentPlusPanel> {
  final _itemKeys = <DevelopmentPlusAction, GlobalKey>{};

  GlobalKey _keyFor(DevelopmentPlusAction action) =>
      _itemKeys.putIfAbsent(action, GlobalKey.new);

  @override
  void didUpdateWidget(covariant DevelopmentPlusPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlightedIndex != widget.highlightedIndex &&
        widget.highlightedIndex >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final actions = visibleDevelopmentPlusActions(
          showCamera: widget.showCamera,
          canChangeModel: widget.canChangeModel,
          canExport: widget.canExport,
        );
        if (widget.highlightedIndex >= actions.length) return;
        final ctx = _itemKeys[actions[widget.highlightedIndex]]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final actions = visibleDevelopmentPlusActions(
      showCamera: widget.showCamera,
      canChangeModel: widget.canChangeModel,
      canExport: widget.canExport,
    );
    final highlighted =
        widget.highlightedIndex >= 0 && widget.highlightedIndex < actions.length
        ? actions[widget.highlightedIndex]
        : null;

    Widget row(
      DevelopmentPlusAction action,
      IconData icon,
      String title, {
      String? alias,
      String? description,
      bool enabled = true,
      bool active = false,
    }) {
      final isHighlighted = action == highlighted;
      final selected = active || isHighlighted;
      final color = !enabled
          ? colors.onDisabled
          : selected
          ? colors.primary
          : colors.textPrimary;
      return Container(
        key: _keyFor(action),
        child: ChatComposerOption(
          key: Key('development-plus-${action.name}'),
          selected: selected,
          enabled: enabled,
          onTap: enabled ? () => widget.onSelect(action) : null,
          child: Row(
            children: [
              Icon(icon, size: AppMetrics.iconSm, color: color),
              const SizedBox(width: AppMetrics.spaceSm),
              Text(
                title,
                style: text.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (alias != null) ...[
                const SizedBox(width: AppMetrics.spaceXs),
                Text(
                  alias,
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: description == null
                    ? const SizedBox.shrink()
                    : Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: text.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
              ),
              if (active) ...[
                const SizedBox(width: AppMetrics.spaceXs),
                Icon(
                  Icons.check_rounded,
                  size: AppMetrics.iconSm,
                  color: colors.primary,
                ),
              ],
            ],
          ),
        ),
      );
    }

    return _ComposerPopoverCard(
      key: const Key('development-plus-panel'),
      maxHeight: 380,
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _popoverHeader(context, '添加'),
            if (widget.showCamera)
              row(
                DevelopmentPlusAction.camera,
                Icons.photo_camera_outlined,
                '拍照',
              ),
            row(DevelopmentPlusAction.image, Icons.image_outlined, '图片'),
            row(DevelopmentPlusAction.file, Icons.attach_file_rounded, '文件'),
            row(
              DevelopmentPlusAction.mention,
              Icons.alternate_email_rounded,
              '引用',
              alias: '@',
              description: '引用项目文件或历史对话',
            ),
            row(
              DevelopmentPlusAction.goal,
              Icons.flag_outlined,
              '目标',
              alias: 'goal',
              active: widget.hasGoal,
              description: widget.hasGoal ? '查看或调整长期目标' : '设置长期任务目标',
            ),
            row(
              DevelopmentPlusAction.plan,
              Icons.edit_note_rounded,
              '计划',
              alias: 'plan',
              active: widget.planModeActive,
              description: '进入或退出计划模式',
            ),
            row(
              DevelopmentPlusAction.feedback,
              Icons.send_outlined,
              '反馈',
              alias: 'feedback',
              description: '发送关于当前会话的反馈',
            ),
            const Divider(height: 10),
            _popoverHeader(context, '指令'),
            row(
              DevelopmentPlusAction.compact,
              Icons.compress_rounded,
              '压缩',
              alias: 'compact',
              description: '压缩以上对话内容',
            ),
            row(
              DevelopmentPlusAction.permission,
              Icons.shield_outlined,
              '权限',
              alias: 'permission',
              description: '切换权限预设（沙箱与审批策略）',
            ),
            row(
              DevelopmentPlusAction.model,
              Icons.tune_rounded,
              '模型',
              alias: 'model',
              enabled: widget.canChangeModel,
              description: '选择本会话使用的模型',
            ),
            row(
              DevelopmentPlusAction.exportLog,
              Icons.download_rounded,
              '下载日志',
              enabled: widget.canExport,
            ),
          ],
        ),
      ),
    );
  }
}

class DevelopmentSlashPalette extends StatefulWidget {
  const DevelopmentSlashPalette({
    super.key,
    required this.commands,
    required this.query,
    required this.highlightedIndex,
    required this.onSelect,
  });

  final List<DevelopmentSlashCommand> commands;
  final String query;
  final int highlightedIndex;
  final ValueChanged<DevelopmentSlashCommand> onSelect;

  @override
  State<DevelopmentSlashPalette> createState() =>
      _DevelopmentSlashPaletteState();
}

class _DevelopmentSlashPaletteState extends State<DevelopmentSlashPalette> {
  final _itemKeys = <int, GlobalKey>{};

  @override
  void didUpdateWidget(covariant DevelopmentSlashPalette oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlightedIndex != widget.highlightedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctx = _itemKeys[widget.highlightedIndex]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final grouped = widget.query.trim().isEmpty;
    final ordered = orderDevelopmentSlashCommands(
      widget.commands,
      widget.query,
    );

    Widget row(DevelopmentSlashCommand command, int flatIndex) {
      final selected = flatIndex == widget.highlightedIndex;
      final isSkill = command.kind == DevelopmentSlashCommandKind.skill;
      return Container(
        key: _itemKeys.putIfAbsent(flatIndex, GlobalKey.new),
        child: ChatComposerOption(
          key: Key('development-slash-item-${command.name}'),
          selected: selected,
          onTap: () => widget.onSelect(command),
          child: Row(
            children: [
              Icon(
                _commandIcon(command),
                size: AppMetrics.iconSm,
                color: selected ? colors.primary : colors.textSecondary,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Text(
                command.label == command.name
                    ? '/${command.name}'
                    : '${command.label}  /${command.name}',
                style: text.bodyMedium?.copyWith(
                  color: selected ? colors.primary : colors.textPrimary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (isSkill) ...[
                const SizedBox(width: AppMetrics.spaceXs),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primarySoft,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                  ),
                  child: Text(
                    '技能',
                    style: text.labelSmall?.copyWith(color: colors.primary),
                  ),
                ),
              ],
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  command.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final regular = <({int index, DevelopmentSlashCommand item})>[];
    final skills = <({int index, DevelopmentSlashCommand item})>[];
    for (var i = 0; i < ordered.length; i++) {
      final item = ordered[i];
      if (grouped && item.kind == DevelopmentSlashCommandKind.skill) {
        skills.add((index: i, item: item));
      } else {
        regular.add((index: i, item: item));
      }
    }

    return _ComposerPopoverCard(
      key: const Key('development-slash-palette'),
      maxHeight: 280,
      child: ordered.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
              child: Text(
                '没有匹配的指令或技能',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: colors.textSecondary),
              ),
            )
          : SingleChildScrollView(
              primary: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (grouped && regular.isNotEmpty)
                    _popoverHeader(context, '指令'),
                  for (final entry in regular) row(entry.item, entry.index),
                  if (grouped && skills.isNotEmpty) ...[
                    if (regular.isNotEmpty) const Divider(height: 10),
                    _popoverHeader(context, '技能 · Skills'),
                    for (final entry in skills) row(entry.item, entry.index),
                  ],
                ],
              ),
            ),
    );
  }

  static IconData _commandIcon(DevelopmentSlashCommand command) {
    if (command.kind == DevelopmentSlashCommandKind.skill) {
      return Icons.auto_awesome_outlined;
    }
    return switch (command.name) {
      'compact' => Icons.compress_rounded,
      'permission' => Icons.shield_outlined,
      'plan' => Icons.edit_note_rounded,
      'goal' => Icons.flag_outlined,
      'feedback' => Icons.send_outlined,
      'side' => Icons.alt_route_rounded,
      'model' => Icons.tune_rounded,
      'export' => Icons.download_rounded,
      'new' => Icons.add_comment_outlined,
      'workbench' => Icons.widgets_outlined,
      _ => Icons.terminal_rounded,
    };
  }
}

sealed class DevelopmentMentionItem {
  const DevelopmentMentionItem();
}

final class DevelopmentFileMentionItem extends DevelopmentMentionItem {
  const DevelopmentFileMentionItem(this.candidate);
  final FileReferenceCandidate candidate;
}

final class DevelopmentSessionMentionItem extends DevelopmentMentionItem {
  const DevelopmentSessionMentionItem(this.candidate);
  final SessionReferenceCandidate candidate;
}

class DevelopmentMentionPicker extends StatefulWidget {
  const DevelopmentMentionPicker({
    super.key,
    required this.loading,
    required this.files,
    required this.sessions,
    required this.highlightedIndex,
    required this.onSelectFile,
    required this.onDrillDirectory,
    required this.onSelectSession,
  });

  final bool loading;
  final List<FileReferenceCandidate> files;
  final List<SessionReferenceCandidate> sessions;
  final int highlightedIndex;
  final ValueChanged<FileReferenceCandidate> onSelectFile;
  final ValueChanged<FileReferenceCandidate> onDrillDirectory;
  final ValueChanged<SessionReferenceCandidate> onSelectSession;

  @override
  State<DevelopmentMentionPicker> createState() =>
      _DevelopmentMentionPickerState();
}

class _DevelopmentMentionPickerState extends State<DevelopmentMentionPicker> {
  final _itemKeys = <int, GlobalKey>{};

  @override
  void didUpdateWidget(covariant DevelopmentMentionPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlightedIndex != widget.highlightedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctx = _itemKeys[widget.highlightedIndex]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final files = widget.files;
    final sessions = widget.sessions;
    final loading = widget.loading;
    final items = <DevelopmentMentionItem>[
      for (final file in files) DevelopmentFileMentionItem(file),
      for (final session in sessions) DevelopmentSessionMentionItem(session),
    ];

    return _ComposerPopoverCard(
      key: const Key('development-mention-picker'),
      maxHeight: 280,
      child: loading && items.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
              child: Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          : items.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceMd),
              child: Text(
                '没有匹配的项目文件或对话',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: colors.textSecondary),
              ),
            )
          : SingleChildScrollView(
              primary: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (files.isNotEmpty) _popoverHeader(context, '文件与目录'),
                  for (var i = 0; i < files.length; i++)
                    Container(
                      key: _itemKeys.putIfAbsent(i, GlobalKey.new),
                      child: _mentionRow(
                        context,
                        selected: i == widget.highlightedIndex,
                        icon: files[i].isDirectory
                            ? Icons.folder_outlined
                            : Icons.description_outlined,
                        title: files[i].isDirectory
                            ? '${files[i].name}/'
                            : files[i].name,
                        subtitle: files[i].parent.isEmpty
                            ? null
                            : files[i].parent,
                        onTap: () => widget.onSelectFile(files[i]),
                        trailing: files[i].isDirectory
                            ? IconButton(
                                tooltip: '进入目录',
                                onPressed: () =>
                                    widget.onDrillDirectory(files[i]),
                                icon: Icon(
                                  Icons.chevron_right_rounded,
                                  size: AppMetrics.iconSm,
                                  color: colors.textSecondary,
                                ),
                              )
                            : null,
                      ),
                    ),
                  if (sessions.isNotEmpty) ...[
                    if (files.isNotEmpty) const Divider(height: 10),
                    _popoverHeader(context, '历史对话'),
                    for (var i = 0; i < sessions.length; i++)
                      Container(
                        key: _itemKeys.putIfAbsent(
                          files.length + i,
                          GlobalKey.new,
                        ),
                        child: _mentionRow(
                          context,
                          selected: files.length + i == widget.highlightedIndex,
                          icon: Icons.forum_outlined,
                          title: sessions[i].title,
                          onTap: () => widget.onSelectSession(sessions[i]),
                          trailing: sessions[i].sameWorkspace
                              ? Text(
                                  '同工作区',
                                  style: text.bodySmall?.copyWith(
                                    color: colors.primary,
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _mentionRow(
    BuildContext context, {
    required bool selected,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    String? subtitle,
    Widget? trailing,
  }) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final titleColor = selected ? colors.primary : colors.textPrimary;
    return ChatComposerOption(
      selected: selected,
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            icon,
            size: AppMetrics.iconSm,
            color: selected ? colors.primary : colors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(color: titleColor),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(left: AppMetrics.spaceSm),
              child: trailing,
            ),
        ],
      ),
    );
  }
}

class DevelopmentGoalSheet extends StatefulWidget {
  const DevelopmentGoalSheet({super.key, required this.controller});
  final DevelopmentModeController controller;

  @override
  State<DevelopmentGoalSheet> createState() => _DevelopmentGoalSheetState();
}

class _DevelopmentGoalSheetState extends State<DevelopmentGoalSheet> {
  late final _objective = TextEditingController(
    text: widget.controller.transcript.goal?.goal.objective ?? '',
  );
  bool _editing = false;

  @override
  void dispose() {
    _objective.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        showAppNotice(context, widget.controller.describeError(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final goal = controller.transcript.goal;
    final snapshot = goal?.goal;
    final colors = context.appColors;
    final disabled = controller.updatingGoal;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceLg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, color: colors.primary),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    snapshot == null ? '设置长期目标' : '当前长期目标',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            if (snapshot == null || _editing) ...[
              TextField(
                key: const Key('development-goal-input'),
                controller: _objective,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '目标内容',
                  hintText: '例如：完成当前模块的改造并通过全部测试',
                ),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_editing)
                    TextButton(
                      onPressed: () => setState(() => _editing = false),
                      child: const Text('取消'),
                    ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  FilledButton(
                    key: const Key('development-goal-submit'),
                    onPressed: disabled
                        ? null
                        : () {
                            final text = _objective.text.trim();
                            if (text.isEmpty) return;
                            unawaited(
                              _run(
                                () => snapshot == null
                                    ? controller.createGoal(text)
                                    : controller.editGoal(text),
                              ),
                            );
                          },
                    child: Text(snapshot == null ? '创建目标' : '保存修改'),
                  ),
                ],
              ),
            ] else ...[
              AppSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      snapshot.objective,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      '第 ${goal!.roundsStarted} 轮 · ${_phaseLabel(snapshot.phase)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    if (snapshot.blockedReason?.message case final reason?
                        when reason.trim().isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        reason,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: colors.error),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppMetrics.spaceMd),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceSm,
                children: [
                  OutlinedButton.icon(
                    onPressed: disabled
                        ? null
                        : () => setState(() {
                            _objective.text = snapshot.objective;
                            _editing = true;
                          }),
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('修改'),
                  ),
                  if (snapshot.phase == GoalPhase.active)
                    OutlinedButton.icon(
                      onPressed: disabled
                          ? null
                          : () => unawaited(_run(controller.pauseGoal)),
                      icon: const Icon(
                        Icons.pause_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('暂停'),
                    )
                  else if (snapshot.phase == GoalPhase.paused ||
                      snapshot.phase == GoalPhase.blocked)
                    FilledButton.tonalIcon(
                      onPressed: disabled
                          ? null
                          : () => unawaited(_run(controller.resumeGoal)),
                      icon: const Icon(
                        Icons.play_arrow_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('继续'),
                    ),
                  if (snapshot.phase != GoalPhase.complete)
                    FilledButton.icon(
                      onPressed: disabled
                          ? null
                          : () => unawaited(_run(controller.completeGoal)),
                      icon: const Icon(
                        Icons.check_rounded,
                        size: AppMetrics.iconSm,
                      ),
                      label: const Text('完成'),
                    ),
                  TextButton.icon(
                    onPressed: disabled
                        ? null
                        : () => unawaited(_run(controller.clearGoal)),
                    style: AppTheme.textActionStyle(
                      foregroundColor: colors.error,
                    ),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('清除目标'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _phaseLabel(GoalPhase phase) => switch (phase) {
    GoalPhase.active => '进行中',
    GoalPhase.paused => '已暂停',
    GoalPhase.blocked => '受阻',
    GoalPhase.complete => '已完成',
  };
}

Future<void> showDevelopmentFeedbackDialog(
  BuildContext context,
  DevelopmentModeController controller,
) async {
  final input = TextEditingController();
  try {
    final text = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('发送会话反馈'),
        content: SizedBox(
          width: math.min(460, MediaQuery.sizeOf(dialogContext).width - 80),
          child: TextField(
            controller: input,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: '反馈内容',
              hintText: '描述你对当前会话的体验、问题或建议',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, input.text.trim()),
            child: const Text('发送'),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty || !context.mounted) return;
    await controller.executeSlashCommand('/feedback $text');
    if (context.mounted) {
      showAppNotice(context, '反馈已发送');
    }
  } catch (error) {
    if (context.mounted) {
      showAppNotice(context, controller.describeError(error));
    }
  } finally {
    input.dispose();
  }
}

Future<void> showDevelopmentGoalSheet(
  BuildContext context,
  DevelopmentModeController controller,
) => showAdaptiveSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => DevelopmentGoalSheet(controller: controller),
);
