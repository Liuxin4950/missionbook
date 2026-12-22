import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'assistant_call_words.dart';
import 'assistant_settings.dart';
import 'assistant_speech.dart';
import 'assistant_spoken_chunk.dart';

/// Platform audio and speech output. Audio is 16 kHz mono PCM16, little endian.
abstract interface class AssistantCallAudio {
  Stream<Uint8List> get audioFrames;
  Future<void> startCapture();
  Future<void> stopCapture();
  Future<void> setMuted(bool muted);
  Future<void> setSpeaker(bool on);
  Future<void> setSpeechRate(double rate);

  /// Completes when playback finishes, fails, or is stopped.
  Future<void> speak(String text);
  Future<void> stopSpeaking();
}

abstract interface class AssistantCallTranscriber {
  Future<String> transcribe(Uint8List pcm);
  Future<void> cancel();
}

/// Fixed, non-sensitive causes that are safe to show to the user.
enum AssistantCallRecognitionFailure {
  offlineModelMissing,
  remoteNotConfigured,
  busy,
  unavailable,
  noSpeech,
  timeout,
  authFailed,
}

class AssistantCallRecognitionException implements Exception {
  const AssistantCallRecognitionException(this.reason);
  final AssistantCallRecognitionFailure reason;

  String get userMessage => switch (reason) {
    AssistantCallRecognitionFailure.offlineModelMissing =>
      '离线语音模型未安装，请先在语音设置中下载。',
    AssistantCallRecognitionFailure.remoteNotConfigured =>
      '录音转写服务未配置，请先完成语音设置。',
    AssistantCallRecognitionFailure.busy => '语音识别正在进行，请稍后重试。',
    AssistantCallRecognitionFailure.unavailable => '语音识别失败，请检查语音设置后重试。',
    AssistantCallRecognitionFailure.noSpeech => '没有听清，请再说一次。',
    AssistantCallRecognitionFailure.timeout => '语音识别超时，请重试。',
    AssistantCallRecognitionFailure.authFailed => '录音转写服务拒绝访问，请检查独立转写 API Key。',
  };
}

/// 通话第一条语音消息附带的口语化提示。
const assistantCallSpokenHint =
    '（这是一通语音通话，我说的话会经过语音识别。请简短、口语化地回答，不要使用 Markdown、列表、表格或代码块。）';

/// 被打断后随下一条语音消息告知模型的说明。
String assistantCallCutNote(String heard) {
  final tail = heard.trim();
  if (tail.isEmpty) return '（我刚才插话打断了你的回答，还没听到内容。）';
  final snippet = tail.length > 30
      ? '…${tail.substring(tail.length - 30)}'
      : tail;
  return '（我刚才插话打断了你的回答，只听到“$snippet”，后面的内容没听到。）';
}

enum AssistantCallPhase {
  idle,
  starting,
  listening,
  transcribing,
  speaking,
  error,
}

enum AssistantCallMessageSpeaker { user, assistant }

/// A message shown in the compact call transcript.
@immutable
class AssistantCallMessage {
  const AssistantCallMessage({
    required this.id,
    required this.speaker,
    required this.text,
    this.streaming = false,
  });

  final String id;
  final AssistantCallMessageSpeaker speaker;
  final String text;
  final bool streaming;

  Map<String, Object?> toState() => {
    'id': id,
    'speaker': speaker.name,
    'text': text,
    'streaming': streaming,
  };
}

/// One authority for call state; platform events and late futures are scoped to
/// the call generation so they cannot revive a finished session.
class AssistantVoiceCall extends ChangeNotifier {
  AssistantVoiceCall({
    required this.audio,
    required this.transcriber,
    required this.access,
    required this.submit,
    this.readSettings,
    this.energyThreshold = 500,
    this.minimumSpeech = const Duration(milliseconds: 300),
    this.maxUtterance = const Duration(seconds: 25),
    this.startTimeout = const Duration(seconds: 15),
    this.bargeInAvailable = true,
  });

  final AssistantCallAudio audio;
  final AssistantCallTranscriber transcriber;
  final AssistantVoiceAccess access;
  final Future<void> Function(String text) submit;

  /// 每次开始通话时读取最新设置；通话中可通过 [updateSettings] 应用修改。
  final AssistantCallSettings Function()? readSettings;
  final int energyThreshold;
  final Duration minimumSpeech;
  final Duration maxUtterance;
  final Duration startTimeout;

  /// Only enable interruption where echo suppression has been verified.
  final bool bargeInAvailable;
  bool get canBargeIn => bargeInAvailable && _settings.bargeIn;

  AssistantCallSettings _settings = const AssistantCallSettings();
  double _appliedRate = 1.0;
  bool speaker = true;
  bool _hinted = false;
  bool _utteranceOverPlayback = false;
  String? _interruptedHeard;
  String _heardSpoken = '';
  AssistantCallPhase phase = AssistantCallPhase.idle;
  bool muted = false;
  String transcript = '';
  String reply = '';
  String? error;
  final List<AssistantCallMessage> _messages = [];
  String? _replyMessageId;
  int _nextMessageId = 0;

  List<AssistantCallMessage> get messages =>
      List<AssistantCallMessage>.unmodifiable(_messages);
  bool get active => _active;
  bool _active = false;
  bool _disposed = false;
  bool _playing = false;
  bool _speechOutputReleased = true;
  bool get speechOutputReleased => _speechOutputReleased;
  int _generation = 0;
  int _speechGeneration = 0;
  StreamSubscription<Uint8List>? _frames;
  Future<void>? _captureStarting;
  Future<void>? _ending;
  Future<void>? _replyStopping;
  final BytesBuilder _utterance = BytesBuilder(copy: false);
  final Queue<Uint8List> _preroll = Queue<Uint8List>();
  int _prerollBytes = 0;
  int _speechBytes = 0;
  int _continuousSpeechBytes = 0;
  int _silenceBytes = 0;
  bool _hearing = false;
  bool _interrupted = false;
  int _pendingTranscriptions = 0;
  Future<void> _transcriptionQueue = Future<void>.value();
  Future<void> _speechQueue = Future<void>.value();
  Future<void> _controlQueue = Future<void>.value();
  Object? _replyId;
  Object? _interruptedReplyId;
  String _spokenPrefix = '';

  static const int _bytesPerSecond = 32000;
  int _bytes(Duration duration) =>
      (_bytesPerSecond * duration.inMicroseconds) ~/
      Duration.microsecondsPerSecond;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_active || _disposed || _ending != null) return;
    if (!access.acquire(this)) {
      error = '麦克风正在被其他语音功能使用。';
      phase = AssistantCallPhase.error;
      _notify();
      return;
    }
    final generation = ++_generation;
    _active = true;
    _pendingTranscriptions = 0;
    // A previous provider can finish late even after cancellation. A new call
    // must never wait on its old transcription or playback chain.
    _transcriptionQueue = Future<void>.value();
    _speechQueue = Future<void>.value();
    _replyId = null;
    _replyMessageId = null;
    _interruptedReplyId = null;
    _spokenPrefix = '';
    _heardSpoken = '';
    _hinted = false;
    _utteranceOverPlayback = false;
    _interruptedHeard = null;
    _settings = readSettings?.call() ?? const AssistantCallSettings();
    speaker = _settings.speaker;
    _appliedRate = _settings.speechRate.rate;
    _messages.clear();
    _nextMessageId = 0;
    error = null;
    transcript = '';
    reply = '';
    phase = AssistantCallPhase.starting;
    _notify();
    try {
      _frames = audio.audioFrames.listen(
        _onFrame,
        onError: (Object _) {
          if (generation == _generation && _active) {
            error = '录音中断，请检查麦克风后重试。';
            unawaited(_end(failed: true));
          }
        },
      );
      final captureStarting = audio.startCapture().timeout(startTimeout);
      _captureStarting = captureStarting;
      await captureStarting;
      if (!_active || generation != _generation) return;
      await _applyAudioPreferences();
      if (!_active || generation != _generation) return;
      phase = AssistantCallPhase.listening;
      _notify();
    } catch (_) {
      if (generation != _generation) return;
      error = '无法开始通话，请检查麦克风权限后重试。';
      await _end(failed: true);
    }
  }

  Future<void> _applyAudioPreferences() async {
    try {
      await _queueControl(
        (_) => audio.setSpeaker(speaker).timeout(const Duration(seconds: 5)),
      );
    } catch (_) {
      // 路由失败不阻断通话，系统保持默认出声。
    }
    try {
      await _queueControl(
        (_) => audio
            .setSpeechRate(_appliedRate)
            .timeout(const Duration(seconds: 5)),
      );
    } catch (_) {
      // 语速设置失败时沿用系统默认语速。
    }
  }

  /// 通话期间同步已保存设置：停顿与插话从下一帧生效，语速立即下发原生。
  void updateSettings(AssistantCallSettings value) {
    if (_settings == value) return;
    _settings = value;
    if (!_active || _disposed) return;
    final rate = value.speechRate.rate;
    if (rate != _appliedRate) {
      _appliedRate = rate;
      unawaited(
        _queueControl(
          (_) => audio.setSpeechRate(rate).timeout(const Duration(seconds: 5)),
        ).catchError((Object _) {}),
      );
    }
  }

  Future<void> setSpeaker(bool value) => _queueControl((generation) async {
    if (speaker == value) return;
    await audio.setSpeaker(value).timeout(const Duration(seconds: 5));
    if (!_active || generation != _generation) return;
    speaker = value;
    _notify();
  });

  Future<void> _queueControl(Future<void> Function(int generation) action) {
    if (!_active) return Future<void>.value();
    final generation = _generation;
    final operation = _controlQueue.then((_) async {
      if (!_active || generation != _generation) return;
      await action(generation);
    });
    _controlQueue = operation.catchError((Object _) {});
    return operation;
  }

  /// Frames are segmented by a conservative energy gate. Thresholds are
  /// configurable so a platform VAD can replace this gate in future.
  void _onFrame(Uint8List frame) {
    if (!_active || muted || _replyStopping != null || frame.length < 2) return;
    final settings = _settings;
    // 未开启插话时，播报期间的说话不收集也不打断。
    if (_playing && !canBargeIn) return;
    final data = ByteData.sublistView(frame);
    var sum = 0;
    final samples = frame.length ~/ 2;
    for (var i = 0; i < samples; i++) {
      sum += data.getInt16(i * 2, Endian.little).abs();
    }
    final threshold = _playing ? energyThreshold * 2 : energyThreshold;
    final voiced = sum ~/ samples >= threshold;
    if (!_hearing) {
      if (!voiced) {
        _preroll.add(Uint8List.fromList(frame));
        _prerollBytes += frame.length;
        while (_prerollBytes > _bytes(const Duration(milliseconds: 300)) &&
            _preroll.isNotEmpty) {
          _prerollBytes -= _preroll.removeFirst().length;
        }
        return;
      }
      _hearing = true;
      for (final item in _preroll) {
        _utterance.add(item);
      }
      _preroll.clear();
      _prerollBytes = 0;
    }
    _utterance.add(Uint8List.fromList(frame));
    if (voiced) {
      _speechBytes += frame.length;
      _continuousSpeechBytes += frame.length;
      _silenceBytes = 0;
      if (!_interrupted &&
          _playing &&
          canBargeIn &&
          _continuousSpeechBytes >= _bytes(minimumSpeech)) {
        _interrupted = true;
        _utteranceOverPlayback = true;
        _interruptedHeard = _heardSpoken;
        _playing = false;
        _interruptedReplyId = _replyId;
        ++_speechGeneration;
        unawaited(audio.stopSpeaking().catchError((Object _) {}));
        phase = AssistantCallPhase.listening;
        _notify();
      }
    } else {
      _continuousSpeechBytes = 0;
      _silenceBytes += frame.length;
    }
    if (_silenceBytes >= _bytes(settings.pause.endSilence) ||
        _utterance.length >= _bytes(maxUtterance)) {
      _finishUtterance();
    }
  }

  void _finishUtterance() {
    final pcm = _utterance.takeBytes();
    final valid = _speechBytes >= _bytes(minimumSpeech);
    final overPlayback = _utteranceOverPlayback;
    _speechBytes = 0;
    _continuousSpeechBytes = 0;
    _silenceBytes = 0;
    _hearing = false;
    _interrupted = false;
    _utteranceOverPlayback = false;
    if (!valid || !_active) return;
    final generation = _generation;
    _pendingTranscriptions++;
    if (!_playing) phase = AssistantCallPhase.transcribing;
    _notify();
    _transcriptionQueue = _transcriptionQueue.then((_) async {
      try {
        if (!_active || generation != _generation) return;
        final text = (await transcriber.transcribe(pcm)).trim();
        if (!_active || generation != _generation || text.isEmpty) return;
        transcript = text;
        error = null;
        if (overPlayback &&
            classifyCallOverWords(text) != AssistantCallOverWords.speech) {
          // 附和、语气词与停令只用于停止朗读，不作为新消息发送。
          _notify();
          return;
        }
        _appendMessage(AssistantCallMessageSpeaker.user, text);
        _notify();
        unawaited(_submitRecognized(text, generation));
      } on AssistantCallRecognitionException catch (failure) {
        if (_active && generation == _generation) {
          error = failure.userMessage;
        }
      } catch (_) {
        if (_active && generation == _generation) {
          error = '语音识别失败，请重试。';
        }
      } finally {
        if (generation == _generation) _pendingTranscriptions--;
        if (_active && generation == _generation) {
          if (_pendingTranscriptions == 0 &&
              phase == AssistantCallPhase.transcribing) {
            phase = AssistantCallPhase.listening;
          }
          _notify();
        }
      }
    });
  }

  void _appendMessage(AssistantCallMessageSpeaker speaker, String text) {
    if (text.trim().isEmpty) return;
    final id = 'call-$_generation-${++_nextMessageId}';
    _messages.add(
      AssistantCallMessage(id: id, speaker: speaker, text: text.trim()),
    );
    if (_messages.length > 40) {
      _messages.removeRange(0, _messages.length - 40);
    }
  }

  void _upsertReplyMessage(String text, {required bool complete}) {
    if (text.trim().isEmpty) return;
    final id = _replyMessageId;
    final index = id == null
        ? -1
        : _messages.indexWhere((item) => item.id == id);
    final message = AssistantCallMessage(
      id: id ?? 'call-$_generation-${++_nextMessageId}',
      speaker: AssistantCallMessageSpeaker.assistant,
      text: text.trim(),
      streaming: !complete,
    );
    if (index >= 0) {
      _messages[index] = message;
    } else {
      _replyMessageId = message.id;
      _messages.add(message);
      if (_messages.length > 40) {
        _messages.removeRange(0, _messages.length - 40);
      }
    }
  }

  Future<void> _submitRecognized(String text, int generation) async {
    if (!_active || generation != _generation) return;
    final lines = <String>[
      if (!_hinted && _settings.spoken) assistantCallSpokenHint,
      if (_interruptedHeard != null) assistantCallCutNote(_interruptedHeard!),
      text,
    ];
    _hinted = true;
    _interruptedHeard = null;
    try {
      await submit(lines.join('\n'));
    } catch (_) {
      if (_active && generation == _generation) {
        error = '语音消息发送失败，请重试。';
        _notify();
      }
    }
  }

  /// Supplies the current cumulative assistant text for one response. Only
  /// completed clauses are spoken; [complete] flushes the last clause.
  void updateReply(Object id, String text, {bool complete = false}) {
    if (!_active) return;
    if (_replyId != id) {
      if (_replyId != null) {
        ++_speechGeneration;
        _playing = false;
        unawaited(audio.stopSpeaking().catchError((Object _) {}));
      }
      _replyId = id;
      _replyMessageId = null;
      _interruptedReplyId = null;
      _spokenPrefix = '';
      _heardSpoken = '';
    }
    reply = text;
    error = null;
    _upsertReplyMessage(text, complete: complete);
    _notify();
    if (_interruptedReplyId == id) return;
    if (!text.startsWith(_spokenPrefix)) {
      // Revisions and retries cannot be safely deduplicated by prefix.
      _spokenPrefix = text;
      return;
    }
    final rest = text.substring(_spokenPrefix.length);
    final split = assistantSpokenChunkLength(rest, complete: complete);
    if (split <= 0) return;
    final sentence = rest.substring(0, split);
    _spokenPrefix += sentence;
    final callGeneration = _generation;
    final speechGeneration = _speechGeneration;
    _speechQueue = _speechQueue.then((_) async {
      try {
        await _replyStopping;
      } catch (_) {
        return;
      }
      if (!_active ||
          callGeneration != _generation ||
          speechGeneration != _speechGeneration ||
          sentence.trim().isEmpty) {
        return;
      }
      phase = AssistantCallPhase.speaking;
      _playing = true;
      _notify();
      try {
        await audio.speak(sentence.trim());
        if (_active &&
            callGeneration == _generation &&
            speechGeneration == _speechGeneration) {
          _heardSpoken += sentence;
        }
      } catch (_) {
        if (_active && callGeneration == _generation) error = '语音播放失败，请检查语音引擎。';
      } finally {
        if (_active &&
            callGeneration == _generation &&
            speechGeneration == _speechGeneration) {
          _playing = false;
          phase = _pendingTranscriptions > 0
              ? AssistantCallPhase.transcribing
              : AssistantCallPhase.listening;
          _notify();
        }
      }
    });
  }

  Future<void> setMuted(bool value) => _queueControl((generation) async {
    if (muted == value) return;
    await audio.setMuted(value).timeout(const Duration(seconds: 5));
    if (!_active || generation != _generation) return;
    muted = value;
    if (value) _resetFrames();
    _notify();
  });

  /// Stops the current reply without cancelling the assistant's running task.
  Future<void> stopReply() {
    final pending = _replyStopping;
    if (pending != null) return pending;
    if (!_active || (!_playing && _replyId == null)) {
      return Future<void>.value();
    }
    late final Future<void> operation;
    operation = _stopReply().whenComplete(() {
      if (identical(_replyStopping, operation)) _replyStopping = null;
    });
    _replyStopping = operation;
    return operation;
  }

  Future<void> _stopReply() async {
    final generation = _generation;
    _interruptedReplyId = _replyId;
    _interruptedHeard = _heardSpoken;
    ++_speechGeneration;
    _resetFrames();
    try {
      await audio.stopSpeaking().timeout(const Duration(seconds: 5));
    } catch (_) {
      if (_active && generation == _generation) {
        error = '无法停止朗读，通话已结束，请检查语音引擎。';
        unawaited(_end(failed: true));
      }
      rethrow;
    }
    if (!_active || generation != _generation) return;
    _playing = false;
    phase = _pendingTranscriptions > 0
        ? AssistantCallPhase.transcribing
        : AssistantCallPhase.listening;
    _notify();
  }

  void _resetFrames() {
    _utterance.clear();
    _preroll.clear();
    _prerollBytes = 0;
    _speechBytes = 0;
    _continuousSpeechBytes = 0;
    _silenceBytes = 0;
    _hearing = false;
    _interrupted = false;
    _utteranceOverPlayback = false;
  }

  Future<void> hangUp() => _end();

  Future<void> _end({bool failed = false}) {
    final pending = _ending;
    if (pending != null) return pending;
    final operation = _endCurrent(failed: failed);
    _ending = operation;
    return operation.whenComplete(() => _ending = null);
  }

  Future<void> _endCurrent({required bool failed}) async {
    if (!_active) return;
    _active = false;
    ++_generation;
    ++_speechGeneration;
    _playing = false;
    _resetFrames();
    try {
      // Stop first: Android resolves an in-flight start when it receives stop.
      // Waiting for start before stop can deadlock when its callback is lost.
      try {
        await audio.stopCapture().timeout(const Duration(seconds: 5));
      } catch (_) {
        error ??= '录音停止失败，请检查麦克风状态。';
      }
      await _controlQueue;
      try {
        await _captureStarting?.timeout(const Duration(seconds: 5));
      } catch (_) {
        // A failed or cancelled start has already been stopped above.
      }
      _captureStarting = null;
      try {
        await transcriber.cancel().timeout(const Duration(seconds: 5));
      } catch (_) {
        error ??= '语音识别未能正常停止。';
      }
      try {
        await _frames?.cancel();
      } catch (_) {
        // Continue releasing platform resources.
      }
      _frames = null;
      try {
        await _replyStopping?.timeout(const Duration(seconds: 5));
      } catch (_) {
        // Retry stopping below before transferring ownership of the output.
      }
      try {
        _speechOutputReleased = false;
        await audio.stopSpeaking().timeout(const Duration(seconds: 5));
        _speechOutputReleased = true;
      } catch (_) {
        error = '语音播放停止失败，请检查语音引擎。';
      }
    } finally {
      access.release(this);
      muted = false;
      phase = failed ? AssistantCallPhase.error : AssistantCallPhase.idle;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(hangUp());
    super.dispose();
  }
}
