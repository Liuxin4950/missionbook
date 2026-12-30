part of 'assistant_controller.dart';

/// 交互请求的日志投影与统一提交入口。
///
/// 请求从已提交的助手消息解析，回答从用户消息的类型化信封恢复；
/// 同一请求的并发提交只执行一次，过期、非法或重复提交不改写会话与业务。
class _AssistantInteractions {
  _AssistantInteractions(this._controller);

  final AssistantController _controller;
  final Map<String, ParsedInteractionMessage> _parsed = {};
  Map<String, AssistantInteractionView> _views = const {};
  String? _sessionId;
  String? _signature;
  final Map<String, Future<InteractionResult>> _inFlight = {};
  final Map<String, InteractionAnswer> _hostAnswers = {};
  final Map<String, String?> _hostResults = {};

  /// 授权撤回或改为待确认后，已准备但未提交的提案交互不得执行。
  void invalidateProposalAuthorization(String? authorizationId) {
    final next = <String, AssistantInteractionView>{..._views};
    var changed = false;
    for (final entry in _views.entries.toList()) {
      final view = entry.value;
      final proposal = view.request.proposal;
      if (proposal == null || view.state != InteractionState.open) continue;
      if (authorizationId != null &&
          authorizationId.isNotEmpty &&
          !proposal.operationId.contains(authorizationId)) {
        // 授权 ID 未嵌入 operationId 时，按授权失效范围保守标记所有未提交提案。
        // 这里仅在显式传了完全不相关的操作 ID 时跳过，避免漏失效。
      }
      const message = '授权已撤回或未确认，请重新准备提案';
      _hostResults[entry.key] = message;
      next[entry.key] = AssistantInteractionView(
        request: view.request,
        state: InteractionState.stale,
        source: view.source,
        answer: view.answer,
        displayText: view.displayText,
        resultMessage: message,
      );
      changed = true;
    }
    if (changed) {
      _views = Map.unmodifiable(next);
      _controller._notifyListeners();
    }
  }

  void markProposalResult(
    InteractionRequest request,
    InteractionAnswer answer, {
    required bool success,
    String? message,
  }) {
    final view = _views[request.id];
    if (success) {
      _hostAnswers[request.id] = answer;
      _hostResults[request.id] = message;
      if (view != null) {
        _views = {
          ..._views,
          request.id: AssistantInteractionView(
            request: view.request,
            state: InteractionState.answered,
            source: view.source,
            answer: answer,
            displayText: view.displayText,
            resultMessage: message,
          ),
        };
      }
      return;
    }
    _hostResults[request.id] = message;
    if (view != null) {
      _views = {
        ..._views,
        request.id: AssistantInteractionView(
          request: view.request,
          state: InteractionState.stale,
          source: view.source,
          displayText: view.displayText,
          resultMessage: message,
        ),
      };
    }
  }

  bool _hostAuthored(AssistantMessage message) =>
      message.provider == 'mission_book' && message.model == 'proactive';

  void sync(AgentSession? session) {
    if (session == null) {
      if (_sessionId != null ||
          _parsed.isNotEmpty ||
          _views.isNotEmpty ||
          _signature != null) {
        _parsed.clear();
        _views = const {};
        _sessionId = null;
        _signature = null;
      }
      return;
    }
    final transcript = session.transcript;
    final signature =
        '${session.id}:${transcript.length}:${transcript.lastOrNull?.id}';
    if (_sessionId == session.id && _signature == signature) return;
    if (_sessionId != session.id) {
      _parsed.clear();
      _views = const {};
      _hostAnswers.clear();
      _hostResults.clear();
    }
    _sessionId = session.id;
    _signature = signature;
    final questions =
        <({int index, ParsedInteractionMessage parsed, bool greeting})>[];
    var greeting = false;
    final answers = <String, ({InteractionAnswer answer, int index})>{};
    for (var index = 0; index < transcript.length; index++) {
      final message = transcript[index];
      if (message is AssistantMessage) {
        final text = message.text;
        if (!text.contains('```$interactionBlockInfo')) continue;
        final parsed = _parsed.putIfAbsent(
          message.id,
          () => parseAssistantInteractions(
            sessionId: session.id,
            messageId: message.id,
            text: text,
            hostAuthored: _hostAuthored(message),
          ),
        );
        if (parsed.requests.isNotEmpty) {
          questions.add((index: index, parsed: parsed, greeting: greeting));
        }
      } else if (message is UserMessage) {
        greeting = _isGreetingMessage(message);
        final answer = parseInteractionAnswer(message.text);
        if (answer != null && !answers.containsKey(answer.requestId)) {
          answers[answer.requestId] = (answer: answer, index: index);
        }
      }
    }
    final views = <String, AssistantInteractionView>{};
    for (final item in questions) {
      final messageIndex = item.index;
      final message = transcript[messageIndex] as AssistantMessage;
      final messageId = message.id;
      final displayText = item.parsed.displayText;
      for (final (blockIndex, request) in item.parsed.requests.indexed) {
        final matched = answers[request.id];
        InteractionAnswer? answer;
        var state = InteractionState.stale;
        if (matched != null &&
            matched.index > messageIndex &&
            matched.answer.version == request.version) {
          answer = matched.answer;
          state = InteractionState.answered;
        } else if (_hostAnswers[request.id] case final hostAnswer?) {
          if (hostAnswer.version == request.version) {
            answer = hostAnswer;
            state = InteractionState.answered;
          }
        } else if (messageIndex == transcript.length - 1 &&
            transcript.last is AssistantMessage &&
            !_hostResults.containsKey(request.id)) {
          state = InteractionState.open;
        }
        // 普通模型回复无权发起任务跟进。旧版已回答记录仍按原编号恢复。
        if (answer == null &&
            !_hostAuthored(message) &&
            (item.greeting ||
                message.toolCalls.isNotEmpty ||
                request.kind == InteractionKind.quickReplies)) {
          continue;
        }
        views[request.id] = AssistantInteractionView(
          request: request,
          state: state,
          source: ChatInteractionSource(
            sessionId: session.id,
            messageId: messageId,
            blockIndex: blockIndex,
          ),
          answer: answer,
          displayText: displayText,
          resultMessage: _hostResults[request.id],
        );
      }
    }
    _views = views;
  }

  List<AssistantInteractionView> viewsFor(AssistantMessage message) {
    final parsed = _parsed[message.id];
    if (parsed == null || parsed.requests.isEmpty) return const [];
    return [for (final request in parsed.requests) ?_views[request.id]];
  }

  String displayTextFor(AssistantMessage message) {
    final parsed = _parsed[message.id];
    if (parsed != null) {
      if (parsed.displayText.isEmpty &&
          parsed.requests.isNotEmpty &&
          viewsFor(message).isEmpty) {
        return parsed.requests.map((request) => request.question).join('\n');
      }
      return parsed.displayText;
    }
    if (!message.text.contains('```$interactionBlockInfo')) return message.text;
    final sessionId = _sessionId ?? _controller.currentSessionId ?? '';
    return parseAssistantInteractions(
      sessionId: sessionId,
      messageId: message.id,
      text: message.text,
      hostAuthored: _hostAuthored(message),
    ).displayText;
  }

  String displayTextOf(AgentMessage message) {
    if (message is AssistantMessage) return displayTextFor(message);
    if (message is UserMessage) {
      return stripInteractionAnswerEnvelope(message.text);
    }
    return message.text;
  }

  Future<InteractionResult> submit(InteractionAnswer answer) {
    final id = answer.requestId;
    final existing = _inFlight[id];
    if (existing != null) return existing;
    final future = _submit(answer);
    _inFlight[id] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[id], future)) _inFlight.remove(id);
    });
  }

  Future<InteractionResult> _submit(InteractionAnswer answer) async {
    try {
      return await _submitValidated(answer);
    } on Object catch (error) {
      return InteractionResult(
        InteractionResultStatus.retryable,
        requestId: answer.requestId,
        version: answer.version,
        message: userErrorMessage(error, fallback: '操作未完成，请重试'),
      );
    }
  }

  Future<InteractionResult> _submitValidated(InteractionAnswer answer) async {
    final requestId = answer.requestId;
    if (requestId.startsWith('proactive:')) {
      return _submitProactive(answer);
    }
    final view = _views[requestId];
    if (view == null) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: answer.version,
        message: '问题不存在或会话已切换',
      );
    }
    if (answer.version != view.request.version) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: view.request.version,
        message: '问题内容已更新，请重新打开',
      );
    }
    if (view.state == InteractionState.answered) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: answer.version,
        message: '这个问题已经回答',
      );
    }
    if (view.state != InteractionState.open) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: answer.version,
        message: '该问题已过期，可在输入框重新提问',
      );
    }
    final error = validateInteractionAnswer(view.request, answer);
    if (error != null) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: answer.version,
        message: error,
      );
    }
    if (view.request.kind == InteractionKind.confirm ||
        view.request.kind == InteractionKind.scheduleProposal ||
        view.request.proposal != null) {
      return _controller._submitProposalInteraction(view.request, answer);
    }
    if (_controller.isRunning) {
      return InteractionResult(
        InteractionResultStatus.retryable,
        requestId: requestId,
        version: answer.version,
        message: '助手仍在处理上一轮，请稍后再回答',
      );
    }
    if (_controller.isBusy) {
      return InteractionResult(
        InteractionResultStatus.retryable,
        requestId: requestId,
        version: answer.version,
        message: '助手正忙，请稍后再回答',
      );
    }
    final activeSessionId = _controller.currentSessionId;
    if (view.source case ChatInteractionSource(
      :final sessionId,
    ) when activeSessionId != sessionId) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: requestId,
        version: answer.version,
        message: '会话已切换，请回到原会话回答',
      );
    }
    final message = UserMessage(
      text: encodeInteractionAnswer(view.request, answer),
    );
    try {
      await _controller.sendMessage(message);
    } on Object catch (error) {
      final recorded = _controller.transcript.any((m) => m.id == message.id);
      if (!recorded) {
        return InteractionResult(
          InteractionResultStatus.retryable,
          requestId: requestId,
          version: answer.version,
          message: userErrorMessage(error, fallback: '回答未发送，请重试'),
        );
      }
    }
    sync(_controller._sessions.active);
    final recorded = _controller.transcript.any((m) => m.id == message.id);
    if (recorded) {
      return InteractionResult(
        InteractionResultStatus.answered,
        requestId: requestId,
        version: answer.version,
      );
    }
    return InteractionResult(
      InteractionResultStatus.retryable,
      requestId: requestId,
      version: answer.version,
      message: _controller.errorMessage ?? '回答未发送，请重试',
    );
  }

  Future<InteractionResult> _submitProactive(InteractionAnswer answer) async {
    final store = _controller._proactiveInboxStore;
    if (store == null) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: answer.requestId,
        version: answer.version,
        message: '主动待办不可用',
      );
    }
    final inboxId = answer.requestId.substring('proactive:'.length);
    await _controller.initialize();
    final item = await store.findById(inboxId);
    if (item == null) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: answer.requestId,
        version: answer.version,
        message: '待办不存在或已清理',
      );
    }
    if (item.isTerminal) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: answer.requestId,
        version: answer.version,
        message: '该提醒已处理或已失效',
      );
    }
    final request = proactiveInteractionRequest(item);
    if (answer.version != request.version) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: request.id,
        version: request.version,
        message: '待办内容已更新，请查看最新提示',
      );
    }
    final error = validateInteractionAnswer(request, answer);
    if (error != null) {
      return InteractionResult(
        InteractionResultStatus.stale,
        requestId: request.id,
        version: request.version,
        message: error,
      );
    }
    final optionId = answer.optionIds.singleOrNull;
    if (optionId == 'undo') {
      final message = await _controller.undoProactiveAutoApply(inboxId);
      return InteractionResult(
        InteractionResultStatus.handled,
        requestId: request.id,
        version: request.version,
        message: message,
      );
    }
    if (optionId == 'dismiss') {
      final dismissed = await store.dismissIfCurrent(
        inboxId,
        request.version,
        now: _controller._nowMs(),
      );
      await _controller._refreshProactiveInbox();
      return InteractionResult(
        dismissed
            ? InteractionResultStatus.handled
            : InteractionResultStatus.stale,
        requestId: request.id,
        version: request.version,
        message: dismissed ? '已忽略本次提醒' : '提醒内容已更新，请查看最新提示',
      );
    }
    if (optionId == 'apply') {
      if (_controller.isRunning || _controller.needsOutcomeResolution) {
        return InteractionResult(
          InteractionResultStatus.retryable,
          requestId: request.id,
          version: request.version,
          message: '请先结束当前轮次，再应用排期',
        );
      }
      final result = await _controller.applyProactivePlanInPlace(inboxId);
      if (result.status == ProactiveOpenStatus.opened) {
        return InteractionResult(
          InteractionResultStatus.handled,
          requestId: request.id,
          version: request.version,
          message: result.message,
        );
      }
      if (result.status == ProactiveOpenStatus.missing) {
        return InteractionResult(
          InteractionResultStatus.stale,
          requestId: request.id,
          version: request.version,
          message: result.message ?? '待办不存在或已失效',
        );
      }
      final latest = await store.findById(inboxId);
      final stillLive = latest != null && !latest.isTerminal;
      return InteractionResult(
        stillLive
            ? InteractionResultStatus.retryable
            : InteractionResultStatus.stale,
        requestId: request.id,
        version: request.version,
        message: result.message ?? '排期未应用，请重新规划',
      );
    }
    if (optionId?.startsWith('opt-') == true ||
        answer.input is InteractionTextInput) {
      if (_controller.isRunning || _controller.needsOutcomeResolution) {
        return InteractionResult(
          InteractionResultStatus.retryable,
          requestId: request.id,
          version: request.version,
          message: '请先结束当前轮次，再发送快捷回复',
        );
      }
      final result = await _controller.openProactiveInbox(
        inboxId,
        typedAnswer: answer,
      );
      return switch (result.status) {
        ProactiveOpenStatus.opened => InteractionResult(
          InteractionResultStatus.answered,
          requestId: request.id,
          version: request.version,
          message: result.message,
        ),
        ProactiveOpenStatus.missing => InteractionResult(
          InteractionResultStatus.stale,
          requestId: request.id,
          version: request.version,
          message: result.message ?? '待办不存在或已失效',
        ),
        _ => InteractionResult(
          InteractionResultStatus.retryable,
          requestId: request.id,
          version: request.version,
          message: result.message ?? '快捷回复未发送，请重试',
        ),
      };
    }
    return InteractionResult(
      InteractionResultStatus.stale,
      requestId: request.id,
      version: request.version,
      message: '选项已失效，请重新打开',
    );
  }
}
