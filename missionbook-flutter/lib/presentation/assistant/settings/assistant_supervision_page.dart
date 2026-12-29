import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/proactive_device_ownership.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../application/notifications/proactive_notifications.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../../application/usage/app_usage_service.dart';
import '../../../domain/entities/app_usage.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../me/app_usage_page.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_help_label.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';

typedef SupervisionAppsLoader = Future<List<SupervisionAppInfo>> Function();

class SupervisionAppInfo {
  const SupervisionAppInfo(this.key, this.label);

  final String key;
  final String label;
}

Future<List<SupervisionAppInfo>> loadSupervisionApps({
  AppUsageService? usage,
}) async {
  try {
    final apps = await DeviceOverlayBridge.loadSupervisionApps();
    if (apps.isNotEmpty) {
      return [for (final app in apps) SupervisionAppInfo(app.key, app.label)];
    }
  } on MissingPluginException {
    // 非 Android 平台退回到最近使用记录里的应用。
  } on PlatformException {
    // 原生应用列表不可用时同样退回最近使用。
  }
  if (usage != null && usage.supported) {
    try {
      final result = await usage.query(
        range: 'last7days',
        groupBy: 'app',
        limit: 50,
      );
      return [
        for (final item in result.items)
          SupervisionAppInfo(item.key, item.label),
      ];
    } on AppUsageException {
      // 无权限或记录关闭时不阻塞白名单中已有应用的移除。
    }
  }
  return const [];
}

/// 主动监督设置：应用使用采集、执行期间提醒、智能监督授权、频率与免提醒入口。
class AssistantSupervisionPage extends StatefulWidget {
  const AssistantSupervisionPage({
    super.key,
    required this.preferences,
    this.usage,
    this.deviceOwnership,
    this.loadApps,
  });

  final ProactivePreferencesStore preferences;
  final AppUsageService? usage;
  final ProactiveDeviceOwnershipService? deviceOwnership;
  final SupervisionAppsLoader? loadApps;

  @override
  State<AssistantSupervisionPage> createState() =>
      _AssistantSupervisionPageState();
}

class _AssistantSupervisionPageState extends State<AssistantSupervisionPage>
    with WidgetsBindingObserver {
  ProactivePreferences _value = const ProactivePreferences();
  Map<String, Object?> get _observation =>
      ObservationController.instance.status;
  bool _busy = false;
  String? _error;
  ProactiveDeviceAuthority? _deviceAuthority;
  String? _primaryDeviceId;
  StreamSubscription<void>? _preferencesChanges;
  StreamSubscription<void>? _ownershipChanges;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _value = widget.preferences.value;
    ObservationController.instance.addListener(_observationChanged);
    _preferencesChanges = widget.preferences.changes.listen((_) {
      if (mounted) setState(() => _value = widget.preferences.value);
    });
    _ownershipChanges = widget.deviceOwnership?.changes.listen((_) {
      unawaited(_refreshDeviceOwnership());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ObservationController.instance.removeListener(_observationChanged);
    unawaited(_preferencesChanges?.cancel());
    unawaited(_ownershipChanges?.cancel());
    super.dispose();
  }

  void _observationChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await widget.preferences.load();
      if (!mounted) return;
      setState(() => _value = widget.preferences.value);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '主动监督设置读取失败'),
        );
      }
    }
    await ObservationController.instance.refresh();
    await _refreshDeviceOwnership();
  }

  Future<void> _refreshDeviceOwnership() async {
    final ownership = widget.deviceOwnership;
    if (ownership == null) return;
    try {
      final authority = await ownership.evaluateAuthority();
      final primaryId = await ownership.readPrimaryDeviceId();
      if (!mounted) return;
      setState(() {
        _deviceAuthority = authority;
        _primaryDeviceId = primaryId;
      });
    } catch (_) {
      // 归属状态读取失败时保持当前展示。
    }
  }

  Future<void> _claimPrimaryDevice() async {
    final ownership = widget.deviceOwnership;
    if (ownership == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ownership.claimPrimaryDevice();
      await _refreshDeviceOwnership();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '指定主动跟进主设备失败'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(ProactivePreferences next) async {
    if (_busy) return;
    final previous = _value;
    setState(() {
      _value = next;
      _busy = true;
      _error = null;
    });
    try {
      await widget.preferences.save(next);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _value = previous;
        _error = userErrorMessage(error, fallback: '主动监督设置未保存，请重试');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _configureObservation({
    bool? enabled,
    bool authorize = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (enabled != null) {
        final status = await DeviceOverlayBridge.configureObservation(
          enabled: enabled,
        );
        if (status == null) throw StateError('应用使用设置未生效');
        ObservationController.instance.update(status);
      }
      if (mounted && authorize && _observation['granted'] != true) {
        await DeviceOverlayBridge.requestUsageAccess();
      }
    } on MissingPluginException {
      if (mounted) setState(() => _error = '当前平台不支持应用使用记录');
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '应用使用设置未生效'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _observation['enabled'] == true;
    final granted = _observation['granted'] == true;
    final paused = _observation['paused'] == true;
    final running = _observation['running'] == true;
    final exemptCount = _value.exemptApps.length;
    final usage = widget.usage;
    final supported = usage?.supported ?? _observation.isNotEmpty;
    return Scaffold(
      appBar: const AppTopBar(
        title: '主动监督',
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
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                AppSettingsGrid(
                  minColumnWidth: 420,
                  children: [
                    AppSettingsSection.rows(
                      title: '应用使用',
                      children: [
                        AppSettingsRow.toggle(
                          key: const Key('supervision-app-usage'),
                          icon: Icons.query_stats_rounded,
                          title: '记录应用使用情况',
                          help: !supported
                              ? '当前平台不支持本机应用使用记录'
                              : !enabled
                              ? '关闭时不会记录前台应用'
                              : !granted
                              ? '等待系统授权'
                              : paused
                              ? '已暂停记录'
                              : running
                              ? '记录中，仅保存在本机'
                              : '服务未运行，切换以重试',
                          value: !supported
                              ? '不支持'
                              : !enabled
                              ? '已关闭'
                              : !granted
                              ? '待授权'
                              : paused
                              ? '已暂停'
                              : running
                              ? '记录中'
                              : '未运行',
                          checked: enabled,
                          onChanged: _busy || !supported
                              ? null
                              : (value) => _configureObservation(
                                  enabled: value,
                                  authorize: value,
                                ),
                        ),
                        AppSettingsRow(
                          key: const Key('supervision-system-grant'),
                          icon: granted
                              ? Icons.verified_user_outlined
                              : Icons.lock_open,
                          title: '系统授权',
                          help:
                              Theme.of(context).platform ==
                                  TargetPlatform.windows
                              ? '无需额外系统授权，前台窗口活动采集在本机运行'
                              : granted
                              ? '已授权读取本机应用使用情况'
                              : '尚未授权使用情况访问',
                          trailing:
                              Theme.of(context).platform ==
                                  TargetPlatform.windows
                              ? const Text('自动就绪')
                              : TextButton(
                                  onPressed: _busy || granted || !supported
                                      ? null
                                      : () => _configureObservation(
                                          authorize: true,
                                        ),
                                  child: Text(granted ? '已授权' : '去授权'),
                                ),
                        ),
                        if (usage != null && usage.supported)
                          AppSettingsRow(
                            key: const Key('supervision-usage-entry'),
                            icon: Icons.bar_chart_rounded,
                            title: '查看使用统计',
                            help: '查看应用排行、时段与本机明细',
                            onTap: () => openDetailPane<void>(
                              context,
                              label: '应用使用',
                              builder: (_) => AppUsagePage(service: usage),
                            ),
                          ),
                      ],
                    ),
                    AppSettingsSection.rows(
                      title: '监督策略',
                      children: [
                        AppSettingsRow.toggle(
                          key: const Key('supervision-enabled'),
                          icon: Icons.visibility_outlined,
                          title: '执行期间提醒',
                          help: '任务实际执行时，连续使用其他应用达到时长后询问',
                          checked: _value.supervisionEnabled,
                          onChanged: _busy
                              ? null
                              : (value) => _save(
                                  _value.copyWith(supervisionEnabled: value),
                                ),
                        ),
                        AppSettingsRow.toggle(
                          key: const Key('supervision-model'),
                          icon: Icons.auto_awesome_outlined,
                          title: '智能监督',
                          help:
                              '授权当前文本分析模型结合任务与当前角色设定判断是否打扰；'
                              '只发送任务标题、应用名称、使用时长和当前角色设定，不上传截图或使用明细',
                          checked: _value.supervisionModelEnabled,
                          onChanged: _busy
                              ? null
                              : (value) => _save(
                                  _value.copyWith(
                                    supervisionModelEnabled: value,
                                  ),
                                ),
                        ),
                        AppSettingsRow(
                          key: const Key('supervision-whitelist-entry'),
                          icon: Icons.apps_outage_outlined,
                          title: '免提醒应用',
                          value: exemptCount == 0 ? '未添加' : '$exemptCount 个',
                          onTap: () => openDetailPane<void>(
                            context,
                            label: '免提醒应用',
                            builder: (_) => SupervisionWhitelistPage(
                              preferences: widget.preferences,
                              usage: widget.usage,
                              loadApps: widget.loadApps,
                            ),
                          ),
                        ),
                      ],
                    ),
                    AppSettingsSection.rows(
                      title: '提醒与免打扰',
                      children: [
                        AppSettingsRow.toggle(
                          key: const Key('assistant-proactive-contact'),
                          icon: Icons.campaign_outlined,
                          title: '主动联系与跟进',
                          help: '关闭后暂停追问和定时检查。若自动学习仍开启，Astra 会在任务验收后安静复盘',
                          checked: _value.proactiveContactEnabled,
                          onChanged: _busy
                              ? null
                              : (value) => _save(
                                  _value.copyWith(
                                    proactiveContactEnabled: value,
                                  ),
                                ),
                        ),
                        AppSettingsRow.toggle(
                          key: const Key('assistant-proactive-notifications'),
                          icon: Icons.notifications_active_outlined,
                          title: '通知与悬浮球',
                          help: '应用不在前台时优先使用悬浮球气泡，失败后改用系统通知',
                          checked: _value.systemNotificationsEnabled,
                          onChanged: _busy || !_value.proactiveContactEnabled
                              ? null
                              : (value) => _save(
                                  _value.copyWith(
                                    systemNotificationsEnabled: value,
                                  ),
                                ),
                        ),
                        if (widget.deviceOwnership != null)
                          AppSettingsRow(
                            key: const Key('assistant-proactive-primary-device'),
                            icon: Icons.devices_outlined,
                            title: '主动跟进主设备',
                            help: switch (_deviceAuthority) {
                              ProactiveDeviceAuthority.primaryConfirmed =>
                                '本机负责目标定时检查、主动提醒与授权自动改期',
                              ProactiveDeviceAuthority.primaryUnconfirmed =>
                                '请开启「目标与大纲」同步并确认主设备。确认前只保留本地草案，暂停外部提醒和自动改期',
                              ProactiveDeviceAuthority.secondaryDevice =>
                                '当前由其他设备（${_primaryDeviceId ?? ''}）负责主动跟进；切换至本机后旧设备将失去执行权',
                              null => '检查当前设备主动跟进归属中…',
                            },
                            trailing: _deviceAuthority ==
                                    ProactiveDeviceAuthority.primaryConfirmed
                                ? const Text('本机')
                                : TextButton(
                                    onPressed: _busy
                                        ? null
                                        : _claimPrimaryDevice,
                                    child: const Text('设为本机'),
                                  ),
                          ),
                        _DropdownSetting<int>(
                          key: const Key('supervision-threshold'),
                          icon: Icons.timer_outlined,
                          title: '提醒时机',
                          help: '连续使用其他应用的判断阈值',
                          value: _value.supervisionThresholdSeconds,
                          enabled: !_busy,
                          items: const {
                            60: '60 秒',
                            90: '90 秒',
                            120: '2 分钟',
                            180: '3 分钟',
                            300: '5 分钟',
                          },
                          onChanged: (value) => _save(
                            _value.copyWith(supervisionThresholdSeconds: value),
                          ),
                        ),
                        _DropdownSetting<int>(
                          key: const Key('supervision-frequency'),
                          icon: Icons.speed_outlined,
                          title: '提醒频率',
                          help: '同一任务的提醒间隔与每小时上限',
                          value: _value.supervisionFrequency,
                          enabled: !_busy,
                          items: const {0: '低频', 1: '适中', 2: '高频'},
                          onChanged: (value) => _save(
                            _value.copyWith(supervisionFrequency: value),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppMetrics.rowHorizontalInset,
                            AppMetrics.spaceSm,
                            AppMetrics.rowHorizontalInset,
                            AppMetrics.spaceMd,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppHelpLabel(
                                label: '安静时段',
                                message: '此期间不弹监督提醒，也不发送主动系统通知',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: AppMetrics.spaceSm),
                              Row(
                                children: [
                                  Expanded(
                                    child: _HourDropdown(
                                      key: const Key('supervision-quiet-start'),
                                      label: '开始',
                                      value: _value.quietStartHour,
                                      enabled: !_busy,
                                      onChanged: (hour) => _save(
                                        _value.copyWith(quietStartHour: hour),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: AppMetrics.spaceMd),
                                  Expanded(
                                    child: _HourDropdown(
                                      key: const Key('supervision-quiet-end'),
                                      label: '结束',
                                      value: _value.quietEndHour,
                                      enabled: !_busy,
                                      onChanged: (hour) => _save(
                                        _value.copyWith(quietEndHour: hour),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                    child: Text(
                      error,
                      key: const Key('supervision-error'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 免提醒应用管理：全局白名单与提醒气泡里的“始终免提醒”读写同一份偏好。
class SupervisionWhitelistPage extends StatefulWidget {
  const SupervisionWhitelistPage({
    super.key,
    required this.preferences,
    this.usage,
    this.loadApps,
  });

  final ProactivePreferencesStore preferences;
  final AppUsageService? usage;
  final SupervisionAppsLoader? loadApps;

  @override
  State<SupervisionWhitelistPage> createState() =>
      _SupervisionWhitelistPageState();
}

class _SupervisionWhitelistPageState extends State<SupervisionWhitelistPage> {
  final _search = TextEditingController();
  ProactivePreferences _value = const ProactivePreferences();
  List<SupervisionAppInfo> _apps = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    _value = widget.preferences.value;
    _changes = widget.preferences.changes.listen((_) {
      if (mounted) setState(() => _value = widget.preferences.value);
    });
    _search.addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await widget.preferences.load();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '白名单读取失败'));
      }
    }
    try {
      final loader =
          widget.loadApps ?? () => loadSupervisionApps(usage: widget.usage);
      final apps = await loader();
      if (!mounted) return;
      setState(() {
        _value = widget.preferences.value;
        _apps = apps;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = userErrorMessage(error, fallback: '应用列表读取失败');
      });
    }
  }

  Future<void> _toggle(SupervisionAppInfo app) async {
    if (_saving) return;
    final current = _value;
    final nextExempt = Map<String, String>.of(current.exemptApps);
    if (nextExempt.containsKey(app.key)) {
      nextExempt.remove(app.key);
    } else {
      nextExempt[app.key] = app.label;
    }
    final next = current.copyWith(exemptApps: nextExempt);
    setState(() {
      _value = next;
      _saving = true;
      _error = null;
    });
    try {
      await widget.preferences.save(next);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _value = current;
        _error = userErrorMessage(error, fallback: '白名单未保存，请重试');
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final exempt = _value.exemptApps;
    final apps =
        <String, SupervisionAppInfo>{
            for (final app in _apps) app.key: app,
            for (final entry in exempt.entries)
              entry.key: SupervisionAppInfo(entry.key, entry.value),
          }.values.where((app) {
            if (query.isEmpty) return true;
            return app.label.toLowerCase().contains(query) ||
                app.key.toLowerCase().contains(query);
          }).toList()
          ..sort((a, b) {
            final left = exempt.containsKey(a.key) ? 0 : 1;
            final right = exempt.containsKey(b.key) ? 0 : 1;
            if (left != right) return left - right;
            return a.label.compareTo(b.label);
          });
    return Scaffold(
      appBar: const AppTopBar(
        title: '免提醒应用',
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
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                AppSearchField(
                  fieldKey: const Key('supervision-whitelist-search'),
                  hintText: '搜索应用名称',
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Text(
                  '免提醒应用仍会保留使用统计；桌面、系统界面和 MissionBook 自身不会进入其他应用时长。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: AppMetrics.spaceSm),
                    child: Text(
                      error,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                  ),
                const SizedBox(height: AppMetrics.spaceMd),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(AppMetrics.spaceXl),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (apps.isEmpty)
                  AppSectionCard(
                    child: AppEmptyState(
                      title: query.isEmpty ? '暂无可用应用' : '没有匹配的应用',
                      details: Text(
                        query.isEmpty
                            ? '开启应用使用记录并授予系统权限后可在这里搜索应用。'
                            : '换一个关键词试试。',
                      ),
                    ),
                  )
                else
                  AppSectionCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var index = 0; index < apps.length; index++) ...[
                          if (index > 0) appSettingsRowDivider,
                          AppSettingsRow.toggle(
                            key: ValueKey(
                              'supervision-whitelist-${apps[index].key}',
                            ),
                            icon: Icons.apps_outlined,
                            title: apps[index].label,
                            help: apps[index].key,
                            value: exempt.containsKey(apps[index].key)
                                ? '已免提醒'
                                : null,
                            checked: exempt.containsKey(apps[index].key),
                            onChanged: _saving
                                ? null
                                : (_) => _toggle(apps[index]),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DropdownSetting<T> extends StatelessWidget {
  const _DropdownSetting({
    super.key,
    required this.icon,
    required this.title,
    required this.help,
    required this.value,
    required this.enabled,
    required this.items,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String help;
  final T value;
  final bool enabled;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => AppSettingsRow(
    icon: icon,
    title: title,
    help: help,
    enabled: enabled,
    trailing: SizedBox(
      width: 112,
      child: AppDropdownFormField<T>(
        key: ValueKey(value),
        initialValue: value,
        decoration: const InputDecoration(isDense: true),
        onChanged: enabled
            ? (next) {
                if (next != null) onChanged(next);
              }
            : null,
        items: [
          for (final entry in items.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
      ),
    ),
  );
}

class _HourDropdown extends StatelessWidget {
  const _HourDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  static String _hourLabel(int hour) => '${hour.toString().padLeft(2, '0')}:00';

  @override
  Widget build(BuildContext context) => AppDropdownFormField<int>(
    key: ValueKey(value),
    initialValue: value,
    decoration: InputDecoration(labelText: label, isDense: true),
    onChanged: enabled
        ? (hour) {
            if (hour != null) onChanged(hour);
          }
        : null,
    items: [
      for (var hour = 0; hour < 24; hour++)
        DropdownMenuItem(value: hour, child: Text(_hourLabel(hour))),
    ],
  );
}
