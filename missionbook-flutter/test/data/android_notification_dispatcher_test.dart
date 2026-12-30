import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/notifications/android_notification_dispatcher.dart';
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

  test('待处理请求通知走原生统一渠道并透传动作与文字回复标记', () async {
    const workspace = MethodChannel('mission_book/assistant_workspace');
    final sent = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(workspace, (call) async {
          sent.add(call);
          return call.method == 'showRequestNotification' ? true : null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(workspace, null);
    });
    const notice = PendingRequestNotification(
      requestId: 'supervision:1',
      requestVersion: 'v1',
      title: '书祺 · 执行提醒',
      body: '要回到任务吗？',
      actions: [
        PendingRequestNotificationAction(
          actionId: 'supervision:1|v1|answer:related',
          label: '与任务有关',
        ),
        PendingRequestNotificationAction(
          actionId: 'supervision:1|v1|answer:text',
          label: '补充情况',
          takesText: true,
        ),
      ],
    );
    const port = AndroidPendingRequestNotificationPort();
    await port.show(notice);
    expect(sent.single.method, 'showRequestNotification');
    final arguments = sent.single.arguments as Map;
    expect(arguments['id'], 'supervision:1');
    expect(arguments['openPayload'], notice.toPayload());
    expect(
      arguments['notificationId'],
      PendingRequestNotification.notificationIdFor('supervision:1'),
    );
    expect((arguments['actions'] as List).last['text'], isTrue);

    await port.cancel('supervision:1');
    expect(sent.last.method, 'cancelRequestNotification');
  });

  test('待处理请求通知渠道不可用时抛出 StateError 交由协调器降级', () async {
    const workspace = MethodChannel('mission_book/assistant_workspace');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(workspace, (call) async => false);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(workspace, null);
    });
    const port = AndroidPendingRequestNotificationPort();
    await expectLater(
      port.show(const PendingRequestNotification(
        requestId: 'r1',
        requestVersion: 'v1',
        title: 't',
        body: 'b',
        actions: [],
      )),
      throwsA(isA<StateError>()),
    );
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
