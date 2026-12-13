import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/assistant/assistant_provider_catalog.dart';
import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import 'backup_manifest.dart';
import 'development_backup.dart';

/// 备份包内本机资源的固定入口名；归档白名单与恢复共用同一份常量。
const localResourcesEntry = 'local-resources.json';
const speechEntryPrefix = 'speech/';

/// 收集与写回数据库之外的本机资源。备份服务只认相对路径和字节，
/// 不认识安全存储、偏好文件或模型目录。
abstract interface class LocalResourceStore {
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  });

  Future<void> apply(
    Map<String, Uint8List> files, [
    Set<BackupSection>? sections,
  ]);

  Future<int> installedSpeechBytes();
}

/// IO 与 Web 共用的安全存储备份采集：只带走非敏感助手设置与开发偏好白名单。
Future<Map<String, Object?>> collectSecureStorageSections(
  FlutterSecureStorage storage,
  Set<BackupResource> resources, {
  DevelopmentScope? development,
}) async {
  final sections = <String, Object?>{};
  if (resources.contains(BackupResource.assistantSettings)) {
    final settings = {
      for (final entry in (await storage.readAll()).entries)
        if (!isAssistantCredentialStorageKey(entry.key))
          entry.key: entry.value,
    };
    if (settings.isNotEmpty) sections['assistantSettings'] = settings;
  }
  if (development?.includeSettings ?? false) {
    final settings = await readDevelopmentSettings(storage);
    if (settings.isNotEmpty) sections['developmentSettings'] = settings;
  }
  return sections;
}

/// IO 与 Web 共用的安全存储恢复：非凭据助手设置与开发白名单键按分区写回。
Future<void> applySecureStorageSections(
  FlutterSecureStorage storage,
  Map<Object?, Object?> decoded, [
  Set<BackupSection>? sections,
]) async {
  final settings = decoded['assistantSettings'];
  if (settings != null) {
    if (settings is! Map) throw const FormatException('助手设置内容无效');
    final entries = <String, String>{};
    for (final entry in settings.entries) {
      final value = entry.value;
      if (entry.key is! String || value is! String) {
        throw const FormatException('助手设置内容无效');
      }
      entries[entry.key as String] = value;
    }
    for (final key in (await storage.readAll()).keys.toList()) {
      if (!isAssistantCredentialStorageKey(key) && !entries.containsKey(key)) {
        await storage.delete(key: key);
      }
    }
    for (final entry in entries.entries) {
      if (isAssistantCredentialStorageKey(entry.key)) continue;
      await storage.write(key: entry.key, value: entry.value);
    }
  }
  final development = decoded['developmentSettings'];
  if (development != null &&
      (sections == null ||
          sections.contains(BackupSection.developmentSettings))) {
    if (development is! Map) throw const FormatException('开发偏好内容无效');
    final entries = <String, String>{};
    for (final entry in development.entries) {
      final value = entry.value;
      if (!developmentSettingsKeys.contains(entry.key)) continue;
      if (value is! String) throw const FormatException('开发偏好内容无效');
      entries[entry.key as String] = value;
    }
    for (final key in developmentSettingsKeys) {
      final value = entries[key];
      if (value == null) {
        await storage.delete(key: key);
      } else {
        await storage.write(key: key, value: value);
      }
    }
  }
}
