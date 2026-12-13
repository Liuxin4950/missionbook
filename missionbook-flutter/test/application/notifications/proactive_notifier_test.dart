import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/proactive_inbox_store.dart';
import 'package:mission_book/application/notifications/proactive_delivery_policy.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/notifications/proactive_notifier.dart';
import 'package:mission_book/application/notifications/proactive_preferences.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/notifications/proactive_notification.dart';

ProactiveInboxItem _item(String id, {String missionId = 'mission-1'}) =>
    ProactiveInboxItem(
      id: id,
      kind: ProactiveInboxKind.recover,
      missionId: missionId,
      goalId: null,
      analysisVersion: 1,
      dedupeKey: 'key-$id',
      status: ProactiveInboxStatus.ready,
      question: '这个任务卡住了，要拆小步骤吗？',
      quickRepliesJson: null,
      draftPlanJson: null,
      error: null,
      attempts: 0,
      availableAt: 0,
      createdAt: 0,
      updatedAt: 0,
      expiresAt: null,
      consumedAt: null,
    );

class _FakeInboxStore implements ProactiveInboxStore {
  final _changes = StreamController<void>.broadcast();
  final items = <ProactiveInboxItem>[];
  final findByIdCalls = <String>[];

  void emitChange() => _changes.add(null);

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<List<ProactiveInboxItem>> list({
    Set<ProactiveInboxStatus>? statuses,
  }) async => [
    for (final item in items)
      if (statuses == null || statuses.contains(item.status)) item,
  ];

  @override
  Future<ProactiveInboxItem?> findById(String id) async {
    findByIdCalls.add(id);
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<ProactiveInboxItem?> findByDedupeKey(String dedupeKey) async =>
      items.where((item) => item.dedupeKey == dedupeKey).firstOrNull;

  @override
  Future<ProactiveInboxItem?> claimNext({required int now}) async => null;

  @override
  Future<void> upsert(ProactiveInboxDraft draft, {required int now}) async {}

  @override
  Future<void> publishReady(
    ProactiveInboxDraft draft, {
    required String question,
    required String quickRepliesJson,
    required int now,
  }) async {}

  @override
  Future<void> markSeen(String id, {required int now}) async {}

  @override
  Future<void> consume(String id, {required int now}) async {}

  @override
  Future<void> dismiss(String id, {required int now}) async {}

  @override
  Future<void> completeGeneration(
    String id, {
    required String question,
    required String quickRepliesJson,
    String? draftPlanJson,
    required int now,
  }) async {}

  @override
  Future<void> failGeneration(
    String id, {
    required String error,
    required int availableAt,
    required int now,
  }) async {}

  @override
  Future<void> retryFailed(String id, {required int now}) async {}

  @override
  Future<int> expireDue({required int now}) async => 0;

  @override
  Future<int> expireForMission(String missionId, {required int now}) async =>
      0;

  @override
  Future<int> expireForGoal(String goalId, {required int now}) async => 0;

  @override
  Future<int> recoverGenerating({required int now}) async => 0;

  @override
  Future<int> releaseGenerating(String id, {required int now}) async => 0;

  @override
  Future<void> close() async => _changes.close();

  @override
  Future<void> reset() async {}
}

class _FakePreferencesStore implements ProactivePreferencesStore {
  ProactivePreferences _value = const ProactivePreferences();


  File get file => File('proactive_preferences.json');

  @override
  ProactivePreferences get value => _value;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<void> load() async {}

  @override
  Future<void> save(ProactivePreferences value) async => _value = value;
}

class _FakePort implements ProactiveNotificationPort {
  _FakePort({this.supported = true});

  @override
  final bool supported;
  final shown = <ProactiveNotification>[];
  final cancelled = <String>[];

  @override
  Future<void> show(ProactiveNotification notice) async => shown.add(notice);

  @override
  Future<void> cancel(String inboxId) async => cancelled.add(inboxId);
}

ProactiveDeliveryPolicy _policy(
  ProactiveInboxStore inbox, {
  DateTime Function()? now,
}) => ProactiveDeliveryPolicy(
  preferences: _FakePreferencesStore(),
  inbox: inbox,
  now: now ?? () => DateTime(2026, 12, 11, 12),
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('后台按策略发系统通知并确认送达', () async {
    final store = _FakeInboxStore()..items.add(_item('inbox-1'));
    final port = _FakePort();
    final notifier = ProactiveNotifier(
      inbox: store,
      policy: _policy(store),
      port: port,
      appForeground: () => false,
    );
    addTearDown(notifier.dispose);

    await notifier.start();

    expect(port.shown, hasLength(1));
    expect(port.shown.single.inboxId, 'inbox-1');
    expect(port.shown.single.notificationId & 0xF0000000, 0x50000000);
  });

  test('前台只应用内展示，退后台后重新评估并补发', () async {
    final store = _FakeInboxStore()..items.add(_item('inbox-1'));
    var foreground = true;
    final port = _FakePort();
    final notifier = ProactiveNotifier(
      inbox: store,
      policy: _policy(store),
      port: port,
      appForeground: () => foreground,
    );
    addTearDown(notifier.dispose);

    await notifier.start();
    expect(port.shown, isEmpty);

    foreground = false;
    await notifier.onForegroundChanged(false);
    expect(port.shown, hasLength(1));
  });

  test('同一 ready 项只通知一次，消费后撤销系统通知', () async {
    final store = _FakeInboxStore()..items.add(_item('inbox-1'));
    var now = DateTime(2026, 12, 11, 12);
    final port = _FakePort();
    final notifier = ProactiveNotifier(
      inbox: store,
      policy: _policy(store, now: () => now),
      port: port,
      appForeground: () => false,
    );
    addTearDown(notifier.dispose);

    await notifier.start();
    expect(port.shown, hasLength(1));

    // 冷却已过再触发一次变更：去重只靠内存已通知记录，不靠策略限频。
    now = now.add(const Duration(minutes: 31));
    store.emitChange();
    await _settle();
    expect(port.shown, hasLength(1));

    store.items.clear();
    store.emitChange();
    await _settle();
    expect(port.cancelled, ['inbox-1']);
  });

  test('不支持系统通知的平台只保留应用内入口', () async {
    final store = _FakeInboxStore()..items.add(_item('inbox-1'));
    final port = _FakePort(supported: false);
    final notifier = ProactiveNotifier(
      inbox: store,
      policy: _policy(store),
      port: port,
      appForeground: () => false,
    );
    addTearDown(notifier.dispose);

    await notifier.start();

    expect(port.shown, isEmpty);
  });
}