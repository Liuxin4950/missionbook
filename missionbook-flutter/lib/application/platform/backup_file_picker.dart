import 'file_source.dart';

/// 备份文件选择的来源类型；与通用文件选择共用只读文件流。
typedef BackupFileSource = PickedFileSource;

/// 备份文件选择的抽象端口；具体实现留在 data 层。
abstract interface class BackupFilePicker {
  Future<BackupFileSource?> pickBackupFileSource();
}
