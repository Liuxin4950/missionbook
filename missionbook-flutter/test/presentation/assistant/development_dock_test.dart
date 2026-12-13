import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_dock.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: child),
  );

  testWidgets('三段全空时不渲染占位', (tester) async {
    await tester.pumpWidget(
      wrap(
        DevelopmentDock(
          todos: const [],
          goal: null,
          queued: const [],
          onSteerQueued: (_) {},
          onWithdrawQueued: (_) {},
        ),
      ),
    );

    expect(find.byKey(const Key('development-todo-bar')), findsNothing);
    expect(find.byKey(const Key('development-goal-bar')), findsNothing);
    expect(find.byKey(const Key('development-queue-bar')), findsNothing);
  });

  testWidgets('展示待办进度并支持展开收起', (tester) async {
    await tester.pumpWidget(
      wrap(
        DevelopmentDock(
          todos: const [
            TodoItem('拉取代码', 'completed'),
            TodoItem('编写测试', 'in_progress'),
            TodoItem('提交变更', 'pending'),
          ],
          goal: null,
          queued: const [],
          onSteerQueued: (_) {},
          onWithdrawQueued: (_) {},
        ),
      ),
    );

    expect(find.text('1/3 · 正在：编写测试'), findsOneWidget);
    expect(find.text('提交变更'), findsNothing);

    await tester.tap(find.byKey(const Key('development-todo-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('拉取代码'), findsOneWidget);
    expect(find.text('提交变更'), findsOneWidget);
  });

  testWidgets('目标受阻时展示受阻原因，队列支持插队与撤回', (tester) async {
    QueuedPrompt? steered;
    QueuedPrompt? withdrawn;
    const prompt = QueuedPrompt(
      Message(
        id: 'qp-1',
        role: MessageRole.user,
        parts: [TextPart('顺便跑一下 analyzer')],
        source: MessageSource('user', {}),
      ),
      steering: false,
    );
    const goal = GoalProjection(
      goal: GoalSnapshot(
        id: 'g-1',
        revision: 1,
        objective: '完成精简视图改造',
        phase: GoalPhase.blocked,
        maxGoalRounds: 10,
        blockedReason: GoalBlockReason('needs-approval', '等待用户确认权限'),
      ),
      roundsStarted: 3,
    );

    await tester.pumpWidget(
      wrap(
        DevelopmentDock(
          todos: const [],
          goal: goal,
          queued: const [prompt],
          onSteerQueued: (item) => steered = item,
          onWithdrawQueued: (item) => withdrawn = item,
        ),
      ),
    );

    expect(find.text('完成精简视图改造'), findsOneWidget);
    expect(find.text('受阻 · 第 3 轮'), findsOneWidget);
    expect(find.text('等待用户确认权限'), findsOneWidget);
    expect(find.text('顺便跑一下 analyzer'), findsOneWidget);

    await tester.tap(find.byTooltip('立即插队'));
    await tester.tap(find.byTooltip('撤回'));
    await tester.pump();

    expect(steered?.id, 'qp-1');
    expect(withdrawn?.id, 'qp-1');
  });
}
