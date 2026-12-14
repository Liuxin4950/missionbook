import 'package:flutter_test/flutter_test.dart';

/// 以明确就绪条件推进帧：满足 [condition] 立即返回，超过 [maxFrames] 帧仍未满足即失败。
///
/// 性能用例涉及文本输入光标等持续调度帧的控件，`pumpAndSettle` 可能长时间无法稳定；
/// 这里改用可复现的显式条件，并保证有界退出，杜绝无限等待。
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration step = const Duration(milliseconds: 16),
  int maxFrames = 600,
  String? reason,
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    if (condition()) return;
    await tester.pump(step);
  }
  if (condition()) return;
  fail(reason ?? '未在 $maxFrames 帧内满足就绪条件');
}

/// 推进到没有待调度帧为止（有界），替代无上限的 `pumpAndSettle`。
Future<void> pumpUntilIdle(
  WidgetTester tester, {
  Duration step = const Duration(milliseconds: 16),
  int maxFrames = 600,
  String? reason,
}) => pumpUntil(
  tester,
  () => !tester.binding.hasScheduledFrame,
  step: step,
  maxFrames: maxFrames,
  reason: reason ?? '界面在 $maxFrames 帧内仍持续调度帧',
);

/// 用真实异步推进数据库、文件等宿主工作，再回到帧驱动。
///
/// `WidgetTester.pump` 只推进假时钟，不会执行真实 I/O；性能夹具依赖内存数据库时
/// 需要显式让真实事件循环跑完。
Future<void> flushRealAsync(
  WidgetTester tester, {
  Duration wait = const Duration(milliseconds: 150),
}) async {
  await tester.runAsync(() => Future<void>.delayed(wait));
}