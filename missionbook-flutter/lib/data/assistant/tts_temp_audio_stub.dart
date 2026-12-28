import 'dart:typed_data';

Future<String> writeTempTtsAudioFile(
  Uint8List bytes, {
  required String id,
  required String extension,
}) async => throw UnsupportedError('当前平台不支持本地音频文件播放');

Future<void> deleteTempTtsAudioFile(String path) async {}
