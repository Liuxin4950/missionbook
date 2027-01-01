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
  for (final width in [390.0, 1440.0]) {
    testWidgets('内置指南按需展开，宽屏并排、窄屏单列（$width）', (tester) async {
      rootBundle.clear();
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PlanningSkillsPage(
            catalog: planningSkills(hasContextTools: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final planning = find.text('planning · 只读');
      final workspace = find.text('workspace · 只读');
      expect(find.byType(AssistantMarkdown), findsNothing);
      if (width == 390) {
        expect(
          tester.getTopLeft(workspace).dy,
          greaterThan(tester.getBottomLeft(planning).dy),
        );
      } else {
        expect(
          tester.getTopLeft(workspace).dx,
          greaterThan(tester.getTopRight(planning).dx),
        );
      }
      for (final (label, name, heading) in [
        (planning, 'planning', '# 规划与编排'),
        (workspace, 'workspace', '# 资料空间'),
      ]) {
        await tester.ensureVisible(label);
        await tester.tap(label);
        await tester.pump();
        await tester.runAsync(
          () => rootBundle.loadString('assets/skills/$name/SKILL.md'),
        );
        await tester.pumpAndSettle();
        final document = tester.widget<AssistantMarkdown>(
          find.byType(AssistantMarkdown),
        );
        expect(document.text.trimLeft(), startsWith(heading));
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(find.byType(AssistantMarkdown), findsNothing);
      }
    });
  }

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
