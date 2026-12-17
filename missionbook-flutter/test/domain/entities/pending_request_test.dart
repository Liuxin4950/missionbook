import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

void main() {
  group('pendingRequestDigest', () {
    test('Map 键顺序不影响摘要', () {
      final a = pendingRequestDigest({'b': 2, 'a': 1});
      final b = pendingRequestDigest({'a': 1, 'b': 2});
      expect(a, b);
      expect(a, hasLength(64));
    });

    test('列表顺序影响摘要', () {
      expect(pendingRequestDigest([1, 2]), isNot(pendingRequestDigest([2, 1])));
    });

    test('嵌套结构稳定序列化', () {
      final digest = pendingRequestDigest({
        'list': [
          {'y': true, 'x': null},
        ],
        'num': 1.5,
      });
      expect(digest, hasLength(64));
    });
  });

  group('PendingRequestActionSpec', () {
    test('正常解析与序列化往返', () {
      const spec = PendingRequestActionSpec(
        action: PendingRequestAction.approve,
        label: '批准',
        reason: '需要确认',
        requiresUi: true,
      );
      final restored = PendingRequestActionSpec.fromJson(spec.toJson());
      expect(restored?.action, PendingRequestAction.approve);
      expect(restored?.label, '批准');
      expect(restored?.reason, '需要确认');
      expect(restored?.requiresUi, isTrue);
      expect(restored?.fromNotification, isFalse);
    });

    test('非法 action 返回 null', () {
      expect(
        PendingRequestActionSpec.fromJson({'action': 'nope', 'label': 'x'}),
        isNull,
      );
    });

    test('缺少必填 label 返回 null', () {
      expect(PendingRequestActionSpec.fromJson({'action': 'approve'}), isNull);
    });
  });

  group('PendingRequestTarget', () {
    test('序列化只带非空字段并可往返', () {
      const target = PendingRequestTarget(sessionId: 's1', missionId: 'm1');
      final json = target.toJson();
      expect(json.keys, containsAll(['sessionId', 'missionId']));
      expect(json.containsKey('goalId'), isFalse);
      final restored = PendingRequestTarget.fromJson(json);
      expect(restored?.sessionId, 's1');
      expect(restored?.missionId, 'm1');
    });

    test('非 Map 返回 null', () {
      expect(PendingRequestTarget.fromJson('x'), isNull);
    });
  });

  group('PendingRequestHeader', () {
    PendingRequestHeader header() => const PendingRequestHeader(
      id: 'req-1',
      version: 'v1',
      kind: PendingRequestKind.operationApproval,
      source: PendingRequestSource.chat,
      status: PendingRequestStatus.pending,
      summary: '写入 2 条',
      createdAt: 100,
      actions: [
        PendingRequestActionSpec(
          action: PendingRequestAction.approve,
          label: '批准',
        ),
      ],
      sourceRefs: ['a', 'b'],
    );

    test('toSummary 不携带 sourceRefs', () {
      final summary = header().toSummary();
      expect(summary.id, 'req-1');
      expect(summary.kind, PendingRequestKind.operationApproval);
      final json = summary.toJson();
      expect(json.containsKey('sourceRefs'), isFalse);
    });

    test('摘要可从悬浮桥接 JSON 往返并保留版本、动作与 target', () {
      final summary = header().toSummary();
      final restored = PendingRequestSummary.fromJson(summary.toJson());
      expect(restored?.id, summary.id);
      expect(restored?.version, summary.version);
      expect(
        restored?.actions.single.identity,
        summary.actions.single.identity,
      );
      expect(PendingRequestSummary.fromJson({'id': 'incomplete'}), isNull);
    });

    test('copyWith 覆盖指定字段', () {
      final copied = header().copyWith(
        status: PendingRequestStatus.submitting,
        sourceRefs: ['c'],
      );
      expect(copied.status, PendingRequestStatus.submitting);
      expect(copied.sourceRefs, ['c']);
      expect(copied.id, 'req-1');
    });
  });

  group('PendingRequestSnapshot', () {
    PendingRequestSnapshot snapshot() => const PendingRequestSnapshot(
      id: 'req-1',
      version: 'v1',
      kind: 'operationApproval',
      source: 'chat',
      status: 'pending',
      summary: '写入 2 条',
      createdAt: 100,
      updatedAt: 200,
      actions: [
        PendingRequestActionSpec(
          action: PendingRequestAction.approve,
          label: '批准',
        ),
      ],
      target: PendingRequestTarget(sessionId: 's1'),
    );

    test('序列化往返', () {
      final restored = PendingRequestSnapshot.fromJson(snapshot().toJson());
      expect(restored?.id, 'req-1');
      expect(restored?.updatedAt, 200);
      expect(restored?.actions.single.action, PendingRequestAction.approve);
      expect(restored?.target?.sessionId, 's1');
    });

    test('缺少必填字段返回 null', () {
      final json = snapshot().toJson()..remove('version');
      expect(PendingRequestSnapshot.fromJson(json), isNull);
    });

    test('非法 action 返回 null', () {
      final json = snapshot().toJson();
      json['actions'] = [
        {'action': 'invalid', 'label': 'x'},
      ];
      expect(PendingRequestSnapshot.fromJson(json), isNull);
    });
  });

  group('MemoryPendingRequestStore', () {
    test('replaceAll 与 loadAll 往返', () async {
      final store = MemoryPendingRequestStore();
      const snapshot = PendingRequestSnapshot(
        id: 'r',
        version: 'v',
        kind: 'question',
        source: 'chat',
        status: 'pending',
        summary: 's',
        createdAt: 1,
        updatedAt: 2,
        actions: [],
      );
      await store.replaceAll([snapshot]);
      final loaded = await store.loadAll();
      expect(loaded.single.id, 'r');
      await store.close();
    });
  });
}
