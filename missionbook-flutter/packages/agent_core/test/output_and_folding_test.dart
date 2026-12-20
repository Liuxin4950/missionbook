import 'package:agent_core/agent_core.dart';
import 'package:agent_core/src/models/wire_codec.dart';
import 'package:test/test.dart';

class _RecordingModel implements AgentModel {
  _RecordingModel(this.respond);

  final ModelResponse Function(ModelRequest request) respond;
  final requests = <ModelRequest>[];

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) async {
    requests.add(request);
    return respond(request);
  }
}

void main() {
  test('ToolOutput.bounded 支持自定义 maxBytes 且默认保持 16 KiB', () {
    final large = 'x' * (40 * 1024);
    final defaultBounded = ToolOutput.success(large).bounded();
    expect(defaultBounded.text.length, lessThanOrEqualTo(ToolOutput.maxTextBytes));
    expect(defaultBounded.text, contains('"truncated":true'));

    final customBounded = ToolOutput.success(large).bounded(maxBytes: 256 * 1024);
    expect(customBounded.text, large);

    final withKeys = ToolOutput.success(
      '{"fileId":"doc-42","missionId":"m-1","body":"${'a' * (20 * 1024)}"}',
    ).bounded(preservedKeys: const ['fileId', 'missionId']);
    expect(withKeys.text, contains('"fileId":"doc-42"'));
    expect(withKeys.text, contains('"missionId":"m-1"'));
  });

  test('effectiveOutputTokens 严格遵循模型配置且 Messages budget 不超过输出上限一半', () {
    final messagesProfile = ModelProfile(
      id: 'claude-like',
      provider: 'custom',
      model: 'custom-sonnet',
      endpoint: Uri.parse('https://example.invalid/v1/messages'),
      protocol: ModelProtocol.messages,
      credentialKey: 'TEST_KEY',
      contextWindowTokens: 200000,
      maxOutputTokens: 4096,
      reasoningEffort: ReasoningEffort.high,
      reasoningEfforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.low: 'low',
        ReasoningEffort.high: 'high',
        ReasoningEffort.max: 'max',
      },
    );

    final offReq = ModelRequest(
      systemPrompt: '',
      messages: [UserMessage(text: 'hi')],
      tools: const [],
      reasoningEffort: ReasoningEffort.off,
    );
    expect(effectiveOutputTokens(messagesProfile, offReq), 4096);

    final summaryReq = ModelRequest(
      systemPrompt: '',
      messages: [UserMessage(text: 'hi')],
      tools: const [],
      purpose: ModelRequestPurpose.summary,
    );
    expect(effectiveOutputTokens(messagesProfile, summaryReq), 4096);

    final highReq = ModelRequest(
      systemPrompt: '',
      messages: [UserMessage(text: '写一篇长文')],
      tools: const [],
      reasoningEffort: ReasoningEffort.high,
    );
    final encoded = encodeModelRequest(messagesProfile, highReq, stream: false);
    expect(encoded['max_tokens'], 4096);
    final thinking = encoded['thinking']! as Map<String, Object?>;
    expect(thinking['budget_tokens'], lessThanOrEqualTo(4096 ~/ 2));

    final largeProfile = ModelProfile(
      id: 'claude-large',
      provider: 'custom',
      model: 'custom-sonnet',
      endpoint: Uri.parse('https://example.invalid/v1/messages'),
      protocol: ModelProtocol.messages,
      credentialKey: 'TEST_KEY',
      contextWindowTokens: 1000000,
      maxOutputTokens: 128000,
      reasoningEffort: ReasoningEffort.high,
      reasoningEfforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.low: 'low',
        ReasoningEffort.high: 'high',
        ReasoningEffort.max: 'max',
      },
    );
    final encodedLarge = encodeModelRequest(largeProfile, highReq, stream: false);
    expect(encodedLarge['max_tokens'], 128000);
    final thinkingLarge = encodedLarge['thinking']! as Map<String, Object?>;
    expect(thinkingLarge['budget_tokens'], 8192);
  });

  test('AgentLoop 对历史已落盘的大段写文件参数进行折叠，保留最近 2 轮和原始记录', () async {
    final chapter = '第一章内容，${'细节描写非常丰富。' * 260}';
    var step = 0;
    final model = _RecordingModel((request) {
      step++;
      if (step <= 3) {
        return ModelResponse(
          message: AssistantMessage(
            content: [
              ToolCallBlock(
                id: 'call-$step',
                name: 'library',
                input: {
                  'method': 'update',
                  'scope': 'append',
                  'fileId': 'novel-1',
                  'content': '第$step章：$chapter',
                },
              ),
            ],
            provider: 'test',
            model: 'test',
          ),
          stopReason: ModelStopReason.toolUse,
        );
      }
      return ModelResponse(
        message: AssistantMessage(
          content: [TextBlock(text: '三章已完成')],
          provider: 'test',
          model: 'test',
        ),
        stopReason: ModelStopReason.completed,
      );
    });

    final libraryTool = AgentTool(
      definition: ToolDefinition(
        name: 'library',
        description: 'library',
        inputSchema: {
          'type': 'object',
          'properties': {
            'method': {'type': 'string'},
            'scope': {'type': 'string'},
            'fileId': {'type': 'string'},
            'content': {'type': 'string'},
          },
          'required': ['method'],
        },
      ),
      foldableInputKeys: const {'content'},
      foldRecoveryHint: '如需回看全文请用 library(method="get", scope="read") 读取',
      execute: (_, _) => ToolOutput.success('{"ok":true,"fileId":"novel-1"}'),
    );

    final loop = AgentLoop(
      model: model,
      systemPrompt: 'sys',
      tools: [libraryTool],
      authorize: (_, _, _) => const ToolDecision.allow(),
      maxSteps: 6,
    );
    final result = await loop.run(input: '写三章小说');
    await loop.close();

    expect(result.reason, AgentStopReason.completed);
    // 第 4 次请求发给模型时，已有 3 条历史 AssistantMessage：
    // 第 1 章（index 0）已成功落盘且早于最近 2 条，应被折叠；第 2、3 章保留原文。
    final finalReqAssistants = model.requests.last.messages
        .whereType<AssistantMessage>()
        .toList();
    expect(finalReqAssistants, hasLength(3));
    expect(
      finalReqAssistants[0].toolCalls.single.input['content'] as String,
      contains('已落盘正文已折叠'),
    );
    expect(
      finalReqAssistants[1].toolCalls.single.input['content'] as String,
      isNot(contains('已落盘正文已折叠')),
    );
    expect(
      finalReqAssistants[2].toolCalls.single.input['content'] as String,
      isNot(contains('已落盘正文已折叠')),
    );
    // 持久化的 result.messages 仍完整保留第 1 章原文。
    final persistedFirst = result.messages
        .whereType<AssistantMessage>()
        .first
        .toolCalls
        .single
        .input['content'] as String;
    expect(persistedFirst, contains('第1章：'));
    expect(persistedFirst, isNot(contains('已落盘正文已折叠')));
  });

  test('configureGeneration 只改思考档位时不冻结 outputTokens，且支持显式清除与过期回退', () async {
    ModelProfile makeProfile({
      required int maxOutputTokens,
      int? outputTokenLimit,
    }) => ModelProfile(
      id: 'main',
      provider: 'custom',
      model: 'custom-model',
      endpoint: Uri.parse('https://example.invalid/v1/chat/completions'),
      protocol: ModelProtocol.chatCompletions,
      credentialKey: 'TEST_KEY',
      contextWindowTokens: 1000000,
      maxOutputTokens: maxOutputTokens,
      outputTokenLimit: outputTokenLimit,
      reasoningEffort: ReasoningEffort.off,
      reasoningEfforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.low: 'low',
        ReasoningEffort.high: 'high',
      },
    );

    final store = MemorySessionStore();
    final initialRuntime = AgentRuntime(
      configuration: AgentConfiguration(
        profiles: [makeProfile(maxOutputTokens: 4096)],
        defaultModelProfile: 'main',
      ),
      store: store,
      credentials: (_) => 'test-key',
      tools: const [],
      authorize: (_, _, _) => const ToolDecision.allow(),
      modelOverrides: {'main': _RecordingModel((_) => ModelResponse(
        message: AssistantMessage(
          content: [TextBlock(text: 'ok')],
          provider: 'test',
          model: 'test',
        ),
        stopReason: ModelStopReason.completed,
      ))},
    );
    final session = await initialRuntime.createSession();
    // 仅切换思考档位，不应把当时的 4096 写死进会话状态。
    await session.configureGeneration(thinking: ReasoningEffort.high);
    expect(session.outputTokens, 4096);
    await initialRuntime.close();

    // 重新以 128000 打开同一会话，应立即跟随新的模型配置。
    final upgradedRuntime = AgentRuntime(
      configuration: AgentConfiguration(
        profiles: [makeProfile(maxOutputTokens: 128000)],
        defaultModelProfile: 'main',
      ),
      store: store,
      credentials: (_) => 'test-key',
      tools: const [],
      authorize: (_, _, _) => const ToolDecision.allow(),
      modelOverrides: {'main': _RecordingModel((_) => ModelResponse(
        message: AssistantMessage(
          content: [TextBlock(text: 'ok')],
          provider: 'test',
          model: 'test',
        ),
        stopReason: ModelStopReason.completed,
      ))},
    );
    final reopened = await upgradedRuntime.openSession(session.id);
    expect(reopened.outputTokens, 128000);

    // 显式锁定后再用 clearMaxOutputTokens 解除锁定，恢复跟随模型配置。
    await reopened.configureGeneration(maxOutputTokens: 8192);
    expect(reopened.outputTokens, 8192);
    await reopened.configureGeneration(clearMaxOutputTokens: true);
    expect(reopened.outputTokens, 128000);

    // 遗留的锁定值超过新模型的 outputTokenLimit 时，安全回退到模型默认值。
    await reopened.configureGeneration(maxOutputTokens: 65536);
    await upgradedRuntime.close();

    final cappedRuntime = AgentRuntime(
      configuration: AgentConfiguration(
        profiles: [makeProfile(maxOutputTokens: 16384, outputTokenLimit: 32768)],
        defaultModelProfile: 'main',
      ),
      store: store,
      credentials: (_) => 'test-key',
      tools: const [],
      authorize: (_, _, _) => const ToolDecision.allow(),
      modelOverrides: {'main': _RecordingModel((_) => ModelResponse(
        message: AssistantMessage(
          content: [TextBlock(text: 'ok')],
          provider: 'test',
          model: 'test',
        ),
        stopReason: ModelStopReason.completed,
      ))},
    );
    final capped = await cappedRuntime.openSession(session.id);
    expect(capped.outputTokens, 16384);
    await cappedRuntime.close();
  });
}
