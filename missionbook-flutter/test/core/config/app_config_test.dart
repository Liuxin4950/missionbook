import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart';
import 'package:mission_book/application/settings/app_settings_index.dart';
import 'package:mission_book/core/config/app_config.dart';

void main() {
  test('AppRuntimeConfig 安全端点校验要求公网 HTTPS 并允许回环 HTTP', () {
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('https://api.example.com/v1'),
      ),
      isTrue,
    );
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('http://127.0.0.1:8000/v1'),
      ),
      isTrue,
    );
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('http://localhost:8000/v1'),
        allowLoopbackHttp: false,
      ),
      isFalse,
    );
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('http://api.example.com/v1'),
      ),
      isFalse,
    );
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('https://user:pass@api.example.com/v1'),
      ),
      isFalse,
    );
    expect(
      AppRuntimeConfig.isSecureEndpointUri(
        Uri.parse('https://api.example.com/v1?token=1'),
      ),
      isFalse,
    );
  });

  test('AppStorageKeys 严格隔离 TTS 凭据，禁止进入备份或模型配置同步', () {
    final presetRef = AppStorageKeys.ttsPresetApiKeyRef('xiaomi-mimo');
    expect(presetRef, 'MISSIONBOOK_TTS_PRESET_XIAOMI_MIMO_API_KEY');
    expect(isAssistantCredentialRef(presetRef), isTrue);
    expect(isAssistantCredentialRef(AppStorageKeys.ttsDeepSeekApiKeyRef), isTrue);
    expect(AppStorageKeys.isNonModelCredentialRef(presetRef), isTrue);
    expect(
      AppStorageKeys.isNonModelCredentialRef(
        AppStorageKeys.ttsDeepSeekApiKeyRef,
      ),
      isTrue,
    );
    expect(
      AppStorageKeys.isBackupableAssistantSettingKey(
        '${AppStorageKeys.credentialPrefix}$presetRef',
      ),
      isFalse,
    );
    expect(
      AppStorageKeys.isBackupableAssistantSettingKey(
        AppStorageKeys.assistantTtsSettings,
      ),
      isTrue,
    );
  });

  test('统一设置搜索支持全角半角归一化、中英文关键词与能力过滤', () {
    final ttsHits = searchAppSettings(
      'ＴＴＳ',
      hasAssistant: true,
      hasCloud: true,
      hasDataManagement: true,
      isAndroid: true,
    );
    expect(ttsHits, isNotEmpty);
    expect(ttsHits.first.entry.id, AppSettingEntryId.assistantVoiceOutput);

    final syncHits = searchAppSettings(
      '细分同步',
      hasAssistant: true,
      hasCloud: true,
      hasDataManagement: true,
      isAndroid: false,
    );
    expect(syncHits, isNotEmpty);
    expect(syncHits.first.entry.id, AppSettingEntryId.cloudSync);

    final hiddenCloud = searchAppSettings(
      '云端同步',
      hasAssistant: true,
      hasCloud: false,
      hasDataManagement: false,
      isAndroid: false,
    );
    expect(
      hiddenCloud.any((hit) => hit.entry.id == AppSettingEntryId.cloudSync),
      isFalse,
    );
  });
}
