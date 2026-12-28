import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/application/assistant/assistant_tts_engine.dart';
import 'package:mission_book/application/assistant/assistant_tts_settings.dart';
import 'package:mission_book/application/assistant/assistant_tts_text.dart';
import 'package:mission_book/core/config/app_config.dart';

class _FakeExtendedAudio implements AssistantExtendedCallAudio {
  final List<String> spokenTexts = [];
  final List<({Uint8List bytes, String extension, bool forCall})> playedAudio =
      [];
  final List<String?> selectedVoices = [];
  double speechRate = 1.0;
  int stopCount = 0;

  @override
  Stream<Uint8List> get audioFrames => const Stream<Uint8List>.empty();

  @override
  Future<void> startCapture() async {}

  @override
  Future<void> stopCapture() async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setSpeaker(bool on) async {}

  @override
  Future<void> setSpeechRate(double rate) async => speechRate = rate;

  @override
  Future<void> speak(String text) async => spokenTexts.add(text);

  @override
  Future<void> stopSpeaking() async => stopCount++;

  @override
  Future<void> playAudioBytes(
    Uint8List bytes, {
    required String extension,
    bool forCall = false,
  }) async {
    playedAudio.add((bytes: bytes, extension: extension, forCall: forCall));
  }

  @override
  Future<List<AssistantSystemVoiceInfo>> listSystemVoices() async => const [
    AssistantSystemVoiceInfo(name: 'zh-cn-x-xiaoxiao', locale: 'zh-CN'),
    AssistantSystemVoiceInfo(
      name: 'en-us-x-sfg',
      locale: 'en-US',
      networkRequired: true,
    ),
  ];

  @override
  Future<void> setSystemVoice(String? name) async => selectedVoices.add(name);
}

Uint8List _sampleWavBytes() =>
    encodePcm16Wav(Uint8List.fromList([0, 0, 10, 0, 20, 0, 30, 0]));

Uint8List _sampleMp3Bytes() => Uint8List.fromList([
  0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
]);

void main() {
  test('sanitizeSpeakableText 清洗 Markdown、代码块、公式、链接与表格', () {
    const raw = '''
## 今日重点
请看 [学习计划](https://example.com/plan) 和 https://example.com/raw
![封面](https://example.com/cover.png)
```dart
print("不要朗读代码");
```
\$\$E = mc^2\$\$
- **第一步**：完成 `数学` 练习
| 项目 | 时长 |
| --- | --- |
| 阅读 | 30 分钟 |
''';
    final clean = sanitizeSpeakableText(raw);
    expect(clean, contains('今日重点'));
    expect(clean, contains('学习计划'));
    expect(clean, contains('第一步：完成 数学 练习'));
    expect(clean, isNot(contains('https://')));
    expect(clean, isNot(contains('不要朗读代码')));
    expect(clean, isNot(contains('mc^2')));
    expect(clean, isNot(contains('##')));
    expect(clean, isNot(contains('**')));
    expect(clean, isNot(contains('---')));
  });

  test('splitSpeechChunks 按句界安全分段且不劈开 UTF-16 代理对', () {
    final text = '第一句完成了。${'😀' * 30}第三句也好了！';
    final chunks = splitSpeechChunks(text, maxUnits: 40);
    expect(chunks.length, greaterThanOrEqualTo(2));
    for (final chunk in chunks) {
      expect(() => utf8.encode(chunk), returnsNormally);
      expect(chunk.trim(), isNotEmpty);
    }
    expect(chunks.join(), contains('第一句完成了。'));
    expect(chunks.join(), contains('第三句也好了！'));
  });

  test('encodePcm16Wav 与 detectAudioExtension 正确识别音频并拦截 JSON/HTML', () {
    final wav = _sampleWavBytes();
    expect(wav.length, 44 + 8);
    expect(detectAudioExtension(wav), 'wav');
    expect(detectAudioExtension(_sampleMp3Bytes()), 'mp3');
    expect(
      detectAudioExtension(Uint8List.fromList(utf8.encode('{"error":"no"}'))),
      isNull,
    );
    expect(
      detectAudioExtension(
        Uint8List.fromList(utf8.encode('  <html>502 Bad Gateway</html>')),
      ),
      isNull,
    );
  });

  test('AssistantTtsSynthesizer 支持 DeepSeek PCM 封装与复用模型 Key 开关', () async {
    http.Request? captured;
    final synth = AssistantTtsSynthesizer(
      clientFactory: () => MockClient((request) async {
        captured = request;
        return http.Response.bytes(
          Uint8List.fromList([1, 2, 3, 4, 5, 6]),
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }),
    );

    const settings = AssistantTtsSettings(
      source: AssistantTtsSource.deepseek,
      deepSeekVoice: 'tide',
      reuseDeepSeekModelKey: true,
    );
    final audio = await synth.synthesize(
      settings: settings,
      text: '你好世界',
      speed: 1.0,
      resolveCredential: (_) async => null,
      resolveDeepSeekModelKey: () async => 'sk-deepseek-reused',
    );
    expect(captured!.url.toString(), 'https://api.deepseek.com/v1/tools/tts');
    expect(captured!.headers['Authorization'], 'Bearer sk-deepseek-reused');
    final body = jsonDecode(captured!.body) as Map<String, dynamic>;
    expect(body['voice'], 'tide');
    expect(body['format'], 'pcm');
    expect(body['filter_markdown'], isTrue);
    expect(audio.extension, 'wav');
    expect(detectAudioExtension(audio.bytes), 'wav');
  });

  test('AssistantTtsSynthesizer 支持小米 MiMo Base64 与阿里云百炼 URL 二次下载', () async {
    final wav = _sampleWavBytes();
    final mimoSynth = AssistantTtsSynthesizer(
      clientFactory: () => MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['audio']['voice'], 'bintang');
        expect(
          (body['messages'] as List).first['content'],
          '<style>温柔一点</style>早安',
        );
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'audio': {'data': base64Encode(wav)},
                },
              },
            ],
          }),
          200,
        );
      }),
    );

    final mimoAudio = await mimoSynth.synthesize(
      settings: const AssistantTtsSettings(
        source: AssistantTtsSource.preset,
        presetId: 'mimo',
        presetVoice: 'bintang',
        presetInstructions: '温柔一点',
      ),
      text: '早安',
      speed: 1.0,
      resolveCredential: (ref) async =>
          ref == AppStorageKeys.ttsPresetApiKeyRef('mimo') ? 'mimo-key' : null,
    );
    expect(mimoAudio.extension, 'wav');
    expect(mimoAudio.bytes, wav);

    final dashCalls = <Uri>[];
    final dashSynth = AssistantTtsSynthesizer(
      clientFactory: () => MockClient((request) async {
        dashCalls.add(request.url);
        if (request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'output': {
                'audio': {'url': 'https://cdn.example.com/audio/1.wav'},
              },
            }),
            200,
          );
        }
        return http.Response.bytes(wav, 200);
      }),
    );
    final dashAudio = await dashSynth.synthesize(
      settings: const AssistantTtsSettings(
        source: AssistantTtsSource.preset,
        presetId: 'dashscope',
        presetVoice: 'Cherry',
      ),
      text: '今天很棒',
      speed: 1.0,
      resolveCredential: (_) async => 'dash-key',
    );
    expect(dashCalls.length, 2);
    expect(dashCalls.last.toString(), 'https://cdn.example.com/audio/1.wav');
    expect(dashAudio.extension, 'wav');
  });

  test('OpenAI 兼容支持本机回环免密与自定义 HTTP 模板请求', () async {
    final mp3 = _sampleMp3Bytes();
    http.Request? lastRequest;
    final synth = AssistantTtsSynthesizer(
      clientFactory: () => MockClient((request) async {
        lastRequest = request;
        return http.Response.bytes(mp3, 200);
      }),
    );

    // 本机回环允许 HTTP 且免 Key。
    final localAudio = await synth.synthesize(
      settings: const AssistantTtsSettings(
        source: AssistantTtsSource.openai,
        openAiBaseUrl: 'http://127.0.0.1:8880/v1',
        openAiModel: 'kokoro',
        openAiVoice: 'zf_xiaoxiao',
      ),
      text: '测试本地语音',
      speed: 1.15,
      resolveCredential: (_) async => null,
    );
    expect(
      lastRequest!.url.toString(),
      'http://127.0.0.1:8880/v1/audio/speech',
    );
    expect(lastRequest!.headers.containsKey('Authorization'), isFalse);
    expect(localAudio.extension, 'mp3');

    // 公网 HTTP 被安全校验拒绝。
    expect(
      () => const AssistantTtsSettings(
        source: AssistantTtsSource.openai,
        openAiBaseUrl: 'http://tts.example.com/v1',
      ).validate(),
      throwsArgumentError,
    );

    // 自定义 GET + 自定义请求头。
    final customAudio = await synth.synthesize(
      settings: const AssistantTtsSettings(
        source: AssistantTtsSource.custom,
        customMethod: 'GET',
        customUrl: 'https://tts.example.com/say?q={text}',
      ),
      text: '你好 MissionBook',
      speed: 1.0,
      resolveCredential: (ref) async =>
          ref == AppStorageKeys.ttsCustomHeadersRef ? 'X-Token: abc123' : null,
    );
    expect(lastRequest!.headers['X-Token'], 'abc123');
    expect(lastRequest!.url.queryParameters['q'], '你好 MissionBook');
    expect(customAudio.extension, 'mp3');
  });

  test('ConfiguredAssistantVoiceOutput 自动回退系统语音、支持试听与系统音色切换', () async {
    final fakeAudio = _FakeExtendedAudio();
    var currentSettings = const AssistantTtsSettings(
      source: AssistantTtsSource.system,
      systemVoiceName: 'zh-cn-x-xiaoxiao',
    );
    final failingSynth = AssistantTtsSynthesizer(
      clientFactory: () => MockClient(
        (_) async => http.Response('{"error":"quota"}', 429),
      ),
    );
    final output = ConfiguredAssistantVoiceOutput(
      base: fakeAudio,
      readTtsSettings: () => currentSettings,
      resolveCredential: (_) async => 'key-123',
      synthesizer: failingSynth,
    );

    // 1. 系统语音切音色并清洗 Markdown。
    await output.speak('**太棒了**，看 [链接](https://example.com)');
    expect(fakeAudio.selectedVoices, ['zh-cn-x-xiaoxiao']);
    expect(fakeAudio.spokenTexts, ['太棒了，看 链接']);

    // 2. 外部 TTS 失败且开启回退 → 无感回退系统语音，不抛异常。
    currentSettings = const AssistantTtsSettings(
      source: AssistantTtsSource.deepseek,
      fallbackToSystem: true,
    );
    await output.speak('今天也要加油');
    expect(fakeAudio.spokenTexts.last, '今天也要加油');
    expect(output.lastFallbackNotice, contains('429'));

    // 3. 关闭回退或试听模式 → 显式抛出可读错误，方便用户定位配置问题。
    await expectLater(
      output.preview(
        settings: currentSettings,
        overrideCredential: 'bad-key',
      ),
      throwsA(isA<AssistantTtsException>()),
    );
  });
}
