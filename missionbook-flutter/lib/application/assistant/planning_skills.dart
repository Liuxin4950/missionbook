import 'package:agent_core/agent_core.dart';
import 'package:flutter/services.dart';

Future<String> _load(String path) async =>
    (await rootBundle.loadString(path)).replaceAll('\r\n', '\n');

/// 内置规划指南目录（只读）。独立个人与 AI 技能存放在 `assistant_skills`，
/// 由应用层在统一 `skill` 工具入口组合，内置指南始终保持只读。
SkillCatalog planningSkills({
  required bool hasContextTools,
  bool? hasKnowledgeTools,
  bool hasScheduleTool = false,
}) {
  final knowledgeEnabled = hasKnowledgeTools ?? hasContextTools;
  return SkillCatalog([
    AgentSkill(
      name: 'planning',
      description: '接着上次做、遇阻调整、目标拆解与排期、持续目标、开发委派与角色设定',
      load: () => _load('assets/skills/planning/SKILL.md'),
    ),
    AgentSkill(
      name: 'workspace',
      description: '资料空间大文件阅读、检索与长文档持续分批写作交付',
      load: () => _load('assets/skills/workspace/SKILL.md'),
    ),
    AgentSkill(
      name: 'tasks',
      description: '今天先做什么、空档与日程冲突、执行计时、补记、重做与批量维护',
      load: () => _load('assets/skills/tasks/SKILL.md'),
    ),
    if (hasScheduleTool)
      AgentSkill(
        name: 'planning-schedule',
        description: '稍后提醒、每日或每周跟进、定时报送与管理会话定时任务',
        load: () => _load('assets/skills/planning-schedule/SKILL.md'),
      ),
    if (knowledgeEnabled)
      AgentSkill(
        name: 'memory',
        description: '回忆偏好、记住或纠正长期约定、忘记笔记，维护并实测可复用方法技能',
        load: () => _load('assets/skills/memory/SKILL.md'),
      ),
    if (hasContextTools)
      AgentSkill(
        name: 'sources',
        description: '记录与材料、复盘分析、联网检索与应用时长核对',
        load: () => _load('assets/skills/sources/SKILL.md'),
      ),
    AgentSkill(
      name: 'presentation',
      description: '可点击选项、日期时长选择、图表、流程图与公式',
      load: () => _load('assets/skills/presentation/SKILL.md'),
    ),
  ]);
}

/// DSH 的文件技能和 MCP 的按名读取共用同一内置目录；默认不向外部工具暴露私人技能。
SkillCatalog developmentSkills({
  required bool full,
  required bool hasContextTools,
}) => SkillCatalog([
  AgentSkill(
    name: 'missionbook-timetable',
    description: '将用户授权的课表、校历或固定日程导入 MissionBook，核对冲突并确认保存',
    load: () => _load('assets/skills/missionbook-timetable/SKILL.md'),
  ),
  if (full)
    for (final skill in planningSkills(
      hasContextTools: hasContextTools,
      hasKnowledgeTools: false,
    ).skills)
      if (skill.name != 'presentation')
        AgentSkill(
          name: 'missionbook-${skill.name}',
          description: 'MissionBook · ${skill.description}',
          load: () async {
            final source = await skill.load();
            final body = source.split('\n---\n').last.trim();
            return '''---
name: missionbook-${skill.name}
description: MissionBook · ${skill.description}
---

DSH 规则：工具名统一加 `mcp__missionbook__` 前缀；按需调 `skill(method="get")` 看目录或读 `missionbook-*` 指南。
仅用本次授权数据；所有写操作（含 `intent="EXECUTE"`）均送应用内确认，每次只送一份，`pending` 即提示用户核对并停手，凭 `proposalId` 查 `proposalStatus`（仅按回执答复，结果未知先查事实勿重试）。
开发会话无默认目标上下文，目标规划须先调 `goal(method="get", scope="review")` 再填 `basis`，单次覆盖 ≤ 14 日。

$body
''';
          },
        ),
]);
