import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

const _device = MethodChannel('mission_book/device');

Future<List<SupervisionAppInfo>> loadSupervisionApps({
  AppUsageService? usage,
}) async {
  try {
    final raw = await _device.invokeMethod<Object?>('supervisionApps');
    if (raw is List) {
      final apps = <SupervisionAppInfo>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final key = entry['key'];
        final label = entry['label'];
        if (key is String && key.trim().isNotEmpty) {
          apps.add(
            SupervisionAppInfo(
              key.trim(),
              label is String && label.trim().isNotEmpty
                  ? label.trim()
                  : key.trim(),
            ),
          );
        }
      }
      if (apps.isNotEmpty) return apps;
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
    this.loadApps,
  });

  final ProactivePreferencesStore preferences;
  final AppUsageService? usage;
  final SupervisionAppsLoader? loadApps;

  @override
  State<AssistantSupervisionPage> createState() =>
      _AssistantSupervisionPageState();
}

class _AssistantSupervisionPageState extends State<AssistantSupervisionPage>
    with WidgetsBindingObserver {
  ProactivePreferences _value = const ProactivePreferences();
  Map<String, Object?>? _observation;
  bool _busy = false;
  String? _error;
  StreamSubscription<void>? _preferencesChanges;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _value = widget.preferences.value;
    _observation = ObservationController.instance.status;
    ObservationController.instance.addListener(_observationChanged);
    _preferencesChanges = widget.preferences.changes.listen((_) {
      if (mounted) setState(() => _value = widget.preferences.value);
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ObservationController.instance.removeListener(_observationChanged);
    unawaited(_preferencesChanges?.cancel());
    super.dispose();
  }

  void _observationChanged() {
    if (mounted) {
      setState(() => _observation = ObservationController.instance.status);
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
    try {
      final status = await _device.invokeMapMethod<String, Object?>(
        'observationStatus',
      );
      if (status != null && mounted) {
        ObservationController.instance.update(status);
        setState(() => _observation = status);
      }
    } on MissingPluginException {
      // 当前平台没有原生日志通道。
    } on PlatformException {
      // 授权查询失败保留原状态。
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
    bool? paused,
    bool authorize = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (enabled != null || paused != null) {
        final status = await _device.invokeMapMethod<String, Object?>(
          'configureObservation',
          {'enabled': ?enabled, 'paused': ?paused},
        );
        if (status != null && mounted) {
          ObservationController.instance.update(status);
          setState(() => _observation = status);
        }
      }
      if (authorize && _observation?['granted'] != true) {
        await _device.invokeMethod<void>('requestUsageAccess');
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
    final enabled = _observation?['enabled'] == true;
    final granted = _observation?['granted'] == true;
    final paused = _observation?['paused'] == true;
    final running = _observation?['running'] == true;
    final exemptCount = _value.exemptApps.length;
    final supported = widget.usage?.supported ?? _observation != null;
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
                    AppSettingsSection(
                      title: '应用采集',
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          AppSettingsRow(
                            key: const Key('supervision-app-usage'),
                            icon: Icons.query_stats_rounded,
                            title: '应用使用记录',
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
                            enabled: !_busy && supported,
                            trailing: Switch(
                              value: enabled,
                              onChanged: _busy || !supported
                                  ? null
                                  : (value) => _configureObservation(
                                      enabled: value,
                                      authorize: value,
                                    ),
                            ),
                            onTap: _busy || !supported
                                ? null
                                : () => _configureObservation(
                                    enabled: !enabled,
                                    authorize: !enabled,
                                  ),
                          ),
                          appSettingsRowDivider,
                          AppSettingsRow(
                            key: const Key('supervision-system-grant'),
                            icon: granted
                                ? Icons.verified_user_outlined
                                : Icons.lock_open,
                            title: '系统授权',
                            help: granted
                                ? '已授权读取本机应用使用情况'
                                : '尚未授权使用情况访问',
                            trailing: TextButton(
                              onPressed: _busy || granted || !supported
                                  ? null
                                  : () => _configureObservation(
                                      authorize: true,
                                    ),
                              child: Text(granted ? '已授权' : '去授权'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppSettingsSection(
                      title: '监督策略',
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          AppSettingsRow(
                            key: const Key('supervision-enabled'),
                            icon: Icons.visibility_outlined,
                            title: '执行期间提醒',
                            help: '任务实际执行时，连续使用其他应用达到时长后询问',
                            enabled: !_busy,
                            trailing: Switch(
                              value: _value.supervisionEnabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => _save(
                                      _value.copyWith(
                                        supervisionEnabled: value,
                                      ),
                                    ),
                            ),
                            onTap: _busy
                                ? null
                                : () => _save(
                                    _value.copyWith(
                                      supervisionEnabled:
                                          !_value.supervisionEnabled,
                                    ),
                                  ),
                          ),
                          appSettingsRowDivider,
                          AppSettingsRow(
                            key: const Key('supervision-model'),
                            icon: Icons.auto_awesome_outlined,
                            title: '智能监督',
                            help:
                                '授权当前文本分析模型结合任务与当前角色设定判断是否打扰；'
                                '只发送任务标题、应用名称、使用时长和当前角色设定，不上传截图或使用明细',
                            enabled: !_busy,
                            trailing: Switch(
                              value: _value.supervisionModelEnabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => _save(
                                      _value.copyWith(
                                        supervisionModelEnabled: value,
                                      ),
                                    ),
                            ),
                            onTap: _busy
                                ? null
                                : () => _save(
                                    _value.copyWith(
                                      supervisionModelEnabled:
                                          !_value.supervisionModelEnabled,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                    AppSettingsSection(
                      title: '频率与时段',
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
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
                              _value.copyWith(
                                supervisionThresholdSeconds: value,
                              ),
                            ),
                          ),
                          appSettingsRowDivider,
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
                          appSettingsRowDivider,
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
                                        key: const Key(
                                          'supervision-quiet-start',
                                        ),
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
                    ),
                    AppSettingsSection(
                      title: '白名单与通知',
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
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
                          appSettingsRowDivider,
                          AppSettingsRow(
                            key: const Key('supervision-usage-entry'),
                            icon: Icons.bar_chart_rounded,
                            title: '应用使用记录',
                            help: '查看排行、时段与本机明细',
                            onTap: widget.usage == null
                                ? null
                                : () => openDetailPane<void>(
                                    context,
                                    label: '应用使用',
                                    builder: (_) =>
                                        AppUsagePage(service: widget.usage!),
                                  ),
                          ),
                          appSettingsRowDivider,
                          AppSettingsRow(
                            key: const Key('assistant-proactive-notifications'),
                            icon: Icons.notifications_active_outlined,
                            title: '通知与悬浮球',
                            help: '应用不在前台时优先使用悬浮球气泡，失败后改用系统通知',
                            enabled: !_busy,
                            trailing: Switch(
                              value: _value.systemNotificationsEnabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => _save(
                                      _value.copyWith(
                                        systemNotificationsEnabled: value,
                                      ),
                                    ),
                            ),
                            onTap: _busy
                                ? null
                                : () => _save(
                                    _value.copyWith(
                                      systemNotificationsEnabled:
                                          !_value.systemNotificationsEnabled,
                                    ),
                                  ),
                          ),
                        ],
                      ),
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
                TextField(
                  key: const Key('supervision-whitelist-search'),
                  controller: _search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: '搜索应用名称',
                  ),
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
                      style: TextStyle(color: context.appColors.error),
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
                          AppSettingsRow(
                            key: ValueKey(
                              'supervision-whitelist-${apps[index].key}',
                            ),
                            icon: Icons.apps_outlined,
                            title: apps[index].label,
                            help: apps[index].key,
                            value: exempt.containsKey(apps[index].key)
                                ? '已免提醒'
                                : null,
                            enabled: !_saving,
                            trailing: Switch(
                              value: exempt.containsKey(apps[index].key),
                              onChanged: _saving
                                  ? null
                                  : (_) => _toggle(apps[index]),
                            ),
                            onTap: _saving ? null : () => _toggle(apps[index]),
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
