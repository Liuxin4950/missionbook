import 'dart:async';

import '../agent_event.dart';
import '../agent_result.dart';
import '../cancellation.dart';
import '../model.dart';
import 'configuration.dart';

typedef AgentEventSink = FutureOr<void> Function(AgentEvent event);

/// 执行一次逻辑模型请求，可有限重试；每次尝试都有独立的增量与结束状态。
final class ModelRequestRunner {
  ModelRequestRunner({required this.model, required this.retry});
  final AgentModel model;
  final RetryPolicy retry;

  Future<ModelResponse> run(
    ModelRequest request,
    CancellationToken token, {
    int step = 0,
    AgentEventSink? onEvent,
  }) async {
    Future<void> publish(AgentEvent event) async {
      await onEvent?.call(event);
    }

    // 一次模型请求允许有限重试；这里重试模型通信，不重新执行工具。
    for (var attempt = 1; ; attempt++) {
      token.throwIfCancelled();
      final partialText = StringBuffer();
      await publish(ModelAttemptStarted(step, attempt, request));
      TokenUsage? observedUsage;
      var completed = false;
      try {
        if (model is! StreamingAgentModel) {
          final response = await token.wait(model.complete(request, token));
          observedUsage = response.usage;
          completed = true;
          return response;
        }
        final streaming = model as StreamingAgentModel;
        // 增量交给事件监听者，完整响应交还 AgentLoop；下一站是 http_agent_model.dart。
        final iterator = StreamIterator(streaming.stream(request, token));
        ModelResponse? response;
        try {
          while (await token.wait(iterator.moveNext())) {
            final update = iterator.current;
            if (response != null) {
              throw const ModelException('invalid_response', '模型在完整结束后继续输出');
            }
            if (update is ModelCompleted) {
              response = update.response;
              observedUsage = response.usage;
              completed = true;
            } else if (update is ModelUsageSnapshot) {
              observedUsage = update.usage;
            } else {
              if (update is ModelTextDelta) partialText.write(update.text);
              await publish(
                ModelStreamUpdated(
                  step,
                  attempt,
                  update,
                  purpose: request.purpose,
                ),
              );
            }
          }
        } finally {
          unawaited(
            iterator.cancel().catchError((Object error) {
              // 取消清理由模型适配器负责；尝试本身已有明确终止状态。
            }),
          );
        }
        if (response == null) {
          throw const ModelException(
            'stream_interrupted',
            '模型没有返回完整结束事件',
            retryable: true,
          );
        }
        return response;
      } on AgentCancelled {
        await publish(
          ModelAttemptFailed(
            step,
            attempt,
            const AgentFailure('cancelled', '模型请求已取消'),
            willRetry: false,
            partialText: partialText.toString(),
            delay: Duration.zero,
            purpose: request.purpose,
          ),
        );
        rethrow;
      } catch (failure) {
        // 部分适配器在建流或迭代期间抛出原生异常。只归类模型边界的已知失败。
        final error = switch (failure) {
          ModelException value => value,
          TimeoutException() => const ModelException(
            'timeout',
            '等待模型响应超时',
            retryable: true,
          ),
          FormatException() => const ModelException(
            'invalid_response',
            '模型返回内容格式无效',
          ),
          _ => null,
        };
        if (error == null) rethrow;
        final willRetry = error.retryable && attempt <= retry.maxRetries;
        var delay = Duration.zero;
        if (willRetry) {
          delay = retry.delayFor(attempt);
          if (error.retryAfter != null && error.retryAfter! > delay) {
            delay = error.retryAfter!;
          }
          // maxDelay 只限制本地指数退避；服务端要求的等待时间必须保留。
        }
        await publish(
          ModelAttemptFailed(
            step,
            attempt,
            AgentFailure(error.code, error.message, cause: error),
            willRetry: willRetry,
            partialText: partialText.toString(),
            delay: delay,
            purpose: request.purpose,
          ),
        );
        if (!willRetry) throw error;
        await token.delay(delay);
      } finally {
        await publish(
          ModelUsageReported(
            step,
            attempt,
            observedUsage ?? const TokenUsage(),
            request.purpose,
            complete: completed,
          ),
        );
      }
    }
  }
}
