import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/data/backup/backup_writer_native.dart';

class _RecordingDevice implements AppDevice {
  Object? file;
  String? name;

  @override
  Future<String?> saveBackupFile(Object file, String fileName) async {
    this.file = file;
    name = fileName;
    return '已保存';
  }

  @override
  Future<String?> saveBackup(Uint8List bytes, String fileName) async => '内存保存';

  @override
  Future<LocalProfile> readProfile() async => const LocalProfile();

  @override
  Future<void> saveProfile(LocalProfile profile) async {}

  @override
  Future<DeviceCapabilities> capabilities() async =>
      const DeviceCapabilities(version: 'test', platform: DevicePlatform.other);

  @override
  Future<void> openSettings({required bool exactAlarms}) async {}
}

Future<Map<String, Uint8List>> _readEntries(String path) async {
  final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
  return {
    for (final file in archive)
      if (file.isFile) file.name: file.content,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('missionbook_writer_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('逐条追加字节后 finishToPath 产出可读 ZIP', () async {
    final sink = NativeBackupWriteSink(directory: () async => root);
    await sink.addBytes('database.json', Uint8List.fromList([1, 2, 3]));
    await sink.addBytes(
      'assistant-conversations.json',
      Uint8List.fromList([4, 5]),
    );
    final path = await sink.finishToPath();
    expect(path, isNotNull);

    final entries = await _readEntries(path!);
    expect(
      entries.keys,
      containsAll(['database.json', 'assistant-conversations.json']),
    );
    expect(entries['database.json'], [1, 2, 3]);
    expect(entries['assistant-conversations.json'], [4, 5]);
    await sink.discard();
  });

  test('addFile 以文件流追加条目', () async {
    final source = File('${root.path}/session.zip');
    await source.writeAsBytes([9, 8, 7], flush: true);
    final sink = NativeBackupWriteSink(directory: () async => root);
    await sink.addFile('development/sessions/session.zip', source);
    final path = await sink.finishToPath();

    final entries = await _readEntries(path!);
    expect(entries['development/sessions/session.zip'], [9, 8, 7]);
    await sink.discard();
  });

  test('saveTo 交给设备保存并清理临时目录', () async {
    final device = _RecordingDevice();
    final sink = NativeBackupWriteSink(directory: () async => root);
    await sink.addBytes('manifest.json', Uint8List.fromList([1]));

    final result = await sink.saveTo(device, 'MissionBook.zip');
    expect(result, '已保存');
    expect(device.name, 'MissionBook.zip');
    final saved = device.file as File;
    expect(saved.path.endsWith('.zip'), isTrue);
    expect(await saved.parent.exists(), isFalse);
  });
}
