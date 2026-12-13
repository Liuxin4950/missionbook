import 'package:flutter/material.dart';

import '../../application/cloud/mission_sync_service.dart';
import '../../core/theme/app_metrics.dart';

class MissionSyncSheet extends StatefulWidget {
  const MissionSyncSheet({super.key, required this.service});

  final MissionSyncService service;

  @override
  State<MissionSyncSheet> createState() => _MissionSyncSheetState();
}

class _MissionSyncSheetState extends State<MissionSyncSheet> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;
  MissionSyncResult? _result;

  Future<void> _sync() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.service.sync(_token.text.trim());
      if (mounted) setState(() => _result = result);
    } on MissionSyncException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '同步中断，请重试以继续核对');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final result = _result;
    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppMetrics.spaceXl,
            AppMetrics.spaceXl,
            AppMetrics.spaceXl,
            AppMetrics.spaceXl + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text('任务同步', style: text.titleLarge)),
                  IconButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const Text('同步待开始的独立自选任务，并应用远端更新。'),
              const SizedBox(height: AppMetrics.spaceLg),
              TextField(
                controller: _token,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: '同步凭据'),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              FilledButton(
                key: const Key('sync-missions-now'),
                onPressed: _busy ? null : _sync,
                child: Text(_busy ? '同步中…' : '上传并同步'),
              ),
              if (_error != null || result != null) ...[
                const SizedBox(height: AppMetrics.spaceMd),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error ??
                        '已上传 ${result!.uploaded} 项，已应用远端变化 ${result.applied} 项，跳过 ${result.skipped} 项。',
                  ),
                ),
              ],
              if (result != null && result.conflicts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                  child: Text(
                    '${result.conflicts.length} 项冲突，已保留本机内容。\n'
                    '${result.conflicts.take(8).join('、')}${result.conflicts.length > 8 ? ' 等' : ''}',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
