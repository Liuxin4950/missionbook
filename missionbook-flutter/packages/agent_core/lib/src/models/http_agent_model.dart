import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../cancellation.dart';
import '../model.dart';
import 'configuration.dart';
import 'sse_reader.dart';
import 'stream_decoder.dart';
import 'wire_codec.dart';

typedef CredentialResolver = FutureOr<String?> Function(String credentialKey);

/// 按配置执行 HTTP 请求；协议转换、增量组装与循环控制各自分开。
class HttpAgentModel implements StreamingAgentModel {
  HttpAgentModel({
    required this.profile,
    required CredentialResolver credentials,
    http.Client? client,
  }) : _credentials = credentials,
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  final ModelProfile profile;
  final CredentialResolver _credentials;
  final http.Client _client;
  final bool _ownsClient;
  bool _closed = false;

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) async {
    await for (final event in stream(request, cancellation)) {
      if (event is ModelCompleted) return event.response;
    }
    throw const ModelException(
      'stream_interrupted',
      '模型未交付完整响应',
      retryable: true,
    );
  }

  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    if (_closed) throw StateError('模型客户端已关闭');
    cancellation.throwIfCancelled();
    final Map<String, Object?> body;
    try {
      // 把循环传来的通用请求转换成当前服务协议需要的 JSON 内容。
      body = encodeModelRequest(
        profile,
        request,
        stream: profile.streamResponses,
      );
    } on FormatException catch (error) {
      throw ModelException('invalid_history', error.message);
    }
    try {
      // _requestBytes 根据配置读取 Key、发送 HTTP 请求并接收服务返回的数据。
      final bytes = _requestBytes(body, cancellation);
      if (!profile.streamResponses) {
        final text = await cancellation.wait(utf8.decoder.bind(bytes).join());
        yield ModelCompleted(
          decodeModelResponse(profile, readObject(jsonDecode(text))),
        );
        return;
      }
      // 拆出流式事件，再按所选协议还原文字、工具调用和完整响应。
      final frames = readServerSentEvents(bytes);
      final decoded = switch (profile.protocol) {
        ModelProtocol.messages => decodeMessagesStream(profile, frames),
        ModelProtocol.responses => decodeResponsesStream(profile, frames),
        ModelProtocol.chatCompletions => decodeChatStream(profile, frames),
      };
      // await for 让协议错误进入下面的 catch；yield* 会直接把流错误转发给订阅者。
      await for (final event in decoded) {
        yield event;
      }
    } on AgentCancelled {
      rethrow;
    } on ModelException {
      rethrow;
    } on http.RequestAbortedException {
      cancellation.throwIfCancelled();
      throw const ModelException('timeout', '模型请求已中止', retryable: true);
    } on http.ClientException {
      throw const ModelException(
        'transport_error',
        '无法连接模型服务，请检查网络',
        retryable: true,
      );
    } on FormatException {
      throw const ModelException(
        'invalid_response',
        '模型响应格式异常，本次响应中的操作未执行。请重试或检查模型协议设置。',
      );
    } on ArgumentError {
      throw const ModelException('invalid_response', '模型返回了无效内容或工具参数');
    } on TypeError {
      throw const ModelException(
        'invalid_response',
        '模型返回内容结构异常，本次响应中的操作未执行。请重试或检查模型协议设置。',
      );
    }
  }

  Stream<List<int>> _requestBytes(
    Map<String, Object?> body,
    CancellationToken token,
  ) async* {
    final abort = Completer<void>();
    final expired = Completer<void>();
    final deadline = Timer(profile.totalRequestTimeout, () {
      expired.complete();
      if (!abort.isCompleted) abort.complete();
    });
    StreamIterator<List<int>>? iterator;
    try {
      // 宿主提供读取函数；配置保存凭据标识，不保存 Key。
      final key = profile.requiresCredential
          ? (await _wait(
                  Future.sync(() => _credentials(profile.credentialKey)),
                  token,
                  abort,
                  expired,
                ))?.trim() ??
                ''
          : '';
      token.throwIfCancelled();
      if (profile.requiresCredential && key.isEmpty) {
        throw ModelException(
          'missing_credentials',
          '请配置凭据 ${profile.credentialKey}',
        );
      }
      final outgoing =
          http.AbortableRequest(
              'POST',
              profile.endpoint,
              abortTrigger: Future.any<void>([
                abort.future,
                token.whenCancelled,
              ]),
            )
            ..followRedirects = false
            ..headers.addAll({
              'content-type': 'application/json',
              'accept': profile.streamResponses
                  ? 'text/event-stream'
                  : 'application/json',
              if (profile.protocol == ModelProtocol.messages) ...{
                if (key.isNotEmpty) 'x-api-key': key,
                'anthropic-version': '2023-06-01',
              } else if (key.isNotEmpty)
                'authorization': 'Bearer $key',
            })
            ..bodyBytes = utf8.encode(jsonEncode(body));
      if (profile.provider == 'deepseek' &&
          outgoing.bodyBytes.length > DeepSeekFlash.maxRequestBytes) {
        throw const ModelException(
          'request_too_large',
          '请求超过 DeepSeek 的 48 MiB 限额，请减少图片或使用文件引用',
        );
      }
      final hasFileImages = _usesFileImages(body);
      if (profile.protocol == ModelProtocol.messages && hasFileImages) {
        outgoing.headers['anthropic-beta'] = 'files-api-2025-04-14';
      }
      Future<T> transport<T>(Future<T> Function() run) async {
        try {
          return await _wait(run(), token, abort, expired);
        } on AgentCancelled {
          rethrow;
        } on ModelException {
          rethrow;
        } on http.ClientException {
          rethrow;
        } catch (_) {
          throw const ModelException(
            'transport_error',
            '模型连接中断，请检查网络或重试',
            retryable: true,
          );
        }
      }

      final response = await transport(() => _client.send(outgoing));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final errorBody = await transport(() => response.stream.bytesToString());
        throw _httpFailure(response.statusCode, response.headers, errorBody);
      }
      iterator = StreamIterator(response.stream);
      while (await transport(iterator.moveNext)) {
        yield iterator.current;
      }
    } finally {
      deadline.cancel();
      if (!abort.isCompleted) abort.complete();
      // 已发中止信号；不让不配合关闭的替身客户端拖住取消结果。
      final pendingIterator = iterator;
      if (pendingIterator != null) {
        unawaited(
          pendingIterator.cancel().catchError((Object error) {
            // 取消后的流异常已由本次请求的终止状态处理。
          }),
        );
      }
    }
  }

  Future<T> _wait<T>(
    Future<T> pending,
    CancellationToken token,
    Completer<void> abort,
    Completer<void> expired,
  ) {
    return Future.any<T>([
      token.wait(pending),
      expired.future.then<T>(
        (_) => throw const ModelException(
          'request_timeout',
          '模型请求已达到总时长上限',
          retryable: true,
        ),
      ),
    ]).timeout(
      profile.requestTimeout,
      onTimeout: () {
        if (!abort.isCompleted) abort.complete();
        throw const ModelException(
          'timeout',
          '等待模型响应超时，请稍后重试',
          retryable: true,
        );
      },
    );
  }

  ModelException _httpFailure(
    int status,
    Map<String, String> headers,
    String body,
  ) {
    try {
      final json = readObject(jsonDecode(body));
      if (json['error'] is Map<String, Object?>) {
        final structured = streamError(json['error']);
        if (structured.code == 'context_overflow') return structured;
      } else if ((status == 400 || status == 413) &&
          isContextOverflowSignal(
            kind: json['code'] ?? json['type'],
            message: json['message'] is String ? json['message']! as String : '',
          )) {
        return const ModelException('context_overflow', '模型报告上下文超出限制');
      }
    } on FormatException {
      if ((status == 400 || status == 413) &&
          isContextOverflowSignal(message: body)) {
        return const ModelException('context_overflow', '模型报告上下文超出限制');
      }
      // 网关可能返回 HTML；HTTP 状态仍然有效，不显示原始响应或凭据。
    }
    Duration? retryAfter;
    final retryHeader = headers['retry-after'];
    final retrySeconds = int.tryParse(retryHeader ?? '');
    if (retrySeconds != null && retrySeconds >= 0) {
      retryAfter = Duration(seconds: retrySeconds);
    } else if (retryHeader != null) {
      try {
        final remaining = parseHttpDate(
          retryHeader,
        ).difference(DateTime.now().toUtc());
        if (remaining > Duration.zero) retryAfter = remaining;
      } on FormatException {
        /* 非法头部采用本地退避。 */
      }
    }
    if (status == 401 || status == 403) {
      return ModelException('http_error', '模型凭据无效或无访问权限', statusCode: status);
    }
    if (status == 402) {
      return ModelException('http_error', '模型服务账户余额不足', statusCode: status);
    }
    if (status == 429) {
      return ModelException(
        'rate_limit',
        '模型请求过于频繁',
        statusCode: status,
        retryable: true,
        retryAfter: retryAfter,
      );
    }
    return ModelException(
      'http_error',
      '模型请求失败（HTTP $status）',
      statusCode: status,
      retryable: status == 408 || status >= 500,
      retryAfter: retryAfter,
    );
  }

  /// 注入的客户端属于调用者；只释放本对象创建的连接池。
  void close() {
    _closed = true;
    if (_ownsClient) _client.close();
  }
}

bool _usesFileImages(Map<String, Object?> body) {
  for (final key in const ['messages', 'input']) {
    final messages = body[key];
    if (messages is! List<Object?>) continue;
    for (final message in messages) {
      if (message is! Map<String, Object?>) continue;
      if (message['type'] == 'input_image' && message['file_id'] is String) {
        return true;
      }
      if (message['content'] is! List<Object?>) {
        continue;
      }
      for (final block in message['content'] as List<Object?>) {
        if (block is! Map<String, Object?>) continue;
        if (block['type'] == 'file') return true;
        if (block['type'] == 'input_image' && block['file_id'] is String) {
          return true;
        }
        final source = block['source'];
        if (source is Map<String, Object?> && source['type'] == 'file') {
          return true;
        }
      }
    }
  }
  return false;
}
