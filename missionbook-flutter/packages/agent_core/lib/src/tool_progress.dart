part of 'agent_loop.dart';

/// Replaces the fixed step limit with a per-turn check for repeated tool work.
/// Supports tiered advisory reminders (like DSH repeat-tool-reminder) and an
/// optional configurable pause threshold.
final class ToolProgressPolicy {
  const ToolProgressPolicy({
    this.operation,
    this.result,
    this.writeScope,
    this.committed,
    this.reminderThresholds = const [],
    this.pauseThreshold = 3,
    this.pauseOnDuplicateWrite = true,
  });

  final Object? Function(ToolCallBlock)? operation;
  final Object? Function(ToolResultMessage)? result;

  /// Writes sharing a scope can recur when a different write in that scope
  /// succeeded in between (for instance pause, resume, pause).
  final String? Function(ToolCallBlock)? writeScope;
  final bool Function(ToolResultMessage)? committed;

  /// Consecutive no-progress repeat counts at which an advisory reminder is
  /// injected into the next step instead of immediately aborting the turn.
  final List<int> reminderThresholds;

  /// Consecutive no-progress repeat count that pauses the turn; null disables
  /// automatic pausing on read/no-progress repeats (reminders still fire).
  final int? pauseThreshold;

  /// Whether calling an identical non-read-only write twice without user
  /// confirmation pauses the turn.
  final bool pauseOnDuplicateWrite;

  static const pauseCode = 'tool_loop_paused';
  static const pauseMessage = '工具调用重复且没有新进展，已暂停本轮。可继续本轮或发送新消息。';
}

typedef _ToolProgressSample = ({String operation, String result});

final class _ToolProgress {
  _ToolProgress(this.policy)
    : _reminders =
          (policy.reminderThresholds.where((value) => value >= 2).toSet().toList()
            ..sort()),
      _maxHistory = math.max(
        6,
        (math.max(
                  policy.pauseThreshold ?? 0,
                  policy.reminderThresholds.fold<int>(
                    0,
                    (best, value) => math.max(best, value),
                  ),
                ) +
                2) *
            2,
      );

  final ToolProgressPolicy policy;
  final List<int> _reminders;
  final int _maxHistory;
  final _recent = <_ToolProgressSample>[];
  final _writes = <String>{};
  final _scopedWrites = <String, String>{};

  String _key(ToolCallBlock call) =>
      _canonical(policy.operation?.call(call) ?? [call.name, call.input]);

  int _trailingRepeatsFor(String operation) {
    var highest = 0;
    for (final period in const [1, 2]) {
      var repeats = 1;
      while (true) {
        final length = period * (repeats + 1);
        final start = _recent.length - length;
        if (start < 0) break;
        if (_recent[start].operation != operation) break;
        final matches = List.generate(
          length - period,
          (index) => _recent[start + index] == _recent[start + index + period],
        ).every((equal) => equal);
        if (!matches) break;
        repeats++;
      }
      if (repeats > highest) highest = repeats;
    }
    return highest;
  }

  /// Checks whether executing [call] next would exceed [ToolProgressPolicy.pauseThreshold].
  bool repeatsResult(ToolCallBlock call) {
    final threshold = policy.pauseThreshold;
    if (threshold == null || threshold < 2) return false;
    final operation = _key(call);
    for (final period in const [1, 2]) {
      final length = period * threshold;
      final start = _recent.length - length;
      if (start < 0 || _recent[start].operation != operation) continue;
      if (List.generate(
        length - period,
        (index) => _recent[start + index] == _recent[start + index + period],
      ).every((equal) => equal)) {
        return true;
      }
    }
    return false;
  }

  bool repeatsWrite(ToolCallBlock call) {
    if (!policy.pauseOnDuplicateWrite) return false;
    final key = _key(call);
    final scope = policy.writeScope?.call(call);
    return scope == null ? _writes.contains(key) : _scopedWrites[scope] == key;
  }

  void resetRepeats() {
    _recent.clear();
  }

  /// Records a completed tool result and returns an optional advisory reminder
  /// when consecutive no-progress repeats hit one of [ToolProgressPolicy.reminderThresholds].
  ({int count, String notice})? record(
    ToolCallBlock call,
    ToolResultMessage output, {
    required bool? readOnly,
    bool fromHistory = false,
  }) {
    final operation = _key(call);
    final committed =
        readOnly == false &&
        !output.isError &&
        (policy.committed?.call(output) ?? true);
    if (committed) {
      final scope = policy.writeScope?.call(call);
      if (scope == null) {
        _writes.add(operation);
      } else {
        _scopedWrites[scope] = operation;
      }
      // A committed write is progress even if the tool returns the same text.
      _recent.clear();
      return null;
    }
    if (fromHistory) return null;
    final result = policy.result?.call(output) ?? output.text;
    _recent.add((
      operation: operation,
      result: _canonical([output.isError, output.errorCode, result]),
    ));
    if (_recent.length > _maxHistory) _recent.removeAt(0);
    if (_reminders.isEmpty) return null;
    final repeats = _trailingRepeatsFor(operation);
    if (!_reminders.contains(repeats)) return null;
    final previewRaw = jsonEncode(call.input);
    final preview = previewRaw.length > 240
        ? '${previewRaw.substring(0, 240)}…'
        : previewRaw;
    final first = repeats == _reminders.first;
    final notice = first
        ? '提示：工具 ${call.name} 已连续 $repeats 次以相同参数返回相同结果。请检查是否陷入重复，换用其他参数/工具，或直接汇总当前进展。'
        : '强提醒：工具 ${call.name} 已连续 $repeats 次无新进展（参数：$preview）。请立刻停止重复调用，改用替代路径、修正参数或向用户说明阻塞原因。';
    return (count: repeats, notice: notice);
  }

  static String _canonical(Object? value) => jsonEncode(_sorted(value));

  static Object? _sorted(Object? value) => switch (value) {
    Map<String, Object?>() => {
      for (final key in value.keys.toList()..sort()) key: _sorted(value[key]),
    },
    List<Object?>() => value.map(_sorted).toList(),
    _ => value,
  };
}

final class _ToolLoopPaused implements Exception {
  const _ToolLoopPaused();
}
