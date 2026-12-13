import 'dart:typed_data';

import '../platform/file_picker.dart';
import 'backup_archive.dart';

/// 导入时按文件流读取的来源；长度先校验，读取过程仍可逐块检查。
typedef BackupFileSource = PickedFileSource;

/// 文件流入口：不先整包读入内存，由调用方按需消费。
Future<BackupFileSource?> pickBackupFileSource() async {
  final file = await pickPlatformFile(
    label: 'MissionBook 完整备份',
    extensions: const ['zip'],
    mimeTypes: const ['application/zip'],
    confirmButtonText: '校验备份',
  );
  if (file == null) return null;
  if (!file.name.toLowerCase().endsWith('.zip') ||
      file.length > maxBackupBytes) {
    throw const FormatException('请选择不超过 256 MiB 的 ZIP 备份');
  }
  return file;
}

Future<Uint8List?> pickBackupFile() async {
  final file = await pickBackupFileSource();
  if (file == null) return null;
  return readPickedFileBytes(
    file,
    maxBytes: maxBackupBytes,
    overflowMessage: '备份超过 256 MiB',
  );
}
