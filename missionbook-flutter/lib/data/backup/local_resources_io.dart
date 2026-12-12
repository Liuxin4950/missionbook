import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/assistant/assistant_provider_catalog.dart';
import '../../application/backup/backup_scope.dart';
import '../../application/backup/backup_service.dart';
import '../speech/speech_model_store.dart';
import 'backup_manifest.dart';
import 'development_backup.dart';
import 'local_resources_base.dart';

LocalResourceStore createLocalResourceStore() => IoLocalResourceStore();

/// 助手设置来自设备安全存储，资料/动效/提醒是应用支持目录下的独立偏好文件；
/// 页面分页偏好只保留在本机，不随可备份的动效偏好导出或恢复。
class IoLocalResourceStore implements LocalResourceStore {
  IoLocalResourceStore({
    Future<Directory> Function()? directory,
    FlutterSecureStorage? storage,
    SpeechModelStore? speech,
  }) : _directory = directory ?? getApplicationSupportDirectory,
       _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(encryptedSharedPreferences: true),
           ),
       _speech = speech ?? createSpeechModelStore();

  final Future<Directory> Function() _directory;
  final FlutterSecureStorage _storage;
  final SpeechModelStore _speech;

  static const _preferenceFiles = {
    'localProfile': 'local_profile.json',
    'motion': 'page_motion.txt',
    'reminders': 'reminders.json',
  };

  @override
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  }) async {
    final files = <String, Uint8List>{};
    final sections = <String, Object?>{};
    if (resources.contains(BackupResource.assistantSettings)) {
      // 凭据只留在设备安全存储，备份仅携带模型目录、语音、权限、人格等非敏感设置。
      final settings = {
        for (final entry in (await _storage.readAll()).entries)
          if (!isAssistantCredentialStorageKey(entry.key))
            entry.key: entry.value,
      };
      // 没有可带走的非敏感项时不写空 section，避免恢复时整份清空目标设置。
      if (settings.isNotEmpty) sections['assistantSettings'] = settings;
    }
    if (resources.contains(BackupResource.localPreferences)) {
      for (final entry in _preferenceFiles.entries) {
        final value = await _readText(entry.value);
        sections[entry.key] = entry.key == 'motion' && value != null
            ? _withoutPanePreference(value)
            : value;
      }
    }
    if (development?.includeSettings ?? false) {
      final settings = await readDevelopmentSettings(_storage);
      // 三项全空时不写段，避免恢复时把目标设备的开发偏好清空。
      if (settings.isNotEmpty) sections['developmentSettings'] = settings;
    }
    if (sections.isNotEmpty) {
      files[localResourcesEntry] = Uint8List.fromList(
        utf8.encode(jsonEncode(sections)),
      );
    }
    if (resources.contains(BackupResource.speechModel)) {
      final installed = await _speech.findInstalled();
      if (installed != null) {
        for (final file in senseVoiceFiles) {
          files['$speechEntryPrefix${file.name}'] = await File(
            '${installed.directory}/${file.name}',
          ).readAsBytes();
        }
      }
    }
    return files;
  }

  @override
  Future<void> apply(
    Map<String, Uint8List> files, [
    Set<BackupSection>? sections,
  ]) async {
    final raw = files[localResourcesEntry];
    if (raw != null) {
      final decoded = jsonDecode(utf8.decode(raw));
      if (decoded is! Map) throw const FormatException('本机资源清单无效');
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
        // 整份替换非凭据设置：备份里没有的键一并清除。
        // 凭据键不参与替换：旧备份里的凭据字段忽略，本机已有凭据也保持原值。
        for (final key in (await _storage.readAll()).keys.toList()) {
          if (!isAssistantCredentialStorageKey(key) &&
              !entries.containsKey(key)) {
            await _storage.delete(key: key);
          }
        }
        for (final entry in entries.entries) {
          if (isAssistantCredentialStorageKey(entry.key)) continue;
          await _storage.write(key: entry.key, value: entry.value);
        }
      }
      for (final entry in _preferenceFiles.entries) {
        var value = decoded[entry.key];
        if (value == null) continue;
        if (value is! String) throw const FormatException('本机偏好内容无效');
        if (entry.key == 'motion') {
          value = _preservingLocalPanePreference(
            await _readText(entry.value),
            value,
          );
        }
        await _writeText(entry.value, value);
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
        // 只替换三个白名单键：其余开发键与本机凭据保持原值。
        for (final key in developmentSettingsKeys) {
          final value = entries[key];
          if (value == null) {
            await _storage.delete(key: key);
          } else {
            await _storage.write(key: key, value: value);
          }
        }
      }
    }
    final model = files.entries
        .where((entry) => entry.key.startsWith(speechEntryPrefix))
        .toList();
    if (model.isEmpty || !_speech.supported) return;
    final target = Directory('${(await _directory()).path}/speech/sensevoice');
    await target.create(recursive: true);
    for (final entry in model) {
      final name = entry.key.substring(speechEntryPrefix.length);
      // 只接受固定清单内的文件名，备份不能借模型条目写到目录之外。
      if (!senseVoiceFiles.any((file) => file.name == name)) {
        throw FormatException('备份包含未知的语音模型文件：$name');
      }
      await File('${target.path}/$name').writeAsBytes(entry.value, flush: true);
    }
    // 不写 .verified：下次 findInstalled 会按真实字节重新校验 sha256。
  }

  @override
  Future<int> installedSpeechBytes() async {
    if (!_speech.supported) return 0;
    return await _speech.findInstalled() == null
        ? 0
        : senseVoiceFiles.fold<int>(0, (sum, file) => sum + file.bytes);
  }

  Future<String?> _readText(String name) async {
    final file = File('${(await _directory()).path}/$name');
    return await file.exists() ? file.readAsString() : null;
  }

  Future<void> _writeText(String name, String value) async {
    final file = File('${(await _directory()).path}/$name');
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(value, flush: true);
    await temporary.rename(file.path);
  }
}

String _withoutPanePreference(String value) {
  final settings = _decodeMotionSettings(value);
  if (settings == null) return value;
  settings.remove('openSubpagesInPane');
  return jsonEncode(settings);
}

String _preservingLocalPanePreference(String? current, String incoming) {
  final currentSettings = current == null
      ? null
      : _decodeMotionSettings(current);
  final localPanePreference = currentSettings?['openSubpagesInPane'];
  final incomingSettings = _decodeMotionSettings(incoming);
  if (incomingSettings == null) return incoming;
  incomingSettings.remove('openSubpagesInPane');
  if (localPanePreference is bool) {
    incomingSettings['openSubpagesInPane'] = localPanePreference;
  }
  return jsonEncode(incomingSettings);
}

Map<String, dynamic>? _decodeMotionSettings(String value) {
  try {
    if (!value.trimLeft().startsWith('{')) {
      return {'preference': value};
    }
    final decoded = jsonDecode(value);
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}
