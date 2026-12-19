import 'package:agent_core/agent_core.dart';
import 'package:agent_core/src/models/wire_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart';

ProviderConfig _provider(
  String id, {
  String baseAddress = 'https://example.invalid/v1',
  ModelProtocol protocol = ModelProtocol.chatCompletions,
  bool requiresCredential = true,
  bool archived = false,
}) => ProviderConfig(
  providerId: id,
  displayName: id,
  baseAddress: baseAddress,
  protocol: protocol,
  credentialRef: ProviderCatalog.credentialRefFor(id),
  requiresCredential: requiresCredential,
  archived: archived,
);

/// 目录编译后的模型档案；未配置占位档案不属于任何真实目录条目。
List<ModelProfile> _profiles(ProviderCatalog catalog) => [
  for (final profile
      in catalog
          .compileConfiguration(base: AgentConfiguration.deepSeek())
          .profiles)
    if (profile.id != ProviderCatalog.unconfiguredProfileId) profile,
];

ProviderModel _model(
  String profileId,
  String providerId, {
  String modelId = 'same-model',
  bool archived = false,
}) => ProviderModel(
  profileId: profileId,
  providerId: providerId,
  modelId: modelId,
  archived: archived,
);

void main() {
  test('内置 DeepSeek 保留适配身份、Messages 路径和思考控制', () {
    final original = ProviderCatalog.defaults();
    // 覆盖 13bdd78 已写入但没有供应商适配字段的目录。
    final json = original.toJson();
    for (final item in json['providers'] as List) {
      (item as Map).remove('modelProvider');
      if (item['providerId'] == 'deepseek-anthropic') {
        item['baseAddress'] = 'https://api.deepseek.com/anthropic';
      }
    }
    final catalog = ProviderCatalog.fromJson(json);
    for (final profile in _profiles(catalog)) {
      expect(profile.provider, 'deepseek');
      if (profile.protocol == ModelProtocol.messages) {
        expect(profile.endpoint.path, '/anthropic/v1/messages');
      }
      for (final effort in [ReasoningEffort.off, ReasoningEffort.low]) {
        final body = encodeModelRequest(
          profile,
          ModelRequest(
            systemPrompt: '',
            messages: [UserMessage(text: '测试')],
            tools: const [],
            reasoningEffort: effort,
          ),
          stream: false,
        );
        expect(body['thinking'], {
          'type': effort == ReasoningEffort.off ? 'disabled' : 'enabled',
        });
        if (effort == ReasoningEffort.low) {
          expect(
            profile.protocol == ModelProtocol.messages
                ? body['output_config']
                : body['reasoning_effort'],
            profile.protocol == ModelProtocol.messages
                ? {'effort': 'low'}
                : 'low',
          );
        }
      }
    }
  });

  test('不同服务可配置相同 modelId，编译后的来源与凭据互不混用', () {
    final catalog = ProviderCatalog(
      providers: [
        _provider('alpha'),
        _provider(
          'beta',
          baseAddress: 'https://beta.invalid/v1',
          protocol: ModelProtocol.messages,
        ),
      ],
      models: [_model('alpha-model', 'alpha'), _model('beta-model', 'beta')],
      selection: const ModelSelection(defaultProfileId: 'alpha-model'),
    );

    final profiles = _profiles(catalog);
    final alpha = profiles.singleWhere((item) => item.id == 'alpha-model');
    final beta = profiles.singleWhere((item) => item.id == 'beta-model');
    expect(alpha.model, 'same-model');
    expect(beta.model, 'same-model');
    expect(
      alpha.endpoint.toString(),
      'https://example.invalid/v1/chat/completions',
    );
    expect(beta.endpoint.toString(), 'https://beta.invalid/v1/messages');
    expect(beta.protocol, ModelProtocol.messages);
    expect(alpha.credentialKey, isNot(beta.credentialKey));
    expect(alpha.requiresCredential, isTrue);
  });

  test('无 Key 服务编译为不需要凭据，停用条目仍可回放但不参与选择', () {
    final catalog = ProviderCatalog(
      providers: [
        _provider('local', requiresCredential: false),
        _provider('cloud'),
      ],
      models: [
        _model('local-model', 'local'),
        _model('cloud-model', 'cloud', modelId: 'cloud-model'),
        _model('old-model', 'cloud', modelId: 'old', archived: true),
      ],
      selection: const ModelSelection(defaultProfileId: 'local-model'),
    );

    final local = _profiles(
      catalog,
    ).singleWhere((item) => item.id == 'local-model');
    expect(local.requiresCredential, isFalse);
    expect(catalog.isSelectable('local-model'), isTrue);
    expect(catalog.isSelectable('old-model'), isFalse);
    // 停用条目仍编译，历史会话才能找到原配置。
    expect(_profiles(catalog).any((item) => item.id == 'old-model'), isTrue);
    expect(
      catalog.choices.map((choice) => choice.model.profileId),
      isNot(contains('old-model')),
    );
  });

  test('摘要模型停用时编译回退到主模型，不静默使用停用配置', () {
    final catalog = ProviderCatalog(
      providers: [_provider('alpha')],
      models: [_model('main-model', 'alpha'), _model('summary-model', 'alpha')],
      selection: const ModelSelection(
        defaultProfileId: 'main-model',
        summaryProfileId: 'summary-model',
      ),
    );
    final archived = catalog.copyWith(
      models: [
        for (final model in catalog.models)
          model.profileId == 'summary-model'
              ? model.copyWith(archived: true)
              : model,
      ],
    );
    final configuration = archived.compileConfiguration(
      base: AgentConfiguration.deepSeek(),
    );
    expect(configuration.defaultModelProfile, 'main-model');
    expect(configuration.summaryModelProfile, 'main-model');
  });

  test('旧固定配置迁移保持原 profileId，选择回退到存在的条目', () {
    final legacy = ModelProfile(
      id: 'custom',
      provider: 'custom',
      model: 'legacy-model',
      endpoint: Uri.parse('https://legacy.invalid/v1/chat/completions'),
      protocol: ModelProtocol.chatCompletions,
      credentialKey: 'MISSIONBOOK_CUSTOM_API_KEY',
      supportsImages: false,
    );
    final migrated = ProviderCatalog.migrateFromLegacy(
      legacyProfileId: 'custom',
      legacyCustomProfile: legacy,
    );
    expect(migrated.selection.defaultProfileId, 'custom');
    expect(migrated.modelOfProfile('custom')?.modelId, 'legacy-model');
    expect(migrated.modelOfProfile('deepseek-chat'), isNotNull);
    expect(migrated.modelOfProfile('deepseek'), isNotNull);

    final fallback = ProviderCatalog.migrateFromLegacy(
      legacyProfileId: 'missing',
    );
    expect(fallback.selection.defaultProfileId, 'deepseek-chat');
  });

  test('采样温度与输出上限字段随目录保存，并写入请求体', () {
    final catalog = ProviderCatalog(
      providers: [
        _provider('alpha'),
        _provider('beta', protocol: ModelProtocol.messages),
      ],
      models: [
        ProviderModel(
          profileId: 'alpha-model',
          providerId: 'alpha',
          modelId: 'gpt-reasoning',
          temperature: 0.7,
          outputLimitField: OutputLimitField.maxCompletionTokens,
        ),
        ProviderModel(
          profileId: 'beta-model',
          providerId: 'beta',
          modelId: 'messages-model',
          // Messages 协议没有 max_completion_tokens，编译时仍按 max_tokens 发送。
          outputLimitField: OutputLimitField.maxCompletionTokens,
        ),
      ],
      selection: const ModelSelection(defaultProfileId: 'alpha-model'),
    );

    final restored = ProviderCatalog.fromJson(catalog.toJson());
    final saved = restored.modelOfProfile('alpha-model')!;
    expect(saved.temperature, 0.7);
    expect(saved.outputLimitField, OutputLimitField.maxCompletionTokens);

    final profiles = _profiles(restored);
    final alpha = profiles.singleWhere((item) => item.id == 'alpha-model');
    final beta = profiles.singleWhere((item) => item.id == 'beta-model');
    expect(alpha.temperature, 0.7);
    expect(alpha.outputLimitField, OutputLimitField.maxCompletionTokens);
    expect(beta.outputLimitField, OutputLimitField.maxTokens);

    final request = ModelRequest(
      systemPrompt: '',
      messages: [UserMessage(text: '测试')],
      tools: const [],
    );
    final chatBody = encodeModelRequest(alpha, request, stream: false);
    expect(chatBody['max_completion_tokens'], alpha.maxOutputTokens);
    expect(chatBody.containsKey('max_tokens'), isFalse);
    expect(chatBody['temperature'], 0.7);
    final messagesBody = encodeModelRequest(beta, request, stream: false);
    expect(messagesBody['max_tokens'], beta.maxOutputTokens);
    expect(messagesBody.containsKey('max_completion_tokens'), isFalse);

    expect(
      () => ProviderModel(
        profileId: 'model',
        providerId: 'alpha',
        modelId: 'm',
        temperature: 2.5,
      ),
      throwsArgumentError,
    );
  });

  test('模型声明的思考档位决定可选档位、协议拼写与不支持时的失败', () {
    final catalog = ProviderCatalog(
      providers: [_provider('alpha')],
      models: [
        ProviderModel(
          profileId: 'alpha-model',
          providerId: 'alpha',
          modelId: 'gpt-reasoning',
          reasoningEffort: ReasoningEffort.medium,
          reasoningEfforts: const {
            ReasoningEffort.off: null,
            ReasoningEffort.low: 'low',
            // 真实网关会把档位改名，声明值才是协议里发送的拼写。
            ReasoningEffort.medium: 'default',
            ReasoningEffort.high: 'high',
          },
        ),
        ProviderModel(
          profileId: 'plain-model',
          providerId: 'alpha',
          modelId: 'plain',
          reasoningEfforts: const {},
        ),
      ],
      selection: const ModelSelection(defaultProfileId: 'alpha-model'),
    );

    final restored = ProviderCatalog.fromJson(catalog.toJson());
    final saved = restored.modelOfProfile('alpha-model')!;
    expect(saved.reasoningEfforts, {
      ReasoningEffort.off: null,
      ReasoningEffort.low: 'low',
      ReasoningEffort.medium: 'default',
      ReasoningEffort.high: 'high',
    });
    expect(saved.offeredEfforts, [
      ReasoningEffort.off,
      ReasoningEffort.low,
      ReasoningEffort.medium,
      ReasoningEffort.high,
    ]);
    // 不思考的模型不提供任何档位。
    expect(restored.modelOfProfile('plain-model')!.offeredEfforts, isEmpty);

    final profiles = _profiles(restored);
    final reasoning = profiles.singleWhere((item) => item.id == 'alpha-model');
    final plain = profiles.singleWhere((item) => item.id == 'plain-model');
    final request = ModelRequest(
      systemPrompt: '',
      messages: [UserMessage(text: '测试')],
      tools: const [],
    );
    // 默认档位按声明拼写发送。
    expect(
      encodeModelRequest(reasoning, request, stream: false)['reasoning_effort'],
      'default',
    );
    // off 声明为 null：不发送任何推理参数。
    final offBody = encodeModelRequest(
      reasoning,
      ModelRequest(
        systemPrompt: '',
        messages: [UserMessage(text: '测试')],
        tools: const [],
        reasoningEffort: ReasoningEffort.off,
      ),
      stream: false,
    );
    expect(offBody.containsKey('reasoning_effort'), isFalse);
    expect(offBody.containsKey('thinking'), isFalse);
    // 未声明的档位在网络 I/O 之前失败，不做静默降级。
    expect(
      () => encodeModelRequest(
        reasoning,
        ModelRequest(
          systemPrompt: '',
          messages: [UserMessage(text: '测试')],
          tools: const [],
          reasoningEffort: ReasoningEffort.max,
        ),
        stream: false,
      ),
      throwsA(
        isA<ModelException>().having(
          (error) => error.code,
          'code',
          'unsupported_reasoning_effort',
        ),
      ),
    );
    // 不思考的模型即使请求带档位也不发送参数。
    final plainBody = encodeModelRequest(
      plain,
      ModelRequest(
        systemPrompt: '',
        messages: [UserMessage(text: '测试')],
        tools: const [],
        reasoningEffort: ReasoningEffort.high,
      ),
      stream: false,
    );
    expect(plainBody.containsKey('reasoning_effort'), isFalse);

    // 声明必须自洽：默认档位在声明内，至少一个非 off 档位。
    expect(
      () => ProviderModel(
        profileId: 'model',
        providerId: 'alpha',
        modelId: 'm',
        reasoningEffort: ReasoningEffort.high,
        reasoningEfforts: const {ReasoningEffort.low: 'low'},
      ),
      throwsArgumentError,
    );
    expect(
      () => ProviderModel(
        profileId: 'model',
        providerId: 'alpha',
        modelId: 'm',
        reasoningEfforts: const {ReasoningEffort.off: null},
      ),
      throwsArgumentError,
    );
  });

  test('已保存的档位不再被模型提供时保留模型默认档位', () {
    final catalog = ProviderCatalog(
      providers: [_provider('alpha')],
      models: [
        ProviderModel(
          profileId: 'alpha-model',
          providerId: 'alpha',
          modelId: 'gpt-reasoning',
          reasoningEffort: ReasoningEffort.low,
          reasoningEfforts: const {
            ReasoningEffort.off: null,
            ReasoningEffort.low: 'low',
          },
        ),
      ],
      selection: const ModelSelection(defaultProfileId: 'alpha-model'),
    );
    final configuration = catalog.compileConfiguration(
      base: AgentConfiguration.deepSeek(),
      reasoningEfforts: const {'alpha-model': ReasoningEffort.max},
    );
    expect(
      configuration.profile('alpha-model').reasoningEffort,
      ReasoningEffort.low,
    );
  });

  test('无效服务与模型配置在构造时被拒绝', () {
    expect(
      () => ProviderConfig(
        providerId: 'bad id',
        displayName: 'bad',
        baseAddress: 'https://example.invalid',
        protocol: ModelProtocol.chatCompletions,
        credentialRef: 'DEEPSEEK_API_KEY',
      ),
      throwsArgumentError,
    );
    expect(
      () => ProviderConfig(
        providerId: 'ok',
        displayName: 'ok',
        baseAddress: 'ftp://example.invalid',
        protocol: ModelProtocol.chatCompletions,
        credentialRef: 'DEEPSEEK_API_KEY',
      ),
      throwsArgumentError,
    );
    expect(
      () => ProviderModel(profileId: 'model', providerId: 'ok', modelId: ''),
      throwsArgumentError,
    );
    expect(
      () => ProviderModel(
        profileId: 'model',
        providerId: 'ok',
        modelId: 'm',
        contextWindowTokens: 100,
        maxOutputTokens: 200,
      ),
      throwsArgumentError,
    );
    expect(
      () => ProviderCatalog(
        providers: [_provider('ok')],
        models: [_model('a', 'ok'), _model('a', 'ok')],
        selection: const ModelSelection(defaultProfileId: 'a'),
      ),
      throwsArgumentError,
    );
    expect(
      () => ProviderCatalog(
        providers: [_provider('ok')],
        models: [_model('a', 'ok')],
        selection: const ModelSelection(defaultProfileId: 'missing'),
      ),
      throwsArgumentError,
    );
  });

  test('Responses 协议与 inputModalities 往返序列化并兼容旧 supportsImages', () {
    final catalog = ProviderCatalog(
      providers: [
        _provider('resp', protocol: ModelProtocol.responses),
      ],
      models: [
        ProviderModel(
          profileId: 'resp-text',
          providerId: 'resp',
          modelId: 'gpt-5-mini',
          supportsImages: false,
          outputLimitField: OutputLimitField.maxCompletionTokens,
        ),
        ProviderModel(
          profileId: 'resp-vision',
          providerId: 'resp',
          modelId: 'gpt-5',
          supportsImages: true,
        ),
      ],
      selection: const ModelSelection(defaultProfileId: 'resp-vision'),
    );
    final json = catalog.toJson();
    final modelsJson = json['models'] as List;
    expect((modelsJson[0] as Map)['inputModalities'], ['text']);
    expect((modelsJson[1] as Map)['inputModalities'], ['text', 'image']);

    // inputModalities 优先于旧 supportsImages 字段。
    final overridden = ProviderModel.fromJson({
      'profileId': 'm',
      'providerId': 'resp',
      'modelId': 'gpt-5',
      'supportsImages': true,
      'inputModalities': ['text'],
    });
    expect(overridden.supportsImages, isFalse);
    expect(overridden.inputModalities, ['text']);

    final legacy = ProviderModel.fromJson({
      'profileId': 'm2',
      'providerId': 'resp',
      'modelId': 'gpt-5',
      'supportsImages': false,
    });
    expect(legacy.supportsImages, isFalse);
    expect(legacy.inputModalities, ['text']);

    final compiled = _profiles(ProviderCatalog.fromJson(json));
    final respText = compiled.singleWhere((p) => p.id == 'resp-text');
    expect(respText.protocol, ModelProtocol.responses);
    expect(respText.endpoint.path, '/v1/responses');
    expect(respText.outputLimitField, OutputLimitField.maxTokens);
  });

  test('fromDiscovered 统一归一化输出上限与上下文余量', () {
    final smallOutput = ProviderModel.fromDiscovered(
      profileId: 'small-out',
      providerId: 'alpha',
      modelId: 'mini',
      discoveredContextWindow: 8192,
      discoveredMaxTokens: 2048,
    );
    expect(smallOutput.outputTokenLimit, 2048);
    expect(smallOutput.maxOutputTokens, 2048);
    expect(
      smallOutput.contextWindowTokens - smallOutput.maxOutputTokens,
      greaterThan(ProviderModel.minContextHeadroomTokens),
    );

    final tightContext = ProviderModel.fromDiscovered(
      profileId: 'tight-ctx',
      providerId: 'alpha',
      modelId: 'tiny',
      discoveredContextWindow: 4200,
      discoveredMaxTokens: 4096,
    );
    expect(
      tightContext.contextWindowTokens - tightContext.maxOutputTokens,
      greaterThan(ProviderModel.minContextHeadroomTokens),
    );

    final defaults = ProviderModel.fromDiscovered(
      profileId: 'defaults',
      providerId: 'alpha',
      modelId: 'unknown',
    );
    expect(defaults.contextWindowTokens, ProviderModel.defaultContextWindowTokens);
    expect(defaults.maxOutputTokens, ProviderModel.defaultMaxOutputTokens);
    expect(defaults.outputTokenLimit, isNull);
  });
}
