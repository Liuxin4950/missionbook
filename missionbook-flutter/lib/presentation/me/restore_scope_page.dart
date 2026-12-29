import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../application/backup/backup_models.dart';
import 'backup_scope_widgets.dart';

/// 分区中文文案；导入概览与分区选择页共用，避免两处走样。
const backupSectionLabels = <BackupSection, String>{
  BackupSection.business: '业务数据',
  BackupSection.memory: '笔记与技能',
  BackupSection.assistant: '助手会话',
  BackupSection.assistantReadable: '会话可读日志',
  BackupSection.developmentSettings: '开发偏好',
  BackupSection.developmentSessions: '开发会话归档',
  BackupSection.assistantSettings: '助手设置',
  BackupSection.localPreferences: '本机资料与偏好',
  BackupSection.speechModel: '离线语音模型',
};

const backupSectionDescriptions = <BackupSection, String>{
  BackupSection.business: '任务、目标、记录、材料与分析摘要',
  BackupSection.memory: '个人与目标 Markdown 笔记、独立技能及学习开关',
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
  late final _replaceable = widget.preview.replaceable;
  late final _selected = _replaceable.intersection(
    widget.initial ?? _replaceable,
  );

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final kept = preview.keptAfter(_selected);
    final blockingReason = preview.selectionBlockingReason(_selected);
    final impactWarning = preview.selectionImpactWarning(_selected);
    final text = Theme.of(context).textTheme.bodyMedium;
    final warningStyle = text?.copyWith(color: context.appColors.warning);
    final errorStyle = text?.copyWith(color: context.appColors.error);
    return ScopePage(
      title: '选择恢复分区',
      confirmKey: const Key('restore-scope-confirm'),
      confirmLabel: '使用所选分区',
      onConfirm: _selected.isEmpty || blockingReason != null
          ? null
          : () => Navigator.pop(
              context,
              Set<BackupSection>.unmodifiable(_selected),
            ),
      children: [
        scopeCard('将替换', [
          Text('勾选需要替换的分区；未勾选的分区保持本机当前数据。', style: text),
          const SizedBox(height: AppMetrics.spaceSm),
          if (_replaceable.isEmpty) Text('本次备份没有可替换的分区。', style: text),
          for (final section in _replaceable)
            SwitchListTile(
              key: Key('restore-scope-${section.name}'),
              title: Text(backupSectionLabels[section]!),
              subtitle: Text(_sectionSummary(section)),
              value: _selected.contains(section),
              onChanged: (value) =>
                  setState(() => setSelected(_selected, section, value)),
            ),
          if (blockingReason != null) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              blockingReason,
              key: const Key('restore-scope-memory-block'),
              style: errorStyle,
            ),
          ] else if (impactWarning != null) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              impactWarning,
              key: const Key('restore-scope-memory-warning'),
              style: warningStyle,
            ),
          ],
        ]),
        scopeCard('将保留', [
          Text('以下分区不在替换范围，恢复后保持本机当前数据。', style: text),
          if (kept.isEmpty) Text('本次没有保留的分区。', style: text),
          for (final section in kept)
            Padding(
              padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
              child: Text(
                '${backupSectionLabels[section]}：${backupSectionDescriptions[section]}',
                style: text,
              ),
            ),
        ]),
        if (preview.hasArchive)
          scopeCard('仅归档', [
            Text(
              '开发会话归档：${preview.developmentSessionCount} 个会话 · ${backupBytes(preview.developmentArchiveBytes)}',
              style: text,
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(developmentArchiveNotice, style: warningStyle),
          ]),
        if (preview.warnings.isNotEmpty)
          scopeCard('校验提醒', [
            for (final warning in preview.warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceXs),
                child: Text('• $warning', style: warningStyle),
              ),
          ]),
      ],
    );
  }

  String _sectionSummary(BackupSection section) {
    final info = widget.preview.sections.firstWhere(
      (item) => item.section == section,
    );
    final rows = info.rows;
    final backupRows = rows.values.fold<int>(0, (sum, value) => sum + value);
    final currentRows = rows.keys.fold<int>(
      0,
      (sum, table) => sum + (widget.preview.currentRows[table] ?? 0),
    );
    return [
      backupSectionDescriptions[section]!,
      if (rows.isNotEmpty) '备份 $backupRows 行 · 当前 $currentRows 行',
      if (rows.isEmpty) '导入时统计' else backupBytes(info.bytes),
    ].join(' · ');
  }
}

String backupBytes(int value) {
  if (value <= 0) return '0 B';
  if (value < 1024) return '$value B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KiB';
  if (value < 1024 * 1024 * 1024) {
    return '${(value / 1048576).toStringAsFixed(1)} MiB';
  }
  return '${(value / 1073741824).toStringAsFixed(2)} GiB';
}
