import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../application/cloud/release_check.dart';

ReleaseStore? createReleaseStore(Uri server, String channel) =>
    Platform.isAndroid || Platform.isWindows
    ? NativeReleaseStore(server, channel)
    : null;

class NativeReleaseStore implements ReleaseStore {
  NativeReleaseStore(
    Uri server,
    String channel, {
    http.Client Function()? client,
    Future<Directory> Function()? cache,
  }) : _scope = sha256.convert(utf8.encode('$server/$channel')).toString(),
       _client = client ?? http.Client.new,
       _cache = cache ?? getTemporaryDirectory;

  final String _scope;
  final http.Client Function() _client;
  final Future<Directory> Function() _cache;
  static const _limit = 1024 * 1024 * 1024;
  static const _timeout = Duration(seconds: 45);
  http.Client? _active;
  bool _cancelled = false;

  Future<File> _preference() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/ignored-release-$_scope');
  }

  @override
  Future<bool> ignored(AvailableRelease release) async {
    final file = await _preference();
    return await file.exists() && await file.readAsString() == release.sha256;
  }

  @override
  Future<void> ignore(AvailableRelease release) async {
    if (release.mandatory) return;
    await (await _preference()).writeAsString(release.sha256!, flush: true);
  }

  Future<File> _package(AvailableRelease release) async {
    final hash = release.sha256;
    if (hash == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
        release.downloadUrl.scheme != 'https') {
      throw const UpdateFailure('安装包信息无效');
    }
    final extension = Platform.isAndroid
        ? 'apk'
        : release.isArchive
        ? 'zip'
        : 'exe';
    if (!release.downloadUrl.path.toLowerCase().endsWith('.$extension')) {
      throw const UpdateFailure('安装包与当前平台不匹配');
    }
    final root = await _cache();
    final directory = Directory('${root.path}/missionbook-updates');
    await directory.create(recursive: true);
    return File('${directory.path}/$hash.$extension');
  }

  @override
  void cancel() {
    _cancelled = true;
    _active?.close();
  }

  Future<bool> _verified(File file, AvailableRelease release) async =>
      await file.exists() &&
      await file.length() > 0 &&
      (await sha256.bind(file.openRead()).first).toString() == release.sha256;

  @override
  Future<void> download(
    AvailableRelease release,
    TransferProgress progress,
  ) async {
    if (_active != null) throw const UpdateFailure('已有下载正在进行');
    _cancelled = false;
    final client = _client();
    _active = client;
    File? partial;
    try {
      final file = await _package(release);
      if (await _verified(file, release) || _cancelled) return;
      final request = http.Request('GET', release.downloadUrl)
        ..followRedirects = false;
      final response = await client.send(request).timeout(_timeout);
      final total = response.contentLength;
      if (response.statusCode != 200 ||
          (total != null && (total <= 0 || total > _limit))) {
        throw const UpdateFailure('安装包不可用，请稍后重试');
      }
      partial = File('${file.path}.part');
      final output = await partial.open(mode: FileMode.write);
      var received = 0;
      try {
        await for (final bytes in response.stream.timeout(_timeout)) {
          if (_cancelled) return;
          received += bytes.length;
          if (received > (total ?? _limit)) {
            throw const UpdateFailure('安装包大小异常');
          }
          await output.writeFrom(bytes);
          progress(received, total);
        }
      } finally {
        await output.close();
      }
      if ((total != null && received != total) ||
          !await _verified(partial, release)) {
        throw const UpdateFailure('安装包校验失败，请重新下载');
      }
      if (_cancelled) return;
      await partial.rename(file.path);
      partial = null;
      await for (final old in file.parent.list(followLinks: false)) {
        if (old is File &&
            old.uri.pathSegments.last != file.uri.pathSegments.last &&
            RegExp(
              r'^[0-9a-f]{64}\.(zip|exe|apk)(\.part)?$',
            ).hasMatch(old.uri.pathSegments.last)) {
          try {
            await old.delete();
          } on FileSystemException {
            /* Installer in use. */
          }
        }
      }
    } finally {
      client.close();
      try {
        if (partial != null && await partial.exists()) await partial.delete();
      } finally {
        _active = null;
      }
    }
  }

  @override
  Future<void> install(AvailableRelease release) async {
    final file = await _package(release);
    if (!await _verified(file, release)) {
      throw const UpdateFailure('安装包已失效，请重新下载', retryDownload: true);
    }
    if (Platform.isAndroid) {
      final launched = await const MethodChannel('mission_book/device')
          .invokeMethod<bool>('installUpdate', {
            'path': file.path,
            'build': release.buildNumber,
          });
      if (launched != true) throw const UpdateFailure('请允许安装此来源的应用，返回后再次点击安装');
      return;
    }
    if (release.isArchive) {
      await Process.start('explorer.exe', [
        '/select,',
        file.path.replaceAll('/', '\\'),
      ], mode: ProcessStartMode.detached);
      return;
    }
    await Process.start(file.path, [
      '/MISSIONUPDATE=1',
      '/SILENT',
      '/NORESTART',
    ], mode: ProcessStartMode.detached);
    await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
  }
}
