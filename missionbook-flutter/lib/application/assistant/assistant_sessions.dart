part of 'assistant_controller.dart';

bool _isGreetingMessage(UserMessage? message) =>
    message != null &&
    message.content.every((block) => block is TextBlock) &&
    isStandaloneGreeting(message.text);

ToolProgressPolicy _planningToolProgressFor(AssistantExecutionPolicy policy) =>
    ToolProgressPolicy(
      operation: _planningOperationIdentity,
      result: _planningResultIdentity,
      writeScope: _planningWriteScope,
      committed: _planningWriteCommitted,
      reminderThresholds: policy.repeatReminderThresholds,
      pauseThreshold: policy.repeatPauseThreshold,
      pauseOnDuplicateWrite: policy.pauseOnDuplicateWrite,
    );

Object _planningOperationIdentity(ToolCallBlock call) {
  final resolved = tryResolveToolCall(call.name, call.input);
  final input = resolved?.input ?? call.input;
  return [
    resolved?.legacyName ?? call.name,
    {
      for (final entry in input.entries)
        if (entry.value != null && (entry.key != 'offset' || entry.value != 0))
          entry.key: entry.value,
    },
  ];
}

Map<String, Object?>? _planningResultObject(ToolResultMessage result) {
  try {
    final value = jsonDecode(result.text);
    return value is Map<String, Object?> ? value : null;
  } on FormatException {
    return null;
  }
}

Object _planningResultIdentity(ToolResultMessage result) {
  final data = _planningResultObject(result);
  if (data == null) return result.text;
  final timeContext = data['timeContext'];
  if (timeContext is Map<String, Object?>) {
    data['timeContext'] = {...timeContext}..remove('now');
  }
  // 每次查询生成的新清单编号不是记忆内容的变化。
  if (result.toolName == 'memory' || result.toolName == 'getMemory') {
    data.remove('selectionId');
    data.remove('asOf');
  }
  if (result.toolName == 'library') data.remove('repeatHint');
  return data;
}

String? _planningWriteScope(ToolCallBlock call) {
  final resolved = tryResolveToolCall(call.name, call.input);
  final name = resolved?.legacyName ?? call.name;
  final input = resolved?.input ?? call.input;
  if (name == 'executeMission' && input['missionId'] is String) {
    return 'executeMission:${input['missionId']}';
  }
  if ((name == 'appendPlanningFile' || name == 'replacePlanningFile') &&
      input['fileId'] is String) {
    return 'libraryWrite:${input['fileId']}';
  }
  if (name == 'markPlanningFile' && input['fileId'] is String) {
    return 'libraryMark:${input['fileId']}';
  }
  if (name == 'updatePlanningGoal' ||
      name == 'verifyPlanningGoal' ||
      name == 'blockPlanningGoal') {
    return 'planningGoal:$name';
  }
  if (name == 'reworkDevTask' && input['taskId'] is String) {
    return 'reworkDevTask:${input['taskId']}';
  }
  return null;
}

bool _planningWriteCommitted(ToolResultMessage result) {
  final data = _planningResultObject(result);
  return data?['status'] != 'blocked' &&
      data?['ok'] != false &&
      data?['saved'] != false &&
      data?['verified'] != false;
}

/// 会话选择、订阅和本轮发送都由同一个对象管理。
class _AssistantSessions {
  _AssistantSessions(this._controller);
  final AssistantController _controller;

  AgentSession? active;
  List<AgentMessage> _transcript = const [];
  final _turns = <String, AssistantTurn>{};
  AssistantTurn? _currentTurn;
  int _attemptCount = 0;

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
  // 本轮工具入口，仅用于权限说明与待处理路由，不改变权限强度。
  AssistantToolEntryPoint _toolEntryPoint = AssistantToolEntryPoint.chat;
  AssistantToolEntryPoint get toolEntryPoint => _toolEntryPoint;
  bool _connectionInterrupted = false;
  bool _summaryRequestRunning = false;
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
    final matching = _matchingConversation(reference);
    await _closeSession();
    _reference = reference;
    _unavailableReference = null;
    if (matching != null) {
      await _openSession(matching.id, reference: reference);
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
    // 当前会话等待审批时仍必须允许定位到该会话；跨会话导航继续受运行态保护。
    if (active?.id == id) {
      return;
    }
    if (_controller.isRunning) {
      throw StateError('请先等待本轮结束或停止本轮');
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
    _controller._armedGoalSessions.remove(id);
    _controller._planningGoals.remove(id);
    _controller._authorizedProjectDirs.remove(id);
    _controller._messageQueue.clearSession(id);
    unawaited(
      _controller._planningGoalStore.delete(id).catchError((Object _) {}),
    );
    final schedules = _controller._planningSchedules;
    if (schedules != null) {
      unawaited(schedules.deleteForSession(id).catchError((Object _) {}));
    }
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

  Future<void> renameConversation(String id, String title) =>
      _navigate(() async {
        if (_controller.isRunning) throw StateError('本轮结束后才能修改会话名称');
        await _withSession(id, (session) => session.rename(title));
        await _refreshConversations();
      });

  void _beginTurn({
    required AssistantToolEntryPoint entryPoint,
    bool automatic = false,
  }) {
    _controller._cancelRecovery();
    if (!automatic) _controller._recoveryAttempts = 0;
    _turnPersona = _controller.persona;
    _controller._resumeWatchdog?.cancel();
    _sending = true;
    _sendCancelled = false;
    _connectionInterrupted = false;
    _toolEntryPoint = entryPoint;
    _errorMessage = null;
    _controller._notifyListeners();
  }

  AssistantPersona? _turnPersona;
  AssistantPersona get requestPersona =>
      _sending ? _turnPersona ?? _controller.persona : _controller.persona;

  Future<void> _finishTurn(AgentRunResult result) async {
    _errorMessage = _connectionInterrupted
        ? '连接中断已恢复，可以继续本轮或发送新消息'
        : result.failure?.message;
    if (active != null) {
      await _flushPendingPersonaInvalidation(active!);
    }
    try {
      await _refreshConversations();
    } catch (error) {
      // 会话索引是辅助视图。主日志已经提交，不能因此丢弃完成事件。
      debugPrint('会话列表刷新失败：${error.runtimeType}');
      _errorMessage ??= '会话列表刷新失败，本轮记录已保留';
    }
  }

  Future<void> resume({bool automatic = false}) async {
    final current = active;
    _beginTurn(
      entryPoint: automatic ? _toolEntryPoint : AssistantToolEntryPoint.chat,
      automatic: automatic,
    );
    final generation = _controller._turnGeneration;
    try {
      if (current != null && !current.needsReopen) {
        await _controller._applyNextTurnSettings(current);
      }
      final stale = active;
      if (stale != null && stale.needsReopen) {
        final id = stale.id;
        await _closeSession();
        await _openSession(id);
        await _controller._applyNextTurnSettings(_requireSession());
      }
      final session = _requireSession();
      await _refreshMemoryContext(session, topic: _lastUserInput);
      await _removeStaleRecentContext(session);
      if (_sendCancelled) return;
      await session.replaceContext(
        source: 'mission_book_context',
        text: _contextText(),
      );
      if (!automatic) {
        await session.replaceContext(source: 'mission_book_entry', text: null);
      }
      if (session.systemPrompt != _controller._effectiveSystemPrompt) {
        await session.setSystemPrompt(_controller._effectiveSystemPrompt);
      }
      await _refreshPlanningGoalContext(session);
      if (_sendCancelled) return;
      final result = await session.resume(
        includeTools: !_isGreetingMessage(
          session.transcript.whereType<UserMessage>().lastOrNull,
        ),
        toolProgressPolicy: _planningToolProgressFor(
          _controller.executionPolicy,
        ),
        maxStepsOverride: _controller.executionPolicy.maxSteps,
        takeSteering: () => _controller._claimSteeringMessages(session.id),
        steeringChanges: _controller._messageQueue.steeringChangesFor(
          session.id,
        ),
      );
      await _finishTurn(result);
      final resumedSessionId = session.id;
      scheduleMicrotask(
        () => _controller._schedulePostTurnContinuation(
          resumedSessionId,
          result,
          generation,
        ),
      );
    } catch (error) {
      final message = userErrorMessage(
        error,
        fallback: '操作未完成，请重试；仍有问题时检查模型设置',
      );
      _controller._setError(message);
      if (automatic && current != null) {
        await _controller._blockTurn(current.id, 'resume_failed', message);
      }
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
    AssistantToolEntryPoint entryPoint = AssistantToolEntryPoint.chat,
    String? planningGoalObjective,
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
    final current = active;
    final originDraftKey = _controller.draftKey;
    _beginTurn(entryPoint: entryPoint);
    final generation = _controller._turnGeneration;
    _lastUserInput = message.text;
    String? createdSessionId;
    String? goalSessionId;
    PlanningGoalSnapshot? previousGoal;
    var previousGoalArmed = false;
    var goalChanged = false;
    try {
      if (current != null && !current.needsReopen) {
        await _controller._applyNextTurnSettings(current);
      }
      if (_sendCancelled) return null;
      final stale = active;
      if (stale != null && stale.needsReopen) {
        final id = stale.id;
        await _closeSession();
        await _openSession(id);
        await _controller._applyNextTurnSettings(_requireSession());
        if (_requireSession().needsOutcomeResolution) {
          _controller._setError('会话已恢复，请先核对结果未知的操作，再发送；输入已保留');
          return null;
        }
      }
      if (active == null) {
        final previousDraftKey = _controller.draftKey;
        await _createSession();
        createdSessionId = active!.id;
        _controller._messageQueue.migrateSession(
          previousDraftKey,
          createdSessionId,
        );
      }
      final session = _requireSession();
      if (!_controller._planningGoals.containsKey(session.id)) {
        await _controller._loadPlanningGoalForSession(session.id);
      }
      if (session.title == '新会话' && message.text.trim().isNotEmpty) {
        final rawTitle = message.text.trim();
        final goalMatch = RegExp(
          r'^\[持续目标自动续轮[^\]]*\]\s*目标[：:]\s*([^\n]+)',
        ).firstMatch(rawTitle);
        final title = goalMatch?.group(1)?.trim().isNotEmpty == true
            ? goalMatch!.group(1)!.trim()
            : rawTitle;
        final runes = title.runes;
        await session.rename(
          runes.length > 32
              ? '${String.fromCharCodes(runes.take(32))}…'
              : title,
        );
      }
      if (planningGoalObjective != null) {
        goalSessionId = session.id;
        previousGoal = _controller._planningGoals[session.id];
        previousGoalArmed = _controller._armedGoalSessions.contains(session.id);
        await _controller._applyPlanningGoalObjective(
          session.id,
          planningGoalObjective,
        );
        goalChanged = true;
      }
      await session.replaceContext(
        source: 'mission_book_context',
        text: _contextText(),
      );
      await _refreshPlanningGoalContext(session);
      await session.replaceContext(
        source: 'mission_book_entry',
        text: confirmWrites || entryPoint == AssistantToolEntryPoint.overlay
            ? '本轮在悬浮助手中，请保持回复简洁。沿用当前角色定义与授权模式处理查询和写入；确认前不要声称已保存。'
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
      // 工具执行期间会话被锁定，下轮发送前同步刚确认的角色变更。
      if (session.systemPrompt != _controller._effectiveSystemPrompt) {
        await session.setSystemPrompt(_controller._effectiveSystemPrompt);
      }
      if (_sendCancelled) return null;
      final result = await session.sendMessage(
        message,
        includeTools: !_isGreetingMessage(message),
        toolProgressPolicy: _planningToolProgressFor(
          _controller.executionPolicy,
        ),
        maxStepsOverride: _controller.executionPolicy.maxSteps,
        takeSteering: () => _controller._claimSteeringMessages(session.id),
        steeringChanges: _controller._messageQueue.steeringChangesFor(
          session.id,
        ),
      );
      await _finishTurn(result);
      final completedSessionId = session.id;
      scheduleMicrotask(
        () => _controller._schedulePostTurnContinuation(
          completedSessionId,
          result,
          generation,
        ),
      );
      return result;
    } catch (error) {
      final reason = userErrorMessage(error, fallback: '会话操作未完成，请重试');
      _controller._setError(reason);
      final session = active;
      if (session != null &&
          generation == _controller._turnGeneration &&
          (!goalChanged ||
              session.transcript.any((item) => item.id == message.id))) {
        await _controller._blockTurn(session.id, 'send_failed', reason);
      }
      return null;
    } finally {
      final session = active;
      if (goalChanged && goalSessionId != null) {
        final recorded =
            session?.id == goalSessionId &&
            session!.transcript.any((item) => item.id == message.id);
        if (!recorded) {
          await _controller._restorePlanningGoal(
            goalSessionId,
            previousGoal,
            previousGoalArmed,
          );
        }
      }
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
          if (shell != null) _controller._restoreDraft(originDraftKey, shell);
        } catch (cleanupError) {
          debugPrint('未发送空会话清理失败：$cleanupError');
        }
        _errorMessage = error;
      }
      _sending = false;
      _refreshSnapshot();
    }
  }

  /// 用户主动停止：暂停当前持续目标并结束本轮。
  void stop() => _cancelTurn(
    pauseGoal: true,
    connectionInterrupted: false,
    pendingReason: '用户停止了本轮',
  );

  /// 回前台连接看门狗结束失效等待：不暂停或解除持续目标，由轮次结束后自动续跑。
  void interruptConnection() => _cancelTurn(
    pauseGoal: false,
    connectionInterrupted: true,
    pendingReason: '连接中断，已结束旧等待',
  );

  void _cancelTurn({
    required bool pauseGoal,
    required bool connectionInterrupted,
    required String pendingReason,
  }) {
    if (!connectionInterrupted) {
      _controller._cancelRecovery();
    }
    _sendCancelled = true;
    _connectionInterrupted = connectionInterrupted;
    final currentId = active?.id;
    if (currentId != null && pauseGoal) {
      _controller._disarmPlanningGoal(currentId, pauseIfActive: true);
    }
    _controller._gateway.interruptObsoleteRequests();
    final session = active;
    if (session == null || !session.isRunning) {
      _controller._notifyListeners();
      return;
    }
    session.cancel();
    for (final pending in _controller._pending.values.toList()) {
      pending.deny(pendingReason);
    }
    _controller._notifyListeners();
  }

  Future<AgentSession> _newConversation(
    AssistantReference? reference, {
    String? folderName,
  }) {
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    return runtime.createSession(
      title: reference == null
          ? '新会话'
          : '${reference.label} · ${reference.title}',
      systemPrompt: _controller._effectiveSystemPrompt,
      metadata: _metadata(reference, folderName),
    );
  }

  Future<void> _createSession() async {
    final session = await _newConversation(_reference, folderName: _folderName);
    try {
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

  AssistantConversationSummary? _matchingConversation(
    AssistantReference reference,
  ) => _conversations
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

  /// 打开或新建关联会话并设为当前会话；用于需要在会话内还原草案/提交回答的入口。
  Future<void> openReferenceConversation(AssistantReference reference) async {
    final id = await ensureReferenceConversation(reference);
    if (active?.id == id &&
        _reference?.type == reference.type &&
        _reference?.id == reference.id) {
      return;
    }
    await _closeSession();
    _reference = reference;
    await _openSession(id, reference: reference);
    _controller._notifyListeners();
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
    final matching = _matchingConversation(reference);
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    if (matching != null) {
      final probe = await runtime.openSession(matching.id);
      await probe.close();
      return matching.id;
    }
    final session = await _newConversation(reference);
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
    if (_reference == null && _folderName == null) {
      throw StateError('会话列表尚未刷新，请稍后重试');
    }
    return _metadata(_reference, _folderName);
  }

  Map<String, Object?> _metadata(
    AssistantReference? reference,
    String? folderName,
  ) => {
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

  Future<void> _openSession(String id, {AssistantReference? reference}) async {
    final runtime = _controller._runtime ?? (throw StateError('助手尚未初始化'));
    final session = await runtime.openSession(id);
    try {
      _reference = null;
      _unavailableReference = null;
      _errorMessage = switch (session.lastFailureCode) {
        ToolProgressPolicy.pauseCode => ToolProgressPolicy.pauseMessage,
        'invalid_tool_arguments' ||
        'invalid_tool_stream' ||
        'invalid_response' => '上次模型响应未完成。已完成的操作可在处理过程中查看。',
        _ => null,
      };
      _lastUserInput = null;
      _resetSchedule();
      final summary = _conversations.where((item) => item.id == id).firstOrNull;
      _folderName = summary?.folderName;
      if (reference != null) {
        _reference = reference;
      } else if (summary?.nodeId != null) {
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

  String? _memorySourceRevision;
  Map<String, KnowledgeFingerprint>? _memoryStateFingerprints;
  static const _memoryNoteTools = {
    'memory',
    'getNotes',
    'writeNote',
    'forgetNote',
    'getMemory',
    'saveMemory',
    'manageMemory',
  };
  static const _memorySkillTools = {
    'skill',
    'listSkills',
    'loadSkill',
    'saveSkill',
    'manageSkill',
    'evaluateSkillOutcome',
  };
  static const _memoryTools = {..._memoryNoteTools, ..._memorySkillTools};

  Future<void> _refreshPlanningGoalContext(AgentSession session) async {
    final goal = _controller._planningGoals[session.id];
    final visible =
        goal != null &&
        (goal.autoContinue
            ? _controller._isRunningGoal(session.id)
            : goal.phase == PlanningGoalPhase.active ||
                  goal.phase == PlanningGoalPhase.blocked);
    await session.replaceContext(
      source: 'mission_book_goal',
      text: visible ? buildPlanningGoalContext(goal) : null,
    );
  }

  Future<void> _refreshMemoryContext(
    AgentSession session, {
    String? topic,
    bool recordUsage = false,
  }) async {
    final knowledge = _controller._knowledge;
    if (knowledge != null) {
      var memoryText = '';
      String? revision;
      Map<String, KnowledgeFingerprint>? fingerprints;
      _memoryWarning = null;
      _summaryRequestRunning = false;
      List<Map<String, Object?>> injected = const [];
      try {
        final loaded = await knowledge.assembleContext(
          goalId: _referenceGoalId,
          topic: topic,
          includeSkillCatalog: true,
          includeSkillBodies: false,
        );
        injected = loaded.injected;
        revision = loaded.revision;
        fingerprints = loaded.stateFingerprints;
        _memoryWarning = loaded.warning;
        if (!loaded.isEmpty) {
          memoryText =
              '当前有效笔记与独立技能目录（personalNotes=跨目标个人笔记；goalNotes=当前引用目标笔记；'
              'unreadNotes=因预算未展开的标题，可按需用 memory(get, title=…) 读取；'
              'skillCatalog=可用独立技能目录，按需用 skill(get, name=…) 读正文；用户明确声明优先于 AI 观察）：'
              '${loaded.text}';
        }
      } catch (_) {
        revision = null;
        fingerprints = null;
        injected = const [];
        debugPrint('个人笔记与技能上下文读取失败，已跳过本轮注入');
        _memoryWarning = AssistantKnowledgeService.readWarning;
      }
      final prev = _memoryStateFingerprints;
      if (fingerprints == null || revision == null) {
        await session.invalidateToolResults(
          toolNames: _memoryTools,
          persist: false,
        );
        _memorySourceRevision = null;
        _memoryStateFingerprints = null;
      } else if (prev == null && session.transcript.isEmpty) {
        _memorySourceRevision = revision;
        _memoryStateFingerprints = fingerprints;
      } else {
        final current = fingerprints;
        bool changed(String prefix) {
          if (prev == null) return true;
          for (final entry in prev.entries) {
            if (entry.key.startsWith(prefix) &&
                current[entry.key] != entry.value) {
              return true;
            }
          }
          return current.entries.any(
            (entry) =>
                entry.key.startsWith(prefix) &&
                !entry.value.initial &&
                !prev.containsKey(entry.key),
          );
        }

        final disabled =
            revision == 'disabled' && _memorySourceRevision != revision;
        final toInvalidate = <String>{
          if (disabled || changed('n:')) ..._memoryNoteTools,
          if (disabled || changed('s:')) ..._memorySkillTools,
        };
        if (toInvalidate.isNotEmpty) {
          await session.invalidateToolResults(
            toolNames: toInvalidate,
            persist: false,
          );
        }
        if (toInvalidate.isNotEmpty || _memorySourceRevision == 'disabled') {
          _memorySourceRevision = revision;
        }
        _memoryStateFingerprints = fingerprints;
      }
      _lastMemoryInjection = const [];
      await session.replaceContext(
        source: 'mission_book_memory',
        text: memoryText.isEmpty ? null : memoryText,
        sourceRevision: _memorySourceRevision,
      );
      if (recordUsage && _sendCancelled) {
        return;
      }
      _lastMemoryInjection = injected;
    }
  }

  bool _pendingPersonaInvalidation = false;

  Future<void> invalidatePersonaToolResults() async {
    final session = active;
    if (session == null) return;
    if (session.hasOpenTurn) {
      _pendingPersonaInvalidation = true;
      return;
    }
    _pendingPersonaInvalidation = false;
    await session.invalidateToolResults(
      toolNames: const {'persona:read', 'getAssistantPersona'},
      persist: false,
    );
  }

  Future<void> _flushPendingPersonaInvalidation(AgentSession session) async {
    if (!_pendingPersonaInvalidation || session.hasOpenTurn) return;
    _pendingPersonaInvalidation = false;
    await session.invalidateToolResults(
      toolNames: const {'persona:read', 'getAssistantPersona'},
      persist: false,
    );
  }

  Future<void> _attachSession(AgentSession session) async {
    await _detachListeners();
    // 历史会话没有内存基线，接入时清理一次；新建空会话直接从首个快照建立基线。
    _memoryStateFingerprints = null;
    _memorySourceRevision = null;
    if (session.transcript.isNotEmpty) {
      await session.invalidateToolResults(
        toolNames: _memoryTools,
        persist: false,
      );
    }
    await session.invalidateToolResults(toolNames: const {}, replace: true);
    if (session.systemPrompt != _controller._effectiveSystemPrompt) {
      await session.setSystemPrompt(_controller._effectiveSystemPrompt);
    }
    active = session;
    unawaited(_controller._loadPlanningGoalForSession(session.id));
    await _controller._applySummaryModel();
    await _controller._applyReasoningEffort();
    _controller._pending.clear();
    _refreshSnapshot();
    _changes = session.changes.listen((_) => _refreshSnapshot());
    _events = session.events.listen((event) {
      if (active != session || _controller._closed) return;
      if (event is ModelAttemptStarted &&
          event.request.purpose == ModelRequestPurpose.summary) {
        _summaryRequestRunning = true;
      } else if (event is ContextCompacted ||
          event is ContextCompactionFailed ||
          (event is ModelAttemptFailed &&
              event.purpose == ModelRequestPurpose.summary) ||
          event is AgentRunFinished) {
        _summaryRequestRunning = false;
      }
      if (event is ToolExecutionStarted) {
        final operation = _controller._operationCoordinator._operationFor(
          event.call,
        );
        if (operation.output != null) return;
        operation
          ..input = event.call.input
          ..status = AssistantOperationStatus.running;
        _controller._outputChanged();
      }
    });
    // 若切入的会话存在待执行排队消息（如离线/后台期间触发的定时任务），在空闲时自动消费。
    if (!_controller.isBusy &&
        !_controller.needsOutcomeResolution &&
        _controller._messageQueue.hasPendingFor(session.id)) {
      scheduleMicrotask(() {
        if (!_controller._closed &&
            _controller.currentSessionId == session.id &&
            !_controller.isBusy) {
          unawaited(_controller._drainAfterTurn(session.id));
        }
      });
    }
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
    if (_controller.recoveryPending) {
      _controller._cancelRecovery();
    }
    if (active != null) {
      _controller._disarmPlanningGoal(active!.id, pauseIfActive: false);
    }
    _resetSchedule();
    await _detachListeners();
    for (final pending in _controller._pending.values) {
      pending.deny('会话已切换');
    }
    _controller._pending.clear();
    final session = active;
    active = null;
    _transcript = const [];
    _turns.clear();
    _currentTurn = null;
    _attemptCount = 0;
    _controller._outputRevision++;
    _memoryWarning = null;
    _summaryRequestRunning = false;
    _lastMemoryInjection = const [];
    _controller._operations.clear();
    _controller._interactions.sync(null);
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
      final attempts = session.interruptedAttempts;
      // 中断可能只有部分输出，日志里没有对应的助手消息。
      if (session.transcriptLength != _transcript.length ||
          attempts.length != _attemptCount) {
        final start = _transcript.length;
        _transcript = session.transcript;
        final added = _transcript.skip(start);
        for (final message in added) {
          if (message is UserMessage || message is ContextSummaryMessage) {
            _currentTurn = _turns[message.id] = AssistantTurn._(
              message.id,
              message,
            );
          } else if (message is AssistantMessage) {
            final turn = _currentTurn ??= AssistantTurn._(
              '${session.id}:initial',
              null,
            );
            _turns[turn.id] = turn;
            turn._messages.add(message);
            turn._longReply |= message.content.whereType<TextBlock>().any(
              (block) => block.text.length >= 4000,
            );
          }
        }
        for (final attempt in attempts.skip(_attemptCount)) {
          _turns[attempt.userMessageId]?._attempts.add(attempt);
        }
        _attemptCount = attempts.length;
        _controller._operationCoordinator.appendMessages(session, added);
        _controller._interactions.sync(session);
        _controller._outputRevision++;
        if (session.modelRequestRunning) {
          // 首条消息和首批增量可能合并送达，列表构建前要知道哪一轮正在输出。
          _controller._publishActivity(session.activity);
          _controller._notifyListeners();
        }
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
    _conversations = List.unmodifiable(
      await _controller._sessionStore.listConversations(),
    );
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
        '当前目标规划窗口（${scope.mode.name}）：目标 ${scope.goalId}${scope.nodeId == null ? '' : '，节点 ${scope.nodeId}'}，允许排期日期 ${scope.windowStartDate} 至 ${scope.windowEndDate}（时区 ${scope.timeZone}）。调用 mission(method="post", scope="plan") 前须先调用 goal(method="get", scope="review") 并填写 basis。',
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
