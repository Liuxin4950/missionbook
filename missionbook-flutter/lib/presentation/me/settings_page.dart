import '../../application/errors/user_error_message.dart';
import '../../application/settings/appearance_settings.dart';
import '../motion/app_motion_widgets.dart';
import '../theme/app_settings_scopes.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/release_check.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/cloud/data_management.dart';
import '../../application/notifications/app_notification_service.dart';
import '../widgets/app_sheets.dart';
import '../widgets/app_menu.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import 'cloud_account_page.dart';
import 'data_backup_page.dart';
import 'data_management_page.dart';
import 'sync_center_page.dart';
import 'appearance_preferences_sheets.dart';
import 'widget_appearance_editor.dart';
import 'about_page.dart';
import 'release_dialog.dart';
import '../onboarding/onboarding_page.dart';
import '../onboarding/android_permission_setup_sheet.dart';
import '../assistant/entry/assistant_scope.dart';
import '../assistant/settings/assistant_settings_page.dart';

import '../../application/backup/backup_service.dart';
import '../../application/settings/app_settings_index.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../assistant/settings/assistant_call_settings_page.dart';
import '../assistant/settings/assistant_execution_settings_page.dart';
import '../assistant/settings/assistant_model_settings_page.dart';
import '../assistant/settings/assistant_speech_settings_page.dart';
import '../assistant/settings/assistant_supervision_page.dart';
import '../assistant/settings/assistant_voice_output_settings_page.dart';
import '../assistant/settings/development_mode_settings_page.dart';
import '../assistant/settings/planning_schedules_page.dart';
import '../assistant/settings/planning_skills_page.dart';
import '../records/analysis/analysis_settings_page.dart';
import '../records/settings/memory_page.dart';
import '../records/settings/web_settings_page.dart';
import '../records/shared/record_shared.dart';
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

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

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
        _message('已刷新通知状态，送达情况请在系统通知栏确认');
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

  Future<void> _openAndroidPermissionManager() => showModalBottomSheet<void>(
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
                  title: AppMenuLabel(
                    label: _reminderLabel(value),
                    selected: service.reminderLeadMinutes == value,
                  ),
                  selected: service.reminderLeadMinutes == value,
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
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                if (_searching) ...[
                  _buildSearchBar(context),
                  const SizedBox(height: AppMetrics.spaceMd),
                ],
                if (_searching && _searchQuery.trim().isNotEmpty)
                  _buildSearchResults(
                    context,
                    motion: motion,
                    themeSettings: themeSettings,
                    uiScale: uiScale,
                    showTodayWidget: showTodayWidget,
                  )
                else
                  AppSettingsGrid(
                    minColumnWidth: 420,
                    children: [
                      _buildAssistantAndDataSection(context),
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

  Widget _buildSearchBar(BuildContext context) {
    final colors = context.appColors;
    return TextField(
      key: const Key('settings-search-field'),
      controller: _searchController,
      autofocus: true,
      textInputAction: TextInputAction.search,
      onChanged: (value) => setState(() => _searchQuery = value),
      decoration: InputDecoration(
        hintText: '搜索全局设置、云端同步、模型或音色…',
        prefixIcon: Icon(
          Icons.search_rounded,
          size: AppMetrics.iconMd,
          color: colors.textSecondary,
        ),
        suffixIcon: _searchQuery.isEmpty
            ? null
            : IconButton(
                key: const Key('settings-search-clear'),
                tooltip: '清空搜索',
                icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              ),
      ),
    );
  }

  Widget _buildSearchResults(
    BuildContext context, {
    required MotionSettingsScope? motion,
    required ThemeSettingsScope? themeSettings,
    required UiScaleSettingsScope? uiScale,
    required bool showTodayWidget,
  }) {
    final scope = AssistantScope.maybeOf(context);
    final records = RecordScope.maybeOf(context);
    final hits = searchAppSettings(
      _searchQuery,
      hasAssistant: scope != null,
      hasCloud: widget.cloudAccount != null,
      hasDataManagement: widget.dataManagement != null,
      isAndroid: showTodayWidget,
    ).where((hit) => _canOpenEntry(hit.entry.id, scope, records)).toList();

    if (hits.isEmpty) {
      final colors = context.appColors;
      return AppSectionCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceLg),
          child: Text(
            '未找到与「${_searchQuery.trim()}」相关的设置项，试试搜索同步、备份、模型、音色或权限。',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
        ),
      );
    }

    return AppSettingsSection(
      title: '搜索结果（${hits.length}）',
      padding: EdgeInsets.zero,
      child: AppSettingsCardColumn(
        children: [
          for (final hit in hits)
            AppSettingsRow(
              key: Key('settings-search-hit-${hit.entry.id.name}'),
              icon: _entryIcon(hit.entry.id),
              title: hit.entry.title,
              help: '${hit.entry.group} · ${hit.entry.subtitle}',
              onTap: () => _openSettingEntry(
                hit.entry.id,
                motion: motion,
                themeSettings: themeSettings,
                uiScale: uiScale,
              ),
            ),
        ],
      ),
    );
  }

  bool _canOpenEntry(
    AppSettingEntryId id,
    AssistantScope? scope,
    RecordScope? records,
  ) => switch (id) {
    AppSettingEntryId.cloudSync =>
      widget.cloudAccount != null && widget.snapshotSync != null,
    AppSettingEntryId.cloudAccount => widget.cloudAccount != null,
    AppSettingEntryId.dataManagement => widget.dataManagement != null,
    AppSettingEntryId.assistantSchedules =>
      scope?.controller.planningSchedules != null,
    AppSettingEntryId.assistantSupervision =>
      scope?.controller.proactivePolicy != null,
    AppSettingEntryId.assistantDevelopment => scope?.development != null,
    AppSettingEntryId.assistantMemory => records != null,
    AppSettingEntryId.assistantWebSearch => records?.web != null,
    AppSettingEntryId.assistantAutoAnalysis => records != null,
    _ => true,
  };

  IconData _entryIcon(AppSettingEntryId id) => switch (id) {
    AppSettingEntryId.cloudSync => Icons.cloud_sync_outlined,
    AppSettingEntryId.cloudAccount => Icons.account_circle_outlined,
    AppSettingEntryId.dataBackup => Icons.archive_outlined,
    AppSettingEntryId.dataManagement => Icons.storage_rounded,
    AppSettingEntryId.assistantGeneral => Icons.auto_awesome_outlined,
    AppSettingEntryId.assistantModels => Icons.auto_awesome_outlined,
    AppSettingEntryId.assistantExecution => Icons.tune_outlined,
    AppSettingEntryId.assistantSkills => Icons.menu_book_outlined,
    AppSettingEntryId.assistantSchedules => Icons.schedule_send_outlined,
    AppSettingEntryId.assistantSpeechInput => Icons.mic_outlined,
    AppSettingEntryId.assistantVoiceOutput => Icons.record_voice_over_outlined,
    AppSettingEntryId.assistantVoiceCall => Icons.phone_in_talk_outlined,
    AppSettingEntryId.assistantMemory => Icons.psychology_outlined,
    AppSettingEntryId.assistantWebSearch => Icons.travel_explore,
    AppSettingEntryId.assistantAutoAnalysis => Icons.auto_awesome_outlined,
    AppSettingEntryId.assistantSupervision => Icons.visibility_outlined,
    AppSettingEntryId.assistantDevelopment => Icons.code_rounded,
    AppSettingEntryId.appearance => Icons.brightness_6_outlined,
    AppSettingEntryId.uiScale => Icons.aspect_ratio_outlined,
    AppSettingEntryId.motion => Icons.animation_outlined,
    AppSettingEntryId.todayWidget => Icons.widgets_outlined,
    AppSettingEntryId.usageWidget => Icons.insights_outlined,
    AppSettingEntryId.permissions => Icons.notifications_outlined,
    AppSettingEntryId.about => Icons.info_outline,
  };

  void _openSettingEntry(
    AppSettingEntryId id, {
    required MotionSettingsScope? motion,
    required ThemeSettingsScope? themeSettings,
    required UiScaleSettingsScope? uiScale,
  }) {
    final scope = AssistantScope.maybeOf(context);
    switch (id) {
      case AppSettingEntryId.cloudSync:
        final account = widget.cloudAccount;
        final sync = widget.snapshotSync;
        if (account == null || sync == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '云端同步',
            maxWidth: AppLayout.settingsFormMaxWidth,
            builder: (_) => SyncCenterPage(
              service: sync,
              account: account,
              dataManagement: widget.dataManagement,
              backup: widget.backup,
              device: widget.device,
            ),
          ),
        );
      case AppSettingEntryId.cloudAccount:
        final account = widget.cloudAccount;
        if (account == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '云端账号与设备',
            builder: (_) => CloudAccountPage(
              account: account,
              snapshotSync: widget.snapshotSync,
              dataManagement: widget.dataManagement,
              backup: widget.backup,
              device: widget.device,
            ),
          ),
        );
      case AppSettingEntryId.dataBackup:
        unawaited(
          openDetailPane<void>(
            context,
            label: '数据备份',
            builder: (_) =>
                DataBackupPage(backup: widget.backup, device: widget.device),
          ),
        );
      case AppSettingEntryId.dataManagement:
        final management = widget.dataManagement;
        if (management == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '数据管理',
            builder: (_) => DataManagementPage(
              service: management,
              account: widget.cloudAccount,
              snapshotSync: widget.snapshotSync,
              backup: widget.backup,
              device: widget.device,
            ),
          ),
        );
      case AppSettingEntryId.assistantGeneral:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '助手设置',
            builder: (_) => AssistantSettingsPage(
              controller: scope.controller,
              development: scope.development,
            ),
          ),
        );
      case AppSettingEntryId.assistantModels:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: 'AI 模型',
            builder: (_) =>
                AssistantModelSettingsPage(controller: scope.controller),
          ),
        );
      case AppSettingEntryId.assistantExecution:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '执行循环与上下文',
            builder: (_) =>
                AssistantExecutionSettingsPage(controller: scope.controller),
          ),
        );
      case AppSettingEntryId.assistantSkills:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '规划技能',
            builder: (_) =>
                PlanningSkillsPage(catalog: scope.controller.skills),
          ),
        );
      case AppSettingEntryId.assistantSchedules:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '定时任务',
            builder: (_) => PlanningSchedulesPage(
              controller: scope.controller,
              development: scope.development,
            ),
          ),
        );
      case AppSettingEntryId.assistantSpeechInput:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '语音输入',
            builder: (_) => AssistantSpeechSettingsPage(
              controller: scope.controller,
              createVoiceTest: scope.createVoiceTest,
            ),
          ),
        );
      case AppSettingEntryId.assistantVoiceOutput:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '朗读与音色',
            builder: (_) => AssistantVoiceOutputSettingsPage(
              controller: scope.controller,
              voiceOutput: scope.voiceOutput,
            ),
          ),
        );
      case AppSettingEntryId.assistantVoiceCall:
        if (scope == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '语音通话',
            builder: (_) =>
                AssistantCallSettingsPage(controller: scope.controller),
          ),
        );
      case AppSettingEntryId.assistantMemory:
        unawaited(
          openDetailPane<void>(
            context,
            label: 'AI 日记本',
            builder: (_) => const MemoryPage(),
          ),
        );
      case AppSettingEntryId.assistantWebSearch:
        unawaited(
          openDetailPane<void>(
            context,
            label: '联网搜索',
            builder: (_) => const WebSettingsPage(),
          ),
        );
      case AppSettingEntryId.assistantAutoAnalysis:
        unawaited(
          openDetailPane<void>(
            context,
            label: '自动总结',
            builder: (_) => const AnalysisSettingsPage(),
          ),
        );
      case AppSettingEntryId.assistantSupervision:
        final policy = scope?.controller.proactivePolicy;
        if (policy == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '主动监督',
            builder: (_) => AssistantSupervisionPage(
              preferences: policy.preferences,
              usage: scope?.usage,
            ),
          ),
        );
      case AppSettingEntryId.assistantDevelopment:
        final dev = scope?.development;
        if (dev == null) return;
        unawaited(
          openDetailPane<void>(
            context,
            label: '开发模式',
            builder: (_) => DevelopmentModeSettingsPage(controller: dev),
          ),
        );
      case AppSettingEntryId.appearance:
        if (themeSettings != null) unawaited(_chooseTheme(themeSettings));
      case AppSettingEntryId.uiScale:
        if (uiScale != null) unawaited(_chooseUiScale(uiScale));
      case AppSettingEntryId.motion:
        if (motion != null) unawaited(_chooseMotion(motion));
      case AppSettingEntryId.todayWidget:
        unawaited(
          openDetailPane<void>(
            context,
            label: '今日任务小组件',
            maxWidth: 960,
            builder: (_) => const TodayWidgetSettingsPage(),
          ),
        );
      case AppSettingEntryId.usageWidget:
        unawaited(
          openDetailPane<void>(
            context,
            label: '使用统计小组件',
            maxWidth: 960,
            builder: (_) => const UsageWidgetSettingsPage(),
          ),
        );
      case AppSettingEntryId.permissions:
        if (_capabilities?.platform == DevicePlatform.android) {
          unawaited(_openAndroidPermissionManager());
        } else {
          _searchController.clear();
          setState(() => _searchQuery = '');
        }
      case AppSettingEntryId.about:
        unawaited(
          openDetailPane<void>(
            context,
            label: '关于 MissionBook',
            builder: (_) => AboutPage(version: _capabilities?.version),
          ),
        );
    }
  }

  Widget _buildAssistantAndDataSection(BuildContext context) {
    final scope = AssistantScope.maybeOf(context);
    final cloudAccount = widget.cloudAccount;
    final snapshotSync = widget.snapshotSync;
    return AppSettingsSection(
      title: '助手与数据',
      padding: EdgeInsets.zero,
      child: AppSettingsCardColumn(
        children: [
          if (scope != null)
            AppSettingsRow(
              key: const Key('settings-assistant-entry'),
              icon: Icons.auto_awesome_outlined,
              title: 'AI 助手设置',
              help: '模型、语音与操作权限',
              onTap: () => openDetailPane<void>(
                context,
                label: '助手设置',
                builder: (_) => AssistantSettingsPage(
                  controller: scope.controller,
                  development: scope.development,
                ),
              ),
            ),
          if (widget.dataManagement case final management?)
            AppSettingsRow(
              key: const Key('settings-storage-entry'),
              icon: Icons.storage_rounded,
              title: '数据管理',
              help: '查看本机与云端占用，按类别或双端统一清理数据',
              onTap: () => openDetailPane<void>(
                context,
                label: '数据管理',
                builder: (_) => DataManagementPage(
                  service: management,
                  account: cloudAccount,
                  snapshotSync: snapshotSync,
                  backup: widget.backup,
                  device: widget.device,
                ),
              ),
            ),
          AppSettingsRow(
            key: const Key('settings-backup-entry'),
            icon: Icons.archive_outlined,
            title: '数据备份',
            help: '导出任务、记录、附件与助手会话',
            onTap: () => openDetailPane<void>(
              context,
              label: '数据备份',
              builder: (_) =>
                  DataBackupPage(backup: widget.backup, device: widget.device),
            ),
          ),
          if (cloudAccount != null)
            ListenableBuilder(
              listenable: cloudAccount,
              builder: (context, _) => AppSettingsRow(
                key: const Key('settings-cloud-account-entry'),
                icon: Icons.account_circle_outlined,
                title: '云端账号与设备',
                help: '管理登录会话、密码与多设备同步授权',
                value: cloudAccount.isSignedIn
                    ? cloudAccount.currentUser!.displayName
                    : '未登录',
                onTap: () => openDetailPane<void>(
                  context,
                  label: '云端账号与设备',
                  builder: (_) => CloudAccountPage(
                    account: cloudAccount,
                    snapshotSync: snapshotSync,
                    dataManagement: widget.dataManagement,
                    backup: widget.backup,
                    device: widget.device,
                  ),
                ),
              ),
            ),
          if (cloudAccount != null && snapshotSync != null)
            ListenableBuilder(
              listenable: Listenable.merge([cloudAccount, snapshotSync]),
              builder: (context, _) => AppSettingsRow(
                key: const Key('settings-sync-center-entry'),
                icon: Icons.cloud_sync_outlined,
                title: '云端同步',
                help: '细分同步范围、冲突处理、模型同步与快照还原',
                value: !cloudAccount.isSignedIn
                    ? '未登录'
                    : !cloudAccount.syncEnabledForCurrentDevice
                    ? '本机未授权'
                    : snapshotSync.conflictCount > 0
                    ? '待处理冲突 ${snapshotSync.conflictCount} 项'
                    : snapshotSync.preferences.scope.summaryLabel,
                onTap: () => openDetailPane<void>(
                  context,
                  label: '云端同步',
                  maxWidth: AppLayout.settingsFormMaxWidth,
                  builder: (_) => SyncCenterPage(
                    service: snapshotSync,
                    account: cloudAccount,
                    dataManagement: widget.dataManagement,
                    backup: widget.backup,
                    device: widget.device,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _interfaceSection(
    MotionSettingsScope? motion,
    ThemeSettingsScope? themeSettings,
    UiScaleSettingsScope? uiScale, {
    required bool showTodayWidget,
  }) => AppSettingsSection(
    title: '界面',
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        if (uiScale != null) ..._uiScaleRows(uiScale),
        if (uiScale != null &&
            (themeSettings != null || motion != null || showTodayWidget))
          appSettingsRowDivider,
        if (themeSettings != null) ..._themeRows(themeSettings),
        if (themeSettings != null && motion != null) appSettingsRowDivider,
        if (motion != null) ..._motionRows(motion),
        if (showTodayWidget) ...[
          if (motion != null || themeSettings != null) appSettingsRowDivider,
          AppSettingsRow(
            key: const Key('settings-today-widget-entry'),
            icon: Icons.widgets_outlined,
            title: '今日任务小组件',
            help: '支持 2×1 / 2×2 / 4×2',
            onTap: () => openDetailPane<void>(
              context,
              label: '今日任务小组件',
              maxWidth: 960,
              builder: (_) => const TodayWidgetSettingsPage(),
            ),
          ),
          appSettingsRowDivider,
          AppSettingsRow(
            key: const Key('settings-usage-widget-entry'),
            icon: Icons.insights_outlined,
            title: '使用统计小组件',
            help: '亮屏、前台应用与刷新频率',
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

  List<Widget> _uiScaleRows(UiScaleSettingsScope scope) {
    final settings = scope.settings;
    return [
      AppSettingsRow(
        key: const Key('app-ui-scale'),
        icon: Icons.aspect_ratio_outlined,
        title: '界面比例',
        help: '小更紧凑，高更宽松',
        enabled: !settings.saving,
        value: UiScalePreferencesSheet.label(settings.preference),
        onTap: settings.saving ? null : () => _chooseUiScale(scope),
      ),
    ];
  }

  Future<void> _chooseUiScale(UiScaleSettingsScope scope) =>
      showAdaptiveSheet<void>(
        adaptToPlatform: true,
        context: context,
        builder: (_) => UiScalePreferencesSheet(settings: scope.settings),
      );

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
        help: note,
        enabled: !settings.saving,
        value: ThemePreferencesSheet.label(settings.preference),
        onTap: settings.saving ? null : () => _chooseTheme(scope),
      ),
      if (settings.error case final error?) ..._errorRow(error),
    ];
  }

  Future<void> _chooseTheme(ThemeSettingsScope scope) =>
      showAdaptiveSheet<void>(
        adaptToPlatform: true,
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
        help: note,
        enabled: !settings.saving,
        value: _motionLabel(settings.preference),
        onTap: settings.saving ? null : () => _chooseMotion(scope),
      ),
      appSettingsRowDivider,
      AppSettingsRow(
        key: const Key('page-motion-style'),
        icon: Icons.open_in_new,
        title: '页面切换',
        value: MotionStyleSheet.label(settings.pageStyle),
        enabled: !settings.saving,
        onTap: () => showAdaptiveSheet<void>(
          adaptToPlatform: true,
          context: context,
          builder: (_) => MotionStyleSheet(settings: settings),
        ),
      ),
      appSettingsRowDivider,
      AppSettingsRow(
        key: const Key('open-subpages-in-pane'),
        icon: Icons.view_sidebar_outlined,
        title: '以分页打开子页面',
        help: '平板与大屏使用可调的右侧工作区',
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
      if (settings.error case final error?) ..._errorRow(error),
    ];
  }

  List<Widget> _errorRow(String error) => [
    appSettingsRowDivider,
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
  ];

  String _motionLabel(MotionPreference preference) => switch (preference) {
    MotionPreference.system => '跟随系统',
    MotionPreference.full => '开启动效',
    MotionPreference.reduced => '减少动效',
  };

  Future<void> _chooseMotion(MotionSettingsScope scope) =>
      showAdaptiveSheet<void>(
        adaptToPlatform: true,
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
        help: description,
        trailing: summaryTrailing,
      ),
    ];
    if (_capabilityError == null && supported) {
      if (needsExactAlarms &&
          (needsNotifications || needsExecutionChannel || unknownPermission)) {
        rows.add(appSettingsRowDivider);
        rows.add(
          AppSettingsRow(
            icon: Icons.alarm_outlined,
            title: '准时提醒权限',
            help: '固定任务提醒可能延迟',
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
      rows.add(appSettingsRowDivider);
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
      rows.add(appSettingsRowDivider);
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
    rows.add(appSettingsRowDivider);
    rows.addAll(_scheduleRows(context));
    return AppSettingsSection(
      title: '提醒与权限',
      padding: EdgeInsets.zero,
      child: Column(children: rows),
    );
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

  Widget _buildAboutSection(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final release = _availableRelease;
    final checker = widget.releaseChecker;
    final inApp = checker is ReleaseManager && checker.store != null;
    return AppSettingsSection(
      title: '更多',
      padding: EdgeInsets.zero,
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
          appSettingsRowDivider,
          AppSettingsRow(
            key: const Key('about-toggle'),
            icon: Icons.info_outline,
            title: '关于 MissionBook',
            value: _capabilities?.version ?? '版本读取中…',
            onTap: () => openDetailPane<void>(
              context,
              label: '关于 MissionBook',
              builder: (_) => AboutPage(version: _capabilities?.version),
            ),
          ),
          if (widget.releaseChecker != null) ...[
            appSettingsRowDivider,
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
            if (checker is ReleaseSource) ...[
              appSettingsRowDivider,
              AppSettingsRow(
                icon: Icons.history_outlined,
                title: '更新日志',
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => ReleaseHistoryDialog(
                    source: checker,
                    device: widget.device,
                  ),
                ),
              ),
            ],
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
    if (capabilities.islandSupported != true) return '当前平台无法确认小米超级岛能力。';
    if (capabilities.focusConfigured == false) return '超级岛待平台开通，使用普通通知';
    return switch (capabilities.focusPermission) {
      false => '超级岛焦点通知未授权',
      true => '超级岛已就绪',
      null => '超级岛权限未知',
    };
  }
}
