import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_goal_outline.dart';

void main() {
  test('nextStep 固定声明首轮只安排未来 7 个日历日，远期节点保持轮廓', () {
    expect(
      AssistantGoalOutline.nextStep,
      '首轮只使用 mission(method="post", scope="plan") 安排未来 7 个日历日的任务；其余节点保持轮廓。后续有任务评价时据此滚动安排；暂无评价时说明后依据目标和当前任务事实提出计划，不要编造评价。若排期失败，先用 goal(method="get") 核对已创建的目标编号再续接，不要重复创建目标。',
    );
  });
}
