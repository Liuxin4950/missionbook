import '../../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../application/assistant/development_compatibility.dart';
import '../../../application/assistant/development_mode_controller.dart';
import '../../../application/assistant/development_runtime.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';

import '../shared/development_install_progress.dart';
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
            maxWidth: pageContentMaxWidth(context, AppLayout.settingsMaxWidth),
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
                      AppSettingsSection(
                        title: '版本速览',
                        padding: EdgeInsets.zero,
                        child: _versionCard(context),
                      ),
                      if (_controller.bridge case final bridge?)
                        AppSettingsSection(
                          title: 'MissionBook 互通',
                          padding: EdgeInsets.zero,
                          child: ListenableBuilder(
                            listenable: bridge,
                            builder: (context, _) => _bridgeCard(context),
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

  Future<void> _toggleBridge(bool enable) async {
    final controller = _controller;
    if (!enable || !controller.runtimeStatus.running) {
      await controller.setBridgeEnabled(enable);
      return;
    }
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '重启环境并开启日程互通？',
      message: '重启会断开本机 DSH 会话并中断运行中的任务。本次启动的所有会话均可读取任务名称、时间和时长，导入日程仍需确认。',
      confirmText: '重启并开启',
    );
    if (mounted && confirmed && identical(controller, _controller)) {
      await controller.restartWithScheduleBridge();
    }
  }

  Widget _bridgeCard(BuildContext context) {
    final bridge = _controller.bridge!;
    final enabled = _controller.bridgeEnabled;
    final running = _controller.runtimeStatus.running;
    final busy = _controller.environmentBusy || _controller.activating;
    final task = _controller.isRunning || _controller.sending;
    final canToggle = enabled || !(busy || task || bridge.active);
    final configurable = !running && !busy && !bridge.active;
    final hint = enabled
        ? bridge.connected
              ? '已连接，关闭开关可立即撤销授权。'
              : bridge.active
              ? '等待 DSH 连接日程工具。'
              : '下次启动环境时生效，仅限本次启动。'
        : busy
        ? '环境正在处理中，完成后可开启互通。'
        : task
        ? '开发任务运行中，结束后可开启互通。'
        : bridge.active
        ? '正在关闭互通，请稍候。'
        : running
        ? 'DSH 正在运行，开启互通需要重启环境。'
        : '下次启动后，所有本机 DSH 会话均可读取任务名称、时间和时长。导入日程需确认。';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow.toggle(
          icon: Icons.cable_rounded,
          title: '允许本机 DSH 使用日程工具',
          wrapValue: true,
          switchKey: const Key('development-schedule-bridge'),
          checked: enabled,
          onChanged: canToggle
              ? (value) => unawaited(_toggleBridge(value))
              : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceMd,
            0,
            AppMetrics.spaceMd,
            AppMetrics.spaceMd,
          ),
          child: Text(
            hint,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
        if (enabled && bridge.createBusiness != null) ...[
          appSettingsRowDivider,
          AppSettingsRow(
            icon: Icons.hub_outlined,
            title: '同时开放全部规划业务工具',
            help:
                '允许所有本机 DSH 会话查询任务、目标、记录、材料、记忆和应用使用情况，使用联网检索与图片分析。数据可能发送至所用模型及搜索服务。写入需逐次确认。',
            trailing: configurable
                ? Switch(
                    value: _controller.fullBridgeAccess,
                    onChanged: _controller.setFullBridgeAccess,
                  )
                : null,
            value: configurable
                ? null
                : _controller.fullBridgeAccess
                ? '已开启'
                : '未开启',
            wrapValue: true,
            onTap: configurable
                ? () => _controller.setFullBridgeAccess(
                    !_controller.fullBridgeAccess,
                  )
                : null,
          ),
          if (!configurable)
            const Padding(
              padding: EdgeInsets.all(AppMetrics.spaceMd),
              child: Text('如需更改工具范围，请先停止环境，再开启互通并选择工具。'),
            ),
        ],
      ],
    );
  }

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
    final status = _controller.runtimeStatus;
    final style = AppTheme.actionGroupStyle(context);
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final entries = {
      ...status.toolVersions,
      'ubuntu': ?status.ubuntuVersion,
      'bridge': ?status.bridgeVersion,
      if (status.abi.isNotEmpty) 'arch': status.abi,
    }.entries.toList();
    const labels = {
      'node': 'Node.js',
      'dsh': 'DSH',
      'git': 'Git',
      'python': 'Python',
      'rg': 'ripgrep',
      'ssh': 'SSH',
      'ubuntu': 'Ubuntu',
      'bridge': '桥接',
      'arch': '架构',
    };
    return Padding(
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_controller.loading || _controller.refreshingTools)
            const LinearProgressIndicator(semanticsLabel: '正在检测版本'),
          if (!_controller.isNativeDesktop && !status.installed)
            const Text('安装 Linux 环境后可查看工具版本。')
          else ...[
            if (status.isolatedNode || _controller.supportsBackendSelection)
              Padding(
                padding: const EdgeInsets.only(bottom: AppMetrics.spaceMd),
                child: Text(
                  status.isolatedNode
                      ? 'Node.js 和 npm 使用应用独立版本'
                      : '版本来自 Linux 环境包及本机安装记录',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ),
            LayoutBuilder(
              builder: (context, box) {
                const gap = AppMetrics.spaceMd;
                final min = MediaQuery.textScalerOf(context).scale(136);
                final columns = ((box.maxWidth + gap) / (min + gap))
                    .floor()
                    .clamp(1, 3);
                return Wrap(
                  spacing: gap,
                  runSpacing: AppMetrics.spaceLg,
                  children: [
                    for (final entry in entries)
                      SizedBox(
                        key: ValueKey('development-tool-${entry.key}'),
                        width: (box.maxWidth - (columns - 1) * gap) / columns,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              labels[entry.key] ?? entry.key,
                              style: text.labelMedium?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: AppMetrics.spaceXs),
                            Text(
                              entry.value,
                              style: text.titleSmall?.copyWith(
                                color:
                                    entry.key == 'node' &&
                                        status.nodeCompatible == false
                                    ? colors.warning
                                    : colors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          const SizedBox(height: AppMetrics.spaceLg),
          _environmentActions(context, [
            OutlinedButton.icon(
              style: style,
              onPressed: _controller.maintenanceBusy
                  ? null
                  : _controller.refreshTools,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(_controller.refreshingTools ? '检测中' : '重新检测'),
            ),
            OutlinedButton.icon(
              style: style,
              onPressed: () => unawaited(_copyDiagnostics(context)),
              icon: const Icon(Icons.copy_all_rounded),
              label: const Text('复制诊断'),
            ),
          ]),
        ],
      ),
    );
  }

  Future<void> _repairNode() async {
    final controller = _controller;
    if (controller.runtimeStatus.running) {
      final confirmed = await AppConfirmDialog.show(
        context: context,
        title: '升级独立 Node.js？',
        message: '将停止本机 DSH，安装匹配的 Node.js 和 npm，完成后重新启动。互通授权将关闭，系统版本和项目文件不变。',
        confirmText: '升级并重启',
      );
      if (!confirmed || !mounted || controller != _controller) return;
    }
    await controller.repairNode();
    if (!mounted || controller != _controller) return;
    final status = controller.runtimeStatus;
    if (controller.error == null &&
        status.isolatedNode &&
        status.nodeCompatible == true) {
      showAppNotice(context, '已切换到独立 Node.js ${status.nodeVersion}，符合 DSH 要求。');
    }
  }

  Widget _nodeWarning(BuildContext context, String message) {
    final colors = context.appColors;
    final desktop = _controller.isNativeDesktop;
    final windows = _controller.isWindowsNative;
    final repairable = _controller.runtimeStatus.nodeCompatible == false;
    return Container(
      margin: const EdgeInsets.all(AppMetrics.spaceMd),
      padding: const EdgeInsets.all(AppMetrics.spaceMd),
      decoration: BoxDecoration(
        color: colors.warningSoft,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.warning),
          ),
          if (repairable) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Text(
              windows
                  ? '仅升级应用内的 Node.js 和 npm，系统版本不变。'
                  : desktop
                  ? '请在系统中升级 Node.js，然后重新检测并重启环境。'
                  : 'Node.js 随 Linux 环境包更新，可在下方检查环境更新。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (desktop) ...[
              const SizedBox(height: AppMetrics.spaceSm),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: const Key('development-node-repair'),
                  style: AppTheme.actionGroupStyle(context),
                  onPressed:
                      _controller.maintenanceBusy || _controller.hasActiveTask
                      ? null
                      : windows
                      ? _repairNode
                      : () => launchUrl(
                          Uri.https('nodejs.org', '/en/download'),
                          mode: LaunchMode.externalApplication,
                        ),
                  icon: const Icon(Icons.upgrade_rounded),
                  label: Text(windows ? '升级 Node.js' : '获取 Node.js'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _environmentCard(BuildContext context) {
    final actionStyle = AppTheme.actionGroupStyle(context);
    final status = _controller.runtimeStatus;
    final desktop = _controller.isNativeDesktop;
    final installing = _controller.installing;
    final installed = status.installed && !status.corrupt;
    final update = _controller.update;
    final busy = _controller.maintenanceBusy;
    final active = _controller.hasActiveTask;
    final compatibility = _controller.compatibility;
    final available = update?.updateAvailable == true;
    final target = installing
        ? _controller.installTarget
        : update?.remoteVersion;
    final state = installing
        ? (_controller.repairingNode || _controller.installTarget != null
              ? '升级中'
              : '安装中')
        : status.corrupt
        ? '需重装'
        : !installed
        ? '未安装'
        : _controller.connecting
        ? '连接中'
        : _controller.starting
        ? '启动中'
        : _controller.connected
        ? '已连接'
        : status.running
        ? '运行中'
        : '已安装 · 未启动';
    return AppSettingsCardColumn(
      children: [
        AppSettingsRow(
          icon: Icons.memory_rounded,
          title: desktop ? '本机 DSH 运行环境' : '本机 Linux 运行环境',
          value: state,
          wrapValue: true,
        ),
        if (installed && !installing) ...[
          AppSettingsRow(
            icon: Icons.hub_rounded,
            title: 'DSH 适配',
            value: compatibility.label,
            help: compatibility.description,
            wrapValue: true,
          ),
          if (compatibility != DevelopmentCompatibilityState.verified)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceXs,
              ),
              child: Text(
                compatibility.description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
            ),
          if (status.runtimeWarning case final warning?)
            _nodeWarning(context, warning),
          if (active)
            const Padding(
              padding: EdgeInsets.all(AppMetrics.spaceMd),
              child: Text('有开发任务正在进行，任务结束后可重启或升级。'),
            ),
        ],
        if (target != null && (available || installing))
          AppSettingsRow(
            icon: Icons.system_update_alt_rounded,
            title: desktop ? '目标 DSH' : '目标 Linux 环境',
            value: target,
            wrapValue: true,
          ),
        if (update != null && !available)
          AppSettingsRow(
            icon: Icons.check_circle_outline_rounded,
            title: desktop ? 'DSH 已是最新版本' : 'Linux 环境与发布版本一致',
          ),
        if (!desktop && available)
          const Padding(
            padding: EdgeInsets.all(AppMetrics.spaceMd),
            child: Text('升级会替换 Linux 环境，保留 /root 下的项目和会话。请先备份其他目录的文件。'),
          ),
        if (installing)
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: DevelopmentInstallProgress(controller: _controller),
          ),
        if (_controller.error case final error?)
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: Text(
              error,
              style: TextStyle(color: context.appColors.error),
            ),
          ),
        if (!installing)
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            child: _environmentActions(context, [
              if (!installed)
                FilledButton.icon(
                  style: actionStyle,
                  onPressed: busy
                      ? null
                      : () => unawaited(_controller.install(connect: false)),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(status.corrupt ? '重新安装' : '下载并安装'),
                )
              else ...[
                if (available)
                  FilledButton.icon(
                    style: actionStyle,
                    onPressed: busy || active
                        ? null
                        : () => unawaited(_controller.upgrade()),
                    icon: const Icon(Icons.upgrade_rounded),
                    label: Text(desktop ? '升级 DSH' : '升级环境'),
                  ),
                if (!status.running)
                  FilledButton.tonalIcon(
                    style: actionStyle,
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.startRuntimeOnly()),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(_controller.starting ? '启动中' : '启动环境'),
                  )
                else ...[
                  OutlinedButton.icon(
                    style: actionStyle,
                    onPressed: busy
                        ? null
                        : () => unawaited(_controller.stopEnvironment()),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('停止环境'),
                  ),
                  OutlinedButton.icon(
                    style: actionStyle,
                    onPressed: busy || active
                        ? null
                        : () => unawaited(_controller.restart()),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重启环境'),
                  ),
                ],
                OutlinedButton.icon(
                  style: actionStyle,
                  onPressed: busy
                      ? null
                      : () => unawaited(_controller.checkUpdate()),
                  icon: const Icon(Icons.system_update_alt_rounded),
                  label: Text(_controller.checkingUpdate ? '检查中' : '检查更新'),
                ),
              ],
            ]),
          ),
      ],
    );
  }

  Widget _environmentActions(BuildContext context, List<Widget> actions) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = AppMetrics.spaceSm;
        final scaler = MediaQuery.textScalerOf(context);
        final labelSize = Theme.of(context).textTheme.labelMedium!.fontSize!;
        final minWidth =
            AppMetrics.iconMd +
            gap +
            2 * AppMetrics.spaceSm +
            scaler.scale(labelSize) * 4.5;
        final capacity = ((constraints.maxWidth + gap) / (minWidth + gap))
            .floor();
        final columns = capacity >= actions.length
            ? actions.length
            : capacity >= 2
            ? 2
            : 1;
        // 每行共用可用宽度，避免由单个按钮的文字长度和默认内边距决定位置。
        return Column(
          children: [
            for (var start = 0; start < actions.length; start += columns) ...[
              if (start > 0) const SizedBox(height: gap),
              Row(
                spacing: gap,
                children: [
                  for (final action in actions.skip(start).take(columns))
                    Expanded(child: action),
                ],
              ),
            ],
          ],
        );
      },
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
        AppSettingsRow.toggle(
          key: const Key('development-sync-models-row'),
          icon: Icons.sync_rounded,
          title: '自动同步助手模型到 DSH',
          help: syncEnabled ? '同步助手模型与密钥到 DSH' : '关闭后由 DSH 独立管理模型',
          switchKey: const Key('development-sync-models-switch'),
          checked: syncEnabled,
          onChanged: (value) =>
              unawaited(_controller.setSyncModelsToDsh(value)),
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
    showAppNotice(context, '已复制脱敏诊断信息');
  }
}
