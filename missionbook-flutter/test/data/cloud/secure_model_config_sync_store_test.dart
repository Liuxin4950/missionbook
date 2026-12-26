import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart';
import 'package:mission_book/application/cloud/model_config_sync_service.dart';
import 'package:mission_book/data/assistant/assistant_settings_store.dart';
import 'package:mission_book/data/cloud/secure_model_config_sync_store.dart';

class FailingSettingsStore extends SecureAssistantSettingsStore {
  bool failNextCustomCredential = false;

  @override
  Future<void> saveCredential(String credentialKey, String value) async {
    if (credentialKey == 'MISSIONBOOK_CUSTOM_API_KEY' &&
        failNextCustomCredential) {
      failNextCustomCredential = false;
      throw StateError('simulated secure storage failure');
    }
    await super.saveCredential(credentialKey, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final forbidden in [
    'MISSIONBOOK_TRANSCRIPTION_API_KEY',
    'MISSIONBOOK_TAVILY_API_KEY',
  ]) {
    test('伪造模型目录引用 $forbidden 时不修改任何安全存储', () async {
      const settings = SecureAssistantSettingsStore();
      const storage = FlutterSecureStorage();
      final catalog = ProviderCatalog.defaults();
      await settings.saveCatalog(catalog);
      await settings.saveCredential(forbidden, 'private-original-value');
      await settings.saveCredential('DEEPSEEK_API_KEY', 'model-original-value');
      final store = SecureModelConfigSyncStore(
        settings: settings,
        storage: storage,
      );
      final before = await storage.readAll();
      final current = await store.capture();
      final forgedCatalog = catalog.copyWith(
        providers: [
          catalog.providers.first.copyWith(credentialRef: forbidden),
          ...catalog.providers.skip(1),
        ],
      );
      await expectLater(
        store.apply({
          'catalog': forgedCatalog.toJson(),
          'credentials': {forbidden: 'forged-value'},
        }, modelConfigDigest(current)),
        throwsFormatException,
      );
      expect(await storage.readAll(), before);
      expect(
        await settings.resolveCredential(forbidden),
        'private-original-value',
      );
    });
  }

  test('旧版模型迁移后不被当作空设备', () async {
    final profile = ModelProfile(
      id: 'custom',
      provider: 'custom',
      model: 'legacy-model',
      endpoint: Uri.parse('https://legacy.invalid/v1/chat/completions'),
      protocol: ModelProtocol.chatCompletions,
      credentialKey: 'MISSIONBOOK_CUSTOM_API_KEY',
      supportsImages: false,
    );
    FlutterSecureStorage.setMockInitialValues({
      'assistant_model_profile': 'custom',
      'assistant_custom_profile': jsonEncode(profile.toJson()),
      'assistant_credential_MISSIONBOOK_CUSTOM_API_KEY': 'legacy-secret',
    });
    final store = SecureModelConfigSyncStore();
    final captured = await store.capture();
    expect(store.isFresh(captured), isFalse);
    final catalog = ProviderCatalog.fromJson(
      Map<String, Object?>.from(captured['catalog'] as Map),
    );
    expect(catalog.selection.defaultProfileId, 'custom');
    expect(catalog.modelOfProfile('custom')?.modelId, 'legacy-model');
    expect(
      (captured['credentials'] as Map)['MISSIONBOOK_CUSTOM_API_KEY'],
      'legacy-secret',
    );
  });

  test('写入凭据失败后恢复此前凭据与目录', () async {
    final settings = FailingSettingsStore();
    final catalog = ProviderCatalog.defaults();
    await settings.saveCatalog(catalog);
    await settings.saveCredential('DEEPSEEK_API_KEY', 'original-model-key');
    await settings.saveCredential(
      'MISSIONBOOK_CUSTOM_API_KEY',
      'original-custom-key',
    );
    final store = SecureModelConfigSyncStore(settings: settings);
    final current = await store.capture();
    final remote = catalog.copyWith(
      providers: [
        ...catalog.providers,
        ProviderConfig(
          providerId: 'custom',
          displayName: 'Custom',
          baseAddress: 'https://example.com',
          protocol: ModelProtocol.chatCompletions,
          credentialRef: 'MISSIONBOOK_CUSTOM_API_KEY',
        ),
      ],
    );
    settings.failNextCustomCredential = true;
    await expectLater(
      store.apply({
        'catalog': remote.toJson(),
        'credentials': {
          'DEEPSEEK_API_KEY': 'changed-model-key',
          'MISSIONBOOK_CUSTOM_API_KEY': 'changed-custom-key',
        },
      }, modelConfigDigest(current)),
      throwsStateError,
    );
    expect(
      await settings.resolveCredential('DEEPSEEK_API_KEY'),
      'original-model-key',
    );
    expect(
      await settings.resolveCredential('MISSIONBOOK_CUSTOM_API_KEY'),
      'original-custom-key',
    );
    expect((await settings.readCatalog())!.toJson(), catalog.toJson());
  });
}
