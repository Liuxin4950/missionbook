import '../widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../application/cloud/cloud_account_controller.dart';
import '../../application/cloud/cloud_account_models.dart';
import '../../application/cloud/snapshot_sync_service.dart';
import '../../application/cloud/data_management.dart';
import '../../application/cloud/release_check.dart';
import '../../application/goals/goal_service.dart';
import '../../application/missions/mission_service.dart';
import '../../application/notifications/app_notification_service.dart';
import '../../application/settings/device_settings_ports.dart';
import '../../application/usage/app_usage_service.dart';
import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../../domain/entities/app_usage.dart';
import '../widgets/usage_chart.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../goals/detail/goal_detail_page.dart';
import '../missions/record/mission_record_workspace.dart';
import '../today/today_page.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_help_label.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_top_bar.dart';
import '../widgets/detail_pane.dart';
import 'app_usage_page.dart';
import 'cloud_account_page.dart';
import 'settings_page.dart';
import 'sync_center_page.dart';

extension MissionActivityDayLabels on MissionActivityDay {
  String get weekdayLabel => switch (date.weekday) {
    DateTime.monday => '一',
    DateTime.tuesday => '二',
    DateTime.wednesday => '三',
    DateTime.thursday => '四',
    DateTime.friday => '五',
    DateTime.saturday => '六',
    DateTime.sunday => '日',
    _ => '',
  };

  String get accessibleDateLabel => '${date.month}月${date.day}日';
}

String activityDurationLabel(int minutes) {
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  if (hours == 0) return '$remainder 分钟';
  if (remainder == 0) return '$hours 小时';
  return '$hours 小时 $remainder 分钟';
}

String activityRecordDateLabel(String value) {
  final fields = value.split('-');
  if (fields.length != 3) return value;
  return '${int.parse(fields[1])}/${int.parse(fields[2])}';
}

/// 个人页读取本机资料、云端账号状态与真实记录；权限、提醒和备份集中到右上角设置。
class MePage extends StatefulWidget {
  const MePage({
    super.key,
    required this.device,
    required this.backup,
    required this.missions,
    required this.goals,
    this.notifications,
    this.usage,
    this.releaseChecker,
    this.cloudAccount,
    this.snapshotSync,
    this.dataManagement,
    this.active = true,
    this.clock = DateTime.now,
  });
  final AppDevice device;
  final BackupExporter backup;
  final MissionService missions;
  final GoalService goals;
  final AppNotificationService? notifications;
  final AppUsageService? usage;
  final ReleaseChecker? releaseChecker;
  final CloudAccountController? cloudAccount;
  final SnapshotSyncService? snapshotSync;
  final DataManagementService? dataManagement;
  final bool active;
  final DateTime Function() clock;

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> with WidgetsBindingObserver {
  LocalProfile? _profile;
  String? _profileError;
  String? _statsError;
  MissionStatistics? _stats;
  List<Goal>? _activeGoals;
  StreamSubscription<void>? _missionChanges;
  StreamSubscription<void>? _goalChanges;
  Future<List<Goal>>? _goalsRequest;
  Future<MissionStatistics>? _historyRequest;
  bool _openingStandalonePage = false;
  Future<AppUsageResult?>? _usageToday;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listenStatsChanges();
    _initializeCloudAccount();
    unawaited(_loadProfile());
    if (widget.active) {
      unawaited(_refreshStats());
      _loadUsage();
    }
  }

  void _initializeCloudAccount() {
    final account = widget.cloudAccount;
    if (account != null && !account.initialized) {
      unawaited(account.initialize());
    }
  }

  void _listenStatsChanges() {
    _missionChanges = widget.missions.changes.listen(
      (_) => _refreshStats(goals: false),
    );
    _goalChanges = widget.goals.changes.listen(
      (_) => _refreshStats(missions: false),
    );
  }

  @override
  void didUpdateWidget(covariant MePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cloudAccount != widget.cloudAccount) {
      _initializeCloudAccount();
    }
    final servicesChanged =
        oldWidget.missions != widget.missions ||
        oldWidget.goals != widget.goals;
    if (servicesChanged) {
      unawaited(_missionChanges?.cancel());
      unawaited(_goalChanges?.cancel());
      _listenStatsChanges();
      _stats = null;
      _activeGoals = null;
      _statsError = null;
    }
    if (servicesChanged || oldWidget.active != widget.active) {
      _goalsRequest = null;
      _historyRequest = null;
      if (widget.active) {
        _loadUsage();
        unawaited(_refreshStats());
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) {
      unawaited(_refreshStats());
    }
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await widget.device.readProfile();
      if (mounted) {
        setState(() {
          _profile = profile;
          _profileError = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _profileError = '本机资料暂时无法读取，请重试');
    }
  }

  // 目标和任务分别失效；两份结果都属于当前页面时才一起显示。
  Future<void> _refreshStats({bool goals = true, bool missions = true}) async {
    if (!widget.active) return;
    if (goals || _statsError != null) _goalsRequest = null;
    if (missions || _statsError != null) _historyRequest = null;
    final goalsRequest = _goalsRequest ??= widget.goals.reader.findGoals();
    final historyRequest = _historyRequest ??= widget.missions.reader
        .findActivitySummary(widget.clock());
    bool current() =>
        mounted &&
        goalsRequest == _goalsRequest &&
        historyRequest == _historyRequest;
    try {
      final (all, stats) = await (goalsRequest, historyRequest).wait;
      if (!current()) return;
      setState(() {
        _activeGoals = all.where((g) => g.status == GoalStatus.active).toList();
        _stats = stats;
        _statsError = null;
      });
    } catch (_) {
      if (current()) setState(() => _statsError = '记录暂时无法读取，请重试');
    }
  }

  void _loadUsage() {
    setState(() {
      _usageToday = widget.usage?.daily(widget.clock(), top: 1);
    });
  }

  Future<void> _openUsage() => _openPage(
    label: '应用使用',
    builder: (_) => AppUsagePage(service: widget.usage!, clock: widget.clock),
  );

  /// 云端模式下「编辑资料」：仅在已登录时展示，直接修改账号昵称。
  Future<void> _editProfile() async {
    final account = widget.cloudAccount;
    if (account == null || account.busy || !account.isSignedIn) return;
    final saved = await showCloudNicknameEditor(context, account: account);
    if (saved && mounted) {
      showAppNotice(context, '账号昵称已更新');
    }
  }

  /// 右栏控制器负责切换时的防重入和草稿守卫；独立页面才锁到返回。
  Future<void> _openPage({
    required String label,
    required WidgetBuilder builder,
    double? maxWidth,
    bool keepSideRail = false,
  }) async {
    final standalone = DetailPaneScope.maybeOf(context) == null;
    if (standalone && _openingStandalonePage) return;
    if (standalone) _openingStandalonePage = true;
    try {
      await openDetailPane<void>(
        context,
        label: label,
        builder: builder,
        maxWidth: maxWidth,
        keepSideRail: keepSideRail,
      );
    } finally {
      // 上面的 await 等待页面关闭，不能用它锁住仍可操作的左栏入口。
      if (standalone) _openingStandalonePage = false;
      if (mounted && widget.active) _loadUsage();
    }
  }

  Future<void> _settings() => _openPage(
    label: '设置',
    builder: (_) => SettingsPage(
      device: widget.device,
      backup: widget.backup,
      notifications: widget.notifications,
      releaseChecker: widget.releaseChecker,
      cloudAccount: widget.cloudAccount,
      snapshotSync: widget.snapshotSync,
      dataManagement: widget.dataManagement,
    ),
  );

  Future<void> _openCloudAccount() async {
    final account = widget.cloudAccount;
    if (account == null) return;
    await _openPage(
      label: '云端账号与设备',
      builder: (_) => CloudAccountPage(
        account: account,
        snapshotSync: widget.snapshotSync,
        dataManagement: widget.dataManagement,
        backup: widget.backup,
        device: widget.device,
      ),
    );
  }

  Future<void> _openSyncCenter() async {
    final sync = widget.snapshotSync;
    if (sync == null) return;
    await _openPage(
      label: '云端同步',
      maxWidth: AppLayout.settingsFormMaxWidth,
      builder: (_) => SyncCenterPage(
        service: sync,
        account: widget.cloudAccount,
        dataManagement: widget.dataManagement,
        backup: widget.backup,
        device: widget.device,
      ),
    );
  }

  /// 我的页「仅本机使用 / 云端同步」切换：未登录时前往登录，已登录时显式更新本机同步授权。
  Future<void> _setCloudSync(bool enabled) async {
    final account = widget.cloudAccount;
    if (account == null || account.busy) return;
    if (!account.isSignedIn) {
      if (enabled) await _openCloudAccount();
      return;
    }
    final device = account.currentDevice;
    if (device == null) {
      await _openCloudAccount();
      return;
    }
    if (device.syncEnabled == enabled) return;
    try {
      await account.setDeviceSyncEnabled(device.deviceId, enabled);
      if (enabled && widget.snapshotSync != null) {
        unawaited(widget.snapshotSync!.refreshHead());
      }
      if (!mounted) return;
      showAppNotice(
        context,
        enabled ? '已开启云端同步，可在同步中心选择同步设置' : '已切换为仅本机使用，云端同步已关闭',
        action: enabled && widget.snapshotSync != null
            ? (label: '同步中心', onPressed: () => unawaited(_openSyncCenter()))
            : null,
      );
    } on CloudApiException catch (error) {
      if (!mounted) return;
      showAppNotice(context, error.displayMessage);
    }
  }

  Widget _buildProfileCard() {
    final account = widget.cloudAccount;
    _ProfileCard build() => _ProfileCard(
      profile: _profile,
      error: _profileError,
      onEdit: _editProfile,
      onSettings: _settings,
      onRetry: _loadProfile,
      cloudAccount: account,
      onCloudModeChanged: account == null
          ? null
          : (enabled) => unawaited(_setCloudSync(enabled)),
    );
    if (account == null) return build();
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => build(),
    );
  }

  Future<void> _openGoal(Goal goal) => _openPage(
    label: '目标详情',
    builder: (_) => GoalDetailPage(
      service: widget.goals,
      goalId: goal.id,
      missionService: widget.missions,
    ),
  );

  Future<void> _openActivityDay(MissionActivityDay day) => _openPage(
    label: '当日日程',
    keepSideRail: true,
    builder: (_) => Scaffold(
      appBar: const AppTopBar(title: '当日日程'),
      body: TodayPage(
        missionService: widget.missions,
        goalService: widget.goals,
        clock: widget.clock,
        initialDate: DateUtils.dateOnly(day.date),
      ),
    ),
  );

  Future<void> _openRecord(RecentMission record) async {
    final service = widget.missions;
    try {
      final detail = await service.reader.findDetail(record.id);
      if (!mounted || service != widget.missions) return;
      if (detail != null && detail.effectiveOccurrenceDate != null) {
        await _openPage(
          label: '执行记录',
          builder: (_) =>
              MissionRecordWorkspace(detail: detail, service: service),
          maxWidth: AppLayout.formMaxWidth,
        );
        return;
      }
      unawaited(_refreshStats(goals: false));
    } catch (_) {
      if (!mounted || service != widget.missions) return;
    }
    showAppNotice(context, '执行记录暂时无法读取');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_missionChanges?.cancel());
    unawaited(_goalChanges?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppLayout.dashboardMaxWidth,
        ),
        child: ListView(
          padding: AppLayout.scrollablePagePadding(context),
          children: [
            _buildProfileCard(),
            const SizedBox(height: AppMetrics.sectionGap),
            AdaptiveColumns(
              key: const Key('me-workspace-columns'),
              minColumnWidth: 400,
              maxColumns: 2,
              spacing: AppLayout.paneGap,
              children: [
                _ActivityOverview(
                  stats: _statsError == null ? _stats : null,
                  goals: _statsError == null ? _activeGoals : null,
                  onOpenGoal: _openGoal,
                  onOpenActivityDay: _openActivityDay,
                  error: _statsError,
                  onRetry: _refreshStats,
                ),
                if (_statsError == null && (_stats?.recent.isNotEmpty ?? false))
                  _RecentRecords(records: _stats!.recent, onOpen: _openRecord),
                if (widget.usage != null)
                  _AppUsageCard(
                    today: _usageToday,
                    supported: widget.usage!.supported,
                    onOpen: _openUsage,
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _AppUsageCard extends StatelessWidget {
  const _AppUsageCard({
    required this.today,
    required this.supported,
    required this.onOpen,
  });

  final Future<AppUsageResult?>? today;
  final bool supported;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSectionCard.action(
      key: const Key('profile-app-usage'),
      onTap: supported ? onOpen : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('应用使用', style: theme.textTheme.titleMedium)),
              if (supported)
                Icon(
                  Icons.chevron_right_rounded,
                  color: context.appColors.textSecondary,
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          if (!supported)
            Text('当前平台不支持应用使用记录', style: theme.textTheme.bodySmall)
          else
            FutureBuilder(
              future: today,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Text('正在读取…', style: theme.textTheme.bodySmall);
                }
                final data = snapshot.data;
                if (snapshot.hasError) {
                  return Text('使用记录读取失败', style: theme.textTheme.bodySmall);
                }
                if (data == null) {
                  return Text(
                    '开启应用感知后可查看今天的使用时长',
                    style: theme.textTheme.bodySmall,
                  );
                }
                final top = data.ranking.firstOrNull;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '今天 ${usageDuration(data.totalSeconds)} · '
                      '屏幕 ${usageDuration(data.screenOnSeconds)}',
                      key: const Key('profile-app-usage-total'),
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (top != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                        child: Text(
                          'Top1 ${top.label} · ${usageDuration(top.seconds)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.appColors.textSecondary,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

const _cloudSyncHelp =
    '数据始终保存在本机；可在同步中心按类别细分选择目标、任务、记录、AI 会话、记忆与总结是否同步，模型配置和密钥亦可单独选择同步（资料库原件与本机偏好不参与）。';

/// 顶部身份卡：云端模式下以账号文字展示身份，已登录时右侧显示编辑与胶囊；
/// 纯本机模式只展示本机资料与设置，不提供资料编辑。登录状态与同步授权仍由 controller 持有。
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.error,
    required this.onEdit,
    required this.onSettings,
    required this.onRetry,
    this.cloudAccount,
    this.onCloudModeChanged,
  });
  final LocalProfile? profile;
  final String? error;
  final VoidCallback? onEdit;
  final VoidCallback onSettings;
  final VoidCallback onRetry;
  final CloudAccountController? cloudAccount;
  final ValueChanged<bool>? onCloudModeChanged;

  static const _inlineMinWidth = 600.0;

  @override
  Widget build(BuildContext context) {
    final account = cloudAccount;
    return AppSectionCard(
      key: const Key('profile-card'),
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: account == null
          ? _buildLocal(context)
          : _buildCloud(context, account),
    );
  }

  Widget _avatar(BuildContext context) => CircleAvatar(
    backgroundColor: context.appColors.primarySoft,
    child: Icon(Icons.person_outline, color: context.appColors.primary),
  );

  IconButton _settingsButton() => IconButton(
    key: const Key('me-settings'),
    tooltip: '设置',
    onPressed: onSettings,
    icon: const Icon(Icons.settings_outlined, size: AppMetrics.iconMd),
  );

  Widget _buildLocal(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: AppMetrics.touchTargetMin,
                ),
                child: Row(
                  children: [
                    _avatar(context),
                    const SizedBox(width: AppMetrics.spaceMd),
                    Expanded(
                      child: Text(
                        profile?.name ?? (error == null ? '正在读取资料…' : '本机资料'),
                        key: const Key('profile-name'),
                        style: text.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _settingsButton(),
          ],
        ),
        if (profile?.bio.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(
              left: AppMetrics.iconXl + AppMetrics.spaceMd,
              top: AppMetrics.spaceXs,
            ),
            child: Text(profile!.bio, style: text.bodyMedium),
          ),
        if (error != null) ...[
          Text(
            error!,
            style: text.bodyMedium?.copyWith(color: context.appColors.error),
          ),
          TextButton(onPressed: onRetry, child: const Text('重新读取资料')),
        ],
      ],
    );
  }

  Widget _buildCloud(BuildContext context, CloudAccountController account) {
    final text = Theme.of(context).textTheme;
    final initialized = account.initialized;
    final user = account.currentUser;
    final signedIn = user != null;
    final syncEnabled = signedIn && account.syncEnabledForCurrentDevice;
    Widget identity() {
      if (!initialized) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '正在读取云端账号状态…',
            key: const Key('profile-cloud-loading'),
            style: text.bodySmall,
          ),
        );
      }
      return AppHelpLabel(
        key: const Key('profile-cloud-account'),
        label: signedIn ? '${user.displayName} · ${user.email}' : '尚未登录云端账号',
        message: _cloudSyncHelp,
        style: text.titleMedium,
        maxLines: 2,
      );
    }

    final mode = AppSegmentedControl<bool>(
      key: const Key('profile-cloud-mode'),
      pill: true,
      options: const {false: '仅本机使用', true: '云端同步'},
      selected: syncEnabled,
      onSelected: (value) {
        if (account.busy || value == syncEnabled) return;
        onCloudModeChanged?.call(value);
      },
      optionKey: (value) =>
          Key(value ? 'profile-cloud-sync' : 'profile-cloud-local'),
    );
    final editButton = IconButton(
      key: const Key('profile-edit'),
      tooltip: '编辑资料',
      onPressed: onEdit,
      icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconMd),
    );
    return LayoutBuilder(
      key: const Key('profile-cloud-section'),
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final capsuleWidth = (210 * scale).clamp(210.0, 320.0);
        if (constraints.maxWidth >= _inlineMinWidth * scale) {
          return Row(
            children: [
              _avatar(context),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(child: identity()),
              const SizedBox(width: AppMetrics.spaceLg),
              if (initialized) ...[
                SizedBox(width: capsuleWidth, child: mode),
                const SizedBox(width: AppMetrics.spaceXs),
              ],
              if (signedIn) editButton,
              _settingsButton(),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _avatar(context),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(child: identity()),
                if (signedIn) editButton,
                _settingsButton(),
              ],
            ),
            if (initialized) ...[
              const SizedBox(height: AppMetrics.spaceSm),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: capsuleWidth, child: mode),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _RecentRecords extends StatelessWidget {
  const _RecentRecords({required this.records, required this.onOpen});
  final List<RecentMission> records;
  final ValueChanged<RecentMission> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      key: const Key('profile-recent-records'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceLg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppMetrics.rowHorizontalInset,
            ),
            child: AppSectionHeader('最近的行动'),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          for (final record in records)
            ListTile(
              key: ValueKey('profile-record-${record.id}'),
              title: Text(record.title, style: text.titleSmall),
              subtitle: Text(
                '${activityRecordDateLabel(record.date)} · Focus ${activityDurationLabel(record.focusMinutes)}',
                style: text.bodySmall,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => onOpen(record),
            ),
        ],
      ),
    );
  }
}

/// 数字只接收页面查询出的事实，空态不能将读取失败当作零。
class _ActivityOverview extends StatelessWidget {
  const _ActivityOverview({
    required this.stats,
    required this.goals,
    required this.onOpenGoal,
    required this.onOpenActivityDay,
    required this.error,
    required this.onRetry,
  });
  final MissionStatistics? stats;
  final List<Goal>? goals;
  final ValueChanged<Goal> onOpenGoal;
  final ValueChanged<MissionActivityDay> onOpenActivityDay;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reportedMinutes = stats?.reportedMinutes ?? 0;
    final colors = context.appColors;
    final week = stats?.week;
    return AppSectionCard(
      key: const Key('activity-overview'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceLg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.rowHorizontalInset,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppMetrics.spaceMd,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    const AppSectionHeader('行动概览'),
                    if (reportedMinutes > 0)
                      Text(
                        '自报 ${activityDurationLabel(reportedMinutes)}',
                        style: text.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                AdaptiveColumns(
                  minColumnWidth: 88,
                  maxColumns: 3,
                  spacing: AppMetrics.spaceSm,
                  children: [
                    _ActivityStat(label: '目标', value: goals?.length, unit: '个'),
                    _ActivityStat(
                      label: '已结束任务',
                      value: stats?.endedCount,
                      unit: '项',
                    ),
                    _ActivityStat(
                      label: '累计专注',
                      value: stats?.focusMinutes,
                      unit: '分钟',
                      emphasized: true,
                    ),
                  ],
                ),
                if (week != null) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  _ActivityWeek(summary: week, onOpenDay: onOpenActivityDay),
                ],
                if (goals?.isNotEmpty ?? false) ...[
                  const SizedBox(height: AppMetrics.spaceXl),
                  const Divider(height: 1),
                  const SizedBox(height: AppMetrics.spaceLg),
                  const AppSectionHeader('目标路径'),
                  const SizedBox(height: AppMetrics.spaceSm),
                ],
              ],
            ),
          ),
          if (goals?.isNotEmpty ?? false)
            for (final goal in goals!.take(3))
              ListTile(
                key: ValueKey('profile-goal-${goal.id}'),
                title: Text(goal.title, style: text.titleSmall),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => onOpenGoal(goal),
              ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.rowHorizontalInset,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: text.bodyMedium?.copyWith(
                        color: context.appColors.error,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: onRetry,
                      child: const Text('重新读取记录'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ActivityStat extends StatelessWidget {
  const _ActivityStat({
    required this.label,
    required this.value,
    required this.unit,
    this.emphasized = false,
  });
  final String label;
  final int? value;
  final String unit;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: emphasized ? colors.primarySoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: text.labelMedium?.copyWith(
                color: emphasized ? colors.primary : colors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              value == null ? '—' : '$value $unit',
              key: ValueKey('profile-stat-$label'),
              style: text.titleMedium?.copyWith(
                color: emphasized ? colors.primary : colors.textPrimary,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityWeek extends StatelessWidget {
  const _ActivityWeek({required this.summary, required this.onOpenDay});

  final MissionActivityWeek summary;
  final ValueChanged<MissionActivityDay> onOpenDay;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final maximum = summary.days.fold<int>(
      0,
      (value, day) => day.focusMinutes > value ? day.focusMinutes : value,
    );
    final total = activityDurationLabel(summary.totalFocusMinutes);

    return Material(
      color: colors.surfaceMuted,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceSm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppMetrics.spaceXs),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceMd,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  Text('近 7 天', style: text.titleSmall),
                  Text(
                    '$total · ${summary.activeDays} 天',
                    key: const Key('profile-week-total'),
                    style: text.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final day in summary.days)
                  Expanded(
                    child: _ActivityDayBar(
                      day: day,
                      maximum: maximum,
                      isToday: day == summary.days.last,
                      onTap: () => onOpenDay(day),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityDayBar extends StatelessWidget {
  const _ActivityDayBar({
    required this.day,
    required this.maximum,
    required this.isToday,
    required this.onTap,
  });

  final MissionActivityDay day;
  final int maximum;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    const trackHeight = 44.0;
    final height = day.focusMinutes == 0 || maximum == 0
        ? 0.0
        : (day.focusMinutes / maximum * trackHeight).clamp(3.0, trackHeight);
    final date = day.accessibleDateLabel;
    final focusLabel = activityDurationLabel(day.focusMinutes);

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label:
          '${isToday ? '今天，' : ''}$date，专注 $focusLabel，结束 ${day.endedCount} 项',
      hint: '查看当天安排',
      onTap: onTap,
      child: InkWell(
        key: ValueKey('profile-activity-day-${day.date.day}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
          child: Column(
            children: [
              Container(
                height: trackHeight,
                width: AppMetrics.spaceMd,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .11),
                  borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: AppMotion.resolve(context, AppMotion.standard),
                    curve: AppMotion.curveOf(context),
                    width: AppMetrics.spaceMd,
                    height: height,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(
                        AppMetrics.radiusPill,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                day.weekdayLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              Container(
                alignment: Alignment.center,
                constraints: const BoxConstraints(
                  minHeight: AppMetrics.spaceXxl,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppMetrics.spaceXs,
                ),
                decoration: isToday
                    ? BoxDecoration(
                        color: colors.primary.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusSm,
                        ),
                      )
                    : null,
                child: Text(
                  '${day.date.day}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: isToday ? colors.primary : colors.textPrimary,
                    fontWeight: isToday ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
