import 'dart:typed_data';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';

/// 主机拒绝会话操作时，区分写入权、正在执行的任务和不存在的会话。
enum DevelopmentSessionIssue {
  writerHeld('此会话正被占用。可继续查看记录，等占用释放后再发送，或新建会话。'),
  busy('此会话正在执行任务，请等任务结束后再试。'),
  missing('此会话已不存在，请切换到其他会话或新建会话。');

  const DevelopmentSessionIssue(this.message);
  final String message;

  static DevelopmentSessionIssue? fromError(Object error) {
    if (error is! DshRemoteException) return null;
    return switch (error.code) {
      'session/writer-held' => writerHeld,
      'session/agent-busy' => busy,
      'session/not-found' => missing,
      _ when error.message.contains('already owned by an active write handle') => writerHeld,
      _ => null,
    };
  }
}

enum DevelopmentSlashCommandKind { host, app, skill }

class DevelopmentSlashCommand {
  const DevelopmentSlashCommand({
    required this.name,
    required this.label,
    required this.description,
    this.hint,
    this.kind = DevelopmentSlashCommandKind.host,
    this.acceptsAttachments = false,
  });
  final String name, label, description;
  final String? hint;
  final DevelopmentSlashCommandKind kind;
  final bool acceptsAttachments;
  bool get takesInput => hint != null;
}

List<DevelopmentSlashCommand> appDevelopmentSlashCommands() => [
  for (final (name, label, description) in const [
    ('new', '新会话', '在当前工作目录新建开发会话'),
    ('model', '模型', '选择当前开发会话使用的模型'),
    ('export', '下载日志', '将当前开发会话导出为 ZIP'),
    ('workbench', '插件与技能', '打开开发工作台管理插件与技能'),
  ])
    DevelopmentSlashCommand(
      name: name,
      label: label,
      description: description,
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

List<DevelopmentSlashCommand> parseDevelopmentCommandList(Object? value) =>
    value is! List
    ? const []
    : [
        for (final item in value)
          if (developmentSlashCommandFromJson(item) case final command?
              when !_hiddenHostCommands.contains(command.name))
            command,
      ];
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
List<DevelopmentSlashCommand> mergeDevelopmentSlashCommands(
  List<DevelopmentSlashCommand> host, {
  List<SkillInfo> skills = const [],
}) {
  final app = appDevelopmentSlashCommands();
  final appNames = {for (final command in app) command.name};
  final hostNames = {for (final command in host) command.name};
  final all = [
    ...host.where((command) => !appNames.contains(command.name)),
    ...app,
    ...skillsToSlashCommands(skills).where(
      (command) =>
          !appNames.contains(command.name) && !hostNames.contains(command.name),
    ),
  ];
  int rank(DevelopmentSlashCommand command) {
    if (command.kind == DevelopmentSlashCommandKind.skill) {
      return _paletteOrder.length + 1;
    }
    final index = _paletteOrder.indexOf(command.name);
    return index >= 0 ? index : _paletteOrder.length;
  }

  final indexed = all.indexed.toList()
    ..sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
  return [for (final (_, command) in indexed) command];
}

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
    if (name.startsWith(query)) return 0;
    if (label.startsWith(query)) return 1;
    if (name.contains(query) || label.contains(query)) return 2;
    if (command.description.toLowerCase().contains(query)) return 3;
    return _isSubsequence(query, name) ? 4 : null;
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
  return all
      .where(
        (command) =>
            command.name.toLowerCase() == query ||
            command.label.toLowerCase() == query,
      )
      .firstOrNull;
}

bool _isSubsequence(String needle, String haystack) {
  var i = 0;
  for (var j = 0; j < haystack.length && i < needle.length; j++) {
    if (haystack.codeUnitAt(j) == needle.codeUnitAt(i)) i++;
  }
  return i == needle.length;
}

class DevelopmentMentionTrigger {
  const DevelopmentMentionTrigger({
    required this.start,
    required this.end,
    required this.query,
    required this.quoted,
  });
  final int start, end;
  final String query;
  final bool quoted;
}

DevelopmentMentionTrigger? detectDevelopmentMention(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final cursor = selection.baseOffset;
  if (cursor <= 0 || cursor > value.text.length) return null;
  final before = value.text.substring(0, cursor);
  final quotedMatch = RegExp(r'(?:^|\s)(@"([^\n"]*))$').firstMatch(before);
  final plainMatch = RegExp(r'(?:^|\s)(@([^\s@"\[\]]*))$').firstMatch(before);
  final match = quotedMatch ?? plainMatch;
  if (match == null) return null;
  final token = match.group(1)!;
  return DevelopmentMentionTrigger(
    start: cursor - token.length,
    end: cursor,
    query: match.group(2)!,
    quoted: quotedMatch != null,
  );
}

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
    Map<String, Object?> map(String key) => values[key] is Map<String, Object?>
        ? values[key]! as Map<String, Object?>
        : const {};
    int? number(Map<String, Object?> source, String key) =>
        source[key] is num ? (source[key]! as num).toInt() : null;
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
  final int uncachedInput, output, cacheRead, cacheWrite;
  final int? pressureTokens, projectedTokens, contextWindow;
  final int? systemTokens, toolsTokens, messageTokens, turns;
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
  PromptImage toPromptImage() =>
      PromptImage.fromBytes(bytes, mediaType: mediaType, name: name);
}
