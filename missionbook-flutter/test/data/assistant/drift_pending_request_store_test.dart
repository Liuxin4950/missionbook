import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/data/assistant/drift_pending_request_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/domain/entities/pending_request.dart';

PendingRequestSnapshot _snapshot(String id, {required int updatedAt}) {
  return PendingRequestSnapshot(
    id: id,
    version: 'v-$id',
    kind: PendingRequestKind.operationApproval.name,
    source: PendingRequestSource.chat.name,
    status: PendingRequestStatus.pending.name,
    summary: '请求 $id',
    createdAt: updatedAt,
    updatedAt: updatedAt,
    actions: const [
      PendingRequestActionSpec(
        action: PendingRequestAction.openReview,
        label: '查看',
      ),
    ],
    dedupeKey: id,
  );
}

final class _EmptyAdapter implements PendingRequestAdapter {
  @override
  String get adapterId => 'empty';

  @override
  Listenable? get listenable => null;

  @override
  List<PendingRequest> read() => const [];

  @override
  Future<PendingRequestActionResult> act(
    PendingRequest request,
    PendingRequestAction action, {
    Map<String, Object?>? input,
  }) async => const PendingRequestActionResult(
    PendingRequestActionResultStatus.unsupported,
  );
}

void main() {
  late AppDatabase database;
  late DriftPendingRequestStore store;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    store = DriftPendingRequestStore(database);
  });

  tearDown(() async {
    await database.close();
  });

  Future<String?> storedValue() async {
    final row = await (database.select(
      database.appSettings,
    )..where((t) => t.key.equals(DriftPendingRequestStore.storageKey)))
        .getSingleOrNull();
    return row?.value;
  }

  test('replaceAll 写入后可完整读回头部快照', () async {
    final original = _snapshot('a', updatedAt: 1000);
    await store.replaceAll([original]);

    final loaded = await store.loadAll();
    expect(loaded, hasLength(1));
    final snapshot = loaded.single;
    expect(snapshot.id, 'a');
    expect(snapshot.version, 'v-a');
    expect(snapshot.kind, PendingRequestKind.operationApproval.name);
    expect(snapshot.status, PendingRequestStatus.pending.name);
    expect(snapshot.summary, '请求 a');
    expect(snapshot.dedupeKey, 'a');
    expect(snapshot.actions.single.action, PendingRequestAction.openReview);
    expect(snapshot.actions.single.label, '查看');
  });

  test('空 replaceAll 移除存储键', () async {
    await store.replaceAll([_snapshot('a', updatedAt: 1)]);
    expect(await storedValue(), isNotNull);

    await store.replaceAll(const []);
    expect(await storedValue(), isNull);
    expect(await store.loadAll(), isEmpty);
  });

  test('坏条目跳过、整值损坏返回空数组', () async {
    final valid = _snapshot('ok', updatedAt: 2);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await database.into(database.appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: DriftPendingRequestStore.storageKey,
        value: jsonEncode([
          valid.toJson(),
          {'id': 'broken'},
          'not-a-map',
        ]),
        updatedAt: now,
      ),
    );

    final loaded = await store.loadAll();
    expect(loaded, hasLength(1));
    expect(loaded.single.id, 'ok');

    await database.into(database.appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: DriftPendingRequestStore.storageKey,
        value: 'not-json',
        updatedAt: now,
      ),
    );
    expect(await store.loadAll(), isEmpty);
  });

  test('Drift 存储 attach-before-start 不清空持久快照', () async {
    await store.replaceAll([_snapshot('old', updatedAt: 1)]);
    final service = PendingRequestService(store: store);
    service.attach(_EmptyAdapter());
    expect(service.find('old'), isNull);
    await service.start();
    expect(service.find('old'), isNotNull);
    expect(service.find('old')!.header.status, PendingRequestStatus.stale);
    service.dispose();
  });

  test('最多保留 100 条且按 updatedAt 保留最新', () async {
    final snapshots = [
      for (var i = 0; i < 105; i++) _snapshot('r$i', updatedAt: i),
    ];
    await store.replaceAll(snapshots);

    final loaded = await store.loadAll();
    expect(loaded, hasLength(100));
    final ids = loaded.map((item) => item.id).toSet();
    // 最旧的 5 条（updatedAt 0..4）应被淘汰。
    for (var i = 0; i < 5; i++) {
      expect(ids, isNot(contains('r$i')));
    }
    expect(ids, contains('r104'));
  });
}