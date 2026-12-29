import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import '../../application/platform/platform_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

import '../widgets/app_sheets.dart';
import '../widgets/app_chrome.dart';
import 'restore_scope_page.dart';

/// 选择、校验并核对分区后恢复；页面不执行 SQL 或直接写附件。
class BackupRestoreCard extends StatefulWidget {
  const BackupRestoreCard({
    super.key,
    required this.restorer,
    this.selectBackup,
  });
  final BackupRestorer restorer;
  final Future<Uint8List?> Function()? selectBackup;
  @override
  State<BackupRestoreCard> createState() => _BackupRestoreCardState();
}

class _BackupRestoreCardState extends State<BackupRestoreCard> {
  RestorePreview? _preview;
  Set<BackupSection> _selected = const {};
  bool _busy = false, _restoring = false, _confirming = false;
  String? _error, _message;

  /// 优先用注入的选文件回调；否则经平台端口取文件流再读入内存。
  Future<Uint8List?> _pickBackupBytes(BuildContext context) async {
    final injected = widget.selectBackup;
    if (injected != null) return injected();
    final source = await PlatformPortsScope.of(
      context,
    ).backupFiles.pickBackupFileSource();
    if (source == null) return null;
    const maxInMemoryMainBackup = 256 * 1024 * 1024;
    if (source.length > maxInMemoryMainBackup) {
      throw const FormatException(
        '该备份超过 256 MiB。如果这是个人资料库独立备份，请使用下方的“恢复资料库”。',
      );
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in source.openRead()) {
      total += chunk.length;
      if (total > maxInMemoryMainBackup) {
        throw const FormatException(
          '该备份超过 256 MiB。如果这是个人资料库独立备份，请使用下方的“恢复资料库”。',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> _select() async {
    if (_busy || _confirming) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final bytes = await _pickBackupBytes(context);
      if (bytes == null) {
        if (mounted) setState(() => _message = '已取消选择');
        return;
      }
      if (!mounted) return;
      setState(() {
        _preview = null;
        _selected = const {};
        _message = '正在校验分区与附件…';
      });
      final preview = await widget.restorer.prepareRestore(bytes);
      if (mounted) {
        setState(() {
          _preview = preview;
          _selected = preview.replaceable;
          _message = '备份校验通过，尚未修改当前数据';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _preview = null;
          _selected = const {};
          _message = null;
          _error = error is FormatException
              ? error.message
              : '备份校验失败，请检查文件完整性后重试';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseSections() async {
    final preview = _preview;
    if (preview == null || _busy || _confirming) return;

    final selection = await showAdaptiveSheet<Set<BackupSection>>(
      context: context,
      builder: (_) => RestoreScopePage(preview: preview, initial: _selected),
    );
    if (!mounted ||
        selection == null ||
        !identical(preview, _preview) ||
        _busy ||
        _confirming) {
      return;
    }
    setState(() {
      _selected = selection;
      _message = '已更新恢复分区，尚未修改当前数据';
    });
  }

  Future<void> _restore() async {
    final preview = _preview;
    if (preview == null ||
        _busy ||
        _confirming ||
        _selected.isEmpty ||
        preview.selectionBlockingReason(_selected) != null) {
      return;
    }
    final selection = _selected;
    _confirming = true;
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '用所选分区替换当前数据？',
      message: _confirmMessage(preview),
      cancelText: '保留当前数据',
      confirmText: '替换并恢复',
    );
    _confirming = false;
    if (!mounted ||
        !accepted ||
        !identical(preview, _preview) ||
        !identical(selection, _selected)) {
      return;
    }
    setState(() {
      _busy = true;
      _restoring = true;
      _error = null;
      _message = '正在恢复数据…';
    });
    try {
      await widget.restorer.restore(preview, selection);
      if (mounted) {
        setState(() {
          _preview = null;
          _selected = const {};
          _message = '备份已恢复';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _preview = null;
          _selected = const {};
          _message = null;
          // 事务已提交时旧数据已被替换，不能再说“原数据已保留”。
          _error = error is BackupRestoreCommittedException
              ? backupRestoreCommittedMessage
              : error is StateError
              ? error.message
              : '恢复未完成，原数据已保留，请重新校验后重试';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _restoring = false;
        });
      }
    }
  }

  String _confirmMessage(RestorePreview preview) {
    final replace = _selected;
    final kept = preview.keptAfter(_selected);
    final impactWarning = preview.selectionImpactWarning(replace);
    final lines = <String>[
      '备份时间：${_date(preview.exportedAt.toLocal())}。',
      '将替换：${replace.isEmpty ? '无分区' : replace.map(_label).join('、')}。',
      if (kept.isNotEmpty) '将保留：${kept.map(_label).join('、')}。',
      ?impactWarning,
      if (replace.contains(BackupSection.business))
        '附件：${preview.attachmentCount} 个 · ${backupBytes(preview.attachmentBytes)}。',
      if (preview.developmentSessionCount > 0)
        '开发会话归档 ${preview.developmentSessionCount} 个'
            '仅写入归档目录，不会自动导入开发环境。',
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final preview = _preview;
    final replace = _selected;
    final kept = preview == null
        ? const <BackupSection>{}
        : preview.keptAfter(_selected);
    return PopScope<void>(
      canPop: !_busy && !_confirming,
      onPopInvokedWithResult: (didPop, _) {
        // 校验或恢复期间返回键被拦截，必须给出原因，不能静默无响应。
        if (!didPop && mounted) {
          setState(
            () =>
                _message = _restoring ? '正在恢复数据，请等待完成后再返回' : '正在校验备份，请等待完成后再返回',
          );
        }
      },
      child: AppSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSectionHeader('导入并恢复'),
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              '选择 MissionBook 导出的 ZIP，校验后核对分区再恢复。'
              '只会替换勾选的分区，未勾选分区保持当前数据。',
              style: text.bodyMedium,
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            OutlinedButton.icon(
              key: const Key('backup-select-import'),
              onPressed: _busy ? null : _select,
              icon: const Icon(Icons.folder_open_outlined),
              label: Text(_busy && !_restoring ? '正在校验…' : '选择备份 ZIP'),
            ),
            if (preview != null) ...[
              const SizedBox(height: AppMetrics.spaceLg),
              Text(
                '备份时间：${_date(preview.exportedAt.toLocal())}',
                style: text.bodyMedium,
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text('备份格式：v3 分区备份', style: text.bodyMedium),
              const SizedBox(height: AppMetrics.spaceMd),
              Text(
                '将替换：${replace.isEmpty ? '无分区' : replace.map(_label).join('、')}',
                style: text.bodyMedium,
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                '将保留：'
                '${kept.isEmpty ? '无分区' : kept.map(_label).join('、')}',
                style: text.bodyMedium,
              ),
              if (preview.hasArchive) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '仅归档：开发会话归档（${preview.developmentSessionCount} 个会话'
                  ' · ${backupBytes(preview.developmentArchiveBytes)}）',
                  style: text.bodyMedium?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  developmentArchiveNotice,
                  style: text.bodyMedium?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ],
              const SizedBox(height: AppMetrics.spaceXs),
              if (replace.contains(BackupSection.business))
                Text(
                  '附件：${preview.attachmentCount} 个 · '
                  '${backupBytes(preview.attachmentBytes)}',
                  style: text.bodyMedium,
                ),
              if (preview.selectionBlockingReason(_selected) case final block?) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  block,
                  key: const Key('backup-memory-block'),
                  style: text.bodyMedium?.copyWith(
                    color: context.appColors.error,
                  ),
                ),
              ] else if (preview.selectionImpactWarning(_selected)
                  case final impact?) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  impact,
                  key: const Key('backup-memory-warning'),
                  style: text.bodyMedium?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ],
              if (preview.warnings.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                for (final warning in preview.warnings)
                  Text(
                    '• $warning',
                    style: text.bodyMedium?.copyWith(
                      color: context.appColors.warning,
                    ),
                  ),
              ],
              const SizedBox(height: AppMetrics.spaceMd),
              OutlinedButton.icon(
                key: const Key('backup-choose-sections'),
                onPressed: _busy ? null : _chooseSections,
                icon: const Icon(Icons.tune),
                label: const Text('调整恢复分区'),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              FilledButton(
                key: const Key('backup-confirm-import'),
                onPressed:
                    _busy ||
                        _selected.isEmpty ||
                        preview.selectionBlockingReason(_selected) != null
                    ? null
                    : _restore,
                child: const Text('替换选中分区并恢复'),
              ),
            ],
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: AppMetrics.spaceMd),
                child: LinearProgressIndicator(),
              ),
            if (_error != null || _message != null)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error ?? _message!,
                    key: const Key('backup-import-result'),
                    style: text.bodyMedium?.copyWith(
                      color: _error != null
                          ? context.appColors.error
                          : context.appColors.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _label(BackupSection section) =>
      backupSectionLabels[section] ?? section.name;

  String _date(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')} '
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}
