import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

/// 规划模式定时任务触发周期类型。
enum PlanningScheduleKind {
  after('延后一次'),
  at('定时一次'),
  every('每隔循环'),
  daily('每日定时'),
  weekly('每周定时');

  const PlanningScheduleKind(this.label);
  final String label;
}

class PlanningScheduleDelivery {
  const PlanningScheduleDelivery({
    required this.triggeredAt,
    required this.succeeded,
    required this.summary,
  });

  final DateTime triggeredAt;
  final bool succeeded;
  final String summary;

  Map<String, Object?> toJson() => {
    'triggeredAt': triggeredAt.toUtc().toIso8601String(),
    'succeeded': succeeded,
    'summary': summary,
  };

  static PlanningScheduleDelivery? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final atRaw = map['triggeredAt'] as String?;
    final summary = map['summary'] as String?;
    if (atRaw == null || summary == null) return null;
    final at = DateTime.tryParse(atRaw);
    if (at == null) return null;
    return PlanningScheduleDelivery(
      triggeredAt: at.toUtc(),
      succeeded: map['succeeded'] == true,
      summary: summary,
    );
  }
}

class PlanningScheduledTask {
  PlanningScheduledTask({
    String? id,
    required this.sessionId,
    required this.title,
    required this.prompt,
    required this.kind,
    this.intervalMinutes,
    this.hour,
    this.minute,
    List<int> weekdays = const [],
    this.enabled = true,
    this.oneShotAt,
    this.nextRunAt,
    this.lastRunAt,
    List<PlanningScheduleDelivery> history = const [],
    DateTime? createdAt,
  }) : id = id ?? 'psched-${const Uuid().v4()}',
       weekdays = List.unmodifiable(weekdays),
       history = List.unmodifiable(history),
       createdAt = (createdAt ?? DateTime.now()).toUtc();

  final String id;
  final String sessionId;
  final String title;
  final String prompt;
  final PlanningScheduleKind kind;
  final int? intervalMinutes;
  final int? hour;
  final int? minute;
  /// ISO 星期 1（周一）.. 7（周日）。
  final List<int> weekdays;
  final bool enabled;
  /// `kind == at` 的原始单次目标时间，停用后再启用不会丢失。
  final DateTime? oneShotAt;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final List<PlanningScheduleDelivery> history;
  final DateTime createdAt;

  bool get isRecurring =>
      kind == PlanningScheduleKind.every ||
      kind == PlanningScheduleKind.daily ||
      kind == PlanningScheduleKind.weekly;

  String get scheduleSummary {
    String hhmm(int h, int m) =>
        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
    return switch (kind) {
      PlanningScheduleKind.after => '延后 ${intervalMinutes ?? 1} 分钟（单次）',
      PlanningScheduleKind.at =>
        nextRunAt == null
            ? '单次定时'
            : '${nextRunAt!.toLocal().month}/${nextRunAt!.toLocal().day} ${hhmm(nextRunAt!.toLocal().hour, nextRunAt!.toLocal().minute)}（单次）',
      PlanningScheduleKind.every => '每 ${intervalMinutes ?? 60} 分钟循环',
      PlanningScheduleKind.daily => '每天 ${hhmm(hour ?? 9, minute ?? 0)}',
      PlanningScheduleKind.weekly =>
        '每周 ${_weekdayLabels(weekdays)} ${hhmm(hour ?? 9, minute ?? 0)}',
    };
  }

  static String _weekdayLabels(List<int> days) {
    const names = {1: '一', 2: '二', 3: '三', 4: '四', 5: '五', 6: '六', 7: '日'};
    return [for (final d in days) '周${names[d] ?? d}'].join('、');
  }

  PlanningScheduledTask copyWith({
    String? sessionId,
    String? title,
    String? prompt,
    PlanningScheduleKind? kind,
    int? intervalMinutes,
    int? hour,
    int? minute,
    List<int>? weekdays,
    bool? enabled,
    DateTime? oneShotAt,
    DateTime? nextRunAt,
    bool clearNextRunAt = false,
    DateTime? lastRunAt,
    List<PlanningScheduleDelivery>? history,
  }) => PlanningScheduledTask(
    id: id,
    sessionId: sessionId ?? this.sessionId,
    title: title ?? this.title,
    prompt: prompt ?? this.prompt,
    kind: kind ?? this.kind,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    weekdays: weekdays ?? this.weekdays,
    enabled: enabled ?? this.enabled,
    oneShotAt: oneShotAt ?? this.oneShotAt,
    nextRunAt: clearNextRunAt ? null : nextRunAt ?? this.nextRunAt,
    lastRunAt: lastRunAt ?? this.lastRunAt,
    history: history ?? this.history,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'title': title,
    'prompt': prompt,
    'kind': kind.name,
    'intervalMinutes': ?intervalMinutes,
    'hour': ?hour,
    'minute': ?minute,
    if (weekdays.isNotEmpty) 'weekdays': weekdays,
    'enabled': enabled,
    'oneShotAt': ?oneShotAt?.toUtc().toIso8601String(),
    'nextRunAt': ?nextRunAt?.toUtc().toIso8601String(),
    'lastRunAt': ?lastRunAt?.toUtc().toIso8601String(),
    if (history.isNotEmpty) 'history': [for (final h in history) h.toJson()],
    'createdAt': createdAt.toIso8601String(),
  };

  static PlanningScheduledTask? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final id = (map['id'] as String?)?.trim() ?? '';
    final sessionId = (map['sessionId'] as String?)?.trim() ?? '';
    final title = (map['title'] as String?)?.trim() ?? '';
    final prompt = (map['prompt'] as String?)?.trim() ?? '';
    if (id.isEmpty || sessionId.isEmpty || title.isEmpty || prompt.isEmpty) {
      return null;
    }
    final kind =
        PlanningScheduleKind.values
            .where((k) => k.name == map['kind'])
            .firstOrNull ??
        PlanningScheduleKind.every;
    final rawDays = map['weekdays'];
    final rawHistory = map['history'];
    return PlanningScheduledTask(
      id: id,
      sessionId: sessionId,
      title: title,
      prompt: prompt,
      kind: kind,
      intervalMinutes: map['intervalMinutes'] is int
          ? map['intervalMinutes']! as int
          : null,
      hour: map['hour'] is int ? map['hour']! as int : null,
      minute: map['minute'] is int ? map['minute']! as int : null,
      weekdays: rawDays is List
          ? [
              for (final d in rawDays)
                if (d is int && d >= 1 && d <= 7) d,
            ]
          : const [],
      enabled: map['enabled'] != false,
      oneShotAt: map['oneShotAt'] is String
          ? DateTime.tryParse(map['oneShotAt']! as String)?.toUtc()
          : (kind == PlanningScheduleKind.at && map['nextRunAt'] is String
                ? DateTime.tryParse(map['nextRunAt']! as String)?.toUtc()
                : null),
      nextRunAt: map['nextRunAt'] is String
          ? DateTime.tryParse(map['nextRunAt']! as String)?.toUtc()
          : null,
      lastRunAt: map['lastRunAt'] is String
          ? DateTime.tryParse(map['lastRunAt']! as String)?.toUtc()
          : null,
      history: rawHistory is List
          ? [
              for (final h in rawHistory)
                ?PlanningScheduleDelivery.fromJson(h),
            ]
          : const [],
      createdAt: map['createdAt'] is String
          ? DateTime.tryParse(map['createdAt']! as String)?.toUtc()
          : null,
    );
  }
}

/// 根据规则与当前时刻计算下一次未来触发时间（自动跨过错过的多次周期实现合并投递）。
DateTime? computeNextScheduleRun({
  required PlanningScheduleKind kind,
  required DateTime after,
  int? intervalMinutes,
  int? hour,
  int? minute,
  List<int> weekdays = const [],
  DateTime? oneShotAt,
}) {
  final nowLocal = after.toLocal();
  switch (kind) {
    case PlanningScheduleKind.after:
      final mins = (intervalMinutes ?? 1).clamp(1, 525600);
      return after.toUtc().add(Duration(minutes: mins));
    case PlanningScheduleKind.at:
      if (oneShotAt == null) return null;
      return oneShotAt.toUtc().isAfter(after.toUtc())
          ? oneShotAt.toUtc()
          : null;
    case PlanningScheduleKind.every:
      final mins = (intervalMinutes ?? 60).clamp(1, 525600);
      return after.toUtc().add(Duration(minutes: mins));
    case PlanningScheduleKind.daily:
      final h = (hour ?? 9).clamp(0, 23);
      final m = (minute ?? 0).clamp(0, 59);
      var candidate = DateTime(nowLocal.year, nowLocal.month, nowLocal.day, h, m);
      if (!candidate.isAfter(nowLocal)) {
        candidate = DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day + 1,
          h,
          m,
        );
      }
      return candidate.toUtc();
    case PlanningScheduleKind.weekly:
      final h = (hour ?? 9).clamp(0, 23);
      final m = (minute ?? 0).clamp(0, 59);
      final allowed = (weekdays.isEmpty ? const [1] : weekdays)
          .where((d) => d >= 1 && d <= 7)
          .toSet();
      if (allowed.isEmpty) return null;
      for (var offset = 0; offset <= 7; offset++) {
        final day = DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day + offset,
          h,
          m,
        );
        if (allowed.contains(day.weekday) && day.isAfter(nowLocal)) {
          return day.toUtc();
        }
      }
      return null;
  }
}

abstract interface class PlanningScheduleStore {
  Future<List<PlanningScheduledTask>> loadAll();
  Future<void> saveAll(List<PlanningScheduledTask> tasks);
}

class MemoryPlanningScheduleStore implements PlanningScheduleStore {
  List<PlanningScheduledTask> _tasks = const [];

  @override
  Future<List<PlanningScheduledTask>> loadAll() async => List.of(_tasks);

  @override
  Future<void> saveAll(List<PlanningScheduledTask> tasks) async {
    _tasks = List.unmodifiable(tasks);
  }
}

typedef PlanningScheduleDeliveryHandler =
    Future<void> Function(PlanningScheduledTask task);

/// 规划模式定时任务运行时：单定时器合并调度、停机错过合并投递、最多保留 50 条投递记录。
class PlanningScheduleService extends ChangeNotifier {
  PlanningScheduleService({
    required PlanningScheduleStore store,
    required PlanningScheduleDeliveryHandler onDeliver,
    DateTime Function()? clock,
  }) : _store = store,
       _onDeliver = onDeliver,
       _clock = clock ?? DateTime.now;

  static const _maxHistory = 50;
  static const _maxTimerDelay = Duration(days: 7);

  final PlanningScheduleStore _store;
  final PlanningScheduleDeliveryHandler _onDeliver;
  final DateTime Function() _clock;

  List<PlanningScheduledTask> _tasks = const [];
  final Set<String> _runningTaskIds = {};
  Timer? _timer;
  bool _started = false;
  bool _disposed = false;
  bool _processingDue = false;

  List<PlanningScheduledTask> get tasks => _tasks;
  bool get hasEnabledTasks => _tasks.any((t) => t.enabled);

  List<PlanningScheduledTask> tasksForSession(String sessionId) => [
    for (final task in _tasks)
      if (task.sessionId == sessionId) task,
  ];

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _tasks = List.unmodifiable(await _store.loadAll());
    if (_disposed) return;
    notifyListeners();
    await checkDueTasks();
  }

  Future<PlanningScheduledTask> create({
    required String sessionId,
    required String title,
    required String prompt,
    required PlanningScheduleKind kind,
    int? intervalMinutes,
    int? hour,
    int? minute,
    List<int> weekdays = const [],
    DateTime? oneShotAt,
  }) async {
    final trimmedTitle = title.trim();
    final trimmedPrompt = prompt.trim();
    if (trimmedTitle.isEmpty || trimmedTitle.runes.length > 120) {
      throw ArgumentError('定时任务标题需在 1–120 字之间');
    }
    if (trimmedPrompt.isEmpty) {
      throw ArgumentError('定时任务执行指令不能为空');
    }
    final now = _clock();
    final nextRun = computeNextScheduleRun(
      kind: kind,
      after: now,
      intervalMinutes: intervalMinutes,
      hour: hour,
      minute: minute,
      weekdays: weekdays,
      oneShotAt: oneShotAt,
    );
    if (nextRun == null) {
      throw ArgumentError('定时时间必须在当前时刻之后');
    }
    final task = PlanningScheduledTask(
      sessionId: sessionId,
      title: trimmedTitle,
      prompt: trimmedPrompt,
      kind: kind,
      intervalMinutes: intervalMinutes,
      hour: hour,
      minute: minute,
      weekdays: weekdays,
      enabled: true,
      oneShotAt: kind == PlanningScheduleKind.at ? oneShotAt?.toUtc() : null,
      nextRunAt: nextRun,
      createdAt: now,
    );
    _tasks = List.unmodifiable([..._tasks, task]);
    await _store.saveAll(_tasks);
    _armTimer();
    notifyListeners();
    return task;
  }

  Future<void> update({
    required String taskId,
    String? title,
    String? prompt,
    String? sessionId,
    PlanningScheduleKind? kind,
    int? intervalMinutes,
    int? hour,
    int? minute,
    List<int>? weekdays,
    DateTime? oneShotAt,
    bool? enabled,
  }) async {
    final now = _clock();
    final updated = <PlanningScheduledTask>[];
    var changed = false;
    for (final task in _tasks) {
      if (task.id != taskId) {
        updated.add(task);
        continue;
      }
      final nextTitle = (title ?? task.title).trim();
      final nextPrompt = (prompt ?? task.prompt).trim();
      if (nextTitle.isEmpty || nextTitle.runes.length > 120) {
        throw ArgumentError('定时任务标题需在 1–120 字之间');
      }
      if (nextPrompt.isEmpty) {
        throw ArgumentError('定时任务执行指令不能为空');
      }
      final nextKind = kind ?? task.kind;
      final nextOneShot = nextKind == PlanningScheduleKind.at
          ? (oneShotAt ?? task.oneShotAt)?.toUtc()
          : null;
      final nextEnabled = enabled ?? task.enabled;
      final nextRun = nextEnabled
          ? computeNextScheduleRun(
              kind: nextKind,
              after: now,
              intervalMinutes: intervalMinutes ?? task.intervalMinutes,
              hour: hour ?? task.hour,
              minute: minute ?? task.minute,
              weekdays: weekdays ?? task.weekdays,
              oneShotAt: nextOneShot,
            )
          : null;
      changed = true;
      updated.add(
        task.copyWith(
          sessionId: sessionId,
          title: nextTitle,
          prompt: nextPrompt,
          kind: nextKind,
          intervalMinutes: intervalMinutes ?? task.intervalMinutes,
          hour: hour ?? task.hour,
          minute: minute ?? task.minute,
          weekdays: weekdays ?? task.weekdays,
          oneShotAt: nextOneShot,
          enabled: nextEnabled && nextRun != null,
          nextRunAt: nextRun,
          clearNextRunAt: !nextEnabled || nextRun == null,
        ),
      );
    }
    if (!changed) return;
    _tasks = List.unmodifiable(updated);
    await _store.saveAll(_tasks);
    _armTimer();
    notifyListeners();
  }

  Future<void> setEnabled(String taskId, bool enabled) async {
    final now = _clock();
    final updated = <PlanningScheduledTask>[];
    var changed = false;
    for (final task in _tasks) {
      if (task.id != taskId) {
        updated.add(task);
        continue;
      }
      changed = true;
      final nextRun = enabled
          ? (task.nextRunAt != null && task.nextRunAt!.isAfter(now.toUtc())
                ? task.nextRunAt
                : computeNextScheduleRun(
                    kind: task.kind,
                    after: now,
                    intervalMinutes: task.intervalMinutes,
                    hour: task.hour,
                    minute: task.minute,
                    weekdays: task.weekdays,
                    oneShotAt: task.oneShotAt,
                  ))
          : null;
      updated.add(
        task.copyWith(
          enabled: enabled && nextRun != null,
          nextRunAt: nextRun,
          clearNextRunAt: !enabled || nextRun == null,
        ),
      );
    }
    if (!changed) return;
    _tasks = List.unmodifiable(updated);
    await _store.saveAll(_tasks);
    _armTimer();
    notifyListeners();
  }

  Future<void> deleteForSession(String sessionId) async {
    final next = _tasks.where((t) => t.sessionId != sessionId).toList();
    if (next.length == _tasks.length) return;
    _tasks = List.unmodifiable(next);
    await _store.saveAll(_tasks);
    _armTimer();
    notifyListeners();
  }

  Future<void> delete(String taskId) async {
    final next = _tasks.where((t) => t.id != taskId).toList();
    if (next.length == _tasks.length) return;
    _tasks = List.unmodifiable(next);
    await _store.saveAll(_tasks);
    _armTimer();
    notifyListeners();
  }

  Future<void> runNow(String taskId) async {
    final task = _tasks.where((t) => t.id == taskId).firstOrNull;
    if (task == null) return;
    await _deliverTask(task, advanceSchedule: false);
  }

  Future<void> checkDueTasks() async {
    if (_disposed || _processingDue) return;
    _processingDue = true;
    try {
      final nowUtc = _clock().toUtc();
      final due = [
        for (final task in _tasks)
          if (task.enabled &&
              task.nextRunAt != null &&
              !task.nextRunAt!.isAfter(nowUtc))
            task,
      ];
      for (final task in due) {
        if (_disposed) break;
        await _deliverTask(task, advanceSchedule: true);
      }
    } finally {
      _processingDue = false;
      _armTimer();
    }
  }

  Future<void> _deliverTask(
    PlanningScheduledTask task, {
    required bool advanceSchedule,
  }) async {
    if (!_runningTaskIds.add(task.id)) return;
    final triggeredAt = _clock().toUtc();
    try {
      // 先推进并持久化下一次触发时刻，避免 _onDeliver 耗时较长导致：
      // 1) 进程重启重复触发同一周期；2) 循环任务间隔短于耗时引发无限背靠背重发；
      // 3) 覆盖用户在投递期间手动关闭的开关状态。
      if (advanceSchedule) {
        final advanced = <PlanningScheduledTask>[];
        for (final current in _tasks) {
          if (current.id != task.id) {
            advanced.add(current);
            continue;
          }
          if (!current.isRecurring) {
            advanced.add(
              current.copyWith(
                enabled: false,
                clearNextRunAt: true,
                lastRunAt: triggeredAt,
              ),
            );
          } else {
            final nextRun = computeNextScheduleRun(
              kind: current.kind,
              after: triggeredAt,
              intervalMinutes: current.intervalMinutes,
              hour: current.hour,
              minute: current.minute,
              weekdays: current.weekdays,
            );
            advanced.add(
              current.copyWith(
                enabled: current.enabled && nextRun != null,
                nextRunAt: nextRun,
                clearNextRunAt: nextRun == null,
                lastRunAt: triggeredAt,
              ),
            );
          }
        }
        _tasks = List.unmodifiable(advanced);
        await _store.saveAll(_tasks);
        if (!_disposed) notifyListeners();
      }

      var succeeded = true;
      var summary = '已投递到规划会话队列';
      try {
        await _onDeliver(task);
      } catch (error) {
        succeeded = false;
        summary = '投递失败：$error';
      }
      final record = PlanningScheduleDelivery(
        triggeredAt: triggeredAt,
        succeeded: succeeded,
        summary: summary,
      );
      final updated = <PlanningScheduledTask>[];
      for (final current in _tasks) {
        if (current.id != task.id) {
          updated.add(current);
          continue;
        }
        final history = [...current.history, record];
        final trimmedHistory = history.length > _maxHistory
            ? history.sublist(history.length - _maxHistory)
            : history;
        updated.add(current.copyWith(lastRunAt: triggeredAt, history: trimmedHistory));
      }
      _tasks = List.unmodifiable(updated);
      await _store.saveAll(_tasks);
      if (!_disposed) notifyListeners();
    } finally {
      _runningTaskIds.remove(task.id);
    }
  }

  void _armTimer() {
    _timer?.cancel();
    _timer = null;
    if (_disposed) return;
    DateTime? earliest;
    for (final task in _tasks) {
      if (!task.enabled || task.nextRunAt == null) continue;
      if (earliest == null || task.nextRunAt!.isBefore(earliest)) {
        earliest = task.nextRunAt;
      }
    }
    if (earliest == null) return;
    final rawDelay = earliest.difference(_clock().toUtc());
    final delay = rawDelay <= Duration.zero
        ? const Duration(milliseconds: 50)
        : (rawDelay > _maxTimerDelay ? _maxTimerDelay : rawDelay);
    _timer = Timer(delay, () => unawaited(checkDueTasks()));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
