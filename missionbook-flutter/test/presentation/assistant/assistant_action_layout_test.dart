import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_execution_orchestrator.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/assistant/chat/development_web_surface_stub.dart'
    as fallback;
import 'package:mission_book/presentation/assistant/chat/planning_execution_banner.dart';

void main() {
  testWidgets('窄屏进度卡的取消操作保留触控范围，进度结束后收起', (tester) async {
    final progress = ValueNotifier<PlanningExecutionProgress?>(
      const PlanningExecutionProgress(
        taskId: 'test',
        taskTitle: '整理本周项目进展与交付清单',
        stage: PlanningExecutionStage.executing,
        detail: '正在整理',
        fraction: .5,
        isIsolatedWorkspace: true,
      ),
    );
    addTearDown(progress.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: PlanningExecutionBanner(
              progressListenable: progress,
              onCancel: () async {
                progress.value = null;
              },
            ),
          ),
        ),
      ),
    );
    final cancel = find.byKey(const Key('planning-execution-cancel'));
    expect(
      tester.getSize(cancel).height,
      greaterThanOrEqualTo(AppMetrics.touchTargetMin),
    );
    expect(
      tester.getTopLeft(find.text('取消')).dx - tester.getTopLeft(cancel).dx,
      greaterThanOrEqualTo(AppMetrics.spaceMd),
    );
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(cancel, findsNothing);
  });

  testWidgets('不支持内嵌网页时，窄屏大字的两个操作可换行并独立响应', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: SizedBox(
              width: 320,
              child: fallback.DevelopmentWebSurface(
                launchUrl: 'https://example.invalid',
                onOpenExternal: () => actions.add('open'),
                onSwitchToNative: () => actions.add('native'),
              ),
            ),
          ),
        ),
      ),
    );
    final open = find.text('在浏览器中打开');
    final back = find.text('返回精简视图');
    expect(tester.getBottomLeft(open).dy, lessThan(tester.getTopLeft(back).dy));
    await tester.tap(open);
    await tester.tap(back);
    expect(actions, ['open', 'native']);
    expect(tester.takeException(), isNull);
  });
}
