import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/notifications/proactive_notifications.dart';
import 'package:mission_book/data/notifications/proactive_preferences_store.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';

class _FakeInbox implements ProactiveInboxStore {
  _FakeInbox(this.items);

  final List<ProactiveInboxItem> items;

  @override
  final Stream<void> changes = const Stream.empty();

  @override
  Future<List<ProactiveInboxItem>> list({
    Set<ProactiveInboxStatus>? statuses,
  }) async => [
    for (final item in items)
      if (statuses == null || statuses.contains(item.status)) item,
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

ProactiveInboxItem _item({
  required String id,
  required ProactiveInboxStatus status,
  int updatedAt = 0,
  String missionId = 'mission-1',
  String? goalId,
}) => ProactiveInboxItem(
  id: id,
  kind: ProactiveInboxKind.review,
  missionId: missionId,
  goalId: goalId,
  analysisVersion: 1,
  dedupeKey: id,
  status: status,
  question: null,
  quickRepliesJson: null,
  draftPlanJson: null,
  error: null,
  attempts: 0,
  availableAt: 0,
  createdAt: updatedAt,
  updatedAt: updatedAt,
  expiresAt: null,
  consumedAt: null,
);

void main() {
  late Directory directory;
  late ProactivePreferencesStore preferences;
  late DateTime clock;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('proactive_policy');
    preferences = FileProactivePreferencesStore(
      File('${directory.path}/proactive_preferences.json'),
    );
    clock = DateTime(2026, 12, 11, 12);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  ProactiveDeliveryPolicy policyWith(List<ProactiveInboxItem> items) =>
      ProactiveDeliveryPolicy(
        preferences: preferences,
        inbox: _FakeInbox(items),
        now: () => clock,
      );

  final item = _item(id: 'notice-1', status: ProactiveInboxStatus.ready);

  test('系统通知关闭时只进应用内', () async {
    await preferences.save(
      const ProactivePreferences(systemNotificationsEnabled: false),
    );
    final decision = await policyWith(
      const [],
    ).decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.inAppOnly);
  });

  test('安静时段支持跨午夜', () async {
    clock = DateTime(2026, 12, 11, 2);
    final decision = await policyWith(
      const [],
    ).decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.inAppOnly);

    clock = DateTime(2026, 12, 11, 8);
    final outside = await policyWith(
      const [],
    ).decide(item, appForeground: false);
    expect(outside, ProactiveDeliveryDecision.systemNotification);
  });

  test('最新三条均被忽略时降频', () async {
    final decision = await policyWith([
      _item(id: 'old-1', status: ProactiveInboxStatus.dismissed, updatedAt: 1),
      _item(id: 'old-2', status: ProactiveInboxStatus.dismissed, updatedAt: 2),
      _item(id: 'old-3', status: ProactiveInboxStatus.dismissed, updatedAt: 3),
    ]).decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.inAppOnly);
  });

  test('最新一条已消费则恢复系统通知', () async {
    final decision = await policyWith([
      _item(id: 'old-1', status: ProactiveInboxStatus.dismissed, updatedAt: 1),
      _item(id: 'old-2', status: ProactiveInboxStatus.dismissed, updatedAt: 2),
      _item(id: 'old-3', status: ProactiveInboxStatus.dismissed, updatedAt: 3),
      _item(id: 'done', status: ProactiveInboxStatus.consumed, updatedAt: 4),
    ]).decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.systemNotification);
  });

  test('冷却未到时暂缓', () async {
    final policy = policyWith(const []);
    await policy.confirmDelivered(item);
    clock = clock.add(const Duration(minutes: 10));
    final decision = await policy.decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.suppressed);
  });

  test('小时上限达到后暂缓', () async {
    await preferences.save(
      const ProactivePreferences(cooldownMinutes: 0, hourlyLimit: 1),
    );
    final policy = policyWith(const []);
    await policy.confirmDelivered(item);
    final decision = await policy.decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.suppressed);
  });

  test('同一待办重复确认不重复计数', () async {
    await preferences.save(
      const ProactivePreferences(cooldownMinutes: 0, hourlyLimit: 1),
    );
    final policy = policyWith(const []);
    await policy.confirmDelivered(item);
    await policy.confirmDelivered(item);
    final decision = await policy.decide(item, appForeground: false);
    expect(decision, ProactiveDeliveryDecision.suppressed);
  });

  test('前台只进应用内，后台正常发系统通知', () async {
    final policy = policyWith(const []);
    final foreground = await policy.decide(item, appForeground: true);
    expect(foreground, ProactiveDeliveryDecision.inAppOnly);
    final background = await policy.decide(item, appForeground: false);
    expect(background, ProactiveDeliveryDecision.systemNotification);
  });
}