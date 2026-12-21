import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/assistant/android_voice_call_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/voice_call_audio');
  late StreamController<dynamic> events;
  late AndroidVoiceCallAudio audio;
  late List<MethodCall> calls;

  setUp(() {
    events = StreamController<dynamic>.broadcast(sync: true);
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    audio = AndroidVoiceCallAudio(channel: channel, events: events.stream);
  });

  tearDown(() async {
    await audio.dispose();
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('routes PCM frames and notification hang up requests', () async {
    final frames = <Uint8List>[];
    var ended = 0;
    final frameSubscription = audio.audioFrames.listen(frames.add);
    final endedSubscription = audio.callEnded.listen((_) => ended++);
    await audio.startCapture();
    final pcm = Uint8List.fromList([1, 2, 3, 4]);
    events.add({'type': 'audio', 'pcm': pcm});
    events.add({'type': 'callEnded'});
    await Future<void>.delayed(Duration.zero);
    expect(frames.single, pcm);
    expect(ended, 1);
    await frameSubscription.cancel();
    await endedSubscription.cancel();
  });

  test(
    'stop resolves playback and ignores a late previous completion',
    () async {
      var completed = false;
      final first = audio.speak('第一句').then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      final firstId = (calls.first.arguments as Map)['utteranceId'];
      await audio.stopSpeaking();
      await first;
      expect(completed, isTrue);

      completed = false;
      final second = audio.speak('第二句').then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      final secondId = (calls.last.arguments as Map)['utteranceId'];
      events.add({'type': 'ttsDone', 'utteranceId': firstId});
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      events.add({'type': 'ttsDone', 'utteranceId': secondId});
      await second;
      expect(completed, isTrue);
    },
  );

  test('speech errors fail the matching playback', () async {
    final speaking = audio.speak('测试');
    await Future<void>.delayed(Duration.zero);
    final id = (calls.single.arguments as Map)['utteranceId'];
    final expectation = expectLater(
      speaking,
      throwsA(isA<PlatformException>()),
    );
    events.add({'type': 'ttsError', 'utteranceId': id, 'message': 'error'});
    await expectation;
  });

  test('routes speaker and speech rate to the platform', () async {
    await audio.setSpeaker(false);
    await audio.setSpeechRate(1.15);
    expect(calls[0].method, 'setSpeaker');
    expect((calls[0].arguments as Map)['speaker'], isFalse);
    expect(calls[1].method, 'setSpeechRate');
    expect((calls[1].arguments as Map)['rate'], 1.15);
  });

  test('forwards notification mute toggles', () async {
    final muted = <bool>[];
    final subscription = audio.muteRequested.listen(muted.add);
    await audio.startCapture();
    events.add({'type': 'callMute', 'muted': true});
    events.add({'type': 'callMute', 'muted': false});
    await Future<void>.delayed(Duration.zero);
    expect(muted, [true, false]);
    await subscription.cancel();
  });
}
