import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../application/cloud/mission_sync_service.dart';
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
import '../../domain/entities/execution_entities.dart';
import '../../domain/entities/goal_entities.dart';
import '../../domain/entities/mission_entities.dart';
import '../../domain/rules/execution_event_rules.dart';
import '../goals/detail/goal_detail_page.dart';
import '../missions/record/mission_record_workspace.dart';
import '../today/today_page.dart';
import '../widgets/adaptive_columns.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_inputs.dart';
import '../widgets/app_sheets.dart';
import '../widgets/detail_pane.dart';
import 'app_usage_page.dart';
import 'settings_page.dart';

/// 活跃周的界面标签；日期本身由领域汇总提供。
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

String activityRecordDateLabel(MissionDetail mission) {
  final value =
      mission.effectiveOccurrenceDate ?? mission.schedule.scheduledDate;
  final fields = value.split('-');
  if (fields.length != 3) return value;
  return '${int.parse(fields[1])}/${int.parse(fields[2])}';
}

int activityFocusMinutes(MissionDetail mission) {
  final end = mission.events
      .where((event) => event.type == ExecutionEventType.end)
      .lastOrNull;
  if (end == null) return 0;
  return calculateExecutionTimes(
    mission.events,
    end.occurredAt,
    schedule: mission.schedule,
  ).focus.inMinutes;
}

/// 个人页读取本机资料与真实记录；权限、提醒和备份集中到右上角设置。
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
    this.missionSync,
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
  final MissionSyncService? missionSync;
  final bool active;
  final DateTime Function() clock;

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> with WidgetsBindingObserver {
  LocalProfile? _profile;
  String? _profileError;
  String? _statsError;
  ({int goals, int ended, int minutes})? _stats;
  List<Goal> _activeGoals = const [];
  List<MissionDetail> _recentRecords = const [];
  var _activityWeek = const MissionActivityWeek.empty();
  StreamSubscription<void>? _missionChanges;
  StreamSubscription<void>? _goalChanges;
  int _statsGeneration = 0;
  int _reportedMinutes = 0;
  bool _editing = false;
  bool _openingStandalonePage = false;
  bool _refreshStatsWhenActive = false;
  AppUsageResult? _usageToday;
  String? _usageTop;
  bool _usageDisabled = false;
  bool _usageLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listenStatsChanges();
    unawaited(_loadProfile());
    if (widget.active) {
      unawaited(_refreshStats());
      unawaited(_loadUsage());
    }
  }

  void _listenStatsChanges() {
    _missionChanges = widget.missions.changes.listen((_) => _refreshStats());
    _goalChanges = widget.goals.changes.listen((_) => _refreshStats());
  }

  @override
  void didUpdateWidget(covariant MePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final servicesChanged =
        oldWidget.missions != widget.missions ||
        oldWidget.goals != widget.goals;
    if (servicesChanged) {
      unawaited(_missionChanges?.cancel());
      unawaited(_goalChanges?.cancel());
      _listenStatsChanges();
      _refreshStatsWhenActive = true;
    }
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        unawaited(_loadUsage());
        if (_refreshStatsWhenActive || servicesChanged) {
          unawaited(_refreshStats());
        }
      } else {
        _statsGeneration++;
        _refreshStatsWhenActive = true;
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

  Future<void> _refreshStats() async {
    if (!widget.active) {
      _refreshStatsWhenActive = true;
      return;
    }
    _refreshStatsWhenActive = false;
    final generation = ++_statsGeneration;
    try {
      // 只读统计与分页摘要：不触发截止对账，也不装配全部任务详情。
      final goals = await widget.goals.findAll();
      final stats = await widget.missions.findFinishedStatistics();
      final activityWeek = await widget.missions.findActivityWeek(
        now: widget.clock(),
      );
      final recent = await widget.missions.findFinishedPage(limit: 3);
      if (!mounted || generation != _statsGeneration) return;
      final activeGoals = goals
          .where((goal) => goal.status == GoalStatus.active)
          .toList();
      setState(() {
        _activeGoals = activeGoals.take(3).toList();
        _recentRecords = recent.items
            .where(
              (mission) =>
                  mission.events.isNotEmpty &&
                  mission.events.last.type == ExecutionEventType.end,
            )
            .take(3)
            .toList();
        _reportedMinutes = stats.reportedMinutes;
        _activityWeek = activityWeek;
        _stats = (
          goals: activeGoals.length,
          ended: stats.endedCount,
          minutes: stats.focusMinutes,
        );
        _statsError = null;
      });
    } catch (_) {
      if (mounted && generation == _statsGeneration) {
        setState(() => _statsError = '记录暂时无法读取，请重试');
      }
    }
  }

  Future<void> _loadUsage() async {
    final usage = widget.usage;
    if (usage == null) {
      if (mounted) setState(() => _usageLoading = false);
      return;
    }
    try {
      final status = await usage.status();
      final available =
          usage.supported &&
          status['enabled'] == true &&
          status['granted'] == true &&
          status['paused'] != true;
      if (!available) {
        if (mounted) {
          setState(() {
            _usageLoading = false;
            _usageDisabled = true;
            _usageToday = null;
            _usageTop = null;
          });
        }
        return;
      }
      final today = await usage.query(range: 'today', groupBy: 'app', limit: 1);
      if (!mounted) return;
      setState(() {
        _usageLoading = false;
        _usageDisabled = false;
        _usageToday = today;
        _usageTop = today.items.isEmpty
            ? null
            : '${today.items.first.label} · ${_usageDuration(today.items.first.seconds)}';
      });
    } on Exception {
      if (mounted) {
        setState(() {
          _usageLoading = false;
          _usageDisabled = true;
        });
      }
    }
  }

  Future<void> _openUsage() => _openPage(
    label: '应用使用',
    builder: (_) => AppUsagePage(service: widget.usage!, clock: widget.clock),
  );

  Future<void> _editProfile() async {
    if (_profile == null || _editing) return;
    _editing = true;
    try {
      final saved = await showDialog<LocalProfile>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        barrierDismissible: false,
        builder: (_) =>
            _ProfileEditor(profile: _profile!, device: widget.device),
      );
      if (saved != null && mounted) setState(() => _profile = saved);
    } finally {
      _editing = false;
    }
  }

  /// 右栏控制器负责切换时的防重入和草稿守卫；独立页面才锁到返回。
  Future<void> _openPage({
    required String label,
    required WidgetBuilder builder,
  }) async {
    final standalone = DetailPaneScope.maybeOf(context) == null;
    if (standalone && _openingStandalonePage) return;
    if (standalone) _openingStandalonePage = true;
    try {
      await openDetailPane<void>(context, label: label, builder: builder);
    } finally {
      // 上面的 await 等待页面关闭，不能用它锁住仍可操作的左栏入口。
      if (standalone) _openingStandalonePage = false;
      if (mounted) {
        unawaited(_refreshStats());
        unawaited(_loadUsage());
      }
    }
  }

  Future<void> _settings() => _openPage(
    label: '设置',
    builder: (_) => SettingsPage(
      device: widget.device,
      backup: widget.backup,
      notifications: widget.notifications,
      releaseChecker: widget.releaseChecker,
      missionSync: widget.missionSync,
    ),
  );

  Future<void> _openGoal(Goal goal) => _openPage(
    label: '目标详情',
    builder: (_) => GoalDetailPage(
      service: widget.goals,
      goalId: goal.id,
      missionService: widget.missions,
    ),
  );

  Future<void> _openActivityDay(MissionActivityDay day) => _openPage(
    label: '今天',
    builder: (_) => TodayPage(
      missionService: widget.missions,
      goalService: widget.goals,
      clock: widget.clock,
      initialDate: DateTime(day.date.year, day.date.month, day.date.day),
    ),
  );

  Future<void> _openRecord(MissionDetail detail) => _openPage(
    label: '执行记录',
    builder: (_) =>
        MissionRecordWorkspace(detail: detail, service: widget.missions),
  );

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
            AppPageHeader(
              title: '我的',
              showTitle: false,
              action: IconButton(
                key: const Key('me-settings'),
                tooltip: '设置',
                onPressed: _settings,
                icon: const Icon(Icons.settings_outlined),
              ),
            ),
            const SizedBox(height: AppMetrics.sectionGap),
            _ProfileCard(
              profile: _profile,
              error: _profileError,
              onEdit: _profile == null ? null : _editProfile,
              onRetry: _loadProfile,
            ),
            const SizedBox(height: AppMetrics.sectionGap),
            AdaptiveColumns(
              key: const Key('me-workspace-columns'),
              minColumnWidth: 400,
              maxColumns: 2,
              spacing: AppLayout.paneGap,
              children: [
                _ActivityOverview(
                  stats: _statsError == null ? _stats : null,
                  reportedMinutes: _reportedMinutes,
                  week: _statsError == null && _stats != null
                      ? _activityWeek
                      : null,
                  goals: _statsError == null ? _activeGoals : const [],
                  onOpenGoal: _openGoal,
                  onOpenActivityDay: _openActivityDay,
                  error: _statsError,
                  onRetry: _refreshStats,
                ),
                if (_statsError == null && _recentRecords.isNotEmpty)
                  _RecentRecords(records: _recentRecords, onOpen: _openRecord),
                if (widget.usage != null)
                  _AppUsageCard(
                    loading: _usageLoading,
                    disabled: _usageDisabled,
                    today: _usageToday,
                    top: _usageTop,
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

String _usageDuration(int seconds) {
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours > 0) return '$hours 小时 $rest 分钟';
  return '$rest 分钟';
}

/// 我的页的紧凑使用摘要；详情在独立页面，不阻塞其他卡片加载。
class _AppUsageCard extends StatelessWidget {
  const _AppUsageCard({
    required this.loading,
    required this.disabled,
    required this.today,
    required this.top,
    required this.supported,
    required this.onOpen,
  });

  final bool loading;
  final bool disabled;
  final AppUsageResult? today;
  final String? top;
  final bool supported;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = today;
    return AppSectionCard(
      key: const Key('profile-app-usage'),
      child: InkWell(
        onTap: supported ? onOpen : null,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('应用使用', style: theme.textTheme.titleMedium),
                ),
                if (supported)
                  Icon(
                    Icons.chevron_right,
                    color: context.appColors.textSecondary,
                  ),
              ],
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            if (!supported)
              Text('当前平台不支持应用使用记录', style: theme.textTheme.bodySmall)
            else if (loading)
              Text('正在读取…', style: theme.textTheme.bodySmall)
            else if (disabled || data == null)
              Text('开启应用感知后可查看今天的使用时长', style: theme.textTheme.bodySmall)
            else ...[
              Text(
                '今天 ${_usageDuration(data.totalSeconds)} · '
                '屏幕 ${_usageDuration(data.screenOnSeconds)}',
                key: const Key('profile-app-usage-total'),
                style: theme.textTheme.bodyMedium,
              ),
              if (top != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                  child: Text(
                    'Top1 $top',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 只展示资料与操作；资料读写和草稿生命周期仍由页面持有。
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.error,
    required this.onEdit,
    required this.onRetry,
  });
  final LocalProfile? profile;
  final String? error;
  final VoidCallback? onEdit;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      key: const Key('profile-card'),
      padding: const EdgeInsets.all(AppMetrics.spaceXl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: context.appColors.primarySoft,
                child: Icon(Icons.person_outline, color: context.appColors.primary),
              ),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(
                child: Text(
                  profile?.name ?? (error == null ? '正在读取资料…' : '本机资料'),
                  key: const Key('profile-name'),
                  style: text.titleMedium,
                ),
              ),
              IconButton(
                key: const Key('profile-edit'),
                tooltip: '编辑资料',
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconMd),
              ),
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
      ),
    );
  }
}

/// 最近记录使用现有历史查询结果，点击复用正式执行记录页面。
class _RecentRecords extends StatelessWidget {
  const _RecentRecords({required this.records, required this.onOpen});
  final List<MissionDetail> records;
  final ValueChanged<MissionDetail> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      key: const Key('profile-recent-records'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppSectionHeader('最近的行动'),
          const SizedBox(height: AppMetrics.spaceSm),
          for (final record in records)
            ListTile(
              key: ValueKey('profile-record-${record.mission.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(record.mission.title, style: text.titleSmall),
              subtitle: Text(
                '${activityRecordDateLabel(record)} · Focus ${activityDurationLabel(activityFocusMinutes(record))}',
                style: text.bodySmall,
              ),
              trailing: const Icon(Icons.chevron_right),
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
    this.reportedMinutes = 0,
    required this.week,
    required this.goals,
    required this.onOpenGoal,
    required this.onOpenActivityDay,
    required this.error,
    required this.onRetry,
  });
  final ({int goals, int ended, int minutes})? stats;
  final int reportedMinutes;
  final MissionActivityWeek? week;
  final List<Goal> goals;
  final ValueChanged<Goal> onOpenGoal;
  final ValueChanged<MissionActivityDay> onOpenActivityDay;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      key: const Key('activity-overview'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text('行动概览', style: text.titleMedium),
          ),
          const SizedBox(height: AppMetrics.spaceLg),
          AdaptiveColumns(
            minColumnWidth: 88,
            maxColumns: 3,
            spacing: AppMetrics.spaceMd,
            children: [
              _ActivityStat(
                icon: Icons.flag_outlined,
                label: '目标',
                value: stats?.goals,
                unit: '个',
              ),
              _ActivityStat(
                icon: Icons.task_alt,
                label: '已结束任务',
                value: stats?.ended,
                unit: '项',
              ),
              _ActivityStat(
                icon: Icons.timelapse_rounded,
                label: '累计专注',
                value: stats?.minutes,
                unit: '分钟',
              ),
            ],
          ),
          if (reportedMinutes > 0)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '自报 ${activityDurationLabel(reportedMinutes)}',
                style: text.bodySmall,
              ),
            ),
          if (week != null) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            const Divider(height: 1),
            const SizedBox(height: AppMetrics.spaceMd),
            _ActivityWeek(summary: week!, onOpenDay: onOpenActivityDay),
          ],
          if (goals.isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceXl),
            const Divider(height: 1),
            const SizedBox(height: AppMetrics.spaceLg),
            Semantics(
              container: true,
              header: true,
              child: Text('目标路径', style: text.titleMedium),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            for (final goal in goals)
              ListTile(
                key: ValueKey('profile-goal-${goal.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(goal.title, style: text.titleSmall),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => onOpenGoal(goal),
              ),
          ],
          if (error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                style: text.bodyMedium?.copyWith(color: context.appColors.error),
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
        ],
      ),
    );
  }
}

class _ActivityStat extends StatelessWidget {
  const _ActivityStat({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
  });
  final IconData icon;
  final String label;
  final int? value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: AppMetrics.iconMd, color: context.appColors.primary),
        const SizedBox(height: AppMetrics.spaceSm),
        Text(label, style: text.bodySmall),
        const SizedBox(height: AppMetrics.spaceXs),
        Text(
          value == null ? '—' : '$value $unit',
          key: ValueKey('profile-stat-$label'),
          style: text.titleMedium,
        ),
      ],
    );
  }
}

class _ActivityWeek extends StatelessWidget {
  const _ActivityWeek({required this.summary, required this.onOpenDay});

  final MissionActivityWeek summary;
  final ValueChanged<MissionActivityDay> onOpenDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maximum = summary.days.fold<int>(
      0,
      (value, day) => day.focusMinutes > value ? day.focusMinutes : value,
    );
    final total = activityDurationLabel(summary.totalFocusMinutes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('近 7 天', style: theme.textTheme.bodySmall)),
            Text(
              '$total · ${summary.activeDays} 天',
              key: const Key('profile-week-total'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final day in summary.days)
              Expanded(
                child: _ActivityDayBar(
                  day: day,
                  maximum: maximum,
                  onTap: () => onOpenDay(day),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ActivityDayBar extends StatelessWidget {
  const _ActivityDayBar({
    required this.day,
    required this.maximum,
    required this.onTap,
  });

  final MissionActivityDay day;
  final int maximum;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height = maximum == 0
        ? AppMetrics.spaceXs
        : (day.focusMinutes / maximum * 52).clamp(4.0, 52.0);
    final date = day.accessibleDateLabel;
    final focusLabel = activityDurationLabel(day.focusMinutes);

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '$date，Focus $focusLabel，结束 ${day.endedCount} 项',
      hint: '查看当天安排',
      onTap: onTap,
      child: InkWell(
        key: ValueKey('profile-activity-day-${day.date.day}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceXs),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SizedBox(
                height: 56,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: AppMotion.resolve(context, AppMotion.standard),
                    curve: AppMotion.curve,
                    width: AppMetrics.spaceXl,
                    height: height,
                    decoration: BoxDecoration(
                      color: day.focusMinutes == 0
                          ? colors.surfaceContainerHighest
                          : colors.primary,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                day.weekdayLabel,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${day.date.day}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.profile, required this.device});
  final LocalProfile profile;
  final AppDevice device;
  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _bio = TextEditingController(text: widget.profile.bio);
  bool _saving = false;
  bool _leaving = false;
  String? _error;
  bool get _dirty =>
      _name.text != widget.profile.name || _bio.text != widget.profile.bio;

  Future<void> _cancel() async {
    if (_saving || _leaving) return;
    _leaving = true;
    try {
      final leave =
          !_dirty ||
          await AppConfirmDialog.show(
            context: context,
            title: '放弃资料修改？',
            message: '尚未保存的称呼和简介将被丢弃。',
            cancelText: '继续编辑',
            confirmText: '放弃修改',
          );
      if (mounted && leave) Navigator.of(context).pop();
    } finally {
      _leaving = false;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final profile = LocalProfile(name: _name.text, bio: _bio.text).cleaned();
      await widget.device.saveProfile(profile);
      if (mounted) Navigator.of(context).pop(profile);
    } on ArgumentError catch (_) {
      if (mounted) setState(() => _error = '请填写称呼');
    } catch (_) {
      if (mounted) setState(() => _error = '资料保存失败，输入已保留，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<LocalProfile>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_cancel());
    },
    child: Dialog(
      constraints: const BoxConstraints(maxWidth: 480),
      backgroundColor: context.appColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxl),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppMetrics.spaceXxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('编辑本机资料', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppMetrics.spaceXxl),
            AppTextField(
              key: const Key('profile-name-input'),
              label: '称呼',
              hint: '你希望如何称呼自己',
              controller: _name,
              maxLines: 1,
              readOnly: _saving,
            ),
            const SizedBox(height: AppMetrics.spaceXl),
            AppTextField(
              key: const Key('profile-bio-input'),
              label: '个人简介',
              hint: '写一句想对自己说的话（选填）',
              controller: _bio,
              minLines: 2,
              maxLines: 4,
              readOnly: _saving,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppMetrics.spaceMd),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(color: context.appColors.error),
                  ),
                ),
              ),
            const SizedBox(height: AppMetrics.spaceXxl),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppMetrics.spaceMd,
              runSpacing: AppMetrics.spaceSm,
              children: [
                TextButton(
                  onPressed: _saving ? null : _cancel,
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const Key('profile-save'),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? '正在保存…' : '保存资料'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
