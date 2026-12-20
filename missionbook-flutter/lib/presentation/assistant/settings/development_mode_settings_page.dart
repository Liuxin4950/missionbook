import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/development_compatibility.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_runtime.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';

import '../workbench/development_workbench_page.dart';

/// 开发模式环境设置：安装、启动、停止与权限。工作区仍在开发会话左侧管理。
class DevelopmentModeSettingsPage extends StatefulWidget {
  const DevelopmentModeSettingsPage({super.key, required this.controller});

  /// 应用组合根的共享控制器；设置页只读取状态和发起动作，不拥有运行时。
  final DevelopmentModeController controller;

  @override
  State<DevelopmentModeSettingsPage> createState() =>
      _DevelopmentModeSettingsPageState();
}

class _DevelopmentModeSettingsPageState
    extends State<DevelopmentModeSettingsPage> {
  DevelopmentModeController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.initialize());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '开发模式',
      maxContentWidth: AppLayout.settingsMaxWidth,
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
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) {
              if (!_controller.supported) {
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Padding(
                      padding: EdgeInsets.all(
                        AppLayout.horizontalPadding(context),
                      ),
                      child: AppSectionCard(
                        padding: const EdgeInsets.all(AppMetrics.spaceLg),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.devices_other_rounded,
                              size: AppMetrics.iconXl,
                              color: context.appColors.textSecondary,
                            ),
                            const SizedBox(height: AppMetrics.spaceMd),
                            Text(
                              '当前平台不支持本机开发环境',
                              style: Theme.of(context).textTheme.titleMedium,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: AppMetrics.spaceSm),
                            Text(
                              '开发模式目前支持 Android、Windows 与 Linux 桌面端。',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: context.appColors.textSecondary,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  AppLayout.horizontalPadding(context),
                  AppMetrics.spaceLg,
                  AppLayout.horizontalPadding(context),
                  AppMetrics.spaceXl,
                ),
                children: [
                  AppSettingsGrid(
                    minColumnWidth: 420,
                    children: [
                      if (_controller.supportsBackendSelection)
                        AppSettingsSection(
                          title: '运行方式',
                          padding: EdgeInsets.zero,
                          child: _runtimeCard(context),
                        ),
                      AppSettingsSection(
                        title: '本机环境',
                        padding: EdgeInsets.zero,
                        child: _environmentCard(context),
                      ),
                      if (_controller.bridge case final bridge?)
                        AppSettingsSection(
                          title: 'MissionBook 互通',
                          padding: EdgeInsets.zero,
                          child: ListenableBuilder(
                            listenable: bridge,
                            builder: (context, _) {
                              final enabled = _controller.bridgeEnabled;
                              final configurable =
                                  !_controller.runtimeStatus.running &&
                                  !_controller.environmentBusy &&
                                  !bridge.active;
                              return Column(
                                children: [
                                  AppSettingsRow(
                                    icon: Icons.cable_rounded,
                                    title: '允许本机 DSH 使用日程工具',
                                    value: bridge.connected
                                        ? '已连接'
                                        : bridge.active
                                        ? '等待发现'
                                        : null,
                                    help: bridge.connected
                                        ? '已连接 · 本次环境内各会话共享授权，关闭立即撤销。'
                                        : bridge.active
                                        ? '等待 DSH 发现工具'
                                        : _controller.runtimeStatus.running
                                        ? '请先停止环境，再启用互通并重新启动。'
                                        : '仅本次启动生效。可读任务名称、时间和时长，导入固定日程需在应用内确认。',
                                    enabled: enabled || configurable,
                                    trailing: Switch(
                                      value: enabled,
                                      onChanged: enabled || configurable
                                          ? (v) => unawaited(
                                              _controller.setBridgeEnabled(v),
                                            )
                                          : null,
                                    ),
                                    onTap: enabled || configurable
                                        ? () => unawaited(
                                            _controller.setBridgeEnabled(
                                              !enabled,
                                            ),
                                          )
                                        : null,
                                  ),
                                  if (enabled &&
                                      bridge.createBusiness != null) ...[
                                    appSettingsRowDivider,
                                    AppSettingsRow(
                                      icon: Icons.hub_outlined,
                                      title: '同时开放全部规划业务工具',
                                      help:
                                          '允许所有本机 DSH 会话查询任务、目标、记录、材料、记忆和应用使用情况，使用联网检索与图片分析。数据可能发送至所用模型及搜索服务。写入需逐次确认。',
                                      enabled: configurable,
                                      trailing: Switch(
                                        value: _controller.fullBridgeAccess,
                                        onChanged: configurable
                                            ? _controller.setFullBridgeAccess
                                            : null,
                                      ),
                                      onTap: configurable
                                          ? () =>
                                                _controller.setFullBridgeAccess(
                                                  !_controller.fullBridgeAccess,
                                                )
                                          : null,
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      AppSettingsSection(
                        title: '界面与模型同步',
                        padding: EdgeInsets.zero,
                        child: _modelAndViewCard(context),
                      ),
                      AppSettingsSection(
                        title: '工作区与工作台',
                        padding: EdgeInsets.zero,
                        child: _workspaceAndWorkbenchCard(context),
                      ),
                      AppSettingsSection(
                        title: '环境版本与工具链',
                        padding: EdgeInsets.zero,
                        child: _versionCard(context),
                      ),
                      AppSettingsSection(
                        title: '开发权限',
                        padding: EdgeInsets.zero,
                        child: _permissionCard(context),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _runtimeCard(BuildContext context) {
    final root = _controller.rootStatus;
    final probing = _controller.probingRoot;
    final busy =
        _controller.installing ||
        _controller.starting ||
        _controller.connecting ||
        _controller.activating;
    final chrootReady = root.checked && root.available;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          icon: Icons.terminal_rounded,
          title: DevelopmentBackend.proot.label,
          help: DevelopmentBackend.proot.description,
          trailing: _controller.backend == DevelopmentBackend.proot
              ? Icon(
                  Icons.check_circle_rounded,
                  color: context.appColors.primary,
                )
              : null,
          onTap: (busy || _controller.backend == DevelopmentBackend.proot)
              ? null
              : () => unawaited(
                  _controller.selectBackend(DevelopmentBackend.proot),
                ),
        ),
        appSettingsRowDivider,
        AppSettingsRow(
          icon: Icons.admin_panel_settings_rounded,
          title: DevelopmentBackend.chroot.label,
          value: probing
              ? '授权中…'
              : root.checked && root.available
              ? (_rootManagerName(root).isEmpty ? '可用' : _rootManagerName(root))
              : null,
          help: _chrootSubtitle(root, probing),
          trailing: probing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : _controller.backend == DevelopmentBackend.chroot
              ? Icon(
                  Icons.check_circle_rounded,
                  color: context.appColors.primary,
                )
              : chrootReady
              ? null
              : Icon(
                  root.checked
                      ? Icons.refresh_rounded
                      : Icons.lock_outline_rounded,
                  color: context.appColors.textSecondary,
                ),
          enabled: !busy,
          // chroot 行始终可点：点击即自动探测 Root 并拉起授权弹窗；
          // 失败后再次点击就是重试，不把用户困在“找不到入口”的状态。
          onTap: (!busy && _controller.backend != DevelopmentBackend.chroot)
              ? () => unawaited(
                  _controller.selectBackend(DevelopmentBackend.chroot),
                )
              : null,
        ),
        appSettingsRowDivider,
        Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    !root.checked
                        ? Icons.help_outline_rounded
                        : root.available
                        ? Icons.check_circle_outline_rounded
                        : Icons.error_outline_rounded,
                    size: AppMetrics.iconSm,
                    color: !root.checked
                        ? context.appColors.textSecondary
                        : root.available
                        ? context.appColors.primary
                        : context.appColors.error,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(child: Text(_rootStatusText(root))),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _controller.probingRoot
                      ? null
                      : () => unawaited(_controller.probeRoot()),
                  icon: const Icon(Icons.security_rounded),
                  label: Text(
                    _controller.probingRoot ? '正在检测 Root…' : '检测 Root 权限',
                  ),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Text(
                'PRoot 无需 Root；chroot 切换前停止当前环境，失败保留数据。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
              if (_controller.error != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  _controller.error!,
                  style: TextStyle(color: context.appColors.error),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _workspaceAndWorkbenchCard(BuildContext context) {
    final workspaces = _controller.workspaces;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          key: const Key('development-settings-workbench'),
          icon: Icons.dashboard_customize_outlined,
          title: '插件与技能工作台',
          help: _controller.connected ? '管理 DSH 插件与技能' : '连接后可查看插件与技能',
          onTap: () => unawaited(_openWorkbench(context)),
        ),
        appSettingsRowDivider,
        if (workspaces.isEmpty)
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Text(
              '连接后在聊天页左侧选择或新建项目目录。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          )
        else
          for (var index = 0; index < workspaces.length; index++) ...[
            if (index > 0) appSettingsRowDivider,
            AppSettingsRow(
              icon: Icons.folder_outlined,
              title: workspaces[index].title,
              help: workspaces[index].path,
            ),
          ],
      ],
    );
  }

  Future<void> _openWorkbench(BuildContext context) => openDetailPane<void>(
    context,
    label: '开发工作台',
    builder: (_) => DevelopmentWorkbenchPage(controller: _controller),
  );

  Widget _versionCard(BuildContext context) {
    final compatibility = _controller.compatibility;
    final status = _controller.runtimeStatus;
    final warning = status.runtimeWarning;
    final toolchainSummary = [
      for (final (key, name) in const [
        ('git', 'Git'),
        ('python', 'Python'),
        ('pnpm', 'pnpm'),
      ])
        if (status.toolchain[key] case final version? when version.isNotEmpty)
          '$name $version',
      for (final entry in status.toolchain.entries)
        if (!const {'node', 'git', 'python', 'pnpm'}.contains(entry.key) &&
            entry.value.trim().isNotEmpty)
          '${entry.key} ${entry.value}',
    ];
    return Column(
      children: [
        for (final (icon, title, version) in [
          (Icons.memory_rounded, '运行环境', status.runtimeVersion),
          (Icons.hub_rounded, 'DSH', status.dshVersion),
          (Icons.data_object_rounded, 'Node', status.nodeVersion),
          (
            Icons.build_circle_outlined,
            '基础工具链',
            toolchainSummary.isEmpty
                ? '未检测到 Git / Python'
                : toolchainSummary.join(' · '),
          ),
          if (_controller.supportsBackendSelection) ...[
            (Icons.dns_rounded, 'Ubuntu', status.ubuntuVersion),
            (Icons.cable_rounded, '桥接版本', status.bridgeVersion),
          ],
          (Icons.developer_board_rounded, '架构', status.abi),
        ]) ...[
          AppSettingsRow(
            icon: icon,
            title: title,
            value: version == null || version.trim().isEmpty
                ? '未读取'
                : version,
          ),
          appSettingsRowDivider,
        ],
        AppSettingsRow(
          icon: compatibility == DevelopmentCompatibilityState.verified
              ? Icons.verified_outlined
              : Icons.info_outline_rounded,
          title: '兼容性',
          value: compatibility.label,
          trailing: Icon(
            compatibility == DevelopmentCompatibilityState.verified
                ? Icons.check_circle_outline_rounded
                : Icons.warning_amber_rounded,
            color: compatibility == DevelopmentCompatibilityState.verified
                ? context.appColors.primary
                : context.appColors.warning,
          ),
        ),
        if (warning != null && warning.trim().isNotEmpty) ...[
          appSettingsRowDivider,
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: AppMetrics.iconSm,
                  color: context.appColors.warning,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    warning,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        appSettingsRowDivider,
        AppSettingsRow(
          icon: Icons.copy_all_rounded,
          title: '复制诊断信息',
          help: '复制版本、工具链与错误码（已脱敏）',
          onTap: () => unawaited(_copyDiagnostics(context)),
        ),
      ],
    );
  }

  Widget _environmentCard(BuildContext context) {
    final progress = _controller.progress;
    final status = _controller.runtimeStatus;
    final installed = status.installed;
    final corrupt = status.corrupt;
    final running = status.running;
    final busy = _controller.environmentBusy;
    final update = _controller.update;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          icon: Icons.memory_rounded,
          title: _controller.isNativeDesktop ? '本机 DSH 运行环境' : '本机 Linux 运行环境',
          value: corrupt
              ? '需重装'
              : installed
              ? [
                  '已安装',
                  if (status.runtimeVersion case final version?
                      when version.isNotEmpty)
                    version,
                ].join(' · ')
              : '未安装',
          help: corrupt
              ? '环境不完整，需要重新安装'
              : installed
              ? [
                  '已安装',
                  if (status.runtimeVersion case final version?
                      when version.isNotEmpty)
                    version,
                  if (status.abi.isNotEmpty) status.abi,
                ].join(' · ')
              : _controller.isNativeDesktop
              ? '未安装 · 需本机 Node.js，自动安装 @deepseek-ai/dsh'
              : '未安装 · 约 233 MiB',
        ),
        appSettingsRowDivider,
        AppSettingsRow(
          icon: _controller.connected
              ? Icons.link_rounded
              : Icons.link_off_rounded,
          title: _controller.connected
              ? 'DSH 已连接'
              : running
              ? 'DSH 进程已启动'
              : 'DSH 未启动',
          help: _controller.connected ? '共享本机 DSH 服务' : '启动后由聊天页连接',
        ),
        if (update != null) ...[
          appSettingsRowDivider,
          AppSettingsRow(
            icon: Icons.system_update_alt_rounded,
            title: update.updateAvailable ? '有可用运行环境更新' : '运行环境已是最新',
            value: update.remoteVersion ?? update.installedVersion,
            help: [
              if (update.installedVersion != null)
                '当前 ${update.installedVersion}',
              if (update.remoteVersion != null) '远端 ${update.remoteVersion}',
            ].join(' · '),
          ),
        ],
        if (_controller.installing) ...[
          appSettingsRowDivider,
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  value:
                      _controller.isNativeDesktop ||
                          progress == null ||
                          progress.total <= 0 ||
                          progress.received <= 0
                      ? null
                      : (progress.received / progress.total).clamp(0.0, 1.0),
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  _controller.isNativeDesktop
                      ? (progress == null || progress.phase == 'preparing'
                            ? '正在检查本机 Node.js 与 npm…'
                            : progress.phase == 'installed'
                            ? '安装完成，正在启动…'
                            : '正在通过 npm 安装 @deepseek-ai/dsh…')
                      : (progress == null || progress.phase == 'preparing'
                            ? '正在获取运行环境清单…'
                            : progress.extracting
                            ? '下载完成，正在解压安装…'
                            : '已下载 ${(progress.received / 1048576).toStringAsFixed(0)} / ${(progress.total / 1048576).toStringAsFixed(0)} MiB'),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _controller.cancelling
                        ? null
                        : () => unawaited(_controller.cancelInstall()),
                    icon: const Icon(Icons.close_rounded),
                    label: Text(_controller.cancelling ? '正在取消' : '取消安装'),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_controller.error != null) ...[
          appSettingsRowDivider,
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Text(
              _controller.error!,
              style: TextStyle(color: context.appColors.error),
            ),
          ),
        ],
        appSettingsRowDivider,
        Padding(
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          child: Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              if (!installed || corrupt)
                FilledButton.icon(
                  onPressed: busy
                      ? null
                      : () => unawaited(_controller.install(connect: false)),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(
                    corrupt
                        ? '重新安装'
                        : _controller.installing
                        ? '安装中'
                        : '下载并安装',
                  ),
                )
              else ...[
                if (!running)
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.startRuntimeOnly()),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(_controller.starting ? '启动中' : '启动环境'),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.stopEnvironment()),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('停止环境'),
                  ),
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.restart()),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重启'),
                  ),
                ],
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : () => unawaited(_controller.checkUpdate()),
                  icon: const Icon(Icons.system_update_alt_rounded),
                  label: Text(_controller.checkingUpdate ? '检查中' : '检查更新'),
                ),
                if (update?.updateAvailable == true)
                  FilledButton.tonalIcon(
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.upgrade()),
                    icon: const Icon(Icons.upgrade_rounded),
                    label: const Text('升级环境'),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _permissionCard(BuildContext context) {
    final options = _controller.permissionOptions;
    final selected = options
        .where((option) => option.value == _controller.permissionPreset)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (options.length > 1)
            AppDropdownFormField<String>(
              key: ValueKey(
                'development-settings-permission-${_controller.permissionPreset}',
              ),
              initialValue:
                  options.any(
                    (option) => option.value == _controller.permissionPreset,
                  )
                  ? _controller.permissionPreset
                  : options.first.value,
              decoration: const InputDecoration(
                labelText: '开发会话默认权限',
                isDense: true,
              ),
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option.value,
                    child: Text(
                      developmentPermissionLabel(option.value, option.name),
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  unawaited(_controller.setPermissionPreset(value));
                }
              },
            )
          else
            Text(
              _controller.permissionPreset.isEmpty
                  ? '启动并连接开发会话后读取 DSH 的权限列表。'
                  : '已保存权限：${developmentPermissionLabel(_controller.permissionPreset)}',
            ),
          if (selected?.description?.trim().isNotEmpty == true) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(selected!.description!),
          ],
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            _controller.isNativeDesktop
                ? '完全访问会跳过逐次审批，请谨慎开启。'
                : 'PRoot 不是文件系统沙箱；完全访问会跳过逐次审批。',
          ),
        ],
      ),
    );
  }

  Widget _modelAndViewCard(BuildContext context) {
    final syncEnabled = _controller.syncModelsToDsh;
    final viewMode = _controller.viewMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          key: const Key('development-sync-models-row'),
          icon: Icons.sync_rounded,
          title: '自动同步助手模型到 DSH',
          help: syncEnabled ? '同步助手模型与密钥到 DSH' : '关闭后由 DSH 独立管理模型',
          trailing: Switch.adaptive(
            key: const Key('development-sync-models-switch'),
            value: syncEnabled,
            onChanged: (value) =>
                unawaited(_controller.setSyncModelsToDsh(value)),
          ),
          onTap: () => unawaited(_controller.setSyncModelsToDsh(!syncEnabled)),
        ),
        appSettingsRowDivider,
        AppSettingsRow(
          key: const Key('development-view-mode-native'),
          icon: Icons.view_compact_alt_outlined,
          title: DevelopmentViewMode.native.label,
          help: DevelopmentViewMode.native.description,
          trailing: viewMode == DevelopmentViewMode.native
              ? Icon(
                  Icons.check_circle_rounded,
                  color: context.appColors.primary,
                )
              : null,
          onTap: viewMode == DevelopmentViewMode.native
              ? null
              : () => unawaited(
                  _controller.setViewMode(DevelopmentViewMode.native),
                ),
        ),
        appSettingsRowDivider,
        AppSettingsRow(
          key: const Key('development-view-mode-web'),
          icon: Icons.web_asset_rounded,
          title: DevelopmentViewMode.web.label,
          help: _controller.supportsEmbeddedWebView
              ? DevelopmentViewMode.web.description
              : '${DevelopmentViewMode.web.description}（当前平台将通过系统浏览器打开）',
          trailing: viewMode == DevelopmentViewMode.web
              ? Icon(
                  Icons.check_circle_rounded,
                  color: context.appColors.primary,
                )
              : null,
          onTap: viewMode == DevelopmentViewMode.web
              ? null
              : () =>
                    unawaited(_controller.setViewMode(DevelopmentViewMode.web)),
        ),
      ],
    );
  }

  String _chrootSubtitle(DevelopmentRootStatus root, bool probing) {
    if (probing) {
      return '正在请求 Root 授权，请在 KernelSU / Magisk 弹窗中允许…';
    }
    if (root.checked && root.available) {
      final manager = _rootManagerName(root);
      return manager.isEmpty
          ? DevelopmentBackend.chroot.description
          : '${DevelopmentBackend.chroot.description} · $manager';
    }
    if (root.checked) {
      return '${_rootUnavailableText(root)}，轻点重新授权。';
    }
    return '轻点请求 Root 授权';
  }

  /// `generic` 不是真实管理器名，副标题里不展示。
  String _rootManagerName(DevelopmentRootStatus root) {
    final manager = root.manager.trim();
    return manager.isEmpty || manager.toLowerCase() == 'generic' ? '' : manager;
  }

  String _rootStatusText(DevelopmentRootStatus root) {
    if (!root.checked) return 'Root 状态：未检测';
    if (root.available) {
      final manager =
          root.manager.isEmpty || root.manager.toLowerCase() == 'generic'
          ? '通用 Root'
          : root.manager;
      final suPath = root.suPath?.trim();
      return 'Root 状态：可用 · $manager'
          '${suPath == null || suPath.isEmpty ? '' : ' · $suPath'}';
    }
    return 'Root 状态：${_rootUnavailableText(root)}';
  }

  String _rootUnavailableText(DevelopmentRootStatus root) =>
      switch (root.reasonCode) {
        'root_timeout' => '等待 Root 授权超时',
        'root_unavailable' => '未检测到可用的 su',
        'root_probe_failed' => 'Root 检测失败，请重试',
        'root_denied' => 'Root 授权被拒绝',
        'chroot_unavailable' => '系统缺少 chroot/mount/umount',
        _ => '当前设备没有可用的 Root',
      };

  Future<void> _copyDiagnostics(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: _controller.diagnosticsText));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制脱敏诊断信息')));
  }
}
