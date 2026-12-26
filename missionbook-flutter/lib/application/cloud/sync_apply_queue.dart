import 'dart:async';

/// 同一工作区的快照和模型配置应用按顺序执行，防止后台服务同时被停止或重建。
class SyncApplyQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    await previous;
    try {
      return await action();
    } finally {
      done.complete();
    }
  }
}
