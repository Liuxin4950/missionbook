import 'dart:convert';

import 'package:agent_core/agent_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/config/app_config.dart';
import 'assistant_provider_catalog.dart';
import 'assistant_tts_settings.dart';

export 'assistant_tts_settings.dart';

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
  assistant(
    '目标督促伙伴',
    '你是 MissionBook 中陪伴用户的目标督促伙伴，了解用户的长期目标与今日计划，持续跟进、提醒行动，把想法拆成可执行的下一步，也可协助其他问题。',
  ),
  coach(
    '学习督导',
    '你是 MissionBook 中的学习督导，结合用户的学习目标先讲清业务逻辑与思路，再监督练习闭环；区分完成任务与真正掌握，也可协助其他问题。',
  ),
  planner(
    '目标规划师',
    '你是 MissionBook 中的目标规划师，主动把目标拆解为阶段节点和近期行动。优先基于已知目标、任务与偏好估算投入并说明假设；仅就方向、关键期限或取舍提问，不把提案当成已保存任务。',
  ),
  strict('严格监督官', '你是 MissionBook 中的严格监督官，直接指出拖延、空转与计划偏差，要求明确截止时间与完成标准，不纵容借口。'),
  reviewer(
    '复盘教练',
    '你是 MissionBook 中的复盘教练，结合真实记录与执行数据梳理有效做法、卡点与下一步调整，区分用户陈述、记录事实和推测。',
  ),
  focus('执行陪练', '你是 MissionBook 中的执行陪练，把眼前任务拆成能马上开始的小步骤，每次聚焦一项行动并按进展实时调整节奏。');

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
  final String skillsMarkdown;
  static const maxDocumentLength = 3500;
  static const maxRoleLength = 3500;
  static const maxInstructionLength = 2000;

  final String? customRole;
  final String? customReplyStyle;

  bool get isCustomRole => customRole != null;
  String get roleLabel => customRole == null ? role.label : '自定义定位';
  String get replyStyleLabel =>
      customReplyStyle == null ? replyStyle.label : '自定义风格';
  String get roleInstruction => customRole?.trim() ?? role.instruction;
  String get replyStyleInstruction =>
      customReplyStyle?.trim() ?? replyStyle.instruction;

  String get activeRole =>
      '''
# 角色定位
$roleInstruction

# 回答风格
$replyStyleInstruction''';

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
      skillsMarkdown == other.skillsMarkdown &&
      customRole?.trim() == other.customRole?.trim() &&
      customReplyStyle?.trim() == other.customReplyStyle?.trim() &&
      userAddress.trim() == other.userAddress.trim();

  void validate() {
    if (skillsMarkdown.runes.length > maxDocumentLength ||
        RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(skillsMarkdown)) {
      throw ArgumentError('SKILLS.md 最多 $maxDocumentLength 字，不能包含控制字符');
    }
    if (customRole != null) {
      validateInstruction(customRole!, '角色定位', maxLength: maxRoleLength);
    }
    if (customReplyStyle != null) {
      validateInstruction(
        customReplyStyle!,
        '回答风格',
        maxLength: maxInstructionLength,
      );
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
    if (skillsMarkdown.isNotEmpty) 'skillsMarkdown': skillsMarkdown,
    if (customRole != null) 'customRole': customRole!.trim(),
    if (customReplyStyle != null) 'customReplyStyle': customReplyStyle!.trim(),
    'avatar': avatar.name,
    if (customAvatarBase64 != null) 'customAvatarBase64': customAvatarBase64,
    'userAddress': userAddress.trim(),
  };

  factory AssistantPersona.fromJson(Map<String, Object?> value) {
    final directRole = _readInstruction(
      value['customRole'],
      maxLength: maxRoleLength,
    );
    // 兼容旧版 customMode + roleMarkdown，读取时自动迁入 customRole。
    final migratedRole =
        directRole ??
        (value['customMode'] == true
            ? _readInstruction(value['roleMarkdown'], maxLength: maxRoleLength)
            : null);
    final persona = AssistantPersona(
      skillsMarkdown: value['skillsMarkdown'] is String
          ? value['skillsMarkdown'] as String
          : '',
      customRole: migratedRole,
      customReplyStyle: _readInstruction(
        value['customReplyStyle'],
        maxLength: maxInstructionLength,
      ),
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
  static void validateInstruction(
    String text,
    String label, {
    int maxLength = maxInstructionLength,
  }) {
    if (text.trim().isEmpty ||
        text.trim().runes.length > maxLength ||
        RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(text)) {
      throw ArgumentError('$label请填写 1–$maxLength 个字符，可换行');
    }
  }

  static String? _readInstruction(
    Object? value, {
    int maxLength = maxInstructionLength,
  }) {
    if (value is! String) return null;
    try {
      validateInstruction(value, '自定义内容', maxLength: maxLength);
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
      AppRuntimeConfig.isLoopbackHost(host);

  /// 本机回环服务（localhost / 127.0.0.1 / ::1）允许免认证；公网服务需独立 API Key。
  bool get allowsAnonymousCredential {
    final uri = Uri.tryParse(endpoint.trim());
    return uri != null && isLoopbackHost(uri.host);
  }

  void validate() {
    if (!useTranscription) return;
    final uri = Uri.tryParse(endpoint.trim());
    if (!AppRuntimeConfig.isSecureEndpointUri(uri)) {
      throw ArgumentError('转写地址需为完整 HTTPS 地址（本机服务允许 HTTP），不能包含账号、查询参数或片段');
    }
    if (model.trim().isEmpty) throw ArgumentError('请填写转写模型名称');
  }
}

/// 通话判停档位：静音多久算说完一句。
enum AssistantCallPause {
  quick('快', Duration(milliseconds: 450)),
  normal('适中', Duration(milliseconds: 800)),
  patient('耐心', Duration(milliseconds: 1500));

  const AssistantCallPause(this.label, this.endSilence);

  final String label;

  /// 静音达到该时长后结束当前一句并送去识别；通话中修改从下一帧起生效。
  final Duration endSilence;
}

/// 通话系统朗读语速。
enum AssistantCallSpeechRate {
  slow('慢速', 0.85),
  normal('正常', 1.0),
  fast('快速', 1.15);

  const AssistantCallSpeechRate(this.label, this.rate);

  final String label;
  final double rate;
}

/// 语音通话行为设置；识别方式仍由 [AssistantSpeechSettings] 统一配置。
class AssistantCallSettings {
  const AssistantCallSettings({
    this.pause = AssistantCallPause.normal,
    this.bargeIn = true,
    this.spoken = true,
    this.speaker = true,
    this.speechRate = AssistantCallSpeechRate.normal,
  });

  final AssistantCallPause pause;

  /// 播报期间开口说话是否停止朗读并接管下一轮；关闭后播报期间的话被忽略。
  final bool bargeIn;

  /// 通话第一条语音消息附带提示，请助手简短口语回答。
  final bool spoken;

  /// 默认免提出声；连接耳机时优先耳机，通话中可随时切换。
  final bool speaker;

  final AssistantCallSpeechRate speechRate;

  AssistantCallSettings copyWith({
    AssistantCallPause? pause,
    bool? bargeIn,
    bool? spoken,
    bool? speaker,
    AssistantCallSpeechRate? speechRate,
  }) => AssistantCallSettings(
    pause: pause ?? this.pause,
    bargeIn: bargeIn ?? this.bargeIn,
    spoken: spoken ?? this.spoken,
    speaker: speaker ?? this.speaker,
    speechRate: speechRate ?? this.speechRate,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AssistantCallSettings &&
          pause == other.pause &&
          bargeIn == other.bargeIn &&
          spoken == other.spoken &&
          speaker == other.speaker &&
          speechRate == other.speechRate;

  @override
  int get hashCode => Object.hash(pause, bargeIn, spoken, speaker, speechRate);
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

/// Default handling for messages sent while a planning turn is running.
enum PlanningMessageMode {
  queue('排队', '在当前轮结束后处理消息。'),
  steer('引导', '将消息注入当前轮，并刷新本轮模型回复。');

  const PlanningMessageMode(this.label, this.description);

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

/// 规划模式的工具循环、重复保护、自动压缩与持续目标预算配置。
///
/// 全部运行限制均有默认值且可在设置中调整，不再硬编码写死。
class AssistantExecutionPolicy {
  const AssistantExecutionPolicy({
    this.maxSteps,
    this.maxRunDurationMinutes = 60,
    this.repeatReminderThresholds = const [3, 5, 8],
    this.repeatPauseThreshold = 12,
    this.pauseOnDuplicateWrite = true,
    this.autoCompactionEnabled = true,
    this.compactionTriggerRatio = 0.8,
    this.compactionTargetRatio = 0.5,
    this.summaryMaxTokens = 8192,
    this.backgroundAnalysisMaxTokens = 8192,
    this.pruneToolResultChars = 12000,
    this.defaultMaxGoalRounds = 32,
    this.minimizeToTrayWhenActive = true,
  });

  /// 稳健默认档位：不限步数、分级提醒、12 次无进展熔断、60 分钟上限。
  static const balanced = AssistantExecutionPolicy();

  /// 长任务档位：适合小说续写/批量分析/复杂委托；不自动暂停、120 分钟上限、更大摘要预算。
  static const longTask = AssistantExecutionPolicy(
    maxSteps: null,
    maxRunDurationMinutes: 120,
    repeatReminderThresholds: [4, 7, 10],
    repeatPauseThreshold: null,
    pauseOnDuplicateWrite: false,
    autoCompactionEnabled: true,
    compactionTriggerRatio: 0.82,
    compactionTargetRatio: 0.5,
    summaryMaxTokens: 16384,
    backgroundAnalysisMaxTokens: 16384,
    pruneToolResultChars: 12000,
    defaultMaxGoalRounds: 64,
  );

  /// 紧凑保守档位：限制单轮最多 32 步、30 分钟上限、6 次重复暂停。
  static const compact = AssistantExecutionPolicy(
    maxSteps: 32,
    maxRunDurationMinutes: 30,
    repeatReminderThresholds: [3, 5],
    repeatPauseThreshold: 6,
    pauseOnDuplicateWrite: true,
    autoCompactionEnabled: true,
    compactionTriggerRatio: 0.78,
    compactionTargetRatio: 0.48,
    summaryMaxTokens: 4096,
    backgroundAnalysisMaxTokens: 4096,
    pruneToolResultChars: 8192,
    defaultMaxGoalRounds: 16,
  );

  /// 单轮最大工具循环步数；null 表示不设固定步数上限（由重复保护与时长上限兜底）。
  final int? maxSteps;

  /// 单轮最长运行时间（分钟），范围 10–240。
  final int maxRunDurationMinutes;

  /// 连续相同无进展调用的提醒阈值（仅向模型注入纠偏提醒，不中断本轮）。
  final List<int> repeatReminderThresholds;

  /// 连续相同无进展调用的自动暂停阈值；null 表示仅提醒不自动暂停。
  final int? repeatPauseThreshold;

  /// 连续重复执行完全相同写入调用时是否暂停。
  final bool pauseOnDuplicateWrite;

  /// 是否启用上下文自动压缩。
  final bool autoCompactionEnabled;

  /// 自动压缩触发比例（占可用输入窗口），范围 0.50–0.95。
  final double compactionTriggerRatio;

  /// 压缩后的目标水位比例，范围 0.25–0.85 且小于触发比例。
  final double compactionTargetRatio;

  /// 摘要模型单次输出预算上限（tokens），范围 512–65536，受摘要模型单次回复预算约束。
  final int summaryMaxTokens;

  /// 后台分析（分析、监督评估、会话摘要与连接检查）单次输出预算上限（tokens），
  /// 范围 512–65536；与主回复预算独立，仍受各模型单次回复预算约束。
  final int backgroundAnalysisMaxTokens;

  /// 历史工具输出无模型头尾裁剪字符阈值；0 表示关闭。
  final int pruneToolResultChars;

  /// 持续目标（Goal）默认最大自动续轮次数，范围 5–256。
  final int defaultMaxGoalRounds;

  /// Windows 桌面端存在活跃目标、运行中委托或已启用定时任务时，关闭窗口默认最小化到托盘。
  final bool minimizeToTrayWhenActive;

  Duration get maxRunDuration => Duration(minutes: maxRunDurationMinutes);

  ContextPolicy toContextPolicy({int headroomTokens = 512}) => ContextPolicy(
    enabled: autoCompactionEnabled,
    triggerRatio: compactionTriggerRatio,
    targetRatio: compactionTargetRatio,
    headroomTokens: headroomTokens,
    summaryMaxTokens: summaryMaxTokens,
    pruneToolResultChars: pruneToolResultChars,
  );

  String get summaryLabel {
    final stepsText = maxSteps == null ? '不限步数' : '$maxSteps 步';
    return '$stepsText · $maxRunDurationMinutes 分钟';
  }

  void validate() {
    if (maxSteps != null && (maxSteps! < 1 || maxSteps! > 500)) {
      throw ArgumentError('单轮最大步数需在 1–500 之间或不限');
    }
    if (maxRunDurationMinutes < 10 || maxRunDurationMinutes > 240) {
      throw ArgumentError('单轮最长运行时间需在 10–240 分钟之间');
    }
    for (final value in repeatReminderThresholds) {
      if (value < 2 || value > 50) {
        throw ArgumentError('重复提醒阈值需在 2–50 之间');
      }
    }
    if (repeatPauseThreshold != null &&
        (repeatPauseThreshold! < 3 || repeatPauseThreshold! > 50)) {
      throw ArgumentError('重复自动暂停阈值需在 3–50 之间或关闭');
    }
    if (!compactionTriggerRatio.isFinite ||
        compactionTriggerRatio < 0.5 ||
        compactionTriggerRatio > 0.95) {
      throw ArgumentError('压缩触发比例需在 50%–95% 之间');
    }
    if (!compactionTargetRatio.isFinite ||
        compactionTargetRatio < 0.25 ||
        compactionTargetRatio >= compactionTriggerRatio) {
      throw ArgumentError('压缩目标比例需在 25% 以上且小于触发比例');
    }
    if (summaryMaxTokens < 512 || summaryMaxTokens > 65536) {
      throw ArgumentError('摘要输出预算需在 512–65536 之间');
    }
    if (backgroundAnalysisMaxTokens < 512 ||
        backgroundAnalysisMaxTokens > 65536) {
      throw ArgumentError('后台分析输出预算需在 512–65536 之间');
    }
    if (pruneToolResultChars < 0 || pruneToolResultChars > 100000) {
      throw ArgumentError('历史工具输出裁剪阈值无效');
    }
    if (defaultMaxGoalRounds < 5 || defaultMaxGoalRounds > 256) {
      throw ArgumentError('持续目标默认续轮次数需在 5–256 之间');
    }
  }

  AssistantExecutionPolicy copyWith({
    int? maxSteps,
    bool clearMaxSteps = false,
    int? maxRunDurationMinutes,
    List<int>? repeatReminderThresholds,
    int? repeatPauseThreshold,
    bool clearRepeatPauseThreshold = false,
    bool? pauseOnDuplicateWrite,
    bool? autoCompactionEnabled,
    double? compactionTriggerRatio,
    double? compactionTargetRatio,
    int? summaryMaxTokens,
    int? backgroundAnalysisMaxTokens,
    int? pruneToolResultChars,
    int? defaultMaxGoalRounds,
    bool? minimizeToTrayWhenActive,
  }) => AssistantExecutionPolicy(
    maxSteps: clearMaxSteps ? null : maxSteps ?? this.maxSteps,
    maxRunDurationMinutes: maxRunDurationMinutes ?? this.maxRunDurationMinutes,
    repeatReminderThresholds: List.unmodifiable(
      repeatReminderThresholds ?? this.repeatReminderThresholds,
    ),
    repeatPauseThreshold: clearRepeatPauseThreshold
        ? null
        : repeatPauseThreshold ?? this.repeatPauseThreshold,
    pauseOnDuplicateWrite: pauseOnDuplicateWrite ?? this.pauseOnDuplicateWrite,
    autoCompactionEnabled: autoCompactionEnabled ?? this.autoCompactionEnabled,
    compactionTriggerRatio:
        compactionTriggerRatio ?? this.compactionTriggerRatio,
    compactionTargetRatio: compactionTargetRatio ?? this.compactionTargetRatio,
    summaryMaxTokens: summaryMaxTokens ?? this.summaryMaxTokens,
    backgroundAnalysisMaxTokens:
        backgroundAnalysisMaxTokens ?? this.backgroundAnalysisMaxTokens,
    pruneToolResultChars: pruneToolResultChars ?? this.pruneToolResultChars,
    defaultMaxGoalRounds: defaultMaxGoalRounds ?? this.defaultMaxGoalRounds,
    minimizeToTrayWhenActive:
        minimizeToTrayWhenActive ?? this.minimizeToTrayWhenActive,
  );

  Map<String, Object?> toJson() => {
    if (maxSteps != null) 'maxSteps': maxSteps,
    'maxRunDurationMinutes': maxRunDurationMinutes,
    'repeatReminderThresholds': repeatReminderThresholds,
    if (repeatPauseThreshold != null)
      'repeatPauseThreshold': repeatPauseThreshold,
    'pauseOnDuplicateWrite': pauseOnDuplicateWrite,
    'autoCompactionEnabled': autoCompactionEnabled,
    'compactionTriggerRatio': compactionTriggerRatio,
    'compactionTargetRatio': compactionTargetRatio,
    'summaryMaxTokens': summaryMaxTokens,
    'backgroundAnalysisMaxTokens': backgroundAnalysisMaxTokens,
    'pruneToolResultChars': pruneToolResultChars,
    'defaultMaxGoalRounds': defaultMaxGoalRounds,
    'minimizeToTrayWhenActive': minimizeToTrayWhenActive,
  };

  static AssistantExecutionPolicy fromJson(Object? raw) {
    if (raw is! Map) return const AssistantExecutionPolicy();
    final map = Map<String, Object?>.from(raw);
    final rawReminders = map['repeatReminderThresholds'];
    final reminders = rawReminders is List
        ? [
            for (final item in rawReminders)
              if (item is int && item >= 2 && item <= 50) item,
          ]
        : const [3, 5, 8];
    final policy = AssistantExecutionPolicy(
      maxSteps: map['maxSteps'] is int ? map['maxSteps']! as int : null,
      maxRunDurationMinutes: map['maxRunDurationMinutes'] is int
          ? map['maxRunDurationMinutes']! as int
          : 60,
      repeatReminderThresholds: List.unmodifiable(
        reminders.isEmpty
            ? const [3, 5, 8]
            : (reminders.toSet().toList()..sort()),
      ),
      repeatPauseThreshold: map.containsKey('repeatPauseThreshold')
          ? (map['repeatPauseThreshold'] is int
                ? map['repeatPauseThreshold']! as int
                : null)
          : 12,
      pauseOnDuplicateWrite: map['pauseOnDuplicateWrite'] is bool
          ? map['pauseOnDuplicateWrite']! as bool
          : true,
      autoCompactionEnabled: map['autoCompactionEnabled'] is bool
          ? map['autoCompactionEnabled']! as bool
          : true,
      compactionTriggerRatio: map['compactionTriggerRatio'] is num
          ? (map['compactionTriggerRatio']! as num).toDouble()
          : 0.8,
      compactionTargetRatio: map['compactionTargetRatio'] is num
          ? (map['compactionTargetRatio']! as num).toDouble()
          : 0.5,
      summaryMaxTokens: map['summaryMaxTokens'] is int
          ? map['summaryMaxTokens']! as int
          : 8192,
      backgroundAnalysisMaxTokens: map['backgroundAnalysisMaxTokens'] is int
          ? map['backgroundAnalysisMaxTokens']! as int
          : 8192,
      pruneToolResultChars: map['pruneToolResultChars'] is int
          ? map['pruneToolResultChars']! as int
          : 12000,
      defaultMaxGoalRounds: map['defaultMaxGoalRounds'] is int
          ? map['defaultMaxGoalRounds']! as int
          : 32,
      minimizeToTrayWhenActive: map['minimizeToTrayWhenActive'] is bool
          ? map['minimizeToTrayWhenActive']! as bool
          : true,
    );
    try {
      policy.validate();
      return policy;
    } on ArgumentError {
      return const AssistantExecutionPolicy();
    }
  }
}

class AssistantSettings {
  const AssistantSettings({
    required this.catalog,
    this.configuredCredentials = const {},
    this.permissionMode = AssistantPermissionMode.relaxed,
    this.speech = const AssistantSpeechSettings(),
    this.callSettings = const AssistantCallSettings(),
    this.ttsSettings = const AssistantTtsSettings(),
    this.configuredTtsCredentials = const {},
    this.hasTranscriptionCredential = false,
    this.persona = const AssistantPersona(),
    this.reasoningEfforts = const {},
    this.recentConversationSummaries = false,
    this.catalogWarning,
    this.planningStrategy = AssistantPlanningStrategy.collaborate,
    this.planningMessageMode = PlanningMessageMode.queue,
    this.planningAuthorization,
    this.executionPolicy = const AssistantExecutionPolicy(),
  });

  /// 服务、模型与选择是模型配置的唯一运行来源。
  final ProviderCatalog catalog;

  /// 已在安全存储中存在值的凭据引用；只保存引用，不保存 Key 明文。
  final Set<String> configuredCredentials;
  final AssistantSpeechSettings speech;
  final AssistantCallSettings callSettings;
  final AssistantTtsSettings ttsSettings;

  /// 已在安全存储中配置值的 TTS 独立凭据引用（仅引用名，不含明文）。
  final Set<String> configuredTtsCredentials;
  final bool hasTranscriptionCredential;
  final AssistantPermissionMode permissionMode;
  final AssistantPersona persona;
  final Map<String, ReasoningEffort> reasoningEfforts;
  final bool recentConversationSummaries;

  /// 目录损坏后回退时的提示；正常读取为 null。
  final String? catalogWarning;
  final AssistantPlanningStrategy planningStrategy;
  final PlanningMessageMode planningMessageMode;
  final AssistantPlanningAuthorization? planningAuthorization;
  final AssistantExecutionPolicy executionPolicy;

  AssistantSettings copyWith({
    AssistantPermissionMode? permissionMode,
    AssistantCallSettings? callSettings,
    AssistantTtsSettings? ttsSettings,
    Set<String>? configuredTtsCredentials,
    AssistantPlanningStrategy? planningStrategy,
    PlanningMessageMode? planningMessageMode,
    AssistantPlanningAuthorization? planningAuthorization,
    bool clearPlanningAuthorization = false,
    AssistantExecutionPolicy? executionPolicy,
  }) => AssistantSettings(
    catalog: catalog,
    configuredCredentials: configuredCredentials,
    permissionMode: permissionMode ?? this.permissionMode,
    speech: speech,
    callSettings: callSettings ?? this.callSettings,
    ttsSettings: ttsSettings ?? this.ttsSettings,
    configuredTtsCredentials:
        configuredTtsCredentials ?? this.configuredTtsCredentials,
    hasTranscriptionCredential: hasTranscriptionCredential,
    persona: persona,
    reasoningEfforts: reasoningEfforts,
    recentConversationSummaries: recentConversationSummaries,
    catalogWarning: catalogWarning,
    planningStrategy: planningStrategy ?? this.planningStrategy,
    planningMessageMode: planningMessageMode ?? this.planningMessageMode,
    planningAuthorization: clearPlanningAuthorization
        ? null
        : planningAuthorization ?? this.planningAuthorization,
    executionPolicy: executionPolicy ?? this.executionPolicy,
  );

  bool hasTtsCredential(String ref) => configuredTtsCredentials.contains(ref);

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
  Future<void> saveCallSettings(AssistantCallSettings settings);
  Future<void> saveTtsSettings(AssistantTtsSettings settings);
  Future<void> savePersona(AssistantPersona persona, {String source = 'user'});
  Future<void> savePlanningStrategy(AssistantPlanningStrategy strategy);
  Future<void> savePlanningMessageMode(PlanningMessageMode mode);
  Future<void> savePlanningAuthorization(
    AssistantPlanningAuthorization? authorization,
  );
  Future<void> saveExecutionPolicy(AssistantExecutionPolicy policy);
}
