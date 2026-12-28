import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../domain/entities/pending_request.dart';
import 'development_mode_controller.dart';
import 'pending_request_service.dart';
import 'planning_execution_orchestrator.dart';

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

/// 把规划委托给后台 DSH 会话产生的审批与提问投影为统一待处理请求，避免非完全授权模式死锁。
final class PlanningExecutionPendingAdapter implements PendingRequestAdapter {
  PlanningExecutionPendingAdapter(this.orchestrator);
  final PlanningExecutionOrchestrator orchestrator;

  @override
  String get adapterId => 'planning-dev-execution';

  @override
  Listenable? get listenable => orchestrator;

  @override
  List<PendingRequest> read() {
    final result = <PendingRequest>[];
    for (final request in orchestrator.pendingApprovals) {
      final reason = request.reason?.trim();
      result.add(
        PendingRequest(
          header: PendingRequestHeader(
            id: 'pdev:approval:${request.sessionId}:${request.eventId}',
            version: pendingRequestDigest({
              'eventId': request.eventId,
              'sessionId': request.sessionId,
              'toolName': request.toolName,
              'callId': request.callId,
            }),
            kind: PendingRequestKind.dshApproval,
            source: PendingRequestSource.development,
            status: PendingRequestStatus.pending,
            summary: (reason != null && reason.isNotEmpty)
                ? '委托开发：$reason'
                : '委托开发请求执行 ${request.toolName}',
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
            ],
          ),
          content: DshApprovalPendingContent(
            request: request,
            sessionId: request.sessionId,
          ),
        ),
      );
    }
    for (final request in orchestrator.pendingQuestions) {
      final first = request.questions.isNotEmpty
          ? request.questions.first.question.trim()
          : '';
      result.add(
        PendingRequest(
          header: PendingRequestHeader(
            id: 'pdev:question:${request.sessionId}:${request.eventId}',
            version: pendingRequestDigest(request.raw),
            kind: PendingRequestKind.dshQuestion,
            source: PendingRequestSource.development,
            status: PendingRequestStatus.pending,
            summary: first.isEmpty ? '委托开发需要你的回答' : '委托开发：$first',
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
        ),
      );
    }
    return result;
  }

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    final content = request.content;
    try {
      if (content is DshApprovalPendingContent) {
        final decision = switch (action) {
          PendingRequestAction.approve => ApprovalDecision.allowOnce,
          PendingRequestAction.reject => ApprovalDecision.reject,
          _ => null,
        };
        if (decision == null) {
          return const PendingRequestActionResult(
            PendingRequestActionResultStatus.unsupported,
          );
        }
        final ok = await orchestrator.respondApproval(content.request, decision);
        return PendingRequestActionResult(
          ok
              ? PendingRequestActionResultStatus.submitted
              : PendingRequestActionResultStatus.stale,
        );
      }
      if (content is DshQuestionPendingContent) {
        if (action == PendingRequestAction.reject) {
          final ok = await orchestrator.respondQuestion(
            content.request,
            reject: true,
          );
          return PendingRequestActionResult(
            ok
                ? PendingRequestActionResultStatus.submitted
                : PendingRequestActionResultStatus.stale,
          );
        }
        if (action == PendingRequestAction.answer) {
          final answers =
              (input?['answers'] as List?)?.cast<QuestionAnswer>() ??
              const <QuestionAnswer>[];
          final ok = await orchestrator.respondQuestion(
            content.request,
            answers: answers,
          );
          return PendingRequestActionResult(
            ok
                ? PendingRequestActionResultStatus.submitted
                : PendingRequestActionResultStatus.stale,
          );
        }
      }
      return const PendingRequestActionResult(
        PendingRequestActionResultStatus.unsupported,
      );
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