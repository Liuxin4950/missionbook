import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_queue.dart';

void main() {
  test('AgentLoop 在工具批次结束后与收尾前注入中途引导消息，并重置重复计数', () async {
    final pendingSteer = <UserMessage>[];
    var step = 0;
    final seenUserTexts = <List<String>>[];
    final loop = AgentLoop(
      model: _CallbackModel((request, token) {
        seenUserTexts.add(
          request.messages.whereType<UserMessage>().map((m) => m.text).toList(),
        );
        step++;
        if (step == 1) {
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'test-model',
              content: [
                ToolCallBlock(id: 'c1', name: 'noop', input: const {}),
              ],
            ),
            stopReason: ModelStopReason.toolUse,
          );
        }
        if (step == 2) {
          // 在第二轮模型准备收尾时再到达一条引导消息。
          pendingSteer.add(UserMessage(text: '收尾前补充要求'));
          return ModelResponse(
            message: AssistantMessage(
              provider: 'test',
              model: 'test-model',
              content: const [TextBlock(text: '第一阶段完成')],
            ),
            stopReason: ModelStopReason.completed,
          );
        }
        return ModelResponse(
          message: AssistantMessage(
            provider: 'test',
            model: 'test-model',
            content: const [TextBlock(text: '已吸收全部引导并完成')],
          ),
          stopReason: ModelStopReason.completed,
        );
      }),
      systemPrompt: '系统提示',
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'noop',
            description: '测试工具',
            inputSchema: const {'type': 'object'},
          ),
          readOnly: true,
          execute: (input, context) {
            pendingSteer.add(UserMessage(text: '后面章节增加幽默情节'));
            return const ToolOutput.success('ok');
          },
        ),
      ],
      authorize: (def, call, token) => const ToolDecision.allow(),
    );
    addTearDown(loop.close);

    final result = await loop.run(
      input: '开始续写小说',
      takeSteering: () {
        final copy = List<UserMessage>.of(pendingSteer);
        pendingSteer.clear();
        return copy;
      },
    );
    expect(result.reason, AgentStopReason.completed);
    expect(result.answer, '已吸收全部引导并完成');
    expect(result.modelSteps, 3);
    expect(seenUserTexts[0], ['开始续写小说']);
    expect(seenUserTexts[1], ['开始续写小说', '后面章节增加幽默情节']);
    expect(seenUserTexts[2], ['开始续写小说', '后面章节增加幽默情节', '收尾前补充要求']);
  });

  test('PlanningMessageQueue 支持编辑、排序、切换时机、转引导与 Goal 期间优先策略', () {
    final queue = PlanningMessageQueue();
    final a = queue.enqueue(
      sessionKey: 's1',
      text: '写完后制作 EPUB',
      timing: PlanningQueueTiming.afterGoal,
    );
    final b = queue.enqueue(
      sessionKey: 's1',
      text: '顺便检查人物名字',
      timing: PlanningQueueTiming.afterGoal,
    );
    expect(queue.pendingCountFor('s1'), 2);

    expect(queue.edit('s1', a.id, '写完十章后制作 EPUB'), isTrue);
    expect(queue.queuedFor('s1').first.text, '写完十章后制作 EPUB');

    expect(queue.reorder('s1', 0, 1), isTrue);
    expect(queue.queuedFor('s1').map((e) => e.id).toList(), [b.id, a.id]);

    // Goal 进行中，两条均为 afterGoal 时不抢跑。
    expect(queue.popNextReady('s1', goalActive: true), isNull);

    // 将其中一条改为 afterTurn，Goal 进行中也会在本轮结束后优先执行。
    expect(queue.toggleTiming('s1', b.id), isTrue);
    final ready = queue.popNextReady('s1', goalActive: true);
    expect(ready?.id, b.id);

    // 将剩余项转为引导。
    final promoted = queue.promoteToSteer('s1', a.id);
    expect(promoted?.id, a.id);
    expect(queue.queuedFor('s1'), isEmpty);
    expect(queue.steeringFor('s1'), hasLength(1));
    expect(queue.claimSteering('s1').single.text, '写完十章后制作 EPUB');
    expect(queue.pendingCountFor('s1'), 0);
  });
}

final class _CallbackModel implements AgentModel {
  _CallbackModel(this._fn);
  final FutureOr<ModelResponse> Function(ModelRequest, CancellationToken) _fn;

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) async => _fn(request, cancellation);
}
