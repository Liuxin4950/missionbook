import 'package:flutter/material.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../application/backup/backup_models.dart' hide AssistantScope;
import '../../application/backup/backup_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/entry/assistant_scope.dart';
import '../me/backup_scope_page.dart';
import 'app_sheets.dart';
import 'app_chrome.dart';

/// 设置和助手共用同一个完整数据导出入口，保留取消、重试与保存结果反馈。
class DataExportCard extends StatefulWidget {
  const DataExportCard({
    super.key,
    required this.backup,
    required this.device,
    this.loadConversations,
    this.dshConnected,
  });
  final BackupExporter backup;
  final AppDevice device;

  /// 打开导出范围页前重新读取助手会话；不注入时从助手作用域读取。
  final Future<List<AssistantConversationSummary>> Function()?
  loadConversations;

  /// DSH 连接状态；不注入时从开发模式控制器读取。
  final bool? dshConnected;

  @override
  State<DataExportCard> createState() => _DataExportCardState();
}

class _DataExportCardState extends State<DataExportCard> {
  bool _exporting = false;
  bool _choosing = false;
  bool _backupFailed = false;
  String? _backupMessage;

  Future<void> _export() async {
    if (_exporting || _choosing) return;

    setState(() => _choosing = true);
    final assistantScope = AssistantScope.maybeOf(context);
    final List<AssistantConversationSummary> conversations;
    try {
      conversations = widget.loadConversations != null
          ? await widget.loadConversations!()
          : (assistantScope?.controller.conversations ??
                const <AssistantConversationSummary>[]);
    } catch (error, stack) {
      debugPrint('读取助手会话列表失败：$error\n$stack');
      if (mounted) {
        setState(() {
          _choosing = false;
          _backupFailed = true;
          _backupMessage = '读取助手会话列表失败，请稍后重试';
        });
      }
      return;
    }
    final dshConnected =
        widget.dshConnected ?? assistantScope?.development.connected ?? false;

    if (!mounted) return;
    final BackupScope? scope;
    try {
      scope = await showAdaptiveSheet<BackupScope>(
        context: context,
        builder: (_) => BackupScopePage(
          conversations: conversations,
          dshConnected: dshConnected,
        ),
      );
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
    if (!mounted || scope == null) return;
    setState(() {
      _exporting = true;
      _backupFailed = false;
      _backupMessage = '正在准备数据与正式附件…';
    });
    try {
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
        RegExp(r'[:.]'),
        '-',
      );
      final result = await widget.backup.exportToDevice(
        scope,
        widget.device,
        'MissionBook-$stamp.zip',
      );
      if (mounted) {
        setState(() => _backupMessage = result ?? '已取消保存，可以随时重新导出');
      }
    } catch (error, stack) {
      debugPrint('本地备份导出失败：$error\n$stack');
      if (mounted) {
        setState(() {
          _backupFailed = true;
          _backupMessage = '导出失败，请检查保存位置和正式附件后重试，源数据已保留';
        });
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _showDetails() => showAdaptiveSheet<void>(
    context: context,
    builder: (sheetContext) {
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppDialogHeader(
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.archive_outlined,
                      size: AppMetrics.iconMd,
                      color: sheetContext.appColors.primary,
                    ),
                    const SizedBox(width: AppMetrics.spaceSm),
                    const Flexible(child: Text('本地备份说明')),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.dialogHorizontalPadding,
                  0,
                  AppMetrics.dialogHorizontalPadding,
                  AppMetrics.dialogBottomPadding -
                      AppMetrics.dialogButtonPaddedInset,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _detail(
                      sheetContext,
                      '包含',
                      '数据库完整快照、正式材料原件和已保存的助手会话；导出前可勾选是否带走助手设置（不含 API Key 等凭据）、本机资料与偏好、离线语音模型。',
                    ),
                    const SizedBox(height: AppMetrics.dialogSectionGap),
                    _detail(sheetContext, '不含', '未发送草稿与缓存文件。'),
                    const SizedBox(height: AppMetrics.dialogSectionGap),
                    _detail(
                      sheetContext,
                      '恢复',
                      widget.backup is BackupRestorer
                          ? '在数据备份页选择 ZIP，核对范围后恢复；恢复会替换当前业务数据。'
                          : '当前只支持导出，应用内暂不支持导入恢复。',
                    ),
                    const SizedBox(
                      height:
                          AppMetrics.dialogActionsGap -
                          AppMetrics.dialogButtonPaddedInset,
                    ),
                    FilledButton(
                      key: const Key('backup-info-close'),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      child: const Text('知道了'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _detail(BuildContext context, String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: AppMetrics.spaceXs),
      Text(
        value,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.appColors.textSecondary,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final action = TextButton.icon(
      key: const Key('backup-export'),
      onPressed: _exporting || _choosing ? null : _export,
      icon: _exporting
          ? const SizedBox(
              width: AppMetrics.iconSm,
              height: AppMetrics.iconSm,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.file_download_outlined, size: AppMetrics.iconSm),
      label: Text(_exporting ? '正在导出…' : (_backupFailed ? '重试导出' : '导出备份')),
    );
    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, box) {
          final inline =
              box.maxWidth >= 300 * MediaQuery.textScalerOf(context).scale(1);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceLg,
                    vertical: AppMetrics.spaceSm,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.archive_outlined,
                        size: AppMetrics.iconMd,
                        color: context.appColors.textSecondary,
                      ),
                      const SizedBox(width: AppMetrics.spaceMd),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text('本地备份', style: text.titleMedium),
                            ),
                            const SizedBox(width: AppMetrics.spaceXs),
                            IconButton(
                              key: const Key('backup-info'),
                              onPressed: _showDetails,
                              tooltip: '备份说明',
                              icon: const Icon(Icons.info_outline_rounded),
                              iconSize: AppMetrics.iconSm,
                            ),
                          ],
                        ),
                      ),
                      if (inline) ...[
                        const SizedBox(width: AppMetrics.spaceSm),
                        action,
                      ],
                    ],
                  ),
                ),
              ),
              if (!inline)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.spaceLg,
                    0,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceSm,
                  ),
                  child: Align(alignment: Alignment.centerLeft, child: action),
                ),
              if (_backupMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppMetrics.spaceLg,
                    0,
                    AppMetrics.spaceLg,
                    AppMetrics.spaceMd,
                  ),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _backupMessage!,
                      key: const Key('backup-result'),
                      style: text.bodyMedium?.copyWith(
                        color: _backupFailed
                            ? context.appColors.error
                            : context.appColors.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
