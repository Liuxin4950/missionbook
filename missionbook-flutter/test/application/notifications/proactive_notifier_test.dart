import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/proactive_inbox_store.dart';
import 'package:mission_book/application/notifications/proactive_delivery_policy.dart';
import 'package:mission_book/application/notifications/proactive_notification_port.dart';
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
  Future<void> expireById(String id, {required int now}) async {}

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

  test('ProactiveNotification 编解码保留快捷回复、应用开关与自动应用状态', () {
    const notice = ProactiveNotification(
      inboxId: 'inbox-payload',
      kind: ProactiveNotificationKind.plan,
      title: '新排期建议',
      body: '已为明天补齐练习任务',
      notificationId: 0x50000001,
      missionId: 'm1',
      goalId: 'g1',
      quickReplies: ['太好了', '换到周末', '稍后调整', '第四项被截断'],
      canApplyPlan: true,
      autoApplied: true,
    );

    final decoded = ProactiveNotification.fromPayload(notice.toPayload());
    expect(decoded, isNotNull);
    expect(decoded!.inboxId, 'inbox-payload');
    expect(decoded.kind, ProactiveNotificationKind.plan);
    expect(decoded.missionId, 'm1');
    expect(decoded.goalId, 'g1');
    expect(decoded.quickReplies, ['太好了', '换到周末', '稍后调整']);
    expect(decoded.canApplyPlan, isTrue);
    expect(decoded.autoApplied, isTrue);
  });

  test('ProactiveNotifier 区分待确认排期建议与完全权限已自动调整通知', () async {
    final pendingPlan = ProactiveInboxItem(
      id: 'inbox-pending',
      kind: ProactiveInboxKind.plan,
      missionId: 'm1',
      goalId: 'g1',
      analysisVersion: 1,
      dedupeKey: 'k-pending',
      status: ProactiveInboxStatus.ready,
      question: '可以跳过被覆盖的任务吗？',
      quickRepliesJson: jsonEncode(['可以', '再看看']),
      draftPlanJson: jsonEncode({
        'title': '新排期',
        'items': [
          {
            'itemId': 'i1',
            'kind': 'CREATE',
            'title': '后续练习',
            'scheduledDate': '2026-12-12',
            'plannedMinutes': 30,
          },
        ],
      }),
      error: null,
      attempts: 0,
      availableAt: 0,
      createdAt: 0,
      updatedAt: 0,
      expiresAt: null,
      consumedAt: null,
    );
    final autoAppliedItem = ProactiveInboxItem(
      id: 'inbox-auto',
      kind: ProactiveInboxKind.plan,
      missionId: 'm2',
      goalId: 'g1',
      analysisVersion: 1,
      dedupeKey: 'k-auto',
      status: ProactiveInboxStatus.ready,
      question: '已自动调整后续排期：提前了复习任务',
      quickRepliesJson: jsonEncode(['撤销本次调整']),
      draftPlanJson: jsonEncode({
        'autoApplied': true,
        'planId': 'plan-1',
        'createdIds': ['m3'],
      }),
      error: null,
      attempts: 0,
      availableAt: 0,
      createdAt: 0,
      updatedAt: 0,
      expiresAt: null,
      consumedAt: null,
    );

    var clock = DateTime(2026, 12, 11, 12);
    final store = _FakeInboxStore()..items.add(pendingPlan);
    final port = _FakePort();
    final notifier = ProactiveNotifier(
      inbox: store,
      policy: _policy(store, now: () => clock),
      port: port,
      appForeground: () => false,
    );
    addTearDown(notifier.dispose);

    await notifier.start();

    expect(port.shown, hasLength(1));
    final first = port.shown[0];
    expect(first.title, '新排期建议');
    expect(first.canApplyPlan, isTrue);
    expect(first.autoApplied, isFalse);
    expect(first.quickReplies, ['可以', '再看看']);

    clock = clock.add(const Duration(minutes: 31));
    store.items.add(autoAppliedItem);
    store.emitChange();
    await _settle();

    expect(port.shown, hasLength(2));
    final second = port.shown[1];
    expect(second.title, '已自动调整排期');
    expect(second.canApplyPlan, isFalse);
    expect(second.autoApplied, isTrue);
    expect(second.quickReplies, ['撤销本次调整']);
  });
}