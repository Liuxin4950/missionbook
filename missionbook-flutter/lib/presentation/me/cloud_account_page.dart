import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/snapshot_sync_ports.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';
import 'data_management_page.dart';
import 'privacy_policy_page.dart';
import 'sync_center_page.dart';

/// 云端账号、登录注册、个人资料改密与多设备同步授权管理页。
class CloudAccountPage extends StatefulWidget {
  const CloudAccountPage({
    super.key,
    required this.account,
    this.snapshotSync,
    this.dataManagement,
    this.backup,
    this.device,
  });

  final CloudAccountController account;
  final SnapshotSyncService? snapshotSync;
  final DataManagementService? dataManagement;
  final BackupExporter? backup;
  final AppDevice? device;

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
  bool _obscureConfirmPassword = true;
  String? _formError;
  SyncBinding? _syncBinding;

  @override
  void initState() {
    super.initState();
    unawaited(_initAndRefresh());
  }

  Future<void> _initAndRefresh() async {
    await widget.account.initialize();
    await _loadBinding();
    if (!mounted || !widget.account.isSignedIn || widget.account.busy) return;
    try {
      await widget.account.refreshAccountState();
    } catch (_) {
      // 离线打开页面时保持本地缓存的会话展示，不阻断页面交互。
    }
  }

  Future<void> _loadBinding() async {
    final sync = widget.snapshotSync;
    if (sync == null) return;
    try {
      final binding = await sync.readBinding();
      if (mounted) setState(() => _syncBinding = binding);
    } catch (_) {
      // 绑定信息读取失败不影响账号核心交互。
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

  void _showSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), action: action));
  }

  void _switchAuthMode(bool register) {
    if (_registerMode == register) return;
    setState(() {
      _registerMode = register;
      _formError = null;
    });
  }

  void _clearErrorOnEdit() {
    if (_formError != null) setState(() => _formError = null);
  }

  Future<void> _submitAuth() async {
    if (widget.account.busy) return;
    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;
    final nickname = _nicknameController.text.trim();

    if (email.isEmpty || !email.contains('@') || email.startsWith('@') || email.endsWith('@')) {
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
        await _loadBinding();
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
    var obscureCurrent = true;
    var obscureNext = true;
    final saved = await showAdaptiveSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => ListenableBuilder(
          listenable: widget.account,
          builder: (context, _) {
            final busy = widget.account.busy;
            final colors = context.appColors;
            Future<void> submit() async {
              if (busy) return;
              if (currentCtrl.text.isEmpty) {
                setSheetState(() => sheetError = '请输入当前密码');
                return;
              }
              if (nextCtrl.text.length < 8 || nextCtrl.text.length > 72) {
                setSheetState(() => sheetError = '新密码长度需在 8 到 72 个字符之间');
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
                  setSheetState(() => sheetError = error.displayMessage);
                }
              }
            }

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
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    TextField(
                      key: const Key('cloud-current-password'),
                      controller: currentCtrl,
                      enabled: !busy,
                      obscureText: obscureCurrent,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: '当前密码',
                        prefixIcon: const Icon(
                          Icons.lock_outline_rounded,
                          size: AppMetrics.iconMd,
                        ),
                        suffixIcon: IconButton(
                          tooltip: obscureCurrent ? '显示密码' : '隐藏密码',
                          onPressed: () => setSheetState(
                            () => obscureCurrent = !obscureCurrent,
                          ),
                          icon: Icon(
                            obscureCurrent
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    TextField(
                      key: const Key('cloud-new-password'),
                      controller: nextCtrl,
                      enabled: !busy,
                      obscureText: obscureNext,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: '新密码（8-72 位）',
                        prefixIcon: const Icon(
                          Icons.lock_reset_rounded,
                          size: AppMetrics.iconMd,
                        ),
                        suffixIcon: IconButton(
                          tooltip: obscureNext ? '显示密码' : '隐藏密码',
                          onPressed: () =>
                              setSheetState(() => obscureNext = !obscureNext),
                          icon: Icon(
                            obscureNext
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    TextField(
                      key: const Key('cloud-confirm-new-password'),
                      controller: confirmCtrl,
                      enabled: !busy,
                      obscureText: obscureNext,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => unawaited(submit()),
                      decoration: const InputDecoration(
                        labelText: '确认新密码',
                        prefixIcon: Icon(
                          Icons.verified_user_outlined,
                          size: AppMetrics.iconMd,
                        ),
                      ),
                    ),
                    if (sheetError != null) ...[
                      const SizedBox(height: AppMetrics.spaceMd),
                      _InlineErrorBanner(message: sheetError!),
                    ],
                    const SizedBox(height: AppMetrics.spaceLg),
                    FilledButton(
                      key: const Key('cloud-password-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(
                          AppMetrics.touchTargetMin,
                          AppMetrics.actionMinHeight,
                        ),
                      ),
                      onPressed: busy ? null : submit,
                      child: Text(busy ? '正在修改…' : '确认修改'),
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
      if (next && device.currentDevice && widget.snapshotSync != null) {
        unawaited(widget.snapshotSync!.refreshHead());
      }
      _showSnack(
        next ? '已为「${device.deviceName}」开启云端同步' : '已关闭该设备的云端同步',
        action: next && device.currentDevice && widget.snapshotSync != null
            ? SnackBarAction(label: '同步中心', onPressed: _openSyncCenter)
            : null,
      );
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

  Future<void> _unbindSync() async {
    final sync = widget.snapshotSync;
    if (sync == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('解除本机同步绑定？'),
        content: const Text(
          '将解除本机与旧同步账号的绑定，并清空本地同步基线与待处理冲突；任务、记录、会话与附件不会删除，下次同步会按当前登录账号重新比对。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('cloud-reset-sync-binding-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认解除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await sync.unbind();
      if (mounted) setState(() => _syncBinding = null);
      _showSnack('已解除同步绑定，本机数据未删除');
    } on SnapshotSyncException catch (error) {
      _showSnack(error.message);
    }
  }

  Future<void> _openSyncCenter() async {
    final sync = widget.snapshotSync;
    if (sync == null) return;
    await openDetailPane<void>(
      context,
      label: '云端同步',
      maxWidth: AppLayout.settingsFormMaxWidth,
      builder: (_) => SyncCenterPage(
        service: sync,
        account: widget.account,
        dataManagement: widget.dataManagement,
        backup: widget.backup,
        device: widget.device,
      ),
    );
    if (mounted) await _loadBinding();
  }

  Future<void> _openDataManagement() async {
    final management = widget.dataManagement;
    if (management == null) return;
    await openDetailPane<void>(
      context,
      label: '数据管理',
      builder: (_) => DataManagementPage(
        service: management,
        account: widget.account,
        snapshotSync: widget.snapshotSync,
        backup: widget.backup,
        device: widget.device,
      ),
    );
  }

  Future<void> _openPrivacyPolicy() => openDetailPane<void>(
    context,
    label: '隐私政策',
    builder: (_) => const PrivacyPolicyPage(),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.account,
      builder: (context, _) {
        final account = widget.account;
        return Scaffold(
          appBar: AppTopBar(
            title: account.isSignedIn ? '云端账号与设备' : '登录 MissionBook',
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
                            await _loadBinding();
                            _showSnack('已刷新最新账号与设备状态');
                          } on CloudApiException catch (error) {
                            _showSnack(error.displayMessage);
                          }
                        },
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          body: PageContentFrame(
            maxWidth: AppLayout.settingsMaxWidth,
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: account.isSignedIn
                  ? _buildSignedInSections(context, account)
                  : [_buildAuthExperience(context, account)],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAuthExperience(
    BuildContext context,
    CloudAccountController account,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >=
            AppLayout.expandedBreakpoint *
                MediaQuery.textScalerOf(context).scale(1);
        final formCard = _buildAuthFormCard(context, account);
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: _buildBrandPromiseCard(context)),
              const SizedBox(width: AppMetrics.spaceXxl),
              Expanded(flex: 6, child: formCard),
            ],
          );
        }
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.detailPaneMaxWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildCompactBrandHeader(context),
                const SizedBox(height: AppMetrics.spaceLg),
                formCard,
                const SizedBox(height: AppMetrics.spaceLg),
                _buildBrandPromiseCard(context, showHeader: false),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCompactBrandHeader(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      paperBackground: true,
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            child: Image.asset(
              'assets/branding/mission_book_logo_v4.png',
              width: AppMetrics.touchTargetMin,
              height: AppMetrics.touchTargetMin,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('MissionBook 云端账号', style: text.titleLarge),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '本地优先 · 6 域按需同步 · 多设备独立授权',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrandPromiseCard(
    BuildContext context, {
    bool showHeader = true,
  }) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      paperBackground: true,
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader) ...[
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
                  child: Image.asset(
                    'assets/branding/mission_book_logo_v4.png',
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    semanticLabel: 'MissionBook 标识',
                  ),
                ),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('MissionBook', style: text.headlineSmall),
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        '多端安全同步，数据主权始终在你手中',
                        style: text.bodyMedium?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppMetrics.spaceLg),
              child: Divider(height: 1),
            ),
          ],
          const _PromiseItem(
            icon: Icons.shield_outlined,
            title: '本地优先，显式授权',
            description: '登录不会自动上传本机任务；新设备默认关闭云端同步，由你在登录后按需开启。',
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          const _PromiseItem(
            icon: Icons.tune_rounded,
            title: '6 大业务域独立细分同步',
            description: '每台设备可单独勾选目标、任务、记录、AI 会话、记忆与总结，未选类别零上传、零拉取。',
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          const _PromiseItem(
            icon: Icons.layers_clear_outlined,
            title: '随时回滚与双向清理',
            description: '每次同步自动保留本机同步前快照，并支持按类别或一键清空本机、云端或双端数据。',
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('cloud-auth-privacy-link'),
              onPressed: _openPrivacyPolicy,
              icon: const Icon(
                Icons.privacy_tip_outlined,
                size: AppMetrics.iconSm,
              ),
              label: const Text('查看隐私与同步说明'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthFormCard(
    BuildContext context,
    CloudAccountController account,
  ) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final busy = account.busy;

    return AppSectionCard(
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSegmentedControl<bool>(
              key: const Key('cloud-auth-mode-switch'),
              pill: true,
              options: const {false: '登录', true: '注册'},
              selected: _registerMode,
              optionKey: (isRegister) => Key(
                isRegister
                    ? 'cloud-auth-mode-register'
                    : 'cloud-auth-mode-login',
              ),
              onSelected: (next) {
                if (!busy) _switchAuthMode(next);
              },
            ),
            const SizedBox(height: AppMetrics.spaceXl),
            Text(
              _registerMode ? '创建 MissionBook 账号' : '欢迎回来',
              style: text.headlineSmall,
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              _registerMode
                  ? '使用邮箱创建账号并登录当前设备，注册后可按需开启云端同步。'
                  : '使用注册邮箱登录，管理多设备同步授权与云端数据。',
              style: text.bodyMedium?.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: AppMetrics.spaceXl),
            TextField(
              key: const Key('cloud-auth-email'),
              controller: _emailController,
              enabled: !busy,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              onChanged: (_) => _clearErrorOnEdit(),
              decoration: const InputDecoration(
                labelText: '邮箱',
                hintText: 'name@example.com',
                prefixIcon: Icon(
                  Icons.mail_outline_rounded,
                  size: AppMetrics.iconMd,
                ),
              ),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('cloud-auth-password'),
              controller: _passwordController,
              enabled: !busy,
              obscureText: _obscurePassword,
              textInputAction: _registerMode
                  ? TextInputAction.next
                  : TextInputAction.done,
              autofillHints: _registerMode
                  ? const [AutofillHints.newPassword]
                  : const [AutofillHints.password],
              onChanged: (_) => _clearErrorOnEdit(),
              onSubmitted: _registerMode ? null : (_) => unawaited(_submitAuth()),
              decoration: InputDecoration(
                labelText: _registerMode ? '密码（8-72 位）' : '密码',
                hintText: _registerMode ? '请输入至少 8 位密码' : '请输入登录密码',
                prefixIcon: const Icon(
                  Icons.lock_outline_rounded,
                  size: AppMetrics.iconMd,
                ),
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
            AppAnimatedSize(
              child: _registerMode
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: AppMetrics.spaceMd),
                        TextField(
                          key: const Key('cloud-auth-confirm-password'),
                          controller: _confirmPasswordController,
                          enabled: !busy,
                          obscureText: _obscureConfirmPassword,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => _clearErrorOnEdit(),
                          decoration: InputDecoration(
                            labelText: '确认密码',
                            hintText: '请再次输入密码',
                            prefixIcon: const Icon(
                              Icons.verified_user_outlined,
                              size: AppMetrics.iconMd,
                            ),
                            suffixIcon: IconButton(
                              tooltip: _obscureConfirmPassword ? '显示密码' : '隐藏密码',
                              onPressed: () => setState(
                                () => _obscureConfirmPassword =
                                    !_obscureConfirmPassword,
                              ),
                              icon: Icon(
                                _obscureConfirmPassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppMetrics.spaceMd),
                        TextField(
                          key: const Key('cloud-auth-nickname'),
                          controller: _nicknameController,
                          enabled: !busy,
                          maxLength: 64,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => unawaited(_submitAuth()),
                          decoration: const InputDecoration(
                            labelText: '昵称（选填）',
                            hintText: '用于多端展示，不填将默认使用邮箱前缀',
                            prefixIcon: Icon(
                              Icons.badge_outlined,
                              size: AppMetrics.iconMd,
                            ),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            if (_formError != null) ...[
              const SizedBox(height: AppMetrics.spaceMd),
              _InlineErrorBanner(message: _formError!),
            ],
            const SizedBox(height: AppMetrics.spaceXl),
            FilledButton(
              key: const Key('cloud-auth-submit'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(
                  AppMetrics.touchTargetMin,
                  AppMetrics.actionMinHeight,
                ),
              ),
              onPressed: busy ? null : _submitAuth,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy) ...[
                    SizedBox(
                      width: AppMetrics.iconSm,
                      height: AppMetrics.iconSm,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onDisabled,
                      ),
                    ),
                    const SizedBox(width: AppMetrics.spaceSm),
                  ],
                  Text(
                    busy
                        ? (_registerMode ? '正在注册…' : '正在登录…')
                        : (_registerMode ? '注册并登录' : '登录'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppMetrics.spaceXs,
              children: [
                Text(
                  _registerMode ? '已有 MissionBook 账号？' : '还没有账号？',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _switchAuthMode(!_registerMode),
                  child: Text(_registerMode ? '直接登录' : '立即注册'),
                ),
              ],
            ),
          ],
        ),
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
    final sync = widget.snapshotSync;
    final bindingMismatch =
        sync != null &&
        _syncBinding != null &&
        (_syncBinding!.account != user.id ||
            _syncBinding!.server != sync.serverUrl);

    return [
      _buildAccountHeroCard(context, user, currentDevice, busy),
      if (bindingMismatch) ...[
        const SizedBox(height: AppMetrics.spaceMd),
        _buildBindingConflictCard(context, busy),
      ],
      const SizedBox(height: AppMetrics.sectionGap),
      AppSettingsGrid(
        children: [
          AppSettingsSection(
            title: '账号信息',
            padding: EdgeInsets.zero,
            child: AppSettingsCardColumn(
              children: [
                AppSettingsRow(
                  icon: Icons.alternate_email_rounded,
                  title: '登录邮箱',
                  value: user.email,
                  wrapValue: true,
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
          if (currentDevice != null)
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
                    help: '允许本机按同步中心的设置同步数据；新设备默认关闭',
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
                  if (sync != null) ...[
                    AppSettingsRow(
                      key: const Key('cloud-run-sync-row'),
                      icon: Icons.cloud_sync_outlined,
                      title: '打开同步中心',
                      value: sync.preferences.scope.summaryLabel,
                      help: '手动同步、按域细分范围、处理冲突与还原同步前快照',
                      enabled: !busy,
                      onTap: _openSyncCenter,
                    ),
                    if (widget.dataManagement != null)
                      AppSettingsRow(
                        key: const Key('cloud-data-management-row'),
                        icon: Icons.storage_rounded,
                        title: '数据管理与清理',
                        help: '查看占用，按类别或统一清空本机、云端与双端数据',
                        enabled: !busy,
                        onTap: _openDataManagement,
                      ),
                    AppSettingsRow(
                      key: const Key('cloud-reset-sync-binding'),
                      icon: Icons.link_off_rounded,
                      title: '解除本机同步绑定',
                      help: '解除与旧同步账号的绑定并清空本地同步基线',
                      enabled: !busy,
                      onTap: _unbindSync,
                    ),
                  ],
                ],
              ),
            ),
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
                            key: ValueKey(
                              'cloud-device-sync-${device.deviceId}',
                            ),
                            onPressed: busy
                                ? null
                                : () =>
                                      _toggleSync(device, !device.syncEnabled),
                            child: Text(device.syncEnabled ? '关同步' : '开同步'),
                          ),
                        if (!device.currentDevice && device.hasActiveSession)
                          TextButton(
                            key: ValueKey(
                              'cloud-device-revoke-${device.deviceId}',
                            ),
                            onPressed: busy
                                ? null
                                : () => _revokeDevice(device),
                            child: const Text('下线'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          AppSettingsSection(
            title: '会话与隐私',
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
                AppSettingsRow(
                  icon: Icons.privacy_tip_outlined,
                  title: '隐私与同步说明',
                  help: '了解本地存储、分域同步与密钥安全约定',
                  onTap: _openPrivacyPolicy,
                ),
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildAccountHeroCard(
    BuildContext context,
    CloudUserProfile user,
    CloudDevice? currentDevice,
    bool busy,
  ) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final syncEnabled = currentDevice?.syncEnabled ?? false;
    final avatarText = user.displayName.isEmpty
        ? 'M'
        : user.displayName.characters.first.toUpperCase();

    return AppSectionCard(
      paperBackground: true,
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: AppMetrics.spaceXl,
                backgroundColor: colors.primarySoft,
                foregroundColor: colors.primary,
                child: Text(avatarText, style: text.titleLarge?.copyWith(color: colors.primary)),
              ),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(user.displayName, style: text.titleLarge),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      currentDevice != null
                          ? '当前设备：${currentDevice.deviceName}（${currentDevice.platformLabel}）'
                          : 'MissionBook 云端账号',
                      style: text.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              _StatusChip(
                icon: syncEnabled
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
                label: syncEnabled ? '本机已授权同步' : '仅本机使用',
                highlighted: syncEnabled,
              ),
              if (currentDevice != null)
                _StatusChip(
                  icon: _platformIcon(currentDevice.platform),
                  label: currentDevice.deviceName,
                  highlighted: false,
                ),
            ],
          ),
          if (currentDevice != null && !syncEnabled) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceMuted,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '下一步：按需开启本机云端同步',
                      style: text.titleSmall,
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      '当前设备默认未开启同步，数据仅保存在本机。开启授权后可在同步中心细分选择要同步的业务域。',
                      style: text.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    FilledButton.tonalIcon(
                      key: const Key('cloud-hero-enable-sync'),
                      onPressed: busy
                          ? null
                          : () => _toggleSync(currentDevice, true),
                      icon: const Icon(Icons.cloud_done_outlined),
                      label: const Text('开启本机同步授权'),
                    ),
                  ],
                ),
              ),
            ),
          ] else if (syncEnabled &&
              (widget.snapshotSync != null || widget.dataManagement != null)) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceSm,
              children: [
                if (widget.snapshotSync != null)
                  FilledButton.tonalIcon(
                    key: const Key('cloud-hero-sync-center'),
                    onPressed: busy ? null : _openSyncCenter,
                    icon: const Icon(Icons.cloud_sync_outlined),
                    label: const Text('进入同步中心'),
                  ),
                if (widget.dataManagement != null)
                  OutlinedButton.icon(
                    key: const Key('cloud-hero-data-management'),
                    onPressed: busy ? null : _openDataManagement,
                    icon: const Icon(Icons.storage_rounded),
                    label: const Text('数据管理'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBindingConflictCard(BuildContext context, bool busy) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.warningSoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: AppMetrics.iconMd,
                  color: colors.warning,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text('本机工作区仍绑定在另一同步账号', style: text.titleSmall),
                ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              '为防止跨账号误合并，发起同步前需先解除旧同步绑定（仅清除本地同步基线，本机任务与记录不会删除）。',
              style: text.bodySmall?.copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            FilledButton.tonalIcon(
              onPressed: busy ? null : _unbindSync,
              icon: const Icon(Icons.link_off_rounded),
              label: const Text('解除旧账号绑定'),
            ),
          ],
        ),
      ),
    );
  }

  IconData _platformIcon(String platform) => switch (platform) {
    'android' => Icons.phone_android_rounded,
    'ios' => Icons.phone_iphone_rounded,
    'windows' || 'macos' || 'linux' => Icons.laptop_rounded,
    'web' => Icons.public_rounded,
    _ => Icons.devices_other_rounded,
  };
}

class _PromiseItem extends StatelessWidget {
  const _PromiseItem({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: AppMetrics.space3Xl,
          height: AppMetrics.space3Xl,
          decoration: BoxDecoration(
            color: colors.primarySoft,
            borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
          ),
          child: Icon(icon, size: AppMetrics.iconSm, color: colors.primary),
        ),
        const SizedBox(width: AppMetrics.spaceMd),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleSmall),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                description,
                style: text.bodySmall?.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.label,
    required this.highlighted,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlighted ? colors.primarySoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceMd,
          vertical: AppMetrics.spaceXs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: AppMetrics.iconXs,
              color: highlighted ? colors.primary : colors.textSecondary,
            ),
            const SizedBox(width: AppMetrics.spaceXs),
            Text(
              label,
              style: text.bodySmall?.copyWith(
                color: highlighted ? colors.primary : colors.textSecondary,
                fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.errorSoft,
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppMetrics.spaceMd,
            vertical: AppMetrics.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: AppMetrics.iconSm,
                color: colors.error,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(
                child: Text(
                  message,
                  style: text.bodySmall?.copyWith(color: colors.error),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_save()),
                decoration: const InputDecoration(
                  labelText: '昵称（留空则清除）',
                  prefixIcon: Icon(
                    Icons.badge_outlined,
                    size: AppMetrics.iconMd,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                _InlineErrorBanner(message: _error!),
              ],
              const SizedBox(height: AppMetrics.spaceLg),
              FilledButton(
                key: const Key('cloud-nickname-save'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(
                    AppMetrics.touchTargetMin,
                    AppMetrics.actionMinHeight,
                  ),
                ),
                onPressed: busy ? null : _save,
                child: Text(busy ? '正在保存…' : '保存'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
