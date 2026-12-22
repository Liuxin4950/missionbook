part of 'assistant_controller.dart';

/// 一个用户输入共享一份恢复预算。模型内部的 HTTP 重试不重跑已执行的工具。
extension _PlanningRecovery on AssistantController {
  static const _limit = 2;

  void _cancelRecovery() {
    if (recoveryPending) _sessions._errorMessage = null;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _turnGeneration++;
  }

  void _schedulePostTurnContinuation(
    String sessionId,
    AgentRunResult result,
    int generation,
  ) {
    if (_closed ||
        _disposed ||
        generation != _turnGeneration ||
        currentSessionId != sessionId ||
        (_sessions._sendCancelled && !_sessions._connectionInterrupted)) {
      return;
    }
    if (result.reason == AgentStopReason.completed) {
      if (_drainingQueue) {
        _queuedDrainGeneration = generation;
      } else {
        scheduleMicrotask(() {
          if (generation == _turnGeneration) {
            unawaited(_drainAfterTurn(sessionId));
          }
        });
      }
      return;
    }
    final failure = result.failure;
    final cause = failure?.cause;
    final model = cause is ModelException ? cause : null;
    final retry = switch (result.reason) {
      AgentStopReason.cancelled => _sessions._connectionInterrupted,
      AgentStopReason.maxSteps || AgentStopReason.maxTokens => true,
      AgentStopReason.failed
          when model?.statusCode != null &&
              const {400, 401, 402, 403, 404}.contains(model?.statusCode) =>
        false,
      AgentStopReason.failed =>
        model?.retryable == true ||
            const {
              'empty_answer',
              'invalid_response',
              'turn_timeout',
              'rate_limit',
              'stream_interrupted',
              'request_timeout',
              'timeout',
              'transport_error',
            }.contains(failure?.code),
      _ => false,
    };
    if (!retry ||
        _recoveryAttempts >= _limit ||
        needsOutcomeResolution ||
        _sessions.active?.needsReopen == true ||
        !isProfileSelectable(modelProfileId)) {
      final reason = needsOutcomeResolution
          ? '写入结果未知，请先核对操作'
          : failure?.message ??
                (result.reason == AgentStopReason.refused
                    ? '模型拒绝了本次请求'
                    : '本轮中断，请检查模型设置');
      unawaited(
        _blockTurn(
          sessionId,
          failure?.code ?? result.reason.name,
          retry && _recoveryAttempts >= _limit
              ? '已自动续接 $_limit 次，仍未完成。$reason'
              : reason,
        ),
      );
      return;
    }
    final attempt = ++_recoveryAttempts;
    final backoff = Duration(milliseconds: 250 << (attempt - 1));
    final requested = model?.retryAfter;
    final delay = requested != null && requested > backoff
        ? requested
        : backoff;
    void run() {
      if (generation != _turnGeneration) return;
      _recoveryTimer = null;
      if (_closed || _disposed || currentSessionId != sessionId || isRunning) {
        return;
      }
      if (isBusy) {
        _recoveryTimer = Timer(const Duration(milliseconds: 250), run);
        return;
      }
      if (!canContinueInterrupted) {
        unawaited(
          _blockTurn(sessionId, 'resume_unavailable', '当前会话无法继续，请核对操作和模型设置'),
        );
        return;
      }
      unawaited(_sessions.resume(automatic: true));
    }

    _recoveryTimer = Timer(delay, run);
    final wait = delay.inMilliseconds < 1000
        ? '${delay.inMilliseconds} 毫秒'
        : '${(delay.inMilliseconds / 1000).ceil()} 秒';
    final reason = switch (result.reason) {
      AgentStopReason.maxTokens => '单次回复已截断',
      AgentStopReason.maxSteps => '本轮已达到步数上限',
      AgentStopReason.cancelled => '连接中断',
      _ => failure?.message ?? '响应中断',
    };
    _setError('$reason。$wait 后自动续接（$attempt/$_limit）');
  }

  Future<void> _blockTurn(String sessionId, String code, String message) async {
    if (_closed || _disposed || currentSessionId != sessionId) {
      return;
    }
    if (!hasActiveArmedPlanningGoal) {
      _setError(message);
      return;
    }
    final current = _planningGoals[sessionId]!;
    final blocked = current.copyWith(
      revision: current.revision + 1,
      phase: PlanningGoalPhase.blocked,
      blockedReason: PlanningGoalBlockedReason(code: code, message: message),
      updatedAt: _clock(),
    );
    _armedGoalSessions.remove(sessionId);
    _planningGoals[sessionId] = blocked;
    _setError(message);
    try {
      await _planningGoalStore.save(blocked);
    } catch (_) {
      if (!_closed && !_disposed && currentSessionId == sessionId) {
        _setError('$message。目标阻塞状态保存失败，请检查本地存储');
      }
    }
  }
}
