import 'dart:convert';
import 'tool.dart';

/// The host supplies a trusted loader. Model arguments are never paths.
final class AgentSkill {
  const AgentSkill({
    required this.name,
    required this.description,
    required this.load,
  });
  final String name;
  final String description;
  final Future<String> Function() load;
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
    for (final s in skills) {'name': s.name, 'description': s.description},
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
    if (_byName.isNotEmpty) ...[
      AgentTool(
        readOnly: true,
        definition: ToolDefinition(
          name: 'listSkills',
          description: '查看当前可用技能及用途。',
          inputSchema: const {
            'type': 'object',
            'properties': <String, Object?>{},
            'additionalProperties': false,
          },
        ),
        execute: (_, _) async => ToolOutput.success(jsonEncode(index)),
      ),
      AgentTool(
        readOnly: true,
        definition: ToolDefinition(
          name: 'loadSkill',
          description:
              '按需加载操作指南。\n${skills.map((s) => "${s.name} — ${s.description}").join("\n")}',
          inputSchema: {
            'type': 'object',
            'properties': {
              'name': {'type': 'string', 'enum': _byName.keys.toList()},
            },
            'required': ['name'],
            'additionalProperties': false,
          },
        ),
        execute: (input, _) async =>
            ToolOutput.success(await read(input['name'] as String)),
      ),
    ],
  ]);
}
