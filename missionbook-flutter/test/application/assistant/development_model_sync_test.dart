import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' hide ReasoningEffort;
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    show ProviderConfig, ProviderModel;
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    as catalog_only show ProviderCatalog, ModelSelection;
import 'package:mission_book/application/assistant/development_model_sync.dart';

void main() {
  ProviderConfig provider({
    String id = 'deepseek-api',
    ModelProtocol protocol = ModelProtocol.chatCompletions,
    bool requiresCredential = true,
  }) => ProviderConfig(
    providerId: id,
    displayName: 'DeepSeek $id',
    baseAddress: 'https://api.deepseek.com/v1',
    protocol: protocol,
    credentialRef: 'MISSIONBOOK_PROVIDER_DEEPSEEK_API',
    requiresCredential: requiresCredential,
  );

  ProviderModel model({
    String profileId = 'deepseek-chat',
    String modelId = 'deepseek-chat',
    Map<ReasoningEffort, String?>? efforts,
  }) => ProviderModel(
    profileId: profileId,
    providerId: 'deepseek-api',
    modelId: modelId,
    displayName: 'DeepSeek Chat',
    contextWindowTokens: 64000,
    maxOutputTokens: 8192,
    supportsImages: true,
    reasoningEfforts: efforts,
    reasoningEffort: efforts?.keys.contains(ReasoningEffort.off) == true
        ? ReasoningEffort.off
        : efforts?.keys.first ?? ReasoningEffort.off,
  );

  test('服务路由与凭据引用只使用稳定安全字符', () {
    expect(
      developmentProviderRoute('custom.My:Gateway_A'),
      'mb-custom-my-gateway-a',
    );
    final config = provider(id: 'custom.My:Gateway_A');
    expect(developmentCredentialRef(config), 'MB_CUSTOM_MY_GATEWAY_A_API_KEY');
  });

  test('模型配置映射到 DSH 服务、协议与模型字段', () {
    final config = provider();
    final profile = buildDevelopmentProviderProfile(config, [
      model(
        efforts: const {
          ReasoningEffort.off: null,
          ReasoningEffort.max: 'xhigh',
        },
      ),
    ]);
    expect(profile.route, 'mb-deepseek-api');
    expect(profile.api, 'openai-completions');
    expect(profile.baseUrl, 'https://api.deepseek.com/v1');
    expect(profile.apiKeyEnv, 'MB_DEEPSEEK_API_API_KEY');
    expect(profile.models.single.id, 'deepseek-chat');
    expect(profile.models.single.contextWindow, 64000);
    expect(profile.models.single.maxTokens, 8192);
    expect(profile.models.single.input, ['text', 'image']);
    expect(profile.models.single.extra['reasoningEfforts'], {
      'off': null,
      'max': 'xhigh',
    });
  });

  test('Messages 协议映射到 Anthropic，无 Key 服务不写凭据引用', () {
    final profile = buildDevelopmentProviderProfile(
      provider(protocol: ModelProtocol.messages, requiresCredential: false),
      [model()],
    );
    expect(profile.api, 'anthropic-messages');
    expect(profile.apiKeyEnv, isNull);
  });

  test('DSH 目录反查同一服务与模型，并只传已声明档位', () {
    final config = provider();
    final localModel = model(
      efforts: const {
        ReasoningEffort.off: null,
        ReasoningEffort.max: 'xhigh',
      },
    );
    final selection = const ModelSelection(
      provider: 'mb-deepseek-api',
      model: 'deepseek-chat',
    );
    final modelConfig = catalog_only.ProviderCatalog(
      providers: [config],
      models: [localModel],
      selection: const catalog_only.ModelSelection(
        defaultProfileId: 'deepseek-chat',
      ),
    );
    expect(
      missionBookModelForSelection(modelConfig, selection)?.profileId,
      localModel.profileId,
    );
    final catalog = ModelCatalog.fromJson({
      'groups': [
        {
          'id': 'mb-deepseek-api',
          'name': 'DeepSeek',
          'models': [
            {
              'id': 'deepseek-chat',
              'name': 'DeepSeek Chat',
              'reasoning': {
                'efforts': [
                  {'id': 'off', 'name': 'Off'},
                  {'id': 'high', 'name': 'High'},
                ],
              },
            },
          ],
        },
      ],
    });
    final info = findDevelopmentModel(catalog, localModel);
    expect(info, isNotNull);
    expect(info!.efforts.map((option) => option.id), ['off', 'high']);
    // 本地声明了 max，但目录未提供，交集只能保留双方都有的档位。
    expect(
      [
        for (final effort in localModel.offeredEfforts)
          if (info.efforts.any((option) => option.id == effort.name))
            effort.name,
      ],
      ['off'],
    );
  });
}
