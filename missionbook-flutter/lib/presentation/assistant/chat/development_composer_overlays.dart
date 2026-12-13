import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_session_features.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_sheets.dart';

/// `+` 菜单动作，复刻原版 DSH 网页端的「添加 + 指令」分组。
enum DevelopmentPlusAction {
  camera,
  image,
  file,
  mention,
  goal,
  plan,
  feedback,
  compact,
  permission,
  model,
  exportLog,
  workbench,
}

/// 输入区正上方悬浮卡片共用容器，风格对齐 `ChatModelControl` 浮层。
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
    final effectiveMaxHeight = math.min(
      maxHeight,
      MediaQuery.sizeOf(context).height * 0.45,
    );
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
        constraints: BoxConstraints(maxHeight: effectiveMaxHeight),
        child: Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceSm),
          child: child,
        ),
      ),
    );
  }
}

/// `+` 弹出面板：添加（图片、文件、引用、目标、计划、反馈）与指令（压缩、权限、模型、导出、工作台）。
class DevelopmentPlusPanel extends StatelessWidget {
  const DevelopmentPlusPanel({
    super.key,
    required this.showCamera,
    required this.planModeActive,
    required this.hasGoal,
    required this.canExport,
    required this.canChangeModel,
    required this.onSelect,
    required this.onClose,
  });

  final bool showCamera;
  final bool planModeActive;
  final bool hasGoal;
  final bool canExport;
  final bool canChangeModel;
  final ValueChanged<DevelopmentPlusAction> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;

    Widget groupHeader(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Text(
        title,
        style: text.labelSmall?.copyWith(
          color: colors.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    Widget row({
      required DevelopmentPlusAction action,
      required IconData icon,
      required String title,
      String? alias,
      String? description,
      bool enabled = true,
      bool active = false,
    }) => AppInteractiveSurface(
      key: Key('development-plus-${action.name}'),
      selected: active,
      enabled: enabled,
      borderRadius: AppMetrics.radiusMd,
      minHeight: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      onTap: enabled
          ? () {
              onClose();
              onSelect(action);
            }
          : null,
      child: Row(
        children: [
          Icon(
            icon,
            size: AppMetrics.iconSm,
            color: !enabled
                ? colors.onDisabled
                : active
                ? colors.primary
                : colors.textPrimary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Text(
            title,
            style: text.bodyMedium?.copyWith(
              color: !enabled
                  ? colors.onDisabled
                  : active
                  ? colors.primary
                  : colors.textPrimary,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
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
    );

    return _ComposerPopoverCard(
      key: const Key('development-plus-panel'),
      maxHeight: 380,
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            groupHeader('添加'),
            if (showCamera)
              row(
                action: DevelopmentPlusAction.camera,
                icon: Icons.photo_camera_outlined,
                title: '拍照',
                description: '拍摄照片发送给 DSH',
              ),
            row(
              action: DevelopmentPlusAction.image,
              icon: Icons.image_outlined,
              title: '图片',
              description: '上传图片到当前对话',
            ),
            row(
              action: DevelopmentPlusAction.file,
              icon: Icons.attach_file_rounded,
              title: '文件',
              alias: 'file',
              description: '上传文件到工作区',
            ),
            row(
              action: DevelopmentPlusAction.mention,
              icon: Icons.alternate_email_rounded,
              title: '引用',
              alias: '@',
              description: '引用项目文件或历史对话',
            ),
            row(
              action: DevelopmentPlusAction.goal,
              icon: Icons.flag_outlined,
              title: '目标',
              alias: 'goal',
              active: hasGoal,
              description: hasGoal ? '查看或调整长期目标' : '设置长期任务目标',
            ),
            row(
              action: DevelopmentPlusAction.plan,
              icon: Icons.edit_note_rounded,
              title: '计划',
              alias: 'plan',
              active: planModeActive,
              description: '进入或退出计划模式',
            ),
            row(
              action: DevelopmentPlusAction.feedback,
              icon: Icons.send_outlined,
              title: '反馈',
              alias: 'feedback',
              description: '发送关于当前会话的反馈',
            ),
            const Divider(height: 10),
            groupHeader('指令'),
            row(
              action: DevelopmentPlusAction.compact,
              icon: Icons.compress_rounded,
              title: '压缩',
              alias: 'compact',
              description: '压缩以上对话内容',
            ),
            row(
              action: DevelopmentPlusAction.permission,
              icon: Icons.shield_outlined,
              title: '权限',
              alias: 'permission',
              description: '切换权限预设（沙箱与审批策略）',
            ),
            row(
              action: DevelopmentPlusAction.model,
              icon: Icons.tune_rounded,
              title: '模型',
              alias: 'model',
              enabled: canChangeModel,
              description: '选择本会话使用的模型',
            ),
            row(
              action: DevelopmentPlusAction.exportLog,
              icon: Icons.download_rounded,
              title: '下载日志',
              alias: 'export',
              enabled: canExport,
              description: '将当前会话内容导出为 ZIP',
            ),
            row(
              action: DevelopmentPlusAction.workbench,
              icon: Icons.widgets_outlined,
              title: '插件与技能',
              alias: 'workbench',
              description: '查看并管理 DSH 插件与技能',
            ),
          ],
        ),
      ),
    );
  }
}

/// `/` 斜杠命令与技能补全浮层：空查询分组展示「指令 / 技能」，有关键词时按相关性排序。
class DevelopmentSlashPalette extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final grouped = query.trim().isEmpty;

    Widget row(DevelopmentSlashCommand command, int flatIndex) {
      final selected = flatIndex == highlightedIndex;
      final isSkill = command.kind == DevelopmentSlashCommandKind.skill;
      return AppInteractiveSurface(
        key: Key('development-slash-item-${command.name}'),
        selected: selected,
        borderRadius: AppMetrics.radiusMd,
        minHeight: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        onTap: () => onSelect(command),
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
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.primarySoft,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                ),
                child: Text(
                  '技能',
                  style: text.labelSmall?.copyWith(
                    color: colors.primary,
                    fontSize: 10,
                  ),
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
      );
    }

    final regular = <({int index, DevelopmentSlashCommand item})>[];
    final skills = <({int index, DevelopmentSlashCommand item})>[];
    for (var i = 0; i < commands.length; i++) {
      final item = commands[i];
      if (grouped && item.kind == DevelopmentSlashCommandKind.skill) {
        skills.add((index: i, item: item));
      } else {
        regular.add((index: i, item: item));
      }
    }

    return _ComposerPopoverCard(
      key: const Key('development-slash-palette'),
      maxHeight: 280,
      child: commands.isEmpty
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
                    _paletteHeader(context, '指令'),
                  for (final entry in regular) row(entry.item, entry.index),
                  if (grouped && skills.isNotEmpty) ...[
                    if (regular.isNotEmpty) const Divider(height: 10),
                    _paletteHeader(context, '技能 · Skills'),
                    for (final entry in skills) row(entry.item, entry.index),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _paletteHeader(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: context.appColors.textSecondary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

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

/// `@` 引用选择条目（文件/目录 或 历史会话/子代理）。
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

/// `@` 文件与对话引用浮层：150ms 防抖查询，支持目录进入与键盘高亮。
class DevelopmentMentionPicker extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final items = <DevelopmentMentionItem>[
      for (final file in files) DevelopmentFileMentionItem(file),
      for (final session in sessions) DevelopmentSessionMentionItem(session),
    ];

    Widget header(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Text(
        title,
        style: text.labelSmall?.copyWith(
          color: colors.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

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
                  if (files.isNotEmpty) header('文件与目录'),
                  for (var i = 0; i < files.length; i++)
                    _fileRow(
                      context,
                      files[i],
                      selected: i == highlightedIndex,
                    ),
                  if (sessions.isNotEmpty) ...[
                    if (files.isNotEmpty) const Divider(height: 10),
                    header('历史对话'),
                    for (var i = 0; i < sessions.length; i++)
                      _sessionRow(
                        context,
                        sessions[i],
                        selected: files.length + i == highlightedIndex,
                      ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _fileRow(
    BuildContext context,
    FileReferenceCandidate file, {
    required bool selected,
  }) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return AppInteractiveSurface(
      selected: selected,
      borderRadius: AppMetrics.radiusMd,
      minHeight: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      onTap: () => onSelectFile(file),
      child: Row(
        children: [
          Icon(
            file.isDirectory
                ? Icons.folder_outlined
                : Icons.description_outlined,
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
                  file.isDirectory ? '${file.name}/' : file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    color: selected ? colors.primary : colors.textPrimary,
                  ),
                ),
                if (file.parent.isNotEmpty)
                  Text(
                    file.parent,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (file.isDirectory)
            IconButton(
              tooltip: '进入目录',
              visualDensity: VisualDensity.compact,
              onPressed: () => onDrillDirectory(file),
              icon: Icon(
                Icons.chevron_right_rounded,
                size: AppMetrics.iconSm,
                color: colors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _sessionRow(
    BuildContext context,
    SessionReferenceCandidate session, {
    required bool selected,
  }) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return AppInteractiveSurface(
      selected: selected,
      borderRadius: AppMetrics.radiusMd,
      minHeight: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      onTap: () => onSelectSession(session),
      child: Row(
        children: [
          Icon(
            Icons.forum_outlined,
            size: AppMetrics.iconSm,
            color: selected ? colors.primary : colors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Expanded(
            child: Text(
              session.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(
                color: selected ? colors.primary : colors.textPrimary,
              ),
            ),
          ),
          if (session.sameWorkspace)
            Padding(
              padding: const EdgeInsets.only(left: AppMetrics.spaceSm),
              child: Text(
                '同工作区',
                style: text.bodySmall?.copyWith(color: colors.primary),
              ),
            ),
        ],
      ),
    );
  }
}

/// 开发会话上下文与用量面板，对齐规划模式 `_AssistantContextSheet`。
class DevelopmentContextSheet extends StatelessWidget {
  const DevelopmentContextSheet({super.key, required this.controller});
  final DevelopmentModeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final usage = controller.sessionUsage;
      final ratio = usage.contextFraction ?? 0.0;
      final colors = Theme.of(context).colorScheme;
      final cache = usage.cacheHitRate;
      final usedText = usage.contextTokens == null
          ? '尚未统计'
          : usage.contextWindow == null
          ? '${usage.contextTokens} tokens'
          : '${usage.contextTokens} / ${usage.contextWindow} tokens';

      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.spaceLg,
                  AppMetrics.spaceSm,
                  AppMetrics.spaceSm,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '开发会话用量',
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
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.spaceLg,
                    AppMetrics.spaceSm,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceLg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: SizedBox.square(
                          dimension: 96,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              SizedBox.expand(
                                child: CircularProgressIndicator(
                                  value: ratio.clamp(0.0, 1.0),
                                  strokeWidth: 6,
                                  backgroundColor:
                                      colors.surfaceContainerHighest,
                                  color: ratio >= .9
                                      ? colors.error
                                      : ratio >= .75
                                      ? context.appColors.warning
                                      : colors.primary,
                                ),
                              ),
                              Text(
                                '${(ratio * 100).toStringAsFixed(1)}%',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceMd),
                      _metric(context, '上下文占用', usedText),
                      if (usage.systemTokens != null)
                        _metric(
                          context,
                          '系统提示 / 工具 / 对话',
                          '${usage.systemTokens} / ${usage.toolsTokens ?? 0} / ${usage.messageTokens ?? 0}',
                        ),
                      if (usage.turns != null)
                        _metric(context, '已执行轮次', '${usage.turns} 轮'),
                      const SizedBox(height: AppMetrics.spaceSm),
                      OutlinedButton.icon(
                        key: const Key('development-context-compact'),
                        onPressed:
                            controller.isRunning ||
                                controller.runningCommand ||
                                !controller.connected
                            ? null
                            : () async {
                                Navigator.pop(context);
                                try {
                                  await controller.executeSlashCommand(
                                    '/compact',
                                  );
                                } catch (error) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          controller.describeError(error),
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, AppMetrics.touchTargetMin),
                        ),
                        icon: const Icon(
                          Icons.compress_rounded,
                          size: AppMetrics.iconSm,
                        ),
                        label: Text(
                          controller.runningCommand ? '正在压缩…' : '压缩对话 (/compact)',
                        ),
                      ),
                      if (usage.hasTokens) ...[
                        const Divider(height: AppMetrics.sectionGap),
                        Text(
                          '本会话累计 Token',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        _metric(context, '累计输入', '${usage.input} tokens'),
                        _metric(context, '累计输出', '${usage.output} tokens'),
                        if (cache != null) ...[
                          const SizedBox(height: AppMetrics.spaceSm),
                          _metric(
                            context,
                            '提示词缓存命中率',
                            '${(cache * 100).toStringAsFixed(1)}%',
                          ),
                          LinearProgressIndicator(
                            value: cache.clamp(0.0, 1.0),
                            minHeight: AppMetrics.spaceXs,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _metric(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 16,
      runSpacing: 4,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value, style: Theme.of(context).textTheme.labelMedium),
      ],
    ),
  );
}

/// 长期任务目标设置与操作面板（创建 / 编辑 / 暂停 / 继续 / 完成 / 清除）。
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.describeError(error))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final goal = controller.transcript.goal;
    final snapshot = goal?.goal;
    final colors = context.appColors;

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
                    onPressed: controller.updatingGoal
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
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceSm,
                children: [
                  OutlinedButton.icon(
                    onPressed: controller.updatingGoal
                        ? null
                        : () => setState(() {
                            _objective.text = snapshot.objective;
                            _editing = true;
                          }),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('修改'),
                  ),
                  if (snapshot.phase == GoalPhase.active)
                    OutlinedButton.icon(
                      onPressed: controller.updatingGoal
                          ? null
                          : () => unawaited(_run(controller.pauseGoal)),
                      icon: const Icon(Icons.pause_rounded, size: 18),
                      label: const Text('暂停'),
                    )
                  else if (snapshot.phase == GoalPhase.paused ||
                      snapshot.phase == GoalPhase.blocked)
                    FilledButton.tonalIcon(
                      onPressed: controller.updatingGoal
                          ? null
                          : () => unawaited(_run(controller.resumeGoal)),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('继续'),
                    ),
                  if (snapshot.phase != GoalPhase.complete)
                    FilledButton.icon(
                      onPressed: controller.updatingGoal
                          ? null
                          : () => unawaited(_run(controller.completeGoal)),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('完成'),
                    ),
                  TextButton.icon(
                    onPressed: controller.updatingGoal
                        ? null
                        : () => unawaited(_run(controller.clearGoal)),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: colors.error,
                    ),
                    label: Text(
                      '清除目标',
                      style: TextStyle(color: colors.error),
                    ),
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

/// 会话反馈弹窗，确认后提交 `/feedback <内容>`。
Future<void> showDevelopmentFeedbackDialog(
  BuildContext context,
  DevelopmentModeController controller,
) async {
  final input = TextEditingController();
  try {
    final text = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('反馈已发送')));
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(controller.describeError(error))),
      );
    }
  } finally {
    input.dispose();
  }
}

/// 统一打开开发模式自适应弹层。
Future<void> showDevelopmentGoalSheet(
  BuildContext context,
  DevelopmentModeController controller,
) => showAdaptiveSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => DevelopmentGoalSheet(controller: controller),
);
