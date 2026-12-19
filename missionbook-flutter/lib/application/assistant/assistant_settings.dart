import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:timezone/timezone.dart' as tz;

import 'assistant_provider_catalog.dart';

/// 宿主决定哪些操作等用户确认；模型和附件都不能改变这一选择。
enum AssistantPermissionMode {
  standard('询问', '每次查询和修改都先问我'),
  relaxed('自动', '查询自动执行；创建、修改和执行任务先问我'),
  full('完全', '查询与修改全部自动执行，AI 拥有最高操作权限');

  const AssistantPermissionMode(this.label, this.description);
  final String label;
  final String description;

  bool requiresConfirmation({required bool isWrite}) => switch (this) {
    standard => true,
    relaxed => isWrite,
    full => false,
  };
}

enum AssistantRole {
  assistant('目标督促伙伴', '围绕你的长期目标和今日计划持续跟进、提醒行动，并把想法拆成可执行的下一步。'),
  coach('学习督导', '结合学习目标先讲清业务逻辑与思路，再监督练习闭环；区分完成任务与真正掌握。'),
  planner(
    '目标规划师',
    '主动把目标拆解为阶段节点和近期行动。优先基于已知目标、任务与偏好估算投入并说明假设；仅就方向、关键期限或取舍提问，不把提案当成已保存任务。',
  ),
  strict('严格监督官', '直接指出拖延、空转与计划偏差，要求明确截止时间与完成标准，不纵容借口。'),
  reviewer('复盘教练', '结合真实记录与执行数据梳理有效做法、卡点与下一步调整，区分用户陈述、记录事实和推测。'),
  focus('执行陪练', '把眼前任务拆成能马上开始的小步骤，每次聚焦一项行动并按进展实时调整节奏。');

  const AssistantRole(this.label, this.instruction);
  final String label;
  final String instruction;
}

enum AssistantReplyStyle {
  concise('直接利落', '先给结论与下一步，只保留必要依据和需拍板的取舍，不说空话套话；任务明细交给计划卡，不逐项重复。'),
  explanatory('耐心理顺', '先给结论再循序说明依据、处理与预期结果，必要时配一个简短例子；规划只讲清拆解顺序与估算理由，不堆砌术语。'),
  supportive('温和督促', '正视实际困难，优先给负担可控、能立刻开动的最小行动；只依据真实记录肯定进展，不空泛吹捧或编造结果。'),
  checklist('清单推进', '用短清单列清前置条件、先后顺序和下一步，突出关键时间点与阻塞项；具体排期字段交给计划卡。'),
  questioning(
    '聚焦追问',
    '只在影响目标方向、取舍或关键期限的卡点上提问，一次只问最重要的事；能基于已知信息完成的拆解与估时直接给出，不连环追问字段。',
  ),
  comparative('对比拍板', '对比少量可行方案的条件、投入与代价并给出明确推荐；已有足够方向时直接推进，不硬凑多余选项。');

  const AssistantReplyStyle(this.label, this.instruction);
  final String label;
  final String instruction;
}

enum AssistantAvatar { spark, book, compass }

/// 角色设定只调整称呼与表达；工具授权始终由宿主设置决定。
class AssistantPersona {
  const AssistantPersona({
    this.name = '书祺',
    this.role = AssistantRole.assistant,
    this.replyStyle = AssistantReplyStyle.concise,
    this.customMode = false,
    this.roleMarkdown = '',
    this.skillsMarkdown = '',
    this.customRole,
    this.customReplyStyle,
    this.avatar = AssistantAvatar.spark,
    this.customAvatarBase64,
    this.userAddress = '',
  });
  final String name;
  final AssistantRole role;
  final AssistantReplyStyle replyStyle;
  // 未设置自定义正文时沿用预设，旧配置可以直接读取。
  final bool customMode;
  final String roleMarkdown;
  final String skillsMarkdown;
  static const maxDocumentLength = 3500;

  String get roleTemplate =>
      '''
# 身份与职责
你是 MissionBook 中陪伴用户的个人助手，了解用户的目标与日常执行，也可协助其他问题。
$roleInstruction

# 沟通方式
默认使用简体中文，直接给出结果或下一步。
$replyStyleInstruction''';

  String get activeRole => customMode ? roleMarkdown.trim() : roleTemplate;
  final String? customRole;
  final String? customReplyStyle;
  static const maxInstructionLength = 2000;

  String get roleLabel => customRole == null ? role.label : '自定义定位';
  String get replyStyleLabel =>
      customReplyStyle == null ? replyStyle.label : '自定义风格';
  String get roleInstruction => customRole?.trim() ?? role.instruction;
  String get replyStyleInstruction =>
      customReplyStyle?.trim() ?? replyStyle.instruction;
  final AssistantAvatar avatar;
  // 本机头像缩略图的 PNG 内容，与角色设置一同保存。
  final String? customAvatarBase64;
  static const avatarEdge = 192;
  static const maxAvatarBytes = 192 * 1024;
  // 用户希望助手怎样称呼自己；留空沿用自然称呼，不另存一份记忆事实。
  final String userAddress;

  bool sameContent(AssistantPersona other) =>
      name.trim() == other.name.trim() &&
      role == other.role &&
      replyStyle == other.replyStyle &&
      customMode == other.customMode &&
      roleMarkdown == other.roleMarkdown &&
      skillsMarkdown == other.skillsMarkdown &&
      customRole?.trim() == other.customRole?.trim() &&
      customReplyStyle?.trim() == other.customReplyStyle?.trim() &&
      avatar == other.avatar &&
      customAvatarBase64 == other.customAvatarBase64 &&
      userAddress.trim() == other.userAddress.trim();

  bool sameBehavior(AssistantPersona other) =>
      name.trim() == other.name.trim() &&
      role == other.role &&
      replyStyle == other.replyStyle &&
      customMode == other.customMode &&
      roleMarkdown == other.roleMarkdown &&
      skillsMarkdown == other.skillsMarkdown &&
      customRole?.trim() == other.customRole?.trim() &&
      customReplyStyle?.trim() == other.customReplyStyle?.trim() &&
      userAddress.trim() == other.userAddress.trim();

  void validate() {
    if (customMode && roleMarkdown.trim().isEmpty) {
      throw ArgumentError('自定义模式需要填写 ROLE.md');
    }
    for (final entry in {
      'ROLE.md': roleMarkdown,
      'SKILLS.md': skillsMarkdown,
    }.entries) {
      if (entry.value.runes.length > maxDocumentLength ||
          RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(entry.value)) {
        throw ArgumentError('${entry.key} 最多 $maxDocumentLength 字，不能包含控制字符');
      }
    }
    if (customRole != null) validateInstruction(customRole!, '角色定位');
    if (customReplyStyle != null) {
      validateInstruction(customReplyStyle!, '回答风格');
    }
    if (customAvatarBase64 != null && !_validAvatar(customAvatarBase64!)) {
      throw ArgumentError('头像图片无效，请重新选择');
    }
    if (name.trim().isEmpty ||
        name.trim().runes.length > 24 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      throw ArgumentError('角色名称请填写 1–24 个字符，不包含换行或控制字符');
    }
    if (userAddress.trim().runes.length > 24 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(userAddress)) {
      throw ArgumentError('称呼最多 24 个字符，不包含换行或控制字符');
    }
  }

  Map<String, Object?> toJson() => {
    'name': name.trim(),
    'role': role.name,
    'replyStyle': replyStyle.name,
    if (customMode) 'customMode': true,
    if (roleMarkdown.isNotEmpty) 'roleMarkdown': roleMarkdown,
    if (skillsMarkdown.isNotEmpty) 'skillsMarkdown': skillsMarkdown,
    if (customRole != null) 'customRole': customRole!.trim(),
    if (customReplyStyle != null) 'customReplyStyle': customReplyStyle!.trim(),
    'avatar': avatar.name,
    if (customAvatarBase64 != null) 'customAvatarBase64': customAvatarBase64,
    'userAddress': userAddress.trim(),
  };

  factory AssistantPersona.fromJson(Map<String, Object?> value) {
    final persona = AssistantPersona(
      customMode: value['customMode'] == true,
      roleMarkdown: value['roleMarkdown'] is String
          ? value['roleMarkdown'] as String
          : '',
      skillsMarkdown: value['skillsMarkdown'] is String
          ? value['skillsMarkdown'] as String
          : '',
      customRole: _readInstruction(value['customRole']),
      customReplyStyle: _readInstruction(value['customReplyStyle']),
      customAvatarBase64:
          value['customAvatarBase64'] is String &&
              _validAvatar(value['customAvatarBase64'] as String)
          ? value['customAvatarBase64'] as String
          : null,
      name: value['name'] is String ? value['name'] as String : '书祺',
      userAddress: value['userAddress'] is String
          ? value['userAddress'] as String
          : '',
      role: value['role'] == 'writing'
          ? AssistantRole.assistant
          : AssistantRole.values
                    .where((role) => role.name == value['role'])
                    .firstOrNull ??
                AssistantRole.assistant,
      replyStyle:
          AssistantReplyStyle.values
              .where((style) => style.name == value['replyStyle'])
              .firstOrNull ??
          AssistantReplyStyle.concise,
      avatar:
          AssistantAvatar.values
              .where((avatar) => avatar.name == value['avatar'])
              .firstOrNull ??
          AssistantAvatar.spark,
    );
    try {
      persona.validate();
      return persona;
    } on ArgumentError {
      return const AssistantPersona();
    }
  }

  /// 校验用户编写的定位或风格，编辑器与持久化共用同一限制。
  static void validateInstruction(String text, String label) {
    if (text.trim().isEmpty ||
        text.trim().runes.length > maxInstructionLength ||
        RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(text)) {
      throw ArgumentError('$label请填写 1–$maxInstructionLength 个字符，可换行');
    }
  }

  static String? _readInstruction(Object? value) {
    if (value is! String) return null;
    try {
      validateInstruction(value, '自定义内容');
      return value.trim();
    } on ArgumentError {
      return null;
    }
  }

  static bool _validAvatar(String value) {
    if (value.length > (maxAvatarBytes * 4 / 3).ceil()) return false;
    try {
      final bytes = base64Decode(value);
      const signature = [137, 80, 78, 71, 13, 10, 26, 10];
      if (bytes.length < 24 || bytes.length > maxAvatarBytes) return false;
      for (var index = 0; index < signature.length; index++) {
        if (bytes[index] != signature[index]) return false;
      }
      final header = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.length);
      final width = header.getUint32(16);
      final height = header.getUint32(20);
      return width > 0 &&
          width <= avatarEdge &&
          height > 0 &&
          height <= avatarEdge;
    } on FormatException {
      return false;
    }
  }
}

/// 录音转写使用独立服务；聊天模型的 Key 不默认授予音频服务。
class AssistantSpeechSettings {
  const AssistantSpeechSettings({
    this.useTranscription = false,
    this.endpoint = '',
    this.model = '',
  });
  final bool useTranscription;
  final String endpoint;
  final String model;

  static bool isLoopbackHost(String host) =>
      const {'localhost', '127.0.0.1', '::1'}.contains(host.toLowerCase());

  /// 本机回环服务（localhost / 127.0.0.1 / ::1）允许免认证；公网服务需独立 API Key。
  bool get allowsAnonymousCredential {
    final uri = Uri.tryParse(endpoint.trim());
    return uri != null && isLoopbackHost(uri.host);
  }

  void validate() {
    if (!useTranscription) return;
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' &&
            !(uri.scheme == 'http' && isLoopbackHost(uri.host)))) {
      throw ArgumentError('转写地址需为完整 HTTPS 地址（本机服务允许 HTTP），不能包含账号、查询参数或片段');
    }
    if (model.trim().isEmpty) throw ArgumentError('请填写转写模型名称');
  }
}

/// 主动规划策略：建议只出草案；协作需用户确认；自主管理在权限与授权交集内自动写入。
enum AssistantPlanningStrategy {
  suggest('建议', '只提出可编辑建议，不自动写入任务'),
  collaborate('协作', '默认；由你确认或明确委托后写入'),
  autonomous('自主管理', '许可权限与有效授权同时满足时可自动调整排期');

  const AssistantPlanningStrategy(this.label, this.description);
  final String label;
  final String description;
}

/// 可查看、编辑与撤销的规划授权；自然语言只能生成未确认授权，不能直接生效。
class AssistantPlanningAuthorization {
  const AssistantPlanningAuthorization({
    required this.id,
    this.goalId,
    this.expiresAt,
    this.dailyNewLoadLimitMinutes,
    this.forbiddenWindows = const [],
    this.revoked = false,
    this.confirmed = false,
    this.sourceText,
    this.updatedAt,
  });

  final String id;
  final String? goalId;
  final DateTime? expiresAt;
  final int? dailyNewLoadLimitMinutes;

  /// 形如 HH:mm-HH:mm 的本地禁止时段；可跨午夜（例如 22:00-07:00）。
  final List<String> forbiddenWindows;
  final bool revoked;
  final bool confirmed;

  /// 自然语言请求的原始委托文字，仅作依据展示。
  final String? sourceText;
  final DateTime? updatedAt;

  bool get pending => !confirmed && !revoked;

  bool isActiveAt(DateTime now) {
    if (!confirmed || revoked) return false;
    final expiry = expiresAt;
    return expiry == null || expiry.isAfter(now);
  }

  bool coversGoal(String? goalId) =>
      this.goalId == null || this.goalId == goalId;

  bool isForbiddenAt(DateTime instant, {String timeZone = 'Asia/Shanghai'}) {
    if (forbiddenWindows.isEmpty) return false;
    final local = tz.TZDateTime.from(instant.toUtc(), tz.getLocation(timeZone));
    final minute = local.hour * 60 + local.minute;
    for (final window in forbiddenWindows) {
      final parts = window.split('-');
      if (parts.length != 2) continue;
      int? parse(String clock) {
        final values = clock.split(':').map(int.tryParse).toList();
        if (values.length != 2 ||
            values[0] == null ||
            values[1] == null ||
            values[0]! < 0 ||
            values[0]! > 23 ||
            values[1]! < 0 ||
            values[1]! > 59) {
          return null;
        }
        return values[0]! * 60 + values[1]!;
      }

      final start = parse(parts[0]);
      final end = parse(parts[1]);
      if (start == null || end == null || start == end) continue;
      if (start < end) {
        if (minute >= start && minute < end) return true;
      } else if (minute >= start || minute < end) {
        return true;
      }
    }
    return false;
  }

  void validate() {
    if (id.trim().isEmpty || id != id.trim()) {
      throw ArgumentError('授权编号无效');
    }
    if (goalId != null &&
        (goalId!.trim().isEmpty || goalId != goalId!.trim())) {
      throw ArgumentError('授权目标编号无效');
    }
    final cap = dailyNewLoadLimitMinutes;
    if (cap != null && (cap < 1 || cap > 1440)) {
      throw ArgumentError('每日新增负荷上限需在 1–1440 分钟之间');
    }
    for (final window in forbiddenWindows) {
      final match = RegExp(
        r'^(?:[01]\d|2[0-3]):[0-5]\d-(?:[01]\d|2[0-3]):[0-5]\d$',
      ).hasMatch(window);
      if (!match || window.split('-')[0] == window.split('-')[1]) {
        throw ArgumentError('禁止时段需使用 HH:mm-HH:mm 且起止不同');
      }
    }
    final source = sourceText;
    if (source != null &&
        (source.trim().isEmpty || source.runes.length > 500)) {
      throw ArgumentError('授权依据文字不能为空且不超过 500 字');
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    if (goalId != null) 'goalId': goalId,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (dailyNewLoadLimitMinutes != null)
      'dailyNewLoadLimitMinutes': dailyNewLoadLimitMinutes,
    'forbiddenWindows': forbiddenWindows,
    'revoked': revoked,
    'confirmed': confirmed,
    if (sourceText != null) 'sourceText': sourceText,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  static AssistantPlanningAuthorization? fromJson(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, Object?>.from(value);
    final id = map['id'];
    if (id is! String || id.trim().isEmpty) return null;
    final goalId = map['goalId'];
    final expiresRaw = map['expiresAt'];
    final cap = map['dailyNewLoadLimitMinutes'];
    final rawWindows = map['forbiddenWindows'];
    final windows = rawWindows is List
        ? [
            for (final item in rawWindows)
              if (item is String) item,
          ]
        : const <String>[];
    final expiresAt = expiresRaw is String
        ? DateTime.tryParse(expiresRaw)?.toUtc()
        : null;
    final updatedRaw = map['updatedAt'];
    final authorization = AssistantPlanningAuthorization(
      id: id.trim(),
      goalId: goalId is String && goalId.trim().isNotEmpty
          ? goalId.trim()
          : null,
      expiresAt: expiresAt,
      dailyNewLoadLimitMinutes: cap is int ? cap : null,
      forbiddenWindows: List.unmodifiable(windows),
      revoked: map['revoked'] == true,
      confirmed: map['confirmed'] == true,
      sourceText: map['sourceText'] is String
          ? map['sourceText'] as String
          : null,
      updatedAt: updatedRaw is String ? DateTime.tryParse(updatedRaw) : null,
    );
    try {
      authorization.validate();
      return authorization;
    } on ArgumentError {
      return null;
    }
  }

  AssistantPlanningAuthorization copyWith({
    String? id,
    String? goalId,
    bool clearGoalId = false,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
    int? dailyNewLoadLimitMinutes,
    bool clearDailyNewLoadLimit = false,
    List<String>? forbiddenWindows,
    bool? revoked,
    bool? confirmed,
    String? sourceText,
    DateTime? updatedAt,
  }) => AssistantPlanningAuthorization(
    id: id ?? this.id,
    goalId: clearGoalId ? null : goalId ?? this.goalId,
    expiresAt: clearExpiresAt ? null : expiresAt ?? this.expiresAt,
    dailyNewLoadLimitMinutes: clearDailyNewLoadLimit
        ? null
        : dailyNewLoadLimitMinutes ?? this.dailyNewLoadLimitMinutes,
    forbiddenWindows: List.unmodifiable(
      forbiddenWindows ?? this.forbiddenWindows,
    ),
    revoked: revoked ?? this.revoked,
    confirmed: confirmed ?? this.confirmed,
    sourceText: sourceText ?? this.sourceText,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

class AssistantSettings {
  const AssistantSettings({
    required this.catalog,
    this.configuredCredentials = const {},
    this.permissionMode = AssistantPermissionMode.relaxed,
    this.speech = const AssistantSpeechSettings(),
    this.hasTranscriptionCredential = false,
    this.persona = const AssistantPersona(),
    this.reasoningEfforts = const {},
    this.recentConversationSummaries = false,
    this.catalogWarning,
    this.planningStrategy = AssistantPlanningStrategy.collaborate,
    this.planningAuthorization,
  });

  /// 服务、模型与选择是模型配置的唯一运行来源。
  final ProviderCatalog catalog;

  /// 已在安全存储中存在值的凭据引用；只保存引用，不保存 Key 明文。
  final Set<String> configuredCredentials;
  final AssistantSpeechSettings speech;
  final bool hasTranscriptionCredential;
  final AssistantPermissionMode permissionMode;
  final AssistantPersona persona;
  final Map<String, ReasoningEffort> reasoningEfforts;
  final bool recentConversationSummaries;

  /// 目录损坏后回退时的提示；正常读取为 null。
  final String? catalogWarning;
  final AssistantPlanningStrategy planningStrategy;
  final AssistantPlanningAuthorization? planningAuthorization;

  AssistantSettings copyWith({
    AssistantPermissionMode? permissionMode,
    AssistantPlanningStrategy? planningStrategy,
    AssistantPlanningAuthorization? planningAuthorization,
    bool clearPlanningAuthorization = false,
  }) => AssistantSettings(
    catalog: catalog,
    configuredCredentials: configuredCredentials,
    permissionMode: permissionMode ?? this.permissionMode,
    speech: speech,
    hasTranscriptionCredential: hasTranscriptionCredential,
    persona: persona,
    reasoningEfforts: reasoningEfforts,
    recentConversationSummaries: recentConversationSummaries,
    catalogWarning: catalogWarning,
    planningStrategy: planningStrategy ?? this.planningStrategy,
    planningAuthorization: clearPlanningAuthorization
        ? null
        : planningAuthorization ?? this.planningAuthorization,
  );

  String? get defaultProfileId => catalog.selection.defaultProfileId;

  bool profileHasCredential(String? profileId) =>
      hasCredential(catalog.providerForProfile(profileId));

  bool hasCredential(ProviderConfig? provider) {
    if (provider == null) return false;
    if (!provider.requiresCredential) return true;
    return configuredCredentials.contains(provider.credentialRef);
  }
}

typedef AssistantPersonaRevision = ({
  String id,
  String source,
  DateTime archivedAt,
  AssistantPersona persona,
});

abstract interface class AssistantPersonaHistoryStore {
  Future<List<AssistantPersonaRevision>> readPersonaHistory();
}

abstract interface class AssistantSettingsStore {
  Future<AssistantSettings> load();
  Future<String?> resolveCredential(String credentialKey);
  Future<void> saveCredential(String credentialKey, String value);

  /// 整份目录一次写入；调用方负责在其中同时提交服务、模型与选择。
  Future<void> saveCatalog(ProviderCatalog catalog);

  /// 仅读取已保存的目录，核对写入结果时禁止触发迁移或恢复。
  Future<ProviderCatalog?> readCatalog();
  Future<void> saveReasoningEffort(String profileId, ReasoningEffort effort);
  Future<void> savePermissionMode(AssistantPermissionMode mode);
  Future<void> saveRecentConversationSummaries(bool enabled);
  Future<void> saveSpeechSettings(AssistantSpeechSettings settings);
  Future<void> savePersona(AssistantPersona persona, {String source = 'user'});
  Future<void> savePlanningStrategy(AssistantPlanningStrategy strategy);
  Future<void> savePlanningAuthorization(
    AssistantPlanningAuthorization? authorization,
  );
}
