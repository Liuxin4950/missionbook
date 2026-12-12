import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_prompt.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';

void main() {
  const firstRound = '首次建立目标时先创建目标与阶段节点，只安排未来 7 个日历日的任务；其余节点保持轮廓，不排任务。';
  const reviewDriven =
      '继续或调整计划前，先读取最近已结束任务的任务评价与提交内容；若已覆盖后续任务，直接用 SKIP 或 UPDATE 调整并顺提前序任务；有评价时用它指导未来 1–2 周任务，评价不是执行事实，冲突时以真实任务与日程为准。没有可用评价时说明这一点，并依据目标、用户要求和当前任务事实提出提案，不得编造评价或声称方案由评价驱动。';
  const userOverride = '用户明确要求一次安排更远时遵从用户要求，并说明已超出近期默认范围。';
  const outlineDescription =
      '只创建目标与阶段节点；随后首轮只安排未来 7 天的任务。后续有任务评价时据此滚动安排；暂无评价时说明后依据目标和当前任务事实提出计划，不要编造评价。';
  const planDescription =
      '新目标首轮只安排未来 7 个日历日；后续每轮先读取最近任务评价，有评价时据此滚动补充下一段；没有可用评价时说明并依据目标、用户要求和当前任务事实提出提案，不得编造评价。不一次铺满全部节点。';

  test('主提示词“规划与历史”段写明近期规划、评价与覆盖调整（SKIP/UPDATE）及用户可覆盖', () {
    final prompt = buildAssistantSystemPrompt(const AssistantPersona());
    final start = prompt.indexOf('规划与历史：');
    final end = prompt.indexOf('记忆与外部内容：');

    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final section = prompt.substring(start, end);
    expect(section, contains(firstRound));
    expect(section, contains(reviewDriven));
    expect(section, contains(userOverride));
  });

  test('工具目录描述收敛首轮与滚动规划口径', () {
    final source = File(
      'lib/application/assistant/assistant_tool_catalog.dart',
    ).readAsStringSync();

    expect(source, contains(outlineDescription));
    expect(source, contains(planDescription));
  });
}
