import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import 'android_permission_gateway.dart';

/// Android 系统权限维护面板。授权操作只在用户点按对应动作后发起。
class AndroidPermissionSetupSheet extends StatefulWidget {
  AndroidPermissionSetupSheet({super.key, AndroidPermissionGateway? gateway})
    : gateway = gateway ?? createAndroidPermissionGateway();

  final AndroidPermissionGateway gateway;

  @override
  State<AndroidPermissionSetupSheet> createState() =>
      _AndroidPermissionSetupSheetState();
}

class _AndroidPermissionSetupSheetState
    extends State<AndroidPermissionSetupSheet>
    with WidgetsBindingObserver {
  AndroidPermissionSnapshot? _snapshot;
  bool _busy = false;
  String? _error;
  int _readRevision = 0;
  Timer? _returnRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_refresh());
    _returnRefresh?.cancel();
    _returnRefresh = Timer(const Duration(milliseconds: 800), () {
      if (mounted) unawaited(_refresh());
    });
  }

  Future<void> _refresh() async {
    final revision = ++_readRevision;
    try {
      final snapshot = await widget.gateway.read();
      if (!mounted || revision != _readRevision) return;
      setState(() {
        _snapshot = snapshot;
        _error = null;
      });
    } catch (_) {
      if (mounted && revision == _readRevision) {
        setState(() => _error = '无法读取系统权限，请重新读取。');
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) await _refresh();
    } catch (_) {
      if (mounted) setState(() => _error = '权限操作未完成，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestNotifications() async {
    await widget.gateway.request(AndroidPermissionKind.notifications);
  }

  Future<void> _requestExactAlarms() async {
    await widget.gateway.request(AndroidPermissionKind.exactAlarms);
  }

  Future<void> _toggleUsage() async {
    final enabled = _snapshot?.usageEnabled == true;
    final granted = _snapshot?.usageGranted == true;
    final paused = _snapshot?.usagePaused == true;
    if (enabled && granted) {
      await widget.gateway.configureUsage(paused: !paused);
      return;
    }
    if (!enabled) await widget.gateway.configureUsage(enabled: true);
    if (!granted) await widget.gateway.request(AndroidPermissionKind.usage);
  }

  String _notificationStatus() {
    final snapshot = _snapshot;
    if (snapshot == null) return _unknownStatus;
    if (snapshot.notifications == null) return '状态未知';
    if (snapshot.notifications != true) return '尚未允许';
    if (snapshot.executionNotifications == false) {
      return '任务通知频道已关闭';
    }
    return '已允许';
  }

  String _usageStatus() {
    final snapshot = _snapshot;
    if (snapshot == null) return _unknownStatus;
    if (snapshot.usageEnabled == null || snapshot.usageGranted == null) {
      return '应用感知状态未知';
    }
    if (snapshot.usageEnabled != true) return '未开启';
    if (snapshot.usageGranted != true) return '等待系统授权';
    if (snapshot.usagePaused == true) return '已暂停';
    return '已允许';
  }

  String get _unknownStatus =>
      _snapshot == null ? (_error == null ? '正在读取' : '未能读取') : '状态未知';

  String _usageAction() {
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.usageEnabled != true) return '开启并授权';
    if (snapshot.usageGranted != true) return '继续授权';
    return snapshot.usagePaused == true ? '恢复读取' : '暂停读取';
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final notificationsReady =
        snapshot?.isReady(AndroidPermissionKind.notifications) == true;
    final exactAlarmsReady = snapshot?.exactAlarms == true;
    final overlayEnabled = snapshot?.overlayEnabled == true;
    final usageEnabled = snapshot?.usageEnabled == true;
    return Material(
      color: context.appColors.background,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            AppMetrics.spaceSm,
            AppMetrics.spaceLg,
            AppMetrics.spaceXl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('系统权限', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppMetrics.spaceMd),
              _PermissionItem(
                icon: Icons.notifications_outlined,
                title: '任务通知',
                status: _notificationStatus(),
                actions: [
                  TextButton(
                    onPressed: _busy || notificationsReady
                        ? null
                        : () => _run(_requestNotifications),
                    child: const Text('授权'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => widget.gateway.openSettings(
                              AndroidPermissionKind.notifications,
                            ),
                          ),
                    child: const Text('设置'),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              _PermissionItem(
                icon: Icons.alarm_outlined,
                title: '准时提醒',
                status: snapshot?.exactAlarms == null
                    ? _unknownStatus
                    : exactAlarmsReady
                    ? '已允许'
                    : '可能延迟',
                actions: [
                  TextButton(
                    onPressed: _busy || exactAlarmsReady
                        ? null
                        : () => _run(_requestExactAlarms),
                    child: const Text('开启'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => widget.gateway.openSettings(
                              AndroidPermissionKind.exactAlarms,
                            ),
                          ),
                    child: const Text('设置'),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              _PermissionItem(
                icon: Icons.bubble_chart_outlined,
                title: '悬浮助手',
                status: snapshot?.overlayEnabled == null
                    ? _unknownStatus
                    : overlayEnabled
                    ? '已开启'
                    : '未开启',
                actions: [
                  TextButton(
                    onPressed: _busy || overlayEnabled
                        ? null
                        : () => _run(
                            () => widget.gateway.request(
                              AndroidPermissionKind.overlay,
                            ),
                          ),
                    child: const Text('开启'),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              _PermissionItem(
                icon: Icons.query_stats_outlined,
                title: '应用感知',
                status: _usageStatus(),
                actions: [
                  TextButton(
                    onPressed: _busy ? null : () => _run(_toggleUsage),
                    child: Text(_usageAction()),
                  ),
                  if (usageEnabled)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () =>
                                  widget.gateway.configureUsage(enabled: false),
                            ),
                      child: const Text('关闭'),
                    ),
                ],
              ),
              if (_error case final error?) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: AppMetrics.spaceSm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重新读取'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _returnRefresh?.cancel();
    _readRevision++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _PermissionItem extends StatelessWidget {
  const _PermissionItem({
    required this.icon,
    required this.title,
    required this.status,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String status;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => AppSectionCard(
    padding: const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceMd,
      vertical: AppMetrics.spaceSm,
    ),
    child: Row(
      children: [
        Icon(icon, color: context.appColors.primary),
        const SizedBox(width: AppMetrics.spaceSm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              Text(
                status,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: context.appColors.textSecondary),
              ),
            ],
          ),
        ),
        Wrap(spacing: 0, children: actions),
      ],
    ),
  );
}
