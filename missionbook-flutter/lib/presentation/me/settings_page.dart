import '../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/backup/backup_service.dart';
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/release_check.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/errors/user_error_message.dart';
import '../../application/notifications/app_notification_service.dart';
import '../../application/settings/app_settings_index.dart';
import '../../application/settings/appearance_settings.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/settings/assistant_settings_page.dart';
import '../motion/app_motion_widgets.dart';
import '../onboarding/android_permission_setup_sheet.dart';
import '../onboarding/onboarding_page.dart';
import '../theme/app_settings_scopes.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_menu.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_top_bar.dart';
import 'about_page.dart';
import 'appearance_preferences_sheets.dart';
import 'cloud_account_page.dart';
import 'data_backup_page.dart';
import 'data_management_page.dart';
import 'release_dialog.dart';
import 'sync_center_page.dart';
import 'widget_appearance_editor.dart';

/// 设置目录与搜索结果复用同一份可用入口，搜索不另行实现导航。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.device,
    required this.backup,
    this.notifications,
    this.releaseChecker,
    this.cloudAccount,
    this.snapshotSync,
    this.dataManagement,
  });
  final AppDevice device;
  final BackupExporter backup;
  final AppNotificationService? notifications;
  final ReleaseChecker? releaseChecker;
  final CloudAccountController? cloudAccount;
  final SnapshotSyncService? snapshotSync;
  final DataManagementService? dataManagement;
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
  final TextEditingController _searchController = TextEditingController();
  bool _searching = false;
  String _searchQuery = '';

  void _message(String text) => showAppNotice(context, text);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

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
        _message(_capabilityError ?? '已刷新通知状态，送达情况请在系统通知栏确认');
      }
    } catch (_) {
      if (mounted) {
        _message('通知更新失败，请检查权限后重试');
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

  Future<void> _openAndroidPermissionManager() => showAppBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => AndroidPermissionSetupSheet(),
  );

  @override
  void dispose() {
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _chooseReminder() async {
    final service = widget.notifications;
    if (service == null || _savingScheduleSettings) return;
    final minutes = await showAdaptiveSheet<int>(
      adaptToPlatform: true,
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: AppMetrics.dialogBottomPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AppDialogHeader(
                title: Text('计划任务提醒时间'),
                bottomGap: AppMetrics.spaceSm,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal:
                      AppMetrics.dialogHorizontalPadding -
                      AppMetrics.rowHorizontalInset,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final value in [-1, 0, 5, 10, 15, 30, 60])
                      Padding(
                        padding: AppMetrics.menuItemMargin,
                        child: Material(
                          color: service.reminderLeadMinutes == value
                              ? context.appColors.primarySoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(
                            AppMetrics.radiusMd,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            key: Key('reminder-minutes-$value'),
                            title: AppMenuLabel(
                              label: _reminderLabel(value),
                              selected: service.reminderLeadMinutes == value,
                            ),
                            selected: service.reminderLeadMinutes == value,
                            onTap: () => Navigator.pop(sheetContext, value),
                          ),
                        ),
                      ),
                  ],
                ),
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
    final assistant = AssistantScope.maybeOf(context);
    final searching = _searchQuery.trim().isNotEmpty;
    return Scaffold(
      appBar: AppTopBar(
        title: '设置',
        maxContentWidth: AppLayout.settingsMaxWidth,
        actions: [
          IconButton(
            key: const Key('settings-search-toggle'),
            tooltip: _searching ? '关闭搜索' : '搜索设置',
            icon: Icon(
              _searching ? Icons.close_rounded : Icons.search_rounded,
              size: AppMetrics.iconMd,
            ),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) {
                  _searchController.clear();
                  _searchQuery = '';
                }
              });
            },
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
            child: Column(
              children: [
                if (_searching)
                  Padding(
                    padding: AppLayout.pagePadding(context).copyWith(bottom: 0),
                    child: _buildSearchBar(context),
                  ),
                Expanded(
                  child: ListView(
                    key: ValueKey(searching),
                    padding: AppLayout.pagePadding(context),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      if (searching && assistant != null)
                        ListenableBuilder(
                          listenable: assistant.controller,
                          builder: (context, _) =>
                              _settingsGrid(context, assistant, searching),
                        )
                      else
                        _settingsGrid(context, assistant, searching),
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

  Widget _buildSearchBar(BuildContext context) => AppSearchField(
    fieldKey: const Key('settings-search-field'),
    clearKey: const Key('settings-search-clear'),
    controller: _searchController,
    autofocus: true,
    hintText: '搜索设置',
    onChanged: (value) => setState(() => _searchQuery = value),
    onClear: () {
      _searchController.clear();
      setState(() => _searchQuery = '');
    },
  );

  Widget _settingsGrid(
    BuildContext context,
    AssistantScope? assistant,
    bool searching,
  ) {
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final rows = <AppSettingEntryId, Widget>{
      if (assistant != null)
        AppSettingEntryId.assistantGeneral: AppSettingsRow.link(
          context,
          AppSettingEntryId.assistantGeneral,
          key: const Key('settings-assistant-entry'),
          icon: Icons.auto_awesome_outlined,
          help: '模型、语音、操作权限与自动化',
          builder: (_) => AssistantSettingsPage(
            controller: assistant.controller,
            development: assistant.development,
          ),
        ),
      ..._appearanceRows(context, searching),
      ..._dataRows(context),
      AppSettingEntryId.permissions: _permissionRows(context),
      if (android) ...{
        AppSettingEntryId.todayWidget: AppSettingsRow.link(
          context,
          AppSettingEntryId.todayWidget,
          key: const Key('settings-today-widget-entry'),
          icon: Icons.widgets_outlined,
          maxWidth: AppLayout.widgetSettingsMaxWidth,
          builder: (_) => const TodayWidgetSettingsPage(),
        ),
        AppSettingEntryId.usageWidget: AppSettingsRow.link(
          context,
          AppSettingEntryId.usageWidget,
          key: const Key('settings-usage-widget-entry'),
          icon: Icons.insights_outlined,
          maxWidth: AppLayout.widgetSettingsMaxWidth,
          builder: (_) => const UsageWidgetSettingsPage(),
        ),
      },
      ..._aboutRows(context),
      if (searching && assistant != null)
        ...assistantSettingRows(
          context,
          controller: assistant.controller,
          development: assistant.development,
        ),
    };
    if (!searching) {
      return AppSettingsGrid(
        minColumnWidth: 420,
        children: groupedSettingRows(rows),
      );
    }
    final hits = searchAppSettings(
      _searchQuery,
      hasAssistant: assistant != null,
      hasCloud: widget.cloudAccount != null,
      hasDataManagement: widget.dataManagement != null,
      isAndroid: android,
      available: rows.keys.toSet(),
    );
    if (hits.isEmpty) {
      return AppSectionCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceLg),
          child: Text(
            '未找到与「${_searchQuery.trim()}」相关的设置，试试同步、备份、模型或权限。',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
      );
    }
    return AppSettingsGrid(
      minColumnWidth: 420,
      children: groupedSettingRows({
        for (final hit in hits)
          hit.entry.id: KeyedSubtree(
            key: Key('settings-search-hit-${hit.entry.id.name}'),
            child: rows[hit.entry.id]!,
          ),
      }),
    );
  }

  Map<AppSettingEntryId, Widget> _dataRows(BuildContext context) {
    final account = widget.cloudAccount;
    final sync = widget.snapshotSync;
    final management = widget.dataManagement;
    return {
      if (account != null)
        AppSettingEntryId.cloudAccount: ListenableBuilder(
          listenable: account,
          builder: (context, _) => AppSettingsRow.link(
            context,
            AppSettingEntryId.cloudAccount,
            key: const Key('settings-cloud-account-entry'),
            icon: Icons.account_circle_outlined,
            value: account.currentUser?.displayName ?? '未登录',
            builder: (_) => CloudAccountPage(
              account: account,
              snapshotSync: sync,
              dataManagement: management,
              backup: widget.backup,
              device: widget.device,
            ),
          ),
        ),
      if (account != null && sync != null)
        AppSettingEntryId.cloudSync: ListenableBuilder(
          listenable: Listenable.merge([account, sync]),
          builder: (context, _) => AppSettingsRow.link(
            context,
            AppSettingEntryId.cloudSync,
            key: const Key('settings-sync-center-entry'),
            icon: Icons.cloud_sync_outlined,
            value: !account.isSignedIn
                ? '未登录'
                : !account.syncEnabledForCurrentDevice
                ? '本机未授权'
                : sync.conflictCount > 0
                ? '待处理冲突 ${sync.conflictCount} 项'
                : sync.preferences.scope.summaryLabel,
            maxWidth: AppLayout.settingsFormMaxWidth,
            builder: (_) => SyncCenterPage(
              service: sync,
              account: account,
              dataManagement: management,
              backup: widget.backup,
              device: widget.device,
            ),
          ),
        ),
      AppSettingEntryId.dataBackup: AppSettingsRow.link(
        context,
        AppSettingEntryId.dataBackup,
        key: const Key('settings-backup-entry'),
        icon: Icons.archive_outlined,
        builder: (_) =>
            DataBackupPage(backup: widget.backup, device: widget.device),
      ),
      if (management != null)
        AppSettingEntryId.dataManagement: AppSettingsRow.link(
          context,
          AppSettingEntryId.dataManagement,
          key: const Key('settings-storage-entry'),
          icon: Icons.storage_rounded,
          builder: (_) => DataManagementPage(
            service: management,
            account: account,
            snapshotSync: sync,
            backup: widget.backup,
            device: widget.device,
          ),
        ),
    };
  }

  Map<AppSettingEntryId, Widget> _appearanceRows(
    BuildContext context,
    bool searching,
  ) {
    final theme = ThemeSettingsScope.maybeOf(context)?.settings;
    final scale = UiScaleSettingsScope.maybeOf(context)?.settings;
    final motionScope = MotionSettingsScope.maybeOf(context);
    final motion = motionScope?.settings;
    final rows = <AppSettingEntryId, Widget>{};
    void choice(
      AppSettingEntryId id,
      Key key,
      IconData icon,
      String value,
      bool saving,
      WidgetBuilder builder, {
      String? help,
      String? error,
    }) {
      final row = AppSettingsRow(
        key: key,
        icon: icon,
        title: id.entry.title,
        value: value,
        help: help,
        enabled: !saving,
        onTap: saving
            ? null
            : () => showAdaptiveSheet<void>(
                adaptToPlatform: true,
                context: context,
                builder: builder,
              ),
      );
      rows[id] = error == null
          ? row
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row,
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceLg,
                    vertical: AppMetrics.spaceSm,
                  ),
                  child: Text(
                    error,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                ),
              ],
            );
    }

    if (theme != null) {
      choice(
        AppSettingEntryId.appearance,
        ValueKey('app-theme-${theme.preference.name}'),
        Icons.brightness_6_outlined,
        ThemePreferencesSheet.label(theme.preference),
        theme.saving,
        (_) => ThemePreferencesSheet(settings: theme),
        help: theme.preference == ThemePreference.system
            ? '系统当前为${MediaQuery.platformBrightnessOf(context) == Brightness.dark ? '深色' : '浅色'}'
            : null,
        error: theme.error,
      );
    }
    if (scale != null) {
      choice(
        AppSettingEntryId.uiScale,
        const Key('app-ui-scale'),
        Icons.aspect_ratio_outlined,
        UiScalePreferencesSheet.label(scale.preference),
        scale.saving,
        (_) => UiScalePreferencesSheet(settings: scale),
        help: '小更紧凑，高更宽松',
      );
    }
    if (motion != null) {
      choice(
        AppSettingEntryId.motion,
        ValueKey('page-motion-${motion.preference.name}'),
        Icons.animation_outlined,
        MotionPreferencesSheet.label(motion.preference),
        motion.saving,
        (_) => MotionOptionsSheet(settings: motion),
        help:
            motion.preference == MotionPreference.system &&
                motionScope!.systemReducedMotion
            ? '系统要求减少动效'
            : '设置动效强度、动画曲线和页面切换',
        error: motion.error,
      );
      if (searching) {
        choice(
          AppSettingEntryId.motionCurve,
          const Key('page-motion-curve'),
          Icons.show_chart_rounded,
          MotionCurveSheet.label(motion.curveStyle),
          motion.saving,
          (_) =>
              MotionOptionsSheet(settings: motion, initialTab: MotionTab.curve),
        );
        choice(
          AppSettingEntryId.pageStyle,
          const Key('page-motion-style'),
          Icons.open_in_new,
          MotionStyleSheet.label(motion.pageStyle),
          motion.saving,
          (_) => MotionOptionsSheet(
            settings: motion,
            initialTab: MotionTab.transition,
          ),
        );
      }
      const pane = AppSettingEntryId.openSubpagesInPane;
      rows[pane] = AppSettingsRow.toggle(
        key: const Key('open-subpages-in-pane'),
        icon: Icons.view_sidebar_outlined,
        title: pane.entry.title,
        help: pane.entry.subtitle,
        checked: motion.openSubpagesInPane,
        onChanged: motion.saving ? null : motion.selectOpenSubpagesInPane,
      );
    }
    return rows;
  }

  Widget _permissionRows(BuildContext context) {
    final capabilities = _capabilities;
    final platform = capabilities?.platform;
    final windowsUnavailable =
        platform == DevicePlatform.windows && widget.notifications == null;
    final rows = <Widget>[];

    Widget retry() => TextButton(
      key: const Key('refresh-permissions'),
      onPressed: _querying ? null : _refresh,
      child: Text(_querying ? '读取中…' : '重新读取'),
    );
    Widget settingsButton(String key, {bool exactAlarms = false}) => TextButton(
      key: Key(key),
      onPressed: _openingSettings ? null : () => _settings(exactAlarms),
      child: Text(platform == DevicePlatform.windows ? '打开设置' : '去设置'),
    );

    if (_capabilityError != null) {
      rows.add(
        AppSettingsRow(
          icon: Icons.info_outline,
          title: '暂时无法确认提醒权限',
          help: _capabilityError,
          trailing: retry(),
        ),
      );
    } else if (capabilities == null) {
      rows.add(
        const AppSettingsRow(
          icon: Icons.notifications_outlined,
          title: '正在读取提醒权限',
        ),
      );
    } else if (windowsUnavailable) {
      rows.add(
        const AppSettingsRow(
          icon: Icons.notifications_off_outlined,
          title: 'Windows 提醒暂不支持',
          help: '当前系统提醒服务不可用',
        ),
      );
    } else if (platform == DevicePlatform.windows) {
      rows.add(
        AppSettingsRow(
          icon: Icons.notifications_outlined,
          title: 'Windows 通知设置',
          trailing: settingsButton('windows-notification-settings'),
        ),
      );
    } else if (platform == DevicePlatform.android) {
      final disabled = capabilities.notifications == false;
      if (disabled || capabilities.executionNotifications == false) {
        rows.add(
          AppSettingsRow(
            icon: Icons.notifications_off_outlined,
            title: disabled ? '开启系统通知' : '执行状态通知已关闭',
            trailing: settingsButton('grant-notifications'),
          ),
        );
      } else if (capabilities.notifications == null ||
          capabilities.exactAlarms == null) {
        rows.add(
          AppSettingsRow(
            icon: Icons.info_outline,
            title: '部分提醒权限无法查询',
            trailing: retry(),
          ),
        );
      }
      if (capabilities.exactAlarms == false) {
        rows.add(
          AppSettingsRow(
            icon: Icons.alarm_outlined,
            title: rows.isEmpty ? '准时提醒权限待开启' : '准时提醒权限',
            help: '固定任务提醒可能延迟',
            trailing: settingsButton('grant-exact-alarms', exactAlarms: true),
          ),
        );
      }
      if (rows.isEmpty) {
        rows.add(
          const AppSettingsRow(
            icon: Icons.notifications_active_outlined,
            title: '提醒权限已就绪',
          ),
        );
      }
    } else {
      rows.add(
        const AppSettingsRow(
          icon: Icons.notifications_off_outlined,
          title: '当前平台尚未接入系统提醒',
        ),
      );
    }
    if ((platform == DevicePlatform.android ||
            platform == DevicePlatform.windows) &&
        (widget.notifications != null ||
            capabilities?.islandSupported == true)) {
      rows.add(
        AppSettingsRow(
          icon: Icons.notifications_active_outlined,
          title: platform == DevicePlatform.android ? '执行计时通知' : '执行状态通知',
          help: capabilities?.islandSupported == true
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
      rows.add(
        AppSettingsRow(
          key: const Key('settings-android-permission-manager'),
          icon: Icons.tune_rounded,
          title: '更多系统权限',
          help: '悬浮助手和应用感知',
          onTap: _openAndroidPermissionManager,
        ),
      );
    }
    rows.addAll(_scheduleRows(context));
    return AppSettingsCardColumn(children: rows);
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
            title: '提前提醒',
            value: _reminderLabel(service!.reminderLeadMinutes),
            help: platform == DevicePlatform.windows
                ? '应用关闭期间不会自动开始；无法撤销已安排的系统提醒'
                : '对未开始的固定任务生效',
            onTap: _savingScheduleSettings ? null : _chooseReminder,
          )
        : windowsUnavailable
        ? const AppSettingsRow(
            key: Key('planned-reminder-unavailable'),
            icon: Icons.alarm_off_outlined,
            title: '提前提醒',
            help: '当前平台暂不支持提前提醒',
            enabled: false,
          )
        : AppSettingsRow(
            icon: Icons.alarm_outlined,
            title: '提前提醒',
            value: service == null && platform == DevicePlatform.android
                ? '未就绪'
                : null,
            help:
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
              style: text.bodyMedium?.copyWith(color: context.appColors.error),
            ),
          ),
        ),
    ];
  }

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
      if (kIsWeb) {
        if (mounted) {
          setState(() {
            _checkingForUpdate = false;
            _updateStatus = '网页端会自动使用最新版本，无需手动安装包';
          });
        }
        return;
      }
      final result = await checker.check(device);
      if (!mounted) return;
      setState(() {
        _checkingForUpdate = false;
        _availableRelease = result.update;
        _updateStatus = result.update != null
            ? '发现新版本 ${result.update!.version}（${result.update!.buildNumber}）'
            : result.published
            ? '当前已是可用的最新版本'
            : '当前平台和渠道暂无发布记录';
      });
      if (result.update != null &&
          checker is ReleaseManager &&
          checker.store != null) {
        await showReleaseDialog(context, checker, result.update!);
      }
    } on CloudServiceException catch (error) {
      if (mounted) setState(() => _updateStatus = error.message);
    } catch (_) {
      if (mounted) setState(() => _updateStatus = '暂时无法检查更新，请重试');
    } finally {
      if (mounted && _checkingForUpdate) {
        setState(() => _checkingForUpdate = false);
      }
    }
  }

  Future<void> _openRelease(AvailableRelease release) async {
    final manager = widget.releaseChecker;
    if (manager is ReleaseManager && manager.store != null) {
      return showReleaseDialog(context, manager, release);
    }
    try {
      if (await launchUrl(
        release.downloadUrl,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // 无可用链接处理器时退回提示。
    }
    if (mounted) {
      _message('无法打开更新链接');
    }
  }

  Map<AppSettingEntryId, Widget> _aboutRows(BuildContext context) {
    final checker = widget.releaseChecker;
    return {
      AppSettingEntryId.onboarding: AppSettingsRow.link(
        context,
        AppSettingEntryId.onboarding,
        key: const Key('settings-onboarding-entry'),
        icon: Icons.auto_stories_outlined,
        help: '',
        builder: (routeContext) => OnboardingPage(
          onFinish: () async {
            Navigator.of(routeContext).pop();
            return true;
          },
        ),
      ),
      AppSettingEntryId.about: AppSettingsRow.link(
        context,
        AppSettingEntryId.about,
        key: const Key('about-toggle'),
        icon: Icons.info_outline,
        help: '',
        value: _capabilities?.version ?? (_querying ? '版本读取中…' : '版本未知'),
        builder: (_) => AboutPage(version: _capabilities?.version),
      ),
      if (checker != null) AppSettingEntryId.checkUpdate: _updateRow(checker),
      if (checker is ReleaseSource)
        AppSettingEntryId.releaseHistory: AppSettingsRow(
          icon: Icons.history_outlined,
          title: AppSettingEntryId.releaseHistory.entry.title,
          onTap: () => showAppDialog<void>(
            context: context,
            builder: (_) =>
                ReleaseHistoryDialog(source: checker, device: widget.device),
          ),
        ),
    };
  }

  Widget _updateRow(ReleaseChecker checker) {
    final text = Theme.of(context).textTheme;
    final release = _availableRelease;
    final inApp = checker is ReleaseManager && checker.store != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsRow(
          key: const Key('check-app-update'),
          icon: Icons.system_update_outlined,
          title: AppSettingEntryId.checkUpdate.entry.title,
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
                      child: Text(
                        inApp
                            ? '查看更新'
                            : kIsWeb
                            ? '打开新版网页'
                            : '打开下载链接',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  String _islandDescription(DeviceCapabilities? capabilities) {
    if (capabilities == null) return '正在查询超级岛能力…';
    if (capabilities.islandSupported == false) {
      return '当前系统未提供小米超级岛，使用普通通知。';
    }
    if (capabilities.islandSupported != true) return '当前平台无法确认小米超级岛能力。';
    if (capabilities.focusConfigured == false) return '超级岛待平台开通，使用普通通知';
    return switch (capabilities.focusPermission) {
      false => '超级岛焦点通知未授权',
      true => '超级岛已就绪',
      null => '超级岛权限未知',
    };
  }
}
