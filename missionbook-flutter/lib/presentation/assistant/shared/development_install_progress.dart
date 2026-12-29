import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/development_mode_controller.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';

/// 设置与聊天共用安装状态。只有下载总字节数已知时才显示百分比。
class DevelopmentInstallProgress extends StatelessWidget {
  const DevelopmentInstallProgress({super.key, required this.controller});

  final DevelopmentModeController controller;

  @override
  Widget build(BuildContext context) {
    final progress = controller.progress;
    final phase = progress?.phase;
    final desktop = controller.isNativeDesktop;
    final downloading = phase == 'downloading_node' || phase == 'downloading';
    final total = progress?.total ?? 0;
    final received = progress?.received ?? 0;
    final fraction = downloading && total > 0
        ? (received / total).clamp(0.0, 1.0)
        : null;
    final done = phase == 'installed' || phase == 'verifying' || phase == 'verifying_node';
    final label = controller.cancelling
        ? '正在取消'
        : switch (phase) {
            'resolving_node' => '查询兼容的 Node.js 版本',
            'downloading_node' => '下载独立 Node.js',
            'checking_node' => '校验 Node.js 安装包',
            'verifying_node' => '验证 Node.js、npm 和 DSH',
            'extracting_node' => '解压 Node.js',
            'resolving' => '查询 DSH 版本',
            'installing_npm' => '启动 npm 安装',
            'npm_metadata' => '获取依赖信息',
            'npm_archives' => '下载并安装依赖包',
            'downloading' => '下载 Linux 环境',
            'extracting' => '校验并解压 Linux 环境',
            'verifying' => '验证 DSH 与工具链',
            'installed' =>
              controller.connecting || controller.starting
                  ? '启动并连接 DSH'
                  : '安装完成，刷新环境',
            'preparing' => desktop ? '检查 Node.js 与 npm' : '获取运行环境清单',
            _ => controller.repairingNode ? '准备升级独立 Node.js' : '准备安装环境',
          };
    final theme = Theme.of(context).textTheme;
    final requests = progress?.npmRequests ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceXs,
          children: [
            Text(label, style: theme.titleSmall),
            if (fraction != null)
              Text(
                '${(fraction * 100).floor()}%',
                style: theme.titleSmall?.copyWith(
                  color: context.appColors.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        LinearProgressIndicator(value: fraction, semanticsLabel: label),
        const SizedBox(height: AppMetrics.spaceSm),
        DefaultTextStyle(
          style: theme.bodyMedium!.copyWith(
            color: context.appColors.textSecondary,
          ),
          child: Wrap(
            spacing: AppMetrics.spaceMd,
            runSpacing: AppMetrics.spaceXs,
            children: [
              if (downloading)
                Text(
                  '已下载 ${_mib(received)}${total > 0 ? ' / ${_mib(total)}' : ''} MiB',
                ),
              if (requests > 0) Text('npm 已成功请求 $requests 次'),
              _Elapsed(
                controller: controller,
                showActivity:
                    requests > 0 || downloading || phase == 'installing_npm',
              ),
            ],
          ),
        ),
        if (!done)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('development-cancel-install'),
              onPressed: controller.cancelling
                  ? null
                  : () => unawaited(controller.cancelInstall()),
              icon: const Icon(Icons.close_rounded),
              label: Text(controller.cancelling ? '正在取消' : '取消安装'),
            ),
          ),
      ],
    );
  }

  static String _mib(int bytes) => (bytes / 1048576).toStringAsFixed(1);
}

/// 仅刷新耗时，不让计时器触发整个设置页或会话重建。
class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.controller, required this.showActivity});
  final DevelopmentModeController controller;
  final bool showActivity;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = widget.controller.installElapsed;
    final quiet = widget.controller.installQuietTime.inSeconds;
    final elapsed =
        '已用时 ${time.inMinutes}:${time.inSeconds.remainder(60).toString().padLeft(2, '0')}';
    if (!widget.showActivity) return Text(elapsed);
    final activity = quiet >= 30
        ? '$quiet 秒未收到新进度'
        : quiet < 2
        ? '刚刚更新'
        : '$quiet 秒前更新';
    return Text(
      '$elapsed · $activity',
      style: quiet >= 30
          ? Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.appColors.warning,
            )
          : null,
    );
  }
}
