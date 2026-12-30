import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

PendingRequest _request({
  required String id,
  required String version,
  PendingRequestKind kind = PendingRequestKind.question,
  PendingRequestSource source = PendingRequestSource.chat,
  PendingRequestStatus status = PendingRequestStatus.pending,
  String? dedupeKey,
  List<String> sourceRefs = const [],
  List<PendingRequestActionSpec> actions = const [],
}) => PendingRequest(
  header: PendingRequestHeader(
    id: id,
    version: version,
    kind: kind,
    source: source,
    status: status,
    summary: id,
    createdAt: 0,
    actions: actions,
    dedupeKey: dedupeKey,
    sourceRefs: sourceRefs,
  ),
  content: RecoveryPendingContent(failureCode: 'test', message: id),
);

final class _FakeAdapter implements PendingRequestAdapter {
  _FakeAdapter(this.adapterId, this._requests);

  @override
  final String adapterId;
  List<PendingRequest> _requests;

  PendingRequestActionResult result = const PendingRequestActionResult(
    PendingRequestActionResultStatus.submitted,
  );
  Object? error;
  Completer<void>? gate;
  int actCalls = 0;
  PendingRequestAction? lastAction;

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => _requests;

  void replace(List<PendingRequest> requests) => _requests = requests;

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async {
    actCalls++;
    lastAction = action;
    await gate?.future;
    if (error != null) throw error!;
    return result;
  }
}

void main() {
  test('不可用动作仍展示，合并时优先使用可用的同名动作', () async {
    final disabled = _FakeAdapter('disabled', [
      _request(
        id: 'plan',
        version: '1',
        dedupeKey: 'same',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '保存计划',
            enabled: false,
            reason: '存在冲突',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.reject,
            label: '拒绝',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService()..attach(disabled);
    await service.refresh();
    expect(service.summaries.single.actions.map((a) => a.label), [
      '保存计划',
      '拒绝',
    ]);
    expect(service.summaries.single.actions.first.enabled, isFalse);
    final enabled = _FakeAdapter('enabled', [
      _request(
        id: 'other',
        version: '1',
        dedupeKey: 'same',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '保存计划',
            enabled: true,
          ),
        ],
      ),
    ]);
    service.attach(enabled);
    await service.refresh();
    expect(service.summaries.single.actions.first.enabled, isTrue);
    await service.act(
      service.summaries.single.id,
      '1',
      PendingRequestAction.approve,
    );
    expect(enabled.actCalls, 1);
    expect(disabled.actCalls, 0);
    service.dispose();
  });
  test('实时请求接管后旧版本快照不会在处理完毕后复活', () async {
    final store = MemoryPendingRequestStore();
    final initial = PendingRequestService(store: store)
      ..attach(
        _FakeAdapter('first', [
          _request(
            id: 'q',
            version: '1',
            kind: PendingRequestKind.operationApproval,
          ),
          _request(id: 'chat:chat:s:m:0', version: 'old'),
        ]),
      );
    await initial.start();
    final restored = PendingRequestService(store: store);
    await restored.start();
    expect(restored.find('q')!.header.status, PendingRequestStatus.stale);
    expect(restored.find('chat:chat:s:m:0'), isNull);
    expect(await store.loadAll(), isEmpty);
    final adapter = _FakeAdapter('second', [_request(id: 'q', version: '2')]);
    restored.attach(adapter);
    await restored.refresh();
    expect(restored.requests.single.header.version, '2');
    adapter.replace([]);
    await restored.refresh();
    expect(restored.requests, isEmpty);
    restored.dispose();
    initial.dispose();
  });

  test('合并相同 dedupeKey 请求并合并动作与来源引用', () async {
    final question = _FakeAdapter('question', [
      _request(
        id: 'q1',
        version: 'v1',
        kind: PendingRequestKind.question,
        dedupeKey: 'd1',
        sourceRefs: ['a'],
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            label: '回答',
          ),
        ],
      ),
    ]);
    final operation = _FakeAdapter('operation', [
      _request(
        id: 'o1',
        version: 'v2',
        kind: PendingRequestKind.operationApproval,
        dedupeKey: 'd1',
        sourceRefs: ['b'],
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService();
    service.attach(question);
    service.attach(operation);
    await service.refresh();

    expect(service.requests, hasLength(1));
    final merged = service.requests.single;
    expect(merged.header.id, 'o1');
    expect(merged.header.kind, PendingRequestKind.operationApproval);
    expect(
      merged.header.actions.map((spec) => spec.action),
      containsAll([PendingRequestAction.approve, PendingRequestAction.answer]),
    );
    expect(merged.header.sourceRefs, containsAll(['a', 'b']));
    service.dispose();
  });

  test('版本不一致返回 stale 且不回调适配器', () async {
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v2',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();

    final result = await service.act('r1', 'v1', PendingRequestAction.approve);
    expect(result.status, PendingRequestActionResultStatus.stale);
    expect(adapter.actCalls, 0);
    service.dispose();
  });

  test('动作不可用返回 unsupported', () async {
    final adapter = _FakeAdapter('a', [_request(id: 'r1', version: 'v1')]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();

    final result = await service.act('r1', 'v1', PendingRequestAction.approve);
    expect(result.status, PendingRequestActionResultStatus.unsupported);
    expect(adapter.actCalls, 0);
    service.dispose();
  });

  test('requiresUi 动作返回 opened 且不回调适配器', () async {
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v1',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.openReview,
            label: '查看',
            requiresUi: true,
          ),
        ],
      ),
    ]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();

    final result = await service.act(
      'r1',
      'v1',
      PendingRequestAction.openReview,
    );
    expect(result.status, PendingRequestActionResultStatus.opened);
    expect(adapter.actCalls, 0);
    service.dispose();
  });

  test('正常动作回调适配器并返回其结果', () async {
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v1',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();

    final result = await service.act('r1', 'v1', PendingRequestAction.approve);
    expect(result.status, PendingRequestActionResultStatus.submitted);
    expect(adapter.actCalls, 1);
    expect(adapter.lastAction, PendingRequestAction.approve);
    service.dispose();
  });

  test('适配器抛异常返回 retryable', () async {
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v1',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
        ],
      ),
    ]);
    adapter.error = StateError('boom');
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();

    final result = await service.act('r1', 'v1', PendingRequestAction.approve);
    expect(result.status, PendingRequestActionResultStatus.retryable);
    service.dispose();
  });

  test('start 把持久化快照恢复为失效请求', () async {
    final store = MemoryPendingRequestStore([
      const PendingRequestSnapshot(
        id: 'old',
        version: 'v1',
        kind: 'operationApproval',
        source: 'chat',
        status: 'pending',
        summary: '写入 2 条',
        createdAt: 10,
        updatedAt: 20,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.dismiss,
            label: '忽略',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService(store: store);
    await service.start();

    final restored = service.find('old');
    expect(restored, isNotNull);
    expect(restored!.header.status, PendingRequestStatus.stale);
    expect(restored.header.summary, contains('已失效'));
    expect(
      restored.header.actions.map((spec) => spec.action),
      contains(PendingRequestAction.dismiss),
    );
    expect(
      restored.header.actions.map((spec) => spec.action),
      isNot(contains(PendingRequestAction.approve)),
    );
    service.dispose();
  });

  test('同一请求的两个 answer 选项按动作身份保留', () async {
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v1',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-1',
            optionId: 'opt-1',
            label: '选项一',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.answer,
            actionId: 'answer:opt-2',
            optionId: 'opt-2',
            label: '选项二',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    final answers = service.requests.single.header.actions
        .where((spec) => spec.action == PendingRequestAction.answer)
        .toList();
    expect(answers, hasLength(2));
    expect(answers.map((spec) => spec.identity).toSet(), hasLength(2));
    service.dispose();
  });

  test('attach 后、start 前不覆盖持久快照', () async {
    final store = MemoryPendingRequestStore([
      const PendingRequestSnapshot(
        id: 'old',
        version: 'v1',
        kind: 'operationApproval',
        source: 'chat',
        status: 'pending',
        summary: '等待确认',
        createdAt: 10,
        updatedAt: 20,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
        ],
      ),
    ]);
    final service = PendingRequestService(store: store);
    service.attach(_FakeAdapter('empty', const []));
    expect(service.find('old'), isNull);
    await service.start();
    expect(service.find('old'), isNotNull);
    expect(service.find('old')!.header.status, PendingRequestStatus.stale);
    service.dispose();
  });

  test('同一请求的相反动作并发只执行一个', () async {
    final gate = Completer<void>();
    final adapter = _FakeAdapter('a', [
      _request(
        id: 'r1',
        version: 'v1',
        actions: const [
          PendingRequestActionSpec(
            action: PendingRequestAction.approve,
            label: '批准',
          ),
          PendingRequestActionSpec(
            action: PendingRequestAction.reject,
            label: '拒绝',
          ),
        ],
      ),
    ])..gate = gate;
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    final first = service.act('r1', 'v1', PendingRequestAction.approve);
    await Future<void>.delayed(Duration.zero);
    final second = await service.act('r1', 'v1', PendingRequestAction.reject);
    expect(second.status, PendingRequestActionResultStatus.retryable);
    gate.complete();
    await first;
    expect(adapter.actCalls, 1);
    service.dispose();
  });

  test('pendingCount 只统计 pending 状态', () async {
    final adapter = _FakeAdapter('a', [
      _request(id: 'r1', version: 'v1'),
      _request(id: 'r2', version: 'v1', status: PendingRequestStatus.stale),
    ]);
    final service = PendingRequestService();
    service.attach(adapter);
    await service.refresh();
    expect(service.pendingCount, 1);
    service.dispose();
  });

  test('系统能力请求不写入恢复快照，旧快照也不会恢复为失效请求', () async {
    final store = MemoryPendingRequestStore([
      const PendingRequestSnapshot(
        id: 'capability:assistant_overlay',
        version: 'capability:capability:assistant_overlay:denied',
        kind: 'capability',
        source: 'platform',
        status: 'pending',
        summary: '跨应用悬浮窗未开启，应用外无法发现待处理请求。',
        createdAt: 10,
        updatedAt: 20,
        actions: [
          PendingRequestActionSpec(
            action: PendingRequestAction.openSettings,
            label: '打开设置',
            requiresUi: true,
          ),
        ],
      ),
    ]);
    final service = PendingRequestService(store: store);
    await service.start();
    expect(service.requests, isEmpty);

    service.putManual(
      const PendingRequest(
        header: PendingRequestHeader(
          id: 'capability:assistant_overlay',
          version: 'capability:assistant_overlay:denied',
          kind: PendingRequestKind.capability,
          source: PendingRequestSource.platform,
          status: PendingRequestStatus.pending,
          summary: '跨应用悬浮窗未开启，应用外无法发现待处理请求。',
          createdAt: 1,
          target: PendingRequestTarget(capability: 'assistant_overlay'),
          actions: [
            PendingRequestActionSpec(
              action: PendingRequestAction.openSettings,
              label: '打开设置',
              requiresUi: true,
            ),
          ],
        ),
        content: CapabilityPendingContent(
          capability: 'assistant_overlay',
          platformState: 'denied',
        ),
      ),
    );
    await service.refresh();
    expect(service.find('capability:assistant_overlay'), isNotNull);
    expect(await store.loadAll(), isEmpty);
    service.dispose();
  });
}
