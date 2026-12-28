import 'dart:io';
import 'dart:typed_data';

Future<String> writeTempTtsAudioFile(
  Uint8List bytes, {
  required String id,
  required String extension,
}) async {
  final safeExt = extension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  final ext = safeExt.isEmpty ? 'wav' : safeExt;
  final dir = Directory('${Directory.systemTemp.path}/missionbook_tts');
  if (!await dir.exists()) await dir.create(recursive: true);
  final file = File(
    '${dir.path}/tts_${DateTime.now().microsecondsSinceEpoch}_$id.$ext',
  );
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<void> deleteTempTtsAudioFile(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {
    // 临时音频清理失败不影响朗读主流程。
  }
}
