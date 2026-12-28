import 'package:agent_core/agent_core.dart';
import 'package:test/test.dart';

import 'support/foundation_fixtures.dart';

void main() {
  test('AgentLoop 在自动压缩返回 null 时清理已报告 token 计数，避免死循环重试', () async {
    var compactCalls = 0;
    var modelCalls = 0;
    final profile = testProfile('main', window: 2000);
    final policy = ContextPolicy(
      headroomTokens: 64,
      summaryMaxTokens: 128,
      keepRecentMessages: 1,
    );
    final compactor = ContextCompactor(
      policy: policy,
      conversationProfile: profile,
      summaryProfile: testProfile('summary'),
      summaryModel: CallbackModel((_, _) {
        compactCalls++;
        return textReply('摘要');
      }),
    );

    final loop = AgentLoop(
      model: CallbackModel((request, _) {
        modelCalls++;
        if (modelCalls == 1) {
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'main',
              content: [
                ToolCallBlock(id: 'c1', name: 'noop', input: const {}),
              ],
            ),
            stopReason: ModelStopReason.toolUse,
            usage: const TokenUsage(inputTokens: 1950, outputTokens: 10),
          );
        }
        return textReply('done');
      }),
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'noop',
            description: 'noop',
            inputSchema: {'type': 'object'},
          ),
          readOnly: true,
          execute: (_, _) => ToolOutput.success('ok'),
        ),
      ],
      authorize: (_, _, _) => const ToolDecision.allow(),
      compactor: compactor,
      systemPrompt: 'sys',
      maxSteps: 4,
    );

    final result = await loop.run(
      input: 'hi',
      history: const [],
    );

    expect(result.reason, AgentStopReason.completed);
    expect(modelCalls, 2);
    // 短历史无法压缩时 compactor 返回 null，Loop 清理 reported token 计数后不再死循环触发。
    expect(compactCalls, lessThanOrEqualTo(1));
  });

  test('AgentSession.compact() 在压缩前先执行 foldHistoricalContextForRequest', () async {
    final seenSummaryRequests = <String>[];
    final bigPayload = 'X' * 5000;
    final store = MemorySessionStore();
    var step = 0;
    final runtime = testRuntime(
      store: store,
      configuration: testConfiguration(
        window: 2000,
        context: ContextPolicy(
          headroomTokens: 64,
          summaryMaxTokens: 128,
          keepRecentMessages: 1,
        ),
      ),
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply('w1', name: 'writer', input: {'content': bigPayload});
        }
        return textReply('已完成。');
      },
      summary: (request, _) {
        seenSummaryRequests.add(
          request.messages.map((m) => m.toString()).join('\n'),
        );
        return textReply('历史已完成折叠并压缩。');
      },
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'writer',
            description: 'write big text',
            inputSchema: {'type': 'object'},
          ),
          foldableInputKeys: const {'content'},
          foldRecoveryHint: '已落盘',
          execute: (_, _) => ToolOutput.success('saved'),
        ),
      ],
    );

    final session = await runtime.createSession(title: 'compact-fold');
    await session.send('第一轮写作任务');
    await session.send('请继续第二轮');
    await session.send('最新一条指令');

    final compacted = await session.compact();
    expect(compacted, isNotNull);
    expect(seenSummaryRequests, isNotEmpty);
    expect(
      seenSummaryRequests.first.contains(bigPayload),
      isFalse,
      reason: 'compact() 应在摘要前折叠大段历史工具写入参数',
    );
  });
}
