import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';

/// 开发模式 `/` 指令来源。
enum DevelopmentSlashCommandKind {
  /// 由 DSH Host（`commands/list`）执行，调用 `commands/execute`。
  host,

  /// 由 MissionBook 客户端自身接管（如 `/new`、`/model`、`/export`、`/workbench`）。
  app,

  /// 会话可用技能（`skills/list`）：以 `/name ...` 发送消息触发加载。
  skill,
}

/// 开发模式斜杠命令或技能条目。
class DevelopmentSlashCommand {
  const DevelopmentSlashCommand({
    required this.name,
    required this.label,
    required this.description,
    this.hint,
    this.kind = DevelopmentSlashCommandKind.host,
    this.acceptsAttachments = false,
  });

  /// 不带 `/` 的指令名（例如 `compact`、`goal` 或技能名）。
  final String name;

  /// 中文展示名（例如 `压缩`）；技能默认同 [name]。
  final String label;
  final String description;

  /// 若非 null，表示该指令接收后续输入参数，选中后写入 `/<name> ` 并保留在输入框。
  final String? hint;
  final DevelopmentSlashCommandKind kind;
  final bool acceptsAttachments;

  bool get takesInput => hint != null;
}

/// 始终可用的应用级斜杠指令。
List<DevelopmentSlashCommand> appDevelopmentSlashCommands() => const [
  DevelopmentSlashCommand(
    name: 'new',
    label: '新会话',
    description: '在当前工作目录新建开发会话',
    kind: DevelopmentSlashCommandKind.app,
  ),
  DevelopmentSlashCommand(
    name: 'model',
    label: '模型',
    description: '选择当前开发会话使用的模型',
    kind: DevelopmentSlashCommandKind.app,
  ),
  DevelopmentSlashCommand(
    name: 'export',
    label: '下载日志',
    description: '将当前开发会话导出为 ZIP',
    kind: DevelopmentSlashCommandKind.app,
  ),
  DevelopmentSlashCommand(
    name: 'workbench',
    label: '插件与技能',
    description: '打开开发工作台管理插件与技能',
    kind: DevelopmentSlashCommandKind.app,
  ),
];

const Map<
  String,
  ({String name, String label, String description, String? hint})
>
_firstPartyCommands = {
  '@deepseek-ai/dsh-command-compact': (
    name: 'compact',
    label: '压缩',
    description: '压缩以上对话内容',
    hint: null,
  ),
  '@deepseek-ai/dsh-permission-presets': (
    name: 'permission',
    label: '权限',
    description: '切换权限预设（沙箱与审批策略）',
    hint: '输入预设名，如 workspace-write / read-only / danger-full-access',
  ),
  '@deepseek-ai/dsh-plan-mode': (
    name: 'plan',
    label: '计划',
    description: '进入或退出计划模式',
    hint: '输入规划任务，或输入 off 退出计划模式',
  ),
  '@deepseek-ai/dsh-command-goal': (
    name: 'goal',
    label: '目标',
    description: '设置或查看长期任务目标',
    hint: '输入长期任务目标（例如：持续补齐并验证单测）',
  ),
  '@deepseek-ai/dsh-command-feedback': (
    name: 'feedback',
    label: '反馈',
    description: '发送关于当前会话的反馈',
    hint: '描述你对当前会话的问题或建议',
  ),
  '@deepseek-ai/dsh-command-side': (
    name: 'side',
    label: '支线',
    description: '在独立上下文中临时提问，不污染当前主会话',
    hint: '输入想在支线中快速确认的问题',
  ),
};

/// Host 自身的 `/export` 返回浏览器下载动作，客户端无法接收；改由应用内置 `/export` 导出 ZIP。
const _hiddenHostCommands = {'export'};

const _paletteOrder = [
  'compact',
  'permission',
  'plan',
  'goal',
  'feedback',
  'side',
  'model',
  'export',
  'new',
  'workbench',
];

/// 解析一条 `commands/list` 项；无效时返回 null。
DevelopmentSlashCommand? developmentSlashCommandFromJson(Object? json) {
  if (json is! Map) return null;
  final name = json['name'];
  if (name is! String || name.trim().isEmpty) return null;
  final trimmedName = name.trim();
  final description = json['description'];
  final input = json['input'];
  final definitionId = json['definitionId'];
  final hostHint = input is Map && input['hint'] is String
      ? input['hint'] as String
      : null;
  final attachments = input is Map && input['attachments'] == true;
  final face = definitionId is String
      ? _firstPartyCommands[definitionId]
      : _firstPartyCommands.values
            .where((item) => item.name == trimmedName)
            .firstOrNull;
  if (face != null && face.name == trimmedName) {
    return DevelopmentSlashCommand(
      name: trimmedName,
      label: face.label,
      description: face.description,
      hint: input is Map ? (face.hint ?? hostHint ?? '') : null,
      acceptsAttachments: attachments,
    );
  }
  return DevelopmentSlashCommand(
    name: trimmedName,
    label: trimmedName,
    description: description is String ? description : '',
    hint: input is Map ? (hostHint ?? '') : null,
    acceptsAttachments: attachments,
  );
}

List<DevelopmentSlashCommand> parseDevelopmentCommandList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (developmentSlashCommandFromJson(item) case final command?
          when !_hiddenHostCommands.contains(command.name))
        command,
  ];
}

List<DevelopmentSlashCommand> skillsToSlashCommands(List<SkillInfo> skills) => [
  for (final skill in skills)
    if (skill.name.trim().isNotEmpty)
      DevelopmentSlashCommand(
        name: skill.name.trim(),
        label: skill.name.trim(),
        description: skill.description.trim().isEmpty
            ? '调用技能 ${skill.name.trim()}'
            : skill.description.trim(),
        hint: '输入要交由技能处理的内容（可留空直接执行）',
        kind: DevelopmentSlashCommandKind.skill,
        acceptsAttachments: true,
      ),
];

/// 按应用指令 -> Host 指令 -> 技能优先级合并去重。
List<DevelopmentSlashCommand> mergeDevelopmentSlashCommands(
  List<DevelopmentSlashCommand> host, {
  List<SkillInfo> skills = const [],
}) {
  final app = appDevelopmentSlashCommands();
  final appNames = {for (final command in app) command.name};
  final hostNames = {for (final command in host) command.name};
  final skillCommands = skillsToSlashCommands(skills);
  final all = [
    ...host.where((command) => !appNames.contains(command.name)),
    ...app,
    ...skillCommands.where(
      (command) =>
          !appNames.contains(command.name) && !hostNames.contains(command.name),
    ),
  ];
  int rank(DevelopmentSlashCommand command) {
    if (command.kind == DevelopmentSlashCommandKind.skill) {
      return _paletteOrder.length + 1;
    }
    final index = _paletteOrder.indexOf(command.name);
    return index < 0 ? _paletteOrder.length : index;
  }

  final indexed = all.indexed.toList()
    ..sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
  return [for (final (_, command) in indexed) command];
}

/// 输入框以 `/` 开头时的拆解结果。
class DevelopmentSlashInput {
  const DevelopmentSlashInput(this.token, this.rest);

  final String token;
  final String? rest;

  bool get hasArgs => rest != null;
}

DevelopmentSlashInput? parseDevelopmentSlashInput(String text) {
  final trimmed = text.trimLeft();
  if (!trimmed.startsWith('/')) return null;
  final match = RegExp(r'\s').firstMatch(trimmed);
  if (match == null) return DevelopmentSlashInput(trimmed.substring(1), null);
  return DevelopmentSlashInput(
    trimmed.substring(1, match.start),
    trimmed.substring(match.start),
  );
}

List<DevelopmentSlashCommand> filterDevelopmentSlashCommands(
  List<DevelopmentSlashCommand> all,
  String token,
) {
  final query = token.trim().toLowerCase();
  if (query.isEmpty) return all;
  int? score(DevelopmentSlashCommand command) {
    final name = command.name.toLowerCase();
    final label = command.label.toLowerCase();
    final description = command.description.toLowerCase();
    if (name.startsWith(query)) return 0;
    if (label.startsWith(query)) return 1;
    if (name.contains(query) || label.contains(query)) return 2;
    if (description.contains(query)) return 3;
    if (_isSubsequence(query, name)) return 4;
    return null;
  }

  final scored = <(int, int, DevelopmentSlashCommand)>[
    for (final (i, command) in all.indexed)
      if (score(command) case final s?) (s, i, command),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [for (final (_, _, command) in scored) command];
}

DevelopmentSlashCommand? resolveDevelopmentSlashCommand(
  List<DevelopmentSlashCommand> all,
  String token,
) {
  final query = token.trim().toLowerCase();
  if (query.isEmpty) return null;
  for (final command in all) {
    if (command.name.toLowerCase() == query ||
        command.label.toLowerCase() == query) {
      return command;
    }
  }
  return null;
}

bool _isSubsequence(String needle, String haystack) {
  var i = 0;
  for (var j = 0; j < haystack.length && i < needle.length; j++) {
    if (haystack.codeUnitAt(j) == needle.codeUnitAt(i)) i++;
  }
  return i == needle.length;
}

/// 输入框光标处检测到的 `@` 引用区间。
class DevelopmentMentionTrigger {
  const DevelopmentMentionTrigger({
    required this.start,
    required this.end,
    required this.query,
    required this.quoted,
  });

  final int start;
  final int end;
  final String query;
  final bool quoted;
}

/// 识别光标前的 `@query`（或 `@"query with spaces`）；要求 `@` 在行首或空白之后。
DevelopmentMentionTrigger? detectDevelopmentMention(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final cursor = selection.baseOffset;
  if (cursor <= 0 || cursor > value.text.length) return null;
  final before = value.text.substring(0, cursor);
  final quotedMatch = RegExp(r'(?:^|\s)(@"([^\n"]*))$').firstMatch(before);
  if (quotedMatch != null) {
    final token = quotedMatch.group(1)!;
    return DevelopmentMentionTrigger(
      start: cursor - token.length,
      end: cursor,
      query: quotedMatch.group(2)!,
      quoted: true,
    );
  }
  final plainMatch = RegExp(r'(?:^|\s)(@([^\s@"\[\]]*))$').firstMatch(before);
  if (plainMatch != null) {
    final token = plainMatch.group(1)!;
    return DevelopmentMentionTrigger(
      start: cursor - token.length,
      end: cursor,
      query: plainMatch.group(2)!,
      quoted: false,
    );
  }
  return null;
}

/// 将选中的 `@` 候选文本替换回输入框的 trigger 区间，末尾补一个空格并把光标放到结尾。
TextEditingValue applyDevelopmentMention(
  TextEditingValue value,
  DevelopmentMentionTrigger trigger,
  String mentionText,
) {
  final insert = mentionText.endsWith(' ') ? mentionText : '$mentionText ';
  final nextText = value.text.replaceRange(trigger.start, trigger.end, insert);
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: trigger.start + insert.length),
  );
}

/// 开发会话实时 token 用量与上下文占用。
class DevelopmentSessionUsage {
  const DevelopmentSessionUsage({
    this.uncachedInput = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.pressureTokens,
    this.projectedTokens,
    this.contextWindow,
    this.systemTokens,
    this.toolsTokens,
    this.messageTokens,
    this.turns,
  });

  static const empty = DevelopmentSessionUsage();

  factory DevelopmentSessionUsage.fromProjections(Map<String, Object?> values) {
    Map<String, Object?> map(String key) {
      final raw = values[key];
      return raw is Map<String, Object?> ? raw : const {};
    }

    int? number(Map<String, Object?> source, String key) {
      final raw = source[key];
      return raw is num ? raw.toInt() : null;
    }

    final tokens = map('tokenUsage');
    final pressure = map('contextPressure');
    final breakdown = map('contextBreakdown');
    final stats = map('sessionStats');
    return DevelopmentSessionUsage(
      uncachedInput: number(tokens, 'uncachedInputTokens') ?? 0,
      output: number(tokens, 'outputTokens') ?? 0,
      cacheRead: number(tokens, 'cacheReadTokens') ?? 0,
      cacheWrite: number(tokens, 'cacheWriteTokens') ?? 0,
      pressureTokens: number(pressure, 'pressureTokens'),
      projectedTokens: number(pressure, 'projectedTokens'),
      contextWindow: number(pressure, 'contextWindow'),
      systemTokens: number(breakdown, 'systemTokens'),
      toolsTokens: number(breakdown, 'toolsTokens'),
      messageTokens: number(breakdown, 'messageTokens'),
      turns: number(stats, 'turns'),
    );
  }

  final int uncachedInput;
  final int output;
  final int cacheRead;
  final int cacheWrite;
  final int? pressureTokens;
  final int? projectedTokens;
  final int? contextWindow;
  final int? systemTokens;
  final int? toolsTokens;
  final int? messageTokens;
  final int? turns;

  int get input => uncachedInput + cacheRead + cacheWrite;

  double? get cacheHitRate => input == 0 ? null : cacheRead / input;

  int? get contextTokens => projectedTokens ?? pressureTokens;

  double? get contextFraction {
    final window = contextWindow;
    final tokens = contextTokens;
    if (window == null || window <= 0 || tokens == null) return null;
    return (tokens / window).clamp(0.0, 1.0);
  }

  bool get hasTokens => input > 0 || output > 0;
  bool get hasData =>
      hasTokens || contextTokens != null || contextWindow != null;
}

/// 开发模式待发送附件：支持图片直传和任意文件先上传换取 receiptId。
class DevelopmentPendingAttachment {
  const DevelopmentPendingAttachment({
    required this.name,
    required this.bytes,
    required this.isImage,
    this.mediaType = 'application/octet-stream',
  });

  final String name;
  final Uint8List bytes;
  final bool isImage;
  final String mediaType;

  PromptImage toPromptImage() => PromptImage.fromBytes(
    bytes,
    mediaType: mediaType,
    name: name,
  );
}
