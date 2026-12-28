import 'dart:typed_data';

import 'development_archive_store.dart';
import 'development_backup.dart';

DevelopmentArchiveStore createDevelopmentArchiveStore() =>
    WebDevelopmentArchiveStore();

/// Web 没有应用支持目录与 DSH 开发环境；备份可以携带归档条目，
/// 但本机无法落盘，恢复时明确拒绝而不是静默丢弃。
class WebDevelopmentArchiveStore implements DevelopmentArchiveStore {
  @override
  bool get supportsWrite => false;

  @override
  Future<int> writeArchives(
    DevelopmentArchive archive,
    Map<String, Uint8List> files,
  ) async {
    if (files.isEmpty) return 0;
    throw const FormatException('当前平台不支持写入开发会话归档');
  }
}