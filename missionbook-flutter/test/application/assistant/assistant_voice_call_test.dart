import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/assistant_voice_call.dart';

class FakeAudio implements AssistantCallAudio {
  final controller = StreamController<Uint8List>.broadcast(sync: true);
  final List<String> spoken = [];
  Completer<void>? playback;
  int stopCount = 0;
  int stopCaptureCount = 0;
  bool failStopSpeaking = false;
  bool muted = false;
  bool speaker = true;
  double speechRate = 1.0;
  Completer<void>? startGate;
  Completer<void>? stopGate;
  Completer<void>? muteGate;
  Completer<void>? speakerGate;
  final muteRequests = <bool>[];
  final speakerRequests = <bool>[];
  @override
  Stream<Uint8List> get audioFrames => controller.stream;
  @override
  Future<void> startCapture() async {
    await startGate?.future;
  }

  @override
  Future<void> stopCapture() async {
    stopCaptureCount++;
  }

  @override
  Future<void> setMuted(bool muted) async {
    muteRequests.add(muted);
    await muteGate?.future;
    this.muted = muted;
  }

  @override
  Future<void> setSpeaker(bool on) async {
    speakerRequests.add(on);
    await speakerGate?.future;
    speaker = on;
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    speechRate = rate;
  }

  @override
  Future<void> speak(String text) {
    spoken.add(text);
    playback = Completer<void>();
    return playback!.future;
  }

  @override
  Future<void> stopSpeaking() async {
    stopCount++;
    await stopGate?.future;
    if (failStopSpeaking) throw StateError('engine failure');
    final current = playback;
    if (current != null && !current.isCompleted) current.complete();
  }

  void frame(int level) {
    final bytes = Uint8List(3200);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < 1600; i++) {
      data.setInt16(i * 2, level, Endian.little);
    }
    controller.add(bytes);
  }
}

class FakeTranscriber implements AssistantCallTranscriber {
  Completer<String>? pending;
  int calls = 0;
  @override
  Future<void> cancel() async {}
  @override
  Future<String> transcribe(Uint8List pcm) {
    calls++;
    pending = Completer<String>();
    return pending!.future;
  }
}

void main() {
  test('快速切换出声方式按请求顺序同步原生状态', () async {
    final audio = FakeAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    audio.speakerRequests.clear();
    audio.speakerGate = Completer<void>();
    final earpiece = call.setSpeaker(false);
    await Future<void>.delayed(Duration.zero);
    final speaker = call.setSpeaker(true);
    expect(audio.speakerRequests, [false]);
    audio.speakerGate!.complete();
    await Future.wait([earpiece, speaker]);
    expect(audio.speakerRequests, [false, true]);
    expect(call.speaker, isTrue);
    expect(audio.speaker, isTrue);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('快速切换静音按请求顺序同步原生状态', () async {
    final audio = FakeAudio()..muteGate = Completer<void>();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    final mute = call.setMuted(true);
    await Future<void>.delayed(Duration.zero);
    final unmute = call.setMuted(false);
    expect(audio.muteRequests, [true]);
    audio.muteGate!.complete();
    await Future.wait([mute, unmute]);
    expect(audio.muteRequests, [true, false]);
    expect(call.muted, isFalse);
    expect(audio.muted, isFalse);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('手动停止朗读期间不识别回声，完成后才恢复聆听', () async {
    final audio = FakeAudio()..stopGate = Completer<void>();
    final recognizer = FakeTranscriber();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      bargeInAvailable: false,
      submit: (_) async {},
    );
    await call.start();
    call.updateReply('reply', '回答。');
    await Future<void>.delayed(Duration.zero);
    final stopping = call.stopReply();
    for (var i = 0; i < 15; i++) {
      audio.frame(3000);
    }
    expect(call.phase, AssistantCallPhase.speaking);
    expect(recognizer.calls, 0);
    audio.stopGate!.complete();
    await stopping;
    expect(call.phase, AssistantCallPhase.listening);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('手动停止朗读失败会结束通话，不把播放声当成用户语音', () async {
    final audio = FakeAudio();
    final recognizer = FakeTranscriber();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      bargeInAvailable: false,
      submit: (_) async {},
    );
    await call.start();
    call.updateReply('reply', '回答。');
    await Future<void>.delayed(Duration.zero);
    audio.failStopSpeaking = true;
    await expectLater(call.stopReply(), throwsStateError);
    while (call.phase != AssistantCallPhase.error) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(call.active, isFalse);
    expect(call.phase, AssistantCallPhase.error);
    expect(call.speechOutputReleased, isFalse);
    expect(recognizer.calls, 0);
    call.dispose();
    await audio.controller.close();
  });

  test('挂断等待正在停止的朗读，避免迟到的停止影响下一通话', () async {
    final audio = FakeAudio()..stopGate = Completer<void>();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    call.updateReply('reply', '回答。');
    await Future<void>.delayed(Duration.zero);
    final stopping = call.stopReply();
    var ended = false;
    final hangup = call.hangUp().then((_) => ended = true);
    await Future<void>.delayed(Duration.zero);
    expect(ended, isFalse);
    audio.stopGate!.complete();
    await stopping;
    await hangup;
    expect(call.phase, AssistantCallPhase.idle);
    expect(call.speechOutputReleased, isTrue);
    call.dispose();
    await audio.controller.close();
  });

  test(
    'unverified echo suppression blocks barge-in and manual stop keeps the call active',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final submitted = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        bargeInAvailable: false,
        submit: (text) async => submitted.add(text),
      );
      await call.start();
      call.updateReply('reply', '第一句话。');
      await Future<void>.delayed(Duration.zero);
      expect(call.phase, AssistantCallPhase.speaking);
      expect(call.canBargeIn, isFalse);
      for (var i = 0; i < 12; i++) {
        audio.frame(3000);
      }
      expect(audio.stopCount, 0);
      expect(recognizer.calls, 0);
      await call.stopReply();
      expect(call.active, isTrue);
      expect(call.phase, AssistantCallPhase.listening);
      expect(audio.stopCount, 1);
      call.updateReply('reply', '第一句话。第二句话。', complete: true);
      await Future<void>.delayed(Duration.zero);
      expect(audio.spoken, ['第一句话。']);
      expect(submitted, isEmpty);
      await call.hangUp();
      call.dispose();
      await audio.controller.close();
    },
  );

  test('recognizer displays only an approved actionable error', () async {
    final audio = FakeAudio();
    final recognizer = FakeTranscriber();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 8; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    recognizer.pending!.completeError(
      const AssistantCallRecognitionException(
        AssistantCallRecognitionFailure.offlineModelMissing,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(call.error, contains('语音设置'));
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 8; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    recognizer.pending!.complete('恢复后的请求');
    await Future<void>.delayed(Duration.zero);
    expect(call.error, isNull);
    expect(call.messages.single.text, '恢复后的请求');
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('short noise does not interrupt speech', () async {
    final audio = FakeAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    call.updateReply('reply', '你好。');
    await Future<void>.delayed(Duration.zero);
    audio.frame(1000);
    audio.frame(1000);
    audio.frame(0);
    expect(audio.stopCount, 0);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('hangup stops pending capture before releasing microphone', () async {
    final audio = FakeAudio()..startGate = Completer<void>();
    final access = AssistantVoiceAccess();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: access,
      submit: (_) async {},
    );
    final starting = call.start();
    await Future<void>.delayed(Duration.zero);
    final stopping = call.hangUp();
    await Future<void>.delayed(Duration.zero);
    expect(audio.stopCaptureCount, 1);
    final competingOwner = Object();
    expect(access.acquire(competingOwner), isFalse);
    audio.startGate!.complete();
    await Future.wait([starting, stopping]);
    expect(audio.stopCaptureCount, 1);
    expect(call.active, isFalse);
    expect(access.acquire(competingOwner), isTrue);
    access.release(competingOwner);
    call.dispose();
    await audio.controller.close();
  });

  test('long unpunctuated reply starts playback before completion', () async {
    final audio = FakeAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    call.updateReply('reply', '今' * 80);
    await Future<void>.delayed(Duration.zero);
    expect(audio.spoken, ['今' * 80]);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('new call does not wait for old unresolved transcription', () async {
    final audio = FakeAudio();
    final recognizer = FakeTranscriber();
    final sent = <String>[];
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      submit: (text) async {
        sent.add(text);
      },
    );
    await call.start();
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 8; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    final old = recognizer.pending!;
    await call.hangUp();
    await call.start();
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 8; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    expect(recognizer.calls, 2);
    recognizer.pending!.complete('新消息');
    old.complete('旧消息');
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['$assistantCallSpokenHint\n新消息']);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });
  test('hangup releases recording even if stopping TTS fails', () async {
    final audio = FakeAudio()..failStopSpeaking = true;
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
    );
    await call.start();
    await call.hangUp();
    expect(audio.stopCaptureCount, 1);
    expect(call.active, isFalse);
    call.dispose();
    await audio.controller.close();
  });
  test(
    'new speech is transcribed while an earlier assistant response runs',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final firstResponse = Completer<void>();
      final submitted = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        submit: (s) {
          submitted.add(s);
          return submitted.length == 1
              ? firstResponse.future
              : Future<void>.value();
        },
      );
      await call.start();
      for (var i = 0; i < 4; i++) {
        audio.frame(1000);
      }
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      recognizer.pending!.complete('第一句');
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 4; i++) {
        audio.frame(1000);
      }
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(recognizer.calls, 2);
      recognizer.pending!.complete('第二句');
      await Future<void>.delayed(Duration.zero);
      expect(submitted, ['$assistantCallSpokenHint\n第一句', '第二句']);
      firstResponse.complete();
      await call.hangUp();
      call.dispose();
      await audio.controller.close();
    },
  );

  test(
    'valid speech is transcribed and submitted without mutating drafts',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final submitted = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        submit: (s) async => submitted.add(s),
      );
      await call.start();
      for (var i = 0; i < 4; i++) {
        audio.frame(1000);
      }
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(recognizer.calls, 1);
      recognizer.pending!.complete('  明天再做  ');
      await Future<void>.delayed(Duration.zero);
      expect(submitted, ['$assistantCallSpokenHint\n明天再做']);
      expect(call.messages, hasLength(1));
      expect(call.messages.single.speaker, AssistantCallMessageSpeaker.user);
      expect(call.messages.single.text, '明天再做');
      call.updateReply('turn-1', '我来整理。');
      call.updateReply('turn-1', '我来整理。先列出今天要做的事。', complete: true);
      expect(call.messages, hasLength(2));
      expect(call.messages.last.speaker, AssistantCallMessageSpeaker.assistant);
      expect(call.messages.last.text, '我来整理。先列出今天要做的事。');
      expect(call.messages.last.streaming, isFalse);
      await call.hangUp();
      call.dispose();
      await audio.controller.close();
    },
  );

  test(
    'interrupting stops playback but stale transcript after hangup is ignored',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final submitted = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        submit: (s) async => submitted.add(s),
      );
      await call.start();
      call.updateReply('reply1', '你好。');
      await Future<void>.delayed(Duration.zero);
      expect(audio.spoken, ['你好。']);
      for (var i = 0; i < 4; i++) {
        audio.frame(1000);
      }
      expect(audio.stopCount, 1);
      call.updateReply('reply1', '你好。再见。', complete: true);
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(audio.spoken, ['你好。']);
      await call.hangUp();
      recognizer.pending!.complete('不该发送');
      await Future<void>.delayed(Duration.zero);
      expect(submitted, isEmpty);
      call.dispose();
      await audio.controller.close();
    },
  );

  test('pause setting decides how much silence ends an utterance', () async {
    final audio = FakeAudio();
    final recognizer = FakeTranscriber();
    final sent = <String>[];
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      submit: (text) async => sent.add(text),
      readSettings: () => const AssistantCallSettings(
        pause: AssistantCallPause.patient,
        spoken: false,
      ),
    );
    await call.start();
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 14; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    expect(recognizer.calls, 0);
    audio.frame(0);
    await Future<void>.delayed(Duration.zero);
    expect(recognizer.calls, 1);
    recognizer.pending!.complete('说完了');
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['说完了']);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test(
    'barge-in can be disabled so speech during playback is ignored',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final sent = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        submit: (text) async => sent.add(text),
        readSettings: () => const AssistantCallSettings(bargeIn: false),
      );
      await call.start();
      call.updateReply('reply', '正在朗读一段回答。');
      await Future<void>.delayed(Duration.zero);
      expect(audio.spoken, ['正在朗读一段回答。']);
      for (var i = 0; i < 6; i++) {
        audio.frame(1000);
      }
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(audio.stopCount, 0);
      expect(recognizer.calls, 0);
      expect(sent, isEmpty);
      await call.hangUp();
      call.dispose();
      await audio.controller.close();
    },
  );

  test(
    'backchannel over playback stops speech without sending a message',
    () async {
      final audio = FakeAudio();
      final recognizer = FakeTranscriber();
      final sent = <String>[];
      final call = AssistantVoiceCall(
        audio: audio,
        transcriber: recognizer,
        access: AssistantVoiceAccess(),
        submit: (text) async => sent.add(text),
      );
      await call.start();
      call.updateReply('reply', '你好。');
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 4; i++) {
        audio.frame(1000);
      }
      for (var i = 0; i < 8; i++) {
        audio.frame(0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(audio.stopCount, 1);
      recognizer.pending!.complete('嗯嗯');
      await Future<void>.delayed(Duration.zero);
      expect(sent, isEmpty);
      expect(
        call.messages.where(
          (m) => m.speaker == AssistantCallMessageSpeaker.user,
        ),
        isEmpty,
      );
      await call.hangUp();
      call.dispose();
      await audio.controller.close();
    },
  );

  test('speech taking over playback includes the cut note once', () async {
    final audio = FakeAudio();
    final recognizer = FakeTranscriber();
    final sent = <String>[];
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: recognizer,
      access: AssistantVoiceAccess(),
      submit: (text) async => sent.add(text),
      readSettings: () => const AssistantCallSettings(spoken: false),
    );
    await call.start();
    call.updateReply('reply', '第一句。');
    await Future<void>.delayed(Duration.zero);
    audio.playback!.complete();
    await Future<void>.delayed(Duration.zero);
    call.updateReply('reply', '第一句。第二句。');
    await Future<void>.delayed(Duration.zero);
    for (var i = 0; i < 4; i++) {
      audio.frame(1000);
    }
    for (var i = 0; i < 8; i++) {
      audio.frame(0);
    }
    await Future<void>.delayed(Duration.zero);
    expect(audio.stopCount, 1);
    recognizer.pending!.complete('换个话题');
    await Future<void>.delayed(Duration.zero);
    expect(sent.single, contains('第一句。'));
    expect(sent.single, endsWith('换个话题'));
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });

  test('call settings configure speaker and apply rate changes', () async {
    final audio = FakeAudio();
    final call = AssistantVoiceCall(
      audio: audio,
      transcriber: FakeTranscriber(),
      access: AssistantVoiceAccess(),
      submit: (_) async {},
      readSettings: () => const AssistantCallSettings(
        speaker: false,
        speechRate: AssistantCallSpeechRate.fast,
      ),
    );
    await call.start();
    expect(audio.speaker, isFalse);
    expect(call.speaker, isFalse);
    expect(audio.speechRate, AssistantCallSpeechRate.fast.rate);
    await call.setSpeaker(true);
    expect(audio.speaker, isTrue);
    expect(call.speaker, isTrue);
    call.updateSettings(
      const AssistantCallSettings(
        speaker: false,
        speechRate: AssistantCallSpeechRate.slow,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(audio.speechRate, AssistantCallSpeechRate.slow.rate);
    await call.hangUp();
    call.dispose();
    await audio.controller.close();
  });
}
