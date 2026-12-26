import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_settings_widgets.dart';

/// 模型配置和密钥由账号级开关管理，与任务快照分开保存。
class SyncModelConfigCard extends StatelessWidget {
  const SyncModelConfigCard({
    super.key,
    required this.enabled,
    required this.busy,
    required this.available,
    required this.conflict,
    required this.onSetEnabled,
    required this.onSync,
    required this.onResolve,
    this.error,
  });

  final bool enabled;
  final bool busy;
  final bool available;
  final bool conflict;
  final String? error;
  final Future<void> Function(bool enabled) onSetEnabled;
  final Future<void> Function() onSync;
  final Future<void> Function(bool useRemote) onResolve;

  Future<void> _setEnabled(BuildContext context, bool value) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(value ? '开启模型配置同步？' : '关闭模型配置同步？'),
        content: Text(
          value
              ? '会同步模型服务、模型参数、默认选择和对应的 API 密钥；'
                    '不包括语音转写配置及独立凭据。'
                    '服务器可读取这些内容，未使用端到端加密。开启后将立即尝试同步；'
                    '两端配置不同需要选择保留的一方。'
              : '关闭会影响此账号的所有设备，并删除服务器保存的模型配置和 API 密钥。'
                    '各设备本机配置不会删除；已有的服务器数据库备份不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('model-sync-confirm-toggle'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(value ? '开启同步' : '关闭并删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await onSetEnabled(value);
  }

  Future<void> _resolve(BuildContext context, {required bool useRemote}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(useRemote ? '使用云端模型配置？' : '使用本机模型配置？'),
        content: Text(
          useRemote
              ? '将用云端的完整模型配置和 API 密钥替换本机配置。密钥内容不会在此显示。'
              : '将用本机的完整模型配置和 API 密钥替换云端配置。密钥内容不会在此显示。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('model-sync-confirm-resolution'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认替换'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) await onResolve(useRemote);
  }

  @override
  Widget build(BuildContext context) {
    final canAct = available && !busy;
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return AppSettingsSection(
      title: '模型配置同步',
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSettingsRow(
            icon: Icons.model_training_rounded,
            title: '同步模型配置与密钥',
            enabled: canAct,
            onTap: canAct ? () => _setEnabled(context, !enabled) : null,
            trailing: Switch(
              key: const Key('model-sync-switch'),
              value: enabled,
              onChanged: canAct ? (value) => _setEnabled(context, value) : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.spaceLg,
              0,
              AppMetrics.spaceLg,
              AppMetrics.spaceLg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '包含模型服务及对应的 API 密钥，不包括语音转写配置及独立凭据。'
                  '服务器可读取，未使用端到端加密。'
                  '开关对账号下所有设备生效；修改配置后需点击下方按钮手动同步。',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
                if (error != null) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: text.bodyMedium?.copyWith(color: colors.error),
                    ),
                  ),
                ],
                if (conflict) ...[
                  const SizedBox(height: AppMetrics.spaceMd),
                  Text('本机和云端模型配置不同，请选择保留的一方。', style: text.bodyMedium),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceSm,
                    children: [
                      OutlinedButton(
                        key: const Key('model-sync-use-local'),
                        onPressed: canAct
                            ? () => _resolve(context, useRemote: false)
                            : null,
                        child: const Text('使用本机配置'),
                      ),
                      OutlinedButton(
                        key: const Key('model-sync-use-remote'),
                        onPressed: canAct
                            ? () => _resolve(context, useRemote: true)
                            : null,
                        child: const Text('使用云端配置'),
                      ),
                    ],
                  ),
                ] else if (enabled) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  TextButton.icon(
                    key: const Key('model-sync-now'),
                    onPressed: canAct ? onSync : null,
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('同步模型配置'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
