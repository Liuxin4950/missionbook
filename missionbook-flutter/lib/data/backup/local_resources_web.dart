import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import '../../core/config/app_secure_storage.dart';
import 'backup_manifest.dart';
import 'local_resources_base.dart';

LocalResourceStore createLocalResourceStore() => WebLocalResourceStore();

/// 浏览器没有应用支持目录，仅同步安全存储中的助手设置与开发偏好。
class WebLocalResourceStore implements LocalResourceStore {
  WebLocalResourceStore({FlutterSecureStorage? storage})
    : _storage = storage ?? defaultAppSecureStorage;

  final FlutterSecureStorage _storage;

  @override
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  }) async {
    final sections = await collectSecureStorageSections(
      _storage,
      resources,
      development: development,
    );
    if (sections.isEmpty) return {};
    return {
      localResourcesEntry: Uint8List.fromList(
        utf8.encode(jsonEncode(sections)),
      ),
    };
  }

  @override
  Future<void> apply(
    Map<String, Uint8List> files, [
    Set<BackupSection>? sections,
  ]) async {
    final raw = files[localResourcesEntry];
    if (raw == null) return;
    final decoded = jsonDecode(utf8.decode(raw));
    if (decoded is! Map) throw const FormatException('本机资源清单无效');
    await applySecureStorageSections(_storage, decoded, sections);
  }

  @override
  Future<int> installedSpeechBytes() async => 0;
}
