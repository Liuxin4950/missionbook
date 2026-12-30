import 'dart:convert';
import 'dart:math' as math;

import '../content_block.dart';
import '../message.dart';
import '../model.dart';
import 'configuration.dart';

/// 返回本次请求实际生效的输出 token 上限。
///
/// 严格遵循模型配置或本次请求的显式覆盖值，不在开启思考时静默改大。
int effectiveOutputTokens(ModelProfile profile, ModelRequest request) =>
    request.maxOutputTokens ?? profile.maxOutputTokens;

int? _messagesThinkingBudget(ReasoningEffort effort, int outputLimit) {
  final desired = switch (effort) {
    ReasoningEffort.minimal => 1024,
    ReasoningEffort.low => 2048,
    ReasoningEffort.medium => 4096,
    ReasoningEffort.high => 8192,
    ReasoningEffort.xhigh || ReasoningEffort.max => 16384,
    ReasoningEffort.off => 0,
  };
  if (desired <= 0 || outputLimit <= 1024) return null;
  final ceiling = outputLimit - 1;
  final preferred = math.min(desired, outputLimit ~/ 2);
  return math.max(1024, math.min(preferred, ceiling));
}

/// 只在协议边界转换 JSON；循环和工具不依赖某家 API 的字段名。
Map<String, Object?> encodeModelRequest(
  ModelProfile profile,
  ModelRequest request, {
  required bool stream,
}) {
  validateConversation(request.messages);
  final requestedLimit = request.maxOutputTokens ?? profile.maxOutputTokens;
  final modelOutputLimit =
      profile.outputTokenLimit ?? profile.contextWindowTokens - 1;
  if (requestedLimit < 1 ||
      requestedLimit > modelOutputLimit ||
      requestedLimit >= profile.contextWindowTokens ||
      profile.provider == 'deepseek' &&
          profile.model == 'deepseek-flash' &&
          requestedLimit > DeepSeekFlash.outputTokenLimit) {
    throw const ModelException('invalid_request', '本次输出上限超出模型配置');
  }
  final outputLimit = effectiveOutputTokens(profile, request);
  final effort = request.reasoningEffort ?? profile.reasoningEffort;
  // 模型声明过档位时，本次档位必须在声明内，并按声明的拼写发送；
  // 不支持就在网络 I/O 之前失败，不做静默降级。空声明表示模型不思考，
  // 请求不携带推理参数。
  final declared = profile.reasoningEfforts;
  final String? spelling;
  if (declared == null) {
    spelling = effort == ReasoningEffort.off ? null : effort.name;
  } else if (declared.isEmpty) {
    spelling = null;
  } else if (declared.containsKey(effort)) {
    spelling = declared[effort];
  } else {
    throw const ModelException('unsupported_reasoning_effort', '当前模型不提供该思考档位');
  }
  final images = request.messages
      .expand((message) => message.content)
      .whereType<ImageBlock>()
      .toList();
  var knownImageBytes = 0;
  if (images.isNotEmpty && !profile.supportsImages) {
    throw const ModelException('unsupported_images', '当前模型配置不支持图片，请切换视觉模型');
  }
  for (final image in images) {
    if (image.fileId != null && image.provider != profile.provider) {
      throw const ModelException('foreign_file', '图片文件属于另一供应商，请重新上传原图');
    }
    if (profile.provider == 'deepseek' &&
        image.url.startsWith('http') &&
        image.url.length > 8192) {
      throw const ModelException(
        'image_url_too_long',
        '图片链接超过 8192 字符，请改用上传图片',
      );
    }
    if (profile.provider == 'deepseek') {
      final dimensionLimit = images.length >= 15 ? 4096 : 8192;
      if ((image.width ?? 0) > dimensionLimit ||
          (image.height ?? 0) > dimensionLimit) {
        throw ModelException(
          'image_dimensions',
          '本次图片任一边不能超过 $dimensionLimit 像素',
        );
      }
      var bytes = image.byteLength ?? 0;
      if (image.url.startsWith('data:')) {
        final encoded = image.url
            .substring(image.url.indexOf(',') + 1)
            .replaceAll(RegExp(r'\s'), '');
        bytes = (encoded.length * 3 / 4).floor();
        if (encoded.endsWith('==')) {
          bytes -= 2;
        } else if (encoded.endsWith('=')) {
          bytes--;
        }
      }
      final limit = image.fileId == null
          ? DeepSeekFlash.maxImageBytes
          : 64 * 1024 * 1024;
      if (bytes > limit) {
        throw ModelException(
          'image_too_large',
          '单张图片超过 ${limit ~/ (1024 * 1024)} MiB 上限',
        );
      }
      knownImageBytes += bytes;
    }
  }
  if (profile.provider == 'deepseek' &&
      images.length > DeepSeekFlash.maxImages) {
    throw const ModelException('too_many_images', 'DeepSeek 单次请求最多包含 600 张图片');
  }
  final imageBytesLimit = images.any((image) => image.fileId != null)
      ? 200 * 1024 * 1024
      : 64 * 1024 * 1024;
  if (profile.provider == 'deepseek' && knownImageBytes > imageBytesLimit) {
    throw const ModelException('images_too_large', '本次请求的图片总大小超过限额，请减少图片');
  }
  if (profile.protocol == ModelProtocol.messages) {
    final messages = <Map<String, Object?>>[];
    for (final message in request.messages) {
      final role = message is AssistantMessage ? 'assistant' : 'user';
      final content = _messagesContent(message, profile);
      // 切换模型后可能过滤掉整条思考块；原文保留，但协议不接受空内容消息。
      if (content.isEmpty) continue;
      if (messages.isNotEmpty && messages.last['role'] == role) {
        (messages.last['content']! as List<Map<String, Object?>>).addAll(
          content,
        );
      } else {
        messages.add({'role': role, 'content': content});
      }
    }
    final messagesThinkingBudget =
        profile.provider != 'deepseek' && spelling != null
        ? _messagesThinkingBudget(effort, outputLimit)
        : null;
    final enableThinking =
        spelling != null &&
        (profile.provider == 'deepseek' || messagesThinkingBudget != null);
    return {
      'model': profile.model,
      'max_tokens': outputLimit,
      'stream': stream,
      if (profile.provider == 'deepseek' || enableThinking)
        'thinking': {
          'type': enableThinking ? 'enabled' : 'disabled',
          'budget_tokens': ?messagesThinkingBudget,
        },
      if (profile.provider == 'deepseek' && enableThinking)
        'output_config': {'effort': spelling},
      if (profile.temperature != null) 'temperature': profile.temperature,
      if (request.systemPrompt.isNotEmpty) 'system': request.systemPrompt,
      'messages': messages,
      if (request.tools.isNotEmpty)
        'tools': request.tools
            .map(
              (tool) => {
                'name': tool.name,
                'description': tool.description,
                'input_schema': tool.inputSchema,
              },
            )
            .toList(),
    };
  }
  if (profile.protocol == ModelProtocol.responses) {
    return {
      'model': profile.model,
      'max_output_tokens': outputLimit,
      'stream': stream,
      if (request.systemPrompt.isNotEmpty) 'instructions': request.systemPrompt,
      'input': _responsesInput(request.messages),
      if (spelling != null)
        'reasoning': {'effort': spelling, 'summary': 'auto'},
      if (request.jsonOutput)
        'text': {
          'format': {'type': 'json_object'},
        },
      if (profile.temperature != null) 'temperature': profile.temperature,
      if (request.tools.isNotEmpty)
        'tools': [
          for (final tool in request.tools)
            {
              'type': 'function',
              'name': tool.name,
              'description': tool.description,
              'parameters': tool.inputSchema,
            },
        ],
    };
  }
  final chatMessages = <Map<String, Object?>>[];
  for (final message in request.messages) {
    final encoded = _chatMessage(message, profile, request.tools.isNotEmpty);
    if (message is AssistantMessage &&
        encoded['content'] == null &&
        !encoded.containsKey('tool_calls') &&
        !encoded.containsKey('reasoning_content')) {
      continue; // 无工具时思考不会回传，也不留下导致 400 的空 assistant 消息。
    }
    chatMessages.add(encoded);
  }
  // OpenAI 推理模型只认 max_completion_tokens，其余网关沿用 max_tokens。
  final outputLimitKey =
      profile.outputLimitField == OutputLimitField.maxCompletionTokens
      ? 'max_completion_tokens'
      : 'max_tokens';
  return {
    'model': profile.model,
    outputLimitKey: outputLimit,
    'stream': stream,
    if (request.jsonOutput) 'response_format': {'type': 'json_object'},
    if (stream) 'stream_options': {'include_usage': true},
    if (profile.provider == 'deepseek')
      'thinking': {'type': spelling == null ? 'disabled' : 'enabled'},
    'reasoning_effort': ?spelling,
    if (profile.temperature != null) 'temperature': profile.temperature,
    'messages': [
      if (request.systemPrompt.isNotEmpty)
        {'role': 'system', 'content': request.systemPrompt},
      ...chatMessages,
    ],
    if (request.tools.isNotEmpty)
      'tools': request.tools
          .map(
            (tool) => {
              'type': 'function',
              'function': {
                'name': tool.name,
                'description': tool.description,
                'parameters': tool.inputSchema,
              },
            },
          )
          .toList(),
  };
}

List<Map<String, Object?>> _messagesContent(
  AgentMessage message,
  ModelProfile profile,
) {
  if (message is ToolResultMessage) {
    return [
      {
        'type': 'tool_result',
        'tool_use_id': message.toolCallId,
        'content': [
          {'type': 'text', 'text': message.text},
        ],
        'is_error': message.isError,
      },
    ];
  }
  if (message is ContextMessage || message is ContextSummaryMessage) {
    return [
      {'type': 'text', 'text': contextMessageText(message)},
    ];
  }
  final blocks = <Map<String, Object?>>[];
  for (final block in message.content) {
    switch (block) {
      case TextBlock():
        blocks.add({'type': 'text', 'text': block.text});
      case ImageBlock():
        if (block.fileId != null) {
          blocks.add({
            'type': 'image',
            'source': {'type': 'file', 'file_id': block.fileId},
          });
        } else if (block.url.startsWith('data:')) {
          final comma = block.url.indexOf(',');
          final semicolon = block.url.indexOf(';');
          blocks.add({
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': block.url.substring(5, semicolon),
              'data': block.url.substring(comma + 1),
            },
          });
        } else {
          blocks.add({
            'type': 'image',
            'source': {'type': 'url', 'url': block.url},
          });
        }
      case ThinkingBlock():
        if (message is AssistantMessage &&
            message.provider == profile.provider &&
            message.model == profile.model) {
          blocks.add({
            'type': 'thinking',
            'thinking': block.text,
            if (block.signature != null) 'signature': block.signature,
          });
        }
      case ToolCallBlock():
        blocks.add({
          'type': 'tool_use',
          'id': block.id,
          'name': block.name,
          'input': block.input,
        });
    }
  }
  return blocks;
}

Map<String, Object?> _chatMessage(
  AgentMessage message,
  ModelProfile profile,
  bool hasTools,
) {
  switch (message) {
    case ToolResultMessage():
      return {
        'role': 'tool',
        'tool_call_id': message.toolCallId,
        'content': message.text,
      };
    case ContextMessage() || ContextSummaryMessage():
      return {'role': 'user', 'content': contextMessageText(message)};
    case UserMessage():
      if (message.content.every((block) => block is TextBlock)) {
        return {'role': 'user', 'content': message.text};
      }
      return {
        'role': 'user',
        'content': message.content
            .map(
              (block) => switch (block) {
                TextBlock() => <String, Object?>{
                  'type': 'text',
                  'text': block.text,
                },
                ImageBlock() =>
                  block.fileId != null
                      ? <String, Object?>{
                          'type': 'file',
                          'file_id': block.fileId,
                        }
                      : <String, Object?>{
                          'type': 'image_url',
                          'image_url': {
                            'url': block.url,
                            'detail': block.detail.name,
                          },
                        },
                _ => throw const FormatException('用户消息出现无效内容'),
              },
            )
            .toList(),
      };
    case AssistantMessage():
      final reasoning = message.content
          .whereType<ThinkingBlock>()
          .map((block) => block.text)
          .join();
      return {
        'role': 'assistant',
        'content': message.text.isEmpty ? null : message.text,
        if (reasoning.isNotEmpty &&
            hasTools &&
            message.provider == profile.provider &&
            message.model == profile.model)
          'reasoning_content': reasoning,
        if (message.toolCalls.isNotEmpty)
          'tool_calls': message.toolCalls
              .map(
                (call) => {
                  'id': call.id,
                  'type': 'function',
                  'function': {
                    'name': call.name,
                    'arguments': jsonEncode(call.input),
                  },
                },
              )
              .toList(),
      };
  }
}

List<Map<String, Object?>> _responsesInput(List<AgentMessage> messages) {
  final items = <Map<String, Object?>>[];
  for (final message in messages) {
    switch (message) {
      case ToolResultMessage():
        items.add({
          'type': 'function_call_output',
          'call_id': message.toolCallId,
          'output': message.text,
        });
      case ContextMessage() || ContextSummaryMessage():
        items.add({
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': contextMessageText(message)},
          ],
        });
      case UserMessage():
        items.add({
          'role': 'user',
          'content': [
            for (final block in message.content)
              switch (block) {
                TextBlock() => <String, Object?>{
                  'type': 'input_text',
                  'text': block.text,
                },
                ImageBlock() =>
                  block.fileId != null
                      ? <String, Object?>{
                          'type': 'input_image',
                          'file_id': block.fileId,
                        }
                      : <String, Object?>{
                          'type': 'input_image',
                          'image_url': block.url,
                          'detail': block.detail.name,
                        },
                _ => throw const FormatException('用户消息出现无效内容'),
              },
          ],
        });
      case AssistantMessage():
        final textBlocks = message.content
            .whereType<TextBlock>()
            .where((block) => block.text.isNotEmpty)
            .toList();
        if (textBlocks.isNotEmpty) {
          items.add({
            'role': 'assistant',
            'content': [
              for (final block in textBlocks)
                {'type': 'output_text', 'text': block.text},
            ],
          });
        }
        for (final call in message.toolCalls) {
          items.add({
            'type': 'function_call',
            'call_id': call.id,
            'name': call.name,
            'arguments': jsonEncode(call.input),
          });
        }
    }
  }
  return items;
}

String contextMessageText(AgentMessage message) {
  if (message is ContextMessage) {
    return '[背景资料；来源：${message.source}]\n${message.text}';
  }
  return '[较早对话的摘要；原始记录保留在会话日志中]\n${message.text}';
}

const invalidToolArguments = ModelException(
  'invalid_tool_arguments',
  '工具参数格式不完整，这批操作未执行。请重试或缩小任务范围。',
);

/// 只接收完整对象或其 JSON 表示。绝不补括号、猜测字段或执行半批参数。
Map<String, Object?> decodeToolArguments(Object? raw) {
  try {
    final value = raw is String ? jsonDecode(raw) : raw;
    if (value is Map<String, Object?>) return value;
  } on FormatException {
    // 不能把包含用户数据的 JSON 解析错误写入日志或纠错提示。
    throw invalidToolArguments;
  }
  throw invalidToolArguments;
}

ModelResponse decodeModelResponse(
  ModelProfile profile,
  Map<String, Object?> body,
) {
  final blocks = <ContentBlock>[];
  final ModelStopReason reason;
  final String model;
  if (profile.protocol == ModelProtocol.messages) {
    if (body['role'] != 'assistant' || body['type'] != 'message') {
      throw const FormatException('需要模型消息');
    }
    model = readString(body, 'model');
    reason = messagesStopReason(body['stop_reason']);
    final content = body['content'];
    if (content is! List<Object?>) throw const FormatException('缺少 content');
    for (final raw in content) {
      final block = readObject(raw);
      switch (block['type']) {
        case 'text':
          blocks.add(TextBlock(text: readString(block, 'text')));
        case 'thinking':
          final signature = block['signature'];
          if (signature != null && signature is! String) {
            throw const FormatException('无效 signature');
          }
          blocks.add(
            ThinkingBlock(
              text: readString(block, 'thinking'),
              signature: signature as String?,
            ),
          );
        case 'tool_use':
          if (reason == ModelStopReason.maxTokens) continue;
          blocks.add(
            ToolCallBlock(
              id: readString(block, 'id'),
              name: readString(block, 'name'),
              input: decodeToolArguments(block['input']),
            ),
          );
        default:
          throw const FormatException('未知模型内容块');
      }
    }
  } else if (profile.protocol == ModelProtocol.responses) {
    model = body['model'] is String ? body['model']! as String : profile.model;
    final output = body['output'];
    if (output is! List<Object?>) throw const FormatException('缺少 output');
    final status = body['status'];
    final incompleteDetails = body['incomplete_details'];
    final incompleteReason = incompleteDetails is Map<String, Object?>
        ? incompleteDetails['reason']
        : null;
    var refused = false;
    var hasToolCall = false;
    for (final rawItem in output) {
      final item = readObject(rawItem);
      switch (item['type']) {
        case 'message':
          final content = item['content'];
          if (content is! List<Object?>) continue;
          for (final rawPart in content) {
            final part = readObject(rawPart);
            switch (part['type']) {
              case 'output_text':
                blocks.add(TextBlock(text: readString(part, 'text')));
              case 'refusal':
                refused = true;
                final refusal = part['refusal'];
                if (refusal is String && refusal.isNotEmpty) {
                  blocks.add(TextBlock(text: refusal));
                }
            }
          }
        case 'reasoning':
          final summary = item['summary'];
          if (summary is List<Object?>) {
            for (final rawPart in summary) {
              final part = readObject(rawPart);
              if (part['type'] == 'summary_text') {
                final text = part['text'];
                if (text is String && text.isNotEmpty) {
                  blocks.add(ThinkingBlock(text: text));
                }
              }
            }
          } else {
            final content = item['content'];
            if (content is List<Object?>) {
              for (final rawPart in content) {
                final part = readObject(rawPart);
                if (part['type'] == 'reasoning_text') {
                  final text = part['text'];
                  if (text is String && text.isNotEmpty) {
                    blocks.add(ThinkingBlock(text: text));
                  }
                }
              }
            }
          }
        case 'function_call':
          final callId = item['call_id'] ?? item['id'];
          if (callId is! String || callId.isEmpty) {
            throw const FormatException('缺少 function_call 的 call_id');
          }
          final name = readString(item, 'name');
          if (status == 'incomplete' || refused) continue;
          blocks.add(
            ToolCallBlock(
              id: callId,
              name: name,
              input: decodeToolArguments(item['arguments']),
            ),
          );
          hasToolCall = true;
      }
    }
    if (refused || incompleteReason == 'content_filter') {
      reason = ModelStopReason.refused;
    } else if (status == 'incomplete' &&
        incompleteReason == 'max_output_tokens') {
      reason = ModelStopReason.maxTokens;
    } else if (status == 'incomplete' ||
        status != null && status != 'completed') {
      throw const ModelException('invalid_response', '模型响应未完成，未执行这批操作');
    } else if (hasToolCall) {
      reason = ModelStopReason.toolUse;
    } else {
      reason = ModelStopReason.completed;
    }
  } else {
    model = readString(body, 'model');
    final choices = body['choices'];
    if (choices is! List<Object?> || choices.length != 1) {
      throw const FormatException('需要一个模型选择');
    }
    final choice = readObject(choices.single);
    reason = chatStopReason(choice['finish_reason']);
    final message = readObject(choice['message']);
    if (message['role'] != 'assistant') {
      throw const FormatException('不是 assistant 消息');
    }
    final thinking = message['reasoning_content'];
    if (thinking is String && thinking.isNotEmpty) {
      blocks.add(ThinkingBlock(text: thinking));
    }
    final text = message['content'];
    if (text is String) {
      blocks.add(TextBlock(text: text));
    } else if (text != null) {
      throw const FormatException('无效模型文字');
    }
    final calls = message['tool_calls'];
    if (calls != null) {
      if (calls is! List<Object?>) throw const FormatException('无效工具调用列表');
      for (final rawCall in calls) {
        final call = readObject(rawCall);
        final function = readObject(call['function']);
        if (reason == ModelStopReason.maxTokens) continue;
        blocks.add(
          ToolCallBlock(
            id: readString(call, 'id'),
            name: readString(function, 'name'),
            input: decodeToolArguments(function['arguments']),
          ),
        );
      }
    }
  }
  return ModelResponse(
    message: AssistantMessage(
      content: blocks,
      provider: profile.provider,
      model: model,
    ),
    stopReason: reason,
    usage: decodeUsage(profile.protocol, body['usage']),
  );
}

ModelStopReason messagesStopReason(Object? value) => switch (value) {
  'end_turn' || 'stop_sequence' => ModelStopReason.completed,
  'tool_use' => ModelStopReason.toolUse,
  'max_tokens' => ModelStopReason.maxTokens,
  'refusal' => ModelStopReason.refused,
  _ => throw const FormatException('未知 Messages 结束原因'),
};

ModelStopReason chatStopReason(Object? value) => switch (value) {
  'stop' => ModelStopReason.completed,
  'tool_calls' => ModelStopReason.toolUse,
  'length' => ModelStopReason.maxTokens,
  'content_filter' => ModelStopReason.refused,
  _ => throw const FormatException('未知 Chat Completions 结束原因'),
};

TokenUsage decodeUsage(ModelProtocol protocol, Object? value) {
  if (value == null) return const TokenUsage();
  final json = readObject(value);
  int count(String key) {
    final number = json[key] ?? 0;
    if (number is int && number >= 0) return number;
    if (number is num && number.isFinite && number >= 0 && number == number.truncateToDouble()) {
      return number.toInt();
    }
    throw const FormatException('无效 token 使用量');
  }

  int? optionalCount(Object? raw, String name) {
    if (raw == null) return null;
    if (raw is int && raw >= 0) return raw;
    if (raw is num && raw.isFinite && raw >= 0 && raw == raw.truncateToDouble()) {
      return raw.toInt();
    }
    throw FormatException('无效$name token 使用量');
  }

  int reasoningFrom(Object? details, {String key = 'reasoning_tokens'}) {
    final raw = details is Map<String, Object?> ? details[key] : null;
    return optionalCount(raw, '推理') ?? 0;
  }

  if (protocol == ModelProtocol.responses) {
    final input = count('input_tokens');
    final inputDetails = json['input_tokens_details'];
    final cachedRaw = optionalCount(
      inputDetails is Map<String, Object?>
          ? inputDetails['cached_tokens']
          : null,
      '缓存命中',
    );
    final cached = math.min(cachedRaw ?? 0, input);
    final output = count('output_tokens');
    final outputDetails = json['output_tokens_details'];
    final reasoningRaw = optionalCount(
      outputDetails is Map<String, Object?>
          ? outputDetails['reasoning_tokens']
          : null,
      '推理',
    );
    final reasoning = reasoningRaw ?? 0;
    final totalOutput = math.max(output, reasoning);
    return TokenUsage(
      inputTokens: input,
      outputTokens: totalOutput,
      cachedInputTokens: cached,
      reasoningTokens: reasoning,
      cacheReported: cachedRaw != null,
      reasoningReported: reasoningRaw != null,
    );
  }
  if (protocol == ModelProtocol.messages) {
    final input = count('input_tokens');
    final cacheReadRaw = optionalCount(json['cache_read_input_tokens'], '缓存读取');
    final cacheWriteRaw = optionalCount(
      json['cache_creation_input_tokens'],
      '缓存写入',
    );
    final cacheRead = cacheReadRaw ?? 0;
    final cacheWrite = cacheWriteRaw ?? 0;
    final output = count('output_tokens');
    final outputDetails = json['output_tokens_details'];
    final reasoning = reasoningFrom(outputDetails);
    final totalOutput = math.max(output, reasoning);
    return TokenUsage(
      // Messages 把普通输入、缓存写入、缓存命中分别报告；三者才是完整输入。
      inputTokens: input + cacheRead + cacheWrite,
      outputTokens: totalOutput,
      cachedInputTokens: cacheRead,
      cacheWriteTokens: cacheWrite,
      reasoningTokens: reasoning,
      cacheReported: cacheReadRaw != null || cacheWriteRaw != null,
      reasoningReported:
          outputDetails is Map<String, Object?> &&
          outputDetails.containsKey('reasoning_tokens'),
    );
  }
  final prompt = count('prompt_tokens');
  final promptDetails = json['prompt_tokens_details'];
  final cachedRaw = optionalCount(
    json['prompt_cache_hit_tokens'] ??
        (promptDetails is Map<String, Object?>
            ? promptDetails['cached_tokens']
            : null),
    '缓存命中',
  );
  final cached = math.min(cachedRaw ?? 0, prompt);
  final output = count('completion_tokens');
  final completionDetails = json['completion_tokens_details'];
  final reasoningRaw = optionalCount(
    (completionDetails is Map<String, Object?>
            ? completionDetails['reasoning_tokens']
            : null) ??
        json['reasoning_tokens'],
    '推理',
  );
  final reasoning = reasoningRaw ?? 0;
  final totalOutput = math.max(output, reasoning);
  return TokenUsage(
    inputTokens: prompt,
    outputTokens: totalOutput,
    cachedInputTokens: cached,
    reasoningTokens: reasoning,
    cacheReported: cachedRaw != null,
    reasoningReported: reasoningRaw != null,
  );
}
