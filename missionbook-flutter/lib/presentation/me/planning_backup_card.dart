import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../application/assistant/planning_library.dart';
import '../../application/errors/user_error_message.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_sheets.dart';

class PlanningBackupCard extends StatefulWidget {
  const PlanningBackupCard({
    super.key,
    required this.backup,
    required this.device,
  });
  final PlanningLibraryBackup backup;
  final AppDevice device;

  @override
  State<PlanningBackupCard> createState() => _PlanningBackupCardState();
}

class _PlanningBackupCardState extends State<PlanningBackupCard> {
  // 默认同时勾选原件与解析结果，避免换机恢复后自建笔记和 AI 交付件变成「原件缺失」。
  bool _originals = true;
  bool _results = true;
  CancellationToken? _token;
  String? _status;

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function(CancellationToken) action) async {
    final token = CancellationToken();
    setState(() {
      _token = token;
      _status = null;
    });
    try {
      final status = await action(token);
      if (mounted) setState(() => _status = status);
    } catch (error) {
      if (mounted) {
        setState(
          () => _status = token.isCancelled
              ? '已取消'
              : userErrorMessage(error, fallback: '资料库备份操作失败，请检查 ZIP 与剩余空间'),
        );
      }
    } finally {
      if (mounted) setState(() => _token = null);
    }
  }

  String _size(int bytes) => formatPlanningBytes(bytes);

  Future<bool> _confirm(String title, String content, String action) =>
      AppConfirmDialog.show(
        context: context,
        title: title,
        message: content,
        confirmText: action,
      );

  Future<String?> _export(CancellationToken token) async {
    final options = (originals: _originals, results: _results);
    final bytes = await widget.backup.estimate(options);
    if (!mounted || token.isCancelled) return null;
    final sections = ['目录、阅读进度与引用', if (_originals) '原件', if (_results) '解析结果'];
    if (!await _confirm(
      '导出资料库',
      '${sections.join('、')} · 预计展开 ${_size(bytes)}。ZIP 未加密，解析结果可能含教材全文。',
      '导出',
    )) {
      return null;
    }
    token.throwIfCancelled();
    final saved = await widget.backup.export(widget.device, options, token);
    return saved == null ? '已取消导出' : '资料库备份已保存';
  }

  Future<String?> _restore(CancellationToken token) async {
    final review = await widget.backup.prepareRestore(token);
    if (review == null) return null;
    try {
      if (!mounted || token.isCancelled) return null;
      final conflict = review.conflicts == 0
          ? ''
          : '有 ${review.conflicts} 份版本冲突会跳过。';
      if (!await _confirm(
        '恢复资料库',
        '${review.documents} 份资料 · 展开 ${_size(review.bytes)}。'
            '$conflict 同版本补齐缺失内容并合并引用。',
        '恢复',
      )) {
        return null;
      }
      token.throwIfCancelled();
      await review.commit();
      return '已恢复 ${review.documents - review.conflicts} 份资料';
    } finally {
      await review.discard();
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceLg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.rowHorizontalInset,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppSectionHeader('个人资料库备份'),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '独立 ZIP，默认包含目录、阅读进度和引用。',
                  style: text.bodyMedium,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          CheckboxListTile(
            title: const Text('带上原件'),
            value: _originals,
            onChanged: _token != null
                ? null
                : (value) => setState(() => _originals = value!),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          CheckboxListTile(
            title: const Text('带上解析结果'),
            subtitle: const Text('可能包含教材全文'),
            value: _results,
            onChanged: _token != null
                ? null
                : (value) => setState(() => _results = value!),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.rowHorizontalInset,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_token != null) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                if (_status != null) ...[
                  Text(_status!, style: text.bodyMedium),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    FilledButton(
                      onPressed: _token == null ? () => _run(_export) : null,
                      child: const Text('导出资料库'),
                    ),
                    OutlinedButton(
                      onPressed: _token == null ? () => _run(_restore) : null,
                      child: const Text('恢复资料库'),
                    ),
                    if (_token != null)
                      TextButton(
                        onPressed: () => _token?.cancel(),
                        child: const Text('取消'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
