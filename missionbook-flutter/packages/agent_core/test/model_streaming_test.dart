import 'dart:async';
import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:agent_core/src/models/wire_codec.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/foundation_fixtures.dart';

void main() {
  test('Messages UTF-8 逐字节到达仍正确拼接文字、工具参数、思考签名及使用量', () async {
    final model = _httpModel(_messagesFrames(), bytewise: true);
    final events = await model.stream(_request(), CancellationToken()).toList();
    final response = (events.last as ModelCompleted).response;
    expect(
      events.whereType<ModelTextDelta>().map((delta) => delta.text).join(),
      '你好',
    );
    expect(response.message.text, '你好');
    expect(response.message.toolCalls.single.input, {'n': 1});
    expect(
      response.message.content.whereType<ThinkingBlock>().single.signature,
      'sig',
    );
    expect(response.usage.inputTokens, 12);
    expect(response.usage.outputTokens, 4);
    expect(response.stopReason, ModelStopReason.toolUse);
    model.close();
  });
  _extraFaultToleranceTests();

  test('Chat 流支持交错工具参数和 reasoning_content，必须等 [DONE]', () async {
    final frames = <String>[
      _chat({'role': 'assistant', 'reasoning_content': '先查询'}),
      _chat({
        'tool_calls': [
          {
            'index': 0,
            'id': 'a',
            'function': {'name': 'read', 'arguments': '{"n":'},
          },
        ],
      }),
      _chat({
        'tool_calls': [
          {
            'index': 1,
            'id': 'b',
            'function': {'name': 'read', 'arguments': '{"n":2}'},
          },
        ],
      }),
      _chat({
        'tool_calls': [
          {
            'index': 0,
            'function': {'arguments': '1}'},
          },
        ],
      }),
      _chat(<String, Object?>{}, finish: 'tool_calls'),
      'data: ${jsonEncode({
        'model': 'test-model',
        'choices': <Object?>[],
        'usage': {'prompt_tokens': 20, 'completion_tokens': 8},
      })}\n\n',
      'data: [DONE]\n\n',
    ];
    final model = _httpModel(
      frames.join(),
      protocol: ModelProtocol.chatCompletions,
      bytewise: true,
    );
    final events = await model.stream(_request(), CancellationToken()).toList();
    final response = (events.last as ModelCompleted).response;
    expect(response.message.toolCalls.map((call) => call.id), ['a', 'b']);
    expect(response.message.toolCalls.map((call) => call.input), [
      {'n': 1},
      {'n': 2},
    ]);
    expect(
      response.message.content.whereType<ThinkingBlock>().single.text,
      '先查询',
    );
    expect(response.usage.inputTokens, 20);
    model.close();
  });

  test('单个工具流允许空占位符、空结束帧，工具身份不能被替换', () async {
    final frames = [
      _chat({
        'tool_calls': [
          {
            'id': 't1',
            'function': {'name': 'read', 'arguments': '{"n":'},
          },
        ],
      }),
      _chat({
        'tool_calls': [
          {
            'id': '',
            'function': {'name': '', 'arguments': '1}'},
          },
        ],
      }),
      'data: {"choices":[{"index":0,"delta":null,"finish_reason":"tool_calls"}]}\n\n',
      'data: [DONE]\n\n',
    ];
    final model = _httpModel(
      frames.join(),
      protocol: ModelProtocol.chatCompletions,
    );
    addTearDown(model.close);
    final result = await model.complete(_request(), CancellationToken());
    final call = result.message.toolCalls.single;
    expect((call.id, call.name, call.input['n']), ('t1', 'read', 1));
  });

  test('并行分片没有明确索引时整批拒绝，不把参数拼到另一工具', () async {
    final frames = [
      _chat({
        'tool_calls': [
          for (final index in [0, 1])
            {
              'index': index,
              'id': 't$index',
              'function': {'name': 'read', 'arguments': '{"n":'},
            },
        ],
      }),
      _chat({
        'tool_calls': [
          {
            'function': {'arguments': '1}'},
          },
        ],
      }),
      _chat({}, finish: 'tool_calls'),
      'data: [DONE]\n\n',
    ];
    final model = _httpModel(
      frames.join(),
      protocol: ModelProtocol.chatCompletions,
    );
    addTearDown(model.close);
    await expectLater(
      model.complete(_request(), CancellationToken()),
      throwsA(
        isA<ModelException>().having((e) => e.code, 'code', 'invalid_response'),
      ),
    );
  });

  test('Responses 请求编码与 SSE 流式解码覆盖文字、思考、工具与用量', () async {
    final profile = ModelProfile(
      id: 'resp',
      provider: 'custom',
      model: 'gpt-5',
      endpoint: Uri.parse('https://example.invalid/v1/responses'),
      protocol: ModelProtocol.responses,
      credentialKey: 'TEST_KEY',
      contextWindowTokens: 128000,
      maxOutputTokens: 4096,
      reasoningEffort: ReasoningEffort.medium,
      reasoningEfforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.medium: 'medium',
      },
    );
    final encoded = encodeModelRequest(
      profile,
      ModelRequest(
        systemPrompt: 'sys',
        messages: [
          UserMessage.withContent(
            content: [
              TextBlock(text: '看图'),
              ImageBlock(url: 'data:image/png;base64,AAAA'),
            ],
          ),
          AssistantMessage(
            content: [
              TextBlock(text: '好的'),
              ToolCallBlock(id: 'c1', name: 'read', input: const {'n': 1}),
            ],
            provider: 'custom',
            model: 'gpt-5',
          ),
          ToolResultMessage(
            toolCallId: 'c1',
            toolName: 'read',
            text: 'ok',
            isError: false,
          ),
        ],
        tools: const [],
        jsonOutput: true,
      ),
      stream: true,
    );
    expect(encoded['instructions'], 'sys');
    expect(encoded['max_output_tokens'], 4096);
    expect(encoded['reasoning'], {'effort': 'medium', 'summary': 'auto'});
    expect(encoded['text'], {
      'format': {'type': 'json_object'},
    });
    expect(encoded['input'], isA<List<Object?>>());

    final sse = [
      'data: ${jsonEncode({'type': 'response.reasoning_summary_text.delta', 'output_index': 0, 'delta': '思考中'})}\n\n',
      'data: ${jsonEncode({'type': 'response.output_text.delta', 'output_index': 1, 'delta': '你好'})}\n\n',
      'data: ${jsonEncode({'type': 'response.output_item.added', 'output_index': 2, 'item': {'type': 'function_call', 'id': 'fc_1', 'call_id': 'call_1', 'name': 'read'}})}\n\n',
      'data: ${jsonEncode({'type': 'response.function_call_arguments.delta', 'output_index': 2, 'item_id': 'fc_1', 'delta': '{"n":1}'})}\n\n',
      'data: ${jsonEncode({
        'type': 'response.completed',
        'response': {
          'model': 'gpt-5',
          'status': 'completed',
          'output': [
            {
              'type': 'reasoning',
              'summary': [
                {'type': 'summary_text', 'text': '思考中'},
              ],
            },
            {
              'type': 'message',
              'content': [
                {'type': 'output_text', 'text': '你好'},
              ],
            },
            {
              'type': 'function_call',
              'call_id': 'call_1',
              'name': 'read',
              'arguments': '{"n":1}',
            },
          ],
          'usage': {
            'input_tokens': 30,
            'output_tokens': 12,
            'input_tokens_details': {'cached_tokens': 5},
            'output_tokens_details': {'reasoning_tokens': 4},
          },
        },
      })}\n\n',
    ].join();

    final model = _httpModel(
      sse,
      protocol: ModelProtocol.responses,
      bytewise: true,
    );
    final events = await model.stream(_request(), CancellationToken()).toList();
    expect(
      events.whereType<ModelThinkingDelta>().map((d) => d.text).join(),
      '思考中',
    );
    expect(
      events.whereType<ModelTextDelta>().map((d) => d.text).join(),
      '你好',
    );
    final response = (events.last as ModelCompleted).response;
    expect(response.message.text, '你好');
    expect(response.message.toolCalls.single.id, 'call_1');
    expect(response.message.toolCalls.single.input, {'n': 1});
    expect(response.usage.inputTokens, 30);
    expect(response.usage.cachedInputTokens, 5);
    expect(response.usage.reasoningTokens, 4);
    expect(response.stopReason, ModelStopReason.toolUse);
    model.close();
  });

  test('Responses 失败与截断响应按协议错误/原因返回', () async {
    final incompleteSse =
        'data: ${jsonEncode({
          'type': 'response.incomplete',
          'response': {
            'model': 'gpt-5',
            'status': 'incomplete',
            'incomplete_details': {'reason': 'max_output_tokens'},
            'output': [
              {
                'type': 'message',
                'content': [
                  {'type': 'output_text', 'text': '半句'},
                ],
              },
              {'type': 'function_call', 'call_id': 'complete-before-cutoff', 'name': 'read', 'arguments': '{}'},
              {'type': 'function_call', 'call_id': 'c1', 'name': 'read', 'arguments': '{"n":'},
            ],
          },
        })}\n\n';
    final model = _httpModel(incompleteSse, protocol: ModelProtocol.responses);
    final events = await model.stream(_request(), CancellationToken()).toList();
    final response = (events.last as ModelCompleted).response;
    expect(response.stopReason, ModelStopReason.maxTokens);
    expect(response.message.toolCalls, isEmpty);
    model.close();

    final failedSse =
        'data: ${jsonEncode({
          'type': 'response.failed',
          'response': {
            'error': {'code': 'context_length_exceeded', 'message': 'too long'},
          },
        })}\n\n';
    final failedModel = _httpModel(failedSse, protocol: ModelProtocol.responses);
    await expectLater(
      failedModel.stream(_request(), CancellationToken()).toList(),
      throwsA(
        isA<ModelException>().having((e) => e.code, 'code', 'context_overflow'),
      ),
    );
    failedModel.close();
  });

  final badStreams = <String, String>{
    '没有 message_stop': _messagesFrames().replaceFirst(
      _event('message_stop', {}),
      '',
    ),
    '重复内容编号': _messagesFrames().replaceFirst(
      _event('content_block_stop', {'index': 0}),
      _event('content_block_start', {
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      }),
    ),
    '块未结束': _messagesFrames().replaceFirst(
      _event('content_block_stop', {'index': 2}),
      '',
    ),
    '未知内容块': _messagesFrames().replaceFirst(
      '"type":"text","text":""',
      '"type":"unknown","text":""',
    ),
    '不完整工具参数': _messagesFrames().replaceFirst(
      '"partial_json":"1}"',
      '"partial_json":"1"',
    ),
    '末帧缺少空行': _messagesFrames().trimRight(),
  };
  for (final entry in badStreams.entries) {
    test('${entry.key}不交付完整响应或执行工具', () async {
      final model = _httpModel(entry.value);
      var executed = false;
      final loop = AgentLoop(
        model: model,
        systemPrompt: '',
        retry: RetryPolicy(maxRetries: 0),
        tools: [
          readTool((input, context) {
            executed = true;
            return const ToolOutput.success('不应执行');
          }),
        ],
        authorize: (tool, call, token) => const ToolDecision.allow(),
      );
      final result = await loop.run(input: '请求');
      expect(result.reason, AgentStopReason.failed);
      expect(result.messages.whereType<AssistantMessage>(), isEmpty);
      expect(executed, isFalse);
      await loop.close();
      model.close();
    });
  }

  test('Chat 即使有 finish_reason 也不能把缺少 [DONE] 的断流视为成功', () async {
    final model = _httpModel(
      _chat({'content': '半截'}, finish: 'stop'),
      protocol: ModelProtocol.chatCompletions,
    );
    await expectLater(
      model.complete(_request(), CancellationToken()),
      throwsA(
        isA<ModelException>().having(
          (error) => error.code,
          'code',
          'stream_interrupted',
        ),
      ),
    );
    model.close();
  });

  test('被 max_tokens 截断的工具参数不会执行', () async {
    final frames = _messagesFrames()
        .replaceFirst('"partial_json":"1}"', '"partial_json":"1"')
        .replaceFirst('"stop_reason":"tool_use"', '"stop_reason":"max_tokens"');
    final model = _httpModel(frames);
    final response = await model.complete(_request(), CancellationToken());
    expect(response.stopReason, ModelStopReason.maxTokens);
    expect(response.message.toolCalls, isEmpty);
    model.close();
  });

  test('流中断可有限重试，半截回答只留在失败尝试，不进入正式历史', () async {
    final model = _RetryStreamModel();
    final loop = AgentLoop(
      model: model,
      systemPrompt: '',
      tools: [],
      retry: RetryPolicy(
        maxRetries: 1,
        initialDelay: Duration.zero,
        maxDelay: Duration.zero,
      ),
      authorize: (tool, call, token) => const ToolDecision.allow(),
    );
    final events = <AgentEvent>[];
    final result = await loop.run(input: '你好', onEvent: events.add);
    expect(result.answer, '完整回答');
    expect(result.modelSteps, 1);
    expect(result.modelAttempts, 2);
    expect(result.messages.whereType<AssistantMessage>(), hasLength(1));
    expect(events.whereType<ModelAttemptFailed>().single.partialText, '半截');
    await loop.close();
  });

  test('退避等待可以立即取消，不继续重试', () async {
    final entered = Completer<void>();
    final loop = AgentLoop(
      model: CallbackModel(
        (request, token) =>
            throw const ModelException('rate_limit', '限流', retryable: true),
      ),
      systemPrompt: '',
      tools: [],
      retry: RetryPolicy(initialDelay: const Duration(seconds: 10)),
      authorize: (tool, call, token) => const ToolDecision.allow(),
    );
    final running = loop.run(
      input: '你好',
      onEvent: (event) {
        if (event is ModelAttemptFailed) entered.complete();
      },
    );
    await entered.future;
    loop.cancel();
    expect(
      (await running.timeout(const Duration(seconds: 1))).reason,
      AgentStopReason.cancelled,
    );
    await loop.close();
  });

  for (final cancel in [false, true]) {
    test('已收到文字的 HTTP 流${cancel ? '可以取消' : '受后续数据超时限制'}，半截文字不入历史', () async {
      final body = StreamController<List<int>>();
      body.add(utf8.encode(_chat({'content': '半截回答'})));
      final client = MockClient.streaming((request, outgoing) async {
        await outgoing.drain<void>();
        return http.StreamedResponse(body.stream, 200);
      });
      final profile = ModelProfile.fromJson({
        ...testProfile(
          'chat',
          protocol: ModelProtocol.chatCompletions,
        ).toJson(),
        'requestTimeoutMs': cancel ? 10000 : 40,
      });
      final model = HttpAgentModel(
        profile: profile,
        credentials: (_) => 'test-key',
        client: client,
      );
      final loop = AgentLoop(
        model: model,
        systemPrompt: '',
        tools: [],
        retry: RetryPolicy(maxRetries: 0),
        authorize: (tool, call, token) => const ToolDecision.allow(),
      );
      final events = <AgentEvent>[];
      try {
        final result = await loop
            .run(
              input: '回答',
              onEvent: (event) {
                events.add(event);
                if (cancel && event is ModelStreamUpdated) loop.cancel();
              },
            )
            .timeout(const Duration(seconds: 2));
        expect(
          result.reason,
          cancel ? AgentStopReason.cancelled : AgentStopReason.failed,
        );
        if (!cancel) expect(result.failure?.code, 'timeout');
        expect(result.messages.whereType<AssistantMessage>(), isEmpty);
        expect(
          events.whereType<ModelAttemptFailed>().single.partialText,
          '半截回答',
        );
      } finally {
        await loop.close();
        model.close();
        client.close();
        await body.close();
      }
    });
  }

  test('完整 Chat 请求使用 Bearer、工具说明和配对结果，回传思考内容', () async {
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer test-key');
      final json = jsonDecode(request.body) as Map<String, dynamic>;
      final messages = json['messages'] as List<dynamic>;
      expect((messages[1] as Map<String, dynamic>)['reasoning_content'], '先读取');
      expect(messages[2], {
        'role': 'tool',
        'tool_call_id': 'a',
        'content': '真实结果',
      });
      expect(json['tools'], hasLength(1));
      return http.Response(
        jsonEncode({
          'model': 'test-model',
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'role': 'assistant', 'content': '根据结果回答'},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final profile = testProfile(
      'chat',
      stream: false,
      protocol: ModelProtocol.chatCompletions,
    );
    final model = HttpAgentModel(
      profile: profile,
      credentials: (_) => 'test-key',
      client: client,
    );
    final request = ModelRequest(
      systemPrompt: '',
      tools: [
        readTool((input, context) => const ToolOutput.success('')).definition,
      ],
      messages: [
        UserMessage(text: '查询'),
        AssistantMessage(
          provider: 'test',
          model: 'test-model',
          content: [
            const ThinkingBlock(text: '先读取'),
            ToolCallBlock(id: 'a', name: 'read', input: {}),
          ],
        ),
        ToolResultMessage(toolCallId: 'a', toolName: 'read', text: '真实结果'),
      ],
    );
    expect(
      (await model.complete(request, CancellationToken())).message.text,
      '根据结果回答',
    );
    client.close();
  });

  test('多步与后续轮次保持追加式前缀，工具说明不重排', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final messages = body['messages'] as List<dynamic>;
      final hasToolResult = messages.any(
        (message) => (message as Map<String, dynamic>)['role'] == 'tool',
      );
      final payload = hasToolResult
          ? {
              'model': 'test-model',
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {
                    'role': 'assistant',
                    'content': 'azure-falcon-42',
                  },
                },
              ],
              'usage': {
                'prompt_tokens': 150,
                'completion_tokens': 8,
                'prompt_cache_hit_tokens': 120,
              },
            }
          : {
              'model': 'test-model',
              'choices': [
                {
                  'finish_reason': 'tool_calls',
                  'message': {
                    'role': 'assistant',
                    'content': null,
                    'tool_calls': [
                      {
                        'id': 'lookup-1',
                        'type': 'function',
                        'function': {
                          'name': 'lookup',
                          'arguments': '{"key":"deploy-color"}',
                        },
                      },
                    ],
                  },
                },
              ],
              'usage': {
                'prompt_tokens': 100,
                'completion_tokens': 10,
                'prompt_cache_hit_tokens': 0,
              },
            };
      return http.Response(
        jsonEncode(payload),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    final model = HttpAgentModel(
      profile: testProfile(
        'chat',
        stream: false,
        protocol: ModelProtocol.chatCompletions,
      ),
      credentials: (_) => 'test-key',
      client: client,
    );
    final lookup = AgentTool(
      definition: ToolDefinition(
        name: 'lookup',
        description: 'Look up a value.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'key': {'type': 'string'},
          },
          'required': ['key'],
          'additionalProperties': false,
        },
      ),
      execute: (input, context) => ToolOutput.success('azure-falcon-42'),
    );
    final loop = AgentLoop(
      model: model,
      systemPrompt:
          'You are a cache test assistant. Follow the instructions exactly and use the lookup tool.',
      tools: [lookup],
      retry: RetryPolicy(maxRetries: 0),
      authorize: (tool, call, token) => const ToolDecision.allow(),
    );
    addTearDown(loop.close);
    final first = await loop.run(input: 'Use lookup with key deploy-color.');
    expect(first.reason, AgentStopReason.completed);
    final second = await loop.run(
      input: 'Repeat the value.',
      history: first.messages,
      contextHistory: first.contextMessages,
    );
    expect(second.reason, AgentStopReason.completed);
    expect(requests, hasLength(3));
    final bodies = [
      for (final request in requests)
        jsonDecode(request.body) as Map<String, dynamic>,
    ];
    final messages = [
      for (final body in bodies) body['messages'] as List<dynamic>,
    ];
    expect(messages[1].take(messages[0].length).toList(), equals(messages[0]));
    expect(messages[2].take(messages[1].length).toList(), equals(messages[1]));
    expect(bodies[1]['tools'], equals(bodies[0]['tools']));
    expect(bodies[2]['tools'], equals(bodies[0]['tools']));
  });

  test('无需凭据的模型不发鉴权头，也不需要宿主提供 Key', () async {
    Map<String, String>? headers;
    final body = _chat({'content': 'ok'}, finish: 'stop');
    final client = MockClient.streaming((request, incoming) async {
      headers = request.headers;
      await incoming.drain<void>();
      return http.StreamedResponse(
        Stream.value(utf8.encode('${body}data: [DONE]\n\n')),
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    addTearDown(client.close);
    final model = HttpAgentModel(
      profile: ModelProfile(
        id: 'local',
        provider: 'local',
        model: 'local-model',
        endpoint: Uri.parse('http://localhost:11434/v1/chat/completions'),
        protocol: ModelProtocol.chatCompletions,
        credentialKey: 'MISSIONBOOK_PROVIDER_LOCAL_KEY',
        requiresCredential: false,
      ),
      credentials: (_) => throw StateError('无 Key 模式不应读取旧凭据'),
      client: client,
    );
    final events = await model.stream(_request(), CancellationToken()).toList();
    expect((events.last as ModelCompleted).response.message.text, 'ok');
    expect(headers!.containsKey('authorization'), isFalse);
    expect(headers!.containsKey('x-api-key'), isFalse);
    model.close();
  });

  test('需要凭据的模型缺少 Key 时明确失败，不发出请求', () async {
    var called = false;
    final client = MockClient.streaming((request, incoming) async {
      called = true;
      await incoming.drain<void>();
      return http.StreamedResponse(const Stream.empty(), 200);
    });
    addTearDown(client.close);
    final model = HttpAgentModel(
      profile: testProfile('stream'),
      credentials: (_) => null,
      client: client,
    );
    await expectLater(
      model.stream(_request(), CancellationToken()).toList(),
      throwsA(
        isA<ModelException>().having(
          (error) => error.code,
          'code',
          'missing_credentials',
        ),
      ),
    );
    expect(called, isFalse);
    model.close();
  });
}

HttpAgentModel _httpModel(
  String data, {
  ModelProtocol protocol = ModelProtocol.messages,
  bool bytewise = false,
}) {
  final bytes = utf8.encode(data);
  final client = MockClient.streaming((request, body) async {
    await body.drain<void>();
    return http.StreamedResponse(
      bytewise
          ? Stream.fromIterable(bytes.map((byte) => [byte]))
          : Stream.value(bytes),
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  });
  addTearDown(client.close);
  return HttpAgentModel(
    profile: testProfile('stream', protocol: protocol),
    credentials: (_) => 'test-key',
    client: client,
  );
}

ModelRequest _request() => ModelRequest(
  systemPrompt: '',
  messages: [UserMessage(text: '你好')],
  tools: [],
);
String _event(String type, Map<String, Object?> fields) =>
    'event: $type\ndata: ${jsonEncode({'type': type, ...fields})}\n\n';
String _messagesFrames() => [
  ': heartbeat\n\n',
  _event('message_start', {
    'message': {
      'type': 'message',
      'role': 'assistant',
      'model': 'test-model',
      'usage': {'input_tokens': 12},
    },
  }),
  _event('content_block_start', {
    'index': 0,
    'content_block': {'type': 'thinking', 'thinking': ''},
  }),
  _event('content_block_delta', {
    'index': 0,
    'delta': {'type': 'thinking_delta', 'thinking': '思考'},
  }),
  _event('content_block_delta', {
    'index': 0,
    'delta': {'type': 'signature_delta', 'signature': 'sig'},
  }),
  _event('content_block_stop', {'index': 0}),
  _event('content_block_start', {
    'index': 1,
    'content_block': {'type': 'text', 'text': ''},
  }),
  _event('content_block_delta', {
    'index': 1,
    'delta': {'type': 'text_delta', 'text': '你好'},
  }),
  _event('content_block_stop', {'index': 1}),
  _event('content_block_start', {
    'index': 2,
    'content_block': {
      'type': 'tool_use',
      'id': 'a',
      'name': 'read',
      'input': <String, Object?>{},
    },
  }),
  _event('content_block_delta', {
    'index': 2,
    'delta': {'type': 'input_json_delta', 'partial_json': '{"n":'},
  }),
  _event('content_block_delta', {
    'index': 2,
    'delta': {'type': 'input_json_delta', 'partial_json': '1}'},
  }),
  _event('content_block_stop', {'index': 2}),
  _event('message_delta', {
    'delta': {'stop_reason': 'tool_use'},
    'usage': {'output_tokens': 4},
  }),
  _event('message_stop', {}),
].join();

String _chat(Map<String, Object?> delta, {String? finish}) =>
    'data: ${jsonEncode({
      'model': 'test-model',
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': finish},
      ],
    })}\n\n';

final class _RetryStreamModel implements StreamingAgentModel {
  int attempts = 0;
  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken token,
  ) => throw StateError('应消费流式接口');
  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    if (++attempts == 1) {
      yield const ModelTextDelta(0, '半截');
      throw const ModelException('stream_interrupted', '中断', retryable: true);
    }
    yield const ModelTextDelta(0, '完整回答');
    yield ModelCompleted(textReply('完整回答'));
  }
}

void _extraFaultToleranceTests() {
  test('流式读取中遭遇底层异常转换为可重试 transport_error', () async {
    final controller = StreamController<List<int>>();
    final client = MockClient.streaming((request, bodyStream) async {
      controller.add(utf8.encode('data: {"choices":[{"index":0,"delta":{"content":"hi"}}]}\n\n'));
      controller.addError(StateError('tcp reset'));
      unawaited(controller.close());
      return http.StreamedResponse(controller.stream, 200);
    });
    final model = HttpAgentModel(
      profile: testProfile('main', protocol: ModelProtocol.chatCompletions),
      credentials: (_) => 'k',
      client: client,
    );
    await expectLater(
      model.stream(_request(), CancellationToken()).toList(),
      throwsA(
        isA<ModelException>()
            .having((e) => e.code, 'code', 'transport_error')
            .having((e) => e.retryable, 'retryable', isTrue),
      ),
    );
    model.close();
  });

  test('SSE 结构类型异常转换为 invalid_response', () async {
    final model = _httpModel(
      'data: {"choices":"not-a-list"}\n\n',
      protocol: ModelProtocol.chatCompletions,
    );
    await expectLater(
      model.stream(_request(), CancellationToken()).toList(),
      throwsA(
        isA<ModelException>().having((e) => e.code, 'code', 'invalid_response'),
      ),
    );
    model.close();
  });

  test('AgentLoop runtime_error 附带脱敏异常类型与摘要', () async {
    final loop = AgentLoop(
      model: CallbackModel(
        (_, _) => throw StateError(
          'bad state at https://secret.example/x Bearer abc123',
        ),
      ),
      systemPrompt: 'sys',
      tools: const [],
      authorize: (_, _, _) => const ToolDecision.allow(),
    );
    final result = await loop.run(input: 'hi');
    expect(result.failure?.code, 'runtime_error');
    expect(result.failure?.message, contains('StateError'));
    expect(result.failure?.message, isNot(contains('secret.example')));
    expect(result.failure?.message, isNot(contains('abc123')));
    await loop.close();
  });
}
