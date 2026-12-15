import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/domain/entities/interaction_entities.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';

void main() {
  test('payload 携带主动标记并可从点击内容还原', () {
    final id = ProactiveNotification.notificationIdFor('inbox-1');
    final notice = ProactiveNotification(
      inboxId: 'inbox-1',
      kind: ProactiveNotificationKind.recover,
      title: '主动助手',
      body: '这个任务已暂停多次，要拆小当前步骤吗？',
      notificationId: id,
      requestId: 'proactive:inbox-1',
      requestVersion: 'version-1',
      missionId: 'mission-1',
      goalId: 'goal-1',
      options: const [InteractionOption(id: 'opt-1', label: '先看复盘')],
    );

    final raw = notice.toPayload();
    expect(raw, contains('proactiveInboxId'));
    expect(raw, contains('proactiveKind'));

    final parsed = ProactiveNotification.fromPayload(raw);
    expect(parsed, isNotNull);
    expect(parsed!.inboxId, 'inbox-1');
    expect(parsed.kind, ProactiveNotificationKind.recover);
    expect(parsed.requestId, 'proactive:inbox-1');
    expect(parsed.requestVersion, 'version-1');
    expect(parsed.missionId, 'mission-1');
    expect(parsed.goalId, 'goal-1');
    expect(parsed.notificationId, id);
  });

  test('通知 ID 固定在高位独立命名空间且同 inbox 稳定', () {
    final first = ProactiveNotification.notificationIdFor('inbox-a');
    final second = ProactiveNotification.notificationIdFor('inbox-a');
    expect(first, second);
    expect(first & 0xF0000000, 0x50000000);
    expect(
      ProactiveNotification.notificationIdFor('inbox-b') & 0xF0000000,
      0x50000000,
    );
  });

  test('任务提醒或损坏内容不会被误判为主动通知', () {
    expect(ProactiveNotification.fromPayload(null), isNull);
    expect(ProactiveNotification.fromPayload(''), isNull);
    expect(ProactiveNotification.fromPayload('not-json'), isNull);
    expect(ProactiveNotification.fromPayload('{}'), isNull);
    expect(
      ProactiveNotification.fromPayload('{"missionId":"mission-1"}'),
      isNull,
    );
    expect(
      ProactiveNotification.fromPayload(
        '{"proactiveInboxId":"inbox-1","proactiveKind":"unknown"}',
      ),
      isNull,
    );
  });

  test('通知 payload 携带请求身份与版本且不复制选项正文', () {
    const notice = ProactiveNotification(
      inboxId: 'inbox-stable',
      kind: ProactiveNotificationKind.recover,
      title: '主动助手',
      body: '有一个待处理建议',
      notificationId: 0x50000002,
      requestId: 'proactive:inbox-stable',
      requestVersion: 'stable-version',
      options: [
        InteractionOption(id: 'opt-1', label: '今天处理'),
        InteractionOption(id: 'opt-2', label: '改到明天'),
      ],
    );

    final payload = notice.toPayload();

    expect(payload, contains('"proactiveRequestId":"proactive:inbox-stable"'));
    expect(payload, contains('"proactiveRequestVersion":"stable-version"'));
    expect(payload, isNot(contains('今天处理')));
    expect(payload, isNot(contains('proactiveQuickReplies')));
  });
}
