import '../../application/platform/backup_file_picker.dart';
import '../platform/file_picker.dart';
import 'backup_zip.dart';

BackupFilePicker createBackupFilePicker() => const PlatformBackupFilePicker();

class PlatformBackupFilePicker implements BackupFilePicker {
  const PlatformBackupFilePicker();

  @override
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
      await releasePlatformFile(file);
      throw FormatException(
        '请选择不超过 ${maxBackupBytes ~/ (1024 * 1024)} MiB 的 ZIP 备份',
      );
    }
    return (
      name: file.name,
      length: file.length,
      openRead: () async* {
        try {
          yield* file.openRead();
        } finally {
          await releasePlatformFile(file);
        }
      },
    );
  }
}
