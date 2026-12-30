import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/notifications/pending_request_notifications.dart';
import 'package:mission_book/domain/entities/pending_request.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';

final class _MemoryPreferences implements ProactivePreferencesStore {
  ProactivePreferences _value = const ProactivePreferences();

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<void> load() async {}

  @override
  Future<void> save(ProactivePreferences value) async => _value = value;
}

final class _NoopInbox implements ProactiveInboxStore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('测试中不应访问主动待办队列');
}

PendingRequest _request({
  String id = 'operation:session-1:call-1',
  String version = 'v1',
  PendingRequestStatus status = PendingRequestStatus.pending,
  String summary = '保存「写周报」这一任务',
  bool approvableFromNotification = true,
  PendingRequestSource source = PendingRequestSource.chat,
  int? expiresAt,
}) => PendingRequest(
  header: PendingRequestHeader(
    id: id,
    version: version,
    kind: PendingRequestKind.operationApproval,
    source: source,
    status: status,
    summary: summary,
    createdAt: 0,
    expiresAt: expiresAt,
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
      const PendingRequestActionSpec(
        action: PendingRequestAction.answer,
        actionId: 'answer:text',
        label: '补充情况',
        takesText: true,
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

Future<void> _settle() async {
  for (var index = 0; index < 6; index++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('提交中保留原通知，失败回到待处理后不重复投递', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService()..attach(adapter);
    await service.start();
    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port)
      ..setForeground(false);
    await notifier.start();
    for (final status in [
      PendingRequestStatus.submitting,
      PendingRequestStatus.pending,
    ]) {
      adapter.requests = [_request(status: status)];
      await service.refresh();
      await _settle();
    }
    expect(port.cancelled, isEmpty);
    expect(port.shown, hasLength(1));
    adapter.requests = [];
    await service.refresh();
    await _settle();
    expect(port.cancelled, hasLength(1));
    await notifier.dispose();
    service.dispose();
  });

  test('payload 只携带身份、版本与动作，可往返解析', () {
    const notice = PendingRequestNotification(
      requestId: 'operation:1',
      requestVersion: 'v2',
      title: '书祺 · 待处理',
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

  test('后台展示一次系统通知，优先两个快捷回答、补充输入与忽略，重复刷新不重复打扰', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    notifier.setForeground(false);
    await notifier.start();
    await _settle();

    expect(port.shown, hasLength(1));
    final notice = port.shown.single;
    expect(notice.title, '书祺 · 待处理');
    expect(notice.body, '保存「写周报」这一任务');
    expect(notice.actions.map((action) => action.actionId), [
      'operation:session-1:call-1|v1|approve',
      'operation:session-1:call-1|v1|reject',
      'operation:session-1:call-1|v1|answer:text',
    ]);
    expect(notice.actions.last.takesText, isTrue);
    expect(
      PendingRequestNotification.notificationIdFor(notice.requestId),
      PendingRequestNotification.notificationIdFor(
        'operation:session-1:call-1',
      ),
    );

    notifier.refresh();
    await _settle();
    expect(port.shown, hasLength(1));

    await notifier.dispose();
    service.dispose();
  });

  test('版本变化重新提醒且请求消失时撤销；忽略能力请求', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    notifier.setForeground(false);
    await notifier.start();
    await _settle();
    expect(port.shown, hasLength(1));

    adapter.requests = [_request(version: 'v2')];
    await service.refresh();
    await _settle();
    expect(port.shown, hasLength(2));

    adapter.requests = const [];
    await service.refresh();
    await _settle();
    expect(port.cancelled, contains('operation:session-1:call-1'));

    await notifier.dispose();
    service.dispose();
  });

  test('前台只展示一条气泡并落一次投递记录，切后台不再主动弹出', () async {
    final adapter = _FakeAdapter([
      _request(expiresAt: DateTime(2026, 12, 18, 12).millisecondsSinceEpoch),
      _request(id: 'operation:2', summary: '第二条'),
    ]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final saved = <String, Object?>{};
    final port = _FakePort();
    final notifier = PendingRequestNotifier(
      service,
      port,
      loadDelivery: () async => Map<String, Object?>.of(saved),
      saveDelivery: (value) async {
        saved
          ..clear()
          ..addAll(value);
      },
      clock: () => DateTime(2026, 12, 18, 10),
    );
    notifier.setSurfaceReady(true);
    await notifier.start();
    await _settle();

    expect(notifier.bubble.value?.id, 'operation:session-1:call-1');
    expect(port.shown, isEmpty);
    expect(saved.keys, contains('operation:session-1:call-1'));

    notifier.setForeground(false);
    await _settle();
    expect(notifier.bubble.value, isNull);
    expect(port.shown, hasLength(1));
    expect(port.shown.single.requestId, 'operation:2');

    await notifier.dispose();
    service.dispose();
  });

  test('正在查看对应会话时直接由会话卡片承接，不弹气泡也不发通知', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(
      service,
      port,
      clock: () => DateTime(2026, 12, 18, 10),
    );
    notifier.setSurfaceReady(true);
    notifier.setConversation(
      (summary) => summary.id == 'operation:session-1:call-1',
    );
    await notifier.start();
    await _settle();

    expect(notifier.bubble.value, isNull);
    expect(port.shown, isEmpty);

    notifier.setConversation(null);
    await _settle();
    expect(notifier.bubble.value, isNull);
    expect(service.find('operation:session-1:call-1'), isNotNull);

    await notifier.dispose();
    service.dispose();
  });

  test('悬浮窗展示失败时回退系统通知，展示成功则不重复通知', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final shownOverlay = <String>[];
    final notifier = PendingRequestNotifier(
      service,
      port,
      presentOverlay: (summary) async {
        shownOverlay.add(summary.id);
        return OverlayPresentation.unavailable;
      },
      clock: () => DateTime(2026, 12, 18, 10),
    );
    notifier.setForeground(false);
    await notifier.start();
    await _settle();
    expect(shownOverlay, hasLength(1));
    expect(port.shown, hasLength(1));

    final overlayService = PendingRequestService(
      store: MemoryPendingRequestStore(),
    );
    overlayService.attach(_FakeAdapter([_request()]));
    await overlayService.start();
    final port2 = _FakePort();
    final notifier2 = PendingRequestNotifier(
      overlayService,
      port2,
      presentOverlay: (_) async => OverlayPresentation.shown,
      clock: () => DateTime(2026, 12, 18, 10),
    );
    notifier2.setForeground(false);
    await notifier2.start();
    await _settle();
    expect(port2.shown, isEmpty);

    await notifier.dispose();
    await notifier2.dispose();
    service.dispose();
    overlayService.dispose();
  });

  test('正在输入时暂缓新气泡，关闭输入区后补发，切到后台仍能通知', () async {
    for (final stayInApp in [true, false]) {
      final service = PendingRequestService()
        ..attach(_FakeAdapter([_request()]));
      addTearDown(service.dispose);
      await service.start();
      final port = _FakePort();
      final delivery = PendingRequestNotifier(service, port)
        ..setSurfaceReady(true)
        ..setInputBlocked(true);
      addTearDown(delivery.dispose);
      await delivery.start();
      expect(delivery.bubble.value, isNull);
      expect(port.shown, isEmpty);
      if (stayInApp) {
        delivery.setInputBlocked(false);
      } else {
        delivery.setForeground(false);
      }
      await _settle();
      expect(delivery.bubble.value != null, stayInApp);
      expect(port.shown, hasLength(stayInApp ? 0 : 1));
    }
  });

  test('悬浮窗异步显示期间回到前台，清理迟到的悬浮窗并交给应用内气泡', () async {
    final service = PendingRequestService()..attach(_FakeAdapter([_request()]));
    addTearDown(service.dispose);
    await service.start();
    final port = _FakePort();
    final result = Completer<OverlayPresentation>();
    final started = Completer<void>();
    var clears = 0;
    final notifier =
        PendingRequestNotifier(
            service,
            port,
            presentOverlay: (_) {
              started.complete();
              return result.future;
            },
            clearOverlay: () async {
              clears++;
            },
          )
          ..setSurfaceReady(true)
          ..setForeground(false);
    addTearDown(notifier.dispose);
    final starting = notifier.start();
    await started.future;
    notifier.setForeground(true);
    result.complete(OverlayPresentation.shown);
    await starting;
    await _settle();
    expect(clears, 1);
    expect(notifier.bubble.value?.id, service.summaries.single.id);
    expect(port.shown, isEmpty);
  });

  test('主窗口的通知正文只能打开对应版本，旧编号和快捷操作都不能从正文提交', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService()..attach(adapter);
    addTearDown(service.dispose);
    await service.start();
    final opened = <String>[];
    final notifier = PendingRequestNotifier(
      service,
      _FakePort(),
      onOpen: (id) async => opened.add(id),
    );
    addTearDown(notifier.dispose);
    await notifier.start();
    final notice = notifier.notificationFor(service.summaries.single);
    for (final payload in [
      notice.requestId,
      notice.actions.first.actionId,
      notice.toPayload().replaceFirst('v1', 'v0'),
    ]) {
      final result = await notifier.handleResponse(payload, openOnly: true);
      expect(result?.status, PendingRequestActionResultStatus.stale);
    }
    expect(opened, isEmpty);
    final result = await notifier.handleResponse(
      notice.toPayload(),
      openOnly: true,
    );
    expect(result?.status, PendingRequestActionResultStatus.opened);
    expect(opened, [notice.requestId]);
    expect(adapter.acted, isEmpty);
  });

  test('旧版本通知的正文点击也不能打开被替换的请求', () async {
    final service = PendingRequestService()..attach(_FakeAdapter([_request()]));
    addTearDown(service.dispose);
    await service.start();
    final opened = <String>[];
    final notifier = PendingRequestNotifier(
      service,
      _FakePort(),
      onOpen: (id) async => opened.add(id),
    );
    addTearDown(notifier.dispose);
    await notifier.start();
    final stale = await notifier.handleResponse(
      'operation:session-1:call-1|v0|openReview',
    );
    expect(stale?.status, PendingRequestActionResultStatus.stale);
    expect(opened, isEmpty);
    await notifier.handleResponse('operation:session-1:call-1|v1|openReview');
    expect(opened, [service.summaries.single.id]);
  });

  test('过期请求不再展示，安静时段不弹监督提醒', () async {
    final now = DateTime(2026, 12, 18, 23, 30);
    final adapter = _FakeAdapter([
      _request(
        id: 'expired',
        expiresAt: now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      ),
      _request(
        id: 'supervision:1',
        source: PendingRequestSource.supervision,
        summary: '要回到任务吗？',
      ),
    ]);
    final service = PendingRequestService(
      store: MemoryPendingRequestStore(),
      clock: () => now,
    );
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(
      service,
      port,
      policy: ProactiveDeliveryPolicy(
        preferences: _MemoryPreferences(),
        inbox: _NoopInbox(),
        now: () => now,
      ),
      clock: () => now,
    );
    notifier.setForeground(false);
    await notifier.start();
    await _settle();
    expect(port.shown, isEmpty);
    expect(notifier.bubble.value, isNull);

    await notifier.dispose();
    service.dispose();
  });

  test('handleResponse 只在当前版本与动作仍有效时提交，并传递补充文字', () async {
    final adapter = _FakeAdapter([_request()]);
    final service = PendingRequestService(store: MemoryPendingRequestStore());
    service.attach(adapter);
    await service.start();

    final port = _FakePort();
    final notifier = PendingRequestNotifier(service, port);
    await notifier.start();
    await _settle();

    final stale = await notifier.handleResponse(
      'operation:session-1:call-1|v0|approve',
    );
    expect(stale?.status, PendingRequestActionResultStatus.stale);

    final result = await notifier.handleResponse(
      'operation:session-1:call-1|v1|approve',
    );
    expect(result?.status, PendingRequestActionResultStatus.submitted);
    expect(adapter.acted.single.action, PendingRequestAction.approve);

    final text = await notifier.handleResponse(
      'operation:session-1:call-1|v1|answer:text',
      text: '需要先确认',
    );
    expect(text?.status, PendingRequestActionResultStatus.submitted);
    expect(adapter.acted.last.action, PendingRequestAction.answer);
    expect(adapter.acted.last.version, 'v1');

    await notifier.dispose();
    service.dispose();
  });
}
