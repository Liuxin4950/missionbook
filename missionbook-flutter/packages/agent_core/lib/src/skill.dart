import 'dart:convert';
import 'tool.dart';

/// The host supplies a trusted loader. Model arguments are never paths.
final class AgentSkill {
  const AgentSkill({
    required this.name,
    required this.description,
    required this.load,
    this.isAvailable,
  });
  final String name;
  final String description;
  final Future<String> Function() load;
  final bool Function()? isAvailable;
}

/// Exposes discovery and reading through the normal loop (including history,
/// cancellation, authorization and token accounting).
final class SkillCatalog {
  SkillCatalog(Iterable<AgentSkill> skills) {
    for (final skill in skills) {
      if (!RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$').hasMatch(skill.name) ||
          skill.name.length > 64 ||
          skill.description.trim().isEmpty ||
          _byName.containsKey(skill.name)) {
        throw ArgumentError.value(skill.name, 'skill');
      }
      _byName[skill.name] = skill;
    }
  }
  final _byName = <String, AgentSkill>{};
  Iterable<AgentSkill> get skills => _byName.values;
  AgentSkill? operator [](String name) => _byName[name];
  List<Map<String, String>> get index => [
    for (final s in skills)
      if (s.isAvailable?.call() ?? true)
        {'name': s.name, 'description': s.description},
  ];
  Future<String> read(String name) async {
    final skill = _byName[name];
    if (skill == null) throw const ToolRejected('unknown_skill', '未知技能');
    final document = await skill.load();
    if (document.trim().isEmpty) {
      throw const ToolRejected('empty_skill', '技能正文为空');
    }
    return document;
  }

  late final List<AgentTool> tools = List.unmodifiable([
    if (_byName.isNotEmpty)
      AgentTool(
        readOnly: true,
        definition: ToolDefinition(
          name: 'skill',
          description:
              '查询或按需加载操作指南（不传 name 返回可用目录，传 name 读取内容）。\n${skills.map((s) => "${s.name} — ${s.description}").join("\n")}',
          inputSchema: {
            'type': 'object',
            'properties': {
              'method': {
                'type': 'string',
                'enum': ['get'],
              },
              'name': {'type': 'string', 'enum': _byName.keys.toList()},
            },
            'additionalProperties': false,
          },
        ),
        execute: (input, _) async {
          final name = input['name'] as String?;
          if (name == null || name.isEmpty) {
            return ToolOutput.success(jsonEncode(index));
          }
          return ToolOutput.success(await read(name));
        },
      ),
  ]);
}
