part of 'planning_library_native.dart';

const _libraryManifest = 'planning-library.json';
const _maxLibraryEntries = 20000;
const _maxLibraryManifest = 16 * 1024 * 1024;
const _deviceChannel = MethodChannel('mission_book/device');
final _cacheEntry = RegExp(
  r'^pages/(?:text|ocr|vision)-[1-9][0-9]*-(?:v1|dv_[a-zA-Z0-9]+_v2(?:_[a-f0-9]{16})?|[a-f0-9]{64})\.json$',
);
final _checksum = RegExp(r'^[a-f0-9]{64}$');

Future<int?> _availableDiskSpace(String path) async {
  try {
    return await _deviceChannel.invokeMethod<int>(
      'availableDiskSpace',
      {'path': path},
    );
  } on Object {
    return null;
  }
}

Future<void> _ensureDiskSpace(String path, int requiredBytes, String label) async {
  final free = await _availableDiskSpace(path);
  if (free == null) return;
  final needed = (requiredBytes * 1.2).ceil();
  if (free < needed) {
    final freeMb = (free / (1024 * 1024)).toStringAsFixed(0);
    final needMb = (needed / (1024 * 1024)).toStringAsFixed(0);
    throw FormatException('可用空间不足（$label）：剩余约 $freeMb MiB，需要约 $needMb MiB');
  }
}

void _isolateWorker<T, A>(
  ({SendPort port, T Function(A) entry, A arg}) message,
) {
  try {
    message.port.send(_IsolateOk<T>(message.entry(message.arg)));
  } on FormatException catch (error) {
    message.port.send(_IsolateErr(error.message, true));
  } catch (error) {
    message.port.send(_IsolateErr(error.toString(), false));
  }
}

void _writeLibraryZipTask(
  ({String zipPath, List<(String, String, bool)> items, Uint8List manifest}) arg,
) => _writeLibraryZip(arg.zipPath, arg.items, arg.manifest);

int _extractLibraryBackupTask(({String path, String stage}) arg) =>
    _extractLibraryBackup(arg.path, arg.stage);

Future<T> _runCancellableIsolate<T, A>(
  T Function(A) entry,
  A arg,
  CancellationToken token,
) async {
  token.throwIfCancelled();
  final receive = ReceivePort();
  final exit = ReceivePort();
  Isolate? isolate;
  final completer = Completer<T>();
  var finished = false;
  void cleanup() {
    receive.close();
    exit.close();
  }

  final cancelFuture = token.whenCancelled.then((_) {
    if (!finished) {
      isolate?.kill(priority: Isolate.immediate);
      if (!completer.isCompleted) {
        completer.completeError(const AgentCancelled());
      }
      cleanup();
    }
  });
  unawaited(cancelFuture);

  receive.listen((message) {
    if (finished) return;
    finished = true;
    cleanup();
    if (message is _IsolateOk<T>) {
      if (!completer.isCompleted) completer.complete(message.value);
    } else if (message is _IsolateErr) {
      if (!completer.isCompleted) {
        completer.completeError(
          message.isFormat
              ? FormatException(message.message)
              : StateError(message.message),
        );
      }
    }
  });

  exit.listen((_) {
    if (finished) return;
    finished = true;
    cleanup();
    if (!completer.isCompleted) {
      completer.completeError(
        token.isCancelled
            ? const AgentCancelled()
            : StateError('后台处理意外中断'),
      );
    }
  });

  try {
    isolate = await Isolate.spawn(
      _isolateWorker<T, A>,
      (port: receive.sendPort, entry: entry, arg: arg),
      onExit: exit.sendPort,
      errorsAreFatal: true,
    );
  } catch (error) {
    finished = true;
    cleanup();
    rethrow;
  }
  return completer.future;
}

class _IsolateOk<T> {
  const _IsolateOk(this.value);
  final T value;
}

class _IsolateErr {
  const _IsolateErr(this.message, this.isFormat);
  final String message;
  final bool isFormat;
}

class _NativePlanningBackup implements PlanningLibraryBackup {
  const _NativePlanningBackup(this.library);
  final NativePlanningLibrary library;

  Stream<(String, File)> _entries(PlanningBackupOptions options) async* {
    for (final dir in await library._directories()) {
      final info = await library._info(dir);
      final id = info['fileId'] as String;
      yield ('$id/info.json', File('${dir.path}/info.json'));
      if (options.originals && await library._original(dir).exists()) {
        yield ('$id/source', library._original(dir));
      }
      if (!options.results) continue;
      final index = library._index(dir);
      if (await index.exists()) yield ('$id/text.jsonl', index);
      final extracted = library._extractedText(dir);
      if (await extracted.exists()) {
        yield ('$id/extracted.txt', extracted);
      } else if (!options.originals &&
          (info['kind'] as String? ??
                  library._inferKindFromName(info['name'] as String? ?? '')) ==
              'text' &&
          await library._original(dir).exists()) {
        // 仅备份解析结果时，纯文本仍可导出为 extracted.txt 以便无原件恢复后继续阅读。
        yield ('$id/extracted.txt', library._original(dir));
      }
      final pages = Directory('${dir.path}/pages');
      if (await pages.exists()) {
        await for (final page in pages.list(followLinks: false)) {
          final entry = 'pages/${page.uri.pathSegments.last}';
          if (page is File && _cacheEntry.hasMatch(entry)) {
            yield ('$id/$entry', page);
          }
        }
      }
    }
  }

  @override
  Future<int> estimate(PlanningBackupOptions options) =>
      library._locked(() async {
        var bytes = 0;
        await for (final (_, file) in _entries(options)) {
          bytes += await file.length();
        }
        return bytes;
      });

  @override
  Future<String?> export(
    AppDevice device,
    PlanningBackupOptions options,
    CancellationToken token,
  ) => library._locked(() async {
    final root = await library._root();
    final directory = await root.createTemp('backup-');
    final zipPath = '${directory.path}/library.zip';
    try {
      final items = <(String, String, bool)>[];
      final entries = <String, Object?>{};
      var bytes = 0;
      await for (final (entry, file) in _entries(options)) {
        token.throwIfCancelled();
        var toWrite = file;
        if (entry.endsWith('/info.json')) {
          final info = await library._readJson(file);
          final source = library._original(file.parent);
          // 旧原型的目录没有内容校验值，在备份时补齐，保持原编号和已有正文索引。
          if (info['version'] == null && await source.exists()) {
            info['bytes'] = await source.length();
            info['version'] = await library._digest(source);
          }
          toWrite = File('${directory.path}/${info['fileId']}.json');
          await toWrite.writeAsString(jsonEncode(info));
        }
        final length = await toWrite.length();
        if (length < 0 ||
            bytes > maxExpandedBackupArchiveBytes - _maxLibraryManifest - length) {
          throw const FormatException('资料超过单份备份的 4 GiB 大小限制，请减少备份内容');
        }
        bytes += length;
        if (entries.length >= _maxLibraryEntries - 1) {
          throw const FormatException('资料超过单份备份的数量上限，请减少备份内容');
        }
        entries[entry] = {
          'length': length,
          'sha256': await library._digest(toWrite),
        };
        // 原件（PDF/DOCX/图片）多已压缩，使用 STORE 避免大文件 CPU 阻塞与耗电。
        final storeOnly = entry.endsWith('/source');
        items.add((entry, toWrite.path, storeOnly));
      }
      await _ensureDiskSpace(directory.path, bytes, '导出临时包');
      final manifestBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 'missionbook-planning-library',
            'version': 1,
            'entries': entries,
          }),
        ),
      );
      await _runCancellableIsolate<
        void,
        ({String zipPath, List<(String, String, bool)> items, Uint8List manifest})
      >(
        _writeLibraryZipTask,
        (zipPath: zipPath, items: items, manifest: manifestBytes),
        token,
      );
      token.throwIfCancelled();
      final zipFile = File(zipPath);
      if (!await zipFile.exists() ||
          await zipFile.length() > maxBackupArchiveBytes) {
        throw const FormatException('资料库备份 ZIP 超过 4 GiB');
      }
      final date = DateTime.now().toIso8601String().substring(0, 10);
      return await device.saveBackupFile(
        zipFile,
        'MissionBook-Library-$date.zip',
      );
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {}
    }
  });

  @override
  Future<PlanningRestore?> prepareRestore(CancellationToken token) async {
    final picked = await pickPlatformFile(
      label: '资料库 ZIP 备份',
      extensions: const ['zip'],
      mimeTypes: const ['application/zip'],
      confirmButtonText: '校验资料库备份',
    );
    if (picked == null) return null;
    final root = await library._root();
    final staging = await root.createTemp('restore-');
    try {
      final path = '${staging.path}/backup.zip';
      await _ensureDiskSpace(staging.path, picked.length, '暂存备份包');
      await library._copy(picked, File(path), token);
      // 拷贝到暂存目录后立即释放 Android 选择器缓存，避免 3 倍磁盘峰值。
      await releasePlatformFile(picked);
      final stagingPath = staging.path;
      final expandedBytes = _zipUncompressedBytes(path);
      await _ensureDiskSpace(staging.path, expandedBytes, '解压校验');
      final bytes = await _runCancellableIsolate<int, ({String path, String stage})>(
        _extractLibraryBackupTask,
        (path: path, stage: stagingPath),
        token,
      );
      token.throwIfCancelled();
      await File(path).delete();
      final inputs = await staging
          .list(followLinks: false)
          .where((e) => e is Directory)
          .cast<Directory>()
          .toList();
      final expected = await library._locked(
        () async => {
          for (final dir in inputs) dir.path: await _conflict(dir, root),
        },
      );
      return _NativePlanningRestore(this, staging, root, expected, bytes);
    } catch (_) {
      await releasePlatformFile(picked);
      try {
        await staging.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  Future<PlanningRestore> prepareRestoreFromPath(
    String zipPath,
    CancellationToken token,
  ) async {
    final root = await library._root();
    final staging = await root.createTemp('restore-');
    try {
      final path = '${staging.path}/backup.zip';
      final source = File(zipPath);
      final len = await source.length();
      await _ensureDiskSpace(staging.path, len, '暂存备份包');
      await source.copy(path);
      final stagingPath = staging.path;
      final expandedBytes = _zipUncompressedBytes(path);
      await _ensureDiskSpace(staging.path, expandedBytes, '解压校验');
      final bytes = await _runCancellableIsolate<int, ({String path, String stage})>(
        _extractLibraryBackupTask,
        (path: path, stage: stagingPath),
        token,
      );
      token.throwIfCancelled();
      await File(path).delete();
      final inputs = await staging
          .list(followLinks: false)
          .where((e) => e is Directory)
          .cast<Directory>()
          .toList();
      final expected = await library._locked(
        () async => {
          for (final dir in inputs) dir.path: await _conflict(dir, root),
        },
      );
      return _NativePlanningRestore(this, staging, root, expected, bytes);
    } catch (_) {
      try {
        await staging.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  Future<bool> _conflict(Directory incoming, Directory root) async {
    final info = await library._info(incoming);
    final local = Directory('${root.path}/${info['fileId']}');
    if (!await local.exists()) return false;
    final existing = await library._info(local);
    final original = library._original(local);
    final version =
        existing['version'] ??
        (await original.exists() ? await library._digest(original) : null);
    return info['version'] == null || info['version'] != version;
  }
}

void _writeLibraryZip(
  String zipPath,
  List<(String, String, bool)> items,
  Uint8List manifestBytes,
) {
  final encoder = ZipFileEncoder();
  encoder.create(zipPath, level: ZipFileEncoder.gzip);
  try {
    for (final (entry, filePath, storeOnly) in items) {
      encoder.addFileSync(
        File(filePath),
        entry,
        storeOnly ? ZipFileEncoder.store : ZipFileEncoder.gzip,
      );
    }
    encoder.addArchiveFile(
      ArchiveFile(_libraryManifest, manifestBytes.length, manifestBytes),
    );
  } finally {
    encoder.closeSync();
  }
}

int _zipUncompressedBytes(String zipPath) {
  final stream = InputFileStream(zipPath);
  try {
    final directory = ZipDirectory()..read(stream);
    var total = 0;
    for (final header in directory.fileHeaders) {
      final size = header.uncompressedSize;
      if (size < 0 ||
          size > maxExpandedBackupArchiveBytes ||
          total > maxExpandedBackupArchiveBytes - size) {
        throw const FormatException('资料库备份包含无效条目或体积超过上限');
      }
      total += size;
    }
    return total;
  } finally {
    stream.closeSync();
  }
}

int _extractLibraryBackup(String path, String stage) {
  final stream = InputFileStream(path);
  try {
    final directory = ZipDirectory()..read(stream);
    final names = <String>{};
    var bytes = 0;
    if (directory.fileHeaders.length > _maxLibraryEntries) {
      throw const FormatException('备份条目过多');
    }
    for (final header in directory.fileHeaders) {
      final size = header.uncompressedSize;
      final name = header.filename;
      if (size < 0 ||
          size > maxExpandedBackupArchiveBytes ||
          bytes > maxExpandedBackupArchiveBytes - size ||
          !names.add(name) ||
          !_allowedLibraryEntry(name) ||
          (name == _libraryManifest && size > _maxLibraryManifest) ||
          (name.endsWith('.json') &&
              name != _libraryManifest &&
              size > 8 * 1024 * 1024) ||
          (header.versionMadeBy >> 8 == 3 &&
              (header.externalFileAttributes >> 16) & 0xf000 == 0xa000)) {
        throw const FormatException('资料库备份包含无效条目或体积超过上限');
      }
      bytes += size;
    }
    final archive = ZipDecoder().decodeStream(stream);
    final manifest = archive.findFile(_libraryManifest);
    if (manifest == null) throw const FormatException('这不是资料库独立备份');
    final manifestTemp = File('$stage/.manifest.tmp');
    final manifestOut = _BoundedOutput(manifestTemp.path, _maxLibraryManifest);
    try {
      manifest.writeContent(manifestOut);
    } finally {
      manifestOut.closeSync();
    }
    final String manifestText;
    try {
      manifestText = manifestTemp.readAsStringSync();
    } finally {
      if (manifestTemp.existsSync()) manifestTemp.deleteSync();
    }
    final document = jsonDecode(manifestText);
    if (document is! Map ||
        document['format'] != 'missionbook-planning-library' ||
        document['version'] != 1 ||
        document['entries'] is! Map) {
      throw const FormatException('不支持的资料库备份版本');
    }
    final entries = document['entries'] as Map;
    names.remove(_libraryManifest);
    if (entries.length != names.length || !names.every(entries.containsKey)) {
      throw const FormatException('资料库备份内容与清单不一致');
    }
    for (final entry in archive) {
      if (entry.name == _libraryManifest) continue;
      final metadata = entries[entry.name];
      if (metadata is! Map ||
          metadata['length'] != entry.size ||
          !_checksum.hasMatch('${metadata['sha256']}') ||
          !entry.isFile ||
          entry.symbolicLink != null) {
        throw const FormatException('资料库备份条目损坏');
      }
      final destination = File('$stage/${entry.name}');
      destination.parent.createSync(recursive: true);
      final output = _BoundedOutput(destination.path, entry.size);
      try {
        entry.writeContent(output);
      } finally {
        output.closeSync();
      }
      final input = destination.openSync();
      final hash = _BackupDigestSink();
      final chunks = sha256.startChunkedConversion(hash);
      try {
        while (true) {
          final block = input.readSync(1024 * 1024);
          if (block.isEmpty) break;
          chunks.add(block);
        }
        chunks.close();
        if (input.lengthSync() != entry.size ||
            hash.digest != metadata['sha256']) {
          throw const FormatException('资料库备份未通过内容校验');
        }
      } finally {
        input.closeSync();
      }
    }
    for (final id in names.map((name) => name.split('/').first).toSet()) {
      final infoPath = '$id/info.json';
      if (!names.contains(infoPath)) throw const FormatException('资料缺少目录信息');
      final infoFile = File('$stage/$infoPath');
      final info = jsonDecode(infoFile.readAsStringSync());
      final version = info is Map ? info['version'] : null;
      if (info is! Map ||
          info['fileId'] != id ||
          info['name'] is! String ||
          (version != null && !_checksum.hasMatch('$version')) ||
          (names.contains('$id/source') &&
              entries['$id/source']['sha256'] != version)) {
        throw const FormatException('资料目录或原件版本不匹配');
      }
      // 恢复包没有正文索引/缓存且无原件时清掉文本索引派生字段，避免把旧元数据当作有效索引。
      if (!names.contains('$id/text.jsonl') &&
          !names.contains('$id/extracted.txt') &&
          !names.contains('$id/source') &&
          info['pages'] == null &&
          _textIndexFields.any(info.containsKey)) {
        final cleaned = Map<String, Object?>.from(info);
        for (final field in _textIndexFields) {
          cleaned.remove(field);
        }
        infoFile.writeAsStringSync(jsonEncode(cleaned));
      }
    }
    return bytes;
  } finally {
    stream.closeSync();
  }
}

bool _allowedLibraryEntry(String name) {
  if (name == _libraryManifest) return true;
  final slash = name.indexOf('/');
  if (slash < 0 ||
      !NativePlanningLibrary._id.hasMatch(name.substring(0, slash))) {
    return false;
  }
  final entry = name.substring(slash + 1);
  return const {'info.json', 'source', 'text.jsonl', 'extracted.txt'}
          .contains(entry) ||
      _cacheEntry.hasMatch(entry);
}

class _BackupDigestSink implements Sink<Digest> {
  String? digest;
  @override
  void add(Digest data) => digest = data.toString();
  @override
  void close() {}
}

class _NativePlanningRestore implements PlanningRestore {
  _NativePlanningRestore(
    this.backup,
    this.staging,
    this.root,
    this.expected,
    this.bytes,
  );

  final _NativePlanningBackup backup;
  final Directory staging;
  final Directory root;
  final Map<String, bool> expected;
  bool _finished = false;

  @override
  final int bytes;
  @override
  int get documents => expected.length;
  @override
  int get conflicts => expected.values.where((value) => value).length;

  @override
  Future<void> commit() => backup.library._locked(() async {
    if (_finished) throw StateError('恢复预览已经关闭');
    for (final entry in expected.entries) {
      if (await backup._conflict(Directory(entry.key), root) != entry.value) {
        throw StateError('本机资料已变化，请重新校验备份');
      }
    }
    final undo = <Future<void> Function()>[];
    try {
      for (final entry in expected.entries.where((entry) => !entry.value)) {
        final incoming = Directory(entry.key);
        final info = await backup.library._info(incoming);
        final target = Directory('${root.path}/${info['fileId']}');
        if (!await target.exists()) {
          final written = await incoming.rename(target.path);
          undo.add(() async {
            await written.rename(incoming.path);
          });
          continue;
        }
        // 同版本只补齐文件和引用。设备上的阅读位置与现有缓存保持优先。
        final local = await backup.library._info(target);
        final incomingBase = incoming.path.replaceAll('\\', '/');
        await for (final file in incoming.list(
          recursive: true,
          followLinks: false,
        )) {
          if (file is! File || file.uri.pathSegments.last == 'info.json') {
            continue;
          }
          final normalized = file.path.replaceAll('\\', '/');
          final relative = normalized.startsWith('$incomingBase/')
              ? normalized.substring(incomingBase.length + 1)
              : file.uri.pathSegments.last;
          final destination = File('${target.path}/$relative');
          if (await destination.exists()) continue;
          await destination.parent.create(recursive: true);
          final moved = await file.rename(destination.path);
          undo.add(() async {
            await moved.rename(file.path);
          });
        }
        undo.add(() => backup.library._saveInfo(target, local));
        final refs = {
          for (final value in [
            ...(local['references'] as List? ?? const []),
            ...(info['references'] as List? ?? const []),
          ])
            jsonEncode(value): value,
        };
        final nonNullLocal = <String, Object?>{
          for (final e in local.entries)
            if (e.value != null) e.key: e.value,
        };
        await backup.library._saveInfo(target, {
          ...info,
          ...nonNullLocal,
          'references': refs.values.toList(),
        });
      }
      _finished = true;
    } catch (_) {
      for (final reverse in undo.reversed) {
        try {
          await reverse();
        } catch (_) {}
      }
      rethrow;
    }
  });

  @override
  Future<void> discard() async {
    _finished = true;
    if (await staging.exists()) {
      try {
        await staging.delete(recursive: true);
      } catch (_) {}
    }
  }
}
