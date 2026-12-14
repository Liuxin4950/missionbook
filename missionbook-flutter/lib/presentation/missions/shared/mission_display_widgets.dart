import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';
import '../../../application/missions/mission_service.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../domain/entities/execution_entities.dart';
import '../../../domain/entities/mission_entities.dart';
import '../../../domain/rules/execution_event_rules.dart';
import '../../../domain/rules/mission_misc_rules.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/detail_pane.dart';
import '../form/mission_form_page.dart';
import 'mission_execution_display.dart';

/// 列表与当前任务栏共用的阶段标记；固定图标盒，行高仍随文字自然增加。
class MissionPhaseIcon extends StatelessWidget {
  const MissionPhaseIcon({super.key, required this.phase});

  final MissionPhase phase;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (phase) {
      MissionPhase.notStarted => Icons.radio_button_unchecked,
      MissionPhase.running => Icons.play_arrow_rounded,
      MissionPhase.paused => Icons.pause_rounded,
      MissionPhase.reportPending => Icons.fact_check_outlined,
      MissionPhase.closed => Icons.check_rounded,
      MissionPhase.cancelled => Icons.block_outlined,
      MissionPhase.evidencePending => Icons.upload_file_outlined,
    };
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: phase == MissionPhase.running
            ? colors.secondaryContainer
            : colors.primaryContainer,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      ),
      child: Icon(
        icon,
        size: AppMetrics.iconLg,
        color: colors.primary,
        semanticLabel: phaseLabel(phase),
      ),
    );
  }
}

/// 页面、列表和读屏使用同一套阶段文案；这些文字不作为数据库事实保存。
String phaseLabel(
  MissionPhase phase, {
  MissionScheduleRevision? schedule,
  DateTime? now,
}) {
  if (schedule != null &&
      missionAttention(phase, schedule, now ?? DateTime.now()) ==
          MissionAttention.overdue) {
    return '待处理';
  }
  return switch (phase) {
    MissionPhase.notStarted => '待开始',
    MissionPhase.running => '执行中',
    MissionPhase.paused => '已暂停',
    MissionPhase.reportPending => '待确认',
    MissionPhase.closed => '已结束',
    MissionPhase.cancelled => '已取消',
    MissionPhase.evidencePending => '待补材料',
  };
}

/// 从同一次任务查询的正式事实准备材料提示，避免“完成报告”遮盖待补材料。
String evidenceStatusLabel(MissionDetail detail) {
  if (detail.phase == MissionPhase.evidencePending) return '待补材料';
  if (detail.failures.any(
    (failure) => failure.trigger == evidenceDeadlineMissedTrigger,
  )) {
    return '材料超时';
  }
  if (detail.evidence.isNotEmpty) return '材料已提交';
  if (detail.mission.evidenceWaivedAt != null) return '已放弃提交材料';
  return '';
}

String missionOpenLabel(MissionPhase phase) => switch (phase) {
  MissionPhase.reportPending => '确认完成情况',
  MissionPhase.running || MissionPhase.paused => '进入执行任务',
  MissionPhase.closed => '查看任务详情',
  MissionPhase.cancelled => '查看取消记录',
  MissionPhase.evidencePending => '整理材料',
  MissionPhase.notStarted => '查看任务详情',
};

/// A compact location preview with a full label for assistive technology.
class MissionLocationLabel extends StatelessWidget {
  const MissionLocationLabel({
    super.key,
    required this.location,
    this.leadingText,
    this.style,
    this.iconSize = AppMetrics.iconSm,
    this.iconColor,
  });

  final String location;
  final String? leadingText;
  final TextStyle? style;
  final double iconSize;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        if (leadingText case final text?) TextSpan(text: text),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: leadingText == null ? 0 : AppMetrics.spaceSm,
              end: AppMetrics.spaceXs,
            ),
            child: Icon(
              Icons.place_outlined,
              size: iconSize,
              color:
                  iconColor ??
                  style?.color ??
                  DefaultTextStyle.of(context).style.color,
            ),
          ),
        ),
        TextSpan(text: location),
      ],
    ),
    semanticsLabel: [?leadingText, '地点：$location'].join('，'),
    style: style,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// 单条和筛选范围操作先固定快照，再展示数量，确认后共用事务提交。
Future<bool> maintainMissions(
  BuildContext context,
  MissionService service,
  MissionMaintenanceAction action,
  List<String> ids,
) async {
  if (ids.isEmpty) return false;
  final label = switch (action) {
    MissionMaintenanceAction.cancel => '取消',
    MissionMaintenanceAction.delete => '永久删除',
    MissionMaintenanceAction.reset => '撤销执行结果',
  };
  try {
    final proposal = await service.reader.prepareMaintenance(action: action, ids: ids);
    if (!context.mounted) return false;
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '$label ${proposal.items.length} 项任务？',
      message:
          '${proposal.items.take(5).map((d) => d.mission.title).join('、')}${proposal.items.length > 5 ? '等' : ''}。${switch (action) {
            MissionMaintenanceAction.cancel => '仅取消未开始任务，其他任务会跳过。',
            MissionMaintenanceAction.delete => '任务、排期、执行记录和任务材料将永久删除，不能恢复。独立来源记录和聊天保留。',
            MissionMaintenanceAction.reset => '原执行、报告及材料归入撤销历史。任务回到未开始，改为自选时间，原排期仍可追溯；请随后重新安排。',
          }}',
      confirmText: label,
      cancelText: '返回',
    );
    if (!accepted) return false;
    final result = await service.applyMaintenance(proposal);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已$label ${result['count']} 项，跳过 ${(result['skippedIds'] as List).length} 项',
          ),
        ),
      );
    }
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(userErrorMessage(error, fallback: '操作失败，请刷新后重试')),
        ),
      );
    }
    return false;
  }
}

/// 明确保存后才新建，返回仍停在来源记录；旧任务始终保持终态。
class MissionRetryButton extends StatefulWidget {
  const MissionRetryButton({
    super.key,
    required this.source,
    required this.service,
    this.secondary = false,
  });
  final MissionDetail source;
  final MissionService service;
  final bool secondary;
  @override
  State<MissionRetryButton> createState() => _MissionRetryButtonState();
}

class _MissionRetryButtonState extends State<MissionRetryButton> {
  bool _opening = false;
  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final saved = await openDetailPane<bool>(
        context,
        label: '再次尝试',
        builder: (_) => MissionFormPage.retry(
          missionService: widget.service,
          source: widget.source,
        ),
      );
      if (mounted && saved == true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已创建新的尝试，可在对应日期查看')));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.secondary
      ? OutlinedButton.icon(
          key: const Key('mission-retry'),
          onPressed: _opening ? null : _open,
          icon: const Icon(Icons.replay),
          label: const Text('再次尝试'),
        )
      : FilledButton(
          key: const Key('mission-retry'),
          onPressed: _opening ? null : _open,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(AppMetrics.actionMinHeight),
            shape: const StadiumBorder(),
          ),
          child: const Text('再次尝试'),
        );
}

/// 列表与当前任务栏共用的实时时长。只重绘当前标签，不每秒查库或写状态。
/// 固定任务按计划窗口计时，自选任务从 START 推算；后台返回不补 Timer 次数。
class MissionLiveStatus extends StatefulWidget {
  const MissionLiveStatus({
    super.key,
    required this.phase,
    required this.events,
    this.schedule,
    this.includePhase = true,
    this.includeFocusLabel = true,
    this.clock = DateTime.now,
    this.maxLines,
  });
  final MissionPhase phase;
  final List<ExecutionEvent> events;
  final MissionScheduleRevision? schedule;
  final bool includePhase;

  /// 紧凑日程省略可视前缀，时长仍取自同一执行事件计算。
  final bool includeFocusLabel;
  final DateTime Function() clock;
  final int? maxLines;
  @override
  State<MissionLiveStatus> createState() => _MissionLiveStatusState();
}

class _MissionLiveStatusState extends State<MissionLiveStatus>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _appVisible = true;
  bool _tickerEnabled = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = isAppVisible(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _configure();
  }

  @override
  void didUpdateWidget(covariant MissionLiveStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
  }

  void _configure() {
    if (!_appVisible ||
        !_tickerEnabled ||
        widget.phase != MissionPhase.running) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    // 父列表重建不重置下一次刷新，否则高频通知可能让标签一直等不到下一秒。
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = isAppVisible(state);
    _configure();
    if (mounted && _appVisible) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final times = calculateExecutionTimes(
      widget.events,
      widget.clock().toUtc(),
      schedule: widget.schedule,
    );
    return Text(
      '${widget.includePhase ? '${phaseLabel(widget.phase)} · ' : ''}'
      '${widget.includeFocusLabel ? '专注 ' : ''}'
      '${focusDuration(times.focus)}${times.clockBehind ? ' · 请校时' : ''}',
      style: Theme.of(context).textTheme.bodySmall,
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// 页面共用的动作提交器。只管理等待、重试和查询结果，不另存一份任务阶段。
/// 页面跳转必须等 execute 返回 true；保存失败不能提前进入下一页。
class MissionActionController extends ChangeNotifier {
  MissionActionController({required this.detail, required this.service});

  MissionDetail detail;
  final MissionService service;
  bool busy = false;
  bool stale = false;
  String? error;
  ExecutionCommand? pending;
  MissionDetail? conflict;
  bool _disposed = false;

  bool get canAct => !busy && !stale && pending == null;
  bool get locked => busy || pending != null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  ExecutionCommand prepare(
    ExecutionEventType type, {
    int? minutes,
    String? reason,
  }) => service.prepareExecution(
    detail: detail,
    type: type,
    minutes: minutes,
    reason: reason,
  );

  Future<bool> execute(ExecutionCommand command) async {
    if (busy) return false;
    pending = command;
    busy = true;
    error = null;
    conflict = null;
    _changed();
    try {
      await service.execute(command);
      // 当前操作页自己重读。服务的广播还会让其他页面各自查询所需的数据；
      // 两者共用数据库事实，不是把本页的 detail 直接复制给其他页面。
      final latest = await service.findDetailAndReconcile(
        missionId: detail.mission.id,
      );
      if (latest == null) throw const ExecutionConflict('任务不存在，请返回列表');
      detail = latest;
      pending = null;
      stale = false;
      return true;
    } on ExecutionConflict catch (failure) {
      pending = null;
      stale = true;
      error = failure.message;
      try {
        final active = await service.reader.findActive();
        for (final other in active) {
          if (other.mission.id != detail.mission.id &&
              other.phase == MissionPhase.running) {
            conflict = other;
            break;
          }
        }
      } catch (_) {
        // 附加查询失败不覆盖原来的动作冲突。
      }
    } on ArgumentError catch (failure) {
      pending = null;
      error = '${failure.message}';
    } catch (failure, stack) {
      debugPrint('执行动作失败：$failure\n$stack');
      // 可能已提交但响应丢失。保留原编号，重试不会再延长一次或重复结束。
      error = '保存未确认，请重试原操作，或重新读取状态；输入已保留。';
    } finally {
      busy = false;
      _changed();
    }
    return false;
  }

  Future<bool> refresh() async {
    if (busy) return false;
    busy = true;
    _changed();
    try {
      final latest = await service.findDetailAndReconcile(
        missionId: detail.mission.id,
      );
      if (latest == null) throw StateError('任务不存在');
      detail = latest;
      pending = null;
      stale = false;
      conflict = null;
      error = null;
      return true;
    } catch (_) {
      error = '读取最新状态失败，请重试';
    } finally {
      busy = false;
      _changed();
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
