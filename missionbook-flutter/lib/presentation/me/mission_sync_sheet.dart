import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/mission_sync_service.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

/// 重构后的任务同步弹层：直接复用已登录账号会话与本机同步授权开关，彻底移除手工粘贴 43 位凭据。
class MissionSyncSheet extends StatefulWidget {
  const MissionSyncSheet({
    super.key,
    required this.service,
    required this.account,
    this.onOpenAccount,
  });

  final MissionSyncService service;
  final CloudAccountController account;
  final VoidCallback? onOpenAccount;

  @override
  State<MissionSyncSheet> createState() => _MissionSyncSheetState();
}

class _MissionSyncSheetState extends State<MissionSyncSheet> {
  bool _busy = false;
  String? _error;
  MissionSyncResult? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAccountState());
  }

  /// 打开弹层时刷新设备授权状态，避免远端关闭本机授权后仍显示过期的“已就绪”。
  Future<void> _refreshAccountState() async {
    final account = widget.account;
    await account.initialize();
    if (!mounted || !account.isSignedIn || account.busy) return;
    try {
      await account.refreshAccountState();
    } catch (_) {
      // 离线或服务异常时沿用本地缓存的会话与设备状态。
    }
  }

  Future<void> _enableCurrentDeviceSync() async {
    final device = widget.account.currentDevice;
    if (_busy || widget.account.busy || device == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.account.setDeviceSyncEnabled(device.deviceId, true);
    } on CloudApiException catch (error) {
      if (mounted) setState(() => _error = error.displayMessage);
    } catch (_) {
      if (mounted) setState(() => _error = '开启本机同步授权失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    if (_busy || widget.account.busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.service.sync();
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
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return ListenableBuilder(
      listenable: widget.account,
      builder: (context, _) {
        final signedIn = widget.account.isSignedIn;
        final user = widget.account.currentUser;
        final device = widget.account.currentDevice;
        final syncAllowed = widget.account.syncEnabledForCurrentDevice;
        final result = _result;
        final locked = _busy;
        final working = _busy || widget.account.busy;
        return PopScope(
          canPop: !locked,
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
                        onPressed: locked ? null : () => Navigator.pop(context),
                        tooltip: '关闭',
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  Text(
                    '同步待开始的独立自选任务，并应用远端更新；执行记录与本地附件不参与 v1 同步。',
                    style: text.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceLg),
                  if (!signedIn) ...[
                    _StatusBanner(
                      icon: Icons.account_circle_outlined,
                      title: '尚未登录云端账号',
                      subtitle: '登录并在本机显式开启同步授权后，即可一键上传和拉取任务。',
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      key: const Key('sync-open-account'),
                      onPressed: working
                          ? null
                          : () {
                              Navigator.pop(context);
                              widget.onOpenAccount?.call();
                            },
                      child: const Text('前往登录或注册'),
                    ),
                  ] else if (!syncAllowed) ...[
                    _StatusBanner(
                      icon: Icons.sync_disabled_rounded,
                      title: '本机尚未开启云端同步',
                      subtitle:
                          '当前账号：${user!.email}（${device?.deviceName ?? '当前设备'}）。为守住本地优先原则，新设备默认关闭同步。',
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      key: const Key('sync-enable-device-now'),
                      onPressed: working ? null : _enableCurrentDeviceSync,
                      child: Text(_busy ? '正在开启…' : '开启本机同步授权'),
                    ),
                  ] else ...[
                    _StatusBanner(
                      icon: Icons.cloud_done_outlined,
                      title: '本机同步已就绪',
                      subtitle:
                          '账号：${user!.email} · 设备：${device?.deviceName ?? '当前设备'}',
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      key: const Key('sync-missions-now'),
                      onPressed: working ? null : _sync,
                      child: Text(_busy ? '同步中…' : '立即上传并同步'),
                    ),
                  ],
                  if (_error != null || result != null) ...[
                    const SizedBox(height: AppMetrics.spaceMd),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error ??
                            '已上传 ${result!.uploaded} 项，已应用远端变化 ${result.applied} 项，跳过 ${result.skipped} 项。',
                        style: text.bodyMedium?.copyWith(
                          color: _error != null
                              ? colors.error
                              : colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  if (result != null && result.conflicts.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                      child: Text(
                        '${result.conflicts.length} 项冲突，已保留本机内容。\n'
                        '${result.conflicts.take(8).join('、')}${result.conflicts.length > 8 ? ' 等' : ''}',
                        style: text.bodySmall?.copyWith(
                          color: colors.warning,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: AppMetrics.iconMd, color: colors.primary),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
