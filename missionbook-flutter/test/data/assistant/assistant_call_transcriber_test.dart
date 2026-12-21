import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_voice_call.dart';
import 'package:mission_book/data/assistant/assistant_call_transcriber.dart';
import 'package:mission_book/data/assistant/assistant_voice_ticket.dart';

class _Prepared implements PreparedAssistantVoice {
  _Prepared(this.answer);

  final Future<String> answer;
  bool cancelled = false;

  @override
  AssistantVoiceMode get mode => AssistantVoiceMode.remote;

  @override
  Future<void> cancel() async => cancelled = true;

  @override
  Future<String> transcribe(Uint8List pcm16) => answer;
}

class _Speech implements AssistantVoiceSpeech {
  _Speech(this.next);

  final Future<VoicePreflight> Function() next;
  int count = 0;

  @override
  Future<VoicePreflight> preflight() {
    count++;
    return next();
  }
}

VoicePreflight _ready(_Prepared prepared) =>
    VoicePreflight.ready(mode: AssistantVoiceMode.remote, prepared: prepared);

void main() {
  final pcm = Uint8List(minVoicePcmBytes);

  test('prepares a fresh route for each utterance', () async {
    final speech = _Speech(() async => _ready(_Prepared(Future.value('你好'))));
    final adapter = ConfiguredAssistantCallTranscriber(speech);
    expect(await adapter.transcribe(pcm), '你好');
    expect(await adapter.transcribe(pcm), '你好');
    expect(speech.count, 2);
  });

  test('hangup during preflight cancels the late prepared route', () async {
    final pending = Completer<VoicePreflight>();
    final prepared = _Prepared(Future.value('不应发送'));
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(() => pending.future),
    );
    final result = adapter.transcribe(pcm);
    final checked = expectLater(
      result,
      throwsA(isA<AssistantCallRecognitionException>()),
    );
    await adapter.cancel();
    pending.complete(_ready(prepared));
    await checked;
    expect(prepared.cancelled, isTrue);
  });

  test('hangup cancels active request and rejects a late result', () async {
    final pending = Completer<String>();
    final prepared = _Prepared(pending.future);
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(() async => _ready(prepared)),
    );
    final result = adapter.transcribe(pcm);
    final checked = expectLater(
      result,
      throwsA(isA<AssistantCallRecognitionException>()),
    );
    await Future<void>.delayed(Duration.zero);
    await adapter.cancel();
    expect(prepared.cancelled, isTrue);
    pending.complete('不应发送');
    await checked;
  });

  test('new call can transcribe while cancelled local work finishes', () async {
    final oldResult = Completer<String>();
    var count = 0;
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(
        () async => _ready(
          _Prepared(count++ == 0 ? oldResult.future : Future.value('新的消息')),
        ),
      ),
    );
    final first = expectLater(
      adapter.transcribe(pcm),
      throwsA(isA<AssistantCallRecognitionException>()),
    );
    await Future<void>.delayed(Duration.zero);
    await adapter.cancel();
    expect(await adapter.transcribe(pcm), '新的消息');
    oldResult.complete('过期消息');
    await first;
  });

  test('known preflight failures map to application reasons', () async {
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(
        () async => const VoicePreflight.failed(
          mode: AssistantVoiceMode.offline,
          failure: AssistantVoiceFailure(
            'offlineModelMissing',
            'private detail',
          ),
        ),
      ),
    );
    await expectLater(
      adapter.transcribe(pcm),
      throwsA(
        isA<AssistantCallRecognitionException>().having(
          (e) => e.reason,
          'reason',
          AssistantCallRecognitionFailure.offlineModelMissing,
        ),
      ),
    );
  });

  test('does not expose backend details from recognition failure', () async {
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(
        () async => _ready(
          _Prepared(
            Future<String>.delayed(
              Duration.zero,
              () => throw const AssistantVoiceFailure(
                'remoteRequestFailed',
                'secret endpoint',
              ),
            ),
          ),
        ),
      ),
    );
    await expectLater(
      adapter.transcribe(pcm),
      throwsA(
        isA<AssistantCallRecognitionException>().having(
          (e) => e.reason,
          'reason',
          AssistantCallRecognitionFailure.unavailable,
        ),
      ),
    );
  });

  test('no speech maps to a plain retry prompt', () async {
    final adapter = ConfiguredAssistantCallTranscriber(
      _Speech(
        () async => _ready(
          _Prepared(
            Future<String>.delayed(
              Duration.zero,
              () => throw const AssistantVoiceFailure('noSpeech', 'private'),
            ),
          ),
        ),
      ),
    );
    await expectLater(
      adapter.transcribe(pcm),
      throwsA(
        isA<AssistantCallRecognitionException>()
            .having(
              (e) => e.reason,
              'reason',
              AssistantCallRecognitionFailure.noSpeech,
            )
            .having((e) => e.userMessage, 'message', '没有听清，请再说一次。'),
      ),
    );
  });

  test('timeout and auth failures map to their own reasons', () async {
    Future<void> expectCode(
      String code,
      AssistantCallRecognitionFailure reason,
    ) async {
      final adapter = ConfiguredAssistantCallTranscriber(
        _Speech(
          () async => _ready(
            _Prepared(
              Future<String>.delayed(
                Duration.zero,
                () => throw AssistantVoiceFailure(code, 'private'),
              ),
            ),
          ),
        ),
      );
      await expectLater(
        adapter.transcribe(pcm),
        throwsA(
          isA<AssistantCallRecognitionException>().having(
            (e) => e.reason,
            'reason',
            reason,
          ),
        ),
      );
    }

    await expectCode(
      'transcribeTimeout',
      AssistantCallRecognitionFailure.timeout,
    );
    await expectCode(
      'remoteAuthFailed',
      AssistantCallRecognitionFailure.authFailed,
    );
  });
}
