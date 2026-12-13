import 'dart:convert';
import 'dart:typed_data';

import 'package:mission_book/application/assistant/assistant_provider_catalog.dart';
import 'package:mission_book/application/backup/backup_models.dart';
import 'package:mission_book/application/backup/backup_service.dart';
import 'package:mission_book/data/backup/backup_manifest.dart';
import 'package:mission_book/data/backup/local_resources_base.dart';

/// 用内存映射代替安全存储与偏好文件，核对导出勾选与恢复写回。
class FakeLocalResources implements LocalResourceStore {
  Map<String, String> settings = {
    'assistant_credential_DEEPSEEK_API_KEY': 'sk-测试密钥',
    'assistant_permission_mode': 'full',
  };
  String? profile = '{"name":"本机资料"}';
  Uint8List? model = Uint8List.fromList([7, 7, 7]);
  Set<BackupResource>? requested;
  Map<String, Uint8List>? applied;
  Set<BackupSection>? appliedSections;

  @override
  Future<Map<String, Uint8List>> collect(
    Set<BackupResource> resources, {
    DevelopmentScope? development,
  }) async {
    requested = resources;
    final sections = <String, Object?>{};
    if (resources.contains(BackupResource.assistantSettings)) {
      // 与真实实现一致：凭据不进入备份。
      sections['assistantSettings'] = {
        for (final entry in settings.entries)
          if (!isAssistantCredentialStorageKey(entry.key))
            entry.key: entry.value,
      };
    }
    if (resources.contains(BackupResource.localPreferences)) {
      sections['localProfile'] = profile;
    }
    final files = <String, Uint8List>{};
    if (sections.isNotEmpty) {
      files[localResourcesEntry] = Uint8List.fromList(
        utf8.encode(jsonEncode(sections)),
      );
    }
    if (resources.contains(BackupResource.speechModel) && model != null) {
      files['${speechEntryPrefix}model.int8.onnx'] = model!;
    }
    return files;
  }

  @override
  Future<void> apply(
    Map<String, Uint8List> files, [
    Set<BackupSection>? sections,
  ]) async {
    applied = files;
    appliedSections = sections;
  }

  @override
  Future<int> installedSpeechBytes() async => model?.length ?? 0;
}