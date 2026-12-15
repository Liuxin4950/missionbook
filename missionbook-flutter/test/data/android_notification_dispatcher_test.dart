import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/notifications/android_notification_dispatcher.dart';
import 'package:mission_book/domain/entities/interaction_entities.dart';
import 'package:mission_book/domain/notifications/notification_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pluginChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const appearanceChannel = MethodChannel(
    'mission_book/notification_appearance',
  );
  final calls = <MethodCall>[];
  late AndroidNotificationDispatcher dispatcher;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls.clear();
    for (final channel in [pluginChannel, appearanceChannel]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'prepare' ? 7 : null;
          });
    }
    dispatcher = AndroidNotificationDispatcher(
      plugin: FlutterLocalNotificationsPlugin(),
      exactAlarmsAllowed: false,
    );
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    for (final channel in [pluginChannel, appearanceChannel]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
  });

  ReminderRequest request(ReminderKind kind) => ReminderRequest(
    idempotencyKey: 'execution-test',
    notificationId: 42,
    missionId: 'mission',
    scheduleRevisionId: 'schedule',
    kind: kind,
    title: '阅读',
    body: '事实摘要',
    expectedSequence: 2,
    candidateEventIds: const {'pause': 'pause-id', 'resume': 'resume-id'},
    focusMilliseconds: kind == ReminderKind.upcomingReminder ? null : 75000,
    projectedAt: DateTime.utc(2026, 10, 26),
    budgetMinutes: 30,
  );

  for (final kind in [
    ReminderKind.executionRunning,
    ReminderKind.executionPaused,
  ]) {
    test('执行通知 $kind 静默更新且保留动作和身份，自定义内容接收同一摘要', () async {
      final projected = request(kind);
      await dispatcher.show(projected);
      expect(calls.map((call) => call.method), [
        'prepare',
        'show',
        'decorateExecution',
      ]);
      final sent = calls[1].arguments as Map;
      final android = sent['platformSpecifics'] as Map;
      expect(android['channelId'], 'mission_execution_v2');
      expect(android['importance'], Importance.low.value);
      expect(android['silent'], isTrue);
      expect(android['onlyAlertOnce'], isTrue);
      expect(android['autoCancel'], isFalse);
      expect(android['ongoing'], isTrue);
      expect(android['usesChronometer'], kind == ReminderKind.executionRunning);
      if (kind == ReminderKind.executionRunning) {
        expect(
          android['when'],
          projected.projectedAt!.millisecondsSinceEpoch - 75000,
        );
      }
      expect(
        android['icon'],
        kind == ReminderKind.executionRunning
            ? 'ic_stat_running'
            : 'ic_stat_paused',
      );
      final actions = android['actions'] as List;
      expect(
        (actions.single as Map)['id'],
        kind == ReminderKind.executionRunning ? 'stop' : 'resume',
      );
      expect((actions.single as Map)['cancelNotification'], isFalse);
      final payload = ReminderRequest.fromPayload(sent['payload'] as String)!;
      expect(payload.expectedSequence, 2);
      expect(payload.candidateEventIds, projected.candidateEventIds);
      final custom = calls.last.arguments as Map;
      expect(custom['focusMilliseconds'], 75000);
      expect(custom['running'], kind == ReminderKind.executionRunning);
      expect(custom['id'], 42);
      expect(custom['token'], 7);
      expect(custom['focusParams'], contains('param_island'));
      await dispatcher.cancel(42);
      expect(calls[calls.length - 2].method, 'invalidate');
      expect(calls.last.method, 'cancel');
    });
  }

  test('外观扩展失败时保留标准系统秒表与原动作', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appearanceChannel, (_) async {
          throw PlatformException(code: 'appearance_unavailable');
        });
    await dispatcher.show(request(ReminderKind.executionRunning));
    final android = (calls.single.arguments as Map)['platformSpecifics'] as Map;
    expect(android['usesChronometer'], isTrue);
    expect(android['ongoing'], isTrue);
    expect((android['actions'] as List), hasLength(1));
  });

  test('计划提醒继续用提醒频道和单色图标，不套执行计时布局', () async {
    await dispatcher.show(request(ReminderKind.upcomingReminder));
    expect(calls, hasLength(1));
    final android = (calls.single.arguments as Map)['platformSpecifics'] as Map;
    expect(android['channelId'], 'mission_reminders');
    expect(android['importance'], Importance.high.value);
    expect(android['icon'], 'ic_stat_mission');
    expect(android['ongoing'], isTrue);
    expect(android['autoCancel'], isFalse);
  });

  test('到点待确认仍常驻且冻结计时，没有继续按钮', () async {
    await dispatcher.show(request(ReminderKind.executionStopped));
    final sent = calls[1].arguments as Map;
    final android = sent['platformSpecifics'] as Map;
    expect(android['ongoing'], isTrue);
    expect(android['autoCancel'], isFalse);
    expect(android['usesChronometer'], isFalse);
    expect(android['actions'], isEmpty);
    expect((calls.last.arguments as Map)['stopped'], isTrue);
  });

  test('主动通知动作按 option ID 路由并携带请求版本，不序列化选项正文', () async {
    const notice = ProactiveNotification(
      inboxId: 'inbox-plan',
      kind: ProactiveNotificationKind.plan,
      title: '计划建议',
      body: '有一个待处理的任务建议，点击查看',
      notificationId: 0x50000003,
      requestId: 'proactive:inbox-plan',
      requestVersion: 'plan-version-1',
      options: [
        InteractionOption(id: 'opt-1', label: '改到周末'),
        InteractionOption(id: 'opt-2', label: '先保持不变'),
        InteractionOption(id: 'apply', label: '一键应用'),
      ],
      canApplyPlan: true,
    );

    await dispatcher.proactivePort.show(notice);

    final sent = calls.single.arguments as Map;
    final android = sent['platformSpecifics'] as Map;
    final actions = android['actions'] as List;
    expect(actions.map((action) => (action as Map)['id']), [
      'proactive_answer_apply',
      'proactive_answer_opt-1',
      'proactive_answer_opt-2',
    ]);
    final payload = sent['payload'] as String;
    final decoded = jsonDecode(payload) as Map<String, Object?>;
    expect(decoded['proactiveRequestId'], 'proactive:inbox-plan');
    expect(decoded['proactiveRequestVersion'], 'plan-version-1');
    expect(payload, isNot(contains('改到周末')));
  });

  test('外观失效通道失败仍撤销系统通知，不阻断后续对账', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(appearanceChannel, (_) async {
          throw PlatformException(code: 'appearance_unavailable');
        });
    await dispatcher.cancel(42);
    expect(calls.single.method, 'cancel');
  });
}
