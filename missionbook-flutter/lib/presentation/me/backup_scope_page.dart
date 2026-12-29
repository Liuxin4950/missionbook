import 'package:flutter/material.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'backup_scope_widgets.dart';

import 'assistant_scope_page.dart';

/// 导出前选择分区与范围。业务库固定全量；助手会话可细化；
/// 开发环境默认全关，本机 DSH 未连接时禁止导出会话归档。
class BackupScopePage extends StatefulWidget {
  const BackupScopePage({
    super.key,
    this.initial = const BackupScope(),
    required this.conversations,
    required this.dshConnected,
  });

  final BackupScope initial;

  final List<AssistantConversationSummary> conversations;
  final bool dshConnected;

  @override
  State<BackupScopePage> createState() => _BackupScopePageState();
}

class _BackupScopePageState extends State<BackupScopePage> {
  late bool _includeMemory = widget.initial.includeMemory;
  late AssistantScope _assistant = widget.initial.assistant;
  late bool _settings = widget.initial.development.includeSettings;
  late bool _logs = widget.initial.development.includeSessionLogs;
  late final _resources = {...widget.initial.resources};

  Future<void> _refineAssistant() async {
    final selected = await Navigator.of(context).push<AssistantScope>(
      MaterialPageRoute(
        builder: (_) => AssistantScopePage(
          initial: _assistant,
          conversations: widget.conversations,
        ),
      ),
    );
    if (mounted && selected != null) setState(() => _assistant = selected);
  }

  void _submit() => Navigator.pop(
    context,
    BackupScope(
      includeMemory: _includeMemory,
      assistant: _assistant,
      development: DevelopmentScope(
        includeSettings: _settings,
        includeSessionLogs: widget.dshConnected && _logs,
        sessionIds: widget.initial.development.sessionIds,
      ),
      resources: Set.unmodifiable(_resources),
    ),
  );

  Widget _option(
    String id,
    String label,
    bool value,
    ValueChanged<bool>? change, {
    String? hint,
  }) => SwitchListTile(
    key: Key('backup-scope-$id'),
    title: Text(label),
    subtitle: hint == null ? null : Text(hint),
    value: value,
    onChanged: change == null ? null : (next) => setState(() => change(next)),
  );

  String _assistantScopeLabel(AssistantScope scope) => switch (scope.mode) {
    AssistantScopeMode.all => '全部会话',
    AssistantScopeMode.range => '最近时段',
    AssistantScopeMode.folders => '按文件夹（${scope.folders.length} 个）',
    AssistantScopeMode.sessions => '指定会话（${scope.sessionIds.length} 个）',
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final connected = widget.dshConnected;
    final count = _assistant.mode == AssistantScopeMode.all
        ? widget.conversations.length
        : widget.conversations
              .where(
                (item) => _assistant.includes(
                  item.id,
                  item.updatedAt.millisecondsSinceEpoch,
                  item.folderName,
                ),
              )
              .length;
    return ScopePage(
      title: '选择导出范围',
      confirmKey: const Key('backup-scope-confirm'),
      confirmLabel: '按此范围导出',
      onConfirm: _submit,
      children: [
        scopeCard('业务数据', [
          Text('任务、目标、记录、正式材料与助手会话索引。', style: text.bodyLarge),
          const SizedBox(height: AppMetrics.spaceXs),
          Text('当前估算：导出时统计。始终包含。', style: text.bodyMedium),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '恢复要求完整业务快照，v1 不支持按任务勾选。',
            style: text.bodyMedium?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          _option(
            'memory',
            '包含个人笔记与自建技能',
            _includeMemory,
            (value) => _includeMemory = value,
            hint: '取消勾选后，备份不包含个人笔记、自建技能与学习偏好设置。',
          ),
        ], key: const Key('backup-scope-business')),
        scopeCard(
          '助手会话',
          [
            Text(
              '可只导出部分会话；未选会话的记录、文件夹键、可读日志和专属附件会一并裁掉。',
              style: text.bodyMedium,
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              '${_assistantScopeLabel(_assistant)} · 已选 $count 条会话 · 导出时统计字节',
              style: text.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            _option(
              'assistant-attachments',
              '包含会话附件',
              _assistant.includeAttachments,
              (value) => _assistant = _assistant.withFiles(attachments: value),
              hint: '仅控制单独存储的会话文件。消息内嵌的图片和文本仍随会话导出。',
            ),
            _option(
              'assistant-readable',
              '包含可读会话日志',
              _assistant.includeReadableLog,
              (value) => _assistant = _assistant.withFiles(readableLog: value),
              hint: 'assistant-conversations.json',
            ),
          ],
          key: const Key('backup-scope-assistant'),
          action: TextButton(
            key: const Key('backup-scope-assistant-refine'),
            onPressed: _refineAssistant,
            child: const Text('细化'),
          ),
        ),
        scopeCard('开发环境', [
          Text('开发会话归档需要连接本机 DSH，备份不包含任何凭据。', style: text.bodyMedium),
          const SizedBox(height: AppMetrics.spaceSm),
          _option(
            'development-settings',
            '开发偏好',
            _settings,
            (value) => _settings = value,
            hint: '权限预设、执行后端与模型选择三个白名单键',
          ),
          _option(
            'development-sessions',
            '开发会话归档',
            connected && _logs,
            connected ? (value) => _logs = value : null,
            hint: connected
                ? '通过本机 DSH 导出所选会话 ZIP；仅用于留存，不会自动导入'
                : '本机 DSH 未连接，暂时无法导出开发会话',
          ),
          _option(
            'development-workspace',
            '开发工作区文件',
            false,
            null,
            hint: 'v1 只记录工作区路径清单，不含项目文件内容（避免密钥与依赖缓存）',
          ),
        ], key: const Key('backup-scope-development')),
        scopeCard('本机资源', [
          for (final resource in BackupResource.values)
            _option(
              resource.name,
              resource.label,
              _resources.contains(resource),
              (value) => setSelected(_resources, resource, value),
              hint: resource.description,
            ),
        ], key: const Key('backup-scope-resources')),
        if (_resources.contains(BackupResource.speechModel))
          Text(
            '已勾选离线语音模型：备份包增加约 228 MiB，导出与恢复都会明显变慢；本机未安装时不会写入模型文件。',
            style: text.bodyMedium?.copyWith(color: context.appColors.warning),
          ),
      ],
    );
  }
}
