import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../application/backup/backup_models.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';


/// 分区中文文案；导入概览与分区选择页共用，避免两处走样。
const backupSectionLabels = <BackupSection, String>{
  BackupSection.business: '业务数据',
  BackupSection.assistant: '助手会话',
  BackupSection.assistantReadable: '会话可读日志',
  BackupSection.developmentSettings: '开发偏好',
  BackupSection.developmentSessions: '开发会话归档',
  BackupSection.assistantSettings: '助手设置',
  BackupSection.localPreferences: '本机资料与偏好',
  BackupSection.speechModel: '离线语音模型',
};

const backupSectionDescriptions = <BackupSection, String>{
  BackupSection.business: '任务、目标、记录、材料与长期记忆',
  BackupSection.assistant: '助手会话标题、分组与记录',
  BackupSection.assistantReadable: '可读的会话内容快照',
  BackupSection.developmentSettings: '开发权限、后端与模型选择偏好',
  BackupSection.developmentSessions: '开发会话 ZIP，仅写入归档目录',
  BackupSection.assistantSettings: '模型、语音、权限与推理设置，不含凭据',
  BackupSection.localPreferences: '姓名简介、动效与提醒偏好',
  BackupSection.speechModel: '已下载的离线语音模型文件',
};

/// 开发归档固定说明；导入页必须原样展示，不能让用户误以为会注入开发环境。
const developmentArchiveNotice =
    '归档仅用于留存和迁移留证，不会自动导入开发环境；'
    '如需继续使用，请在开发环境中自行恢复会话文件。';

/// 恢复前核对分区：展示将替换、将保留、仅归档三组，并提交勾选结果。
class RestoreScopePage extends StatefulWidget {
  const RestoreScopePage({super.key, required this.preview, this.initial});

  final RestorePreview preview;
  final Set<BackupSection>? initial;

  @override
  State<RestoreScopePage> createState() => _RestoreScopePageState();
}

class _RestoreScopePageState extends State<RestoreScopePage> {
  /// 仅归档分区不参与勾选，但导入时始终提交，确保归档写盘。
  static const _archived = {BackupSection.developmentSessions};

  late final Set<BackupSection> _selected = {
    ...(widget.initial ?? widget.preview.replaceable).difference(_archived),
  };

  bool get _legacy => widget.preview.formatVersion == 2;

  Set<BackupSection> get _replaceable =>
      widget.preview.replaceable.difference(_archived);

  bool get _hasArchive => widget.preview.sections.any(
    (info) => info.section == BackupSection.developmentSessions,
  );

  bool get _canSubmit =>
      _legacy ? widget.preview.replaceable.isNotEmpty : _selected.isNotEmpty;

  Set<BackupSection> get _selection => _legacy
      ? {...widget.preview.replaceable}
      : {..._selected, if (_hasArchive) BackupSection.developmentSessions};

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final replaceable = _replaceable;
    return Scaffold(
      appBar: const AppTopBar(
        title: '选择恢复分区',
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
                            const AppSectionHeader('将替换'),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              _legacy
                                  ? 'v2 旧备份没有分区清单，只能整体替换全部业务数据。'
                                  : '勾选需要替换的分区；未勾选的分区保持本机当前数据。',
                              style: text.bodyMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            if (replaceable.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: AppMetrics.spaceSm,
                                ),
                                child: Text(
                                  '本次备份没有可替换的分区。',
                                  style: text.bodyMedium,
                                ),
                              )
                            else
                              for (final section in replaceable)
                                SwitchListTile(
                                  key: Key('restore-scope-${section.name}'),
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    backupSectionLabels[section] ??
                                        section.name,
                                  ),
                                  subtitle: Text(_sectionSummary(section)),
                                  value: _legacy || _selected.contains(section),
                                  onChanged: _legacy
                                      ? null
                                      : (value) => setState(() {
                                          if (value) {
                                            _selected.add(section);
                                          } else {
                                            _selected.remove(section);
                                          }
                                        }),
                                ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      AppSectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppSectionHeader('将保留'),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              '以下分区不在替换范围，恢复后保持本机当前数据。',
                              style: text.bodyMedium,
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            if (widget.preview.kept.isEmpty)
                              Text('本次没有保留的分区。', style: text.bodyMedium)
                            else
                              for (final section in widget.preview.kept)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppMetrics.spaceXs,
                                  ),
                                  child: Text(
                                    '${backupSectionLabels[section] ?? section.name}'
                                    '：${backupSectionDescriptions[section] ?? ''}',
                                    style: text.bodyMedium,
                                  ),
                                ),
                          ],
                        ),
                      ),
                      if (_hasArchive) ...[
                        const SizedBox(height: AppMetrics.spaceLg),
                        AppSectionCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const AppSectionHeader('仅归档'),
                              const SizedBox(height: AppMetrics.spaceSm),
                              Text(
                                '${backupSectionLabels[BackupSection.developmentSessions]}'
                                '：${widget.preview.developmentSessionCount} 个会话'
                                ' · ${_bytes(widget.preview.developmentArchiveBytes)}',
                                style: text.bodyMedium,
                              ),
                              const SizedBox(height: AppMetrics.spaceXs),
                              Text(
                                developmentArchiveNotice,
                                style: text.bodyMedium?.copyWith(
                                  color: context.appColors.warning,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (widget.preview.warnings.isNotEmpty) ...[
                        const SizedBox(height: AppMetrics.spaceLg),
                        AppSectionCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const AppSectionHeader('校验提醒'),
                              const SizedBox(height: AppMetrics.spaceSm),
                              for (final warning in widget.preview.warnings)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: AppMetrics.spaceXs,
                                  ),
                                  child: Text(
                                    '• $warning',
                                    style: text.bodyMedium?.copyWith(
                                      color: context.appColors.warning,
                                    ),
                                  ),
                                ),
                            ],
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
                  key: const Key('restore-scope-confirm'),
                  onPressed: _canSubmit
                      ? () => Navigator.of(context).pop(_selection)
                      : null,
                  child: const Text('使用所选分区'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _sectionSummary(BackupSection section) {
    final info = _infoFor(section);
    final rows = info?.rows ?? const <String, int>{};
    final backupRows = rows.values.fold<int>(0, (sum, value) => sum + value);
    final currentRows = rows.keys.fold<int>(
      0,
      (sum, table) => sum + (widget.preview.currentRows[table] ?? 0),
    );
    final bytes = info?.bytes ?? 0;
    final description = backupSectionDescriptions[section];
    return [
      // ignore: use_null_aware_elements
      if (description != null) description,
      if (rows.isNotEmpty) '备份 $backupRows 行 · 当前 $currentRows 行',
      if (rows.isEmpty) '导入时统计' else _bytes(bytes),
    ].join(' · ');
  }

  BackupSectionInfo? _infoFor(BackupSection section) {
    for (final info in widget.preview.sections) {
      if (info.section == section) return info;
    }
    return null;
  }
}

String _bytes(int value) {
  if (value <= 0) return '0 B';
  if (value < 1024) return '$value B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KiB';
  if (value < 1024 * 1024 * 1024) {
    return '${(value / 1048576).toStringAsFixed(1)} MiB';
  }
  return '${(value / 1073741824).toStringAsFixed(2)} GiB';
}
