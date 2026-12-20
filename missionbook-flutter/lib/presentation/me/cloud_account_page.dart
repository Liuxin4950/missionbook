import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/mission_sync_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_top_bar.dart';
import 'mission_sync_sheet.dart';

/// 云端账号、登录注册、个人资料改密与多设备同步授权管理页。
class CloudAccountPage extends StatefulWidget {
  const CloudAccountPage({
    super.key,
    required this.account,
    this.missionSync,
  });

  final CloudAccountController account;
  final MissionSyncService? missionSync;

  @override
  State<CloudAccountPage> createState() => _CloudAccountPageState();
}

class _CloudAccountPageState extends State<CloudAccountPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _nicknameController = TextEditingController();

  bool _registerMode = false;
  bool _obscurePassword = true;
  String? _formError;

  @override
  void initState() {
    super.initState();
    unawaited(_initAndRefresh());
  }

  Future<void> _initAndRefresh() async {
    await widget.account.initialize();
    if (!mounted || !widget.account.isSignedIn || widget.account.busy) return;
    try {
      await widget.account.refreshAccountState();
    } catch (_) {
      // 离线打开页面时保持本地缓存的会话展示，不阻断页面交互。
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _submitAuth() async {
    if (widget.account.busy) return;
    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;
    final nickname = _nicknameController.text.trim();

    if (email.isEmpty || !email.contains('@')) {
      setState(() => _formError = '请输入有效的邮箱地址');
      return;
    }
    if (_registerMode) {
      if (password.length < 8 || password.length > 72) {
        setState(() => _formError = '密码长度需在 8 到 72 个字符之间');
        return;
      }
      if (password != confirmPassword) {
        setState(() => _formError = '两次输入的密码不一致');
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _formError = '请输入登录密码');
      return;
    }

    setState(() => _formError = null);
    try {
      if (_registerMode) {
        await widget.account.register(
          email: email,
          password: password,
          nickname: nickname.isEmpty ? null : nickname,
        );
        _showSnack('注册并登录成功，新设备默认未开启云端同步');
      } else {
        await widget.account.login(email: email, password: password);
        _showSnack('登录成功');
      }
      if (mounted) {
        _passwordController.clear();
        _confirmPasswordController.clear();
      }
    } on CloudApiException catch (error) {
      if (mounted) setState(() => _formError = error.displayMessage);
    }
  }

  Future<void> _editNickname() async {
    if (await showCloudNicknameEditor(context, account: widget.account)) {
      _showSnack('账号昵称已更新');
    }
  }

  Future<void> _changePassword() async {
    final currentCtrl = TextEditingController();
    final nextCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? sheetError;
    final saved = await showAdaptiveSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => ListenableBuilder(
          listenable: widget.account,
          builder: (context, _) {
            final busy = widget.account.busy;
            return SafeArea(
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
                    Text(
                      '修改登录密码',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Text(
                      '修改成功后，其他已登录设备将自动下线并需要重新登录。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    TextField(
                      key: const Key('cloud-current-password'),
                      controller: currentCtrl,
                      enabled: !busy,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '当前密码'),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    TextField(
                      key: const Key('cloud-new-password'),
                      controller: nextCtrl,
                      enabled: !busy,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: '新密码（8-72 位）',
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    TextField(
                      key: const Key('cloud-confirm-new-password'),
                      controller: confirmCtrl,
                      enabled: !busy,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '确认新密码'),
                    ),
                    if (sheetError != null) ...[
                      const SizedBox(height: AppMetrics.spaceSm),
                      Text(
                        sheetError!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      key: const Key('cloud-password-save'),
                      onPressed: busy
                          ? null
                          : () async {
                              if (currentCtrl.text.isEmpty) {
                                setSheetState(() => sheetError = '请输入当前密码');
                                return;
                              }
                              if (nextCtrl.text.length < 8 ||
                                  nextCtrl.text.length > 72) {
                                setSheetState(
                                  () => sheetError = '新密码长度需在 8 到 72 个字符之间',
                                );
                                return;
                              }
                              if (nextCtrl.text != confirmCtrl.text) {
                                setSheetState(() => sheetError = '两次输入的新密码不一致');
                                return;
                              }
                              setSheetState(() => sheetError = null);
                              try {
                                await widget.account.changePassword(
                                  currentPassword: currentCtrl.text,
                                  newPassword: nextCtrl.text,
                                );
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext, true);
                                }
                              } on CloudApiException catch (error) {
                                if (sheetContext.mounted) {
                                  setSheetState(
                                    () => sheetError = error.displayMessage,
                                  );
                                }
                              }
                            },
                      child: const Text('确认修改'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    currentCtrl.dispose();
    nextCtrl.dispose();
    confirmCtrl.dispose();
    if (saved == true) _showSnack('密码已更新，其他设备会话已自动下线');
  }

  Future<void> _toggleSync(CloudDevice device, bool next) async {
    try {
      await widget.account.setDeviceSyncEnabled(device.deviceId, next);
      _showSnack(next ? '已为「${device.deviceName}」开启云端同步' : '已关闭该设备的云端同步');
    } on CloudApiException catch (error) {
      _showSnack(error.displayMessage);
    }
  }

  Future<void> _revokeDevice(CloudDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('下线该设备？'),
        content: Text(
          device.currentDevice
              ? '这将退出当前设备的登录状态，本地任务与记录不会被删除。'
              : '将立即吊销「${device.deviceName}」的刷新会话，对方需重新登录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认下线'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.account.revokeDevice(device.deviceId);
      _showSnack(device.currentDevice ? '已退出当前设备' : '已下线「${device.deviceName}」');
    } on CloudApiException catch (error) {
      _showSnack(error.displayMessage);
    }
  }

  Future<void> _logoutCurrent() async {
    try {
      await widget.account.logoutCurrentDevice();
      _showSnack('已退出当前设备，本机数据已保留');
    } on CloudApiException catch (error) {
      _showSnack(error.displayMessage);
    }
  }

  Future<void> _logoutAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出全部设备？'),
        content: const Text('所有设备上的登录会话都将被立即吊销，本机任务与记录不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('全部退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.account.logoutAllDevices();
      _showSnack('已退出所有设备');
    } on CloudApiException catch (error) {
      _showSnack(error.displayMessage);
    }
  }

  Future<void> _resetSyncBinding() async {
    final sync = widget.missionSync;
    if (sync == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重置本机同步绑定？'),
        content: const Text(
          '将解除本机与旧同步账号的绑定，并清空本地版本基线与未确认写入。任务本身不会删除，下次同步会按当前登录账号重新比对。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('cloud-reset-sync-binding-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await sync.resetBinding();
      _showSnack('已重置本机同步绑定，下次同步将重新绑定当前账号');
    } on MissionSyncException catch (error) {
      _showSnack(error.message);
    }
  }

  void _openSyncSheet() {
    final sync = widget.missionSync;
    if (sync == null) return;
    showAdaptiveSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => MissionSyncSheet(
        service: sync,
        account: widget.account,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.account,
      builder: (context, _) {
        final account = widget.account;
        return Scaffold(
          appBar: AppTopBar(
            title: '云端账号与设备',
            maxContentWidth: AppLayout.settingsMaxWidth,
            actions: [
              if (account.isSignedIn)
                IconButton(
                  key: const Key('cloud-account-refresh'),
                  tooltip: '刷新账号与设备状态',
                  onPressed: account.busy
                      ? null
                      : () async {
                          try {
                            await account.refreshAccountState();
                            _showSnack('已刷新最新账号与设备状态');
                          } on CloudApiException catch (error) {
                            _showSnack(error.displayMessage);
                          }
                        },
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: pageContentMaxWidth(
                    context,
                    AppLayout.settingsMaxWidth,
                  ),
                ),
                child: ListView(
                  padding: AppLayout.pagePadding(context),
                  children: account.isSignedIn
                      ? _buildSignedInSections(context, account)
                      : [_buildAuthForm(context, account)],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAuthForm(BuildContext context, CloudAccountController account) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final busy = account.busy;
    return AppSettingsSection(
      title: _registerMode ? '注册 MissionBook 账号' : '登录 MissionBook 账号',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            key: const Key('cloud-auth-mode-switch'),
            segments: const [
              ButtonSegment<bool>(value: false, label: Text('登录')),
              ButtonSegment<bool>(value: true, label: Text('注册')),
            ],
            selected: {_registerMode},
            onSelectionChanged: busy
                ? null
                : (selection) => setState(() {
                    _registerMode = selection.first;
                    _formError = null;
                  }),
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          TextField(
            key: const Key('cloud-auth-email'),
            controller: _emailController,
            enabled: !busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: '邮箱',
              hintText: 'name@example.com',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('cloud-auth-password'),
            controller: _passwordController,
            enabled: !busy,
            obscureText: _obscurePassword,
            autofillHints: _registerMode
                ? const [AutofillHints.newPassword]
                : const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: _registerMode ? '密码（8-72 位）' : '密码',
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          if (_registerMode) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('cloud-auth-confirm-password'),
              controller: _confirmPasswordController,
              enabled: !busy,
              obscureText: _obscurePassword,
              decoration: const InputDecoration(labelText: '确认密码'),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('cloud-auth-nickname'),
              controller: _nicknameController,
              enabled: !busy,
              maxLength: 64,
              decoration: const InputDecoration(labelText: '昵称（选填）'),
            ),
          ],
          if (_formError != null) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            Semantics(
              liveRegion: true,
              child: Text(
                _formError!,
                style: text.bodySmall?.copyWith(color: colors.error),
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceLg),
          FilledButton(
            key: const Key('cloud-auth-submit'),
            onPressed: busy ? null : _submitAuth,
            child: Text(
              busy
                  ? (_registerMode ? '正在注册…' : '正在登录…')
                  : (_registerMode ? '注册并登录' : '登录'),
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            '本地优先承诺：登录账号不会自动上传本机任务。新设备默认关闭云端同步，由你在登录后按需显式授权。',
            style: text.bodySmall?.copyWith(color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSignedInSections(
    BuildContext context,
    CloudAccountController account,
  ) {
    final user = account.currentUser!;
    final currentDevice = account.currentDevice;
    final devices = account.devices;
    final busy = account.busy;

    return [
      AppSettingsSection(
        title: '账号信息',
        padding: EdgeInsets.zero,
        child: AppSettingsCardColumn(
          children: [
            AppSettingsRow(
              icon: Icons.alternate_email_rounded,
              title: '登录邮箱',
              value: user.email,
            ),
            AppSettingsRow(
              key: const Key('cloud-profile-nickname-row'),
              icon: Icons.badge_outlined,
              title: '账号昵称',
              value: user.nickname ?? '未设置',
              enabled: !busy,
              onTap: _editNickname,
            ),
            AppSettingsRow(
              key: const Key('cloud-change-password-row'),
              icon: Icons.lock_reset_rounded,
              title: '修改密码',
              help: '改密后自动下线其他已登录设备',
              enabled: !busy,
              onTap: _changePassword,
            ),
          ],
        ),
      ),
      if (currentDevice != null) ...[
        const SizedBox(height: AppMetrics.sectionGap),
        AppSettingsSection(
          title: '本机云端同步',
          padding: EdgeInsets.zero,
          child: AppSettingsCardColumn(
            children: [
              AppSettingsRow(
                key: const Key('cloud-current-device-sync-row'),
                icon: currentDevice.syncEnabled
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
                title: '允许本机云端同步',
                help: '仅同步待开始的独立自选任务；新设备默认关闭',
                enabled: !busy,
                trailing: Switch(
                  key: const Key('cloud-current-device-sync-switch'),
                  value: currentDevice.syncEnabled,
                  onChanged: busy
                      ? null
                      : (next) => _toggleSync(currentDevice, next),
                ),
                onTap: busy
                    ? null
                    : () => _toggleSync(
                        currentDevice,
                        !currentDevice.syncEnabled,
                      ),
              ),
              if (widget.missionSync != null) ...[
                AppSettingsRow(
                  key: const Key('cloud-run-sync-row'),
                  icon: Icons.cloud_sync_outlined,
                  title: '立即同步任务',
                  help: currentDevice.syncEnabled
                      ? '手动比对并同步自选任务'
                      : '需先开启上方的本机云端同步开关',
                  enabled: !busy && currentDevice.syncEnabled,
                  onTap: _openSyncSheet,
                ),
                AppSettingsRow(
                  key: const Key('cloud-reset-sync-binding'),
                  icon: Icons.link_off_rounded,
                  title: '重置本机同步绑定',
                  help: '解除与旧同步账号的绑定并清空本地同步进度',
                  enabled: !busy,
                  onTap: _resetSyncBinding,
                ),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: AppMetrics.sectionGap),
      AppSettingsSection(
        title: '已登录设备（${devices.length}）',
        padding: EdgeInsets.zero,
        child: AppSettingsCardColumn(
          children: [
            for (final device in devices)
              AppSettingsRow(
                key: ValueKey('cloud-device-${device.deviceId}'),
                icon: _platformIcon(device.platform),
                title: device.currentDevice
                    ? '${device.deviceName}（本机）'
                    : device.deviceName,
                help:
                    '${device.platformLabel} · ${device.hasActiveSession ? '会话有效' : '已下线'} · ${device.syncEnabled ? '已授权同步' : '未授权同步'}',
                enabled: !busy,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!device.currentDevice)
                      TextButton(
                        key: ValueKey('cloud-device-sync-${device.deviceId}'),
                        onPressed: busy
                            ? null
                            : () => _toggleSync(device, !device.syncEnabled),
                        child: Text(device.syncEnabled ? '关同步' : '开同步'),
                      ),
                    if (!device.currentDevice && device.hasActiveSession)
                      TextButton(
                        key: ValueKey('cloud-device-revoke-${device.deviceId}'),
                        onPressed: busy ? null : () => _revokeDevice(device),
                        child: const Text('下线'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: AppMetrics.sectionGap),
      AppSettingsSection(
        title: '会话管理',
        padding: EdgeInsets.zero,
        child: AppSettingsCardColumn(
          children: [
            AppSettingsRow(
              key: const Key('cloud-logout-current'),
              icon: Icons.logout_rounded,
              title: '退出当前设备',
              help: '仅清理本机登录状态，保留所有本地任务与记录',
              enabled: !busy,
              onTap: _logoutCurrent,
            ),
            AppSettingsRow(
              key: const Key('cloud-logout-all'),
              icon: Icons.phonelink_erase_rounded,
              title: '退出全部设备',
              help: '立即吊销该账号下所有设备的会话令牌',
              enabled: !busy,
              onTap: _logoutAll,
            ),
          ],
        ),
      ),
    ];
  }

  IconData _platformIcon(String platform) => switch (platform) {
    'android' => Icons.phone_android_rounded,
    'ios' => Icons.phone_iphone_rounded,
    'windows' || 'macos' || 'linux' => Icons.laptop_rounded,
    'web' => Icons.public_rounded,
    _ => Icons.devices_other_rounded,
  };
}

/// 修改当前登录账号昵称的弹层；云端账号页与我的页共用，保存成功返回 true。
Future<bool> showCloudNicknameEditor(
  BuildContext context, {
  required CloudAccountController account,
}) async {
  if (account.currentUser == null) return false;
  final saved = await showAdaptiveSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CloudNicknameSheet(account: account),
  );
  return saved == true;
}

class _CloudNicknameSheet extends StatefulWidget {
  const _CloudNicknameSheet({required this.account});

  final CloudAccountController account;

  @override
  State<_CloudNicknameSheet> createState() => _CloudNicknameSheetState();
}

class _CloudNicknameSheetState extends State<_CloudNicknameSheet> {
  late final _controller = TextEditingController(
    text: widget.account.currentUser?.nickname ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _error = null);
    try {
      final text = _controller.text.trim();
      await widget.account.updateNickname(text.isEmpty ? null : text);
      if (mounted) Navigator.pop(context, true);
    } on CloudApiException catch (error) {
      if (mounted) setState(() => _error = error.displayMessage);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.account,
    builder: (context, _) {
      final busy = widget.account.busy;
      return SafeArea(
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
              Text('修改账号昵称', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppMetrics.spaceLg),
              TextField(
                key: const Key('cloud-nickname-input'),
                controller: _controller,
                enabled: !busy,
                maxLength: 64,
                decoration: const InputDecoration(labelText: '昵称（留空则清除）'),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  _error!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.error,
                  ),
                ),
              ],
              const SizedBox(height: AppMetrics.spaceLg),
              FilledButton(
                key: const Key('cloud-nickname-save'),
                onPressed: busy ? null : _save,
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
