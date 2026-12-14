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
      ModelProtocol.messages => ProviderApi.anthropicMessages,
    };
ProviderProfile buildDevelopmentProviderProfile(
  ProviderConfig provider,
  List<ProviderModel> models,
) => ProviderProfile(
  route: developmentProviderRoute(provider.providerId),
  displayName: provider.displayName,
  api: developmentProviderApi(provider.protocol).wire,
  baseUrl: provider.baseAddress,
  apiKeyEnv: provider.requiresCredential
      ? developmentCredentialRef(provider)
      : null,
  models: [
    for (final model in models)
      ProviderModelSpec(
        id: model.modelId,
        name: model.displayName?.trim().isNotEmpty == true
            ? model.displayName!.trim()
            : null,
        contextWindow: model.contextWindowTokens,
        maxTokens: model.maxOutputTokens,
        input: model.supportsImages ? const ['text', 'image'] : const ['text'],
        extra: _reasoningEfforts(model),
      ),
  ],
);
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
