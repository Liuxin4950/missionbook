import '../../core/config/app_config.dart';

/// AI 助手朗读与语音通话的音色来源。
enum AssistantTtsSource {
  system(label: '系统语音', description: '使用当前设备内置语音引擎，离线可用、零延迟。'),
  deepseek(label: 'DeepSeek 语音', description: 'DeepSeek 官方高质量自然中文音色（海星 / 暗潮）。'),
  preset(
    label: '云端预设音色',
    description: '一键接入小米 MiMo、OpenAI、硅基流动 CosyVoice、阿里云百炼 Qwen-TTS。',
  ),
  openai(
    label: 'OpenAI 兼容接口',
    description: '接入任意 `/audio/speech` 服务（GPT-SoVITS、CosyVoice、Fish-Speech、Kokoro 等）。',
  ),
  custom(label: '自定义 HTTP 接口', description: '按 URL、请求体与 JSON 提取路径对接任意第三方 TTS 接口。');

  const AssistantTtsSource({required this.label, required this.description});

  final String label;
  final String description;

  static AssistantTtsSource parse(Object? raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) return value;
      }
    }
    return AssistantTtsSource.system;
  }
}

/// 单个可选音色元数据。
class AssistantTtsVoiceOption {
  const AssistantTtsVoiceOption({
    required this.id,
    required this.label,
    this.note,
  });

  final String id;
  final String label;
  final String? note;
}

/// 内置云端预设使用的协议族。
enum AssistantTtsPresetProtocol {
  openAiSpeech,
  mimoChatAudio,
  dashScopeMultimodal,
}

/// 内置云端 TTS 预设定义（单一来源，禁止页面层硬编码端点与音色列表）。
class AssistantTtsPreset {
  const AssistantTtsPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.protocol,
    required this.endpoint,
    required this.defaultModel,
    required this.voices,
    this.supportsInstructions = false,
    this.instructionHint,
    this.allowCustomVoice = true,
    this.customVoiceHint,
  });

  final String id;
  final String name;
  final String description;
  final AssistantTtsPresetProtocol protocol;
  final String endpoint;
  final String defaultModel;
  final List<AssistantTtsVoiceOption> voices;
  final bool supportsInstructions;
  final String? instructionHint;
  final bool allowCustomVoice;
  final String? customVoiceHint;

  String get credentialRef => AppStorageKeys.ttsPresetApiKeyRef(id);
  String get defaultVoice => voices.first.id;
}

/// DeepSeek 官方 TTS 音色列表。
const deepSeekTtsVoices = <AssistantTtsVoiceOption>[
  AssistantTtsVoiceOption(id: 'stella', label: '海星（Stella）', note: '自然亲和女声'),
  AssistantTtsVoiceOption(id: 'tide', label: '暗潮（Tide）', note: '沉稳清晰男声'),
];

/// 内置云端音色预设目录。
const assistantTtsPresets = <AssistantTtsPreset>[
  AssistantTtsPreset(
    id: 'mimo',
    name: '小米 MiMo',
    description: '高表现力中文与双语语音，支持用自然语言控制说话语气与情感。',
    protocol: AssistantTtsPresetProtocol.mimoChatAudio,
    endpoint: 'https://api.xiaomimimo.com/v1/chat/completions',
    defaultModel: 'mimo-v2.5-tts',
    voices: [
      AssistantTtsVoiceOption(id: 'mimo_default', label: 'MiMo 默认', note: '自然均衡'),
      AssistantTtsVoiceOption(id: 'bintang', label: '冰糖', note: '清甜活泼女声'),
      AssistantTtsVoiceOption(id: 'moli', label: '茉莉', note: '温柔知性女声'),
      AssistantTtsVoiceOption(id: 'suda', label: '苏打', note: '清爽青年音'),
      AssistantTtsVoiceOption(id: 'baihua', label: '白桦', note: '沉稳叙述男声'),
      AssistantTtsVoiceOption(id: 'default_zh', label: '中文通用'),
      AssistantTtsVoiceOption(id: 'default_en', label: '英文通用'),
      AssistantTtsVoiceOption(id: 'Mia', label: 'Mia', note: '英文女声'),
      AssistantTtsVoiceOption(id: 'Chloe', label: 'Chloe', note: '英文女声'),
      AssistantTtsVoiceOption(id: 'Milo', label: 'Milo', note: '英文男声'),
      AssistantTtsVoiceOption(id: 'Dean', label: 'Dean', note: '英文男声'),
    ],
    supportsInstructions: true,
    instructionHint: '可选风格，如：温柔一点、开心轻快、悄悄话、播音腔',
  ),
  AssistantTtsPreset(
    id: 'openai',
    name: 'OpenAI',
    description: 'OpenAI 官方多语种自然语音（gpt-4o-mini-tts），支持风格指令。',
    protocol: AssistantTtsPresetProtocol.openAiSpeech,
    endpoint: 'https://api.openai.com/v1/audio/speech',
    defaultModel: 'gpt-4o-mini-tts',
    voices: [
      AssistantTtsVoiceOption(id: 'coral', label: 'Coral', note: '温暖清晰'),
      AssistantTtsVoiceOption(id: 'nova', label: 'Nova', note: '明快女声'),
      AssistantTtsVoiceOption(id: 'shimmer', label: 'Shimmer', note: '柔和女声'),
      AssistantTtsVoiceOption(id: 'sage', label: 'Sage', note: '克制知性'),
      AssistantTtsVoiceOption(id: 'alloy', label: 'Alloy', note: '中性平衡'),
      AssistantTtsVoiceOption(id: 'ash', label: 'Ash', note: '沉稳男声'),
      AssistantTtsVoiceOption(id: 'ballad', label: 'Ballad', note: '抒情叙述'),
      AssistantTtsVoiceOption(id: 'echo', label: 'Echo', note: '清晰男声'),
      AssistantTtsVoiceOption(id: 'fable', label: 'Fable', note: '故事感'),
      AssistantTtsVoiceOption(id: 'onyx', label: 'Onyx', note: '低沉磁性'),
      AssistantTtsVoiceOption(id: 'verse', label: 'Verse', note: '表达力强'),
    ],
    supportsInstructions: true,
    instructionHint: '可选朗读风格，如：语气温和、节奏从容',
  ),
  AssistantTtsPreset(
    id: 'siliconflow',
    name: '硅基流动 CosyVoice',
    description: '性价比极高的中文语音合成，支持填写账号自建复刻音色 URI。',
    protocol: AssistantTtsPresetProtocol.openAiSpeech,
    endpoint: 'https://api.siliconflow.cn/v1/audio/speech',
    defaultModel: 'FunAudioLLM/CosyVoice2-0.5B',
    voices: [
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:claire',
        label: 'Claire',
        note: '温柔女声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:diana',
        label: 'Diana',
        note: '欢快女声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:anna',
        label: 'Anna',
        note: '沉稳女声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:bella',
        label: 'Bella',
        note: '活泼女声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:alex',
        label: 'Alex',
        note: '沉稳男声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:benjamin',
        label: 'Benjamin',
        note: '低沉男声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:charles',
        label: 'Charles',
        note: '磁性男声',
      ),
      AssistantTtsVoiceOption(
        id: 'FunAudioLLM/CosyVoice2-0.5B:david',
        label: 'David',
        note: '明快男声',
      ),
    ],
    customVoiceHint: '可填自定义音色 URI（如 speech:my-voice:...）',
  ),
  AssistantTtsPreset(
    id: 'dashscope',
    name: '阿里云百炼 Qwen-TTS',
    description: '通义千问 Qwen3-TTS 中文及方言/双语自然人声。',
    protocol: AssistantTtsPresetProtocol.dashScopeMultimodal,
    endpoint:
        'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation',
    defaultModel: 'qwen3-tts-flash',
    voices: [
      AssistantTtsVoiceOption(id: 'Cherry', label: '芊悦（Cherry）', note: '阳光自然女声'),
      AssistantTtsVoiceOption(id: 'Ethan', label: '晨煦（Ethan）', note: '标准温暖男声'),
      AssistantTtsVoiceOption(id: 'Serena', label: '苏瑶（Serena）', note: '温和女声'),
      AssistantTtsVoiceOption(id: 'Chelsie', label: '千雪（Chelsie）', note: '二次元感女声'),
      AssistantTtsVoiceOption(
        id: 'Jennifer',
        label: '詹妮弗（Jennifer）',
        note: '电影感女声',
      ),
      AssistantTtsVoiceOption(id: 'Ryan', label: '甜茶（Ryan）', note: '生动男声'),
    ],
  ),
];

AssistantTtsPreset findAssistantTtsPreset(String id) {
  for (final preset in assistantTtsPresets) {
    if (preset.id == id) return preset;
  }
  return assistantTtsPresets.first;
}

/// 朗读与语音通话共用音色设置（仅保存非敏感参数；凭据独立存放于安全存储）。
class AssistantTtsSettings {
  const AssistantTtsSettings({
    this.source = AssistantTtsSource.system,
    this.systemVoiceName = '',
    this.deepSeekVoice = 'stella',
    this.reuseDeepSeekModelKey = false,
    this.presetId = 'mimo',
    this.presetModel = '',
    this.presetVoice = '',
    this.presetInstructions = '',
    this.openAiBaseUrl = '',
    this.openAiModel = 'gpt-4o-mini-tts',
    this.openAiVoice = 'coral',
    this.openAiInstructions = '',
    this.customUrl = '',
    this.customMethod = 'POST',
    this.customBody = '{"input": "{text}"}',
    this.customContentType = 'application/json',
    this.customField = '',
    this.fallbackToSystem = true,
  });

  final AssistantTtsSource source;
  final String systemVoiceName;
  final String deepSeekVoice;

  /// 是否允许 DeepSeek 语音在未单配 TTS Key 时复用已配置的 DeepSeek 模型 Key（需用户显式开启）。
  final bool reuseDeepSeekModelKey;

  final String presetId;
  final String presetModel;
  final String presetVoice;
  final String presetInstructions;

  final String openAiBaseUrl;
  final String openAiModel;
  final String openAiVoice;
  final String openAiInstructions;

  final String customUrl;
  final String customMethod;
  final String customBody;
  final String customContentType;
  final String customField;

  /// 外部音色请求失败时自动回退到系统语音朗读，保证对话与通话不中断。
  final bool fallbackToSystem;

  AssistantTtsPreset get preset => findAssistantTtsPreset(presetId);

  String get effectiveDeepSeekVoice =>
      deepSeekVoice.trim().isEmpty ? 'stella' : deepSeekVoice.trim();

  String get effectivePresetModel =>
      presetModel.trim().isEmpty ? preset.defaultModel : presetModel.trim();

  String get effectivePresetVoice =>
      presetVoice.trim().isEmpty ? preset.defaultVoice : presetVoice.trim();

  /// 当前来源对应的独立安全存储凭据引用；系统语音无需凭据返回 null。
  String? get activeCredentialRef => switch (source) {
    AssistantTtsSource.system => null,
    AssistantTtsSource.deepseek => AppStorageKeys.ttsDeepSeekApiKeyRef,
    AssistantTtsSource.preset => preset.credentialRef,
    AssistantTtsSource.openai => AppStorageKeys.ttsOpenAiApiKeyRef,
    AssistantTtsSource.custom => AppStorageKeys.ttsCustomHeadersRef,
  };

  /// OpenAI 兼容服务指向本机回环地址时允许免 API Key。
  bool get openAiAllowsAnonymous {
    final uri = Uri.tryParse(openAiBaseUrl.trim());
    return uri != null && AppRuntimeConfig.isLoopbackHost(uri.host);
  }

  /// 当前来源在设置页展示的简短摘要。
  String get summaryLabel => switch (source) {
    AssistantTtsSource.system =>
      systemVoiceName.trim().isEmpty ? '系统默认语音' : '系统语音 · ${systemVoiceName.trim()}',
    AssistantTtsSource.deepseek => () {
      final voice = deepSeekTtsVoices
          .where((v) => v.id == effectiveDeepSeekVoice)
          .firstOrNull;
      return 'DeepSeek · ${voice?.label ?? effectiveDeepSeekVoice}';
    }(),
    AssistantTtsSource.preset => () {
      final current = preset;
      final voiceId = effectivePresetVoice;
      final option = current.voices.where((v) => v.id == voiceId).firstOrNull;
      return '${current.name} · ${option?.label ?? voiceId}';
    }(),
    AssistantTtsSource.openai =>
      openAiVoice.trim().isEmpty
          ? 'OpenAI 兼容'
          : 'OpenAI 兼容 · ${openAiVoice.trim()}',
    AssistantTtsSource.custom => '自定义 HTTP 语音',
  };

  void validate() {
    switch (source) {
      case AssistantTtsSource.system:
        if (systemVoiceName.runes.length > 160) {
          throw ArgumentError('系统音色名称过长');
        }
      case AssistantTtsSource.deepseek:
        if (effectiveDeepSeekVoice.runes.length > 64) {
          throw ArgumentError('DeepSeek 音色标识无效');
        }
      case AssistantTtsSource.preset:
        if (effectivePresetModel.isEmpty || effectivePresetModel.length > 120) {
          throw ArgumentError('请填写有效的预设模型名称');
        }
        if (effectivePresetVoice.isEmpty || effectivePresetVoice.length > 200) {
          throw ArgumentError('请选择或填写有效的音色名称');
        }
        if (presetInstructions.runes.length > 240) {
          throw ArgumentError('风格指令最多 240 字');
        }
      case AssistantTtsSource.openai:
        final uri = Uri.tryParse(openAiBaseUrl.trim());
        if (!AppRuntimeConfig.isSecureEndpointUri(uri)) {
          throw ArgumentError(
            '接口地址需为完整 HTTPS 地址（本机回环允许 HTTP），且不能包含账号、查询参数或片段',
          );
        }
        if (openAiModel.trim().isEmpty || openAiModel.trim().length > 120) {
          throw ArgumentError('请填写 TTS 模型名称');
        }
        if (openAiVoice.trim().isEmpty || openAiVoice.trim().length > 200) {
          throw ArgumentError('请填写音色名称');
        }
        if (openAiInstructions.runes.length > 240) {
          throw ArgumentError('风格指令最多 240 字');
        }
      case AssistantTtsSource.custom:
        final sampleUrl = customUrl.trim().replaceAll('{text}', 'sample');
        final uri = Uri.tryParse(sampleUrl);
        if (!AppRuntimeConfig.isSecureEndpointUri(
          uri,
          rejectQueryAndFragment: false,
        )) {
          throw ArgumentError('自定义接口地址需为完整 HTTPS 地址（本机回环允许 HTTP）');
        }
        final method = customMethod.trim().toUpperCase();
        if (method != 'POST' && method != 'GET') {
          throw ArgumentError('自定义接口仅支持 POST 或 GET 方法');
        }
        if (method == 'GET' && !customUrl.contains('{text}')) {
          throw ArgumentError('GET 请求地址需包含 {text} 占位符');
        }
        if (customField.trim().length > 120) {
          throw ArgumentError('JSON 字段路径过长');
        }
    }
  }

  AssistantTtsSettings copyWith({
    AssistantTtsSource? source,
    String? systemVoiceName,
    String? deepSeekVoice,
    bool? reuseDeepSeekModelKey,
    String? presetId,
    String? presetModel,
    String? presetVoice,
    String? presetInstructions,
    String? openAiBaseUrl,
    String? openAiModel,
    String? openAiVoice,
    String? openAiInstructions,
    String? customUrl,
    String? customMethod,
    String? customBody,
    String? customContentType,
    String? customField,
    bool? fallbackToSystem,
  }) => AssistantTtsSettings(
    source: source ?? this.source,
    systemVoiceName: systemVoiceName ?? this.systemVoiceName,
    deepSeekVoice: deepSeekVoice ?? this.deepSeekVoice,
    reuseDeepSeekModelKey: reuseDeepSeekModelKey ?? this.reuseDeepSeekModelKey,
    presetId: presetId ?? this.presetId,
    presetModel: presetModel ?? this.presetModel,
    presetVoice: presetVoice ?? this.presetVoice,
    presetInstructions: presetInstructions ?? this.presetInstructions,
    openAiBaseUrl: openAiBaseUrl ?? this.openAiBaseUrl,
    openAiModel: openAiModel ?? this.openAiModel,
    openAiVoice: openAiVoice ?? this.openAiVoice,
    openAiInstructions: openAiInstructions ?? this.openAiInstructions,
    customUrl: customUrl ?? this.customUrl,
    customMethod: customMethod ?? this.customMethod,
    customBody: customBody ?? this.customBody,
    customContentType: customContentType ?? this.customContentType,
    customField: customField ?? this.customField,
    fallbackToSystem: fallbackToSystem ?? this.fallbackToSystem,
  );

  Map<String, Object?> toJson() => {
    'source': source.name,
    'systemVoiceName': systemVoiceName.trim(),
    'deepSeekVoice': effectiveDeepSeekVoice,
    'reuseDeepSeekModelKey': reuseDeepSeekModelKey,
    'presetId': preset.id,
    'presetModel': presetModel.trim(),
    'presetVoice': presetVoice.trim(),
    'presetInstructions': presetInstructions.trim(),
    'openAiBaseUrl': openAiBaseUrl.trim(),
    'openAiModel': openAiModel.trim(),
    'openAiVoice': openAiVoice.trim(),
    'openAiInstructions': openAiInstructions.trim(),
    'customUrl': customUrl.trim(),
    'customMethod': customMethod.trim().toUpperCase() == 'GET' ? 'GET' : 'POST',
    'customBody': customBody,
    'customContentType': customContentType.trim().isEmpty
        ? 'application/json'
        : customContentType.trim(),
    'customField': customField.trim(),
    'fallbackToSystem': fallbackToSystem,
  };

  factory AssistantTtsSettings.fromJson(Object? raw) {
    if (raw is! Map) return const AssistantTtsSettings();
    String str(String key, [String fallback = '']) {
      final value = raw[key];
      return value is String ? value : fallback;
    }

    final parsed = AssistantTtsSettings(
      source: AssistantTtsSource.parse(raw['source']),
      systemVoiceName: str('systemVoiceName'),
      deepSeekVoice: str('deepSeekVoice', 'stella'),
      reuseDeepSeekModelKey: raw['reuseDeepSeekModelKey'] == true,
      presetId: str('presetId', 'mimo'),
      presetModel: str('presetModel'),
      presetVoice: str('presetVoice'),
      presetInstructions: str('presetInstructions'),
      openAiBaseUrl: str('openAiBaseUrl'),
      openAiModel: str('openAiModel', 'gpt-4o-mini-tts'),
      openAiVoice: str('openAiVoice', 'coral'),
      openAiInstructions: str('openAiInstructions'),
      customUrl: str('customUrl'),
      customMethod: str('customMethod', 'POST').toUpperCase() == 'GET'
          ? 'GET'
          : 'POST',
      customBody: str('customBody', '{"input": "{text}"}'),
      customContentType: str('customContentType', 'application/json'),
      customField: str('customField'),
      fallbackToSystem: raw['fallbackToSystem'] != false,
    );
    try {
      parsed.validate();
      return parsed;
    } on ArgumentError {
      return const AssistantTtsSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AssistantTtsSettings &&
          source == other.source &&
          systemVoiceName == other.systemVoiceName &&
          deepSeekVoice == other.deepSeekVoice &&
          reuseDeepSeekModelKey == other.reuseDeepSeekModelKey &&
          presetId == other.presetId &&
          presetModel == other.presetModel &&
          presetVoice == other.presetVoice &&
          presetInstructions == other.presetInstructions &&
          openAiBaseUrl == other.openAiBaseUrl &&
          openAiModel == other.openAiModel &&
          openAiVoice == other.openAiVoice &&
          openAiInstructions == other.openAiInstructions &&
          customUrl == other.customUrl &&
          customMethod == other.customMethod &&
          customBody == other.customBody &&
          customContentType == other.customContentType &&
          customField == other.customField &&
          fallbackToSystem == other.fallbackToSystem;

  @override
  int get hashCode => Object.hash(
    source,
    systemVoiceName,
    deepSeekVoice,
    reuseDeepSeekModelKey,
    presetId,
    presetModel,
    presetVoice,
    presetInstructions,
    openAiBaseUrl,
    openAiModel,
    openAiVoice,
    openAiInstructions,
    customUrl,
    customMethod,
    customBody,
    customContentType,
    customField,
    fallbackToSystem,
  );
}
