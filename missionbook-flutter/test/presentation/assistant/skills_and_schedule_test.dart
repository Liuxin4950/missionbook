import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/planning_skills.dart';
import 'package:mission_book/application/assistant/fixed_schedule_import.dart';
import 'package:mission_book/application/assistant/missionbook_bridge.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/settings/planning_skills_page.dart';
import 'package:mission_book/presentation/assistant/chat/development_review.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';

class _Endpoint implements BridgeEndpoint {
  @override
  Future<String> listen(MissionBookBridge bridge) async => 'local';
  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('规划设置按需展开技能文档', (tester) async {
    final catalog = planningSkills(hasContextTools: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: PlanningSkillsPage(catalog: catalog),
      ),
    );
    expect(find.byType(AssistantMarkdown), findsNothing);
    await tester.tap(find.text('planning'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AssistantMarkdown>(find.byType(AssistantMarkdown)).text,
      contains('mission(method="post", scope="plan")'),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('规划技能页宽屏左侧目录右侧预览并可切换', (tester) async {
    // 上一个用例加载过的资源 Future 属于旧测试 zone，清掉缓存避免一直停在加载态。
    rootBundle.clear();
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: PlanningSkillsPage(
          catalog: planningSkills(hasContextTools: true),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    final split = find.byKey(const Key('planning-skills-split'));
    expect(split, findsOneWidget);
    expect(tester.getSize(split).width, 1160.0);
    expect(
      find.byKey(const ValueKey('planning-skill-item-planning')),
      findsOneWidget,
    );
    // 默认选中首项并在右侧展示文档，点击左侧目录切换预览。
    final first = tester
        .widget<AssistantMarkdown>(find.byType(AssistantMarkdown))
        .text;
    expect(first, contains('mission(method="post", scope="plan")'));
    await tester.tap(
      find.byKey(const ValueKey('planning-skill-item-workspace')),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<AssistantMarkdown>(find.byType(AssistantMarkdown)).text,
      isNot(first),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机查看课表并确认后写入真实任务库', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(db));
    final bridge = MissionBookBridge(
      FixedScheduleImport(missions),
      _Endpoint(),
    );
    addTearDown(() async {
      bridge.dispose();
      await missions.dispose();
      await db.close();
    });
    await bridge.open();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentReview(bridge: bridge, child: const Text('开发模式')),
        ),
      ),
    );
    const date = '2027-03-01';
    await tester.runAsync(() async {
      final result = await bridge.invoke('previewFixed', {
        'items': [
          {
            'title': '大学物理',
            'location': '南楼 300',
            'date': date,
            'start': '14:30',
            'end': '16:00',
          },
        ],
      });
      expect(result.isError, false, reason: result.text);
      expect(await missions.findScheduledOn(scheduledDate: date), isEmpty);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看安排'));
    await tester.pumpAndSettle();
    expect(find.text('大学物理'), findsOneWidget);
    expect(find.textContaining('14:30–16:00'), findsOneWidget);
    await tester.tap(find.text('确认保存'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && bridge.pending != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await missions.findScheduledOn(scheduledDate: date), hasLength(1));
    });
    await tester.pumpAndSettle();
    expect(find.text('查看安排'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
