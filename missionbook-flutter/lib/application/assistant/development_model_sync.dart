import 'dart:convert';
import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart';
import 'assistant_provider_catalog.dart'
    show ProviderCatalog, ProviderConfig, ProviderModel;

class DevelopmentModelConfig {
  DevelopmentModelConfig({
    required List<ProviderConfig> providers,
    required List<ProviderModel> models,
    this.selectedProfileId,
  }) : providers = List.unmodifiable(providers),
       models = List.unmodifiable(models),
       _providersById = {
         for (final provider in providers) provider.providerId: provider,
       };
  factory DevelopmentModelConfig.fromCatalog(ProviderCatalog catalog) {
    final models = catalog.selectableModels;
    final defaultId = catalog.selection.defaultProfileId;
    return DevelopmentModelConfig(
      providers: catalog.providers.where((p) => !p.archived).toList(),
      models: models,
      selectedProfileId: catalog.isSelectable(defaultId)
          ? defaultId
          : models.firstOrNull?.profileId,
    );
  }
  final List<ProviderConfig> providers;
  final List<ProviderModel> models;
  final String? selectedProfileId;
  final Map<String, ProviderConfig> _providersById;
  bool get isEmpty => models.isEmpty;
  ProviderConfig? providerOf(ProviderModel? model) =>
      model == null ? null : _providersById[model.providerId];
  ProviderModel? modelOfProfile(String? profileId) => profileId == null
      ? null
      : models.where((model) => model.profileId == profileId).firstOrNull;
  String get fingerprint => jsonEncode({
    'selected': selectedProfileId,
    'providers': [for (final provider in providers) provider.toJson()],
    'models': [for (final model in models) model.toJson()],
  });
}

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
  DevelopmentModelConfig config,
  ModelSelection? selection,
) => selection == null
    ? null
    : config.models
          .where(
            (model) =>
                developmentProviderRoute(
                      config.providerOf(model)?.providerId ?? '',
                    ) ==
                    selection.provider &&
                model.modelId == selection.model,
          )
          .firstOrNull;
String? developmentReasoningEffort(ModelInfo model, String? preferred) {
  final effort = preferred?.trim();
  if (effort == null || effort.isEmpty) return null;
  return model.efforts.any((offered) => offered.id == effort) ? effort : null;
}
