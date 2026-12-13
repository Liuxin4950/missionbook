import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/wasm.dart';
import 'package:sqlite3/wasm.dart';

import '../../application/settings/device_settings_ports.dart';
import '../local/app_database.dart';

/// Web 导出仍在内存拼包，总上限保持 768 MiB；展开后受浏览器内存约束。
const maxBackupArchiveBytes = 768 * 1024 * 1024;
const maxExpandedBackupArchiveBytes = 1024 * 1024 * 1024;

Future<AppDatabase> openBackupValidationDatabase() async {
  final sqlite = await WasmSqlite3.loadFromUrl(
    Uri.base.resolve('sqlite3.wasm'),
  );
  sqlite.registerVirtualFileSystem(InMemoryFileSystem(), makeDefault: true);
  return AppDatabase(executor: WasmDatabase.inMemory(sqlite));
}

/// 浏览器平台的流式包写入器：仍以内存 [Archive] 组装，超限在追加前拒绝。
abstract interface class BackupWriteSink {
  Future<void> addBytes(String entry, Uint8List bytes);

  /// Web 不支持文件型条目。
  Future<void> addFile(String entry, Object file);

  /// 返回内存整包结果。
  Future<Uint8List> finish();

  /// Web 没有临时包路径。
  Future<String?> finishToPath();

  /// 结束打包并交给浏览器下载。
  Future<String?> saveTo(AppDevice device, String fileName);

  /// 释放内存中的条目，可重复调用。
  Future<void> discard();
}

BackupWriteSink createBackupWriteSink() => WebBackupWriteSink();

/// 组装并通过浏览器下载保存；失败时不留下可复用的半包。
Future<String?> writeBackup({
  required AppDevice device,
  required String fileName,
  required Future<void> Function(BackupWriteSink sink) fill,
}) async {
  final sink = createBackupWriteSink();
  try {
    await fill(sink);
    return await sink.saveTo(device, fileName);
  } finally {
    await sink.discard();
  }
}

class WebBackupWriteSink implements BackupWriteSink {
  final _archive = Archive();
  int _bytes = 0;
  bool _finished = false;

  @override
  Future<void> addBytes(String entry, Uint8List bytes) async {
    if (_finished) throw StateError('备份包已经结束');
    if (_bytes + bytes.length > maxBackupArchiveBytes) {
      throw const FormatException('备份超过 768 MiB');
    }
    _bytes += bytes.length;
    _archive.addFile(ArchiveFile(entry, bytes.length, bytes));
  }

  @override
  Future<void> addFile(String entry, Object file) async =>
      throw UnsupportedError('浏览器不支持文件型备份条目');

  @override
  Future<Uint8List> finish() async {
    if (_finished) throw StateError('备份包已经结束');
    _finished = true;
    return Uint8List.fromList(ZipEncoder().encode(_archive));
  }

  @override
  Future<String?> finishToPath() async =>
      throw UnsupportedError('浏览器请使用内存结果');

  @override
  Future<String?> saveTo(AppDevice device, String fileName) async =>
      device.saveBackup(await finish(), fileName);

  @override
  Future<void> discard() async {
    await _archive.clear();
    _bytes = 0;
  }
}