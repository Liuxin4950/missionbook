import 'dart:async';

import 'package:flutter/foundation.dart';

import 'assistant_controller.dart';
import 'assistant_reply_voice_projector.dart';
import 'assistant_spoken_chunk.dart';
import 'assistant_voice_call.dart';

/// Workspace-owned streaming playback. The call suspends it before taking the
/// shared output, so two speech producers never play at the same time.
class AssistantChatReadAloud extends ChangeNotifier {
  AssistantChatReadAloud(this.assistant, this.audio) {
    assistant.addListener(_update);
    assistant.liveActivity.addListener(_update);
  }

  final AssistantController assistant;
  final AssistantCallAudio audio;
  AssistantReplyVoiceProjector? _projector;
  Future<void> _queue = Future<void>.value();
  Future<void> _stopping = Future<void>.value();
  Future<void>? _suspension;
  Object? _replyId;
  Object? _ignoredReply;
  String _spoken = '';
  int _generation = 0;
  bool _enabled = false;
  bool _suspended = false;
  bool _closed = false;
  bool _outputNeedsStop = false;
  String? error;

  bool get enabled => _enabled;
  bool get suspended => _suspended;

  Future<void> setEnabled(bool value) async {
    if (_closed || value == _enabled) return;
    _enabled = value;
    error = null;
    if (!value && _suspended) {
      notifyListeners();
      return;
    }
    if (value && _outputNeedsStop && _suspended) {
      _enabled = false;
      error = '通话期间无法重新启用聊天朗读。';
      notifyListeners();
      return;
    }
    if (value && _outputNeedsStop) {
      try {
        await _reset();
        _outputNeedsStop = false;
      } catch (_) {
        _enabled = false;
        error = '无法停止语音播放，请检查系统语音引擎。';
      }
      if (_closed || !_enabled || _suspended) {
        if (!_closed) notifyListeners();
        return;
      }
    }
    if (!value) {
      try {
        await _reset();
      } catch (_) {
        _enabled = false;
        ++_generation;
        _outputNeedsStop = true;
        error = '无法停止语音播放，请检查系统语音引擎。';
      }
    } else if (!_suspended) {
      _begin();
    }
    if (!_closed) notifyListeners();
  }

  Future<void> suspend() {
    if (_closed) return Future<void>.value();
    final pending = _suspension;
    if (pending != null) return pending;
    if (_suspended) return _stopping;
    late final Future<void> operation;
    operation = _suspend().whenComplete(() {
      if (identical(_suspension, operation)) _suspension = null;
    });
    _suspension = operation;
    return operation;
  }

  Future<void> _suspend() async {
    _suspended = true;
    try {
      await _reset();
      _outputNeedsStop = false;
    } catch (_) {
      _suspended = false;
      _enabled = false;
      _outputNeedsStop = true;
      error = '无法停止语音播放，请检查系统语音引擎。';
      rethrow;
    } finally {
      if (!_closed) notifyListeners();
    }
  }

  void resume({bool outputReleased = true}) {
    if (_closed || !_suspended) return;
    _suspended = false;
    if (!outputReleased) {
      _enabled = false;
      _outputNeedsStop = true;
      error = '无法停止通话朗读，请检查系统语音引擎。';
      notifyListeners();
      return;
    }
    if (_enabled) {
      final activity = assistant.liveActivity.value;
      _ignoredReply = activity.modelRequestRunning
          ? (
              assistant.currentSessionId,
              activity.turnUserMessageId,
              activity.requestSerial,
            )
          : null;
      _begin();
    }
    notifyListeners();
  }

  void _begin() {
    _projector = AssistantReplyVoiceProjector(
      sessionId: assistant.currentSessionId,
      existingTranscript: assistant.transcript,
      onReply: _onReply,
      onSessionChanged: () => unawaited(_switchSession()),
    );
    _update();
  }

  Future<void> _switchSession() async {
    final stopping = _reset();
    final generation = _generation;
    try {
      await stopping;
    } catch (_) {
      if (!_closed && generation == _generation) {
        _enabled = false;
        _outputNeedsStop = true;
        error = '无法停止语音播放，请检查系统语音引擎。';
        notifyListeners();
      }
      return;
    }
    if (_closed || !_enabled || _suspended || generation != _generation) return;
    _begin();
  }

  void _update() {
    if (!_enabled || _suspended || _closed) return;
    _projector?.update(
      sessionId: assistant.currentSessionId,
      activity: assistant.liveActivity.value,
      transcript: assistant.transcript,
    );
  }

  void _onReply(Object id, String text, {bool complete = false}) {
    if (!_enabled || _suspended || _closed) return;
    if (id == _ignoredReply) return;
    if (_replyId != id) {
      _replyId = id;
      _spoken = '';
    }
    if (!text.startsWith(_spoken)) {
      _spoken = text;
      return;
    }
    final rest = text.substring(_spoken.length);
    final split = assistantSpokenChunkLength(rest, complete: complete);
    if (split <= 0) return;
    final sentence = rest.substring(0, split);
    _spoken += sentence;
    if (sentence.trim().isEmpty) return;
    final generation = _generation;
    _queue = _queue.then((_) async {
      await _stopping;
      if (_closed || !_enabled || _suspended || generation != _generation) {
        return;
      }
      try {
        await audio.setSpeechRate(assistant.callSettings.speechRate.rate);
        if (_closed || !_enabled || _suspended || generation != _generation) {
          return;
        }
        await audio.speak(sentence.trim());
      } catch (_) {
        if (!_closed && generation == _generation) {
          error = '语音播放失败，请检查系统语音引擎。';
          _enabled = false;
          ++_generation;
          notifyListeners();
        }
      }
    });
  }

  Future<void> _reset() async {
    ++_generation;
    _projector?.dispose();
    _projector = null;
    _replyId = null;
    _ignoredReply = null;
    _spoken = '';
    _queue = Future<void>.value();
    final previous = _stopping;
    final operation = previous.then(
      (_) => audio.stopSpeaking().timeout(const Duration(seconds: 5)),
    );
    _stopping = operation.catchError((Object _) {});
    await operation;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    assistant.removeListener(_update);
    assistant.liveActivity.removeListener(_update);
    try {
      await _reset();
    } catch (_) {
      // The platform adapter is released separately by the workspace.
    }
  }
}
