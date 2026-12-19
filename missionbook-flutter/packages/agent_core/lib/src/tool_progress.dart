part of 'agent_loop.dart';

/// Replaces the fixed step limit with a per-turn check for repeated tool work.
/// A host can supply identities for aliases and omit volatile output metadata.
final class ToolProgressPolicy {
  const ToolProgressPolicy({
    this.operation,
    this.result,
    this.writeScope,
    this.committed,
  });

  final Object? Function(ToolCallBlock)? operation;
  final Object? Function(ToolResultMessage)? result;

  /// Writes sharing a scope can recur when a different write in that scope
  /// succeeded in between (for instance pause, resume, pause).
  final String? Function(ToolCallBlock)? writeScope;
  final bool Function(ToolResultMessage)? committed;

  static const pauseCode = 'tool_loop_paused';
  static const pauseMessage = '工具调用重复且没有新进展，已暂停本轮。可继续本轮或发送新消息。';
}

typedef _ToolProgressSample = ({String operation, String result});

final class _ToolProgress {
  _ToolProgress(this.policy);

  final ToolProgressPolicy policy;
  final _recent = <_ToolProgressSample>[];
  final _writes = <String>{};
  final _scopedWrites = <String, String>{};

  String _key(ToolCallBlock call) =>
      _canonical(policy.operation?.call(call) ?? [call.name, call.input]);

  bool repeatsResult(ToolCallBlock call) {
    final operation = _key(call);
    const repeats = 3;
    for (final period in [1, 2]) {
      final length = period * repeats;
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
    final key = _key(call);
    final scope = policy.writeScope?.call(call);
    return scope == null ? _writes.contains(key) : _scopedWrites[scope] == key;
  }

  void record(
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
    } else if (!fromHistory) {
      final result = policy.result?.call(output) ?? output.text;
      _recent.add((
        operation: operation,
        result: _canonical([output.isError, output.errorCode, result]),
      ));
      if (_recent.length > 6) _recent.removeAt(0);
    }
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
