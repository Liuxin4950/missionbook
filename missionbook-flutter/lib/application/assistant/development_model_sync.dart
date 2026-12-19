import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart';
import 'assistant_provider_catalog.dart'
    show ProviderCatalog, ProviderConfig, ProviderModel;

String developmentProviderRoute(String providerId) {
  final normalized = providerId
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return 'mb-${normalized.isEmpty ? 'provider' : normalized}';
}

String developmentCredentialRef(ProviderConfig provider) =>
    deriveProviderKeyRef(developmentProviderRoute(provider.providerId));

ProviderApi developmentProviderApi(ModelProtocol protocol) =>
    switch (protocol) {
      ModelProtocol.chatCompletions => ProviderApi.openaiCompletions,
      ModelProtocol.responses => ProviderApi.openaiResponses,
      ModelProtocol.messages => ProviderApi.anthropicMessages,
    };

/// 归一化到 DSH `llm-pi-ai` 期望的 `baseURL`。
///
/// - Anthropic Messages：SDK 会自行拼接 `/v1/messages`，因此去除尾部 endpoint 与一层 `/v1`。
/// - OpenAI Chat Completions / Responses：去除尾部 endpoint，空路径补齐 `/v1`。
String developmentProviderBaseUrl(String baseAddress, ModelProtocol protocol) {
  final trimmed = baseAddress.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
    return trimmed;
  }
  var path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  path = path.replaceFirst(
    RegExp(r'/(chat/completions|responses|messages|models)$'),
    '',
  );
  if (protocol == ModelProtocol.messages) {
    if (path == '/v1') {
      path = '';
    } else if (path.endsWith('/v1')) {
      path = path.substring(0, path.length - 3);
    }
  } else if (path.isEmpty) {
    path = '/v1';
  }
  return uri.replace(path: path).toString().replaceFirst(RegExp(r'/+$'), '');
}

ProviderProfile buildDevelopmentProviderProfile(
  ProviderConfig provider,
  List<ProviderModel> models,
) {
  final seenIds = <String>{};
  final uniqueModels = <ProviderModel>[];
  for (final model in models) {
    if (model.archived) continue;
    final id = model.modelId.trim();
    if (id.isEmpty || !seenIds.add(id)) continue;
    uniqueModels.add(model);
  }
  return ProviderProfile(
    route: developmentProviderRoute(provider.providerId),
    displayName: provider.displayName,
    api: developmentProviderApi(provider.protocol).wire,
    baseUrl: developmentProviderBaseUrl(
      provider.baseAddress,
      provider.protocol,
    ),
    apiKeyEnv: provider.requiresCredential
        ? developmentCredentialRef(provider)
        : null,
    defaultInput: const ['text'],
    models: [
      for (final model in uniqueModels)
        ProviderModelSpec(
          id: model.modelId.trim(),
          name: model.displayName?.trim().isNotEmpty == true
              ? model.displayName!.trim()
              : null,
          contextWindow: model.contextWindowTokens,
          maxTokens: model.maxOutputTokens,
          input: model.inputModalities,
          extra: {
            ..._reasoningEfforts(model),
            if (_modelCompat(provider, model) case final compat
                when compat.isNotEmpty)
              'compat': compat,
          },
        ),
    ],
  );
}

Map<String, Object?> _reasoningEfforts(ProviderModel model) {
  final levels = model.offeredEfforts;
  if (levels.isEmpty) return const {'reasoningEfforts': false};
  return {
    'reasoningEfforts': {
      for (final level in levels)
        level.name: model.reasoningEfforts == null && level.name != 'off'
            ? level.name
            : model.reasoningEfforts?[level],
    },
  };
}

/// 严格遵循 DSH `llm-pi-ai` 的 `COMPAT_GATES`，避免写出不被协议接受的字段。
Map<String, Object?> _modelCompat(
  ProviderConfig provider,
  ProviderModel model,
) => switch (provider.protocol) {
  ModelProtocol.chatCompletions => {
    if (model.outputLimitField == OutputLimitField.maxCompletionTokens)
      'maxTokensField': 'max_completion_tokens',
    if (provider.modelProvider == 'deepseek') ...{
      'thinkingFormat': 'deepseek',
      'requiresReasoningContentOnAssistantMessages': true,
    },
  },
  ModelProtocol.messages => {
    if (provider.modelProvider == 'deepseek') 'forceAdaptiveThinking': true,
  },
  ModelProtocol.responses => const {},
};

/// 比较两个 `ProviderProfile` 的有效配置，忽略 Map 键顺序差异。
bool developmentProviderProfilesEqual(
  ProviderProfile existing,
  ProviderProfile next,
) {
  if (existing.displayName != next.displayName ||
      existing.api != next.api ||
      existing.baseUrl != next.baseUrl ||
      existing.apiKeyEnv != next.apiKeyEnv) {
    return false;
  }
  final existingDefaultInput = existing.defaultInput ?? const ['text'];
  final nextDefaultInput = next.defaultInput ?? const ['text'];
  if (!_deepJsonEqual(existingDefaultInput, nextDefaultInput)) {
    return false;
  }
  if (existing.models.length != next.models.length) {
    return false;
  }
  for (var i = 0; i < existing.models.length; i++) {
    if (!_modelSpecEqual(existing.models[i], next.models[i])) {
      return false;
    }
  }
  return true;
}

bool _modelSpecEqual(ProviderModelSpec a, ProviderModelSpec b) =>
    a.id == b.id &&
    a.name == b.name &&
    a.contextWindow == b.contextWindow &&
    a.maxTokens == b.maxTokens &&
    _deepJsonEqual(a.input ?? const <String>[], b.input ?? const <String>[]) &&
    _deepJsonEqual(a.extra['reasoningEfforts'], b.extra['reasoningEfforts']) &&
    _deepJsonEqual(a.extra['compat'], b.extra['compat']);

bool _deepJsonEqual(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepJsonEqual(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepJsonEqual(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

ModelInfo? findDevelopmentModel(ModelCatalog catalog, ProviderModel model) {
  final route = developmentProviderRoute(model.providerId);
  for (final group in catalog.groups) {
    if (group.id == route) {
      return group.models.where((info) => info.id == model.modelId).firstOrNull;
    }
  }
  return null;
}

ProviderModel? missionBookModelForSelection(
  ProviderCatalog config,
  ModelSelection? selection,
) {
  if (selection == null) return null;
  for (final (:model, :provider) in config.choices) {
    if (model.modelId == selection.model &&
        developmentProviderRoute(provider.providerId) == selection.provider) {
      return model;
    }
  }
  return null;
}
