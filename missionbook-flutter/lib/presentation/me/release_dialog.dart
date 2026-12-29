import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/cloud/release_check.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../widgets/app_sheets.dart';

Future<void> showReleaseDialog(
  BuildContext context,
  ReleaseManager manager,
  AvailableRelease release,
) => manager.present(
  () => showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReleaseDialog(manager, release),
  ),
);

class _ReleaseDialog extends StatefulWidget {
  const _ReleaseDialog(this.manager, this.release);
  final ReleaseManager manager;
  final AvailableRelease release;

  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  bool _busy = false;
  bool _ready = false;
  bool _cancelled = false;
  int _received = 0;
  int? _total;
  String? _error;

  ReleaseStore get store => widget.manager.store!;

  @override
  void dispose() {
    if (_busy && !_ready) store.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    final release = widget.release;
    setState(() {
      _busy = true;
      _cancelled = false;
      _error = null;
      _received = 0;
      _total = null;
    });
    try {
      if (!_ready) {
        await store.download(release, (received, total) {
          if (!mounted || _cancelled) return;
          setState(() {
            _received = received;
            _total = total;
          });
        });
        if (!_cancelled) _ready = true;
      } else {
        await widget.manager.install(release);
        if (mounted && !release.mandatory) Navigator.of(context).pop();
      }
    } on UpdateFailure catch (e) {
      if (e.retryDownload) _ready = false;
      _error = e.message;
    } catch (_) {
      _error = _ready ? '无法启动安装，请检查权限或使用下载链接' : '下载失败，请检查网络和剩余空间后重试';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (_cancelled) _error = null;
        });
      }
    }
  }

  Future<void> _ignore() async {
    try {
      await store.ignore(widget.release);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = '无法保存偏好，请稍后重试');
    }
  }

  String get _progress {
    if (_cancelled) return '正在取消…';
    if (_received == _total) return '正在校验安装包…';
    final mb = (_received / 1048576).toStringAsFixed(1);
    return _total == null
        ? '已下载 $mb MB'
        : '$mb / ${(_total! / 1048576).toStringAsFixed(1)} MB · ${(_received * 100 / _total!).floor()}%';
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final installing = _ready && _busy;
    final downloading = !_ready && _busy;
    return PopScope(
      canPop: !release.mandatory && !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(release.mandatory ? '请更新后继续使用' : '发现新版本'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _Notes(release),
            if (downloading) ...[
              const SizedBox(height: AppMetrics.spaceLg),
              LinearProgressIndicator(
                value: _total == null ? null : _received / _total!,
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Text(_progress),
            ],
            if (_ready) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              Text(
                release.isArchive
                    ? '校验通过。请解压到新目录后运行 mission_book.exe。'
                    : release.isInstaller
                    ? '校验通过。请保存工作，安装时应用将退出并重启。'
                    : '校验通过。请在系统安装界面确认更新。',
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (downloading)
            TextButton(
              onPressed: _cancelled
                  ? null
                  : () {
                      setState(() => _cancelled = true);
                      store.cancel();
                    },
              child: const Text('取消下载'),
            ),
          if (!_busy && !release.mandatory) ...[
            if (!_ready)
              TextButton(onPressed: _ignore, child: const Text('忽略此版本')),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
          ],
          if (_error != null && !_busy)
            TextButton(
              onPressed: () async {
                try {
                  if (await launchUrl(
                    release.downloadUrl,
                    mode: LaunchMode.externalApplication,
                  )) {
                    return;
                  }
                } catch (_) {}
                if (mounted) setState(() => _error = '无法打开下载链接');
              },
              child: const Text('打开下载链接'),
            ),
          if (!downloading)
            FilledButton(
              onPressed: installing ? null : _run,
              child: Text(
                installing
                    ? '正在启动…'
                    : !_ready
                    ? (_error == null ? '下载更新' : '重新下载')
                    : release.isArchive
                    ? '打开所在文件夹'
                    : release.isInstaller
                    ? '安装并重启'
                    : '立即安装',
              ),
            ),
        ],
      ),
    );
  }
}

class _Notes extends StatelessWidget {
  const _Notes(this.release, {this.current = false});
  final AvailableRelease release;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final date = release.publishedAt;
    final notes = release.notes?.trim();
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${release.version}（${release.buildNumber}）${current ? " · 当前版本" : ""}',
          style: text.titleMedium,
        ),
        if (date != null)
          Text(
            MaterialLocalizations.of(context).formatMediumDate(date),
            style: text.bodySmall,
          ),
        const SizedBox(height: AppMetrics.spaceSm),
        SelectableText(
          notes == null || notes.isEmpty ? '此版本暂无更新说明' : notes,
          style: AppTypography.proseStyle(context),
        ),
      ],
    );
  }
}

class ReleaseHistoryDialog extends StatefulWidget {
  const ReleaseHistoryDialog({
    super.key,
    required this.source,
    required this.device,
  });
  final ReleaseSource source;
  final AppDevice device;

  @override
  State<ReleaseHistoryDialog> createState() => _ReleaseHistoryDialogState();
}

class _ReleaseHistoryDialogState extends State<ReleaseHistoryDialog> {
  late Future<List<AvailableRelease>> _history = _load();
  int? _build;

  Future<List<AvailableRelease>> _load() async {
    final device = await widget.device.capabilities();
    _build = device.buildNumber;
    return widget.source.history(device);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('更新日志'),
    content: SizedBox(
      width: 460,
      child: FutureBuilder<List<AvailableRelease>>(
        future: _history,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('暂时无法加载更新日志'),
                TextButton(
                  onPressed: () => setState(() => _history = _load()),
                  child: const Text('重试'),
                ),
              ],
            );
          }
          final releases = snapshot.data;
          if (releases == null) return const LinearProgressIndicator();
          if (releases.isEmpty) return const Text('当前平台和渠道暂无发布记录');
          return ListView.separated(
            shrinkWrap: true,
            itemCount: releases.length,
            separatorBuilder: (_, _) =>
                const Divider(height: AppMetrics.spaceLg),
            itemBuilder: (_, i) =>
                _Notes(releases[i], current: _build == releases[i].buildNumber),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ],
  );
}
