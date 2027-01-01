import 'dart:convert';

import 'assistant_overlay_appearance.dart';
import 'package:agent_core/agent_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../application/assistant/assistant_provider_catalog.dart';
import '../../application/assistant/assistant_settings.dart';
import '../../core/config/app_config.dart';
import '../../core/config/app_secure_storage.dart';

export '../../application/assistant/assistant_provider_catalog.dart';
export '../../application/assistant/assistant_settings.dart';

/// 模型目录、凭据与操作偏好只进设备安全存储。
///
/// 目录本身是一个带版本的 JSON 文档；API Key 按独立 `credentialRef` 保存，
/// 不进入目录、Drift、会话或日志。旧固定配置仅在目录缺失时作为迁移输入读取。
class SecureAssistantSettingsStore
    implements AssistantSettingsStore, AssistantPersonaHistoryStore {
  const SecureAssistantSettingsStore({
    FlutterSecureStorage storage = defaultAppSecureStorage,
  }) : _storage = storage;

  static const _apiKeyPrefix = AppStorageKeys.credentialPrefix;
  static const _catalogKey = AppStorageKeys.assistantCatalog;
  static const _catalogBackupKey = AppStorageKeys.assistantCatalogBackup;
  // 迁移输入；成功写入目录后不再读写。
  static const _legacyModelProfileKey = AppStorageKeys.legacyModelProfile;
  static const _legacyCustomProfileKey = AppStorageKeys.legacyCustomProfile;
  static const _permissionKey = AppStorageKeys.assistantPermissionMode;
  static const _speechKey = AppStorageKeys.assistantSpeechSettings;
  static const _callSettingsKey = AppStorageKeys.assistantCallSettings;
  static const _ttsSettingsKey = AppStorageKeys.assistantTtsSettings;
  static const _personaKey = AppStorageKeys.assistantPersona;
  static const _reasoningKey = AppStorageKeys.assistantReasoningEfforts;
  static const _recentSummariesKey = AppStorageKeys.assistantRecentSummaries;
  static const _planningStrategyKey = AppStorageKeys.assistantPlanningStrategy;
  static const _planningMessageModeKey =
      AppStorageKeys.assistantPlanningMessageMode;
  static const _planningAuthorizationKey =
      AppStorageKeys.assistantPlanningAuthorization;
  static const _executionPolicyKey = AppStorageKeys.assistantExecutionPolicy;
  final FlutterSecureStorage _storage;

  @override
  Future<AssistantSettings> load() async {
    try {
      return await _loadSettings();
    } on PlatformException catch (error) {
      // libsecret 取消解锁与从未配置是两种状态。保留原有配置，解锁后再重读。
      if (error.code == 'Libsecret error') {
        throw StateError('无法读取系统密钥环。请在桌面解锁默认密钥环，确认 Secret Service 可用后重试。');
      }
      rethrow;
    }
  }

  Future<AssistantSettings> _loadSettings() async {
    final catalogJson = await _storage.read(key: _catalogKey);
    ProviderCatalog? catalog;
    String? warning;

    if (catalogJson != null) {
      try {
        catalog = _decodeCatalog(catalogJson);
      } on Object {
        // 目录损坏不能拖垮助手初始化：先留备份，再用旧配置或默认值恢复。
        warning = '模型配置已损坏，已恢复为可用配置，请重新检查服务与凭据';
        try {
          await _storage.write(key: _catalogBackupKey, value: catalogJson);
        } on Object {
          // 备份失败不影响恢复流程。
        }
      }
    }

    catalog ??= await _migrateLegacy();

    final configured = <String>{};
    for (final ref in {
      for (final provider in catalog.providers) provider.credentialRef,
    }) {
      if (await resolveCredential(ref) != null) configured.add(ref);
    }

    final speechJson = await _storage.read(key: _speechKey);
    final speech = speechJson == null
        ? <String, dynamic>{}
        : jsonDecode(speechJson) as Map<String, dynamic>;
    final personaJson = await _storage.read(key: _personaKey);
    AssistantPersona persona = const AssistantPersona();
    if (personaJson != null) {
      try {
        final decoded = jsonDecode(personaJson);
        if (decoded is Map) {
          persona = AssistantPersona.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      } on Object {
        persona = const AssistantPersona();
      }
    }
    await syncAssistantOverlayPersona(persona);
    final configuredTts = <String>{};
    for (final ref in <String>[
      AppStorageKeys.ttsDeepSeekApiKeyRef,
      AppStorageKeys.ttsOpenAiApiKeyRef,
      AppStorageKeys.ttsCustomHeadersRef,
      for (final preset in assistantTtsPresets) preset.credentialRef,
    ]) {
      if (await resolveCredential(ref) != null) configuredTts.add(ref);
    }

    final permission = await _storage.read(key: _permissionKey);
    return AssistantSettings(
      catalog: catalog,
      configuredCredentials: configured,
      reasoningEfforts: await _readEfforts(),
      recentConversationSummaries:
          await _storage.read(key: _recentSummariesKey) == 'true',
      persona: persona,
      hasTranscriptionCredential:
          await resolveCredential(AppStorageKeys.transcriptionApiKeyRef) !=
          null,
      speech: AssistantSpeechSettings(
        useTranscription: speech['useTranscription'] == true,
        endpoint: speech['endpoint'] as String? ?? '',
        model: speech['model'] as String? ?? '',
      ),
      callSettings: _decodeCallSettings(
        await _storage.read(key: _callSettingsKey),
      ),
      ttsSettings: _decodeTtsSettings(
        await _storage.read(key: _ttsSettingsKey),
      ),
      configuredTtsCredentials: Set.unmodifiable(configuredTts),
      permissionMode: switch (permission) {
        // 首装没有配置时沿用当前完整权限策略；已保存的损坏值不得静默变成完整权限。
        null => AssistantPermissionMode.full,
        'standard' => AssistantPermissionMode.standard,
        'relaxed' => AssistantPermissionMode.relaxed,
        'full' => AssistantPermissionMode.full,
        _ => throw FormatException('助手权限配置无效，请重新选择权限模式'),
      },
      catalogWarning: warning,
      planningStrategy: _decodePlanningStrategy(
        await _storage.read(key: _planningStrategyKey),
      ),
      planningMessageMode: _decodePlanningMessageMode(
        await _storage.read(key: _planningMessageModeKey),
      ),
      planningAuthorization: _decodePlanningAuthorization(
        await _storage.read(key: _planningAuthorizationKey),
      ),
      executionPolicy: _decodeExecutionPolicy(
        await _storage.read(key: _executionPolicyKey),
      ),
    );
  }

  AssistantExecutionPolicy _decodeExecutionPolicy(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const AssistantExecutionPolicy();
    }
    try {
      return AssistantExecutionPolicy.fromJson(jsonDecode(raw));
    } on Object {
      return const AssistantExecutionPolicy();
    }
  }

  AssistantPlanningStrategy _decodePlanningStrategy(String? raw) {
    for (final value in AssistantPlanningStrategy.values) {
      if (value.name == raw) return value;
    }
    // 损坏或缺失的策略回到默认协作，不得意外提升为自主管理。
    return AssistantPlanningStrategy.collaborate;
  }

  PlanningMessageMode _decodePlanningMessageMode(String? raw) {
    for (final value in PlanningMessageMode.values) {
      if (value.name == raw) return value;
    }
    return PlanningMessageMode.queue;
  }

  AssistantPlanningAuthorization? _decodePlanningAuthorization(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return AssistantPlanningAuthorization.fromJson(jsonDecode(raw));
    } on Object {
      // 损坏的授权视为不存在，避免静默生效。
      return null;
    }
  }

  /// 只在目录缺失（或损坏）时读取旧固定配置；成功后写回目录并清理旧键。
  Future<ProviderCatalog> _migrateLegacy() async {
    ModelProfile? custom;
    final customJson = await _storage.read(key: _legacyCustomProfileKey);
    if (customJson != null) {
      try {
        custom = ModelProfile.fromJson(
          Map<String, Object?>.from(jsonDecode(customJson) as Map),
        );
      } on Object {
        custom = null;
      }
    }
    final legacyProfileId = await _storage.read(key: _legacyModelProfileKey);
    final catalog = ProviderCatalog.migrateFromLegacy(
      legacyProfileId: legacyProfileId,
      legacyCustomProfile: custom,
    );
    try {
      await saveCatalog(catalog);
      // 目录成为唯一运行来源后再移除旧键，避免迁移失败时丢失用户配置。
      await _storage.delete(key: _legacyModelProfileKey);
      await _storage.delete(key: _legacyCustomProfileKey);
    } on Object {
      // 写入失败时保留旧键，下次启动可以重试；本次仍以内存目录运行。
    }
    return catalog;
  }

  @override
  Future<String?> resolveCredential(String credentialKey) async {
    if (!isAssistantCredentialRef(credentialKey)) return null;
    final value = await _storage.read(key: '$_apiKeyPrefix$credentialKey');
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> saveCredential(String credentialKey, String value) async {
    if (!isAssistantCredentialRef(credentialKey)) {
      throw ArgumentError('未知凭据标识：$credentialKey');
    }
    final key = '$_apiKeyPrefix$credentialKey';
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: trimmed);
    }
  }

  @override
  Future<void> saveCatalog(ProviderCatalog catalog) async {
    // 整份目录一次写入，不产生服务已建、模型未写的半状态。
    await _storage.write(key: _catalogKey, value: jsonEncode(catalog.toJson()));
  }

  @override
  Future<ProviderCatalog?> readCatalog() async {
    final json = await _storage.read(key: _catalogKey);
    return json == null ? null : _decodeCatalog(json);
  }

  ProviderCatalog _decodeCatalog(String json) => ProviderCatalog.fromJson(
    Map<String, Object?>.from(jsonDecode(json) as Map),
  );

  @override
  Future<void> savePermissionMode(AssistantPermissionMode mode) async {
    await _storage.write(key: _permissionKey, value: mode.name);
  }

  @override
  Future<void> saveRecentConversationSummaries(bool enabled) =>
      _storage.write(key: _recentSummariesKey, value: enabled.toString());

  @override
  Future<void> saveSpeechSettings(AssistantSpeechSettings settings) async {
    settings.validate();
    await _storage.write(
      key: _speechKey,
      value: jsonEncode({
        'useTranscription': settings.useTranscription,
        'endpoint': settings.endpoint,
        'model': settings.model,
      }),
    );
  }

  AssistantCallSettings _decodeCallSettings(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AssistantCallSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AssistantCallSettings();
      return AssistantCallSettings(
        pause:
            AssistantCallPause.values.asNameMap()[decoded['pause']] ??
            AssistantCallPause.normal,
        bargeIn: decoded['bargeIn'] is bool ? decoded['bargeIn'] as bool : true,
        spoken: decoded['spoken'] is bool ? decoded['spoken'] as bool : true,
        speaker: decoded['speaker'] is bool ? decoded['speaker'] as bool : true,
        speechRate:
            AssistantCallSpeechRate.values.asNameMap()[decoded['speechRate']] ??
            AssistantCallSpeechRate.normal,
      );
    } on Object {
      return const AssistantCallSettings();
    }
  }

  @override
  Future<void> saveCallSettings(AssistantCallSettings settings) =>
      _storage.write(
        key: _callSettingsKey,
        value: jsonEncode({
          'pause': settings.pause.name,
          'bargeIn': settings.bargeIn,
          'spoken': settings.spoken,
          'speaker': settings.speaker,
          'speechRate': settings.speechRate.name,
        }),
      );

  AssistantTtsSettings _decodeTtsSettings(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AssistantTtsSettings();
    try {
      return AssistantTtsSettings.fromJson(jsonDecode(raw));
    } on Object {
      return const AssistantTtsSettings();
    }
  }

  @override
  Future<void> saveTtsSettings(AssistantTtsSettings settings) async {
    settings.validate();
    await _storage.write(
      key: _ttsSettingsKey,
      value: jsonEncode(settings.toJson()),
    );
  }

  static const int maxPersonaHistory = 30;

  @override
  Future<List<AssistantPersonaRevision>> readPersonaHistory() async {
    final raw = await _storage.read(key: _personaKey);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final history = decoded['history'];
      if (history is! List) return const [];
      final revisions = <AssistantPersonaRevision>[];
      for (var index = history.length - 1; index >= 0; index--) {
        final row = history[index];
        if (row is! Map) continue;
        try {
          final archivedRaw = row['archivedAt'];
          final personaRaw = row['persona'];
          if (archivedRaw is! String || personaRaw is! Map) continue;
          final archivedAt = DateTime.parse(archivedRaw).toLocal();
          final id = row['id'] is String && (row['id'] as String).isNotEmpty
              ? row['id'] as String
              : 'rev-${archivedAt.toUtc().millisecondsSinceEpoch}-$index';
          final source =
              row['source'] is String && (row['source'] as String).isNotEmpty
              ? row['source'] as String
              : 'user';
          revisions.add((
            id: id,
            source: source,
            archivedAt: archivedAt,
            persona: AssistantPersona.fromJson(
              Map<String, Object?>.from(personaRaw),
            ),
          ));
        } on Object {
          // 跳过单条损坏历史，避免整段历史无法读取。
        }
      }
      return revisions;
    } on Object {
      return const [];
    }
  }

  @override
  Future<void> savePersona(
    AssistantPersona persona, {
    String source = 'user',
  }) async {
    persona.validate();
    final raw = await _storage.read(key: _personaKey);
    Map<String, Object?> document = const {};
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          document = Map<String, Object?>.from(decoded);
        }
      } on Object {
        document = const {};
      }
    }
    final before = AssistantPersona.fromJson(document).toJson()
      ..remove('customAvatarBase64')
      ..remove('avatar');
    final after = persona.toJson()
      ..remove('customAvatarBase64')
      ..remove('avatar');
    final priorHistory = document['history'] is List
        ? List<Object?>.from(document['history'] as List)
        : <Object?>[];
    if (jsonEncode(before) != jsonEncode(after)) {
      final now = DateTime.now().toUtc();
      priorHistory.add({
        'id': 'rev-${now.microsecondsSinceEpoch}',
        'source': source,
        'archivedAt': now.toIso8601String(),
        'persona': before,
      });
    }
    final trimmed = priorHistory.length > maxPersonaHistory
        ? priorHistory.sublist(priorHistory.length - maxPersonaHistory)
        : priorHistory;
    await _storage.write(
      key: _personaKey,
      value: jsonEncode({...persona.toJson(), 'history': trimmed}),
    );
    await syncAssistantOverlayPersona(persona);
  }

  Future<Map<String, ReasoningEffort>> _readEfforts() async {
    final raw = await _storage.read(key: _reasoningKey);
    if (raw == null) return {};
    final values = jsonDecode(raw) as Map<String, dynamic>;
    final efforts = ReasoningEffort.values.asNameMap();
    return {
      for (final entry in values.entries) entry.key: ?efforts[entry.value],
    };
  }

  @override
  Future<void> savePlanningStrategy(AssistantPlanningStrategy strategy) =>
      _storage.write(key: _planningStrategyKey, value: strategy.name);

  @override
  Future<void> savePlanningMessageMode(PlanningMessageMode mode) =>
      _storage.write(key: _planningMessageModeKey, value: mode.name);

  @override
  Future<void> savePlanningAuthorization(
    AssistantPlanningAuthorization? authorization,
  ) async {
    if (authorization == null) {
      await _storage.delete(key: _planningAuthorizationKey);
      return;
    }
    authorization.validate();
    await _storage.write(
      key: _planningAuthorizationKey,
      value: jsonEncode(authorization.toJson()),
    );
  }

  @override
  Future<void> saveExecutionPolicy(AssistantExecutionPolicy policy) async {
    policy.validate();
    await _storage.write(
      key: _executionPolicyKey,
      value: jsonEncode(policy.toJson()),
    );
  }

  @override
  Future<void> saveReasoningEffort(
    String profileId,
    ReasoningEffort effort,
  ) async {
    final saved = await _readEfforts();
    saved[profileId] = effort;
    await _storage.write(
      key: _reasoningKey,
      value: jsonEncode(saved.map((id, value) => MapEntry(id, value.name))),
    );
  }
}
