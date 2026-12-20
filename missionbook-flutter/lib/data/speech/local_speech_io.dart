import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'local_speech_types.dart';
import 'sherpa_speech_engine.dart';

/// 当前原生平台是否启用离线语音（Android 与 Windows 均打包了 sherpa_onnx 原生库）。
bool get offlineSpeechSupportedOnCurrentPlatform =>
    Platform.isAndroid || Platform.isWindows;

SpeechModelStore createSpeechModelStore() => IoSpeechModelStore(
  installBundled: Platform.isAndroid
      ? _installBundled
      : Platform.isWindows
      ? _installWindowsModel
      : null,
);

LocalSpeechBackend createLocalSpeechBackend({SpeechModelStore? modelStore}) =>
    _IoLocalSpeechBackend(modelStore ?? createSpeechModelStore());

class _IoLocalSpeechBackend implements LocalSpeechBackend {
  _IoLocalSpeechBackend(this._store);
  final SpeechModelStore _store;
  final _engine = SherpaSpeechEngine();
  Future<bool>? _prepare;
  String? _lastError;

  @override
  bool get supported => _store.supported;

  @override
  String? get lastError => _lastError;

  @override
  Future<bool> hasModel() async => await _store.findInstalled() != null;

  @override
  Future<bool> prepare() {
    final existing = _prepare;
    if (existing != null) return existing;
    final future = _prepareInternal();
    _prepare = future;
    // 只缓存进行中的准备；成功后立刻释放，让 worker 退出后下一次调用能重建。
    return future.whenComplete(() {
      if (identical(_prepare, future)) _prepare = null;
    });
  }

  Future<bool> _prepareInternal() async {
    try {
      final paths = await _store.ensureInstalled();
      await _engine.prepare(paths);
      _lastError = null;
      return true;
    } catch (error) {
      _lastError = '离线语音模型准备失败：$error';
      _prepare = null; // 允许用户重试，而不是永久记住一次资源错误。
      return false;
    }
  }

  @override
  Future<String> transcribe(Uint8List pcm16) async {
    if (!await prepare()) {
      throw FormatException(_lastError ?? '离线语音模型未就绪，请稍后重试。');
    }
    return _engine.transcribe(pcm16ToFloat32(pcm16));
  }

  @override
  Future<void> dispose() => _engine.dispose();
}

const _bundleChannel = OptionalMethodChannel('mission_book/bundled_speech');
bool _bundleAbsent = false;
Future<bool>? _bundleCopy;

Future<bool> _installBundled() async {
  if (_bundleAbsent) return false;
  return _bundleCopy ??= _copyFromApk().whenComplete(() => _bundleCopy = null);
}

Future<bool> _installWindowsModel() async {
  if (_bundleAbsent) return false;
  return _bundleCopy ??= _copyWindowsModel().whenComplete(
    () => _bundleCopy = null,
  );
}

Future<bool> _copyWindowsModel() async {
  final source = Directory(
    '${File(Platform.resolvedExecutable).parent.path}/data/speech/sensevoice',
  );
  if (!await source.exists()) {
    _bundleAbsent = true;
    return false;
  }
  final directory = await IoSpeechModelStore._defaultDirectory();
  await directory.create(recursive: true);
  for (final file in senseVoiceFiles) {
    final target = File('${directory.path}/${file.name}');
    final staged = await File(
      '${source.path}/${file.name}',
    ).copy('${target.path}.bundled.part');
    if ((await sha256.bind(staged.openRead()).first).toString() !=
        file.sha256) {
      await staged.delete();
      throw const FormatException('安装包内的离线语音模型校验失败');
    }
    await staged.rename(target.path);
  }
  return true;
}

Future<bool> _copyFromApk() async {
  final installed = await _bundleChannel.invokeMethod<bool>('install', {
    for (final file in senseVoiceFiles) file.name: file.sha256,
  });
  _bundleAbsent = installed != true;
  return installed == true;
}

/// 流式下载到私有目录，校验成功后才发布模型；不会自动联网。
class IoSpeechModelStore implements SpeechModelStore {
  IoSpeechModelStore({
    Future<Directory> Function()? directory,
    http.Client Function()? clientFactory,
    this.files = senseVoiceFiles,
    this.installBundled,
    bool? supported,
  }) : _directory = directory ?? _defaultDirectory,
       _clientFactory = clientFactory ?? http.Client.new,
       supported = supported ?? offlineSpeechSupportedOnCurrentPlatform;

  final Future<Directory> Function() _directory;
  final http.Client Function() _clientFactory;
  final List<SpeechModelFile> files;
  final Future<bool> Function()? installBundled;
  @override
  final bool supported;
  Future<SpeechModelPaths>? _download;
  http.Client? _client;
  bool _cancelled = false;

  @override
  int get downloadBytes => files.fold(0, (sum, file) => sum + file.bytes);

  static Future<Directory> _defaultDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/speech/sensevoice');
  }

  @override
  Future<SpeechModelPaths?> findInstalled() async {
    if (!supported) return null;
    final directory = await _directory();
    final existing = await _verifiedPaths(directory);
    final install = installBundled;
    if (existing != null || install == null || !await install()) {
      return existing;
    }
    return await _verifiedPaths(directory) ??
        (throw const FormatException('包内离线语音模型未通过校验'));
  }

  Future<SpeechModelPaths?> _verifiedPaths(Directory directory) async {
    final signature = await _signature(directory.path, files);
    if (signature == null) return null;
    final marker = File('${directory.path}/.verified');
    if (!await marker.exists() || await marker.readAsString() != signature) {
      // 文件签名变化或校验标记缺失时重新校验；大文件校验放到后台 isolate。
      final path = directory.path;
      final manifest = files;
      if (!await _verifyOffThread(path, manifest)) return null;
      await marker.writeAsString(signature, flush: true);
    }
    return SpeechModelPaths(
      directory: directory.path,
      model: '${directory.path}/model.int8.onnx',
      tokens: '${directory.path}/tokens.txt',
    );
  }

  @override
  Future<SpeechModelPaths> ensureInstalled() async {
    final existing = await findInstalled();
    if (existing != null) return existing;
    throw const FormatException('尚未下载离线语音模型，请到助手设置 → 语音输入中选择下载，或改用文字。');
  }

  @override
  Future<SpeechModelPaths> download({
    required void Function(int received, int total) onProgress,
  }) {
    if (!supported) {
      return Future.error(UnsupportedError('当前平台不支持离线语音。'));
    }
    return _download ??= _downloadFiles(onProgress).whenComplete(() {
      _download = null;
    });
  }

  @override
  void cancelDownload() {
    _cancelled = true;
    _client?.close();
  }

  void _checkCancelled() {
    if (_cancelled) throw const SpeechModelDownloadCancelled();
  }

  Future<SpeechModelPaths> _downloadFiles(
    void Function(int, int) progress,
  ) async {
    _cancelled = false;
    final directory = await _directory();
    http.Client? client;
    var timedOut = false;
    Timer? deadline;
    try {
      final installed = await findInstalled();
      _checkCancelled();
      if (installed != null) return installed;
      await directory.create(recursive: true);
      client = _clientFactory();
      _client = client;
      deadline = Timer(const Duration(minutes: 20), () {
        timedOut = true;
        client?.close();
      });
      var received = 0;
      progress(0, downloadBytes);
      for (final file in files) {
        _checkCancelled();
        final response = await client
            .send(http.Request('GET', Uri.parse(file.url)))
            .timeout(const Duration(seconds: 30));
        if (response.statusCode != 200) {
          throw FormatException('模型下载失败（HTTP ${response.statusCode}），请稍后重试。');
        }
        if (response.contentLength != null &&
            response.contentLength != file.bytes) {
          throw const FormatException('模型文件长度不匹配，已停止下载。');
        }
        final partial = File('${directory.path}/${file.name}.part');
        var count = 0;
        final output = await partial.open(mode: FileMode.write);
        try {
          await for (final chunk in response.stream.timeout(
            const Duration(seconds: 30),
          )) {
            _checkCancelled();
            if (timedOut) throw TimeoutException('模型下载超时');
            count += chunk.length;
            if (count > file.bytes) {
              throw const FormatException('模型文件超出预期大小，已停止下载。');
            }
            await output.writeFrom(chunk);
            received += chunk.length;
            progress(received, downloadBytes);
          }
        } finally {
          await output.close();
        }
        _checkCancelled();
        if (count != file.bytes) throw const FormatException('模型下载不完整，请重试。');
        final path = partial.path;
        final digest = await _digestOffThread(path);
        _checkCancelled();
        if (digest != file.sha256) {
          throw const FormatException('模型完整性校验失败，请重新下载。');
        }
      }
      _checkCancelled();
      // 两个文件都通过校验才生效；从不把 .part 交给识别引擎。
      for (final file in files) {
        await File(
          '${directory.path}/${file.name}.part',
        ).rename('${directory.path}/${file.name}');
      }
      final signature = await _signature(directory.path, files);
      await File(
        '${directory.path}/.verified',
      ).writeAsString(signature!, flush: true);
      return (await findInstalled())!;
    } catch (_) {
      if (_cancelled) throw const SpeechModelDownloadCancelled();
      if (timedOut) throw TimeoutException('模型下载超时，请重试。');
      rethrow;
    } finally {
      deadline?.cancel();
      client?.close();
      _client = null;
      for (final file in files) {
        final partial = File('${directory.path}/${file.name}.part');
        try {
          if (await partial.exists()) await partial.delete();
        } on FileSystemException {
          // 清理失败不能遮蔽原下载错误；下次下载以截断方式重建同一 .part。
        }
      }
    }
  }
}

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

// 独立函数避免闭包顺带捕获下载方法中的 Client、订阅等不可跨 isolate 对象。
Future<String> _digestOffThread(String path) =>
    Isolate.run(() => _digest(path));

Future<bool> _verifyOffThread(String path, List<SpeechModelFile> files) =>
    Isolate.run(() => _verifyFiles(path, files));

Future<bool> _verifyFiles(String directory, List<SpeechModelFile> files) async {
  for (final file in files) {
    if (await _digest('$directory/${file.name}') != file.sha256) return false;
  }
  return true;
}

Future<String?> _signature(
  String directory,
  List<SpeechModelFile> files,
) async {
  final values = <String>[];
  for (final file in files) {
    final stat = await File('$directory/${file.name}').stat();
    if (stat.type != FileSystemEntityType.file || stat.size != file.bytes) {
      return null;
    }
    values.add(
      '${file.sha256}:${stat.size}:${stat.modified.microsecondsSinceEpoch}',
    );
  }
  return values.join('\n');
}
