import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_permission.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';

AssistantPermissionDecision decide({
  required String toolName,
  required bool isWrite,
  Map<String, Object?> input = const {},
  AssistantPermissionMode mode = AssistantPermissionMode.standard,
  AssistantToolEntryPoint entryPoint = AssistantToolEntryPoint.chat,
  String? userMessageText,
}) => decideAssistantToolPermission(
  toolName: toolName,
  isWrite: isWrite,
  input: input,
  permissionMode: mode,
  planningStrategy: AssistantPlanningStrategy.collaborate,
  planningAuthorization: null,
  entryPoint: entryPoint,
  userMessageText: userMessageText,
);

void main() {
  test('角色、目标清理与资料库删除均沿用三档授权', () {
    for (final mode in AssistantPermissionMode.values) {
      for (final name in [
        'manageGoal',
        'manageGoalNode',
        'forgetNote',
        'updateAssistantPersona',
        'rollbackAssistantPersona',
        'deletePlanningFile',
        'updateRecord',
        'deleteRecord',
        'reportExecution',
        'correctExecutionTime',
      ]) {
        expect(
          decide(
            toolName: name,
            isWrite: true,
            input: {'action': 'purge'},
            mode: mode,
          ).outcome,
          mode == AssistantPermissionMode.full
              ? AssistantPermissionOutcome.allow
              : AssistantPermissionOutcome.confirm,
          reason: '$name under ${mode.name}',
        );
      }
    }
  });
  group('planMissions EXECUTE', () {
    const statement = '请创建并保存今天的准备任务';
    final input = <String, Object?>{
      'intent': 'EXECUTE',
      'executionBasis': statement,
    };

    test('标准权限要求确认', () {
      final decision = decide(
        toolName: 'planMissions',
        isWrite: true,
        input: input,
        userMessageText: statement,
      );
      expect(decision.outcome, AssistantPermissionOutcome.confirm);
      expect(decision.reasonCode, 'permission_write');
    });

    test('完全权限自动执行', () {
      final decision = decide(
        toolName: 'planMissions',
        isWrite: true,
        input: input,
        mode: AssistantPermissionMode.full,
        userMessageText: statement,
      );
      expect(decision.outcome, AssistantPermissionOutcome.allow);
      expect(decision.reasonCode, 'full_delegation');
    });

    test('执行依据缺失或不在当前消息时拒绝', () {
      for (final basis in <Object?>[null, '', '不在消息里的依据']) {
        final decision = decide(
          toolName: 'planMissions',
          isWrite: true,
          input: {'intent': 'EXECUTE', 'executionBasis': basis},
          mode: AssistantPermissionMode.full,
          userMessageText: statement,
        );
        expect(decision.outcome, AssistantPermissionOutcome.reject);
        expect(decision.reasonCode, 'invalid_execution_basis');
      }
    });
  });

  test('PLAN 提案始终需要核对', () {
    final decision = decide(
      toolName: 'planMissions',
      isWrite: true,
      input: const {'intent': 'PLAN'},
      mode: AssistantPermissionMode.full,
    );
    expect(decision.outcome, AssistantPermissionOutcome.confirm);
    expect(decision.reasonCode, 'plan_review');
    expect(decision.message, contains('规划提案'));
  });

  group('普通写操作', () {
    test('标准权限要求确认', () {
      final decision = decide(toolName: 'createMission', isWrite: true);
      expect(decision.outcome, AssistantPermissionOutcome.confirm);
      expect(decision.reasonCode, 'permission_standard_write');
    });

    test('自动权限仍要求确认', () {
      final decision = decide(
        toolName: 'createMission',
        isWrite: true,
        mode: AssistantPermissionMode.relaxed,
      );
      expect(decision.outcome, AssistantPermissionOutcome.confirm);
      expect(decision.reasonCode, 'permission_relaxed_write');
    });

    test('完全权限自动执行', () {
      final decision = decide(
        toolName: 'createMission',
        isWrite: true,
        mode: AssistantPermissionMode.full,
      );
      expect(decision.outcome, AssistantPermissionOutcome.allow);
      expect(decision.reasonCode, 'full_delegation');
    });

    test('悬浮入口不单独强制确认', () {
      final decision = decide(
        toolName: 'createMission',
        isWrite: true,
        mode: AssistantPermissionMode.full,
        entryPoint: AssistantToolEntryPoint.overlay,
      );
      expect(decision.outcome, AssistantPermissionOutcome.allow);
    });
  });

  group('读操作', () {
    test('标准权限要求确认', () {
      final decision = decide(toolName: 'getMission', isWrite: false);
      expect(decision.outcome, AssistantPermissionOutcome.confirm);
      expect(decision.reasonCode, 'permission_standard_read');
    });

    test('自动与完全权限自动执行', () {
      for (final mode in [
        AssistantPermissionMode.relaxed,
        AssistantPermissionMode.full,
      ]) {
        final decision = decide(
          toolName: 'getMission',
          isWrite: false,
          mode: mode,
        );
        expect(decision.outcome, AssistantPermissionOutcome.allow);
        expect(decision.reasonCode, 'permission_read_auto');
      }
    });
  });

  test('未知工具按写操作处理并要求确认', () {
    final decision = decide(toolName: 'mysteryTool', isWrite: true);
    expect(decision.outcome, AssistantPermissionOutcome.confirm);
    expect(decision.reasonCode, 'unknown_tool');
  });
}
