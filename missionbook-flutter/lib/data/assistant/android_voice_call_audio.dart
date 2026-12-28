import 'dart:async';

import 'package:flutter/services.dart';

import '../../application/assistant/assistant_tts_engine.dart';
import 'tts_temp_audio_stub.dart'
    if (dart.library.io) 'tts_temp_audio_io.dart';

/// 跨平台原生语音通道适配器（Android 通话录音/TTS/MediaPlayer 与 Windows SAPI/MCI 共用）。
class AndroidVoiceCallAudio implements AssistantExtendedCallAudio {
  AndroidVoiceCallAudio({MethodChannel? channel, Stream<dynamic>? events})
    : _channel =
          channel ?? const MethodChannel('mission_book/voice_call_audio'),
      _events =
          events ??
          const EventChannel(
            'mission_book/voice_call_audio/events',
          ).receiveBroadcastStream();

  final MethodChannel _channel;
  final Stream<dynamic> _events;
  final _frames = StreamController<Uint8List>.broadcast();
  final _callEnded = StreamController<void>.broadcast();
  final _muteRequested = StreamController<bool>.broadcast();
  final Map<String, Completer<void>> _speaking = {};
  StreamSubscription<dynamic>? _subscription;
  int _nextUtterance = 0;
  bool _disposed = false;

  @override
  Stream<Uint8List> get audioFrames => _frames.stream;

  /// Requests made through the persistent Android notification.
  Stream<void> get callEnded => _callEnded.stream;

  /// Mute toggled from the persistent Android notification.
  Stream<bool> get muteRequested => _muteRequested.stream;

  void _ensureListening() {
    if (_disposed) throw StateError('Voice call audio has been disposed');
    _subscription ??= _events.listen(
      _onEvent,
      onError: (Object error, StackTrace stack) {
        if (!_frames.isClosed) _frames.addError(error, stack);
        _failSpeaking(error, stack);
      },
      onDone: () {
        if (!_disposed) {
          final error = StateError('Voice call audio event stream closed');
          if (!_frames.isClosed) _frames.addError(error);
          _failSpeaking(error, StackTrace.current);
        }
      },
    );
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    switch (event['type']) {
      case 'audio':
        final pcm = event['pcm'];
        if (pcm is Uint8List && !_frames.isClosed) _frames.add(pcm);
      case 'callEnded':
        if (!_callEnded.isClosed) _callEnded.add(null);
      case 'callMute':
        final muted = event['muted'];
        if (muted is bool && !_muteRequested.isClosed) {
          _muteRequested.add(muted);
        }
      case 'ttsDone':
        final completion = _speaking.remove(event['utteranceId']);
        if (completion != null && !completion.isCompleted) {
          completion.complete();
        }
      case 'ttsError':
        final completion = _speaking.remove(event['utteranceId']);
        if (completion != null && !completion.isCompleted) {
          completion.completeError(
            PlatformException(
              code: 'tts_error',
              message: event['message']?.toString(),
            ),
          );
        }
      case 'error':
        final error = PlatformException(
          code: 'voice_capture_error',
          message: event['message']?.toString(),
        );
        if (!_frames.isClosed) _frames.addError(error);
        _failSpeaking(error, StackTrace.current);
    }
  }

  void _failSpeaking(Object error, StackTrace stack) {
    final pending = _speaking.values.toList();
    _speaking.clear();
    for (final completion in pending) {
      if (!completion.isCompleted) completion.completeError(error, stack);
    }
  }

  void _completeSpeaking() {
    final pending = _speaking.values.toList();
    _speaking.clear();
    for (final completion in pending) {
      if (!completion.isCompleted) completion.complete();
    }
  }

  @override
  Future<void> startCapture() async {
    _ensureListening();
    await _channel.invokeMethod<void>('startCapture');
  }

  @override
  Future<void> stopCapture() async {
    if (!_disposed) await _channel.invokeMethod<void>('stopCapture');
  }

  @override
  Future<void> setMuted(bool muted) async {
    _ensureListening();
    await _channel.invokeMethod<void>('setMuted', {'muted': muted});
  }

  @override
  Future<void> setSpeaker(bool on) async {
    await _channel.invokeMethod<void>('setSpeaker', {'speaker': on});
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    await _channel.invokeMethod<void>('setSpeechRate', {'rate': rate});
  }

  @override
  Future<void> speak(String text) async {
    _ensureListening();
    final id = '${++_nextUtterance}';
    final completion = Completer<void>();
    _speaking[id] = completion;
    try {
      await Future.wait<void>([
        _channel.invokeMethod<void>('speak', {'text': text, 'utteranceId': id}),
        completion.future,
      ], eagerError: true);
    } finally {
      _speaking.remove(id);
      if (!completion.isCompleted) completion.complete();
    }
  }

  @override
  Future<void> playAudioBytes(
    Uint8List bytes, {
    required String extension,
    bool forCall = false,
  }) async {
    _ensureListening();
    final id = '${++_nextUtterance}';
    final path = await writeTempTtsAudioFile(
      bytes,
      id: id,
      extension: extension,
    );
    final completion = Completer<void>();
    _speaking[id] = completion;
    try {
      await Future.wait<void>([
        _channel.invokeMethod<void>('playAudioFile', {
          'path': path,
          'utteranceId': id,
          'forCall': forCall,
        }),
        completion.future,
      ], eagerError: true);
    } finally {
      _speaking.remove(id);
      if (!completion.isCompleted) completion.complete();
      await deleteTempTtsAudioFile(path);
    }
  }

  @override
  Future<List<AssistantSystemVoiceInfo>> listSystemVoices() async {
    if (_disposed) return const [];
    try {
      final raw = await _channel.invokeListMethod<dynamic>('listVoices');
      if (raw == null) return const [];
      final voices = <AssistantSystemVoiceInfo>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final name = item['name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        voices.add(
          AssistantSystemVoiceInfo(
            name: name,
            locale: item['locale']?.toString().trim() ?? '',
            networkRequired: item['networkRequired'] == true,
          ),
        );
      }
      return voices;
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  @override
  Future<void> setSystemVoice(String? name) async {
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>('setVoice', {
        'name': name?.trim() ?? '',
      });
    } on MissingPluginException {
      // 忽略未实现音色切换的平台。
    }
  }

  @override
  Future<void> stopSpeaking() async {
    _completeSpeaking();
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>('stopSpeaking');
    } on MissingPluginException {
      // 未注册原生语音通道的环境（如纯 Dart 单元测试）直接忽略。
    }
  }

  /// Releases the channel and resolves pending playback before dropping events.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _completeSpeaking();
    try {
      await _channel.invokeMethod<void>('dispose');
    } on MissingPluginException {
      // 未注册原生语音通道的环境直接释放流资源。
    } finally {
      await _subscription?.cancel();
      await _frames.close();
      await _callEnded.close();
      await _muteRequested.close();
    }
  }
}
