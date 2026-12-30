import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'agent_event.dart';
import 'agent_result.dart';
import 'cancellation.dart';
import 'content_block.dart';
import 'context/context_compactor.dart';
import 'message.dart';
import 'model.dart';
import 'models/configuration.dart';
import 'models/request_runner.dart';
import 'skill.dart';
import 'tool.dart';

part 'tool_progress.dart';

/// 一轮工作的控制器：准备上下文、请求模型、执行工具、保存结果再继续。
final class AgentLoop {
  AgentLoop({
    required this.model,
    required this.systemPrompt,
    required List<AgentTool> tools,
    SkillCatalog? skills,
    required this.authorize,
    this.maxSteps = 8,
    this.toolProgressPolicy,
    this.compactor,
    this.sessionId,
    this.maxOutputTokens,
    this.reasoningEffort,
    this.jsonOutput = false,
    this.maxRunDuration = const Duration(minutes: 15),
    RetryPolicy? retry,
  }) : _tools = _indexTools([...tools, ...?skills?.tools]),
       _requests = ModelRequestRunner(
         model: model,
         retry: retry ?? RetryPolicy(),
       ) {
    if (maxSteps case final limit? when limit < 1) {
      throw ArgumentError.value(limit, 'maxSteps');
    }
    if (maxRunDuration <= Duration.zero) throw ArgumentError('整轮时长必须大于零');
  }

  final AgentModel model;
  final String systemPrompt;
  final ToolAuthorizer authorize;
  final int? maxSteps;
  final ToolProgressPolicy? toolProgressPolicy;
  final ContextCompactor? compactor;
  final String? sessionId;
  final int? maxOutputTokens;
  final ReasoningEffort? reasoningEffort;
  final bool jsonOutput;
  String get _requestSystemPrompt =>
      jsonOutput ? '$systemPrompt\n请将最终回答输出为一个有效 JSON 对象。' : systemPrompt;
  final Duration maxRunDuration;
  final Map<String, AgentTool> _tools;
  final ModelRequestRunner _requests;
  final _events = StreamController<AgentEvent>.broadcast();
  CancellationToken? _active;
  Completer<void>? _runDone;
  bool _closed = false;

  Stream<AgentEvent> get events => _events.stream;
  bool get isRunning => _active != null;

  /// 输入为空时继续已有对话；会话层用它恢复中断，不重复追加用户输入。
  Future<AgentRunResult> run({
    String? input,
    UserMessage? userMessage,
    List<AgentMessage> history = const [],
    List<AgentMessage>? contextHistory,
    AgentStopReason? resumeReason,
    ToolCallBlock? Function(String)? executedCall,
    ToolOutput? Function(String)? resolvedOutcome,
    FutureOr<List<UserMessage>> Function()? takeSteering,
    Stream<void>? steeringChanges,
    CancellationToken? cancellation,
    AgentEventSink? onEvent,
  }) async {
    if (_closed) throw StateError('AgentLoop 已关闭');
    if (isRunning) throw StateError('同一个 AgentLoop 不能同时运行两轮');
    if (input != null && userMessage != null) {
      throw ArgumentError('input 和 userMessage 只能提供一个');
    }
    if (input != null && input.trim().isEmpty) throw ArgumentError('用户输入不能为空');
    if (input == null && userMessage == null && history.isEmpty) {
      throw ArgumentError('继续运行需要已有历史');
    }
    final token = cancellation ?? CancellationToken();
    _active = token;
    final done = Completer<void>();
    _runDone = done;
    // 复制会话的历史：messages 留完整记录，context 用于下一次模型请求。
    final messages = List<AgentMessage>.of(history);
    var context = List<AgentMessage>.of(contextHistory ?? history);
    final pending = <ToolCallBlock>[];
    final policy = toolProgressPolicy;
    final progress = policy == null ? null : _ToolProgress(policy);
    var step = 0;
    var attempts = 0;
    var compactions = 0;
    var usage = const TokenUsage();
    var usageIncomplete = false;
    final stepNotices = <String>[
      if (resumeReason == AgentStopReason.maxTokens)
        '上次输出达到预算。接续已输出的正文，优先交付可用内容，缩短思考。截断时标为未执行的工具需要补齐参数后重新请求，不要重复已成功的操作。',
      if (resumeReason == AgentStopReason.maxSteps)
        '上次达到步数上限。根据已有回执继续处理未完成部分，已成功操作不要重复。',
    ];
    int? pendingEstimatedTokens;
    int? lastReportedInputTokens;
    int? lastReportedEstimatedTokens;
    final elapsed = Stopwatch()..start();
    var timedOut = false;
    final deadline = Timer(maxRunDuration, () {
      timedOut = true;
      token.cancel(deadlineExceeded: true);
    });

    Future<void> publish(AgentEvent event) async {
      if (event is ModelAttemptStarted &&
          event.request.purpose == ModelRequestPurpose.conversation) {
        pendingEstimatedTokens = compactor?.estimateTokens(event.request);
      }
      if (event is ModelUsageReported) {
        usage = usage + event.usage;
        usageIncomplete = usageIncomplete || !event.complete;
        if (event.purpose == ModelRequestPurpose.conversation &&
            event.complete &&
            event.usage.inputTokens > 0 &&
            pendingEstimatedTokens != null) {
          lastReportedInputTokens = event.usage.inputTokens;
          lastReportedEstimatedTokens = pendingEstimatedTokens;
        }
      }
      await onEvent?.call(event); // 会话先保存关键事实，再向观察者发布。
      if (event is ModelAttemptStarted &&
          event.request.purpose == ModelRequestPurpose.conversation) {
        attempts++;
      }
      _events.add(event);
    }

    void appendMessage(AgentMessage message) {
      messages.add(message);
      context.add(message);
    }

    int outputByteLimitFor(String toolName) {
      final requestedMax = _tools[toolName]?.maxOutputBytes;
      if (requestedMax == null || compactor == null) {
        return requestedMax ?? ToolOutput.maxTextBytes;
      }
      final inputLimit = compactor!.inputLimitFor(
        ModelRequest(
          systemPrompt: _requestSystemPrompt,
          messages: const [],
          tools: _definitions,
          maxOutputTokens: maxOutputTokens,
          reasoningEffort: reasoningEffort,
          jsonOutput: jsonOutput,
        ),
      );
      final windowCap = math.max(
        ToolOutput.maxTextBytes,
        (inputLimit * 0.45).floor() * 2,
      );
      return math.min(requestedMax, windowCap);
    }

    Future<ToolResultMessage> appendResult(
      ToolCallBlock call,
      ToolOutput output,
    ) async {
      final toolMaxBytes = outputByteLimitFor(call.name);
      output = output.bounded(
        maxBytes: toolMaxBytes,
        preservedKeys: _tools[call.name]?.preservedOutputKeys ?? const [],
      );
      final result = ToolResultMessage(
        toolCallId: call.id,
        toolName: call.name,
        text: output.text,
        isError: output.isError,
        errorCode: output.errorCode,
      );
      appendMessage(result); // 先保留进程中的真实结果，即使之后磁盘保存失败也不谎称未执行。
      pending.remove(call);
      await publish(ToolCallFinished(step, call, result));
      return result;
    }

    Future<void> settlePending(String code, String description) async {
      for (final call in List<ToolCallBlock>.of(pending)) {
        await appendResult(call, ToolOutput.failure(code, description));
      }
    }

    Future<bool> consumeSteering() async {
      if (takeSteering == null) return false;
      final steered = await Future.sync(takeSteering);
      if (steered.isEmpty) return false;
      for (final msg in steered) {
        await publish(UserMessageAccepted(step, msg));
        appendMessage(msg);
      }
      progress?.resetRepeats();
      return true;
    }

    Future<ModelResponse?> requestWithSteering(ModelRequest request) async {
      final changes = steeringChanges;
      if (changes == null) {
        return _requests.run(request, token, step: step, onEvent: publish);
      }

      final requestToken = CancellationToken();
      if (token.isCancelled) {
        requestToken.cancel(deadlineExceeded: token.deadlineExceeded);
      } else {
        unawaited(
          token.whenCancelled.then((_) {
            requestToken.cancel(deadlineExceeded: token.deadlineExceeded);
          }),
        );
      }
      var steeringRequested = Completer<void>();
      final subscription = changes.listen((_) {
        final pending = steeringRequested;
        if (!pending.isCompleted) pending.complete();
      });
      var supersededBySteering = false;

      try {
        if (await consumeSteering()) return null;

        final requestFuture = _requests.run(
          request,
          requestToken,
          step: step,
          onEvent: (event) async {
            if (supersededBySteering &&
                event is ModelAttemptFailed &&
                event.failure.code == 'cancelled') {
              return;
            }
            await publish(event);
          },
        );
        final requestOutcome = requestFuture
            .then<
              ({
                ModelResponse? response,
                Object? error,
                StackTrace? stackTrace,
                bool steering,
              })
            >(
              (response) => (
                response: response,
                error: null,
                stackTrace: null,
                steering: false,
              ),
              onError: (Object error, StackTrace stackTrace) => (
                response: null,
                error: error,
                stackTrace: stackTrace,
                steering: false,
              ),
            );

        while (true) {
          if (await consumeSteering()) {
            supersededBySteering = true;
            requestToken.cancel();
            await requestFuture.then<void>((_) {}, onError: (_, _) {});
            return null;
          }

          final pendingSteering = steeringRequested;
          final outcome = await Future.any([
            requestOutcome,
            pendingSteering.future.then(
              (_) => (
                response: null,
                error: null,
                stackTrace: null,
                steering: true,
              ),
            ),
          ]);
          if (!outcome.steering) {
            if (await consumeSteering()) return null;
            final error = outcome.error;
            if (error != null) {
              Error.throwWithStackTrace(error, outcome.stackTrace!);
            }
            return outcome.response;
          }

          if (await consumeSteering()) {
            supersededBySteering = true;
            requestToken.cancel();
            await requestFuture.then<void>((_) {}, onError: (_, _) {});
            return null;
          }
          // The queued steering item may have been removed before it was
          // accepted. Keep the current model request alive and wait again.
          if (identical(pendingSteering, steeringRequested)) {
            steeringRequested = Completer<void>();
          }
        }
      } finally {
        await subscription.cancel();
      }
    }

    AgentRunResult snapshot(AgentStopReason reason, AgentFailure? failure) =>
        AgentRunResult(
          reason: reason,
          messages: messages,
          contextMessages: context,
          modelSteps: step,
          failure: failure,
          usage: usage,
          modelAttempts: attempts,
          compactions: compactions,
          usageIncomplete: usageIncomplete,
        );

    Future<AgentRunResult> finish(
      AgentStopReason reason, [
      AgentFailure? failure,
    ]) async {
      final result = snapshot(reason, failure);
      await publish(AgentRunFinished(step, result));
      return result;
    }

    List<AgentMessage> requestContext() => foldHistoricalContextForRequest(
      context,
      _tools,
      pruneToolResultChars: compactor?.policy.pruneToolResultChars ?? 0,
    );

    String effectiveStepSystemPrompt() {
      if (stepNotices.isEmpty) return _requestSystemPrompt;
      return '$_requestSystemPrompt\n\n[运行提醒]\n${stepNotices.join('\n')}';
    }

    ModelRequest buildConversationRequest() => ModelRequest(
      systemPrompt: effectiveStepSystemPrompt(),
      messages: requestContext(),
      tools: _definitions,
      maxOutputTokens: maxOutputTokens,
      reasoningEffort: reasoningEffort,
      jsonOutput: jsonOutput,
    );

    int? anchoredObservedTokens(ModelRequest req) {
      final reported = lastReportedInputTokens;
      final baseline = lastReportedEstimatedTokens;
      final activeCompactor = compactor;
      if (reported == null || baseline == null || activeCompactor == null) {
        return null;
      }
      final current = activeCompactor.estimateTokens(req);
      final anchored = reported + (current - baseline);
      return anchored > 0 ? anchored : null;
    }

    Future<bool> compact(CompactionTrigger trigger) async {
      final req = buildConversationRequest();
      final next = await compactor?.prepare(
        req,
        token,
        trigger: trigger,
        onEvent: publish,
        observedTokens: anchoredObservedTokens(req),
      );
      if (next == null) {
        // 摘要收益不足或被放弃时清除旧的服务端锚定值，避免后续每步因 observedTokens
        // 持续超阈值而无限空转调用摘要模型。
        if (trigger == CompactionTrigger.automatic) {
          lastReportedInputTokens = null;
          lastReportedEstimatedTokens = null;
        }
        return false;
      }
      await publish(ContextCompacted(step, next));
      context = List.of(next.contextMessages);
      lastReportedInputTokens = null;
      lastReportedEstimatedTokens = null;
      compactions++;
      return true;
    }

    try {
      try {
        final Set<String> usedCallIds;
        try {
          usedCallIds = validateConversation(messages);
          validateConversation(context);
        } on FormatException catch (error) {
          return await finish(
            AgentStopReason.failed,
            AgentFailure('invalid_history', error.message, cause: error),
          );
        }
        // send 带来新消息；resume 可能没有新消息，避免重复添加用户输入。
        final newInput =
            userMessage ?? (input == null ? null : UserMessage(text: input));
        if (newInput != null) {
          await publish(UserMessageAccepted(0, newInput));
          appendMessage(newInput);
        } else if (progress != null) {
          // 用户主动续跑后可以重新读取，已经提交的写入仍按原授权参数去重。
          final start = messages.lastIndexWhere(
            (message) => message is UserMessage,
          );
          for (final message
              in messages.skip(start + 1).whereType<ToolResultMessage>()) {
            final call = executedCall?.call(message.toolCallId);
            final tool = call == null ? null : _tools[call.name];
            if (call == null || tool == null || tool.isReadOnly(call.input)) {
              continue;
            }
            final resolved = resolvedOutcome?.call(message.toolCallId);
            final result = resolved == null
                ? message
                : ToolResultMessage(
                    toolCallId: call.id,
                    toolName: call.name,
                    text: resolved.text,
                    isError: resolved.isError,
                    errorCode: resolved.errorCode,
                  );
            progress.record(call, result, readOnly: false, fromHistory: true);
          }
        }
        // 每步请求一次模型，有限调用者仍在最后一步保留原有结算行为。
        for (var nextStep = 1; ; nextStep++) {
          token.throwIfCancelled();
          step = nextStep;
          await consumeSteering();
          // 发送前检查上下文预算；需要时压缩旧内容，原始记录仍保留。
          // 预发送自动压缩失败且当前尚未超过硬上限时记录告警并继续，不中止整轮。
          try {
            await compact(CompactionTrigger.automatic);
          } on ModelException catch (error) {
            final current = buildConversationRequest();
            final stillFits =
                compactor != null &&
                compactor!.estimateTokens(current) <
                    compactor!.inputLimitFor(current);
            if (!stillFits) rethrow;
            await publish(
              ContextCompactionFailed(
                step,
                AgentFailure(error.code, error.message, cause: error),
              ),
            );
          }
          await publish(ModelRequestStarted(step));
          ModelResponse response;
          try {
            // 把系统提示、上下文和工具说明交给请求执行器；下一站是 request_runner.dart。
            final req = buildConversationRequest();
            final requested = await requestWithSteering(req);
            if (requested == null) continue;
            response = requested;
          } on ModelException catch (error) {
            if (error.code == 'invalid_tool_arguments' && _tools.isNotEmpty) {
              // 只纠正当前尚未提交的模型响应一次。历史回执和原有授权边界保持不变。
              stepNotices.add(
                '上次响应的工具参数不是完整 JSON 对象，该批调用未执行。'
                '依据已有回执，只生成仍需执行的调用。严格按工具 schema 输出完整参数，'
                '数组和对象不要转成字符串，必要时缩小单批范围。不要重复开场白。',
              );
              await compact(CompactionTrigger.automatic);
            } else if (error.code != 'context_overflow' ||
                !await compact(CompactionTrigger.overflow)) {
              rethrow;
            }
            final requested = await requestWithSteering(
              buildConversationRequest(),
            );
            if (requested == null) continue;
            response = requested;
          } finally {
            stepNotices.clear();
          }
          token.throwIfCancelled();
          response = _decodeArrayArguments(response);
          _validateResponse(response, usedCallIds, messages);
          // A response started before a new steering message is stale. Its tool
          // calls have not executed yet, so request a fresh answer with the new
          // message in history instead of recording the old answer first.
          if (await consumeSteering()) continue;
          await publish(
            AssistantReceived(step, response.message, usage: response.usage),
          );
          appendMessage(response.message);
          if (response.stopReason == ModelStopReason.completed &&
              response.message.text.trim().isEmpty) {
            // 思考和用量已保存，留给宿主展示并允许 resume，不把空正文当作完成。
            return await finish(
              AgentStopReason.failed,
              const AgentFailure('empty_answer', '模型尚未生成正文，可以继续请求或调整输出预算'),
            );
          }
          // 模型返回的工具调用只是请求，到这里工具还没有执行。
          final calls = response.message.toolCalls;
          pending.addAll(calls);
          if (response.stopReason == ModelStopReason.maxTokens) {
            await settlePending('not_executed', '模型输出被截断，未执行其中的工具调用');
            return await finish(
              AgentStopReason.maxTokens,
              AgentFailure(
                'max_tokens',
                response.message.text.trim().isEmpty
                    ? '模型在思考中耗尽了单次回复预算，尚未生成正文；可继续本轮，或在模型设置中调大单次回复预算'
                    : '模型输出达到单次回复预算，回答未完整生成；可继续本轮，或在模型设置中调大单次回复预算',
              ),
            );
          }
          if (response.stopReason == ModelStopReason.refused) {
            await settlePending('not_executed', '模型拒绝了请求，未执行工具');
            return await finish(AgentStopReason.refused);
          }
          // 没有工具调用时先检查是否有中途引导消息；有则继续同一轮，否则正常结束。
          if (calls.isEmpty) {
            if (await consumeSteering()) continue;
            return await finish(AgentStopReason.completed);
          }
          if (step == maxSteps) {
            await settlePending('step_limit', '请求次数已到上限，未执行本批工具');
            return await finish(
              AgentStopReason.maxSteps,
              const AgentFailure('step_limit', '本轮已达到步数上限，可继续本轮'),
            );
          }
          for (final call in calls) {
            token.throwIfCancelled();
            if (progress?.repeatsResult(call) ?? false) {
              throw const _ToolLoopPaused();
            }
            await publish(ToolCallStarted(step, call));
            ToolCallBlock? executed;
            bool? readOnly;
            final output = await _executeTool(
              call,
              token,
              step,
              publish,
              elapsed,
              maxOutputBytes: outputByteLimitFor(call.name),
              beforeExecution: progress == null
                  ? null
                  : (approved, isReadOnly, confirmedByUser) {
                      if (!isReadOnly &&
                          !confirmedByUser &&
                          progress.repeatsWrite(approved)) {
                        throw const _ToolLoopPaused();
                      }
                      executed = approved;
                      readOnly = isReadOnly;
                    },
            );
            final result = await appendResult(call, output);
            final reminder = progress?.record(
              executed ?? call,
              result,
              readOnly: readOnly,
            );
            if (reminder != null) {
              stepNotices.add(reminder.notice);
              await publish(
                ToolRepeatReminderIssued(
                  step,
                  call.name,
                  reminder.count,
                  reminder.notice,
                ),
              );
            }
          }
          await consumeSteering();
        }
      } on _ToolLoopPaused {
        await settlePending(
          ToolProgressPolicy.pauseCode,
          '工具调用重复且没有新进展，未执行后续调用',
        );
        return await finish(
          AgentStopReason.failed,
          const AgentFailure(
            ToolProgressPolicy.pauseCode,
            ToolProgressPolicy.pauseMessage,
          ),
        );
      } on AgentPersistenceException {
        rethrow;
      } on AgentCancelled {
        await settlePending('cancelled', '运行已取消，此调用未执行或由工具协作取消');
        if (timedOut || token.deadlineExceeded) {
          return await finish(
            AgentStopReason.failed,
            const AgentFailure('turn_timeout', '本轮已达到总时长上限'),
          );
        }
        return await finish(AgentStopReason.cancelled);
      } on _ToolOutcomeUnknown catch (error) {
        for (final call in List<ToolCallBlock>.of(pending)) {
          await appendResult(
            call,
            ToolOutput.failure(
              call.id == error.call.id ? 'outcome_unknown' : 'not_executed',
              call.id == error.call.id
                  ? error.failure.message
                  : '前一工具异常，未执行本调用',
            ),
          );
        }
        return await finish(AgentStopReason.failed, error.failure);
      } on ModelException catch (error) {
        await settlePending('not_executed', '模型请求失败，未执行本调用');
        return await finish(
          AgentStopReason.failed,
          AgentFailure(error.code, error.message, cause: error),
        );
      } catch (error) {
        await settlePending('not_executed', '运行异常，未执行本调用');
        final detail = _safeRuntimeErrorDetail(error);
        return await finish(
          AgentStopReason.failed,
          AgentFailure(
            'runtime_error',
            'Agent 运行异常（$detail），已停止后续操作；可点击继续本轮重试',
            cause: error,
          ),
        );
      }
    } on AgentPersistenceException catch (error) {
      // 连取消和错误收尾的保存失败也在这里终止，不能再次补写同一个坏日志。
      final result = snapshot(
        AgentStopReason.failed,
        AgentFailure(error.code, error.message, cause: error),
      );
      _events.add(AgentRunFinished(step, result));
      return result;
    } finally {
      deadline.cancel();
      elapsed.stop();
      _active = null;
      _runDone = null;
      done.complete();
    }
  }

  // 部分兼容接口把数组再次序列化。只还原 schema 明确声明为数组的字段，
  // 在日志、提案和权限校验之前统一还原被双重序列化的数组字段（含嵌套对象和数组元素），禁止猜测或补写缺失项。
  ModelResponse _decodeArrayArguments(ModelResponse response) {
    final message = response.message;
    final replacements = <ToolCallBlock, ToolCallBlock>{};
    for (final call in message.toolCalls) {
      final schema = _tools[call.name]?.definition.inputSchema;
      if (schema == null) continue;
      final coerced = _coerceSchemaValue(call.input, schema);
      if (coerced is Map<String, Object?> && !identical(coerced, call.input)) {
        replacements[call] = ToolCallBlock(
          id: call.id,
          name: call.name,
          input: coerced,
        );
      }
    }
    if (replacements.isEmpty) return response;
    return ModelResponse(
      message: AssistantMessage(
        id: message.id,
        provider: message.provider,
        model: message.model,
        content: [
          for (final block in message.content)
            if (block is ToolCallBlock) replacements[block] ?? block else block,
        ],
      ),
      stopReason: response.stopReason,
      usage: response.usage,
    );
  }

  Object? _coerceSchemaValue(Object? value, Map<Object?, Object?> schema) {
    final type = schema['type'];
    if (type == 'array') {
      Object? candidate = value;
      if (value is String && value.trimLeft().startsWith('[')) {
        try {
          final decoded = jsonDecode(value);
          if (decoded is List) {
            candidate = decoded;
          }
        } on FormatException {
          return value;
        }
      }
      final itemsSchema = schema['items'];
      if (candidate is List && itemsSchema is Map<Object?, Object?>) {
        var changed = !identical(candidate, value);
        final out = <Object?>[];
        for (final element in candidate) {
          final next = _coerceSchemaValue(element, itemsSchema);
          if (!identical(next, element)) changed = true;
          out.add(next);
        }
        return changed ? out : value;
      }
      return candidate;
    }
    if (type == 'object' && value is Map<String, Object?>) {
      final properties = schema['properties'];
      if (properties is! Map<Object?, Object?>) return value;
      Map<String, Object?>? updated;
      for (final entry in value.entries) {
        final fieldSchema = properties[entry.key];
        if (fieldSchema is! Map<Object?, Object?>) continue;
        final next = _coerceSchemaValue(entry.value, fieldSchema);
        if (!identical(next, entry.value)) {
          updated ??= Map<String, Object?>.of(value);
          updated[entry.key] = next;
        }
      }
      return updated ?? value;
    }
    return value;
  }

  List<ToolDefinition> get _definitions =>
      _tools.values.map((tool) => tool.definition).toList();

  Future<ToolOutput> _executeTool(
    ToolCallBlock call,
    CancellationToken token,
    int step,
    AgentEventSink publish,
    Stopwatch elapsed, {
    required int maxOutputBytes,
    void Function(ToolCallBlock, bool, bool)? beforeExecution,
  }) async {
    // 按模型给出的名字查找工具，随后检查参数并请求宿主授权。
    final tool = _tools[call.name];
    if (tool == null) {
      return ToolOutput.failure('unknown_tool', '未注册工具：${call.name}');
    }
    final inputError = tool.validateInput(call.input);
    if (inputError != null) {
      final properties = tool.definition.inputSchema['properties'];
      return ToolOutput.failure(
        'invalid_arguments',
        inputError,
        details: {
          'executed': false,
          'correctable': true,
          if (properties is Map) 'allowedFields': properties.keys.toList(),
        },
      );
    }
    final decision = await token.wait(
      Future.sync(() => authorize(tool.definition, call, token)),
    );
    if (elapsed.elapsed >= maxRunDuration) {
      token.cancel(deadlineExceeded: true);
    }
    token.throwIfCancelled();
    if (!decision.allowed) {
      return ToolOutput.failure(
        decision.code ?? 'permission_denied',
        decision.reason,
        details: {...decision.details, 'executed': false},
      );
    }
    final executionCall = decision.input == null
        ? call
        : ToolCallBlock(id: call.id, name: call.name, input: decision.input!);
    final approvedError = tool.validateInput(executionCall.input);
    if (approvedError != null) {
      return ToolOutput.failure('invalid_arguments', approvedError);
    }
    final isReadOnly = tool.isReadOnly(executionCall.input);
    beforeExecution?.call(executionCall, isReadOnly, decision.confirmedByUser);
    await publish(
      ToolExecutionStarted(step, executionCall, readOnly: isReadOnly),
    ); // 保存失败时绝不执行工具。
    final remaining = maxRunDuration - elapsed.elapsed;
    if (remaining <= Duration.zero) token.cancel(deadlineExceeded: true);
    // 当前进程确定尚未调用工具；即使 Started 已保存，也应正常结算成未执行。
    if (token.isCancelled) {
      return ToolOutput.failure('not_executed', '运行已取消，未执行本调用');
    }
    try {
      // 通过检查和授权才执行实际函数；时间工具见 example/demo_tools.dart。
      return await Future.sync(
        () => tool.execute(
          executionCall.input,
          ToolContext(
            callId: call.id,
            cancellation: token,
            sessionId: sessionId,
            maxOutputBytes: maxOutputBytes,
          ),
        ),
      ).timeout(remaining);
    } on ToolRejected catch (error) {
      return ToolOutput.failure(
        error.code,
        error.message,
        details: error.details,
      );
    } on AgentCancelled {
      if (isReadOnly) return ToolOutput.failure('cancelled', '只读操作已取消');
      throw _ToolOutcomeUnknown(
        call,
        const AgentFailure('tool_outcome_unknown', '工具已开始后取消，必须核对是否已提交'),
      );
    } catch (error) {
      if (isReadOnly) {
        return ToolOutput.failure('tool_failed', '只读工具执行失败，请稍后重试或调整输入');
      }
      throw _ToolOutcomeUnknown(
        call,
        AgentFailure(
          'tool_outcome_unknown',
          '工具 ${call.name} 执行异常，结果需要核对，已停止后续操作',
          cause: error,
        ),
      );
    }
  }

  void cancel() => _active?.cancel();
  Future<void> close() async {
    _closed = true;
    cancel();
    await _runDone?.future;
    await _events.close();
  }

  static Map<String, AgentTool> _indexTools(List<AgentTool> tools) {
    final indexed = <String, AgentTool>{};
    for (final tool in tools) {
      if (indexed.containsKey(tool.definition.name)) {
        throw ArgumentError('工具名称重复：${tool.definition.name}');
      }
      indexed[tool.definition.name] = tool;
    }
    return Map.unmodifiable(indexed);
  }

  void _validateResponse(
    ModelResponse response,
    Set<String> usedCallIds,
    List<AgentMessage> messages,
  ) {
    final message = response.message;
    if (messages.any((previous) => previous.id == message.id)) {
      throw const ModelException('invalid_response', '模型消息编号重复');
    }
    final batchIds = <String>{};
    for (final call in message.toolCalls) {
      if (usedCallIds.contains(call.id) || !batchIds.add(call.id)) {
        throw const ModelException('invalid_response', '模型返回了重复的工具调用编号');
      }
    }
    if (response.stopReason == ModelStopReason.toolUse &&
            message.toolCalls.isEmpty ||
        response.stopReason == ModelStopReason.completed &&
            message.toolCalls.isNotEmpty) {
      throw const ModelException('invalid_response', '模型结束原因与工具调用不一致');
    }
    if (response.stopReason == ModelStopReason.completed &&
        message.text.trim().isEmpty &&
        !message.content.whereType<ThinkingBlock>().any(
          (block) => block.text.trim().isNotEmpty,
        )) {
      throw const ModelException('invalid_response', '模型没有返回回答或思考内容');
    }
    if (jsonOutput &&
        response.stopReason == ModelStopReason.completed &&
        message.text.trim().isNotEmpty) {
      try {
        if (jsonDecode(message.text) is! Map<String, Object?>) {
          throw const FormatException();
        }
      } on FormatException {
        throw const ModelException('invalid_json', '模型未返回有效 JSON 对象，可继续请求');
      }
    }
    usedCallIds.addAll(batchIds);
  }
}

final class _ToolOutcomeUnknown implements Exception {
  const _ToolOutcomeUnknown(this.call, this.failure);
  final ToolCallBlock call;
  final AgentFailure failure;
}

String _safeRuntimeErrorDetail(Object error) {
  final type = error.runtimeType.toString();
  final String? rawMessage = switch (error) {
    FormatException(:final message) => message,
    ArgumentError(:final message) => message?.toString(),
    StateError(:final message) => message,
    UnsupportedError(:final message) => message,
    _ => null,
  };
  if (rawMessage == null) return type;
  final sanitized = rawMessage
      .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '<url>')
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer ***')
      .replaceAll(RegExp(r'sk-[A-Za-z0-9_-]+'), 'sk-***')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\s]+'), ' ')
      .trim();
  if (sanitized.isEmpty) return type;
  final runes = sanitized.runes;
  final preview = runes.length > 80
      ? '${String.fromCharCodes(runes.take(80))}…'
      : sanitized;
  return '$type: $preview';
}

const _foldPayloadMinChars = 2000;
const _foldExcerptChars = 120;
const _pruneToolHeadChars = 4096;
const _pruneToolTailChars = 1024;

String? _foldStructuredOutput(ToolResultMessage message, AgentTool? tool) {
  final text = message.text.trimLeft();
  if (!text.startsWith('{') && !text.startsWith('[')) return null;
  try {
    final data = jsonDecode(text);
    final metadata = <String, Object?>{
      'ok': !message.isError,
      'contentState': 'evicted',
      'contentAvailable': false,
      'message': '历史回执正文已退出当前上下文。需要细节时按原范围重新查询，不要重复已提交的写入。',
    };
    if (data is Map<String, Object?>) {
      for (final key in {
        ...ToolOutput.defaultPreservedKeys,
        ...?tool?.historyOutputKeys,
      }) {
        final value = data[key];
        if (value != null && jsonEncode(value).length <= 256) {
          metadata[key] = value;
        }
      }
    }
    return jsonEncode(metadata);
  } on FormatException {
    return null;
  }
}

/// 生成轻量化上下文视图：
/// 1. 折叠早于最近 2 条助手消息、且已成功落盘的大段写入参数（字段与回看提示由各 [AgentTool] 声明）；
/// 2. 当 [pruneToolResultChars] > 0 时，对早于最近 2 条助手消息的超长工具返回做头尾保留裁剪。
/// 仅用于模型请求与上下文估算视图，不修改持久化 transcript / context 原对象，保证审计与回放完整。
List<AgentMessage> foldHistoricalContextForRequest(
  List<AgentMessage> messages,
  Map<String, AgentTool> tools, {
  int pruneToolResultChars = 0,
}) {
  final assistantIndices = <int>[];
  for (var i = 0; i < messages.length; i++) {
    if (messages[i] is AssistantMessage) assistantIndices.add(i);
  }
  if (assistantIndices.length <= 2) return messages;
  final keepFrom = assistantIndices[assistantIndices.length - 2];

  final succeededCalls = <String>{};
  for (final message in messages) {
    if (message is ToolResultMessage && !message.isError) {
      succeededCalls.add(message.toolCallId);
    }
  }

  var changed = false;
  final result = List<AgentMessage>.of(messages);
  for (var i = 0; i < keepFrom; i++) {
    final message = messages[i];
    if (message is ToolResultMessage &&
        pruneToolResultChars > 0 &&
        message.text.length > pruneToolResultChars) {
      final runes = message.text.runes.toList(growable: false);
      if (runes.length > pruneToolResultChars &&
          runes.length > _pruneToolHeadChars + _pruneToolTailChars + 64) {
        final structured = _foldStructuredOutput(
          message,
          tools[message.toolName],
        );
        final head = String.fromCharCodes(runes.take(_pruneToolHeadChars));
        final tail = String.fromCharCodes(
          runes.sublist(runes.length - _pruneToolTailChars),
        );
        final omitted =
            runes.length - _pruneToolHeadChars - _pruneToolTailChars;
        result[i] = ToolResultMessage(
          id: message.id,
          toolCallId: message.toolCallId,
          toolName: message.toolName,
          text:
              structured ??
              '$head\n\n[... 历史工具输出过长，已裁剪中间 $omitted 字以节省上下文；原记录仍完整保留，如需细节请重新读取 ...]\n\n$tail',
          isError: message.isError,
          errorCode: message.errorCode,
        );
        changed = true;
      }
      continue;
    }
    if (message is! AssistantMessage || succeededCalls.isEmpty) continue;
    var messageChanged = false;
    final blocks = <ContentBlock>[];
    for (final block in message.content) {
      if (block is ToolCallBlock && succeededCalls.contains(block.id)) {
        final tool = tools[block.name];
        final foldableKeys = tool?.foldableInputKeys ?? const <String>{};
        if (foldableKeys.isNotEmpty) {
          Map<String, Object?>? nextInput;
          for (final key in foldableKeys) {
            final value = block.input[key];
            if (value is String && value.length > _foldPayloadMinChars) {
              final lines = value.split('\n').length;
              final runes = value.runes.toList(growable: false);
              final head = String.fromCharCodes(runes.take(_foldExcerptChars));
              final tail = runes.length > _foldExcerptChars * 2
                  ? String.fromCharCodes(
                      runes.sublist(runes.length - _foldExcerptChars),
                    )
                  : '';
              final hint = tool?.foldRecoveryHint;
              final folded =
                  '[已落盘正文已折叠以节省上下文：共 ${runes.length} 字、$lines 行。'
                  '开头：$head'
                  '${tail.isEmpty ? '' : '\n…\n结尾：$tail'}'
                  '${hint == null || hint.isEmpty ? '' : '\n$hint'}]';
              nextInput ??= Map<String, Object?>.of(block.input);
              nextInput[key] = folded;
            }
          }
          if (nextInput != null) {
            blocks.add(
              ToolCallBlock(id: block.id, name: block.name, input: nextInput),
            );
            messageChanged = true;
            continue;
          }
        }
      }
      blocks.add(block);
    }
    if (messageChanged) {
      changed = true;
      result[i] = AssistantMessage(
        id: message.id,
        content: blocks,
        provider: message.provider,
        model: message.model,
      );
    }
  }
  return changed ? result : messages;
}
