import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';
import 'development_mode_controller.dart';
import 'pending_request_service.dart';

/// 把 DSH 审批请求投影为统一待处理请求。
final class DevelopmentApprovalPendingAdapter implements PendingRequestAdapter {
  DevelopmentApprovalPendingAdapter(this.controller);
  final DevelopmentModeController controller;

  @override
  String get adapterId => 'dsh-approval';

  @override
  Listenable? get listenable => controller;

  @override
  List<PendingRequest> read() {
    if (!controller.connected) return const [];
    try {
      return controller.pendingApprovals.map(_map).toList(growable: false);
    } catch (error) {
      debugPrint('读取 DSH 审批失败：$error');
      return const [];
    }
  }

  PendingRequest _map(ApprovalRequest request) {
    final reason = request.reason?.trim();
    final summary = (reason != null && reason.isNotEmpty)
        ? reason
        : '请求执行 ${request.toolName}';
    return PendingRequest(
      header: PendingRequestHeader(
        id: 'dsh:approval:${request.sessionId}:${request.eventId}',
        version: pendingRequestDigest({
          'eventId': request.eventId,
          'sessionId': request.sessionId,
          'toolName': request.toolName,
          'callId': request.callId,
          'reason': request.reason,
        }),
        kind: PendingRequestKind.dshApproval,
        source: PendingRequestSource.development,
        status: PendingRequestStatus.pending,
        summary: summary,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        target: PendingRequestTarget(
          sessionId: request.sessionId,
          developmentSessionId: request.sessionId,
          eventId: request.eventId,
        ),
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '允许一次',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.reject,
            label: '拒绝',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.pass,
            label: '交给其他客户端',
          ),
        ],
      ),
      content: DshApprovalPendingContent(
        request: request,
        sessionId: request.sessionId,
      ),
    );
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final content = request.content;
    if (content is! DshApprovalPendingContent) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    try {
      switch (action) {
        case PendingRequestAction.approve:
          return _mapResult(
            await controller.submitApproval(
              content.request,
              ApprovalDecision.allowOnce,
            ),
          );
        case PendingRequestAction.reject:
          return _mapResult(
            await controller.submitApproval(
              content.request,
              ApprovalDecision.reject,
            ),
          );
        case PendingRequestAction.pass:
          return _mapResult(
            await controller.submitApproval(
              content.request,
              ApprovalDecision.pass,
            ),
          );
        default:
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.unsupported,
          );
      }
    } catch (error) {
      return PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '$error',
      );
    }
  }
}

/// 把 DSH 提问请求投影为统一待处理请求。
final class DevelopmentQuestionPendingAdapter implements PendingRequestAdapter {
  DevelopmentQuestionPendingAdapter(this.controller);
  final DevelopmentModeController controller;

  @override
  String get adapterId => 'dsh-question';

  @override
  Listenable? get listenable => controller;

  @override
  List<PendingRequest> read() {
    if (!controller.connected) return const [];
    try {
      return controller.pendingQuestions.map(_map).toList(growable: false);
    } catch (error) {
      debugPrint('读取 DSH 提问失败：$error');
      return const [];
    }
  }

  PendingRequest _map(UserQuestionRequest request) {
    final first = request.questions.isNotEmpty
        ? request.questions.first.question.trim()
        : '';
    return PendingRequest(
      header: PendingRequestHeader(
        id: 'dsh:question:${request.sessionId}:${request.eventId}',
        version: pendingRequestDigest(request.raw),
        kind: PendingRequestKind.dshQuestion,
        source: PendingRequestSource.development,
        status: PendingRequestStatus.pending,
        summary: first.isEmpty ? 'DSH 需要你的回答' : first,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        target: PendingRequestTarget(
          sessionId: request.sessionId,
          developmentSessionId: request.sessionId,
          eventId: request.eventId,
        ),
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            label: '回答',
            requiresUi: true,
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.reject,
            label: '拒绝',
          ),
        ],
      ),
      content: DshQuestionPendingContent(
        request: request,
        sessionId: request.sessionId,
      ),
    );
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final content = request.content;
    if (content is! DshQuestionPendingContent) {
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
    }
    try {
      switch (action) {
        case PendingRequestAction.answer:
          final answers =
              (input?['answers'] as List?)?.cast<QuestionAnswer>() ??
              const <QuestionAnswer>[];
          return _mapResult(
            await controller.submitQuestionAnswer(content.request, answers),
          );
        case PendingRequestAction.reject:
          return _mapResult(
            await controller.submitQuestionRejection(content.request),
          );
        default:
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.unsupported,
          );
      }
    } catch (error) {
      return PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: '$error',
      );
    }
  }
}

/// 把 DSH 提交结果映射为统一动作结果：失败可重试，重复/无会话视为已失效。
PendingRequestActionResult _mapResult(DshRespondResult result) =>
    switch (result.status) {
      DshRespondStatus.submitted => PendingRequestActionResult(
        PendingRequestActionResultStatus.submitted,
        message: result.message,
      ),
      DshRespondStatus.duplicate ||
      DshRespondStatus.noSession => PendingRequestActionResult(
        PendingRequestActionResultStatus.stale,
        message: result.message,
      ),
      DshRespondStatus.failed => PendingRequestActionResult(
        PendingRequestActionResultStatus.retryable,
        message: result.message,
      ),
    };