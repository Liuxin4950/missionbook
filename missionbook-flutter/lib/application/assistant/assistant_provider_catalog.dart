import 'package:agent_core/agent_core.dart';

import '../../core/config/app_config.dart';
import 'assistant_model_catalog.dart';

/// 安全存储中凭据键的固定前缀。备份等导出入口据此识别并排除明文凭据。
const assistantCredentialStoragePrefix = AppStorageKeys.credentialPrefix;

bool isAssistantCredentialStorageKey(String key) =>
    AppStorageKeys.isCredentialStorageKey(key);

/// 受控的凭据标识：本应用只允许读取自己写入的安全存储键，拒绝任意键名。
const _legacyCredentialRefs = {
  'DEEPSEEK_API_KEY',
  'MISSIONBOOK_CUSTOM_API_KEY',
  AppStorageKeys.transcriptionApiKeyRef,
  AppStorageKeys.tavilyApiKeyRef,
};

final _providerCredentialRef = RegExp(
  r'^MISSIONBOOK_PROVIDER_[A-Z0-9_]{1,64}$',
);

final _ttsCredentialRef = RegExp(r'^MISSIONBOOK_TTS_[A-Z0-9_]{1,64}$');

bool isAssistantCredentialRef(String value) =>
    _legacyCredentialRefs.contains(value) ||
    _providerCredentialRef.hasMatch(value) ||
    _ttsCredentialRef.hasMatch(value);

/// 服务级配置：同一服务下的模型共享地址、协议与凭据引用。
///
/// `providerId` 是应用层稳定身份，不随显示名或模型编号变化。
class ProviderConfig {
  ProviderConfig({
    required this.providerId,
    required this.displayName,
    required this.baseAddress,
    required this.protocol,
    required this.credentialRef,
    this.modelProvider = 'custom',
    this.requiresCredential = true,
    this.archived = false,
  }) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,64}$').hasMatch(providerId)) {
      throw ArgumentError('服务编号只能是字母、数字或 _ . : -');
    }
    if (displayName.trim().isEmpty || displayName.trim().runes.length > 40) {
      throw ArgumentError('服务名称请填写 1–40 个字符');
    }
    final uri = Uri.tryParse(baseAddress.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('服务地址需为完整 HTTP 地址，且不包含账号、查询参数或片段');
    }
    if (!isAssistantCredentialRef(credentialRef)) {
      throw ArgumentError('凭据引用不在本应用允许的范围内');
    }
  }

  final String providerId;
  final String displayName;
  final String baseAddress;
  final ModelProtocol protocol;
  final String credentialRef;
  // 模型协议适配身份与目录中的服务编号分开，多个网关可使用同一种适配。
  final String modelProvider;

  /// 本机或内网兼容服务可以不需要 Key；关闭后请求不发送鉴权头。
  final bool requiresCredential;

  /// 停用后从新建会话的模型列表移除，但保留身份供历史会话解析。
  final bool archived;

  ProviderConfig copyWith({
    String? displayName,
    String? baseAddress,
    ModelProtocol? protocol,
    String? credentialRef,
    String? modelProvider,
    bool? requiresCredential,
    bool? archived,
  }) => ProviderConfig(
    providerId: providerId,
    displayName: displayName ?? this.displayName,
    baseAddress: baseAddress ?? this.baseAddress,
    protocol: protocol ?? this.protocol,
    credentialRef: credentialRef ?? this.credentialRef,
    modelProvider: modelProvider ?? this.modelProvider,
    requiresCredential: requiresCredential ?? this.requiresCredential,
    archived: archived ?? this.archived,
  );

  Map<String, Object?> toJson() => {
    'providerId': providerId,
    'displayName': displayName,
    'baseAddress': baseAddress,
    'protocol': protocol.name,
    'credentialRef': credentialRef,
    'modelProvider': modelProvider,
    'requiresCredential': requiresCredential,
    'archived': archived,
  };

  factory ProviderConfig.fromJson(Map<String, Object?> json) => ProviderConfig(
    providerId: _readString(json, 'providerId'),
    displayName: _readString(json, 'displayName'),
    baseAddress: _readString(json, 'baseAddress'),
    protocol: _readEnum(json, 'protocol', ModelProtocol.values),
    credentialRef: _readString(json, 'credentialRef'),
    modelProvider: json['modelProvider'] is String
        ? _readString(json, 'modelProvider')
        : switch (json['providerId']) {
            'deepseek-api' || 'deepseek-anthropic' => 'deepseek',
            _ => 'custom',
          },
    requiresCredential: json['requiresCredential'] != false,
    archived: json['archived'] == true,
  );
}

/// 模型条目：`profileId` 是历史身份，`modelId` 才是发给供应商的编号。
class ProviderModel {
  static const defaultContextWindowTokens = 64000;
  static const defaultMaxOutputTokens = 32768;
  static const minContextHeadroomTokens = 512;

  /// 手动新增模型使用供应商预设，编辑时已有模型的显式配置优先。
  static ({
    int contextWindowTokens,
    int maxOutputTokens,
    bool supportsImages,
    Set<ReasoningEffort> levels,
  })
  creationDefaults(String provider) => provider == 'deepseek'
      ? (
          contextWindowTokens: DeepSeekFlash.contextWindowTokens,
          maxOutputTokens: DeepSeekFlash.defaultOutputTokens,
          supportsImages: true,
          levels: const {
            ReasoningEffort.low,
            ReasoningEffort.high,
            ReasoningEffort.max,
          },
        )
      : (
          contextWindowTokens: defaultContextWindowTokens,
          maxOutputTokens: defaultMaxOutputTokens,
          supportsImages: false,
          levels: const {
            ReasoningEffort.low,
            ReasoningEffort.medium,
            ReasoningEffort.high,
          },
        );

  ProviderModel({
    required this.profileId,
    required this.providerId,
    required this.modelId,
    this.displayName,
    this.contextWindowTokens = defaultContextWindowTokens,
    this.maxOutputTokens = defaultMaxOutputTokens,
    this.outputTokenLimit,
    this.supportsImages = true,
    this.reasoningEffort = ReasoningEffort.off,
    Map<ReasoningEffort, String?>? reasoningEfforts,
    this.temperature,
    this.outputLimitField = OutputLimitField.maxTokens,
    this.archived = false,
  }) : reasoningEfforts = reasoningEfforts == null
           ? null
           : Map.unmodifiable(reasoningEfforts) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,64}$').hasMatch(profileId)) {
      throw ArgumentError('模型编号只能是字母、数字或 _ . : -');
    }
    if (modelId.trim().isEmpty) throw ArgumentError('请填写模型编号');
    if (contextWindowTokens <= maxOutputTokens) {
      throw ArgumentError('上下文窗口必须大于单次回复预算');
    }
    if (maxOutputTokens < 1) throw ArgumentError('单次回复预算必须大于零');
    if (outputTokenLimit != null &&
        (outputTokenLimit! < 1 || maxOutputTokens > outputTokenLimit!)) {
      throw ArgumentError('单次回复预算不能超过输出硬上限');
    }
    if (temperature != null &&
        (!temperature!.isFinite || temperature! < 0 || temperature! > 2)) {
      throw ArgumentError('采样温度需在 0 到 2 之间');
    }
    final declared = reasoningEfforts;
    // 空声明表示模型不具备推理能力：不提供档位，请求也不发送推理参数。
    if (declared != null && declared.isNotEmpty) {
      if (!declared.keys.any((effort) => effort != ReasoningEffort.off)) {
        throw ArgumentError('开启思考时至少要勾选一个档位');
      }
      for (final entry in declared.entries) {
        final spelling = entry.value;
        if (spelling == null) {
          if (entry.key != ReasoningEffort.off) {
            throw ArgumentError('只有「不思考」可以留空不发送参数');
          }
          continue;
        }
        if (spelling.trim().isEmpty) {
          throw ArgumentError('档位的协议拼写不能为空');
        }
      }
      if (!declared.containsKey(reasoningEffort)) {
        throw ArgumentError('默认档位必须是模型提供的档位');
      }
    }
  }

  final String profileId;
  final String providerId;
  final String modelId;
  final String? displayName;
  final int contextWindowTokens;
  final int maxOutputTokens;
  final int? outputTokenLimit;
  final bool supportsImages;

  /// Canonical modality list aligned with DSH `llm-pi-ai` (`input`).
  List<String> get inputModalities =>
      supportsImages ? const ['text', 'image'] : const ['text'];

  /// 默认思考档位；必须是模型声明过的档位。
  final ReasoningEffort reasoningEffort;

  /// 模型声明的思考档位：键是界面可以提供的档位，值是协议里发送的拼写。
  /// 「不思考」声明为 null 表示提供该档位且不发送参数；不声明则该模型总是思考。
  /// 为 null 表示模型没有声明（旧配置），沿用 off/low/high/max 四档同名拼写；
  /// 空映射表示模型不具备推理能力，不提供任何档位。
  final Map<ReasoningEffort, String?>? reasoningEfforts;

  /// 采样温度；null 表示不发送，由供应商默认值决定。
  final double? temperature;

  /// 输出上限写入请求体的字段；OpenAI 推理模型需要 max_completion_tokens。
  final OutputLimitField outputLimitField;
  final bool archived;

  /// 选择列表与历史标签使用的名称；未设置显示名时退回供应商编号。
  String get label =>
      displayName?.trim().isNotEmpty == true ? displayName!.trim() : modelId;

  /// 界面可以提供的思考档位，按强度递增。模型未声明时沿用旧配置的四档。
  List<ReasoningEffort> get offeredEfforts {
    final declared = reasoningEfforts;
    if (declared == null) return legacyReasoningEfforts;
    return [
      for (final effort in ReasoningEffort.values)
        if (declared.containsKey(effort)) effort,
    ];
  }

  /// 该模型是否提供某个思考档位。
  bool offers(ReasoningEffort effort) => offeredEfforts.contains(effort);

  /// 从远端模型发现元数据归一化创建可保存的 [ProviderModel]。
  ///
  /// 统一收口输出预算、硬上限与上下文余量规则，避免页面层各自拼装临时变量。
  factory ProviderModel.fromDiscovered({
    required String profileId,
    required String providerId,
    required String modelId,
    String? displayName,
    int? discoveredContextWindow,
    int? discoveredMaxTokens,
    bool supportsImages = false,
  }) {
    final limit = discoveredMaxTokens != null && discoveredMaxTokens > 0
        ? discoveredMaxTokens
        : null;
    final desiredOutput = limit != null
        ? limit.clamp(1, defaultMaxOutputTokens * 2)
        : defaultMaxOutputTokens;
    final rawContext =
        discoveredContextWindow != null && discoveredContextWindow > 0
        ? discoveredContextWindow
        : defaultContextWindowTokens;
    final maxOutput = rawContext > desiredOutput + minContextHeadroomTokens
        ? desiredOutput
        : (rawContext ~/ 2).clamp(1, desiredOutput);
    final contextWindow = rawContext > maxOutput + minContextHeadroomTokens
        ? rawContext
        : maxOutput + minContextHeadroomTokens * 2;
    return ProviderModel(
      profileId: profileId,
      providerId: providerId,
      modelId: modelId,
      displayName: displayName,
      contextWindowTokens: contextWindow,
      maxOutputTokens: maxOutput,
      outputTokenLimit: limit,
      supportsImages: supportsImages,
    );
  }

  ProviderModel copyWith({
    String? modelId,
    String? displayName,
    int? contextWindowTokens,
    int? maxOutputTokens,
    int? outputTokenLimit,
    bool? supportsImages,
    ReasoningEffort? reasoningEffort,
    Map<ReasoningEffort, String?>? reasoningEfforts,
    double? temperature,
    OutputLimitField? outputLimitField,
    bool? archived,
  }) => ProviderModel(
    profileId: profileId,
    providerId: providerId,
    modelId: modelId ?? this.modelId,
    displayName: displayName ?? this.displayName,
    contextWindowTokens: contextWindowTokens ?? this.contextWindowTokens,
    maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
    outputTokenLimit: outputTokenLimit ?? this.outputTokenLimit,
    supportsImages: supportsImages ?? this.supportsImages,
    reasoningEffort: reasoningEffort ?? this.reasoningEffort,
    reasoningEfforts: reasoningEfforts ?? this.reasoningEfforts,
    temperature: temperature ?? this.temperature,
    outputLimitField: outputLimitField ?? this.outputLimitField,
    archived: archived ?? this.archived,
  );

  Map<String, Object?> toJson() => {
    'profileId': profileId,
    'providerId': providerId,
    'modelId': modelId,
    if (displayName != null) 'displayName': displayName,
    'contextWindowTokens': contextWindowTokens,
    'maxOutputTokens': maxOutputTokens,
    if (outputTokenLimit != null) 'outputTokenLimit': outputTokenLimit,
    'supportsImages': supportsImages,
    'inputModalities': inputModalities,
    'reasoningEffort': reasoningEffort.name,
    if (reasoningEfforts != null)
      'reasoningEfforts': {
        for (final entry in reasoningEfforts!.entries)
          entry.key.name: entry.value,
      },
    if (temperature != null) 'temperature': temperature,
    if (outputLimitField != OutputLimitField.maxTokens)
      'outputLimitField': outputLimitField.name,
    'archived': archived,
  };

  factory ProviderModel.fromJson(Map<String, Object?> json) => ProviderModel(
    profileId: _readString(json, 'profileId'),
    providerId: _readString(json, 'providerId'),
    modelId: _readString(json, 'modelId'),
    displayName: json['displayName'] is String
        ? json['displayName'] as String
        : null,
    contextWindowTokens: _readInt(
      json,
      'contextWindowTokens',
      fallback: defaultContextWindowTokens,
    ),
    maxOutputTokens: _readInt(
      json,
      'maxOutputTokens',
      fallback: defaultMaxOutputTokens,
    ),
    outputTokenLimit: json['outputTokenLimit'] == null
        ? null
        : _readInt(json, 'outputTokenLimit'),
    supportsImages: _readSupportsImages(json),
    reasoningEffort: json['reasoningEffort'] == null
        ? ReasoningEffort.off
        : _readEnum(json, 'reasoningEffort', ReasoningEffort.values),
    reasoningEfforts: json['reasoningEfforts'] == null
        ? null
        : _readDeclaredEfforts(json['reasoningEfforts']),
    temperature: json['temperature'] == null
        ? null
        : _readDouble(json, 'temperature'),
    outputLimitField: json['outputLimitField'] == null
        ? OutputLimitField.maxTokens
        : _readEnum(json, 'outputLimitField', OutputLimitField.values),
    archived: json['archived'] == true,
  );
}

/// 模型没有声明档位时沿用的旧配置四档；拼写与档位同名。
const legacyReasoningEfforts = [
  ReasoningEffort.off,
  ReasoningEffort.low,
  ReasoningEffort.high,
  ReasoningEffort.max,
];

/// 新会话默认模型、摘要模型与会话内选择分开保存，避免一次修改连带旧会话。
class ModelSelection {
  const ModelSelection({required this.defaultProfileId, this.summaryProfileId});

  final String? defaultProfileId;

  /// 为 null 表示跟随默认模型；摘要模型首期全局唯一。
  final String? summaryProfileId;

  String? get effectiveSummaryProfileId => summaryProfileId ?? defaultProfileId;

  ModelSelection copyWith({
    String? defaultProfileId,
    String? summaryProfileId,
    bool clearDefault = false,
    bool clearSummary = false,
  }) => ModelSelection(
    defaultProfileId: clearDefault
        ? null
        : defaultProfileId ?? this.defaultProfileId,
    summaryProfileId: clearSummary
        ? null
        : (summaryProfileId ?? this.summaryProfileId),
  );

  Map<String, Object?> toJson() => {
    'defaultProfileId': defaultProfileId,
    if (summaryProfileId != null) 'summaryProfileId': summaryProfileId,
  };

  factory ModelSelection.fromJson(Map<String, Object?> json) => ModelSelection(
    defaultProfileId: json['defaultProfileId'] == null
        ? null
        : _readString(json, 'defaultProfileId'),
    summaryProfileId: json['summaryProfileId'] is String
        ? json['summaryProfileId'] as String
        : null,
  );
}

/// 服务、模型与选择的唯一运行来源；整体保存为一个带版本的 JSON 文档。
class ProviderCatalog {
  ProviderCatalog({
    required List<ProviderConfig> providers,
    required List<ProviderModel> models,
    required this.selection,
    this.version = currentVersion,
  }) : providers = List.unmodifiable(providers),
       models = List.unmodifiable(models) {
    for (final provider in providers) {
      if (_providers.containsKey(provider.providerId)) {
        throw ArgumentError('服务编号重复：${provider.providerId}');
      }
      _providers[provider.providerId] = provider;
    }
    for (final model in models) {
      if (_profiles.containsKey(model.profileId)) {
        throw ArgumentError('模型编号重复：${model.profileId}');
      }
      if (!_providers.containsKey(model.providerId)) {
        throw ArgumentError('模型 ${model.profileId} 引用了不存在的服务');
      }
      _profiles[model.profileId] = model;
    }
    if (selection.defaultProfileId != null &&
        !_profiles.containsKey(selection.defaultProfileId)) {
      throw ArgumentError('默认模型引用了不存在的配置');
    }
    if (selection.summaryProfileId != null &&
        !_profiles.containsKey(selection.summaryProfileId)) {
      throw ArgumentError('摘要模型引用了不存在的配置');
    }
  }

  static const currentVersion = 1;
  // 基座要求有效默认配置；未配置时只用于构建本地会话和读取历史，不能选用或请求。
  static const unconfiguredProfileId = '@unconfigured';
  static final _unconfiguredProfile = ModelProfile(
    id: unconfiguredProfileId,
    provider: 'mission_book',
    model: '未选择模型',
    endpoint: Uri.https('unconfigured.invalid', '/'),
    protocol: ModelProtocol.chatCompletions,
    credentialKey: 'MISSIONBOOK_NO_MODEL',
    supportsImages: false,
  );
  final int version;
  final List<ProviderConfig> providers;
  final List<ProviderModel> models;
  final ModelSelection selection;

  final _providers = <String, ProviderConfig>{};
  final _profiles = <String, ProviderModel>{};

  ProviderConfig? findProvider(String providerId) => _providers[providerId];

  ProviderConfig providerOf(String providerId) =>
      _providers[providerId] ?? (throw ArgumentError('不存在服务：$providerId'));

  ProviderModel? modelOfProfile(String? profileId) => _profiles[profileId];

  ProviderConfig? providerForProfile(String? profileId) =>
      _providers[_profiles[profileId]?.providerId];

  /// 历史会话仍能查到停用配置，所有新选择只使用可用目录。
  ProviderModel? selectableModel(String? profileId) {
    final model = _profiles[profileId];
    if (model == null ||
        model.archived ||
        providerOf(model.providerId).archived) {
      return null;
    }
    return model;
  }

  bool isSelectable(String? profileId) => selectableModel(profileId) != null;

  late final List<({ProviderConfig provider, ProviderModel model})> choices =
      List.unmodifiable([
        for (final model in models)
          if (isSelectable(model.profileId))
            (provider: providerOf(model.providerId), model: model),
      ]);

  late final Map<String, List<ProviderModel>> _byProvider = _groupModels();

  Map<String, List<ProviderModel>> _groupModels() {
    final groups = <String, List<ProviderModel>>{};
    for (final model in models) {
      (groups[model.providerId] ??= []).add(model);
    }
    return groups.map((id, items) => MapEntry(id, List.unmodifiable(items)));
  }

  List<ProviderModel> modelsOfProvider(String providerId) =>
      _byProvider[providerId] ?? const [];

  /// 编译为 Agent 核心配置。
  ///
  /// 停用的服务与模型仍保留在配置里，让历史会话可以打开；是否允许发送由
  /// 应用层根据 [isSelectable] 判断，而不是让运行时找不到配置直接抛错。
  ModelProfile _compile(ProviderModel model, ReasoningEffort? effort) {
    final provider = providerOf(model.providerId);
    return ModelProfile(
      id: model.profileId,
      provider: provider.modelProvider,
      model: model.modelId,
      endpoint: AssistantModelCatalog.requestEndpoint(
        provider.baseAddress,
        provider.protocol,
      ),
      protocol: provider.protocol,
      credentialKey: provider.credentialRef,
      contextWindowTokens: model.contextWindowTokens,
      maxOutputTokens: model.maxOutputTokens,
      outputTokenLimit: model.outputTokenLimit,
      supportsImages: model.supportsImages,
      requiresCredential: provider.requiresCredential,
      // 模型声明改变时，已失效的会话档位回退到模型默认值。
      reasoningEffort:
          effort != null &&
              (model.reasoningEfforts?.containsKey(effort) ?? true)
          ? effort
          : model.reasoningEffort,
      reasoningEfforts: model.reasoningEfforts,
      temperature: model.temperature,
      // Messages 协议只有 max_tokens；目录里残留的其它写法不改变请求。
      outputLimitField: provider.protocol == ModelProtocol.chatCompletions
          ? model.outputLimitField
          : OutputLimitField.maxTokens,
    );
  }

  AgentConfiguration compileConfiguration({
    required AgentConfiguration base,
    Map<String, ReasoningEffort> reasoningEfforts = const {},
  }) {
    final requested = selection.defaultProfileId;
    final selected = requested != null && isSelectable(requested)
        ? requested
        : unconfiguredProfileId;
    final profiles = [
      if (selected == unconfiguredProfileId) _unconfiguredProfile,
      for (final model in models)
        _compile(model, reasoningEfforts[model.profileId]),
    ];
    final summaryCandidate = selection.effectiveSummaryProfileId;
    // 摘要模型停用或所属服务停用时回退到主模型，避免后台总结静默失败。
    final summary = summaryCandidate != null && isSelectable(summaryCandidate)
        ? summaryCandidate
        : selected;
    return AgentConfiguration(
      profiles: profiles,
      defaultModelProfile: selected,
      summaryModelProfile: summary,
      maxSteps: base.maxSteps,
      maxRunDuration: base.maxRunDuration,
      context: base.context,
    );
  }

  ProviderCatalog copyWith({
    List<ProviderConfig>? providers,
    List<ProviderModel>? models,
    ModelSelection? selection,
  }) => ProviderCatalog(
    providers: providers ?? this.providers,
    models: models ?? this.models,
    selection: selection ?? this.selection,
  );

  Map<String, Object?> toJson() => {
    'version': version,
    'providers': providers.map((provider) => provider.toJson()).toList(),
    'models': models.map((model) => model.toJson()).toList(),
    'selection': selection.toJson(),
  };

  factory ProviderCatalog.fromJson(Map<String, Object?> json) {
    final version = json['version'];
    if (version is! int || version > currentVersion) {
      throw const FormatException('模型目录版本不受支持');
    }
    final providers = json['providers'];
    final models = json['models'];
    final selection = json['selection'];
    if (providers is! List || models is! List || selection is! Map) {
      throw const FormatException('模型目录结构无效');
    }
    return ProviderCatalog(
      version: version,
      providers: [
        for (final item in providers)
          if (item is Map)
            ProviderConfig.fromJson(Map<String, Object?>.from(item)),
      ],
      models: [
        for (final item in models)
          if (item is Map)
            ProviderModel.fromJson(Map<String, Object?>.from(item)),
      ],
      selection: ModelSelection.fromJson(Map<String, Object?>.from(selection)),
    );
  }

  /// 内置服务与模型的首次运行基线；迁移和空目录都从这里开始。
  static ProviderCatalog defaults() => ProviderCatalog(
    providers: [
      ProviderConfig(
        providerId: 'deepseek-api',
        displayName: 'DeepSeek',
        baseAddress: 'https://api.deepseek.com',
        protocol: ModelProtocol.chatCompletions,
        credentialRef: 'DEEPSEEK_API_KEY',
        modelProvider: 'deepseek',
      ),
      ProviderConfig(
        providerId: 'deepseek-anthropic',
        displayName: 'DeepSeek Messages',
        baseAddress: 'https://api.deepseek.com/anthropic/v1',
        protocol: ModelProtocol.messages,
        credentialRef: 'DEEPSEEK_API_KEY',
        modelProvider: 'deepseek',
      ),
    ],
    models: [
      ProviderModel(
        profileId: 'deepseek-chat',
        providerId: 'deepseek-api',
        modelId: 'deepseek-flash',
        displayName: 'DeepSeek Flash',
        contextWindowTokens: DeepSeekFlash.contextWindowTokens,
        maxOutputTokens: DeepSeekFlash.defaultOutputTokens,
        outputTokenLimit: DeepSeekFlash.outputTokenLimit,
      ),
      ProviderModel(
        profileId: 'deepseek',
        providerId: 'deepseek-anthropic',
        modelId: 'deepseek-flash',
        displayName: 'DeepSeek Flash (Messages)',
        contextWindowTokens: DeepSeekFlash.contextWindowTokens,
        maxOutputTokens: DeepSeekFlash.defaultOutputTokens,
        outputTokenLimit: DeepSeekFlash.outputTokenLimit,
      ),
    ],
    selection: const ModelSelection(defaultProfileId: 'deepseek-chat'),
  );

  /// 把旧固定三档与自定义配置归并为目录。
  ///
  /// 幂等性由调用方保证：只有目录不存在时才调用。迁移只做归并，不清空旧键，
  /// 因此失败后可以重试，也不会丢失用户已有会话引用的 profileId。
  static ProviderCatalog migrateFromLegacy({
    String? legacyProfileId,
    ModelProfile? legacyCustomProfile,
    Iterator<String> Function()? newProviderId,
  }) {
    final defaults = ProviderCatalog.defaults();
    var providers = [...defaults.providers];
    var models = [...defaults.models];

    final custom = legacyCustomProfile;
    if (custom != null) {
      final address = custom.endpoint.toString();
      providers = [
        ...providers,
        ProviderConfig(
          providerId: 'custom',
          displayName: '自定义服务',
          baseAddress: address,
          protocol: custom.protocol,
          credentialRef: 'MISSIONBOOK_CUSTOM_API_KEY',
          modelProvider: custom.provider,
        ),
      ];
      models = [
        ...models,
        ProviderModel(
          profileId: 'custom',
          providerId: 'custom',
          modelId: custom.model,
          contextWindowTokens: custom.contextWindowTokens,
          maxOutputTokens: custom.maxOutputTokens,
          outputTokenLimit: custom.outputTokenLimit,
          supportsImages: custom.supportsImages,
          reasoningEffort: custom.reasoningEffort,
        ),
      ];
    }

    final requested = legacyProfileId;
    final defaultId =
        requested != null && models.any((model) => model.profileId == requested)
        ? requested
        : defaults.selection.defaultProfileId;
    return ProviderCatalog(
      providers: providers,
      models: models,
      selection: ModelSelection(defaultProfileId: defaultId),
    );
  }

  /// 为新服务生成受控凭据引用；同一 providerId 始终得到同一引用。
  static String credentialRefFor(String providerId) {
    final normalized = providerId.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '_',
    );
    return 'MISSIONBOOK_PROVIDER_${normalized}_KEY';
  }
}

bool _readSupportsImages(Map<String, Object?> json) {
  final modalities = json['inputModalities'];
  if (modalities is List) {
    final values = modalities.whereType<String>().toSet();
    if (values.isNotEmpty) return values.contains('image');
  }
  return json['supportsImages'] != false;
}

String _readString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('字段 $key 缺失');
  }
  return value.trim();
}

int _readInt(Map<String, Object?> json, String key, {int? fallback}) {
  final value = json[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (fallback != null) return fallback;
  throw FormatException('字段 $key 必须是整数');
}

double _readDouble(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite) {
    throw FormatException('字段 $key 必须是有限数值');
  }
  return value.toDouble();
}

/// 读取模型声明的思考档位；值只能是字符串或 null（不思考不发送参数）。
Map<ReasoningEffort, String?> _readDeclaredEfforts(Object? raw) {
  if (raw is! Map) throw const FormatException('字段 reasoningEfforts 必须是对象');
  final declared = <ReasoningEffort, String?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) throw const FormatException('思考档位名称必须是字符串');
    final effort = ReasoningEffort.values
        .where((value) => value.name == key)
        .firstOrNull;
    if (effort == null) throw FormatException('未知思考档位：$key');
    final value = entry.value;
    if (value != null && value is! String) {
      throw const FormatException('思考档位的协议拼写必须是字符串');
    }
    declared[effort] = value as String?;
  }
  return declared;
}

T _readEnum<T extends Enum>(
  Map<String, Object?> json,
  String key,
  List<T> values,
) {
  final name = _readString(json, key);
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('字段 $key 的值无效');
}
