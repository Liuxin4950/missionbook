import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/lifecycle/close_resources.dart';
import 'package:mission_book/application/notifications/notification_ports.dart';

void main() {
  test('通知初始化正常完成时保留结果，不记录失败', () async {
    final gate = Completer<void>();
    final failures = <String>[];
    final bounded = boundNotificationRuntime(
      gate.future,
      name: 'notification initialization',
      timeout: const Duration(milliseconds: 50),
      onError: (name, error, stack) => failures.add(name),
    );
    gate.complete();
    await bounded;
    expect(failures, isEmpty);
  });

  test('平台 Future 永不完成时，限时记录失败并返回', () async {
    final failures = <String>[];
    final watch = Stopwatch()..start();
    await boundNotificationRuntime(
      Completer<void>().future,
      name: 'notification retry',
      timeout: const Duration(milliseconds: 30),
      onError: (name, error, stack) => failures.add(name),
    );
    expect(failures, ['notification retry']);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('关闭/恢复等待通知 Future 时不会无限阻塞', () async {
    final failures = <String>[];
    final bounded = boundNotificationRuntime(
      Completer<void>().future,
      name: 'notification initialization',
      timeout: const Duration(milliseconds: 30),
      onError: (name, error, stack) => failures.add(name),
    );
    final watch = Stopwatch()..start();
    final stopped = await closeResources([
      (name: 'notification initialization', close: () => bounded!),
      (name: 'database', close: () {}),
    ], onError: (name, error, stack) => failures.add(name));
    expect(stopped, isTrue);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect(failures, ['notification initialization']);
  });
}