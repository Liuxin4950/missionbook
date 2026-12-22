import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:agent_core/src/models/sse_reader.dart';
import 'package:agent_core/src/models/stream_decoder.dart';
import 'package:agent_core/src/models/wire_codec.dart';
import 'package:test/test.dart';

import 'support/foundation_fixtures.dart';

void main() {
  test('Responses 协议估算包含 instructions 与 input', () {
    final profile = ModelProfile(
      id: 'openai-responses',
      provider: 'custom',
      model: 'gpt-5',
      endpoint: Uri.parse('https://api.openai.com/v1/responses'),
      protocol: ModelProtocol.responses,
      credentialKey: 'OPENAI_API_KEY',
      contextWindowTokens: 128000,
      maxOutputTokens: 8192,
    );
    const estimator = ApproximateTokenEstimator();
    final short = estimator.estimate(
      profile,
      ModelRequest(
        systemPrompt: '短提示',
        messages: [UserMessage(text: '你好')],
        tools: const [],
      ),
    );
    final long = estimator.estimate(
      profile,
      ModelRequest(
        systemPrompt: '系统规则' * 200,
        messages: [UserMessage(text: '用户输入内容' * 400)],
        tools: const [],
      ),
    );
    expect(long, greaterThan(short + 1500));
  });

  test('摘要请求关闭思考且遇到 maxTokens 时自动放大输出预算重试成功', () async {
    final seenRequests = <ModelRequest>[];
    final reasoningProfile = ModelProfile(
      id: 'thinker',
      provider: 'custom',
      model: 'reasoner',
      endpoint: Uri.parse('https://api.example.com/v1/messages'),
      protocol: ModelProtocol.messages,
      credentialKey: 'TEST_KEY',
      contextWindowTokens: 32000,
      maxOutputTokens: 8192,
      reasoningEffort: ReasoningEffort.high,
      reasoningEfforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.high: 'high',
      },
    );
    var calls = 0;
    final compactor = ContextCompactor(
      policy: ContextPolicy(
        headroomTokens: 256,
        keepRecentMessages: 1,
        summaryMaxTokens: 1024,
        maxSummaryCalls: 6,
      ),
      conversationProfile: reasoningProfile,
      summaryProfile: reasoningProfile,
      summaryModel: CallbackModel((request, token) {
        seenRequests.add(request);
        calls++;
        if (calls == 1) {
          return ModelResponse(
            message: textReply('被截断的摘要').message,
            stopReason: ModelStopReason.maxTokens,
          );
        }
        return textReply('完整精简摘要');
      }),
    );
    final result = await compactor.prepare(
      ModelRequest(
        systemPrompt: '系统提示',
        messages: [
          UserMessage(text: '第一轮长文' * 800),
          textReply('第一轮回复' * 400).message,
          UserMessage(text: '当前请求'),
        ],
        tools: const [],
      ),
      CancellationToken(),
      trigger: CompactionTrigger.manual,
    );
    expect(result, isNotNull);
    expect(result!.summary.text, '完整精简摘要');
    expect(seenRequests, hasLength(2));
    expect(seenRequests.first.reasoningEffort, ReasoningEffort.off);
    expect(seenRequests.first.maxOutputTokens, 1024);
    expect(seenRequests.last.maxOutputTokens, greaterThan(1024));
  });

  test('超大单工具组在摘要分块前自动精简，不触发 summary_unit_too_large', () async {
    final call = toolReply('big-read').message;
    final hugeResult = ToolResultMessage(
      toolCallId: 'big-read',
      toolName: 'read',
      text: '超大文件内容片段。' * 1200,
    );
    final compactor = ContextCompactor(
      policy: ContextPolicy(
        headroomTokens: 128,
        keepRecentMessages: 1,
        summaryMaxTokens: 512,
        maxSummaryCalls: 6,
      ),
      conversationProfile: testProfile('main', window: 32000),
      summaryProfile: testProfile('summary', window: 4096),
      summaryModel: CallbackModel((request, token) => textReply('已概括超大工具组')),
    );
    final result = await compactor.prepare(
      ModelRequest(
        systemPrompt: '',
        messages: [
          UserMessage(text: '请读取'),
          call,
          hugeResult,
          textReply('已读完').message,
          UserMessage(text: '继续'),
        ],
        tools: const [],
      ),
      CancellationToken(),
      trigger: CompactionTrigger.manual,
    );
    expect(result, isNotNull);
    expect(result!.summary.text, '已概括超大工具组');
  });

  test('预发送自动压缩失败且尚未溢出时发出告警并继续本轮，不中止对话', () async {
    final compactor = ContextCompactor(
      policy: ContextPolicy(
        triggerRatio: 0.25,
        targetRatio: 0.15,
        headroomTokens: 128,
        keepRecentMessages: 1,
        summaryMaxTokens: 256,
      ),
      conversationProfile: testProfile('main', window: 12000),
      summaryProfile: testProfile('summary', window: 12000),
      summaryModel: CallbackModel(
        (request, token) =>
            throw const ModelException('server_error', '摘要临时失败'),
      ),
    );
    final loop = AgentLoop(
      model: CallbackModel((request, token) => textReply('本轮正常完成')),
      systemPrompt: '系统提示',
      tools: const [],
      authorize: (def, call, token) => const ToolDecision.allow(),
      compactor: compactor,
    );
    addTearDown(loop.close);
    final events = <AgentEvent>[];
    final result = await loop.run(
      input: '当前问题',
      history: [
        UserMessage(text: '历史输入' * 700),
        textReply('历史回复' * 700).message,
      ],
      onEvent: (event) => events.add(event),
    );
    expect(result.reason, AgentStopReason.completed);
    expect(result.answer, '本轮正常完成');
    expect(events.whereType<ContextCompactionFailed>(), hasLength(1));
  });

  test('真实上下文溢出且摘要模型失败时，确定性本地摘要兜底并恢复重试成功', () async {
    var mainCalls = 0;
    final compactor = ContextCompactor(
      policy: ContextPolicy(
        enabled: true,
        triggerRatio: 0.99,
        targetRatio: 0.5,
        headroomTokens: 128,
        keepRecentMessages: 1,
        summaryMaxTokens: 256,
      ),
      conversationProfile: testProfile('main', window: 16000),
      summaryProfile: testProfile('summary', window: 16000),
      summaryModel: CallbackModel(
        (request, token) => throw const ModelException('rate_limit', '限流'),
      ),
    );
    final loop = AgentLoop(
      model: CallbackModel((request, token) {
        mainCalls++;
        if (mainCalls == 1) {
          throw const ModelException('context_overflow', '模型报告上下文超出限制');
        }
        expect(request.messages.first, isA<ContextSummaryMessage>());
        return textReply('溢出恢复后完成');
      }),
      systemPrompt: '系统提示',
      tools: const [],
      authorize: (def, call, token) => const ToolDecision.allow(),
      compactor: compactor,
    );
    addTearDown(loop.close);
    final result = await loop.run(
      input: '请继续',
      history: [
        UserMessage(text: '早期长输入' * 500),
        textReply('早期长回复' * 500).message,
      ],
    );
    expect(result.reason, AgentStopReason.completed);
    expect(result.answer, '溢出恢复后完成');
    expect(result.compactions, 1);
    expect(mainCalls, 2);
  });

  test('重复调用分级提醒先纠偏再按可配置阈值熔断，支持关闭自动暂停', () async {
    var step = 0;
    final prompts = <String>[];
    final events = <AgentEvent>[];
    final loop = AgentLoop(
      model: CallbackModel((request, token) {
        prompts.add(request.systemPrompt);
        step++;
        if (step <= 5) {
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'test-model',
              content: [
                ToolCallBlock(
                  id: 'c-$step',
                  name: 'probe',
                  input: const {'k': 1},
                ),
              ],
            ),
            stopReason: ModelStopReason.toolUse,
          );
        }
        return textReply('收到提醒后改道完成');
      }),
      systemPrompt: '基础提示',
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'probe',
            description: '只读探测',
            inputSchema: const {'type': 'object'},
          ),
          readOnly: true,
          execute: (input, context) => const ToolOutput.success('未变化'),
        ),
      ],
      authorize: (def, call, token) => const ToolDecision.allow(),
      maxSteps: null,
      toolProgressPolicy: const ToolProgressPolicy(
        reminderThresholds: [2, 4],
        pauseThreshold: null,
      ),
    );
    addTearDown(loop.close);
    final result = await loop.run(
      input: '开始',
      onEvent: (event) => events.add(event),
    );
    expect(result.reason, AgentStopReason.completed);
    expect(result.answer, '收到提醒后改道完成');
    final reminders = events.whereType<ToolRepeatReminderIssued>().toList();
    expect(reminders.map((e) => e.repeatCount), [2, 4]);
    expect(prompts[2], contains('连续 2 次'));
    expect(prompts[4], contains('连续 4 次'));
  });

  test('流式溢出文案识别、Messages 用量保护、Chat 空尾 delta 与宽松用量解析', () async {
    expect(
      streamError({
        'type': 'invalid_request_error',
        'message': 'prompt is too long: 210000 tokens > 200000 maximum',
      }).code,
      'context_overflow',
    );
    expect(
      streamError({
        'type': 'invalid_request_error',
        'message': "This model's maximum context length is 65536 tokens.",
      }).code,
      'context_overflow',
    );
    final usage = decodeUsage(ModelProtocol.chatCompletions, {
      'prompt_tokens': 100,
      'prompt_tokens_details': {'cached_tokens': 120},
      'completion_tokens': 20,
      'completion_tokens_details': {'reasoning_tokens': 50},
    });
    expect(usage.cachedInputTokens, 100);
    expect(usage.reasoningTokens, 50);
    expect(usage.outputTokens, 50);

    final profile = testProfile(
      'chat',
      protocol: ModelProtocol.chatCompletions,
    );
    final chatFrames = Stream.fromIterable([
      ServerSentEvent(
        null,
        jsonEncode({
          'model': 'test-model',
          'choices': [
            {
              'index': 0,
              'delta': {'content': '你好'},
              'finish_reason': 'stop',
            },
          ],
        }),
      ),
      ServerSentEvent(
        null,
        jsonEncode({
          'model': 'test-model',
          'usage': {'prompt_tokens': 10, 'completion_tokens': 2},
          'choices': [
            {
              'index': 0,
              'delta': {'content': ''},
              'finish_reason': null,
            },
          ],
        }),
      ),
      const ServerSentEvent(null, '[DONE]'),
    ]);
    final chatEvents = await decodeChatStream(profile, chatFrames).toList();
    final completed = chatEvents.whereType<ModelCompleted>().single;
    expect(completed.response.message.text, '你好');
    expect(completed.response.usage.inputTokens, 10);
  });

  test('历史结构化回执保持 JSON 并移除不可用的正文和游标', () {
    final old = ToolResultMessage(
      toolCallId: 'r',
      toolName: 'read',
      text: jsonEncode({'id': 'r', 'body': '正文' * 7000, 'next': 7001}),
    );
    final result = foldHistoricalContextForRequest(
      [
        toolReply('r').message,
        old,
        textReply('a').message,
        textReply('b').message,
      ],
      const {},
      pruneToolResultChars: 8000,
    );
    final data = jsonDecode(result[1].text) as Map;
    expect(data['id'], 'r');
    expect(data['contentState'], 'evicted');
    expect(data.containsKey('next'), false);
    expect(old.text, contains('正文'));
  });

  test('历史超长工具输出视图裁剪保留 ID 与首尾，不改动原消息', () {
    final longText = '${'A' * 6000}${'B' * 6000}${'C' * 2000}';
    final oldTool = ToolResultMessage(
      id: 'tool-msg-1',
      toolCallId: 'call-1',
      toolName: 'read',
      text: longText,
    );
    final messages = <AgentMessage>[
      UserMessage(text: '1'),
      toolReply('call-1').message,
      oldTool,
      textReply('a1').message,
      UserMessage(text: '2'),
      textReply('a2').message,
      UserMessage(text: '3'),
      textReply('a3').message,
    ];
    final folded = foldHistoricalContextForRequest(
      messages,
      const {},
      pruneToolResultChars: 8000,
    );
    final pruned = folded[2] as ToolResultMessage;
    expect(pruned.id, 'tool-msg-1');
    expect(pruned.text.length, lessThan(longText.length));
    expect(pruned.text, contains('已裁剪中间'));
    expect(oldTool.text, longText);
  });
}
