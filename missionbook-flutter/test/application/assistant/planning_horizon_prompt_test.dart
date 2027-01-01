import 'package:mission_book/application/assistant/planning_skills.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_ports.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';

void main() {
  const firstRound = '首次建立目标时先创建目标与阶段节点，只安排未来 7 个日历日的任务；其余节点保持轮廓，不排任务。';
  const reviewDriven =
      '继续或调整计划前，先读取最近已结束任务的任务评价与提交内容；若已覆盖后续任务，直接用 SKIP 或 UPDATE 调整并顺提前序任务；有评价时用它指导未来 1–2 周任务，评价不是执行事实，冲突时以真实任务与日程为准。没有可用评价时说明这一点，并依据目标、用户要求和当前任务事实提出提案，不得编造评价或声称方案由评价驱动。';
  const userOverride = '用户明确要求一次安排更远时遵从用户要求，并说明已超出近期默认范围。';
  TestWidgetsFlutterBinding.ensureInitialized();
  test('常驻提示不再示范随回复附加快捷菜单', () {
    final prompt = buildAssistantSystemPrompt(const AssistantPersona());
    final parsed = parseAssistantInteractions(
      sessionId: 's',
      messageId: 'm',
      text: prompt,
      hostAuthored: false,
    );
    expect(parsed.requests, isEmpty);
    expect(prompt, contains('问候和闲聊只自然简短回应'));
    expect(prompt, contains('不要生成 quick_replies'));
  });
  test('常驻提示不包含规划教程，按需加载保留规划依据与范围约束', () async {
    final prompt = buildAssistantSystemPrompt(const AssistantPersona());
    expect(prompt, isNot(contains(firstRound)));
    final skills = planningSkills(hasContextTools: true, hasScheduleTool: true);
    final section = await skills.read('planning');
    expect(section, contains(firstRound));
    expect(section, contains(reviewDriven));
    expect(section, contains(userOverride));
    for (final skill in skills.skills) {
      final guide = await skill.load();
      expect(guide, contains('name: ${skill.name}\n'));
      expect(guide, contains('description: ${skill.description}\n'));
    }
    expect(skills.read('../planning'), throwsA(anything));
    expect(planningSkills(hasContextTools: false)['memory'], isNull);
  });
}
