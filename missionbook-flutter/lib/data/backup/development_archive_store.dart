import 'dart:typed_data';

import 'development_backup.dart';
import 'development_archive_store_web.dart'
    if (dart.library.io) 'development_archive_store_io.dart'
    as platform;

/// 把开发会话归档写到本机应用支持目录；只负责落盘，不解析 ZIP 内容。
/// 归档仅用于留存与迁移留证，不会自动导入 DSH 开发环境。
abstract interface class DevelopmentArchiveStore {
  /// 当前平台是否支持将开发会话归档落盘。
  bool get supportsWrite;

  /// 以 [DevelopmentArchive.backupId] 为目录整体覆盖写入；同 ID 重复写入幂等。
  /// [files] 以清单 entry 为键（`development/sessions/<id>.zip`），提供原始字节。
  Future<int> writeArchives(
    DevelopmentArchive archive,
    Map<String, Uint8List> files,
  );
}

DevelopmentArchiveStore createDevelopmentArchiveStore() =>
    platform.createDevelopmentArchiveStore();