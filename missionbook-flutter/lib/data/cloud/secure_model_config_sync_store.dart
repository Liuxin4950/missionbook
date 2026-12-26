import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/assistant/assistant_provider_catalog.dart';
import '../../application/cloud/model_config_sync_service.dart';
import '../assistant/assistant_settings_store.dart'
    show SecureAssistantSettingsStore;

/// 不将凭据写入 SQLite、备份快照、普通文件或日志。
class SecureModelConfigSyncStore implements ModelConfigLocalStore {
  SecureModelConfigSyncStore({
    SecureAssistantSettingsStore? settings,
    FlutterSecureStorage? storage,
  }) : _settings = settings ?? const SecureAssistantSettingsStore(),
       _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(encryptedSharedPreferences: true),
           );

  final SecureAssistantSettingsStore _settings;
  final FlutterSecureStorage _storage;
  static const _nonModelRefs = {
    'MISSIONBOOK_TRANSCRIPTION_API_KEY',
    'MISSIONBOOK_TAVILY_API_KEY',
  };

  @override
  Future<Map<String, Object?>> capture() async {
    // 缺少目录也可能是旧版配置，先执行既有迁移再判断是否为新设备。
    final catalog =
        await _settings.readCatalog() ?? (await _settings.load()).catalog;
    final refs = {
      for (final provider in catalog.providers) provider.credentialRef,
    }.toList()..sort();
    if (refs.any(_nonModelRefs.contains)) {
      throw StateError('模型服务不能复用语音或搜索的独立凭据');
    }
    final credentials = <String, String>{};
    for (final ref in refs) {
      final key = await _settings.resolveCredential(ref);
      if (key != null) credentials[ref] = key;
    }
    return {'catalog': catalog.toJson(), 'credentials': credentials};
  }

  @override
  bool isFresh(Map<String, Object?> payload) =>
      modelConfigDigest(payload) ==
      modelConfigDigest({
        'catalog': ProviderCatalog.defaults().toJson(),
        'credentials': <String, String>{},
      });

  @override
  Future<void> apply(
    Map<String, Object?> payload,
    String expectedDigest,
  ) async {
    final rawCatalog = payload['catalog'];
    final rawCredentials = payload['credentials'];
    if (payload.length != 2 || rawCatalog is! Map || rawCredentials is! Map) {
      throw const FormatException('模型配置结构无效');
    }
    final catalog = ProviderCatalog.fromJson(
      Map<String, Object?>.from(rawCatalog),
    );
    final refs = {
      for (final provider in catalog.providers) provider.credentialRef,
    };
    if (refs.any(_nonModelRefs.contains)) {
      throw const FormatException('模型服务引用了其他用途的凭据');
    }
    final credentials = <String, String>{};
    for (final entry in rawCredentials.entries) {
      if (entry.key is! String ||
          !refs.contains(entry.key) ||
          entry.value is! String ||
          (entry.value as String).trim().isEmpty ||
          (entry.value as String).length > 65536) {
        throw const FormatException('模型凭据结构无效');
      }
      credentials[entry.key as String] = entry.value as String;
    }
    if (modelConfigDigest(await capture()) != expectedDigest) {
      throw StateError('模型配置已变化，请重新同步');
    }
    final previous = <String, String?>{};
    for (final ref in refs) {
      previous[ref] = await _settings.resolveCredential(ref);
    }
    var catalogAttempted = false;
    try {
      for (final ref in refs) {
        await _settings.saveCredential(ref, credentials[ref] ?? '');
      }
      catalogAttempted = true;
      await _settings.saveCatalog(catalog);
    } catch (_) {
      if (catalogAttempted) {
        final ProviderCatalog? stored;
        try {
          stored = await _settings.readCatalog();
        } catch (_) {
          // 提交结果不明时不删除可能已生效的凭据。
          throw StateError('无法核实模型配置保存结果，请重新打开设置检查');
        }
        if (stored != null &&
            jsonEncode(stored.toJson()) == jsonEncode(catalog.toJson())) {
          return;
        }
      }
      // 未提交目录时尽力恢复所有被改写的旧凭据。
      for (final entry in previous.entries) {
        try {
          await _settings.saveCredential(entry.key, entry.value ?? '');
        } catch (_) {
          // 调用方给出失败提示，不把凭据或异常内容写入日志。
        }
      }
      rethrow;
    }
  }

  String _key(String binding) => 'cloud_model_config_baseline_$binding';

  @override
  Future<String?> readBaseline(String binding) =>
      _storage.read(key: _key(binding));

  @override
  Future<void> writeBaseline(String binding, String? digest) => digest == null
      ? _storage.delete(key: _key(binding))
      : _storage.write(key: _key(binding), value: digest);
}
