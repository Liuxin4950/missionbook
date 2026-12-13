import 'package:flutter/material.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/entry/assistant_scope.dart' as entry;
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';

import 'assistant_scope_page.dart';

/// 导出前选择分区与范围。业务库固定全量；助手会话可细化；
/// 开发环境默认全关，本机 DSH 未连接时禁止导出会话归档。
class BackupScopePage extends StatefulWidget {
  const BackupScopePage({
    super.key,
    this.initial = const BackupScope(),
    this.conversations,
    this.dshConnected,
  });

  final BackupScope initial;

  /// 测试与预览可显式注入会话列表；生产从助手作用域读取。
  final List<AssistantConversationSummary>? conversations;

  /// 测试与预览可显式注入 DSH 连接状态；生产从开发模式控制器读取。
  final bool? dshConnected;

  @override
  State<BackupScopePage> createState() => _BackupScopePageState();
}

class _BackupScopePageState extends State<BackupScopePage> {
  late BackupScope _scope = widget.initial;

  void _replaceAssistant(AssistantScope assistant) => setState(() {
    _scope = BackupScope(
      business: _scope.business,
      assistant: assistant,
      development: _scope.development,
      resources: _scope.resources,
    );
  });

  void _replaceDevelopment(DevelopmentScope development) => setState(() {
    _scope = BackupScope(
      business: _scope.business,
      assistant: _scope.assistant,
      development: development,
      resources: _scope.resources,
    );
  });

  void _replaceResources(Set<BackupResource> resources) => setState(() {
    _scope = BackupScope(
      business: _scope.business,
      assistant: _scope.assistant,
      development: _scope.development,
      resources: resources,
    );
  });

  Future<void> _refineAssistant(
    List<AssistantConversationSummary> conversations,
  ) async {
    final selected = await Navigator.of(context).push<AssistantScope>(
      MaterialPageRoute(
        builder: (_) => AssistantScopePage(
          initial: _scope.assistant,
          conversations: conversations,
        ),
      ),
    );
    if (!mounted || selected == null) return;
    _replaceAssistant(selected);
  }

  int _selectedAssistantCount(
    AssistantScope scope,
    List<AssistantConversationSummary> conversations,
  ) {
    switch (scope.mode) {
      case AssistantScopeMode.all:
        return conversations.length;
      case AssistantScopeMode.sessions:
        return conversations
            .where((item) => scope.sessionIds.contains(item.id))
            .length;
      case AssistantScopeMode.folders:
        return conversations
            .where((item) => scope.folders.contains(item.folderName ?? ''))
            .length;
      case AssistantScopeMode.range:
        return conversations.where((item) {
          final from = scope.from;
          final to = scope.to;
          if (from != null && item.updatedAt.isBefore(from)) return false;
          if (to != null && item.updatedAt.isAfter(to)) return false;
          return true;
        }).length;
    }
  }

  String _assistantScopeLabel(AssistantScope scope) => switch (scope.mode) {
    AssistantScopeMode.all => '全部会话',
    AssistantScopeMode.range => '最近时段',
    AssistantScopeMode.folders => '按文件夹（${scope.folders.length} 个）',
    AssistantScopeMode.sessions => '指定会话（${scope.sessionIds.length} 个）',
  };

  BackupScope _normalizedScope(bool dshConnected) {
    final development = _scope.development;
    return BackupScope(
      business: _scope.business,
      assistant: _scope.assistant,
      development: DevelopmentScope(
        includeSettings: development.includeSettings,
        includeSessionLogs: dshConnected && development.includeSessionLogs,
        sessionIds: development.sessionIds,
        includeWorkspaceFiles: false,
      ),
      resources: _scope.resources,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final assistantScope = entry.AssistantScope.maybeOf(context);
    final conversations =
        widget.conversations ??
        assistantScope?.controller.conversations ??
        const <AssistantConversationSummary>[];
    final dshConnected =
        widget.dshConnected ?? assistantScope?.development.connected ?? false;
    final assistant = _scope.assistant;
    final development = _scope.development;
    final assistantCount = _selectedAssistantCount(assistant, conversations);

    return Scaffold(
      appBar: const AppTopBar(
        title: '选择导出范围',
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
                        key: const Key('backup-scope-business'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppSectionHeader('业务数据'),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              '任务、目标、记录、正式材料、长期记忆与助手会话索引。',
                              style: text.bodyLarge,
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            Text(
                              '当前估算：导出时统计。始终包含。',
                              style: text.bodyMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            Text(
                              '恢复要求完整业务快照，v1 不支持按任务勾选。',
                              style: text.bodyMedium?.copyWith(
                                color: context.appColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      AppSectionCard(
                        key: const Key('backup-scope-assistant'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: AppSectionHeader('助手会话'),
                                ),
                                TextButton(
                                  key: const Key(
                                    'backup-scope-assistant-refine',
                                  ),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(
                                      0,
                                      AppMetrics.touchTargetMin,
                                    ),
                                  ),
                                  onPressed: () => _refineAssistant(
                                    conversations,
                                  ),
                                  child: const Text('细化'),
                                ),
                              ],
                            ),
                            Text(
                              '可只导出部分会话；未选会话的记录、文件夹键、可读日志和专属附件会一并裁掉。',
                              style: text.bodyMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              '${_assistantScopeLabel(assistant)} · '
                              '已选 $assistantCount 条会话 · 导出时统计字节',
                              style: text.bodyMedium?.copyWith(
                                color: context.appColors.textSecondary,
                              ),
                            ),
                            SwitchListTile(
                              key: const Key(
                                'backup-scope-assistant-attachments',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceLg,
                              ),
                              title: const Text('包含会话附件'),
                              value: assistant.includeAttachments,
                              onChanged: (value) => _replaceAssistant(
                                AssistantScope(
                                  mode: assistant.mode,
                                  sessionIds: assistant.sessionIds,
                                  folders: assistant.folders,
                                  from: assistant.from,
                                  to: assistant.to,
                                  includeAttachments: value,
                                  includeReadableLog:
                                      assistant.includeReadableLog,
                                ),
                              ),
                            ),
                            SwitchListTile(
                              key: const Key(
                                'backup-scope-assistant-readable',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceLg,
                              ),
                              title: const Text('包含可读会话日志'),
                              subtitle: const Text('assistant-conversations.json'),
                              value: assistant.includeReadableLog,
                              onChanged: (value) => _replaceAssistant(
                                AssistantScope(
                                  mode: assistant.mode,
                                  sessionIds: assistant.sessionIds,
                                  folders: assistant.folders,
                                  from: assistant.from,
                                  to: assistant.to,
                                  includeAttachments:
                                      assistant.includeAttachments,
                                  includeReadableLog: value,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      AppSectionCard(
                        key: const Key('backup-scope-development'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppSectionHeader('开发环境'),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              '仅原生且本机 DSH 已连接时可用；备份不包含任何凭据。',
                              style: text.bodyMedium,
                            ),
                            SwitchListTile(
                              key: const Key(
                                'backup-scope-development-settings',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceLg,
                              ),
                              title: const Text('开发偏好'),
                              subtitle: const Text(
                                '权限预设、执行后端与模型选择三个白名单键',
                              ),
                              value: development.includeSettings,
                              onChanged: (value) => _replaceDevelopment(
                                DevelopmentScope(
                                  includeSettings: value,
                                  includeSessionLogs:
                                      development.includeSessionLogs,
                                  sessionIds: development.sessionIds,
                                  includeWorkspaceFiles:
                                      development.includeWorkspaceFiles,
                                ),
                              ),
                            ),
                            SwitchListTile(
                              key: const Key(
                                'backup-scope-development-sessions',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceLg,
                              ),
                              title: const Text('开发会话归档'),
                              subtitle: Text(
                                dshConnected
                                    ? '通过本机 DSH 导出所选会话 ZIP；仅用于留存，不会自动导入'
                                    : '本机 DSH 未连接，暂时无法导出开发会话',
                              ),
                              value: dshConnected && development.includeSessionLogs,
                              onChanged: dshConnected
                                  ? (value) => _replaceDevelopment(
                                      DevelopmentScope(
                                        includeSettings:
                                            development.includeSettings,
                                        includeSessionLogs: value,
                                        sessionIds: development.sessionIds,
                                        includeWorkspaceFiles:
                                            development.includeWorkspaceFiles,
                                      ),
                                    )
                                  : null,
                            ),
                            SwitchListTile(
                              key: const Key(
                                'backup-scope-development-workspace',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceLg,
                              ),
                              title: const Text('开发工作区文件'),
                              subtitle: const Text(
                                'v1 只记录工作区路径清单，不含项目文件内容（避免密钥与依赖缓存）',
                              ),
                              value: false,
                              onChanged: null,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      AppSectionCard(
                        key: const Key('backup-scope-resources'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppSectionHeader('本机资源'),
                            for (final resource in BackupResource.values)
                              SwitchListTile(
                                key: Key('backup-scope-${resource.name}'),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: AppMetrics.spaceLg,
                                ),
                                title: Text(resource.label),
                                subtitle: Text(resource.description),
                                value: _scope.resources.contains(resource),
                                onChanged: (value) {
                                  final resources = {..._scope.resources};
                                  if (value) {
                                    resources.add(resource);
                                  } else {
                                    resources.remove(resource);
                                  }
                                  _replaceResources(resources);
                                },
                              ),
                          ],
                        ),
                      ),
                      if (_scope.resources.contains(
                        BackupResource.speechModel,
                      )) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        Text(
                          '已勾选离线语音模型：备份包增加约 228 MiB，导出与恢复都会明显变慢；本机未安装时不会写入模型文件。',
                          style: text.bodyMedium?.copyWith(
                            color: context.appColors.warning,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            PageFooterBar(
              useDashboardWidthWhenFullScreen: false,
              child: AppSettingsFooterAction(
                child: FilledButton(
                  key: const Key('backup-scope-confirm'),
                  onPressed: () =>
                      Navigator.of(context).pop(_normalizedScope(dshConnected)),
                  child: const Text('按此范围导出'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}