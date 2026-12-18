import 'dart:async';

import 'package:flutter/foundation.dart';

/// 语音只产生文字，业务统一交给 AssistantController。
abstract interface class AssistantSpeech {
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  });
  Future<void> stop();
  Future<void> cancel();
}

/// 可提前加载已有模型的语音实现；预热不得自动下载。
abstract interface class WarmUpSpeech {
  Future<void> warmUp();
}

/// 拥有平台资源的语音实现可在控制器关闭时释放模型与 worker。
abstract interface class DisposableAssistantSpeech {
  Future<void> dispose();
}

/// 语音控制器对外的统一阶段；页面、悬浮球和后台保留策略共用同一投影。
enum AssistantVoicePhase {
  idle,
  starting,
  listening,
  transcribing,
  cancelling;

  /// 是否占用麦克风或转写资源。取消中不再算活动会话。
  bool get active =>
      this == AssistantVoicePhase.starting ||
      this == AssistantVoicePhase.listening ||
      this == AssistantVoicePhase.transcribing;
}

/// 工作区内的聊天、语音试用和原生录音共享同一个入口。申请与归还均同步完成。
class AssistantVoiceAccess extends ChangeNotifier {
  Object? _owner;

  bool occupiedByOther(Object owner) =>
      _owner != null && !identical(_owner, owner);

  bool acquire(Object owner) {
    if (_owner != null) return false;
    _owner = owner;
    notifyListeners();
    return true;
  }

  bool release(Object owner) {
    if (!identical(_owner, owner)) return false;
    _owner = null;
    notifyListeners();
    return true;
  }
}

class AssistantVoiceController extends ChangeNotifier {
  AssistantVoiceController(
    this._speech, {
    AssistantVoiceAccess? access,
    this.startTimeout = const Duration(seconds: 15),
    this.operationTimeout = const Duration(seconds: 70),
    this.listeningLimit = const Duration(seconds: 50),
  }) : access = access ?? AssistantVoiceAccess() {
    this.access.addListener(_accessChanged);
  }

  final AssistantVoiceAccess access;
  final AssistantSpeech _speech;
  final Duration startTimeout;
  final Duration operationTimeout;
  final Duration listeningLimit;
  String text = '';
  String? error;
  bool listening = false;
  bool starting = false;
  bool stopping = false;
  int _generation = 0;
  bool _closed = false;
  Timer? _watchdog;
  Timer? _ticker;
  final _elapsed = Stopwatch();
  int get elapsedSeconds => _elapsed.elapsed.inSeconds;
  Future<void>? _cancellation;
  Future<void>? _closing;
  bool _cancelling = false;

  bool get busy => starting || stopping || _cancelling || occupiedElsewhere;
  bool get canStart => !_closed && !busy && !listening;
  bool get occupiedElsewhere => access.occupiedByOther(this);

  void _accessChanged() {
    if (!_closed) notifyListeners();
  }

  void _publishPhase() {
    if (phase == AssistantVoicePhase.idle && access.release(this)) return;
    if (!_closed) notifyListeners();
  }

  /// 单一阶段投影，避免 UI 与平台同步各自拼装布尔状态。
  AssistantVoicePhase get phase {
    if (_cancelling) return AssistantVoicePhase.cancelling;
    if (starting) return AssistantVoicePhase.starting;
    if (listening) return AssistantVoicePhase.listening;
    if (stopping) return AssistantVoicePhase.transcribing;
    return AssistantVoicePhase.idle;
  }

  /// 是否处于需要持续资源的语音会话中。
  bool get active => phase.active;

  /// 页面打开后可在后台加载已有模型；失败由下一次 start 再重试。
  Future<void> warmUp() async {
    final speech = _speech;
    if (speech is WarmUpSpeech) await (speech as WarmUpSpeech).warmUp();
  }

  void editText(String value) {
    if (_closed || listening || busy) return;
    ++_generation; // 手动修正后不再接受这一段识别迟到的最终文字。
    text = value;
    notifyListeners();
  }

  Future<void> start() async {
    if (!canStart) return;
    final generation = ++_generation;
    starting = true;
    text = '';
    error = null;
    _elapsed.reset();
    if (!access.acquire(this)) {
      starting = false;
      return;
    }
    if (_closed || generation != _generation) return;
    var finished = false;
    bool current() => !_closed && generation == _generation;
    void complete([String? failure]) {
      if (!current() || finished) return;
      finished = true;
      _watchdog?.cancel();
      _ticker?.cancel();
      _elapsed.stop();
      stopping = false;
      listening = false;
      error = failure;
      _publishPhase();
    }

    try {
      final available = await _speech
          .start(
            onText: (value) {
              if (current() && !finished) {
                text = value;
                notifyListeners();
              }
            },
            onProcessing: () {
              if (!current() || finished) return;
              _watchdog?.cancel();
              _ticker?.cancel();
              _elapsed.stop();
              listening = false;
              starting = false;
              stopping = true;
              notifyListeners();
            },
            onDone: () => complete(),
            onError: complete,
          )
          .timeout(startTimeout);
      if (!current()) return;
      listening = available && !finished && !stopping;
      if (!available) error ??= '语音识别不可用或麦克风未获授权，可以重试或改用文字。';
      if (listening) {
        _elapsed.start();
        _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (current() && listening) notifyListeners();
        });
        _watchdog = Timer(listeningLimit, stop);
      }
    } on TimeoutException {
      if (current()) {
        ++_generation; // 迟到的权限/识别回调不能重新开启这一轮。
        starting = false;
        listening = false;
        error = '语音启动超时，请检查麦克风权限，或改用文字。';
        unawaited(_cancel(clear: false));
        notifyListeners();
      }
    } catch (_) {
      if (current()) error = '无法启动语音识别，请检查麦克风权限或改用文字。';
    } finally {
      if (current()) {
        starting = false;
        _publishPhase();
      }
    }
  }

  Future<void> stop() async {
    if (_closed || stopping || _cancelling || (!listening && !starting)) return;
    if (starting) {
      await cancel();
      return;
    }
    _watchdog?.cancel();
    _ticker?.cancel();
    _elapsed.stop();
    listening = false;
    final generation = _generation;
    bool current() => !_closed && generation == _generation;
    stopping = true;
    notifyListeners();
    try {
      await _speech.stop().timeout(operationTimeout);
    } catch (_) {
      if (current()) {
        error = '语音未能及时结束，已保留现有文字，可以检查后发送。';
        unawaited(_cancel(clear: false));
      }
    } finally {
      if (current() && stopping) {
        ++_generation;
        listening = false;
        stopping = false;
        _publishPhase();
      }
    }
  }

  Future<void> _cancelSystem() async {
    try {
      await _speech.cancel().timeout(const Duration(seconds: 3));
    } catch (_) {
      // UI 已撤销这一轮；迟到回调由 generation 隔离，平台恢复后仍可再试。
    }
  }

  Future<void> cancel() async {
    if (!occupiedElsewhere) await _cancel(clear: true);
  }

  /// 关闭控制器并等待录音、网络客户端及本地模型资源释放。
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    access.removeListener(_accessChanged);
    ++_generation;
    _watchdog?.cancel();
    _ticker?.cancel();
    _elapsed.stop();
    try {
      await _cancel(clear: true);
    } finally {
      final speech = _speech;
      if (speech is DisposableAssistantSpeech) {
        await (speech as DisposableAssistantSpeech).dispose();
      }
    }
  }

  Future<void> _cancel({required bool clear}) {
    // 关闭/重试/生命周期可能同时取消；所有调用共享同一次资源释放。
    final pending = _cancellation;
    if (pending != null) return pending;
    final operation = _cancelCurrent(clear: clear);
    _cancellation = operation;
    return operation.whenComplete(() => _cancellation = null);
  }

  Future<void> _cancelCurrent({required bool clear}) async {
    ++_generation;
    _watchdog?.cancel();
    _ticker?.cancel();
    _elapsed.stop();
    starting = false;
    stopping = false;
    listening = false;
    _cancelling = true;
    if (clear) {
      text = '';
      error = null;
    }
    if (!_closed) notifyListeners();
    try {
      await _cancelSystem();
    } finally {
      _cancelling = false;
      _publishPhase();
    }
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
