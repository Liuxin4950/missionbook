import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

/// 按 DSH 的 engines 选择官方 Windows LTS 包。优先同一主版本，不做隐式降级。
Version? compatibleWindowsNode(
  List<Object?> releases, {
  required String arch,
  VersionConstraint? constraint,
  Version? current,
}) {
  Version? sameMajor, latest;
  for (final item in releases) {
    if (item case {'version': final String name, 'lts': final String lts, 'files': final List<Object?> files}) {
      if (lts.isEmpty || !files.contains('win-$arch-zip') ||
          !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(name)) {continue;}
      final version = Version.parse(name.substring(1));
      if (constraint?.allows(version) == false ||
          (current != null && version <= current)) {continue;}
      if (current?.major == version.major &&
          (sameMajor == null || version > sameMajor)) {sameMajor = version;}
      if (latest == null || version > latest) latest = version;
    }
  }
  return sameMajor ?? latest;
}

/// 下载到私有暂存目录。校验摘要、解压并对新工具执行版本探测后才切换目录。
Future<({String nodePath, String npmPath})> installWindowsNode({
  required String runtimeDir,
  required String arch,
  required Uri base,
  required http.Client client,
  required VersionConstraint? constraint,
  required Version? current,
  required void Function(String phase, int received, int total) onProgress,
  required void Function() checkCancelled,
  required Future<bool> Function(String node, String npm, Version version) validate,
}) async {
  const timeout = Duration(seconds: 45);
  Future<String> readText(String path) async {
    checkCancelled();
    final response = await client.get(base.resolve(path)).timeout(timeout);
    if (response.statusCode != 200) {
      throw PlatformException(code: 'runtime_node_download_failed',
          message: '读取 Node.js 发布信息失败（HTTP ${response.statusCode}）。请检查网络后重试。');
    }
    return utf8.decode(response.bodyBytes);
  }

  onProgress('resolving_node', 0, 0);
  final version = compatibleWindowsNode(
    jsonDecode(await readText('index.json')) as List<Object?>,
    arch: arch, constraint: constraint, current: current,
  );
  if (version == null) {
    throw PlatformException(code: 'runtime_node_unavailable',
        message: '没有找到满足要求的 Windows LTS 升级包，已保留原环境。请核对 DSH 版本要求。');
  }
  final name = 'node-v$version-win-$arch';
  final sums = await readText('v$version/SHASUMS256.txt');
  final expected = const LineSplitter().convert(sums)
      .map((line) => line.trim().split(RegExp(r'\s+')))
      .where((parts) => parts.length == 2 && parts.last == '$name.zip')
      .firstOrNull?.first;
  if (expected == null || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expected)) {
    throw PlatformException(code: 'runtime_node_checksum_missing',
        message: '找不到对应的 Node.js 安装包校验值，已停止安装。');
  }
  checkCancelled();
  final temp = await Directory(runtimeDir).createTemp('node-stage-');
  final archive = File.fromUri(temp.uri.resolve('node.zip'));
  final next = Directory.fromUri(temp.uri.resolve('next/'));
  final previous = Directory.fromUri(temp.uri.resolve('previous/'));
  final target = Directory.fromUri(Directory(runtimeDir).uri.resolve('node/'));
  var keepBackup = false;
  try {
    onProgress('downloading_node', 0, 0);
    final response = await client.send(http.Request('GET', base.resolve('v$version/$name.zip'))).timeout(timeout);
    if (response.statusCode != 200) {
      throw PlatformException(code: 'runtime_node_download_failed',
          message: '下载独立 Node.js 失败（HTTP ${response.statusCode}）。请检查网络后重试。');
    }
    final total = response.contentLength ?? 0;
    var received = 0;
    final interval = Stopwatch()..start();
    await response.stream.timeout(timeout).map((chunk) {
      checkCancelled();
      received += chunk.length;
      if (interval.elapsedMilliseconds >= 150 || received == total || received == chunk.length) {
        onProgress('downloading_node', received, total);
        interval.reset();
      }
      return chunk;
    }).pipe(archive.openWrite());

    checkCancelled();
    onProgress('checking_node', received, total);
    final digest = await sha256.bind(archive.openRead()).single;
    if (digest.toString() != expected.toLowerCase()) {
      throw PlatformException(code: 'runtime_node_checksum_invalid',
          message: 'Node.js 安装包校验失败，已保留原环境。请重新下载。');
    }
    checkCancelled();
    onProgress('extracting_node', received, total);
    await _extract(archive.path, next.path, name);
    checkCancelled();
    onProgress('verifying_node', received, total);
    final node = File.fromUri(next.uri.resolve('node.exe'));
    final npm = File.fromUri(next.uri.resolve('npm.cmd'));
    if (!await node.exists() || !await npm.exists() ||
        !await validate(node.path, npm.path, version)) {
      throw PlatformException(code: 'runtime_node_invalid',
          message: '新版本未通过运行验证，已保留原环境。');
    }
    checkCancelled();
    if (await target.exists()) {
      await target.rename(previous.path);
      keepBackup = true;
    }
    try {
      await next.rename(target.path);
    } catch (_) {
      if (keepBackup) {
        await previous.rename(target.path);
        keepBackup = false;
      }
      rethrow;
    }
    keepBackup = false;
    return (nodePath: File.fromUri(target.uri.resolve('node.exe')).path,
            npmPath: File.fromUri(target.uri.resolve('npm.cmd')).path);
  } finally {
    if (!keepBackup) {
      try {
        await temp.delete(recursive: true);
      } on FileSystemException {
        // 临时文件被系统占用不应覆盖安装结果。
      }
    }
  }
}

/// 解压和同步文件写入在独立 isolate 运行，避免阻塞界面。
Future<void> _extract(String zip, String dir, String name) => Isolate.run(() {
  final input = InputFileStream(zip);
  try {
    final archive = ZipDecoder().decodeStream(input);
    for (final entry in archive) {
      final parts = entry.name.replaceAll('\\', '/').split('/');
      if (parts.first != name || entry.isSymbolicLink ||
          parts.any((part) => part == '..' || part == '.' || part.contains(':'))) {
        throw const FormatException('无效的 Node.js 安装包路径');
      }
      if (!entry.isFile) continue;
      final path = [dir, ...parts.skip(1)].join(Platform.pathSeparator);
      final file = File(path);
      file.parent.createSync(recursive: true);
      final out = OutputFileStream(file.path);
      try {
        entry.writeContent(out);
      } finally {
        out.closeSync();
      }
    }
  } finally {
    input.closeSync();
  }
});
