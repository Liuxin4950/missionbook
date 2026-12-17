import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/notifications/pending_request_notifications.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';

PendingRequest _request({
  String id = 'operation:session-1:call-1',
  String version = 'v1',
  PendingRequestStatus status = PendingRequestStatus.pending,
  String summary = '保存「写周报」这一任务',
  bool approvableFromNotification = true,
}) => PendingRequest(
  header: PendingRequestHeader(
    id: id,
    version: version,
    kind: PendingRequestKind.operationApproval,
    source: PendingRequestSource.chat,
    status: status,
    summary: summary,
    createdAt: 0,
    actions: [
      PendingRequestActionSpec(
        action: PendingRequestAction.approve,
        label: '允许',
        fromNotification: approvableFromNotification,
      ),
      PendingRequestActionSpec(
        action: PendingRequestAction.reject,
        label: '拒绝',
        fromNotification: true,
      ),
    ],
  ),
  content: const CapabilityPendingContent(
    capability: 'notification',
    platformState: 'ready',
  ),
);

class _FakeAdapter implements PendingRequestAdapter {
  _FakeAdapter(this.requests);

  List<PendingRequest> requests;
  final List<({String id, String version, PendingRequestAction action})> acted =
      [];

  @override
  String get adapterId => 'fake';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => List.of(requests);

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    acted.add((
      id: request.header.id,
      version: request.header.version,
      action: action,
    ));
    return const PendingRequestActionResult(
      PendingRequestActionResultStatus.submitted,
    );
  }
}

class _FakePort implements PendingRequestNotificationPort {
  @override
  bool supported = true;
  final List<PendingRequestNotification> shown = [];
  final List<String> cancelled = [];

  @override
  Future<void> show(PendingRequestNotification notification) async =>
      shown.add(notification);

  @override
  Future<void> cancel(String requestId) async => cancelled.add(requestId);
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('payload 只携带身份、版本与动作，可往返解析', () {
    const notice = PendingRequestNotification(
      requestId: 'operation:1',
      requestVersion: 'v2',
      title: '有 1 项待处理',
      body: '摘要正文',
      actions: [
        PendingRequestNotificationAction(
          actionId: 'operation:1|v2|approve',
          label: '允许',
        ),
      ],
    );
    final payload = notice.toPayload();
    expect(payload, contains('pendingRequestId'));
    expect(payload, isNot(contains('摘要正文')));

    final parsed = PendingRequestNotification.fromPayload(payload);
    expect(parsed, isNotNull);
    expect(parsed!.requestId, 'operation:1');
    expect(parsed.requestVersion, 'v2');

    expect(PendingRequestNotification.fromPayload('not-json'), isNull);
    expect(PendingRequestNotification.fromPayload(''), isNull);
  });

  test('从通知按钮 actionId 提取请求身份', () {
    expect(
      PendingRequestNotification.requestIdFromActionId(
        'operation:session-1:call-1|v1|reject',
      ),
      'operation:session-1:call-1',
    );
    expect(
      PendingRequestNotification.requestIdFromActionId('not-an-action'),
      isNull,
    );
    expect(
      PendingRequestNotification.requestIdFromActionId(
        '{"pendingRequestId":"x"}',
      ),
      isNull,
    );
  });

  test('对 pending 审批发通知，带打开审查与通知内动作', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    await notifier.start();

    expect(port.shown, hasLength(1));
    final notice = port.shown.single;
    expect(notice.title, '有 1 项待处理');
    expect(notice.body, '保存「写周报」这一任务');
    expect(notice.actions.first.label, '打开审查/回答');
    expect(
      notice.actions.map((action) => action.actionId),
      containsAll(<String>[
        'operation:session-1:call-1|v1|openReview',
        'operation:session-1:call-1|v1|approve',
        'operation:session-1:call-1|v1|reject',
      ]),
    );
    expect(
      PendingRequestNotification.notificationIdFor(notice.requestId),
      PendingRequestNotification.notificationIdFor(
        'operation:session-1:call-1',
      ),
    );

    notifier.dispose();
    service.dispose();
  });

  test('版本变化用同 notificationId 覆盖，请求消失时撤销', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    await notifier.start();
    expect(port.shown, hasLength(1));

    adapter.requests = [_request(version: 'v2')];
    await service.refresh();
    await _settle();
    expect(port.shown, hasLength(2));
    expect(
      PendingRequestNotification.notificationIdFor(port.shown[0].requestId),
      PendingRequestNotification.notificationIdFor(port.shown[1].requestId),
    );

    adapter.requests = const [];
    await service.refresh();
    await _settle();
    expect(port.cancelled, contains('operation:session-1:call-1'));

    notifier.dispose();
    service.dispose();
  });

  test('handleResponse 解析按钮 actionId 并交给 service 执行', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    await notifier.start();

    final result = await notifier.handleResponse(
      'operation:session-1:call-1|v1|approve',
    );
    expect(result?.status, PendingRequestActionResultStatus.submitted);
    expect(adapter.acted, hasLength(1));
    expect(adapter.acted.single.action, PendingRequestAction.approve);
    expect(adapter.acted.single.version, 'v1');

    notifier.dispose();
    service.dispose();
  });
}
