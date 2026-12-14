part of 'assistant_controller.dart';

/// 会话选择、订阅和本轮发送都由同一个对象管理。
class _AssistantSessions {
  _AssistantSessions(this._controller);
  final AssistantController _controller;

  AgentSession? active;
  List<AgentMessage> _transcript = const [];
  List<AssistantConversationSummary> _conversations = const [];
  AssistantReference? _reference;
  String? _folderName;
  String? _unavailableReference;
  String? _errorMessage;
  String? _lastUserInput;
  String? _pendingProactiveDraft;
  ({String date, List<ScheduledMission> items})? _schedule;
  bool _sending = false;
  bool _sendCancelled = false;
  bool _confirmExternalWrites = false;
  bool _connectionInterrupted = false;
  // ignore: cancel_subscriptions
  StreamSubscription<void>? _changes;
  // ignore: cancel_subscriptions
  StreamSubscription<AgentEvent>? _events;
  List<Map<String, Object?>> _lastMemoryInjection = const [];
  String? _memoryWarning;
  Timer? _snapshotNotify;
  Future<void>? _navigation;
  Future<List<ScheduledMission>>? _scheduleRead;

  Future<void> loadLocalSchedule({String? date}) async {
    if (_scheduleRead != null) return;
    final selected = date ?? _today();
    final read = _controller._missions.findScheduledOn(scheduledDate: selected);
    _scheduleRead = read;
    _errorMessage = null;
    _controller._notifyListeners();
    try {
      final items = await read;
      if (_scheduleRead == read) _schedule = (date: selected, items: items);
    } catch (error) {
      if (_scheduleRead == read) {
        _errorMessage = userErrorMessage(error, fallback: '读取本地日程失败，请重试');
      }
    } finally {
      if (_scheduleRead == read) {
        _scheduleRead = null;
        _controller._notifyListeners();
      }
    }
  }

  void clearLocalSchedule() {
    if (_schedule == null && _scheduleRead == null) return;
    _resetSchedule();
    _controller._notifyListeners();
  }

  void _resetSchedule() {
    _scheduleRead = null;
    _schedule = null;
  }

  Future<void> _navigate(Future<void> Function() action) async {
    while (_navigation != null) {
      await _navigation;
    }
    _ensureUsable();
    final done = Completer<void>();
    _navigation = done.future;
    _controller._notifyListeners();
    try {
      await action();
    } finally {
      _navigation = null;
      done.complete();
      _controller._notifyListeners();
    }
  }

  String? get _referenceGoalId {
    final reference = _reference;
    if (reference == null) {
      return null;
    }
    return reference.type == AssistantReferenceType.goal
        ? reference.id
        : reference.goalId;
  }

  Future<void> openMissionReference(String missionId) async {
    final detail = await _controller._missions.findDetail(missionId: missionId);
    if (detail == null) {
      throw StateError('任务不存在，无法带入助手');
    }
    await _selectReference(
      AssistantReference(
        type: AssistantReferenceType.mission,
        id: missionId,
        title: detail.mission.title,
        goalId: detail.mission.goalId,
        nodeId: detail.mission.goalNodeId,
        path: detail.ownershipInfo?.label,
      ),
    );
  }

  Future<void> openGoalReference(String goalId) async {
    final goal = await _controller._goals.reader.findById(goalId);
    if (goal == null) {
      throw StateError('目标不存在，无法带入助手');
    }
    await _selectReference(
      AssistantReference(
        type: AssistantReferenceType.goal,
        id: goalId,
        title: goal.title,
      ),
    );
  }

  Future<void> openNodeReference(String nodeId) async {
    final node = await _controller._goals.reader.findNodeById(nodeId);
    if (node == null) {
      throw StateError('节点不存在');
    }
    final goal = await _controller._goals.reader.findById(node.goalId);
    await _selectReference(
      AssistantReference(
        path: goal?.title,
        type: AssistantReferenceType.node,
        id: node.id,
        title: node.title,
        goalId: node.goalId,
      ),
    );
  }

  Future<void> openGlobalConversation() async {
    await _controller.initialize();
    await _navigate(_openGlobalConversation);
  }

  Future<void> _openGlobalConversation() async {
    if (_reference == null &&
        _folderName == null &&
        _unavailableReference == null) {
      return;
    }
    if (_controller.isRunning) {
      throw StateError('请先结束当前对象的这一轮，再切换全局会话');
    }
    final global = _conversations
        .where(
          (item) =>
              item.folderName == null &&
              item.missionId == null &&
              item.goalId == null &&
              item.nodeId == null,
        )
        .firstOrNull;
    await _closeSession();
    _reference = null;
    if (global == null) {
      _showEmptyConversation();
    } else {
      await _openSession(global.id);
    }
  }

  Future<void> _selectReference(AssistantReference reference) =>
      _navigate(() => _selectReferenceNow(reference));

  Future<void> _selectReferenceNow(AssistantReference reference) async {
    if (_folderName == null &&
        _reference?.type == reference.type &&
        _reference?.id == reference.id) {
      _reference = reference;
      _controller._notifyListeners();
      return;
    }
    if (_controller.isRunning) {
      throw StateError('本轮结束后才能切换任务或目标会话');
    }
    final matching = _conversations
        .where((item) => item.folderName == null)
        .where(
          (item) => switch (reference.type) {
            AssistantReferenceType.mission => item.missionId == reference.id,
            AssistantReferenceType.goal =>
              item.goalId == reference.id && item.nodeId == null,
            AssistantReferenceType.node => item.nodeId == reference.id,
          },
        );
    await _closeSession();
    _reference = reference;
    _unavailableReference = null;
    if (matching.isNotEmpty) {
      await _openSession(matching.first.id);
    } else {
      _showEmptyConversation();
    }
    _controller._notifyListeners();
  }

  Future<void> startNewSession({
    bool clearReference = true,
    String? folderName,
  }) => _navigate(() async {
    if (_controller.isRunning) {
      throw StateError('请先结束本轮，再新建会话');
    }
    await _closeSession();
    if (clearReference) {
      _reference = null;
    }
    _showEmptyConversation(
      folderName: AssistantConversationSummary.normalizeFolderName(folderName),
    );
  });

  Future<void> moveConversationToFolder(String id, String? folderName) =>
      _navigate(() async {
        if (_controller.isRunning || _controller.compacting) {
          throw StateError('本轮结束后才能移动会话');
        }
        await _controller._sessionStore.moveConversationToFolder(
          id,
          folderName,
        );
        await _refreshConversations();
      });

  void _showEmptyConversation({String? folderName}) {
    _folderName = folderName;
    _unavailableReference = null;
    _lastUserInput = null;
    _errorMessage = null;
    _controller._notifyListeners();
  }

  Future<void> openConversation(String id) =>
      _navigate(() => _openConversationNow(id));

  Future<void> _openConversationNow(String id) async {
    if (_controller.isRunning) {
      throw StateError('请先等待本轮结束或停止本轮');
    }
    if (active?.id == id) {
      return;
    }
    await _closeSession();
    _reference = null;
    await _openSession(id);
  }

  Future<void> deleteConversation(String id) =>
      _navigate(() => _deleteConversation(id));

  Future<void> _deleteConversation(String id) async {
    if (_controller.isRunning) {
      throw StateError('请先结束当前运行，再删除会话');
    }
    final deletingCurrent = _controller.currentSessionId == id;
    if (deletingCurrent) {
      await _closeSession();
      _reference = null;
    }
    await _controller._sessionStore.delete(id);
    _controller._drafts.remove(id);
    _controller._unsentDrafts.remove(id);
    await _refreshConversations();
    if (deletingCurrent) {
      final next = _conversations
          .where((item) => item.folderName == _folderName)
          .firstOrNull;
      if (next == null) {
        _showEmptyConversation(folderName: _folderName);
      } else {
        await _openSession(next.id);
      }
    }
    _controller._notifyListeners();
  }

  Future<void> renameCurrentSession(String title) =>
      _navigate(() => _renameCurrentSession(title));

  Future<void> _renameCurrentSession(String title) async {
    final session = _requireSession();
    if (_controller.isRunning) {
      throw StateError('本轮结束后才能修改会话名称');
    }
    await session.rename(title);
    await _refreshConversations();
    _refreshSnapshot();
  }

  Future<void> renameConversation(String id, String title) =>
      _navigate(() => _renameConversation(id, title));

  Future<void> _renameConversation(String id, String title) async {
    if (_controller.isRunning) {
      throw StateError('本轮结束后才能修改会话名称');
    }
    if (id == _controller.currentSessionId) {
      await _renameCurrentSession(title);
      return;
    }
    final session = await _controller._runtime!.openSession(id);
    try {
      await session.rename(title);
    } finally {
      await session.close();
    }
    await _refreshConversations();
    _controller._notifyListeners();
  }

  void _beginTurn({required bool confirmWrites}) {
    _controller._resumeWatchdog?.cancel();
    _sending = true;
    _sendCancelled = false;
    _connectionInterrupted = false;
    _confirmExternalWrites = confirmWrites;
    _errorMessage = null;
    _controller._notifyListeners();
  }

  Future<void> _finishTurn(AgentRunResult result) async {
    _errorMessage = _connectionInterrupted
        ? '连接中断已恢复，可以继续本轮或发送新消息'
        : result.failure?.message;
    await _refreshConversations();
  }

  Future<void> resume() async {
    _beginTurn(confirmWrites: true);
    try {
      final session = _requireSession();
      await _removeStaleRecentContext(session);
      if (_sendCancelled) return;
      await _finishTurn(await session.resume());
    } catch (error) {
      _controller._setError(
        userErrorMessage(error, fallback: '操作未完成，请重试；仍有问题时检查模型设置'),
      );
    } finally {
      _sending = false;
      _refreshSnapshot();
    }
  }

  Future<AgentRunResult?> send(String input) async {
    final text = input.trim();
    if (text.isEmpty) {
      throw ArgumentError('请输入要讨论或执行的内容');
    }
    return sendMessage(UserMessage(text: text));
  }

  Future<AgentRunResult?> sendMessage(
    UserMessage message, {
    bool confirmWrites = false,
  }) async {
    _ensureUsable();
    if (message.text.trim().isEmpty &&
        !message.content.any((block) => block is! TextBlock)) {
      throw ArgumentError('请输入消息或添加附件后再发送');
    }
    if (active != null &&
        !_controller.isProfileSelectable(_controller.modelProfileId)) {
      _controller._setError('当前会话的模型已停用，请先选择可用模型');
      _refreshSnapshot();
      return null;
    }
    if (active == null &&
        !_controller.isProfileSelectable(_controller.defaultProfileId)) {
      _controller._setError('请先在 AI 模型设置中选择可用的默认模型');
      return null;
    }
    if (!_controller.hasCredential && _controller._modelOverrides.isEmpty) {
      _controller._setError('请先在助手设置中保存 API Key');
      return null;
    }
    if (_controller.isRunning) {
      _controller._setError('本轮仍在运行，可以停止后再发送');
      return null;
    }
    if (active?.needsOutcomeResolution ?? false) {
      _controller._setError('请先核对结果未知的操作，再继续会话');
      _refreshSnapshot();
      return null;
    }
    final originDraftKey = _controller.draftKey;
    _beginTurn(confirmWrites: confirmWrites);
    _lastUserInput = message.text;
    String? createdSessionId;
    try {
      final stale = active;
      if (stale != null && stale.needsReopen) {
        final id = stale.id;
        await _closeSession();
        await _openSession(id);
        if (_requireSession().needsOutcomeResolution) {
          _controller._setError('会话已恢复，请先核对结果未知的操作，再发送；输入已保留');
          return null;
        }
      }
      if (active == null) {
        await _createSession();
        createdSessionId = active!.id;
      }
      final session = _requireSession();
      if (session.title == '新会话' && message.text.trim().isNotEmpty) {
        final title = message.text.trim();
        final runes = title.runes;
        await session.rename(
          runes.length > 32
              ? '${String.fromCharCodes(runes.take(32))}…'
              : title,
        );
      }
      await session.replaceContext(
        source: 'mission_book_context',
        text: _contextText(),
      );
      await session.replaceContext(
        source: 'mission_book_entry',
        text: confirmWrites
            ? '本轮在悬浮助手中。对新增日程或改期使用 planMissions，即使只有一项；写入须展示可确认的提案。确认前不要说已保存。新任务未指定固定时段时优先 FLEXIBLE，不追问起止；已有任务改期保留原时间策略。先利用已知信息规划，仅询问真正影响决策的关键事实。'
            : null,
      );
      final proactiveDraft = _pendingProactiveDraft;
      _pendingProactiveDraft = null;
      await session.replaceContext(
        source: 'proactive_draft',
        text: proactiveDraft,
      );
      await _provideReferencedPlan(session);
      await _refreshMemoryContext(
        session,
        topic: message.text,
        recordUsage: true,
      );
      if (_sendCancelled) {
        return null;
      }
      if (!session.transcript.any((item) => item is UserMessage)) {
        await _loadRecentContext(session);
      }
      await _removeStaleRecentContext(session);
      if (_sendCancelled) {
        return null;
      }
      final greeting =
          createdSessionId != null &&
          message.content.every((block) => block is TextBlock) &&
          RegExp(
            r'^(你好|您好|在吗|嗨|hi|hello)[！!？?。]*$',
            caseSensitive: false,
          ).hasMatch(message.text.trim());
      final result = await session.sendMessage(
        message,
        includeTools: !greeting,
      );
      await _finishTurn(result);
      _refreshSnapshot();
      return result;
    } catch (error) {
      _controller._setError(userErrorMessage(error, fallback: '会话操作未完成，请重试'));
      return null;
    } finally {
      _sending = false;
      final session = active;
      if (createdSessionId != null &&
          session?.id == createdSessionId &&
          !session!.transcript.any((item) => item is UserMessage)) {
        final error = _errorMessage;
        final shell = _controller._drafts[createdSessionId];
        try {
          await _closeSession();
          await _controller._sessionStore.delete(createdSessionId);
          await _refreshConversations();
          _controller._drafts.remove(createdSessionId);
          if (shell != null) {
            if (_controller._drafts.containsKey(originDraftKey)) {
              _controller.retainUnsentDraft(originDraftKey, shell);
            } else {
              _controller._saveDraft(
                originDraftKey,
                text: shell.text,
                attachments: shell.attachments,
              );
            }
          }
        } catch (cleanupError) {
          debugPrint('未发送空会话清理失败：$cleanupError');
        }
        _errorMessage = error;
        _controller._notifyListeners();
      }
      _refreshSnapshot();
    }
  }

  void stop() {
    _sendCancelled = true;
    _controller._gateway.interruptObsoleteRequests();
    final session = active;
    if (session == null || !session.isRunning) {
      return;
    }
    session.cancel();
    for (final pending in _controller._pending.values.toList()) {
      pending.deny('用户停止了本轮');
    }
    _controller._notifyListeners();
  }

  Future<void> _createSession() async {
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    final reference = _reference;
    final title = reference == null
        ? '新会话'
        : '${reference.label} · ${reference.title}';
    final session = await runtime.createSession(
      title: title,
      systemPrompt: _controller._effectiveSystemPrompt,
      modelProfileId: _controller._configuration.defaultModelProfile,
      summaryProfileId: _controller._configuration.summaryModelProfile,
    );
    try {
      if (_folderName case final folder?) {
        await _controller._sessionStore.moveConversationToFolder(
          session.id,
          folder,
        );
      }
      if (reference != null) {
        await _controller._sessionStore.attachReference(
          session.id,
          missionId: reference.type == AssistantReferenceType.mission
              ? reference.id
              : null,
          goalId: reference.type == AssistantReferenceType.goal
              ? reference.id
              : reference.type == AssistantReferenceType.node
              ? reference.goalId
              : null,
          nodeId: reference.type == AssistantReferenceType.node
              ? reference.id
              : null,
        );
      }
      await _attachSession(session);
      await _refreshConversations();
    } catch (_) {
      if (identical(active, session)) {
        await _closeSession();
      } else {
        await session.close();
      }
      if (!session.transcript.any((message) => message is UserMessage)) {
        await _controller._sessionStore.delete(session.id);
      }
      rethrow;
    }
  }

  Future<String?> saveNotice(
    AssistantMessage notice,
    CancellationToken token,
  ) async {
    await _controller.initialize();
    if (token.isCancelled || _controller._closed) {
      return null;
    }
    final runtime = _controller._runtime;
    if (runtime == null) {
      return null;
    }
    final session = await runtime.createSession(
      title: '主动提醒',
      systemPrompt: _controller._effectiveSystemPrompt,
    );
    try {
      token.throwIfCancelled();
      await session.recordAssistantNotice(notice);
    } catch (_) {
      await session.close();
      await _controller._sessionStore.delete(session.id);
      rethrow;
    }
    await session.close();
    await _refreshConversations();
    _controller._notifyListeners();
    return session.id;
  }

  Future<String> ensureReferenceConversation(
    AssistantReference reference,
  ) async {
    final activeId = _controller.currentSessionId;
    final activeReference = _reference;
    if (activeId != null &&
        activeReference != null &&
        activeReference.type == reference.type &&
        activeReference.id == reference.id) {
      return activeId;
    }
    final matching = _conversations
        .where((item) => item.folderName == null)
        .where(
          (item) => switch (reference.type) {
            AssistantReferenceType.mission => item.missionId == reference.id,
            AssistantReferenceType.goal =>
              item.goalId == reference.id && item.nodeId == null,
            AssistantReferenceType.node => item.nodeId == reference.id,
          },
        )
        .firstOrNull;
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    if (matching != null) {
      final probe = await runtime.openSession(matching.id);
      await probe.close();
      return matching.id;
    }
    final session = await runtime.createSession(
      title: '${reference.label} · ${reference.title}',
      systemPrompt: _controller._effectiveSystemPrompt,
      modelProfileId: _controller._configuration.defaultModelProfile,
      summaryProfileId: _controller._configuration.summaryModelProfile,
    );
    try {
      await _controller._sessionStore.attachReference(
        session.id,
        missionId: reference.type == AssistantReferenceType.mission
            ? reference.id
            : null,
        goalId: reference.type == AssistantReferenceType.goal
            ? reference.id
            : reference.type == AssistantReferenceType.node
            ? reference.goalId
            : null,
        nodeId: reference.type == AssistantReferenceType.node
            ? reference.id
            : null,
      );
    } catch (_) {
      await session.close();
      rethrow;
    }
    await session.close();
    await _refreshConversations();
    return session.id;
  }

  Future<void> _withSession(
    String sessionId,
    Future<void> Function(AgentSession session) run,
  ) async {
    final active = this.active;
    if (active != null && active.id == sessionId) {
      await run(active);
      _refreshSnapshot();
      return;
    }
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    final session = await runtime.openSession(sessionId);
    try {
      await run(session);
    } finally {
      await session.close();
    }
  }

  Future<void> appendAssistantNoticeToSession(
    String sessionId,
    AssistantMessage message,
  ) => _withSession(
    sessionId,
    (session) => session.appendAssistantNotice(message),
  );

  Future<void> appendToolResultToSession(
    String sessionId,
    ToolResultMessage message,
  ) => _withSession(sessionId, (session) => session.appendToolResult(message));

  Future<void> appendProactiveExecutionToSession(
    String sessionId,
    AssistantMessage callMessage,
    ToolResultMessage resultMessage,
  ) => _withSession(sessionId, (session) async {
    await session.appendAssistantNotice(callMessage);
    await session.appendToolResult(resultMessage);
  });

  Future<void> cancelProactiveTurn() async {
    final session = active;
    if (session == null) {
      return;
    }
    try {
      await session.cancelHostTurn('用户取消了这份操作提案');
      _refreshSnapshot();
    } catch (error) {
      debugPrint('主动轮次取消失败：$error');
    }
  }

  Future<void> branchFromMessage(String messageId) => _navigate(() async {
    if (_controller.isRunning) {
      throw StateError('请先结束本轮，再创建分支');
    }
    await _forkFrom(
      (session, metadata) => session.fork(
        throughMessageId: messageId,
        metadata: {...metadata, 'branchReason': 'branch'},
      ),
    );
  });

  Future<AgentRunResult?> editAndResend(
    String messageId,
    UserMessage message,
  ) async {
    await _navigate(() async {
      if (_controller.isRunning) {
        throw StateError('请先结束本轮，再编辑消息');
      }
      await _forkFrom(
        (session, metadata) => session.fork(
          beforeMessageId: messageId,
          metadata: {...metadata, 'branchReason': 'edit_resend'},
        ),
      );
    });
    return sendMessage(message);
  }

  Future<AgentRunResult?> regenerateLastAnswer() async {
    late final UserMessage user;
    await _navigate(() async {
      if (_controller.isRunning) {
        throw StateError('请先结束本轮，再重新回答');
      }
      final transcript = _controller.transcript;
      final lastUserIndex = transcript.lastIndexWhere(
        (message) => message is UserMessage,
      );
      if (lastUserIndex < 0) {
        throw StateError('没有可重新回答的用户消息');
      }
      final round = transcript.skip(lastUserIndex);
      final hasSideEffects = round.any(
        (message) =>
            message is ToolResultMessage ||
            (message is AssistantMessage && message.toolCalls.isNotEmpty),
      );
      if (hasSideEffects) {
        throw StateError('该轮包含业务操作，请使用“编辑后重发”，不能自动重放');
      }
      user = transcript[lastUserIndex] as UserMessage;
      await _forkFrom(
        (session, metadata) => session.fork(
          beforeMessageId: user.id,
          metadata: {...metadata, 'branchReason': 'regenerate'},
        ),
      );
    });
    return sendMessage(user);
  }

  Future<void> _forkFrom(
    Future<AgentSession> Function(
      AgentSession session,
      Map<String, Object?> metadata,
    )
    create,
  ) async {
    final current = active ?? (throw StateError('请先打开一个会话'));
    final source = _conversations
        .where((item) => item.id == current.id)
        .firstOrNull;
    final forked = await create(
      current,
      source == null
          ? _fallbackBranchMetadata()
          : {
              'folderName': source.folderName,
              'missionId': source.missionId,
              'goalId': source.goalId,
              'nodeId': source.nodeId,
            },
    );
    try {
      await _closeSession();
      await _attachSession(forked);
      await _refreshConversations();
      _controller._notifyListeners();
    } catch (_) {
      await forked.close();
      rethrow;
    }
  }

  Map<String, Object?> _fallbackBranchMetadata() {
    final reference = _reference;
    final folderName = _folderName;
    if (reference == null && folderName == null) {
      throw StateError('会话列表尚未刷新，请稍后重试');
    }
    return {
      'folderName': folderName,
      'missionId': reference?.type == AssistantReferenceType.mission
          ? reference!.id
          : null,
      'goalId': switch (reference?.type) {
        AssistantReferenceType.goal => reference!.id,
        AssistantReferenceType.node => reference!.goalId,
        _ => null,
      },
      'nodeId': reference?.type == AssistantReferenceType.node
          ? reference!.id
          : null,
    };
  }

  Future<void> _openSession(String id) async {
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    final session = await runtime.openSession(id);
    try {
      _reference = null;
      _unavailableReference = null;
      _errorMessage = null;
      _lastUserInput = null;
      _resetSchedule();
      final summary = _conversations.where((item) => item.id == id).firstOrNull;
      _folderName = summary?.folderName;
      if (summary?.nodeId != null) {
        final node = await _controller._goals.reader.findNodeById(
          summary!.nodeId!,
        );
        if (node != null) {
          _reference = AssistantReference(
            type: AssistantReferenceType.node,
            id: node.id,
            title: node.title,
            goalId: node.goalId,
          );
        }
      } else if (summary?.missionId != null) {
        final detail = await _controller._missions.findDetail(
          missionId: summary!.missionId!,
        );
        if (detail != null) {
          _reference = AssistantReference(
            type: AssistantReferenceType.mission,
            id: detail.mission.id,
            title: detail.mission.title,
            goalId: detail.mission.goalId,
            nodeId: detail.mission.goalNodeId,
            path: detail.ownershipInfo?.label,
          );
        }
      } else if (summary?.goalId != null) {
        final goal = await _controller._goals.reader.findById(summary!.goalId!);
        if (goal != null) {
          _reference = AssistantReference(
            type: AssistantReferenceType.goal,
            id: goal.id,
            title: goal.title,
          );
        }
      }
      if (_reference == null &&
          summary != null &&
          (summary.missionId != null ||
              summary.goalId != null ||
              summary.nodeId != null)) {
        _unavailableReference = '原关联对象已不存在或无法读取，聊天记录仍保留；后续操作需要重新指定对象。';
      }
      await _attachSession(session);
    } catch (_) {
      if (identical(active, session)) {
        await _closeSession();
      } else {
        await session.close();
      }
      rethrow;
    }
  }

  Future<void> _refreshMemoryContext(
    AgentSession session, {
    String? topic,
    bool recordUsage = false,
  }) async {
    final assembler = _controller._memoryAssembler;
    if (assembler != null) {
      var memoryText = '';
      String? revision;
      _memoryWarning = null;
      List<Map<String, Object?>> injected = const [];
      try {
        final loaded = await assembler.assemble(
          goalId: _referenceGoalId,
          topic: topic,
        );
        injected = loaded.injected;
        revision = loaded.revision;
        _memoryWarning = loaded.warning;
        if (!loaded.isEmpty) {
          memoryText =
              '当前有效记忆（stable=核心身份与稳定偏好；goal=当前引用目标及任务 brief；'
              'topic=本轮相关事实；unverified=观察或未确认，均不作事实；'
              '用户更正优先）：${loaded.text}';
        }
      } catch (_) {
        debugPrint('记忆上下文读取失败，已跳过本轮记忆');
        _memoryWarning = MemoryContextAssembler.readWarning;
      }
      _lastMemoryInjection = const [];
      await session.replaceContext(
        source: 'mission_book_memory',
        text: memoryText.isEmpty ? null : memoryText,
        sourceRevision: revision,
      );
      if (recordUsage && _sendCancelled) {
        return;
      }
      _lastMemoryInjection = injected;
      if (recordUsage) {
        _controller._memoryUsage?.record([
          for (final item in injected) item['id'] as String,
        ], injected: true);
      }
    }
  }

  Future<void> _attachSession(AgentSession session) async {
    await _detachListeners();
    await session.invalidateToolResults(
      toolNames: {'getMemory', 'saveMemory', 'manageMemory', 'getOperation'},
    );
    if (session.systemPrompt != _controller._effectiveSystemPrompt) {
      await session.setSystemPrompt(_controller._effectiveSystemPrompt);
    }
    active = session;
    await _controller._applySummaryModel();
    await _controller._applyReasoningEffort();
    _controller._preparedCalls.clear();
    _controller._pending.clear();
    _refreshSnapshot();
    _changes = session.changes.listen((_) => _refreshSnapshot());
    _events = session.events.listen((event) {
      if (event is ToolExecutionStarted) {
        _controller._operationCoordinator._operationFor(event.call).status =
            AssistantOperationStatus.running;
        _controller._operationCoordinator._refreshOperations();
      }
    });
  }

  Future<void> _detachListeners() async {
    await _changes?.cancel();
    await _events?.cancel();
    _snapshotNotify?.cancel();
    _snapshotNotify = null;
    _changes = null;
    _events = null;
  }

  Future<void> _closeSession() async {
    _resetSchedule();
    await _detachListeners();
    for (final pending in _controller._pending.values) {
      pending.deny('会话已切换');
    }
    _controller._pending.clear();
    _controller._preparedCalls.clear();
    final session = active;
    active = null;
    _transcript = const [];
    _memoryWarning = null;
    _lastMemoryInjection = const [];
    _controller._operations.clear();
    _controller._publishActivity(AssistantController._idleActivity);
    if (session != null) {
      await session.close();
    }
  }

  void _refreshSnapshot() {
    final session = active;
    if (_controller._closed) {
      return;
    }
    if (session != null) {
      final previous = _transcript;
      final transcriptChanged =
          session.transcriptLength != previous.length ||
          session.lastTranscriptMessageId != previous.lastOrNull?.id;
      if (transcriptChanged) {
        _transcript = session.transcript;
        _controller._operationCoordinator._refreshOperations();
      }
    }
    if (session != null && session.modelRequestRunning) {
      _snapshotNotify ??= Timer(const Duration(milliseconds: 66), () {
        _snapshotNotify = null;
        if (_controller._closed) {
          return;
        }
        _controller._publishActivity(session.activity);
      });
      return;
    }
    _snapshotNotify?.cancel();
    _snapshotNotify = null;
    _controller._publishActivity(
      session?.activity ?? AssistantController._idleActivity,
    );
    _controller._notifyListeners();
  }

  Future<void> _refreshConversations() async {
    _conversations = await _controller._sessionStore.listConversations();
    final id = _controller.currentSessionId;
    if (id != null) {
      _folderName = _conversations
          .where((item) => item.id == id)
          .firstOrNull
          ?.folderName;
    }
  }

  AgentSession _requireSession() => active ?? (throw StateError('请先创建或选择一个会话'));

  void _ensureUsable() {
    if (_controller._closed) {
      throw StateError('助手已关闭');
    }
    if (_navigation != null) {
      throw StateError('正在切换会话，请稍候');
    }
    if (_controller.configuring) {
      throw StateError('正在保存助手设置，请稍候');
    }
    if (!_controller._initialized && _controller._runtime == null) {
      throw StateError(_errorMessage ?? '助手正在初始化，请稍候');
    }
  }

  String _contextText() {
    final now = tz.TZDateTime.from(
      _controller._clock(),
      tz.getLocation(defaultScheduleTimeZone),
    );
    final reference = _reference;
    final scope = _controller._planningScope;
    return [
      '宿主当前时间：${now.toIso8601String()}；默认排期时区：$defaultScheduleTimeZone。',
      if (reference != null)
        '用户显式引用${reference.label}：编号 ${reference.id}，名称 ${reference.title}，所属目标 ${reference.goalId ?? '无额外引用'}，节点 ${reference.nodeId ?? (reference.type == AssistantReferenceType.node ? reference.id : '无额外引用')}，页面路径 ${reference.path ?? reference.label}。需要最新内容时用对应工具读取。',
      if (scope != null)
        '当前目标规划窗口（${scope.mode.name}）：目标 ${scope.goalId}${scope.nodeId == null ? '' : '，节点 ${scope.nodeId}'}，允许排期日期 ${scope.windowStartDate} 至 ${scope.windowEndDate}（时区 ${scope.timeZone}）。调用 planMissions 前须先调用 getPlanningReview 并填写 basis。',
      ?_unavailableReference,
      '只把这条上下文当作入口信息，不把它当作已完成操作或全部业务事实。',
    ].join('\n');
  }

  Future<void> _provideReferencedPlan(AgentSession session) async {
    final reference = _reference;
    if (reference?.type != AssistantReferenceType.mission) {
      return;
    }
    MissionDetail? detail;
    try {
      detail = await _controller._missions.findDetail(missionId: reference!.id);
    } catch (_) {
      debugPrint('当前任务方案预读失败，模型仍可按编号查询');
    }
    final plan = detail?.executionPlan;
    await session.replaceContext(
      source: 'mission_book_referenced_plan',
      text: plan == null
          ? null
          : '当前引用任务方案（只作讲解资料）：${jsonEncode({
              'objective': _recentPreview(plan.objective, 160),
              'steps': [for (final step in plan.steps.take(4)) _recentPreview(step, 120)],
              if (plan.steps.length > 4 || plan.steps.any((s) => s.runes.length > 120)) 'moreSteps': true,
              if (plan.verificationCriteria case final criteria? when criteria.trim().isNotEmpty) 'criteria': _recentPreview(criteria, 160),
            })}',
    );
  }

  String _today() {
    final now = tz.TZDateTime.from(
      _controller._clock(),
      tz.getLocation(defaultScheduleTimeZone),
    );
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
