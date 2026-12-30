import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';

import '../agent_event.dart';
import '../agent_loop.dart';
import '../agent_result.dart';
import '../cancellation.dart';
import '../content_block.dart';
import '../context/context_compactor.dart';
import '../message.dart';
import '../model.dart';
import '../models/configuration.dart';
import '../models/http_agent_model.dart';
import '../models/model_registry.dart';
import '../models/wire_codec.dart';
import '../skill.dart';
import '../tool.dart';
import 'message_codec.dart';
import 'session_state.dart';
import 'session_store.dart';
import 'session_usage.dart';

/// 组合模型、工具和存储，管理多个独立会话；不依赖 Flutter 或业务数据库。
final class AgentRuntime {
  AgentRuntime({
    required this.configuration,
    required this.store,
    required CredentialResolver credentials,
    required List<AgentTool> tools,
    SkillCatalog? skills,
    required this.authorize,
    Map<String, AgentModel> modelOverrides = const {},
    this.tokenEstimator = const ApproximateTokenEstimator(),
  }) : tools = List.unmodifiable([...tools, ...?skills?.tools]),
       _models = ModelRegistry(
         configuration: configuration,
         credentials: credentials,
         overrides: modelOverrides,
       ) {
    final names = <String>{};
    for (final tool in this.tools) {
      if (!names.add(tool.definition.name)) {
        throw ArgumentError('重复工具：${tool.definition.name}');
      }
    }
  }

  final AgentConfiguration configuration;
  final SessionStore store;
  final List<AgentTool> tools;
  final ToolAuthorizer authorize;
  final TokenEstimator tokenEstimator;
  final ModelRegistry _models;
  final Map<String, AgentSession> _sessions = {};
  bool _closed = false;
  Future<void>? _closing;

  Future<AgentSession> createSession({
    String? id,
    String title = '新会话',
    String systemPrompt = '你是一个可靠的助理，依据真实工具结果回答，并区分事实与推测。',
    String? modelProfileId,
    String? summaryProfileId,
    Map<String, Object?>? metadata,
  }) async {
    _checkOpen();
    // 未指定模型时使用配置的默认编号；摘要模型同理。
    final selected = modelProfileId ?? configuration.defaultModelProfile;
    final summary = summaryProfileId ?? configuration.summaryModelProfile;
    final sessionId = id ?? const Uuid().v4();
    final now = DateTime.now().toUtc();
    final created = SessionRecord(
      sequence: 0,
      timestamp: now,
      type: 'session_created',
      data: {
        ...?metadata,
        'id': sessionId,
        'title': title,
        'createdAt': now.toIso8601String(),
        'systemPrompt': systemPrompt,
        'modelProfileId': selected,
        'summaryProfileId': summary,
        'modelProfile': configuration.profile(selected).toJson(),
        'summaryProfile': configuration.profile(summary).toJson(),
      },
    );
    return _create(sessionId, [created]);
  }

  // 新建和导入都在创建存储时提交完整初始日志。
  Future<AgentSession> _create(String id, List<SessionRecord> records) async {
    return _openHandle(await store.create(id, initialRecords: records));
  }

  Future<AgentSession> openSession(String id) async {
    _checkOpen();
    if (_sessions.containsKey(id)) throw StateError('这个会话已经打开');
    return _openHandle(await store.open(id));
  }

  Future<AgentSession> _openHandle(SessionHandle handle) async {
    try {
      return await _attach(handle);
    } catch (error) {
      await handle.close();
      rethrow;
    }
  }

  Future<AgentSession> _attach(SessionHandle handle) async {
    _checkOpen();
    final state = SessionState();
    for (var start = 0; start < handle.recordCount; start += 128) {
      for (final record in await handle.readRecords(start: start, limit: 128)) {
        state.apply(record);
      }
    }
    if (state.id != handle.id) throw const FormatException('会话内容与存储编号不匹配');
    final session = AgentSession._(
      this,
      handle,
      state,
      modelProfile: _resolveProfile(
        state.modelProfileId,
        state.modelProfileSnapshot,
      ),
      summaryProfile: _resolveProfile(
        state.summaryProfileId,
        state.summaryProfileSnapshot,
      ),
    );
    await session._recoverInterruptedTurn();
    final replay = session._state.copy();
    if (replay.finishReplay()) {
      await session._record('context_projection_reset', {
        'contextMessageIds': replay.contextMessages
            .map((message) => message.id)
            .toList(),
      });
    }
    _checkOpen();
    _sessions[handle.id] = session;
    return session;
  }

  Future<List<String>> listSessionIds() {
    _checkOpen();
    return store.listSessionIds();
  }

  /// 导入先验证全部逻辑，再以单条种子记录提交，避免出现半份已接受历史。
  Future<AgentSession> importSession(
    Map<String, Object?> exported, {
    String? id,
    String? title,
    Map<String, Object?>? metadata,
  }) async {
    _checkOpen();
    if (exported['format'] != 'agent_core_export' || exported['version'] != 1) {
      throw const FormatException('不支持的会话导出格式');
    }
    final raw = exported['records'];
    if (raw is! List<Object?>) throw const FormatException('缺少导出记录');
    final supplied = raw
        .map((value) => SessionRecord.fromJson(readObject(value)))
        .toList();
    // 先校验原始序号，再展开种子；展开时重编号不能掩盖损坏的导出记录。
    final original = SessionState.fromRecords(supplied);
    final records = _flattenRecords(supplied);
    _resolveProfile(original.modelProfileId, original.modelProfileSnapshot);
    _resolveProfile(original.summaryProfileId, original.summaryProfileSnapshot);
    final nextId = id ?? const Uuid().v4();
    final initial = <SessionRecord>[
      SessionRecord(
        sequence: 0,
        timestamp: DateTime.now().toUtc(),
        type: 'session_created',
        data: {
          ...records.first.data,
          ...?metadata,
          'id': nextId,
          'title': title ?? original.title,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'importedFrom': original.id,
        },
      ),
      ...records.skip(1),
    ];
    return _create(nextId, initial);
  }

  void _checkOpen() {
    if (_closed) throw StateError('AgentRuntime 已关闭');
  }

  /// 优先使用当前配置；配置已移除时退回日志中的模型快照，保证历史可回放。
  ModelProfile _resolveProfile(String id, Map<String, Object?>? snapshot) {
    try {
      return configuration.profile(id);
    } on ArgumentError {
      if (snapshot != null && snapshot['id'] == id) {
        return ModelProfile.fromJson(snapshot);
      }
      rethrow;
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    try {
      await Future.wait(
        _sessions.values.toList().map((session) => session.close()),
      );
    } finally {
      _models.close();
    }
  }
}

/// 对外的会话入口；用户输入、模型配置和压缩投影都由该会话持有。
final class AgentSession {
  AgentSession._(
    this._runtime,
    this._handle,
    this._state, {
    required ModelProfile modelProfile,
    required ModelProfile summaryProfile,
  }) : _modelProfile = modelProfile,
       _summaryProfile = summaryProfile;
  final AgentRuntime _runtime;
  final SessionHandle _handle;
  SessionState _state;
  ModelProfile _modelProfile;
  ModelProfile _summaryProfile;
  final _events = StreamController<AgentEvent>.broadcast();
  bool _closed = false;
  bool _unhealthy = false;
  bool _busy = false;
  final _changes = StreamController<void>.broadcast();
  final _partialText = StringBuffer();
  final _partialThinking = StringBuffer();
  int _attempt = 0;
  int _requestSerial = 0;
  bool _modelRequestRunning = false;
  String? _turnUserMessageId;
  String? _activeTool;
  CancellationToken? _cancellation;
  Timer? _deadline;
  Completer<void>? _workDone;
  Future<void>? _closing;

  String get id => _state.id;
  String get title => _state.title;
  String get systemPrompt => _state.systemPrompt;
  String get modelProfileId => _state.modelProfileId;
  String get summaryProfileId => _state.summaryProfileId;
  bool get isRunning => _busy;
  bool get hasOpenTurn => _state.openTurnId != null;
  bool get modelRequestRunning => _modelRequestRunning;

  /// 存储写入失败后必须重新读取持久日志，不能继续使用内存快照。
  bool get needsReopen => _unhealthy || _closed;
  AgentStopReason? get lastStopReason => _state.lastStopReason;
  String? get lastFailureCode => _state.lastFailureCode;
  bool get needsOutcomeResolution => _state.needsOutcomeResolution;
  Map<String, ToolCallBlock> get executedCalls => _state.executedCalls;

  Map<String, ToolResultMessage> get unknownOutcomes => _state.unknownOutcomes;
  Map<String, ToolOutput> get resolvedOutcomes => _state.resolvedOutcomes;
  List<AgentMessage> get transcript => _state.transcript;
  List<InterruptedModelAttempt> get interruptedAttempts =>
      _state.interruptedAttempts;
  int get transcriptLength => _state.transcriptLength;
  String? get lastTranscriptMessageId => _state.lastTranscriptMessageId;
  List<AgentMessage> get contextMessages => _state.contextMessages;
  SessionUsage get sessionUsage => _state.sessionUsage;
  int get recordCount => _handle.recordCount;
  Future<List<SessionRecord>> readRecords({int start = 0, int? limit}) =>
      _handle.readRecords(start: start, limit: limit);
  Stream<AgentEvent> get events => _events.stream;
  Stream<void> get changes => _changes.stream;
  SessionActivity get activity => SessionActivity(
    isRunning: _busy,
    text: _partialText.toString(),
    thinking: _partialThinking.toString(),
    attempt: _attempt,
    requestSerial: _requestSerial,
    modelRequestRunning: _modelRequestRunning,
    turnUserMessageId: _state.openTurnId == null ? null : _turnUserMessageId,
    toolName: _activeTool,
  ); // 页面重新订阅时先读取此快照，已经到达的增量仍然可见。
  ModelProfile get modelProfile => _modelProfile;
  int get outputTokens {
    final pinned = _state.outputTokens;
    if (pinned == null) return modelProfile.maxOutputTokens;
    final limit = modelProfile.outputTokenLimit;
    final valid =
        pinned >= 1 &&
        pinned < modelProfile.contextWindowTokens &&
        (limit == null || pinned <= limit) &&
        !(modelProfile.provider == 'deepseek' &&
            modelProfile.model == 'deepseek-flash' &&
            pinned > DeepSeekFlash.outputTokenLimit);
    return valid ? pinned : modelProfile.maxOutputTokens;
  }

  ReasoningEffort get reasoningEffort =>
      _state.reasoningEffort ?? modelProfile.reasoningEffort;

  // 终端的 input 从这里进入：先包装成用户消息，再交给 _run 处理一轮。
  Future<AgentRunResult> send(String input) => _run(UserMessage(text: input));
  Future<AgentRunResult> sendMessage(
    UserMessage message, {
    bool includeTools = true,
    ToolProgressPolicy? toolProgressPolicy,
    int? maxStepsOverride,
    FutureOr<List<UserMessage>> Function()? takeSteering,
    Stream<void>? steeringChanges,
  }) => _run(
    message,
    includeTools: includeTools,
    toolProgressPolicy: toolProgressPolicy,
    maxStepsOverride: maxStepsOverride,
    takeSteering: takeSteering,
    steeringChanges: steeringChanges,
  );

  Future<AgentRunResult> resume({
    bool includeTools = true,
    ToolProgressPolicy? toolProgressPolicy,
    int? maxStepsOverride,
    FutureOr<List<UserMessage>> Function()? takeSteering,
    Stream<void>? steeringChanges,
  }) {
    _checkIdle();
    if (_state.transcript.isEmpty ||
        _state.lastStopReason == AgentStopReason.completed ||
        _state.lastStopReason == AgentStopReason.refused) {
      throw StateError('当前没有待继续的中断轮次，请发送新的输入');
    }
    return _run(
      null,
      includeTools: includeTools,
      toolProgressPolicy: toolProgressPolicy,
      maxStepsOverride: maxStepsOverride,
      takeSteering: takeSteering,
      steeringChanges: steeringChanges,
    );
  }

  Future<AgentRunResult> _run(
    UserMessage? input, {
    bool includeTools = true,
    ToolProgressPolicy? toolProgressPolicy,
    int? maxStepsOverride,
    FutureOr<List<UserMessage>> Function()? takeSteering,
    Stream<void>? steeringChanges,
  }) async {
    _checkIdle();
    if (input != null &&
        input.text.trim().isEmpty &&
        !input.content.any((block) => block is! TextBlock)) {
      throw ArgumentError('用户输入不能为空');
    }
    if (needsOutcomeResolution) throw StateError('先核对结果未知的工具，再继续这个会话');
    final turnTools = includeTools ? _runtime.tools : const <AgentTool>[];
    if (input != null) {
      if (_state.messageById(input.id) != null) throw ArgumentError('用户消息编号重复');
      final candidate = ModelRequest(
        systemPrompt: systemPrompt,
        messages: [input],
        tools: turnTools.map((tool) => tool.definition).toList(),
        maxOutputTokens: outputTokens,
        reasoningEffort: reasoningEffort,
        jsonOutput: _state.jsonOutput,
      );
      final body = encodeModelRequest(modelProfile, candidate, stream: false);
      if (_runtime.tokenEstimator.estimate(modelProfile, candidate) >=
          _compactor().inputLimitFor(candidate)) {
        throw const ModelException('context_too_large', '当前单条输入超过上下文预算，尚未写入会话');
      }
      if (modelProfile.provider == 'deepseek' &&
          utf8.encode(jsonEncode(body)).length >
              DeepSeekFlash.maxRequestBytes) {
        throw const ModelException(
          'request_too_large',
          '图片请求超过 48 MiB，请改用上传文件引用',
        );
      }
    }
    final token = _beginWork();
    _turnUserMessageId =
        input?.id ??
        _state.transcript.reversed.whereType<UserMessage>().firstOrNull?.id;
    AgentLoop? loop;
    try {
      await _refreshToolResults();
      await _record('turn_started', {
        'turnId': const Uuid().v4(),
        'resume': input == null,
      });
      // 按会话选择的编号取得模型配置，再组装本轮所需的循环。
      final profile = _modelProfile;
      loop = AgentLoop(
        model: _runtime._models.model(modelProfile),
        systemPrompt: systemPrompt,
        tools: turnTools,
        authorize: _runtime.authorize,
        maxSteps:
            maxStepsOverride ??
            (toolProgressPolicy == null
                ? _runtime.configuration.maxSteps
                : null),
        toolProgressPolicy: toolProgressPolicy,
        compactor: _compactor(),
        retry: profile.retry,
        sessionId: id,
        maxOutputTokens: outputTokens,
        reasoningEffort: reasoningEffort,
        jsonOutput: _state.jsonOutput,
        maxRunDuration: _runtime.configuration.maxRunDuration,
      );
      // transcript 保留原始记录；contextMessages 是模型可见的上下文，压缩后可能不同。
      // onEvent 交给 _observe 保存关键事件；下一站是 agent_loop.dart 的 run。
      final result = await loop.run(
        userMessage: input,
        history: transcript,
        contextHistory: contextMessages,
        resumeReason: input == null ? _state.lastStopReason : null,
        executedCall: _state.executedCall,
        resolvedOutcome: _state.resolvedOutcome,
        takeSteering: takeSteering,
        steeringChanges: steeringChanges,
        cancellation: token,
        onEvent: _observe,
      );
      if (result.failure?.code == 'persistence_failed' ||
          result.failure?.code == 'state_projection_failed') {
        _unhealthy = true;
        _events.add(AgentRunFinished(result.modelSteps, result));
      }
      return result;
    } on AgentPersistenceException {
      _unhealthy = true;
      rethrow;
    } finally {
      await loop?.close();
      _endWork();
    }
  }

  ContextCompactor _compactor() => ContextCompactor(
    policy: _runtime.configuration.context,
    conversationProfile: ModelProfile.fromJson({
      ...modelProfile.toJson(),
      'maxOutputTokens': outputTokens,
      'reasoningEffort': reasoningEffort.name,
    }),
    summaryProfile: _summaryProfile,
    summaryModel: _runtime._models.model(_summaryProfile),
    estimator: _runtime.tokenEstimator,
  );

  Future<ContextCompaction?> compact() async {
    _checkIdle();
    if (needsOutcomeResolution) throw StateError('先核对结果未知的工具');
    final token = _beginWork();
    try {
      await _refreshToolResults();
      final foldedMessages = foldHistoricalContextForRequest(
        contextMessages,
        {for (final tool in _runtime.tools) tool.definition.name: tool},
        pruneToolResultChars: _runtime.configuration.context.pruneToolResultChars,
      );
      final result = await _compactor().prepare(
        ModelRequest(
          systemPrompt: systemPrompt,
          messages: foldedMessages,
          tools: _runtime.tools.map((tool) => tool.definition).toList(),
          maxOutputTokens: outputTokens,
          reasoningEffort: reasoningEffort,
          jsonOutput: _state.jsonOutput,
        ),
        token,
        trigger: CompactionTrigger.manual,
        onEvent: _observe,
      );
      if (result != null) await _observe(ContextCompacted(0, result));
      return result;
    } finally {
      _endWork();
    }
  }

  /// 持久注册每轮/手动压缩前需刷新投影的查询工具，并立即失效旧结果。
  /// 保留 transcript、工具调用配对和用户原话；关联模型回答与摘要退出投影。
  Future<void> invalidateToolResults({
    required Set<String> toolNames,
    bool persist = true,
    bool replace = false,
  }) async {
    if (toolNames.any((name) => name.trim().isEmpty)) {
      throw ArgumentError('工具名称不能为空');
    }
    await _mutate(() async {
      if (toolNames.isEmpty && !replace) return;
      final current = _state.refreshToolNames;
      final sameRules = !persist
          ? true
          : replace
          ? current.length == toolNames.length && current.containsAll(toolNames)
          : toolNames.every(current.contains);
      final targetRules = persist
          ? (replace ? toolNames : {...current, ...toolNames})
          : toolNames;
      if (sameRules &&
          _state.staleToolProjections(targetRules).isEmpty &&
          !_state.contextMessages.whereType<ContextSummaryMessage>().any(
            (summary) => !summary.isSafe,
          )) {
        return;
      }
      await _record('tool_results_invalidated', {
        'toolNames': toolNames.toList(),
        if (!persist) 'persist': false,
        if (replace) 'replace': true,
      });
    });
  }

  Future<void> _refreshToolResults() async {
    final names = _state.refreshToolNames;
    if (names.isNotEmpty && _state.staleToolProjections(names).isNotEmpty) {
      await _record('tool_results_invalidated', {'toolNames': names.toList()});
    }
  }

  Future<void> injectContext({
    required String source,
    required String text,
    bool pinned = false,
  }) async {
    await _mutate(
      () => _record('message_added', {
        'message': encodeMessage(
          ContextMessage(source: source, text: text, pinned: pinned),
        ),
      }),
    );
  }

  /// 宿主可把主动提醒保存为独立会话的第一条助手消息，不伪造用户输入。
  Future<void> recordAssistantNotice(AssistantMessage message) async {
    if (message.text.trim().isEmpty ||
        message.content.any((block) => block is! TextBlock)) {
      throw ArgumentError('主动提醒只能包含非空正文');
    }
    await _mutate(() async {
      if (transcript.isNotEmpty) throw StateError('主动提醒应使用独立会话');
      await _record('message_added', {'message': encodeMessage(message)});
    });
  }

  /// 向已有会话追加一条宿主通知；纯文本走 notice_added，不开启轮次。
  /// 含工具调用的通知需要宿主管轮次承载，由随后的 appendToolResult 结算。
  Future<void> appendAssistantNotice(AssistantMessage message) async {
    if (message.content.isEmpty) {
      throw ArgumentError('主动提醒不能为空');
    }
    await _mutate(() async {
      if (message.toolCalls.isEmpty) {
        await _record('notice_added', {'message': encodeMessage(message)});
        return;
      }
      if (_state.pendingCalls.isNotEmpty) {
        throw StateError('仍有未结算的宿主工具调用');
      }
      if (_state.messageById(message.id) != null) {
        throw StateError('消息编号重复');
      }
      final usedCallIds = {
        for (final existing in _state.transcript.whereType<AssistantMessage>())
          for (final call in existing.toolCalls) call.id,
      };
      if (message.toolCalls.any((call) => usedCallIds.contains(call.id))) {
        throw StateError('工具调用编号重复');
      }
      if (_state.openTurnId == null) {
        await _record('turn_started', {
          'turnId': const Uuid().v4(),
          'resume': false,
        });
      }
      await _record('message_added', {'message': encodeMessage(message)});
    });
  }

  /// 结算宿主执行的工具结果；最后一个调用结算后自动结束宿主管轮次。
  Future<void> appendToolResult(ToolResultMessage message) async {
    if (message.toolCallId.trim().isEmpty || message.toolName.trim().isEmpty) {
      throw ArgumentError('工具结果必须包含调用编号和工具名称');
    }
    await _mutate(() async {
      if (_state.pendingCalls[message.toolCallId]?.name != message.toolName) {
        throw StateError('工具结果没有对应的待结算调用');
      }
      if (_state.messageById(message.id) != null) {
        throw StateError('消息编号重复');
      }
      if (_state.openTurnId == null) {
        await _record('turn_started', {
          'turnId': const Uuid().v4(),
          'resume': false,
        });
      }
      await _record('message_added', {'message': encodeMessage(message)});
      if (_state.pendingCalls.isEmpty) {
        await _record('turn_ended', {
          'turnId': _state.openTurnId,
          'reason': AgentStopReason.completed.name,
        });
      }
    });
  }

  /// 用户取消宿主管轮次：为每个未结算调用补真实失败结果，再闭合轮次。
  Future<void> cancelHostTurn(String reason) async {
    final text = reason.trim().isEmpty ? '用户取消了这份操作提案' : reason.trim();
    await _mutate(() async {
      if (_state.openTurnId == null) return;
      for (final call in _state.pendingCalls.values.toList()) {
        await _record('message_added', {
          'message': encodeMessage(
            ToolResultMessage(
              toolCallId: call.id,
              toolName: call.name,
              text: text,
              isError: true,
              errorCode: 'cancelled',
            ),
          ),
        });
      }
      await _record('turn_ended', {
        'turnId': _state.openTurnId,
        'reason': AgentStopReason.cancelled.name,
      });
    });
  }

  /// 用最新一份同来源上下文替换旧块；传空文本表示移除，避免每轮累积过期资料。
  /// 原始记录仍在 transcript 与日志中；当前块随压缩保留，替换或移除后退出模型投影。
  Future<void> replaceContext({
    required String source,
    required String? text,
    String? sourceRevision,
  }) async {
    await _mutate(() async {
      final previous = _state.contextMessages
          .where(
            (message) => message is ContextMessage && message.source == source,
          )
          .toList();
      final next = text?.trim() ?? '';
      if (previous.length == 1 &&
          previous.single.text == next &&
          (previous.single as ContextMessage).sourceRevision ==
              sourceRevision &&
          (previous.single as ContextMessage).pinned) {
        return;
      }
      if (previous.isEmpty && next.isEmpty) return;
      final message = next.isEmpty
          ? null
          : ContextMessage(
              source: source,
              text: next,
              pinned: true,
              sourceRevision: sourceRevision,
            );
      await _record('context_message_replaced', {
        'source': source,
        'sourceRevision': ?sourceRevision,
        'previousIds': [for (final item in previous) item.id],
        if (message != null) 'message': encodeMessage(message),
      });
    });
  }

  Future<void> selectModels({String? conversation, String? summary}) async {
    await _mutate(() async {
      final nextModel = conversation ?? modelProfileId;
      final nextSummary = summary ?? summaryProfileId;
      final model = conversation == null
          ? _modelProfile
          : _runtime.configuration.profile(nextModel);
      final summarizer = summary == null
          ? _summaryProfile
          : _runtime.configuration.profile(nextSummary);
      if (conversation != null && conversation != modelProfileId) {
        encodeModelRequest(
          model,
          ModelRequest(
            systemPrompt: systemPrompt,
            messages: contextMessages,
            tools: _runtime.tools.map((tool) => tool.definition).toList(),
          ),
          stream: false,
        );
      }
      await _record('models_changed', {
        'modelProfileId': nextModel,
        'summaryProfileId': nextSummary,
        'modelProfile': model.toJson(),
        'summaryProfile': summarizer.toJson(),
      });
      _modelProfile = model;
      _summaryProfile = summarizer;
    });
  }

  Future<void> setSystemPrompt(String prompt) async {
    await _mutate(
      () => _record('system_prompt_changed', {'systemPrompt': prompt}),
    );
  }

  Future<void> rename(String title) async {
    if (title.trim().isEmpty || title.length > 120) {
      throw ArgumentError('会话名称需要 1 到 120 个字符');
    }
    await _mutate(() => _record('title_changed', {'title': title.trim()}));
  }

  Future<void> configureGeneration({
    int? maxOutputTokens,
    bool clearMaxOutputTokens = false,
    ReasoningEffort? thinking,
    bool? jsonOutput,
  }) async {
    await _mutate(() async {
      if (maxOutputTokens != null) {
        ModelProfile.fromJson({
          ...modelProfile.toJson(),
          'maxOutputTokens': maxOutputTokens,
        });
      }
      if ((jsonOutput ?? _state.jsonOutput) &&
          modelProfile.protocol == ModelProtocol.messages) {
        throw ArgumentError('JSON 对象模式需要切换到 Chat Completions 或 Responses 配置');
      }
      await _record('generation_changed', {
        if (maxOutputTokens != null)
          'maxOutputTokens': maxOutputTokens
        else if (clearMaxOutputTokens)
          'maxOutputTokens': null,
        'reasoningEffort': (thinking ?? reasoningEffort).name,
        'jsonOutput': jsonOutput ?? _state.jsonOutput,
      });
    });
  }

  /// 宿主查询真实业务结果后调用；核对事实追加到日志，不删除原先的不确定记录。
  Future<void> resolveToolOutcome(
    String callId,
    ToolOutput actual, {
    required String source,
  }) async {
    actual = actual.bounded();
    await _mutate(() async {
      if (!unknownOutcomes.containsKey(callId)) {
        throw ArgumentError('没有该结果未知的调用');
      }
      if (actual.errorCode == 'outcome_unknown') {
        throw ArgumentError('核对必须给出已知结果');
      }
      final notice = ContextMessage(
        source: source,
        text:
            '工具调用 $callId 的执行结果已核对。isError=${actual.isError}；真实结果：${actual.text}',
      );
      await _record('tool_outcome_resolved', {
        'callId': callId,
        'notice': encodeMessage(notice),
        'actual': {
          'text': actual.text,
          'isError': actual.isError,
          'errorCode': actual.errorCode,
        },
      });
    });
  }

  ToolCallBlock? executedCall(String id) => _state.executedCall(id);
  (String, ToolOutput)? resolutionForNotice(String noticeId) =>
      _state.resolutionForNotice(noticeId);

  AgentMessage? messageById(String messageId) => _state.messageById(messageId);

  Future<Map<String, Object?>> export() async {
    _checkIdle();
    return {
      'format': 'agent_core_export',
      'version': 1,
      'records': _flattenRecords(
        await readRecords(),
      ).map((record) => record.toJson()).toList(),
    };
  }

  /// 从当前会话复制一条前缀创建新会话。
  ///
  /// `throughMessageId` 包含该消息；`beforeMessageId` 严格排除该消息，用于
  /// “编辑后重发/重新回答”。两者不能同时指定，且前缀不能切开工具调用与结果。
  Future<AgentSession> fork({
    String? throughMessageId,
    String? beforeMessageId,
    String? title,
    Map<String, Object?>? metadata,
  }) async {
    _checkIdle();
    if (throughMessageId != null && beforeMessageId != null) {
      throw ArgumentError('只能指定一个分支边界');
    }
    var prefix = _flattenRecords(await readRecords());
    final boundary = throughMessageId ?? beforeMessageId;
    if (boundary != null) {
      final index = prefix.indexWhere(
        (record) =>
            record.type == 'message_added' &&
            readObject(record.data['message'])['id'] == boundary,
      );
      if (index < 0) throw ArgumentError('找不到分支消息');
      var end = throughMessageId != null ? index + 1 : index;
      if (beforeMessageId != null &&
          decodeMessage(readObject(prefix[index].data['message']))
              is UserMessage) {
        // 用户输入之前应停在上一轮末尾，不能留下本轮的 turn_started。
        final start = prefix.lastIndexWhere(
          (record) => record.type == 'turn_started',
          index,
        );
        if (start >= 0) end = start;
      } else if (throughMessageId != null) {
        // 回答后紧邻的结束记录属于同一轮；只扩展到结束，不带入后续消息。
        for (var cursor = end; cursor < prefix.length; cursor++) {
          final record = prefix[cursor];
          if (record.type == 'message_added' || record.type == 'turn_started') {
            break;
          }
          if (record.type == 'turn_ended') {
            end = cursor + 1;
            break;
          }
        }
      }
      prefix = prefix.take(end).toList();
      final state = SessionState.fromRecords(prefix);
      if (state.pendingCalls.isNotEmpty) {
        throw ArgumentError('分支不能切开工具调用与结果');
      }
      if (state.openTurnId != null) {
        // 用户主动截取的部分轮次明确结束，避免把分支伪装为进程中断。
        prefix.add(
          SessionRecord(
            sequence: prefix.length,
            timestamp: DateTime.now().toUtc(),
            type: 'turn_ended',
            data: {'turnId': state.openTurnId, 'reason': 'cancelled'},
          ),
        );
      }
    }
    return _runtime.importSession(
      {
        'format': 'agent_core_export',
        'version': 1,
        'records': prefix.map((record) => record.toJson()).toList(),
      },
      title: title ?? '${this.title} · 分支',
      metadata: {
        'branchFromSessionId': id,
        'branchFromMessageId': ?boundary,
        ...?metadata,
      },
    );
  }

  Future<void> _observe(AgentEvent event) async {
    switch (event) {
      case UserMessageAccepted():
        if (_modelRequestRunning) {
          _partialText.clear();
          _partialThinking.clear();
          _modelRequestRunning = false;
        }
        _turnUserMessageId = event.message.id;
        await _record('message_added', {
          'message': encodeMessage(event.message),
        });
      case AssistantReceived():
        await _record('message_added', {
          'message': encodeMessage(event.message),
          'usage': event.usage.toJson(),
        });
        _modelRequestRunning = false;
      case ToolExecutionStarted():
        _activeTool = event.call.name;
        await _record('tool_execution_started', {
          'callId': event.call.id,
          'input': event.call.input,
          'readOnly': event.readOnly,
        });
      case ToolCallFinished():
        _activeTool = null;
        await _record('message_added', {
          'message': encodeMessage(event.result),
        });
      case ModelAttemptStarted():
        final request = event.request;
        final profile = request.purpose == ModelRequestPurpose.summary
            ? _summaryProfile
            : modelProfile;
        final specification = {
          'profile': profile.toJson(),
          'systemPrompt': request.systemPrompt,
          'maxOutputTokens': request.maxOutputTokens,
          'reasoningEffort': request.reasoningEffort?.name,
          'jsonOutput': request.jsonOutput,
          'tools': request.tools
              .map(
                (tool) => {
                  'name': tool.name,
                  'description': tool.description,
                  'inputSchema': tool.inputSchema,
                },
              )
              .toList(),
        };
        final specificationId = sha256
            .convert(utf8.encode(jsonEncode(specification)))
            .toString();
        if (!_state.hasRequestSpec(specificationId)) {
          await _record('request_spec_saved', {
            'id': specificationId,
            ...specification,
          });
        }
        await _record('request_prepared', {
          'step': event.step,
          'attempt': event.attempt,
          'purpose': request.purpose.name,
          'specId': specificationId,
          'messageIds': request.messages.map((message) => message.id).toList(),
          if (request.purpose == ModelRequestPurpose.summary)
            'extraMessages': request.messages
                .where((message) => _state.messageById(message.id) == null)
                .map(encodeMessage)
                .toList(),
        });
        if (request.purpose == ModelRequestPurpose.conversation) {
          _partialText.clear();
          _partialThinking.clear();
          _attempt = event.attempt;
          _requestSerial++;
          _modelRequestRunning = true;
        }
      case ModelAttemptFailed():
        // 摘要请求也使用该事件；正文请求开始后才可能置为 true。
        final conversation = event.purpose == ModelRequestPurpose.conversation;
        if (conversation) _modelRequestRunning = false;
        await _record('request_failed', {
          'purpose': conversation ? 'conversation' : 'summary',
          if (conversation) 'partialThinking': _partialThinking.toString(),
          'step': event.step,
          'attempt': event.attempt,
          'code': event.failure.code,
          'message': event.failure.message,
          'willRetry': event.willRetry,
          'partialText': event.partialText,
          'delayMs': event.delay.inMilliseconds,
        });
      case ModelUsageReported():
        await _record('usage_reported', {
          'step': event.step,
          'attempt': event.attempt,
          'purpose': event.purpose.name,
          'usage': event.usage.toJson(),
          'complete': event.complete,
        });
      case ContextCompacted():
        final compaction = event.compaction;
        await _record('context_compacted', {
          'supplyExcluded': true,
          'summary': encodeMessage(compaction.summary),
          'contextMessageIds': compaction.contextMessages
              .map((message) => message.id)
              .toList(),
          'beforeTokens': compaction.beforeTokens,
          'afterTokens': compaction.afterTokens,
          'usage': compaction.usage.toJson(),
          'summaryRequests': compaction.summaryRequests,
        });
      case AgentRunFinished():
        _modelRequestRunning = false;
        await _record('turn_ended', {
          'turnId': _state.openTurnId,
          'reason': event.result.reason.name,
          'failureCode': event.result.failure?.code,
          'usage': event.result.usage.toJson(),
          'modelSteps': event.result.modelSteps,
          'modelAttempts': event.result.modelAttempts,
        });
      case ModelStreamUpdated():
        if (event.purpose == ModelRequestPurpose.conversation) {
          if (event.update case ModelTextDelta(:final text)) {
            _partialText.write(text);
          }
          if (event.update case ModelThinkingDelta(:final text)) {
            _partialThinking.write(text);
          }
        }
      case ModelRequestStarted() ||
          ToolCallStarted() ||
          ContextCompactionFailed() ||
          ToolRepeatReminderIssued():
        break;
    }
    _events.add(event);
    _changes.add(null);
  }

  Future<void> _record(String type, Map<String, Object?> data) async {
    final candidate = SessionRecord(
      sequence: recordCount,
      timestamp: DateTime.now().toUtc(),
      type: type,
      data: data,
    );
    late SessionState nextState;
    try {
      nextState = _state.copy()..apply(candidate);
    } catch (error) {
      _unhealthy = true;
      throw AgentPersistenceException(
        '会话状态校验失败，未写入该记录',
        code: 'state_projection_failed',
        cause: error,
      );
    }
    try {
      await _handle.append(type, candidate.data);
      _state = nextState; // 持久化成功后再公布新状态；失败不污染已接受的历史。
    } catch (error) {
      _unhealthy = true;
      throw AgentPersistenceException(
        '会话保存失败，后续操作已停止；请关闭并重新打开核对结果',
        cause: error,
      );
    }
  }

  Future<void> _recoverInterruptedTurn() async {
    if (_state.openTurnId == null) return;
    for (final call in _state.pendingCalls.values.toList()) {
      final started = _state.startedCallIds.contains(call.id);
      final readOnly = _state.readOnlyCallIds.contains(call.id);
      final output = ToolOutput.failure(
        started && !readOnly ? 'outcome_unknown' : 'interrupted_not_executed',
        started && !readOnly
            ? '程序在工具执行期间中断，必须核对真实结果，未自动重放'
            : '程序中断，没有待核对的业务写入，未自动重放',
      );
      await _record('message_added', {
        'message': encodeMessage(
          ToolResultMessage(
            toolCallId: call.id,
            toolName: call.name,
            text: output.text,
            isError: true,
            errorCode: output.errorCode,
          ),
        ),
      });
    }
    await _record('turn_ended', {
      'turnId': _state.openTurnId,
      'reason': AgentStopReason.interrupted.name,
    });
  }

  CancellationToken _beginWork() {
    _busy = true;
    _partialText.clear();
    _partialThinking.clear();
    _attempt = 0;
    _modelRequestRunning = false;
    _turnUserMessageId = null;
    _activeTool = null;
    _changes.add(null);
    _workDone = Completer<void>();
    final token = CancellationToken();
    _cancellation = token;
    _deadline = Timer(
      _runtime.configuration.maxRunDuration,
      () => token.cancel(deadlineExceeded: true),
    );
    return token;
  }

  Future<T> _mutate<T>(Future<T> Function() action) async {
    _checkIdle();
    _beginWork();
    try {
      return await action();
    } finally {
      _endWork();
    }
  }

  void _endWork() {
    _modelRequestRunning = false;
    _turnUserMessageId = null;
    _deadline?.cancel();
    _deadline = null;
    _busy = false;
    _activeTool = null;
    _changes.add(null);
    _cancellation = null;
    _workDone?.complete();
    _workDone = null;
  }

  void _checkIdle() {
    if (_closed || _unhealthy) throw StateError('会话已关闭或存储失败，需要重新打开');
    if (_busy) throw StateError('会话正在运行，请先等待结束或取消');
  }

  void cancel() => _cancellation?.cancel();
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    cancel();
    await _workDone?.future;
    try {
      await _handle.close();
    } finally {
      _runtime._sessions.remove(id);
      await _events.close();
      await _changes.close();
    }
  }
}

/// 当前轮次的展示快照；原始消息仍由 transcript 和分页记录提供。
final class SessionActivity {
  const SessionActivity({
    required this.isRunning,
    required this.text,
    required this.thinking,
    required this.attempt,
    this.requestSerial = 0,
    this.modelRequestRunning = false,
    this.turnUserMessageId,
    this.toolName,
  });
  final bool isRunning;
  final String text;
  final String thinking;
  final int attempt;

  /// 会话实例内每次正文请求递增，含重试；不是按文本内容判断身份。
  final int requestSerial;

  /// 正文请求开始至完整消息接收/失败；工具执行期间为 false。
  final bool modelRequestRunning;

  /// 当前运行所承接的用户消息，恢复同一轮时仍使用原编号。
  final String? turnUserMessageId;
  final String? toolName;
}

List<SessionRecord> _flattenRecords(
  List<SessionRecord> records, {
  int depth = 0,
}) {
  if (depth > 32 || records.isEmpty) throw const FormatException('会话种子嵌套过深或为空');
  var expanded = records;
  final first = records.first;
  if (first.type == 'session_imported') {
    final raw = first.data['records'];
    if (raw is! List<Object?>) throw const FormatException('会话种子无效');
    final seed = _flattenRecords(
      raw.map((value) => SessionRecord.fromJson(readObject(value))).toList(),
      depth: depth + 1,
    );
    expanded = [
      SessionRecord(
        sequence: 0,
        timestamp: first.timestamp,
        type: 'session_created',
        data: {
          ...seed.first.data,
          'id': first.data['id'],
          'title': first.data['title'],
          'createdAt': first.timestamp.toUtc().toIso8601String(),
          'importedFrom': seed.first.data['id'],
        },
      ),
      ...seed.skip(1),
      ...records.skip(1),
    ];
  }
  return [
    for (var index = 0; index < expanded.length; index++)
      SessionRecord(
        sequence: index,
        timestamp: expanded[index].timestamp,
        type: expanded[index].type,
        data: expanded[index].data,
        version: expanded[index].version,
        ignorable: expanded[index].ignorable,
      ),
  ];
}
