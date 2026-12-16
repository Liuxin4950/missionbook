import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_pending_adapters.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

ApprovalRequest _approval() => const ApprovalRequest(
  eventId: 'evt-1',
  sessionId: 'session-1',
  toolName: 'shell',
  callId: 'call-1',
  reason: '需要执行命令',
);

UserQuestionRequest _question() => UserQuestionRequest(
  eventId: 'evt-2',
  sessionId: 'session-1',
  questions: const [UserQuestion(id: 'q1', question: '选择方案')],
);

PendingRequest _approvalRequest() => PendingRequest(
  header: const PendingRequestHeader(
    id: 'dsh:approval:session-1:evt-1',
    version: 'v1',
    kind: PendingRequestKind.dshApproval,
    source: PendingRequestSource.development,
    status: PendingRequestStatus.pending,
    summary: '需要执行命令',
    createdAt: 0,
    actions: [PendingRequestActionSpec(action: PendingRequestAction.approve, label: '允许一次')],
  ),
  content: DshApprovalPendingContent(request: _approval(), sessionId: 'session-1'),
);

PendingRequest _questionRequest() => PendingRequest(
  header: const PendingRequestHeader(
    id: 'dsh:question:session-1:evt-2',
    version: 'v1',
    kind: PendingRequestKind.dshQuestion,
    source: PendingRequestSource.development,
    status: PendingRequestStatus.pending,
    summary: '选择方案',
    createdAt: 0,
    actions: [PendingRequestActionSpec(action: PendingRequestAction.answer, label: '回答', requiresUi: true)],
  ),
  content: DshQuestionPendingContent(request: _question(), sessionId: 'session-1'),
);

void main() {
  group('DshRespondResult', () {
    test('只有 submitted 视为成功', () {
      expect(const DshRespondResult(DshRespondStatus.submitted).isSuccess, isTrue);
      expect(const DshRespondResult(DshRespondStatus.failed).isSuccess, isFalse);
      expect(const DshRespondResult(DshRespondStatus.duplicate).isSuccess, isFalse);
      expect(const DshRespondResult(DshRespondStatus.noSession).isSuccess, isFalse);
    });
  });

  group('可区分提交结果', () {
    test('无活动会话时提交审批返回 noSession', () async {
      final controller = DevelopmentModeController();
      final result = await controller.submitApproval(_approval(), ApprovalDecision.allowOnce);
      expect(result.status, DshRespondStatus.noSession);
    });

    test('无活动会话时提交提问回答返回 noSession', () async {
      final controller = DevelopmentModeController();
      final result = await controller.submitQuestionAnswer(_question(), const []);
      expect(result.status, DshRespondStatus.noSession);
    });
  });

  group('DevelopmentApprovalPendingAdapter', () {
    test('未连接时读取为空，adapterId 与 listenable 正确', () {
      final controller = DevelopmentModeController();
      final adapter = DevelopmentApprovalPendingAdapter(controller);
      expect(adapter.adapterId, 'dsh-approval');
      expect(adapter.listenable, same(controller));
      expect(adapter.read(), isEmpty);
    });

    test('act 在无会话时把失败映射为 stale', () async {
      final controller = DevelopmentModeController();
      final adapter = DevelopmentApprovalPendingAdapter(controller);
      final result = await adapter.act(
        _approvalRequest(),
        PendingRequestAction.approve,
      );
      expect(result.status, PendingRequestActionResultStatus.stale);
    });

    test('act(pass) 在无会话时映射为 stale', () async {
      final controller = DevelopmentModeController();
      final adapter = DevelopmentApprovalPendingAdapter(controller);
      final result = await adapter.act(
        _approvalRequest(),
        PendingRequestAction.pass,
      );
      expect(result.status, PendingRequestActionResultStatus.stale);
    });
  });

  group('DevelopmentQuestionPendingAdapter', () {
    test('未连接时读取为空，adapterId 正确', () {
      final controller = DevelopmentModeController();
      final adapter = DevelopmentQuestionPendingAdapter(controller);
      expect(adapter.adapterId, 'dsh-question');
      expect(adapter.read(), isEmpty);
    });

    test('act 在无会话时把拒绝映射为 stale', () async {
      final controller = DevelopmentModeController();
      final adapter = DevelopmentQuestionPendingAdapter(controller);
      final result = await adapter.act(
        _questionRequest(),
        PendingRequestAction.reject,
      );
      expect(result.status, PendingRequestActionResultStatus.stale);
    });
  });
}