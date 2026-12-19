import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' hide ReasoningEffort;
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    show ProviderConfig, ProviderModel;
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    as catalog_only
    show ProviderCatalog, ModelSelection;
import 'package:mission_book/application/assistant/development_model_sync.dart';

void main() {
  ProviderConfig provider({
    String id = 'deepseek-api',
    String baseAddress = 'https://api.deepseek.com/v1',
    ModelProtocol protocol = ModelProtocol.chatCompletions,
    String modelProvider = 'custom',
    bool requiresCredential = true,
  }) => ProviderConfig(
    providerId: id,
    displayName: 'DeepSeek $id',
    baseAddress: baseAddress,
    protocol: protocol,
    modelProvider: modelProvider,
    credentialRef: 'MISSIONBOOK_PROVIDER_DEEPSEEK_API',
    requiresCredential: requiresCredential,
  );

  ProviderModel model({
    String profileId = 'deepseek-chat',
    String modelId = 'deepseek-chat',
    bool supportsImages = true,
    OutputLimitField outputLimitField = OutputLimitField.maxTokens,
    bool archived = false,
    Map<ReasoningEffort, String?>? efforts,
  }) => ProviderModel(
    profileId: profileId,
    providerId: 'deepseek-api',
    modelId: modelId,
    displayName: 'DeepSeek Chat',
    contextWindowTokens: 64000,
    maxOutputTokens: 8192,
    supportsImages: supportsImages,
    outputLimitField: outputLimitField,
    archived: archived,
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

  test('baseURL 归一化符合 DSH llm-pi-ai 各协议约定', () {
    expect(
      developmentProviderBaseUrl(
        'https://api.deepseek.com/anthropic/v1',
        ModelProtocol.messages,
      ),
      'https://api.deepseek.com/anthropic',
    );
    expect(
      developmentProviderBaseUrl(
        'https://gateway.example/proxy/v1/messages',
        ModelProtocol.messages,
      ),
      'https://gateway.example/proxy',
    );
    expect(
      developmentProviderBaseUrl(
        'https://api.deepseek.com',
        ModelProtocol.chatCompletions,
      ),
      'https://api.deepseek.com/v1',
    );
    expect(
      developmentProviderBaseUrl(
        'https://api.openai.com/v1/responses',
        ModelProtocol.responses,
      ),
      'https://api.openai.com/v1',
    );
    expect(
      developmentProviderBaseUrl(
        'http://localhost:11434/v1/',
        ModelProtocol.chatCompletions,
      ),
      'http://localhost:11434/v1',
    );
  });

  test('模型配置映射到 DSH 服务、协议、compat 与去重模型列表', () {
    final config = provider(
      modelProvider: 'deepseek',
      baseAddress: 'https://api.deepseek.com',
    );
    final profile = buildDevelopmentProviderProfile(config, [
      model(
        outputLimitField: OutputLimitField.maxCompletionTokens,
        efforts: const {
          ReasoningEffort.off: null,
          ReasoningEffort.max: 'xhigh',
        },
      ),
      model(profileId: 'dup', modelId: 'deepseek-chat'),
      model(profileId: 'arch', modelId: 'old-model', archived: true),
      model(profileId: 'txt', modelId: 'text-only', supportsImages: false),
    ]);
    expect(profile.route, 'mb-deepseek-api');
    expect(profile.api, 'openai-completions');
    expect(profile.baseUrl, 'https://api.deepseek.com/v1');
    expect(profile.apiKeyEnv, 'MB_DEEPSEEK_API_API_KEY');
    expect(profile.defaultInput, ['text']);
    expect(profile.models.map((m) => m.id), ['deepseek-chat', 'text-only']);
    expect(profile.models.first.contextWindow, 64000);
    expect(profile.models.first.maxTokens, 8192);
    expect(profile.models.first.input, ['text', 'image']);
    expect(profile.models.last.input, ['text']);
    expect(profile.models.first.extra['reasoningEfforts'], {
      'off': null,
      'max': 'xhigh',
    });
    expect(profile.models.first.extra['compat'], {
      'maxTokensField': 'max_completion_tokens',
      'thinkingFormat': 'deepseek',
      'requiresReasoningContentOnAssistantMessages': true,
    });
  });

  test('Messages 与 Responses 协议映射遵循 DSH COMPAT_GATES', () {
    final messagesProfile = buildDevelopmentProviderProfile(
      provider(
        protocol: ModelProtocol.messages,
        modelProvider: 'deepseek',
        baseAddress: 'https://api.deepseek.com/anthropic/v1',
        requiresCredential: false,
      ),
      [model(outputLimitField: OutputLimitField.maxCompletionTokens)],
    );
    expect(messagesProfile.api, 'anthropic-messages');
    expect(messagesProfile.baseUrl, 'https://api.deepseek.com/anthropic');
    expect(messagesProfile.apiKeyEnv, isNull);
    expect(messagesProfile.models.single.extra['compat'], {
      'forceAdaptiveThinking': true,
    });

    final responsesProfile = buildDevelopmentProviderProfile(
      provider(
        protocol: ModelProtocol.responses,
        modelProvider: 'deepseek',
        baseAddress: 'https://api.openai.com',
      ),
      [model(outputLimitField: OutputLimitField.maxCompletionTokens)],
    );
    expect(responsesProfile.api, 'openai-responses');
    expect(responsesProfile.baseUrl, 'https://api.openai.com/v1');
    expect(responsesProfile.models.single.extra.containsKey('compat'), isFalse);
  });

  test('developmentProviderProfilesEqual 忽略 Map 键顺序但检测 compat/input 变化', () {
    final a = ProviderProfile(
      route: 'mb-a',
      displayName: 'A',
      api: 'openai-completions',
      baseUrl: 'https://example.invalid/v1',
      defaultInput: const ['text'],
      models: const [
        ProviderModelSpec(
          id: 'm',
          input: ['text', 'image'],
          extra: {
            'reasoningEfforts': {'off': null, 'high': 'high'},
            'compat': {'thinkingFormat': 'deepseek', 'maxTokensField': 'max_tokens'},
          },
        ),
      ],
    );
    final b = ProviderProfile(
      route: 'mb-a',
      displayName: 'A',
      api: 'openai-completions',
      baseUrl: 'https://example.invalid/v1',
      models: const [
        ProviderModelSpec(
          id: 'm',
          input: ['text', 'image'],
          extra: {
            'reasoningEfforts': {'high': 'high', 'off': null},
            'compat': {'maxTokensField': 'max_tokens', 'thinkingFormat': 'deepseek'},
          },
        ),
      ],
    );
    final c = ProviderProfile(
      route: 'mb-a',
      displayName: 'A',
      api: 'openai-completions',
      baseUrl: 'https://example.invalid/v1',
      models: const [
        ProviderModelSpec(
          id: 'm',
          input: ['text'],
          extra: {
            'reasoningEfforts': {'high': 'high', 'off': null},
            'compat': {'maxTokensField': 'max_tokens', 'thinkingFormat': 'deepseek'},
          },
        ),
      ],
    );
    expect(developmentProviderProfilesEqual(a, b), isTrue);
    expect(developmentProviderProfilesEqual(a, c), isFalse);
  });

  test('DSH 目录反查同一服务与模型，并只传已声明档位', () {
    final config = provider();
    final localModel = model(
      efforts: const {ReasoningEffort.off: null, ReasoningEffort.max: 'xhigh'},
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
