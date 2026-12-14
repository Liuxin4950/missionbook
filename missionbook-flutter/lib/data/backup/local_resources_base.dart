import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/assistant/assistant_provider_catalog.dart';
import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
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

bool _assistantSetting(String key) =>
    key.startsWith('assistant_') &&
    !key.startsWith('assistant_development_') &&
    !isAssistantCredentialStorageKey(key);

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
        if (_assistantSetting(entry.key)) entry.key: entry.value,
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
  Future<void> replace(
    BackupSection section,
    bool Function(String) accepts,
  ) async {
    if (sections != null && !sections.contains(section)) return;
    final data = decoded[section.name];
    if (data == null) return;
    if (data is! Map) throw const FormatException('备份设置内容无效');
    final entries = <String, String>{};
    for (final entry in data.entries) {
      final key = entry.key;
      if (key is! String || !accepts(key)) continue;
      final value = entry.value;
      if (value is! String) throw const FormatException('备份设置内容无效');
      entries[key] = value;
    }
    final keys = section == BackupSection.developmentSettings
        ? developmentSettingsKeys
        : (await storage.readAll()).keys.where(accepts);
    for (final key in keys.toList()) {
      if (!entries.containsKey(key)) await storage.delete(key: key);
    }
    for (final entry in entries.entries) {
      await storage.write(key: entry.key, value: entry.value);
    }
  }

  await replace(BackupSection.assistantSettings, _assistantSetting);
  await replace(
    BackupSection.developmentSettings,
    developmentSettingsKeys.contains,
  );
}
