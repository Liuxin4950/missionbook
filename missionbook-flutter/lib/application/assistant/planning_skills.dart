import 'package:agent_core/agent_core.dart';
import 'package:flutter/services.dart';

Future<String> _load(String path) async =>
    (await rootBundle.loadString(path)).replaceAll('\r\n', '\n');

/// 个人技能延迟读取，保存后沿用当前会话的工具目录。
SkillCatalog planningSkills({
  required bool hasContextTools,
  String Function()? personal,
}) => SkillCatalog([
  if (personal != null)
    AgentSkill(
      name: 'personal',
      description: '个人 SKILLS.md，自定义工作方法与流程',
      isAvailable: () => personal().trim().isNotEmpty,
      load: () async {
        final content = personal().trim();
        return content.isEmpty ? '尚未启用个人技能。' : content;
      },
    ),
  AgentSkill(
    name: 'planning',
    description: '拆解目标、滚动排期、改期与计划提案',
    load: () => _load('assets/skills/planning/SKILL.md'),
  ),
  AgentSkill(
    name: 'workspace',
    description: '资料空间大文件高效阅读、代码查看与超长文档/小说持续分批写作交付',
    load: () => _load('assets/skills/workspace/SKILL.md'),
  ),
  AgentSkill(
    name: 'tasks',
    description: '查询任务和日程、执行、撤销、删除、重做或补记',
    load: () => _load('assets/skills/tasks/SKILL.md'),
  ),
  if (hasContextTools)
    AgentSkill(
      name: 'memory',
      description: '跨会话回忆、保存、更正和清理长期记忆',
      load: () => _load('assets/skills/memory/SKILL.md'),
    ),
  if (hasContextTools)
    AgentSkill(
      name: 'sources',
      description: '记录与材料、复盘分析、联网检索及来源核对',
      load: () => _load('assets/skills/sources/SKILL.md'),
    ),
  AgentSkill(
    name: 'presentation',
    description: '可点击选项、日期时长选择、图表、流程图与公式',
    load: () => _load('assets/skills/presentation/SKILL.md'),
  ),
]);

/// DSH 的文件技能和 MCP 的按名读取共用一个目录，避免两种入口说明不一致。
SkillCatalog developmentSkills({
  required bool full,
  required bool hasContextTools,
  String Function()? personal,
}) => SkillCatalog([
  AgentSkill(
    name: 'missionbook-timetable',
    description: '将课表和固定日程导入 MissionBook，核对冲突和保存结果',
    load: () => _load('assets/skills/missionbook-timetable/SKILL.md'),
  ),
  if (full)
    for (final skill
        in planningSkills(
          hasContextTools: hasContextTools,
          personal: personal,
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

以下工具名在 DSH 中统一加 mcp__missionbook__ 前缀。按需调用 skill（method="get"，不传 name 看目录，传 name 读正文），技能名以 missionbook- 开头。
只使用本次授权的数据。所有写操作都会送往 MissionBook 等待应用内确认，即使 intent 为 EXECUTE 也一样。每次只送一份，pending 时请用户核对并停止。凭 proposalId 调用 proposalStatus，依据 result 回执回答。queued 只是排队。结果未知时先查事实，勿重复写入。
开发会话没有默认目标和规划聊天上下文。需要目标规划时先调用 goal(method="get", scope="review") 读取依据，再用 basis 绑定目标和分析版本，每次覆盖最多 14 个日历日。

$body
''';
          },
        ),
]);
