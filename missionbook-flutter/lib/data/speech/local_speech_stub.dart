import 'dart:typed_data';

import 'local_speech_types.dart';

SpeechModelStore createSpeechModelStore() => _StubSpeechModelStore();

LocalSpeechBackend createLocalSpeechBackend({SpeechModelStore? modelStore}) =>
    _StubLocalSpeechBackend();

class _StubSpeechModelStore implements SpeechModelStore {
  @override
  bool get supported => false;
  @override
  int get downloadBytes => 0;
  @override
  void cancelDownload() {}
  @override
  Future<SpeechModelPaths> download({
    required void Function(int received, int total) onProgress,
  }) async => throw UnsupportedError('当前平台不支持离线语音模型。');

  @override
  Future<SpeechModelPaths?> findInstalled() async => null;

  @override
  Future<SpeechModelPaths> ensureInstalled() async {
    throw UnsupportedError('当前平台不支持离线语音模型。');
  }
}

class _StubLocalSpeechBackend implements LocalSpeechBackend {
  @override
  bool get supported => false;

  @override
  String? get lastError => '当前平台不支持离线语音，请使用文字输入或配置录音转写服务。';

  @override
  Future<bool> prepare() async => false;

  @override
  Future<bool> hasModel() async => false;

  @override
  Future<String> transcribe(Uint8List pcm16) async {
    throw UnsupportedError(lastError!);
  }

  @override
  Future<void> dispose() async {}
}
