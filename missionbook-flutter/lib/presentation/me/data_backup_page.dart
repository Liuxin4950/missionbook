import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../application/assistant/assistant_ports.dart';
import '../../application/assistant/planning_library.dart';
import '../../application/backup/backup_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/data_export_card.dart';
import '../assistant/entry/assistant_scope.dart';

import 'backup_restore_card.dart';
import 'planning_backup_card.dart';

/// 软件设置与助手共用的完整备份页面。
class DataBackupPage extends StatelessWidget {
  const DataBackupPage({
    super.key,
    required this.backup,
    required this.device,
    this.selectBackup,
    this.loadConversations,
    this.dshConnected,
  });
  final BackupExporter backup;
  final AppDevice device;
  final Future<Uint8List?> Function()? selectBackup;

  /// 打开导出范围页前重新读取助手会话；不注入时使用助手作用域里的快照。
  final Future<List<AssistantConversationSummary>> Function()?
  loadConversations;

  /// DSH 连接状态；不注入时从助手作用域读取，供测试与预览固定开关可用性。
  final bool? dshConnected;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '数据备份',
      maxContentWidth: AppLayout.settingsMaxWidth,
      useDashboardWidthWhenFullScreen: false,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.settingsMaxWidth,
          ),
          child: ListView(
            padding: AppLayout.pagePadding(context),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
                child: Text(
                  '备份 ZIP 未加密，请勿公开分享。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
              AdaptiveColumns(
                minColumnWidth: 520,
                maxColumns: 2,
                flow: AdaptiveColumnsFlow.masonry,
                children: [
                  DataExportCard(
                    backup: backup,
                    device: device,
                    loadConversations: loadConversations,
                    dshConnected: dshConnected,
                  ),
                  if (backup case final BackupRestorer restorer)
                    BackupRestoreCard(
                      restorer: restorer,
                      selectBackup: selectBackup,
                    ),
                  if (AssistantScope.maybeOf(context)?.controller.library
                      case final PlanningLibrary library)
                    PlanningBackupCard(backup: library.backup, device: device),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
