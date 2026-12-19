import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../application/assistant/planning_library.dart';
import '../../application/errors/user_error_message.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/theme/app_tokens.dart';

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
  bool _originals = false;
  bool _results = false;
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

  String _size(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
  }

  Future<bool> _confirm(String title, String content, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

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
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('个人资料库备份', style: Theme.of(context).textTheme.titleMedium),
          const Text('独立 ZIP，默认包含目录、阅读进度和引用。'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('带上原件'),
            value: _originals,
            onChanged: _token != null
                ? null
                : (value) => setState(() => _originals = value!),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('带上解析结果'),
            subtitle: const Text('可能包含教材全文'),
            value: _results,
            onChanged: _token != null
                ? null
                : (value) => setState(() => _results = value!),
          ),
          if (_token != null) const LinearProgressIndicator(),
          if (_status != null) Text(_status!),
          Wrap(
            spacing: AppMetrics.spaceSm,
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
  );
}
