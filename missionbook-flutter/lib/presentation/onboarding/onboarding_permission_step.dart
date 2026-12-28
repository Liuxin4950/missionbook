import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/settings/device_settings_ports.dart';
import '../../core/theme/app_tokens.dart';
import '../launch/book_landscape.dart';
import '../launch/launch_page.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_chrome.dart';
import 'android_permission_gateway.dart';

enum _PermissionFeature { reminders, floatingAssistant, appAwareness }

class _FeatureOption {
  const _FeatureOption({
    required this.feature,
    required this.icon,
    required this.title,
    required this.description,
  });

  final _PermissionFeature feature;
  final IconData icon;
  final String title;
  final String description;
}

const _featureOptions = [
  _FeatureOption(
    feature: _PermissionFeature.reminders,
    icon: Icons.notifications_none_rounded,
    title: '任务提醒',
    description: '在任务开始和到点时收到通知。',
  ),
  _FeatureOption(
    feature: _PermissionFeature.floatingAssistant,
    icon: Icons.bubble_chart_outlined,
    title: '悬浮助手',
    description: '在其他应用上方快速呼出书祺。',
  ),
  _FeatureOption(
    feature: _PermissionFeature.appAwareness,
    icon: Icons.query_stats_outlined,
    title: '应用感知',
    description: '记录前台应用和停留时间，用于执行监督与时间线。',
  ),
];

class _PermissionCopy {
  const _PermissionCopy(this.title, this.description, this.icon);

  final String title;
  final String description;
  final IconData icon;
}

_PermissionCopy _permissionCopy(AndroidPermissionKind kind) => switch (kind) {
  AndroidPermissionKind.notifications => const _PermissionCopy(
    '允许任务通知',
    '用于显示任务开始、到点和执行状态。',
    Icons.notifications_none_rounded,
  ),
  AndroidPermissionKind.exactAlarms => const _PermissionCopy(
    '让固定任务提醒更准',
    '允许系统按时唤醒提醒，减少延迟。',
    Icons.alarm_outlined,
  ),
  AndroidPermissionKind.overlay => const _PermissionCopy(
    '开启悬浮助手',
    '允许悬浮球显示在其他应用上方，随时打开对话。',
    Icons.bubble_chart_outlined,
  ),
  AndroidPermissionKind.usage => const _PermissionCopy(
    '开启应用感知',
    '记录前台应用和停留时间，用于执行监督。你可以在助手设置里暂停记录或关闭。',
    Icons.query_stats_outlined,
  ),
};

List<AndroidPermissionKind> _permissionsFor(
  Set<_PermissionFeature> selected, {
  required bool windows,
}) => [
  if (selected.contains(_PermissionFeature.reminders)) ...[
    AndroidPermissionKind.notifications,
    if (!windows) AndroidPermissionKind.exactAlarms,
  ],
  if (selected.contains(_PermissionFeature.floatingAssistant))
    AndroidPermissionKind.overlay,
  if (selected.contains(_PermissionFeature.appAwareness))
    AndroidPermissionKind.usage,
];

/// 按用户选择逐项开启功能，返回应用时重新读取平台支持的状态。
class OnboardingPermissionStep extends StatefulWidget {
  const OnboardingPermissionStep({
    super.key,
    required this.gateway,
    required this.onFinish,
    required this.onBack,
    this.onOpenFullSettings,
  });

  final AndroidPermissionGateway gateway;
  final Future<bool> Function() onFinish;
  final Future<void> Function() onBack;
  final VoidCallback? onOpenFullSettings;

  @override
  State<OnboardingPermissionStep> createState() =>
      _OnboardingPermissionStepState();
}

class _OnboardingPermissionStepState extends State<OnboardingPermissionStep>
    with WidgetsBindingObserver {
  final _selected = <_PermissionFeature>{};
  final _skipped = <AndroidPermissionKind>{};
  AndroidPermissionSnapshot? _snapshot;
  List<AndroidPermissionKind> _items = const [];
  var _index = 0;
  var _started = false;
  var _awaitingReturn = false;
  var _leftAppDuringRequest = false;
  var _busy = false;
  var _loading = true;
  bool get _windows => _snapshot?.platform == DevicePlatform.windows;
  bool get _finished => _started && _current == null;
  bool _manualCheck(AndroidPermissionKind kind) =>
      _windows &&
      kind == AndroidPermissionKind.notifications &&
      _snapshot?.notifications == null;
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
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_awaitingReturn) _leftAppDuringRequest = true;
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final requested = _awaitingReturn ? _current : null;
    _awaitingReturn = false;
    _leftAppDuringRequest = false;
    unawaited(_refresh(reportUnready: requested));
    // 部分系统返回前台时权限状态更新有短暂延迟，补读一次避免误报未开启。
    _returnRefresh?.cancel();
    _returnRefresh = Timer(const Duration(milliseconds: 550), () {
      if (mounted) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _returnRefresh?.cancel();
    _readRevision++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  AndroidPermissionKind? get _current =>
      _index < _items.length ? _items[_index] : null;

  Future<void> _refresh({AndroidPermissionKind? reportUnready}) async {
    final revision = ++_readRevision;
    try {
      var snapshot = await widget.gateway.read();
      if (!mounted || revision != _readRevision) return;
      final current = _current;
      // 用户刚在系统设置开启应用感知授权后，自动启用开关避免重复点击。
      if (reportUnready == AndroidPermissionKind.usage &&
          current == AndroidPermissionKind.usage &&
          snapshot.usageGranted == true &&
          (snapshot.usageEnabled != true || snapshot.usagePaused == true)) {
        await widget.gateway.configureUsage(enabled: true, paused: false);
        snapshot = await widget.gateway.read();
        if (!mounted || revision != _readRevision) return;
      }
      final ready = current != null && snapshot.isReady(current);
      if (ready) {
        _awaitingReturn = false;
        _returnRefresh?.cancel();
      }
      setState(() {
        _snapshot = snapshot;
        _loading = false;
        if (ready || current == null || reportUnready != null) {
          _error =
              current != null &&
                  current == reportUnready &&
                  !ready &&
                  !_manualCheck(current)
              ? '还没有检测到这项权限，可以重试或暂时跳过。'
              : null;
        }
        _advancePastReady();
      });
    } catch (_) {
      if (!mounted || revision != _readRevision) return;
      setState(() {
        _loading = false;
        _error = '暂时无法读取系统权限，请重试。';
      });
    }
  }

  void _toggleFeature(_PermissionFeature feature) {
    if (_busy || _started) return;
    setState(() {
      if (!_selected.add(feature)) _selected.remove(feature);
    });
  }

  void _begin() {
    if (_busy || (_loading && _selected.isNotEmpty)) return;
    if (_selected.isEmpty) {
      unawaited(_finish());
      return;
    }
    if (_snapshot == null) return;
    final items = _permissionsFor(_selected, windows: _windows);
    setState(() {
      _started = true;
      _skipped.clear();
      _items = items;
      _index = 0;
      _error = null;
      _advancePastReady();
    });
  }

  void _advancePastReady() {
    if (!mounted || !_started || _finished) return;
    while (_current != null && _snapshot?.isReady(_current!) == true) {
      _index++;
    }
  }

  Future<void> _openCurrent() async {
    final current = _current;
    if (current == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    _awaitingReturn = true;
    _leftAppDuringRequest = false;
    try {
      await widget.gateway.request(current);
      if (!mounted) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final leftApp =
          _leftAppDuringRequest ||
          (lifecycle != null && lifecycle != AppLifecycleState.resumed);
      if (!leftApp) {
        _awaitingReturn = false;
        await _refresh(reportUnready: current);
      }
    } catch (_) {
      if (mounted) {
        _awaitingReturn = false;
        _leftAppDuringRequest = false;
        setState(() => _error = '权限操作没有完成，可以重试或暂时跳过。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCurrentSettings() async {
    final current = _current;
    if (current == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    _awaitingReturn = true;
    try {
      await widget.gateway.openSettings(current);
    } catch (_) {
      _awaitingReturn = false;
      if (mounted) {
        setState(() => _error = '无法打开系统设置，请稍后重试。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _skipCurrent() {
    final current = _current;
    if (current == null || _busy) return;
    _awaitingReturn = false;
    _readRevision++;
    _returnRefresh?.cancel();
    setState(() {
      _skipped.add(current);
      _error = null;
      _index++;
      _advancePastReady();
    });
  }

  Future<void> _finish() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final finished = await widget.onFinish();
      if (!mounted) return;
      if (!finished) {
        setState(() {
          _busy = false;
          _error = '暂时没能保存首次体验状态，请重试。';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '暂时没能保存首次体验状态，请重试。';
      });
    }
  }

  Future<void> _back() async {
    if (_busy) return;
    if (_started) {
      _returnRefresh?.cancel();
      _readRevision++;
      setState(() {
        _started = false;
        _items = const [];
        _awaitingReturn = false;
        _error = null;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onBack();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '无法返回上一步，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // 权限页是引导内部的一步，系统返回应回到介绍页而不是直接退出应用。
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || _busy) return;
      unawaited(_back());
    },
    child: Scaffold(
      backgroundColor: context.appColors.background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 548),
            child: Column(
              children: [
                _header(),
                Expanded(
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: AppMotion.resolve(context, AppMotion.quick),
                      child: _started
                          ? _finished
                                ? _summary(context)
                                : _permission(context)
                          : _choices(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppMetrics.spaceXxl,
      AppMetrics.spaceSm,
      AppMetrics.spaceLg,
      0,
    ),
    child: Row(
      children: [
        IconButton(
          key: const Key('onboarding-permissions-back'),
          tooltip: _started ? '返回功能选择' : '返回引导',
          onPressed: _busy ? null : _back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: AppMetrics.spaceSm),
        Expanded(
          child: Text(
            _started ? '功能设置' : '可选功能',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          key: const Key('onboarding-permissions-skip'),
          onPressed: _busy ? null : _finish,
          child: const Text('以后再说'),
        ),
      ],
    ),
  );

  Widget _choices(BuildContext context) => SingleChildScrollView(
    key: const Key('onboarding-permission-choices'),
    padding: const EdgeInsets.fromLTRB(
      AppMetrics.spaceXxl,
      AppMetrics.spaceXxl,
      AppMetrics.spaceXxl,
      AppMetrics.space3Xl,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (MediaQuery.sizeOf(context).height >= 700 &&
            MediaQuery.textScalerOf(context).scale(1) < 1.5)
          const SizedBox(height: 100, child: BookLandscape()),
        Text(
          '选择你想用到的功能',
          style: AppTypography.pageTitle.copyWith(
            color: context.appColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Text(
          '按需勾选，下一步再确认。全部跳过也能安排任务。',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceLg),
        for (final option in _featureOptions) ...[
          _featureTile(option),
          const SizedBox(height: AppMetrics.spaceSm),
        ],
        if (_loading) const Center(child: BookLoader(label: '正在读取系统权限')),
        if (_error case final error?) ...[
          _errorText(error),
          if (_snapshot == null)
            TextButton.icon(
              key: const Key('onboarding-permissions-refresh'),
              onPressed: _busy || _loading
                  ? null
                  : () {
                      setState(() {
                        _loading = true;
                        _error = null;
                      });
                      unawaited(_refresh());
                    },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新读取权限'),
            ),
        ],
        const SizedBox(height: AppMetrics.spaceXxl),
        FilledButton.icon(
          key: const Key('onboarding-permissions-start'),
          onPressed:
              _busy || (_selected.isNotEmpty && (_loading || _snapshot == null))
              ? null
              : _begin,
          icon: const Icon(Icons.arrow_forward_rounded),
          label: Text(
            _selected.isEmpty ? '进入 MissionBook' : '继续设置（${_selected.length}）',
          ),
        ),
        if (widget.onOpenFullSettings != null) ...[
          const SizedBox(height: AppMetrics.spaceSm),
          TextButton.icon(
            key: const Key('onboarding-permissions-all'),
            onPressed: _busy ? null : widget.onOpenFullSettings,
            icon: const Icon(Icons.tune_rounded),
            label: const Text('查看全部权限'),
          ),
        ],
      ],
    ),
  );

  Widget _featureTile(_FeatureOption option) {
    final selected = _selected.contains(option.feature);
    final colors = context.appColors;
    final ready = _permissionsFor({
      option.feature,
    }, windows: _windows).every((kind) => _snapshot?.isReady(kind) == true);
    final radius = BorderRadius.circular(AppMetrics.radiusLg);
    return Semantics(
      checked: selected,
      child: AnimatedContainer(
        duration: AppMotion.resolve(context, AppMotion.quick),
        decoration: BoxDecoration(
          borderRadius: radius,
          color: selected ? colors.primarySoft : colors.card,
          border: Border.all(
            color: selected ? colors.primary : colors.hairline,
            width: AppMetrics.strokeFocus,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: Key('permission-feature-${option.feature.name}'),
            borderRadius: radius,
            onTap: _busy ? null : () => _toggleFeature(option.feature),
            child: Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: AppMetrics.iconMd,
                    backgroundColor: selected
                        ? colors.primary
                        : colors.primarySoft,
                    child: Icon(
                      option.icon,
                      color: selected ? colors.onPrimary : colors.primary,
                      size: AppMetrics.iconMd,
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceMd),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(option.title, style: AppTypography.dialogTitle),
                        Text(
                          ready ? '已开启' : option.description,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    color: selected ? colors.primary : colors.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _permission(BuildContext context) {
    final current = _current;
    if (current == null) return const SizedBox.shrink();
    final copy = _permissionCopy(current);
    final manual = _manualCheck(current);
    final instruction = switch (current) {
      AndroidPermissionKind.notifications =>
        manual
            ? '打开 Windows 通知设置，检查系统和应用通知是否开启。返回后点「继续」，这里无法读取系统开关。'
            : '在系统提示中选择「允许」。若没有弹窗，可从系统通知设置中开启。',
      AndroidPermissionKind.exactAlarms => '找到 MissionBook，允许设置闹钟和提醒，再返回这里。',
      AndroidPermissionKind.overlay =>
        _windows ? '确认后，桌面会出现书祺悬浮球。' : '在系统设置中允许 MissionBook 显示在其他应用上层，然后返回。',
      AndroidPermissionKind.usage =>
        _snapshot?.usageGranted == true
            ? '确认后开始记录，也可以稍后在助手设置中开启。'
            : '在「使用情况访问权限」中找到 MissionBook 并开启，然后返回。',
    };
    final number = _index + 1;
    final count = _items.length;
    return SingleChildScrollView(
      key: ValueKey(current),
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.spaceXxl,
        AppMetrics.spaceXxl,
        AppMetrics.spaceXxl,
        AppMetrics.space3Xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('第 $number / $count 项', style: AppTypography.metadata),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            copy.title,
            style: AppTypography.pageTitle.copyWith(
              color: context.appColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            copy.description,
            style: AppTypography.readingBody.copyWith(
              color: context.appColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppMetrics.spaceXxl),
          AppSectionCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(copy.icon, color: context.appColors.primary),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(
                  child: Text(
                    instruction,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          if (_error case final error?) _errorText(error),
          const SizedBox(height: AppMetrics.spaceXxl),
          FilledButton.icon(
            key: const Key('onboarding-permission-open'),
            onPressed: _busy ? null : _openCurrent,
            icon: Icon(
              _error == null
                  ? Icons.open_in_new_rounded
                  : Icons.refresh_rounded,
            ),
            label: Text(
              _error != null
                  ? '重试'
                  : manual
                  ? '打开通知设置'
                  : '去开启',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            TextButton(
              key: const Key('onboarding-permission-settings'),
              onPressed: _busy ? null : _openCurrentSettings,
              child: const Text('打开系统设置'),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceSm),
          TextButton(
            key: const Key('onboarding-permission-skip-item'),
            onPressed: _busy ? null : _skipCurrent,
            child: Text(manual ? '继续' : '暂时跳过这一项'),
          ),
        ],
      ),
    );
  }

  Widget _summary(BuildContext context) => SingleChildScrollView(
    key: const Key('onboarding-permission-summary'),
    padding: const EdgeInsets.fromLTRB(
      AppMetrics.spaceXxl,
      AppMetrics.spaceXxl,
      AppMetrics.spaceXxl,
      AppMetrics.space3Xl,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.fact_check_outlined,
          size: AppMetrics.iconXl,
          color: context.appColors.primary,
        ),
        const SizedBox(height: AppMetrics.spaceMd),
        Text(
          '权限设置结果',
          style: AppTypography.pageTitle.copyWith(
            color: context.appColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Text('之后可以在设置里调整这些功能。', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: AppMetrics.spaceXxl),
        AppSectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var index = 0; index < _items.length; index++) ...[
                if (index > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                    ),
                    child: Divider(height: AppMetrics.strokeThin),
                  ),
                _summaryTile(context, _items[index]),
              ],
            ],
          ),
        ),
        if (_error case final error?) _errorText(error),
        const SizedBox(height: AppMetrics.spaceXxl),
        FilledButton(
          key: const Key('onboarding-permissions-finish'),
          onPressed: _busy ? null : _finish,
          child: const Text('进入 MissionBook'),
        ),
      ],
    ),
  );

  Widget _summaryTile(BuildContext context, AndroidPermissionKind kind) {
    final copy = _permissionCopy(kind);
    final skipped = _skipped.contains(kind);
    final ready = _snapshot?.isReady(kind) == true;
    return ListTile(
      leading: Icon(
        !ready
            ? Icons.remove_circle_outline_rounded
            : Icons.check_circle_outline_rounded,
        color: ready
            ? context.appColors.primary
            : context.appColors.textSecondary,
      ),
      title: Text(copy.title),
      subtitle: Text(
        _manualCheck(kind)
            ? '请以 Windows 通知设置为准'
            : ready
            ? '已开启'
            : skipped
            ? '已跳过，可在设置里开启'
            : '尚未开启，可稍后在设置里处理',
      ),
    );
  }

  Widget _errorText(String text) => Padding(
    padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: TextStyle(color: context.appColors.error)),
    ),
  );
}
