import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/backup/backup_models.dart';
import '../../application/backup/backup_service.dart';
import '../../core/config/app_config.dart';
import '../../core/config/app_secure_storage.dart';
import '../speech/speech_model_store.dart';
import 'backup_manifest.dart';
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
       _storage = storage ?? defaultAppSecureStorage,
       _speech = speech ?? createSpeechModelStore();

  final Future<Directory> Function() _directory;
  final FlutterSecureStorage _storage;
  final SpeechModelStore _speech;

  static const _preferenceFiles = {
    'localProfile': AppStorageKeys.localProfileFile,
    'motion': AppStorageKeys.motionFile,
    'reminders': AppStorageKeys.remindersFile,
  };

  @override
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  }) async {
    final files = <String, Uint8List>{};
    final sections = await collectSecureStorageSections(
      _storage,
      resources,
      development: development,
    );
    if (resources.contains(BackupResource.localPreferences)) {
      for (final entry in _preferenceFiles.entries) {
        final value = await _readText(entry.value);
        if (value == null) continue;
        sections[entry.key] = entry.key == 'motion'
            ? _withoutPanePreference(value)
            : value;
      }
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
      await applySecureStorageSections(_storage, decoded, sections);
      if (sections == null ||
          sections.contains(BackupSection.localPreferences)) {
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
      }
    }
    if (sections != null && !sections.contains(BackupSection.speechModel)) {
      return;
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
