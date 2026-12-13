import '../../application/errors/user_error_message.dart';
import '../../application/settings/appearance_settings.dart';
import '../motion/app_motion_widgets.dart';
import '../theme/app_settings_scopes.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/cloud/mission_sync_service.dart';
import '../../application/cloud/release_check.dart';
import '../../application/notifications/app_notification_service.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import 'data_backup_page.dart';
import 'mission_sync_sheet.dart';
import 'appearance_preferences_sheets.dart';
import 'today_widget_appearance_sheet.dart';
import 'usage_widget_appearance_sheet.dart';
import 'about_page.dart';
import '../onboarding/onboarding_page.dart';
import '../onboarding/android_permission_setup_sheet.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/settings/assistant_settings_page.dart';

import '../../application/backup/backup_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';

/// 从个人页打开的设置工作区，集中管理提醒权限、计划提醒和本地备份。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.device,
    required this.backup,
    this.notifications,
    this.releaseChecker,
    this.missionSync,
  });
  final AppDevice device;
  final BackupExporter backup;
  final AppNotificationService? notifications;
  final ReleaseChecker? releaseChecker;
  final MissionSyncService? missionSync;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  DeviceCapabilities? _capabilities;
  bool _querying = false;
  bool _refreshingNotifications = false;
  bool _refreshAgain = false;
  bool _openingSettings = false;
  String? _capabilityError;
  bool _checkingForUpdate = false;
  String? _updateStatus;
  AvailableRelease? _availableRelease;
  bool _savingScheduleSettings = false;
  String? _scheduleSettingsError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 宽屏从侧栏换页时，详情右栏守卫与顶栏/系统返回都询问编辑器的未保存草稿。
    DetailPaneScope.maybeOf(
      context,
    )?.registerTopGuard(_mayLeaveSettings, route: ModalRoute.of(context));
  }

  Future<bool> _mayLeaveSettings() async => true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    // 查询期间从系统设置返回时，再查一次，避免丢掉刚变更的权限。
    _refreshAgain = true;
    if (_querying) return;
    setState(() {
      _querying = true;
      _capabilityError = null;
    });
    try {
      do {
        _refreshAgain = false;
        final result = await widget.device.capabilities();
        if (!mounted) return;
        // 有更新的查询意图时，不先展示返回前捕获的旧权限。
        if (!_refreshAgain) setState(() => _capabilities = result);
      } while (_refreshAgain && mounted);
    } catch (error, stack) {
      debugPrint('系统权限读取失败：$error\n$stack');
      if (mounted) setState(() => _capabilityError = '暂时无法读取系统权限，请重试');
    } finally {
      if (mounted) setState(() => _querying = false);
    }
  }

  Future<void> _refreshNotifications() async {
    if (_refreshingNotifications) return;
    setState(() => _refreshingNotifications = true);
    try {
      await widget.notifications?.refresh();
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已刷新通知状态，送达情况请在系统通知栏确认')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('通知更新失败，请检查权限后重试')));
      }
    } finally {
      if (mounted) setState(() => _refreshingNotifications = false);
    }
  }

  Future<void> _settings(bool exactAlarms) async {
    if (_openingSettings) return;
    setState(() => _openingSettings = true);
    try {
      await widget.device.openSettings(exactAlarms: exactAlarms);
    } catch (error, stack) {
      debugPrint('系统设置打开失败：$error\n$stack');
      if (mounted) setState(() => _capabilityError = '无法打开系统设置，请在系统中手动管理权限');
    } finally {
      if (mounted) setState(() => _openingSettings = false);
    }
  }

  Future<void> _openAndroidPermissionManager() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => AndroidPermissionSetupSheet(),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _chooseReminder() async {
    final service = widget.notifications;
    if (service == null || _savingScheduleSettings) return;
    final minutes = await showAdaptiveSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(AppMetrics.spaceLg),
                child: Text('计划任务提醒时间'),
              ),
              for (final value in [-1, 0, 5, 10, 15, 30, 60])
                ListTile(
                  key: Key('reminder-minutes-$value'),
                  title: Text(_reminderLabel(value)),
                  selected: service.reminderLeadMinutes == value,
                  trailing: service.reminderLeadMinutes == value
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, value),
                ),
            ],
          ),
        ),
      ),
    );
    if (minutes == null || !mounted) return;
    await _saveScheduleSetting(() => service.setReminderLeadMinutes(minutes));
  }

  String _reminderLabel(int minutes) {
    if (minutes < 0) return '关闭提前提醒';
    if (minutes == 0) return '开始时提醒';
    return '提前 $minutes 分钟提醒';
  }

  Future<void> _saveScheduleSetting(Future<void> Function() save) async {
    if (_savingScheduleSettings) return;
    setState(() {
      _savingScheduleSettings = true;
      _scheduleSettingsError = null;
    });
    try {
      await save();
    } catch (error) {
      if (mounted) {
        setState(
          () => _scheduleSettingsError =
              '设置操作未完成，请重试。${userErrorMessage(error, fallback: '')}',
        );
      }
    } finally {
      if (mounted) setState(() => _savingScheduleSettings = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final motion = MotionSettingsScope.maybeOf(context);
    final themeSettings = ThemeSettingsScope.maybeOf(context);
    final uiScale = UiScaleSettingsScope.maybeOf(context);
    final showTodayWidget =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      appBar: const AppTopBar(
        title: '设置',
        maxContentWidth: AppLayout.settingsMaxWidth,
        useDashboardWidthWhenFullScreen: false,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.settingsMaxWidth,
            ),
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                AdaptiveColumns(
                  minColumnWidth: 520,
                  maxColumns: 2,
                  flow: AdaptiveColumnsFlow.masonry,
                  children: [
                if (AssistantScope.maybeOf(context) case final scope?)
                  _section(
                    '助手',
                    child: AppSettingsRow(
                      key: const Key('settings-assistant-entry'),
                      icon: Icons.auto_awesome_outlined,
                      title: 'AI 助手设置',
                      subtitle: '模型、语音与操作权限',
                      onTap: () => openDetailPane<void>(
                        context,
                        label: '助手设置',
                        builder: (_) => AssistantSettingsPage(
                          controller: scope.controller,
                          development: scope.development,
                        ),
                      ),
                    ),
                  ),
                if (motion != null ||
                    themeSettings != null ||
                    uiScale != null ||
                    showTodayWidget)
                  _interfaceSection(
                    motion,
                    themeSettings,
                    uiScale,
                    showTodayWidget: showTodayWidget,
                  ),
                _buildPermissionSection(context),

                _buildBackupSection(context),

                _buildAboutSection(context),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 统一分区节奏：标签 → 8 → 卡片 → 20；行内容由卡片自己的行组件控制。
  Widget _section(String title, {required Widget child, bool card = true}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionHeader(title, subtle: true),
          const SizedBox(height: AppMetrics.spaceSm),
          if (card)
            AppSectionCard(padding: EdgeInsets.zero, child: child)
          else
            child,
          const SizedBox(height: AppMetrics.spaceLg),
        ],
      );

  static const _rowDivider = Divider(
    height: 1,
    indent: AppMetrics.spaceLg,
    endIndent: AppMetrics.spaceLg,
  );

  Widget _interfaceSection(
    MotionSettingsScope? motion,
    ThemeSettingsScope? themeSettings,
    UiScaleSettingsScope? uiScale, {
    required bool showTodayWidget,
  }) => _section(
    '界面',
    child: Column(
      children: [
        // 界面比例放最前：它同时决定文字、边距和卡片密度。
        if (uiScale != null) ..._uiScaleRows(uiScale),
        if (uiScale != null &&
            (themeSettings != null || motion != null || showTodayWidget))
          _rowDivider,
        if (themeSettings != null) ..._themeRows(themeSettings),
        if (themeSettings != null && motion != null) _rowDivider,
        if (motion != null) ..._motionRows(motion),
        if (showTodayWidget) ...[
          if (motion != null || themeSettings != null) _rowDivider,
          AppSettingsRow(
            key: const Key('settings-today-widget-entry'),
            icon: Icons.widgets_outlined,
            title: '今日任务小组件',
            subtitle: '支持 2×1 / 2×2 / 4×2',
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: AppMetrics.iconMd,
              color: context.appColors.textSecondary,
            ),
            onTap: () => openDetailPane<void>(
              context,
              label: '今日任务小组件',
              maxWidth: 960,
              builder: (_) => const TodayWidgetSettingsPage(),
            ),
          ),
          _rowDivider,
          AppSettingsRow(
            key: const Key('settings-usage-widget-entry'),
            icon: Icons.insights_outlined,
            title: '使用统计小组件',
            subtitle: '亮屏、前台应用与刷新频率',
            trailing: Icon(
              Icons.chevron_right_rounded,
              size: AppMetrics.iconMd,
              color: context.appColors.textSecondary,
            ),
            onTap: () => openDetailPane<void>(
              context,
              label: '使用统计小组件',
              maxWidth: 960,
              builder: (_) => const UsageWidgetSettingsPage(),
            ),
          ),
        ],
      ],
    ),
  );

  /// 界面比例排在所有界面项之前：它同时影响文字与整体密度。
  List<Widget> _uiScaleRows(UiScaleSettingsScope scope) {
    final settings = scope.settings;
    return [
      AppSettingsRow(
        key: const Key('app-ui-scale'),
        icon: Icons.aspect_ratio_outlined,
        title: '界面比例',
        subtitle: '小更紧凑，高更宽松',
        enabled: !settings.saving,
        trailing: _selectionValue(
          UiScalePreferencesSheet.label(settings.preference),
        ),
        onTap: settings.saving ? null : () => _chooseUiScale(scope),
      ),
    ];
  }

  Future<void> _chooseUiScale(UiScaleSettingsScope scope) =>
      showAdaptiveSheet<void>(
        context: context,
        builder: (_) => UiScalePreferencesSheet(settings: scope.settings),
      );

  /// 外观排在动效之前：它决定整页配色，动效只影响切换过程。
  List<Widget> _themeRows(ThemeSettingsScope scope) {
    final settings = scope.settings;
    final note = settings.preference == ThemePreference.system
        ? '系统当前为${MediaQuery.platformBrightnessOf(context) == Brightness.dark ? '深色' : '浅色'}'
        : null;
    return [
      AppSettingsRow(
        key: ValueKey('app-theme-${settings.preference.name}'),
        icon: Icons.brightness_6_outlined,
        title: '外观',
        subtitle: note,
        enabled: !settings.saving,
        trailing: _selectionValue(
          ThemePreferencesSheet.label(settings.preference),
        ),
        onTap: settings.saving ? null : () => _chooseTheme(scope),
      ),
      if (settings.error case final error?) ...[
        _rowDivider,
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            AppMetrics.spaceSm,
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
          ),
          child: Text(
            error,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
          ),
        ),
      ],
    ];
  }

  Future<void> _chooseTheme(ThemeSettingsScope scope) =>
      showAdaptiveSheet<void>(
        context: context,
        builder: (_) => ThemePreferencesSheet(settings: scope.settings),
      );

  List<Widget> _motionRows(MotionSettingsScope scope) {
    final settings = scope.settings;
    final note = switch (settings.preference) {
      MotionPreference.system when scope.systemReducedMotion => '系统要求减少动效',
      _ => null,
    };
    return [
      AppSettingsRow(
        key: ValueKey('page-motion-${settings.preference.name}'),
        icon: Icons.animation_outlined,
        title: '动效',
        subtitle: note,
        enabled: !settings.saving,
        trailing: _selectionValue(_motionLabel(settings.preference)),
        onTap: settings.saving ? null : () => _chooseMotion(scope),
      ),
      _rowDivider,
      AppSettingsRow(
        key: const Key('page-motion-style'),
        icon: Icons.open_in_new,
        title: '页面切换',
        trailing: _selectionValue(MotionStyleSheet.label(settings.pageStyle)),
        enabled: !settings.saving,
        onTap: () => showAdaptiveSheet<void>(
          context: context,
          builder: (_) => MotionStyleSheet(settings: settings),
        ),
      ),
      _rowDivider,
      AppSettingsRow(
        key: const Key('open-subpages-in-pane'),
        icon: Icons.view_sidebar_outlined,
        title: '以分页打开子页面',
        subtitle: '平板与大屏使用可调的右侧工作区',
        enabled: !settings.saving,
        trailing: Switch(
          value: settings.openSubpagesInPane,
          onChanged: settings.saving ? null : settings.selectOpenSubpagesInPane,
        ),
        onTap: settings.saving
            ? null
            : () => settings.selectOpenSubpagesInPane(
                !settings.openSubpagesInPane,
              ),
      ),
      if (settings.error case final error?) ...[
        _rowDivider,
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            AppMetrics.spaceSm,
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
          ),
          child: Text(
            error,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.appColors.error),
          ),
        ),
      ],
    ];
  }

  Widget _selectionValue(String value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: Theme.of(context).textTheme.bodyMedium),
      const SizedBox(width: AppMetrics.spaceXs),
      Icon(
        Icons.chevron_right,
        size: AppMetrics.iconMd,
        color: context.appColors.textSecondary,
      ),
    ],
  );

  String _motionLabel(MotionPreference preference) => switch (preference) {
    MotionPreference.system => '跟随系统',
    MotionPreference.full => '开启动效',
    MotionPreference.reduced => '减少动效',
  };

  Future<void> _chooseMotion(MotionSettingsScope scope) =>
      showAdaptiveSheet<void>(
        context: context,
        builder: (_) => MotionPreferencesSheet(settings: scope.settings),
      );

  Widget _buildPermissionSection(BuildContext context) {
    final capabilities = _capabilities;
    final platform = capabilities?.platform;
    final supported =
        platform == DevicePlatform.android ||
        platform == DevicePlatform.windows;
    final needsNotifications = capabilities?.notifications == false;
    final needsExactAlarms =
        platform == DevicePlatform.android &&
        capabilities?.exactAlarms == false;
    final needsExecutionChannel = capabilities?.executionNotifications == false;
    final unknownPermission =
        capabilities?.notifications == null ||
        (platform == DevicePlatform.android &&
            capabilities?.exactAlarms == null);
    // Windows 当前不初始化提醒服务；入口必须显示只读说明，不能留下死按钮。
    final windowsUnavailable =
        platform == DevicePlatform.windows && widget.notifications == null;
    final String title;
    String? description;
    final IconData icon;
    if (_capabilityError != null) {
      title = '暂时无法确认提醒权限';
      icon = Icons.info_outline;
    } else if (capabilities == null) {
      title = '正在读取提醒权限';
      icon = Icons.notifications_outlined;
    } else if (!supported) {
      title = '当前平台尚未接入系统提醒';
      icon = Icons.notifications_off_outlined;
} else if (windowsUnavailable) {
      title = 'Windows 提醒暂不支持';
      description = '当前版本未接入系统提醒';
      icon = Icons.notifications_off_outlined;
    } else if (platform == DevicePlatform.windows) {
      title = 'Windows 通知设置';
      icon = Icons.notifications_outlined;
    } else if (needsNotifications) {
      title = '开启系统通知';
      icon = Icons.notifications_off_outlined;
    } else if (needsExecutionChannel) {
      title = '执行状态通知已关闭';
      icon = Icons.notifications_off_outlined;
    } else if (unknownPermission) {
      title = '部分提醒权限无法查询';
      icon = Icons.info_outline;
    } else if (needsExactAlarms) {
      title = '准时提醒权限待开启';
      description = '固定任务提醒可能延迟';
      icon = Icons.alarm_outlined;
    } else {
      title = '提醒权限已就绪';
      icon = Icons.notifications_active_outlined;
    }

    final canRefresh =
        _capabilityError != null ||
        (capabilities != null &&
            platform == DevicePlatform.android &&
            unknownPermission);
    final Widget? summaryTrailing =
        platform == DevicePlatform.windows && !windowsUnavailable
        ? TextButton(
            key: const Key('windows-notification-settings'),
            onPressed: _openingSettings ? null : () => _settings(false),
            child: const Text('打开设置'),
          )
        : platform == DevicePlatform.android &&
              _capabilityError == null &&
              (needsNotifications || needsExecutionChannel)
        ? TextButton(
            key: const Key('grant-notifications'),
            onPressed: _openingSettings ? null : () => _settings(false),
            child: const Text('去设置'),
          )
        : _capabilityError == null && needsExactAlarms && !unknownPermission
        ? TextButton(
            key: const Key('grant-exact-alarms'),
            onPressed: _openingSettings ? null : () => _settings(true),
            child: const Text('去设置'),
          )
        : canRefresh
        ? TextButton(
            key: const Key('refresh-permissions'),
            onPressed: _querying ? null : _refresh,
            child: Text(_querying ? '读取中…' : '重新读取'),
          )
        : null;

    final rows = <Widget>[
      AppSettingsRow(
        icon: icon,
        title: title,
        subtitle: description,
        trailing: summaryTrailing,
      ),
    ];
    if (_capabilityError == null && supported) {
      if (needsExactAlarms &&
          (needsNotifications || needsExecutionChannel || unknownPermission)) {
        rows.add(_rowDivider);
        rows.add(
          AppSettingsRow(
            icon: Icons.alarm_outlined,
            title: '准时提醒权限',
            subtitle: '固定任务提醒可能延迟',
            trailing: TextButton(
              key: const Key('grant-exact-alarms'),
              onPressed: _openingSettings ? null : () => _settings(true),
              child: const Text('去设置'),
            ),
          ),
        );
      }
    }
    if ((platform == DevicePlatform.android ||
            platform == DevicePlatform.windows) &&
        !windowsUnavailable) {
      rows.add(_rowDivider);
      rows.add(
        AppSettingsRow(
          icon: Icons.notifications_active_outlined,
          title: platform == DevicePlatform.android ? '执行计时通知' : '执行状态通知',
          subtitle: capabilities?.islandSupported == true
              ? _islandDescription(capabilities)
              : null,
          trailing: widget.notifications == null
              ? null
              : TextButton(
                  key: const Key('notification-refresh'),
                  onPressed: _querying || _refreshingNotifications
                      ? null
                      : _refreshNotifications,
                  child: const Text('刷新'),
                ),
        ),
      );
    }
    if (platform == DevicePlatform.android) {
      rows.add(_rowDivider);
      rows.add(
        AppSettingsRow(
          key: const Key('settings-android-permission-manager'),
          icon: Icons.tune_rounded,
          title: '更多系统权限',
          subtitle: '悬浮助手和应用感知',
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _openAndroidPermissionManager,
        ),
      );
    }
    rows.add(_rowDivider);
    rows.addAll(_scheduleRows(context));
    return _section('提醒与权限', child: Column(children: rows));
  }

  List<Widget> _scheduleRows(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final service = widget.notifications;
    final platform = _capabilities?.platform;
    final canSchedule =
        service?.supportsScheduling == true &&
        (platform == DevicePlatform.android ||
            platform == DevicePlatform.windows);
    final windowsUnavailable =
        platform == DevicePlatform.windows && service == null;

    Widget row() => canSchedule
        ? AppSettingsRow(
            key: const Key('planned-reminder-setting'),
            icon: Icons.alarm_outlined,
            title: _reminderLabel(service!.reminderLeadMinutes),
            subtitle: platform == DevicePlatform.windows
                ? '应用关闭期间不会自动开始；无法撤销已安排的系统提醒'
                : '对未开始的固定任务生效',
            onTap: _savingScheduleSettings ? null : _chooseReminder,
          )
        : windowsUnavailable
        ? AppSettingsRow(
            key: const Key('planned-reminder-unavailable'),
            icon: Icons.alarm_off_outlined,
            title: '提前提醒',

            enabled: false,
          )
        : AppSettingsRow(
            icon: Icons.alarm_outlined,
            title: '提前提醒',
            subtitle:
                service == null &&
                    (platform == null ||
                        platform == DevicePlatform.android ||
                        platform == DevicePlatform.windows)
                ? '提醒服务尚未就绪，请稍后重试'
                : '当前平台无法配置提前提醒',
            enabled: false,
          );
    return [
      if (canSchedule)
        StreamBuilder<void>(
          stream: service!.settingsChanges,
          builder: (context, _) => row(),
        )
      else
        row(),
      if (_scheduleSettingsError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetrics.spaceLg,
            0,
            AppMetrics.spaceLg,
            AppMetrics.spaceMd,
          ),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _scheduleSettingsError!,
              style: text.bodyMedium?.copyWith(
                color: context.appColors.error,
              ),
            ),
          ),
        ),
    ];
  }

  Widget _buildBackupSection(BuildContext context) => _section(
    '数据',
    child: Column(
      children: [
        AppSettingsRow(
          key: const Key('settings-backup-entry'),
          icon: Icons.archive_outlined,
          title: '数据备份',
          subtitle: '导出任务、记录、附件与助手会话',
          onTap: () => openDetailPane<void>(
            context,
            label: '数据备份',
            builder: (_) =>
                DataBackupPage(backup: widget.backup, device: widget.device),
          ),
        ),
        if (widget.missionSync case final service?) ...[
          _rowDivider,
          AppSettingsRow(
            key: const Key('settings-mission-sync-entry'),
            icon: Icons.cloud_sync_outlined,
            title: '任务同步',
            subtitle: '手动上传并拉取任务',
            onTap: () => showAdaptiveSheet<void>(
              context: context,
              isDismissible: false,
              enableDrag: false,
              builder: (_) => MissionSyncSheet(service: service),
            ),
          ),
        ],
      ],
    ),
  );

  Future<void> _checkRelease() async {
    final checker = widget.releaseChecker;
    if (checker == null || _checkingForUpdate) return;
    setState(() {
      _checkingForUpdate = true;
      _availableRelease = null;
      _updateStatus = null;
    });
    try {
      final device = _capabilities ?? await widget.device.capabilities();
      final result = await checker.check(device);
      if (!mounted) return;
      setState(() {
        _availableRelease = result.update;
        _updateStatus = result.update != null
            ? '发现新版本 ${result.update!.version}（${result.update!.buildNumber}）'
            : result.published
            ? '当前已是可用的最新版本'
            : '当前平台和渠道暂无发布记录';
      });
    } on MissionSyncException catch (error) {
      if (mounted) setState(() => _updateStatus = error.message);
    } catch (_) {
      if (mounted) setState(() => _updateStatus = '暂时无法检查更新，请重试');
    } finally {
      if (mounted) setState(() => _checkingForUpdate = false);
    }
  }

  Future<void> _openRelease(AvailableRelease release) async {
    try {
      if (await launchUrl(
        release.downloadUrl,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // 当系统没有可用的链接处理器时展示反馈。
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开更新链接')));
    }
  }

  Widget _buildAboutSection(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final release = _availableRelease;
    return _section(
      '更多',
      child: Column(
        children: [
          AppSettingsRow(
            key: const Key('settings-onboarding-entry'),
            icon: Icons.auto_stories_outlined,
            title: '使用引导',
            onTap: () => openDetailPane<void>(
              context,
              label: '使用引导',
              builder: (routeContext) => OnboardingPage(
                onFinish: () async {
                  Navigator.of(routeContext).pop();
                  return true;
                },
              ),
            ),
          ),
          _rowDivider,
          AppSettingsRow(
            key: const Key('about-toggle'),
            icon: Icons.info_outline,
            title: '关于 MissionBook',
            subtitle: _capabilities?.version ?? '版本读取中…',
            onTap: () => openDetailPane<void>(
              context,
              label: '关于 MissionBook',
              builder: (_) => AboutPage(version: _capabilities?.version),
            ),
          ),
          if (widget.releaseChecker != null) ...[
            _rowDivider,
            AppSettingsRow(
              key: const Key('check-app-update'),
              icon: Icons.system_update_outlined,
              title: '检查更新',
              trailing: TextButton(
                onPressed: _checkingForUpdate ? null : _checkRelease,
                child: Text(_checkingForUpdate ? '检查中…' : '刷新'),
              ),
              onTap: _checkingForUpdate ? null : _checkRelease,
            ),
            if (_updateStatus != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppMetrics.spaceLg,
                  0,
                  AppMetrics.spaceLg,
                  AppMetrics.spaceMd,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(_updateStatus!, style: text.bodyMedium),
                    ),
                    if (release != null) ...[
                      if (release.notes case final notes?
                          when notes.trim().isNotEmpty)
                        Text(notes, style: text.bodyMedium),
                      if (release.sha256 case final hash?)
                        SelectableText('SHA-256 $hash', style: text.bodySmall),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: () => _openRelease(release),
                          child: Text(kIsWeb ? '打开新版网页' : '打开下载链接'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _islandDescription(DeviceCapabilities? capabilities) {
    if (capabilities == null) return '正在查询超级岛能力…';
    if (capabilities.islandSupported == false) {
      return '当前系统未提供小米超级岛，使用普通通知。';
    }
    if (capabilities.islandSupported == true) {
      if (capabilities.focusConfigured == false) {
        return '超级岛待平台开通，使用普通通知';
      }
      if (capabilities.focusPermission == false) {
        return '超级岛焦点通知未授权';
      }
      if (capabilities.focusPermission == true) {
        return '超级岛已就绪';
      }
      return '超级岛权限未知';
    }
    return '当前平台无法确认小米超级岛能力。';
  }
}
