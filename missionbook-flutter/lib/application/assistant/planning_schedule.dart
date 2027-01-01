import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../domain/calendar_date.dart';
import '../errors/user_error_message.dart';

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
    if (map['succeeded'] is! bool) return null;
    return PlanningScheduleDelivery(
      triggeredAt: parseZonedInstant(atRaw, '投递时间'),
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
       weekdays = List.unmodifiable(weekdays.toSet().toList()..sort()),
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

  bool sameRule(PlanningScheduledTask other) =>
      kind == other.kind &&
      intervalMinutes == other.intervalMinutes &&
      hour == other.hour &&
      (minute ?? 0) == (other.minute ?? 0) &&
      listEquals(weekdays, other.weekdays) &&
      oneShotAt == other.oneShotAt;

  PlanningScheduledTask scheduledAfter(DateTime now, {DateTime? keepTime}) {
    if (sessionId.trim().isEmpty) throw ArgumentError('请选择投递会话');
    if (title.isEmpty || title.runes.length > 120) {
      throw ArgumentError('定时任务标题需在 1–120 字之间');
    }
    if (prompt.isEmpty) throw ArgumentError('定时任务执行指令不能为空');
    final next =
        keepTime ??
        computeNextScheduleRun(
          kind: kind,
          after: now,
          intervalMinutes: intervalMinutes,
          hour: hour,
          minute: minute,
          weekdays: weekdays,
          oneShotAt: oneShotAt,
        );
    if (enabled && next == null) {
      throw ArgumentError('单次定时必须指定未来时间，请重新设置 runAt');
    }
    return copyWith(nextRunAt: next, clearNextRunAt: !enabled);
  }

  String get scheduleSummary => _describe(
    kind,
    intervalMinutes: intervalMinutes,
    hour: hour,
    minute: minute,
    weekdays: weekdays,
    at: oneShotAt?.toLocal(),
  );

  /// 授权卡和管理页共用同一套时间格式，历史消息可能缺少完整规则。
  static String? describeProposal(Map<String, Object?> input) {
    final kind = PlanningScheduleKind.values
        .where((k) => k.name == input['kind'])
        .firstOrNull;
    if (kind == null) return null;
    final rawDays = input['weekdays'];
    final at = input['runAt'];
    if (kind == PlanningScheduleKind.at) return at is String ? at : null;
    final interval = input['intervalMinutes'];
    final hour = input['hour'];
    final minute = input['minute'];
    if (kind == PlanningScheduleKind.every ||
        kind == PlanningScheduleKind.after) {
      if (interval is! int) return null;
    } else if (hour is! int || (minute != null && minute is! int)) {
      return null;
    }
    return _describe(
      kind,
      intervalMinutes: interval is int ? interval : null,
      hour: hour is int ? hour : null,
      minute: minute is int ? minute : null,
      weekdays: rawDays is List ? rawDays.whereType<int>().toList() : const [],
    );
  }

  static String _describe(
    PlanningScheduleKind kind, {
    int? intervalMinutes,
    int? hour,
    int? minute,
    required List<int> weekdays,
    DateTime? at,
  }) {
    String hhmm(int h, int m) =>
        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
    return switch (kind) {
      PlanningScheduleKind.after => '延后 $intervalMinutes 分钟（单次）',
      PlanningScheduleKind.at =>
        at == null
            ? '单次定时'
            : '${calendarDate(at)} ${hhmm(at.hour, at.minute)}（单次）',
      PlanningScheduleKind.every => '每 $intervalMinutes 分钟循环',
      PlanningScheduleKind.daily => '每天 ${hhmm(hour!, minute ?? 0)}',
      PlanningScheduleKind.weekly =>
        '每周 ${_weekdayLabels(weekdays)} ${hhmm(hour!, minute ?? 0)}',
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
    final kind = PlanningScheduleKind.values
        .where((k) => k.name == map['kind'])
        .firstOrNull;
    if (kind == null || map['enabled'] is! bool) return null;
    final rawDays = (map['weekdays'] as List?)?.cast<int>() ?? const <int>[];
    final history = <PlanningScheduleDelivery>[];
    for (final item in map['history'] as List? ?? const []) {
      final entry = PlanningScheduleDelivery.fromJson(item);
      if (entry == null) return null;
      history.add(entry);
    }
    DateTime? time(String key) {
      final value = map[key] as String?;
      return value == null ? null : parseZonedInstant(value, '定时时刻');
    }

    final created = time('createdAt');
    final next = time('nextRunAt');
    final enabled = map['enabled'] as bool;
    if (created == null || (enabled && next == null)) return null;
    // 旧版创建时允许省略部分规则，落盘时也省略。只在旧数据入口还原当时的行为。
    final calendar =
        kind == PlanningScheduleKind.daily ||
        kind == PlanningScheduleKind.weekly;
    final task = PlanningScheduledTask(
      id: id,
      sessionId: sessionId,
      title: title,
      prompt: prompt,
      kind: kind,
      intervalMinutes: switch (kind) {
        PlanningScheduleKind.after => map['intervalMinutes'] as int? ?? 1,
        PlanningScheduleKind.every => map['intervalMinutes'] as int? ?? 60,
        _ => null,
      },
      hour: calendar ? map['hour'] as int? ?? 9 : null,
      minute: calendar ? map['minute'] as int? : null,
      weekdays: kind == PlanningScheduleKind.weekly
          ? (rawDays.isEmpty ? const [DateTime.monday] : rawDays)
          : const [],
      enabled: enabled,
      oneShotAt: kind == PlanningScheduleKind.at
          ? time('oneShotAt') ?? next
          : null,
      nextRunAt: next,
      lastRunAt: time('lastRunAt'),
      history: history,
      createdAt: created,
    );
    if (enabled) task.scheduledAfter(created);
    return task;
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
  if (kind == PlanningScheduleKind.daily ||
      kind == PlanningScheduleKind.weekly) {
    if (hour == null ||
        hour < 0 ||
        hour > 23 ||
        (minute ?? 0) < 0 ||
        (minute ?? 0) > 59) {
      throw ArgumentError('请提供有效的 hour（0–23）与 minute（0–59）');
    }
  }
  final m = minute ?? 0;
  switch (kind) {
    case PlanningScheduleKind.after:
    case PlanningScheduleKind.every:
      if (intervalMinutes == null ||
          intervalMinutes < 1 ||
          intervalMinutes > 525600) {
        throw ArgumentError('intervalMinutes 必须为 1–525600 的整数');
      }
      return after.toUtc().add(Duration(minutes: intervalMinutes));
    case PlanningScheduleKind.at:
      if (oneShotAt == null) throw ArgumentError('请指定单次定时的 runAt');
      return oneShotAt.isAfter(after) ? oneShotAt.toUtc() : null;
    case PlanningScheduleKind.daily:
      final h = hour!;
      var candidate = DateTime(
        nowLocal.year,
        nowLocal.month,
        nowLocal.day,
        h,
        m,
      );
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
      final h = hour!;
      final allowed = weekdays.toSet();
      if (allowed.isEmpty || allowed.any((d) => d < 1 || d > 7)) {
        throw ArgumentError('每周定时需提供 weekdays，周一至周日为 1–7');
      }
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
  Future<void>? _loading;
  Future<void>? _saving;
  bool _loaded = false;
  bool _disposed = false;
  bool _processingDue = false;
  String? _error;

  List<PlanningScheduledTask> get tasks => _tasks;
  bool get hasEnabledTasks => _tasks.any((t) => t.enabled);
  bool get loaded => _loaded;
  String? get error => _error;

  List<PlanningScheduledTask> tasksForSession(String sessionId) => [
    for (final task in _tasks)
      if (task.sessionId == sessionId) task,
  ];

  Future<void> start() async {
    if (_disposed) return;
    try {
      await ensureLoaded();
    } on StateError {
      // 读取失败保留原始存储并在管理页提供重试。
      return;
    }
    await checkDueTasks();
  }

  Future<void> ensureLoaded() async {
    if (_disposed) throw StateError('定时任务服务已关闭');
    if (!_loaded) {
      await (_loading ??= _load().whenComplete(() => _loading = null));
    }
  }

  Future<void> _load() async {
    try {
      _tasks = List.unmodifiable(await _store.loadAll());
      _loaded = true;
      _error = null;
      _armTimer();
    } catch (error) {
      debugPrint('读取定时任务失败：${error.runtimeType}');
      _error = '定时任务读取失败，原数据已保留，请重试';
      throw StateError(_error!);
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  // 管理页、工具及投递回执都修改同一份列表。只在成功落盘后发布快照，
  // 等待模型处理期间不持锁，允许用户停用、编辑或删除任务。
  Future<T> _change<T>(T Function(List<PlanningScheduledTask>) edit) async {
    await ensureLoaded();
    while (_saving != null) {
      await _saving;
    }
    if (_disposed) throw StateError('定时任务服务已关闭');
    final done = Completer<void>();
    _saving = done.future;
    try {
      final next = List.of(_tasks);
      final result = edit(next);
      if (listEquals(next, _tasks)) return result;
      final snapshot = List<PlanningScheduledTask>.unmodifiable(next);
      try {
        await _store.saveAll(snapshot);
      } catch (error) {
        debugPrint('保存定时任务失败：${error.runtimeType}');
        throw StateError('定时任务保存失败，请核对后重试');
      }
      _tasks = snapshot;
      _error = null;
      _armTimer();
      if (!_disposed) notifyListeners();
      return result;
    } finally {
      _saving = null;
      done.complete();
    }
  }

  int _indexOf(
    List<PlanningScheduledTask> tasks,
    String id, {
    PlanningScheduledTask? expected,
  }) {
    final index = tasks.indexWhere((task) => task.id == id);
    if (index < 0) throw ArgumentError('未找到定时任务，请重新查询任务编号');
    if (expected != null && tasks[index] != expected) {
      throw ArgumentError('定时任务已发生变化，请重新核对后操作');
    }
    return index;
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
  }) => _change((tasks) {
    final task = PlanningScheduledTask(
      sessionId: sessionId,
      title: title.trim(),
      prompt: prompt.trim(),
      kind: kind,
      intervalMinutes: intervalMinutes,
      hour: hour,
      minute: minute,
      weekdays: weekdays,
      oneShotAt: oneShotAt?.toUtc(),
      createdAt: _clock(),
    );
    final created = task.scheduledAfter(task.createdAt);
    tasks.add(created);
    return created;
  });

  Future<PlanningScheduledTask> update({
    required String taskId,
    PlanningScheduledTask? expected,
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
  }) => _change((tasks) {
    final index = _indexOf(tasks, taskId, expected: expected);
    final old = tasks[index];
    final replaceRule = kind != null;
    final task = PlanningScheduledTask(
      id: old.id,
      sessionId: sessionId ?? old.sessionId,
      title: title?.trim() ?? old.title,
      prompt: prompt?.trim() ?? old.prompt,
      kind: kind ?? old.kind,
      intervalMinutes:
          intervalMinutes ?? (replaceRule ? null : old.intervalMinutes),
      hour: hour ?? (replaceRule ? null : old.hour),
      minute: minute ?? (replaceRule ? null : old.minute),
      weekdays: weekdays ?? (replaceRule ? const [] : old.weekdays),
      oneShotAt: oneShotAt?.toUtc() ?? (replaceRule ? null : old.oneShotAt),
      enabled: enabled ?? old.enabled,
      createdAt: old.createdAt,
      lastRunAt: old.lastRunAt,
      history: old.history,
    );
    final keepTime = old.enabled && task.enabled && old.sameRule(task);
    return tasks[index] = task.scheduledAfter(
      _clock(),
      keepTime: keepTime ? old.nextRunAt : null,
    );
  });

  Future<void> setEnabled(String taskId, bool enabled) async {
    await update(taskId: taskId, enabled: enabled);
  }

  Future<void> deleteForSession(String sessionId) => _change((tasks) {
    tasks.removeWhere((task) => task.sessionId == sessionId);
  });

  Future<void> delete(String taskId, {PlanningScheduledTask? expected}) =>
      _change((tasks) {
        tasks.removeAt(_indexOf(tasks, taskId, expected: expected));
      });

  Future<void> runNow(String taskId) async {
    await ensureLoaded();
    final task = _tasks[_indexOf(_tasks, taskId)];
    await _deliverTask(task, advanceSchedule: false);
  }

  Future<void> checkDueTasks() async {
    if (_disposed || !_loaded || _processingDue) return;
    _processingDue = true;
    try {
      _error = null;
      final now = _clock().toUtc();
      for (final task in _tasks) {
        if (_disposed) break;
        if (task.enabled &&
            task.nextRunAt != null &&
            !task.nextRunAt!.isAfter(now)) {
          await _deliverTask(task, advanceSchedule: true);
        }
      }
    } catch (error) {
      debugPrint('更新定时投递状态失败：${error.runtimeType}');
      _error = '定时投递状态保存失败，请核对记录后重试';
    } finally {
      _processingDue = false;
      _armTimer();
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _deliverTask(
    PlanningScheduledTask task, {
    required bool advanceSchedule,
  }) async {
    if (!_runningTaskIds.add(task.id)) {
      if (!advanceSchedule) throw StateError('该任务正在投递');
      return;
    }
    final triggeredAt = _clock().toUtc();
    try {
      if (advanceSchedule) {
        final claimed = await _change((tasks) {
          // 前一个任务可能耗时很久，投递前重新核对用户是否已修改后续任务。
          final index = tasks.indexOf(task);
          if (index < 0) return false;
          tasks[index] = task
              .copyWith(enabled: task.isRecurring, lastRunAt: triggeredAt)
              .scheduledAfter(triggeredAt);
          return true;
        });
        if (!claimed || _disposed) return;
      }

      String? failure;
      try {
        await _onDeliver(task);
      } catch (error) {
        failure = userErrorMessage(error, fallback: '请检查助手设置和网络后重试');
      }
      if (_disposed) return;
      final record = PlanningScheduleDelivery(
        triggeredAt: triggeredAt,
        succeeded: failure == null,
        summary: failure == null ? '已投递到规划会话队列' : '投递失败：$failure',
      );
      await _change((tasks) {
        final index = tasks.indexWhere((current) => current.id == task.id);
        if (index < 0) return;
        final current = tasks[index];
        final history = [...current.history, record];
        tasks[index] = current.copyWith(
          lastRunAt: triggeredAt,
          history: history.length > _maxHistory
              ? history.sublist(history.length - _maxHistory)
              : history,
        );
      });
      if (!advanceSchedule && failure != null) throw StateError(failure);
    } finally {
      _runningTaskIds.remove(task.id);
      _armTimer();
    }
  }

  void _armTimer() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || _processingDue || _error != null) return;
    DateTime? earliest;
    for (final task in _tasks) {
      if (!task.enabled ||
          task.nextRunAt == null ||
          _runningTaskIds.contains(task.id)) {
        continue;
      }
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
