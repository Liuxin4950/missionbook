import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' as dsh;

/// 统一驱动一次 DSH 会话轮次（供 `PlanningDevelopment` 与 `PlanningExecutionOrchestrator` 共用）：
/// - 处理快照回放（含超时保护，防止重连或断流挂死）；
/// - 完整处理 `onDone` / `onError`（同时结束 `snapshotReady` 与 `completed`）；
/// - 透传助手阶段性输出预览、审批与提问事件。
final class DshTurnRunner {
  const DshTurnRunner._();

  static Future<String> run({
    required dsh.DshClient host,
    required String sessionId,
    required String requestId,
    required CancellationToken token,
    required Future<String> Function()? buildAndSubmitPrompt,
    void Function(String previewText)? onAssistantText,
    void Function(dsh.ApprovalRequest request)? onApprovalRequested,
    void Function(dsh.UserQuestionRequest request)? onQuestionRequested,
    Duration snapshotTimeout = const Duration(seconds: 3),
    String incompleteMessage = '开发会话未返回完整产物，请检查开发模型后重试。',
    String disconnectedMessage = '开发连接断开，可重试同一处理任务。',
  }) async {
    final completed = Completer<String>();
    // 在发起 RPC 前挂载忽略处理器，防止流早于 await 返回时触发未捕获异常。
    completed.future.ignore();
    final snapshotReady = Completer<void>();
    var seenPrompt = false;
    var lastReply = '';
    var cursor = -1;

    void finishSnapshot() {
      if (!snapshotReady.isCompleted) snapshotReady.complete();
    }

    void fail(Object error, [StackTrace? stack]) {
      finishSnapshot();
      if (!completed.isCompleted) {
        completed.completeError(error, stack);
      }
    }

    void consume(dsh.SessionLogEvent event) {
      if (event.seq <= cursor || completed.isCompleted) return;
      cursor = event.seq;
      if (event is dsh.UserMessageEvent && event.requestId == requestId) {
        seenPrompt = true;
      }
      if (!seenPrompt) return;
      if (event is dsh.AssistantMessageEvent &&
          event.message.text.trim().isNotEmpty) {
        lastReply = event.message.text;
        onAssistantText?.call(lastReply);
      }
      if (event is dsh.TurnEndedEvent) {
        if (event.reason.isCompleted) {
          completed.complete(lastReply);
        } else {
          completed.completeError(
            ToolRejected('development_failed', incompleteMessage),
          );
        }
      }
    }

    final subscription = host
        .watch(sessionId)
        .listen(
          (event) {
            if (event is dsh.SessionSnapshotEvent) {
              event.events.forEach(consume);
              finishSnapshot();
            } else if (event is dsh.SessionLogEvent) {
              consume(event);
            } else if (event is dsh.ApprovalRequestedEvent) {
              onApprovalRequested?.call(event.request);
            } else if (event is dsh.UserQuestionRequestedEvent) {
              onQuestionRequested?.call(event.request);
            }
          },
          onError: (Object error, StackTrace stack) =>
              fail(ToolRejected('development_disconnected', disconnectedMessage), stack),
          onDone: () =>
              fail(ToolRejected('development_disconnected', disconnectedMessage)),
        );

    try {
      await token.wait(
        snapshotReady.future.timeout(snapshotTimeout, onTimeout: () {}),
      );
      if (!seenPrompt && !completed.isCompleted && buildAndSubmitPrompt != null) {
        await buildAndSubmitPrompt();
      }
      return await token.wait(completed.future);
    } finally {
      await subscription.cancel();
    }
  }
}
