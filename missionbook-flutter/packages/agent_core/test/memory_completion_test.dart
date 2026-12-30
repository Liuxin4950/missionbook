import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:test/test.dart';

import 'support/foundation_fixtures.dart';

void main() {
  test('事实版本相同保留回答，版本变化后清理派生答案与摘要并可重开导入', () async {
    final requests = <ModelRequest>[];
    final runtime = testRuntime(
      configuration: testConfiguration(
        context: ContextPolicy(keepRecentMessages: 2, headroomTokens: 64),
      ),
      main: (request, _) {
        requests.add(request);
        return textReply('旧偏好赤杉6814');
      },
      summary: (_, _) => textReply('旧偏好赤杉6814'),
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession(id: 'revision');
    await session.replaceContext(
      source: 'memory',
      text: '赤杉6814',
      sourceRevision: '0',
    );
    await session.send('请按已知个人信息回答');
    await session.replaceContext(
      source: 'memory',
      text: '本轮另一个话题，但事实未变',
      sourceRevision: '0',
    );
    expect(
      session.contextMessages.map((m) => m.text).join(),
      contains('赤杉6814'),
    );
    await session.send('背景${'资料。' * 1000}');
    await session.send('继续');
    expect(await session.compact(), isNotNull);
    await session.replaceContext(
      source: 'memory',
      text: '新的偏好',
      sourceRevision: '1',
    );
    expect(
      session.contextMessages.map((m) => m.text).join(),
      isNot(contains('赤杉6814')),
    );
    expect(session.transcript.map((m) => m.text).join(), contains('赤杉6814'));
    await session.close();
    final reopened = await runtime.openSession('revision');
    final imported = await runtime.importSession(
      await reopened.export(),
      id: 'imported-revision',
    );
    expect(
      imported.contextMessages.map((m) => m.text).join(),
      isNot(contains('赤杉6814')),
    );
    expect(
      imported.contextMessages.whereType<ContextMessage>().last.sourceRevision,
      '1',
    );
  });

  for (final name in [
    'getMemory',
    'saveMemory',
    'manageMemory',
    'getOperation',
  ]) {
    test('$name 的旧调用参数、结果和回答一起失效', () async {
      var called = false;
      final runtime = testRuntime(
        tools: [
          AgentTool(
            definition: ToolDefinition(
              name: name,
              description: '记忆验收',
              inputSchema: {'type': 'object'},
            ),
            execute: (_, _) => const ToolOutput.success('旧偏好赤杉6814'),
          ),
        ],
        main: (_, _) {
          if (!called) {
            called = true;
            return toolReply(
              'old-call',
              name: name,
              input: {'content': '赤杉6814'},
            );
          }
          return textReply('根据旧结果赤杉6814作答');
        },
      );
      addTearDown(runtime.close);
      final session = await runtime.createSession();
      await session.send('仅执行已授权的验收操作');
      await session.invalidateToolResults(toolNames: {name});
      final visible = session.contextMessages;
      expect(visible.map((m) => m.text).join(), isNot(contains('赤杉6814')));
      expect(
        visible
            .whereType<AssistantMessage>()
            .expand((m) => m.toolCalls)
            .single
            .input,
        isEmpty,
      );
      expect(
        session.transcript
            .whereType<AssistantMessage>()
            .expand((m) => m.toolCalls)
            .single
            .input['content'],
        '赤杉6814',
      );
      await session.close();
    });
  }

  test('未知写入核对的通知按原工具失效，原回执仍可恢复', () async {
    final runtime = testRuntime(
      main: (_, _) => toolReply(
        'unknown-save',
        name: 'saveMemory',
        input: {'content': '赤杉6814'},
      ),
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'saveMemory',
            description: '写入验收',
            inputSchema: {'type': 'object'},
          ),
          execute: (_, _) => throw StateError('模拟提交后连接中断'),
        ),
      ],
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    await session.send('执行验收操作');
    expect(session.needsOutcomeResolution, isTrue);
    await session.resolveToolOutcome(
      'unknown-save',
      const ToolOutput.success('赤杉6814已保存'),
      source: 'recovery',
    );
    await session.invalidateToolResults(toolNames: {'saveMemory'});
    expect(
      session.contextMessages.map((m) => m.text).join(),
      isNot(contains('赤杉6814')),
    );
    expect(session.resolvedOutcomes['unknown-save']!.text, contains('赤杉6814'));
    await session.close();
  });

  test('超长成功和失败输出有 UTF-8 硬上限，保持状态、编号和合法 Unicode', () {
    for (final output in [
      ToolOutput.success(
        jsonEncode({
          'status': 'updated',
          'id': 'stable-id',
          'resultId': 'receipt',
          'content': '中😀\n"' * 30000,
        }),
      ),
      ToolOutput.failure('conflict', '中😀\n"' * 30000),
    ]) {
      final bounded = output.bounded();
      expect(
        utf8.encode(bounded.text).length,
        lessThanOrEqualTo(ToolOutput.maxTextBytes),
      );
      expect(bounded.isError, output.isError);
      expect(bounded.errorCode, output.errorCode);
      final value = jsonDecode(bounded.text) as Map;
      expect(value['truncated'], isTrue);
      expect(value['preview'], isNot(contains('\uFFFD')));
      if (!output.isError) {
        expect(value['status'], 'updated');
        expect(value['id'], 'stable-id');
        expect(value['resultId'], 'receipt');
      }
    }
  });

  test('写工具返回超长结果后只执行一次并持久化为成功', () async {
    var writes = 0;
    final runtime = testRuntime(
      main: (request, _) => request.messages.last is ToolResultMessage
          ? textReply('已确认成功')
          : toolReply('one-write', name: 'save'),
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'save',
            description: '长回执',
            inputSchema: {'type': 'object'},
          ),
          execute: (_, _) {
            writes++;
            return ToolOutput.success(
              jsonEncode({
                'status': 'updated',
                'id': 'one',
                'data': '长' * 40000,
              }),
            );
          },
        ),
      ],
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    expect((await session.send('执行一次写入')).reason, AgentStopReason.completed);
    expect(writes, 1);
    expect(session.needsOutcomeResolution, isFalse);
    final result = session.transcript.whereType<ToolResultMessage>().single;
    expect(result.isError, isFalse);
    expect(
      utf8.encode(result.text).length,
      lessThanOrEqualTo(ToolOutput.maxTextBytes),
    );
    await session.close();
  });

  test('参数校验错误不被失效规则覆写，且保留原调用参数', () async {
    var step = 0;
    final runtime = testRuntime(
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'mission',
            description: '统一任务',
            inputSchema: {
              'type': 'object',
              'properties': {
                'method': {
                  'type': 'string',
                  'enum': ['get', 'post'],
                },
                'scope': {'type': 'string'},
              },
              'required': ['method'],
              'additionalProperties': false,
            },
          ),
          execute: (_, _) => const ToolOutput.success('正常任务列表'),
        ),
      ],
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply('bad-call', name: 'mission', input: {});
        }
        return textReply('请补充 method 参数');
      },
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    await session.send('查一下任务');
    await session.invalidateToolResults(toolNames: const {'mission'});
    final result = session.contextMessages
        .whereType<ToolResultMessage>()
        .single;
    expect(result.errorCode, 'invalid_arguments');
    expect(result.text, contains('缺少必填参数 method（可选值：get、post）'));
    expect(result.text, isNot(contains('旧查询结果已失效')));
    expect(
      session.contextMessages.whereType<AssistantMessage>().last.text,
      '请补充 method 参数',
    );
    await session.close();
  });

  test('scope 规则仅失效匹配的调用，不影响同工具其他 scope', () async {
    var step = 0;
    final runtime = testRuntime(
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'mission',
            description: '统一任务',
            inputSchema: {'type': 'object'},
          ),
          readOnly: true,
          execute: (input, _) => ToolOutput.success(
            input['scope'] == 'operation' ? '回执SECRET' : '日程KEEP',
          ),
        ),
      ],
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply(
            'op-call',
            name: 'mission',
            input: {'method': 'get', 'scope': 'operation'},
          );
        }
        if (step == 2) return textReply('回执SECRET');
        if (step == 3) {
          return toolReply(
            'sched-call',
            name: 'mission',
            input: {'method': 'get', 'scope': 'schedule'},
          );
        }
        return textReply('日程KEEP');
      },
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    await session.send('查回执');
    await session.send('查日程');
    await session.invalidateToolResults(toolNames: const {'mission:operation'});
    final joined = session.contextMessages.map((m) => m.text).join('\n');
    expect(joined, isNot(contains('回执SECRET')));
    expect(joined, contains('日程KEEP'));
    expect(
      session.contextMessages
          .whereType<ToolResultMessage>()
          .firstWhere((m) => m.toolCallId == 'op-call')
          .text,
      contains('旧查询结果已失效'),
    );
    await session.close();
  });

  test('persist=false 仅失效当前已有结果，replace=true 可收窄旧刷新集合', () async {
    var step = 0;
    final runtime = testRuntime(
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'skill',
            description: '技能',
            inputSchema: {'type': 'object'},
          ),
          readOnly: true,
          execute: (_, _) => ToolOutput.success('技能内容$step'),
        ),
      ],
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply('s1', name: 'skill', input: {'name': 'planning'});
        }
        if (step == 2) return textReply('已读技能1');
        if (step == 3) {
          return toolReply('s2', name: 'skill', input: {'name': 'tasks'});
        }
        if (step == 4) return textReply('已读技能2');
        return textReply('下一轮');
      },
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    // 模拟旧会话曾持久注册了宽泛的 skill 规则。
    await session.invalidateToolResults(toolNames: const {'skill'});
    // 使用 replace=true 收窄为仅 memory。
    await session.invalidateToolResults(
      toolNames: const {'memory'},
      replace: true,
    );
    await session.send('读技能1');
    // 一次性失效旧 skill 结果（persist=false）。
    await session.invalidateToolResults(
      toolNames: const {'skill'},
      persist: false,
    );
    expect(
      session.contextMessages
          .whereType<ToolResultMessage>()
          .singleWhere((m) => m.toolCallId == 's1')
          .text,
      contains('旧查询结果已失效'),
    );
    // 后续轮次新读到的 skill 不应在下次 send 时再次被失效。
    await session.send('读技能2');
    await session.send('继续聊');
    final s2Result = session.contextMessages
        .whereType<ToolResultMessage>()
        .singleWhere((m) => m.toolCallId == 's2');
    expect(s2Result.text, isNot(contains('旧查询结果已失效')));
    expect(s2Result.text, contains('技能内容'));
    await session.close();
  });

  test('read 规则仅失效只读查询，写回执标为 write_archived 而非 stale', () async {
    var step = 0;
    final runtime = testRuntime(
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'note',
            description: '笔记',
            inputSchema: {'type': 'object'},
          ),
          readOnlyWhen: (input) => input['method'] == 'get',
          execute: (input, _) => input['method'] == 'get'
              ? const ToolOutput.success('旧查询内容')
              : const ToolOutput.success('{"saved":true}'),
        ),
      ],
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply('w1', name: 'note', input: {'method': 'post'});
        }
        if (step == 2) {
          return toolReply('r1', name: 'note', input: {'method': 'get'});
        }
        return textReply('完成');
      },
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    await session.send('写入并读取');
    await session.invalidateToolResults(
      toolNames: const {'note:read'},
      persist: false,
    );
    final readResult = session.contextMessages
        .whereType<ToolResultMessage>()
        .singleWhere((m) => m.toolCallId == 'r1');
    final writeResultAfterReadRule = session.contextMessages
        .whereType<ToolResultMessage>()
        .singleWhere((m) => m.toolCallId == 'w1');
    expect(jsonDecode(readResult.text)['status'], 'stale');
    expect(jsonDecode(writeResultAfterReadRule.text)['saved'], isTrue);

    await session.invalidateToolResults(
      toolNames: const {'note'},
      persist: false,
    );
    final writeArchived = session.contextMessages
        .whereType<ToolResultMessage>()
        .singleWhere((m) => m.toolCallId == 'w1');
    final decoded = jsonDecode(writeArchived.text) as Map<String, Object?>;
    expect(decoded['status'], 'write_archived');
    expect(decoded['writeOutcome'], 'success');
    await session.close();
  });

  test('context revision 变化会清除旧正文但保留无关工具调用参数', () async {
    var step = 0;
    final runtime = testRuntime(
      tools: [
        AgentTool(
          definition: ToolDefinition(
            name: 'goal',
            description: '目标',
            inputSchema: {'type': 'object'},
          ),
          execute: (_, _) => const ToolOutput.success('{"ok":true}'),
        ),
      ],
      main: (_, _) {
        step++;
        if (step == 1) {
          return toolReply('g1', name: 'goal', input: {'title': '保留参数'});
        }
        return textReply('提到旧偏好赤杉999');
      },
    );
    addTearDown(runtime.close);
    final session = await runtime.createSession();
    await session.replaceContext(
      source: 'memory',
      text: '赤杉999',
      sourceRevision: 'v1',
    );
    await session.send('执行');
    await session.replaceContext(
      source: 'memory',
      text: '新偏好',
      sourceRevision: 'v2',
    );
    final joined = session.contextMessages.map((m) => m.text).join();
    expect(joined, isNot(contains('赤杉999')));
    final call = session.contextMessages
        .whereType<AssistantMessage>()
        .expand((m) => m.toolCalls)
        .singleWhere((c) => c.id == 'g1');
    expect(call.input['title'], '保留参数');
    // 同一条历史消息先被正文失效，再被工具失效，后续版本变更不能恢复旧参数。
    await session.invalidateToolResults(
      toolNames: const {'goal'},
      persist: false,
    );
    await session.replaceContext(
      source: 'memory',
      text: '更新',
      sourceRevision: 'v3',
    );
    expect(
      session.contextMessages
          .whereType<AssistantMessage>()
          .expand((m) => m.toolCalls)
          .singleWhere((c) => c.id == 'g1')
          .input,
      isEmpty,
    );
    await session.close();
  });
}
