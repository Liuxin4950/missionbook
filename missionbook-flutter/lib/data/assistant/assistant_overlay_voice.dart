import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../application/assistant/assistant_controller.dart';
import '../../application/assistant/assistant_speech.dart';

/// 主引擎持有录音和草稿。原生入口只报告可见性、显示状态和提交操作。
class AssistantOverlayVoice {
  AssistantOverlayVoice({
    required this.controller,
    required this.assistant,
    required this.onStateChanged,
    required this.onDraftCommitted,
  });

  final AssistantVoiceController? controller;
  final AssistantController assistant;
  final VoidCallback onStateChanged;
  final VoidCallback onDraftCommitted;

  bool _foreground = true;
  bool _feedbackVisible = false;
  int _session = 0;
  _DesktopRecording? _recording;
  String? _failure;

  bool get recording => _recording != null;

  Map<String, Object?> get state {
    final voice = controller;
    final managed = recording || _failure != null;
    final error = (_failure ?? voice?.error)?.trim();
    return {
      'phase': (voice?.phase ?? AssistantVoicePhase.idle).name,
      'seconds': voice?.elapsedSeconds ?? 0,
      'managed': managed,
      if (managed) 'session': _session,
      if (error != null && error.isNotEmpty) 'error': error,
    };
  }

  void attach() => controller?.addListener(_changed);

  void detach() {
    controller?.removeListener(_changed);
    if (recording) unawaited(cancel());
  }

  void setForeground(bool value) {
    _foreground = value;
    _enforceBackgroundPolicy();
  }

  void setFeedbackVisible(bool value) {
    _feedbackVisible = value;
    _enforceBackgroundPolicy();
  }

  bool _enforceBackgroundPolicy() {
    final voice = controller;
    if (_foreground || _feedbackVisible || voice == null || !voice.active) {
      return false;
    }
    unawaited(recording ? cancel() : voice.cancel());
    return true;
  }

  void checkDraft() {
    final current = _recording;
    if (current != null && current.key != assistant.draftKey) {
      unawaited(cancel());
    }
  }

  void start(Map<Object?, Object?> args) {
    final voice = controller;
    if (voice == null || !voice.canStart || recording) {
      throw StateError('麦克风正在使用');
    }
    if (args.containsKey('previous') && args['previous'] != assistant.draft) {
      throw StateError('草稿已在另一处修改，请重新开始录音');
    }
    _recording = _DesktopRecording(assistant.draftKey, assistant.draft, args);
    _session++;
    unawaited(voice.start());
  }

  // 手动停止、计时器和后端自行结束都只由 _changed 提交结果。
  Future<void> finish(Object? session) async {
    if (session != null && session != _session) return;
    if (recording && controller!.listening) await controller!.stop();
  }

  Future<void> cancel([Object? session]) async {
    if (session != null && session != _session) return;
    final wasRecording = recording;
    _recording = null;
    _failure = null;
    if (wasRecording) await controller!.cancel();
    onStateChanged();
  }

  void _changed() {
    final voice = controller!;
    if (_enforceBackgroundPolicy()) return;
    if (voice.active) _failure = null;
    final current = _recording;
    if (current != null && voice.phase == AssistantVoicePhase.idle) {
      // saveDraft 同步通知监听器，先移交所有权以保证回调重入时只写一次。
      _recording = null;
      if (current.key == assistant.draftKey) {
        _failure = voice.error;
        final text = voice.text.trim();
        if (text.isNotEmpty) {
          assistant.saveDraft(
            current.key,
            current.insert(assistant.draft, text),
          );
          onDraftCommitted();
        }
      }
    }
    onStateChanged();
  }
}

/// 只在录音开始时的文本仍然匹配时替换选区，保留其他入口在转写期间的编辑。
class _DesktopRecording {
  _DesktopRecording(this.key, this.original, Map<Object?, Object?> args)
    : start = args['selectionStart'] as int? ?? original.length,
      end = args['selectionEnd'] as int? ?? original.length;

  final String key;
  final String original;
  final int start;
  final int end;

  String insert(String current, String text) {
    if (current != original ||
        start < 0 ||
        end < start ||
        end > original.length) {
      return current.isEmpty ? text : '$current\n$text';
    }
    return original.replaceRange(start, end, text);
  }
}
