import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

/// 记录某可控子树 build 次数的测试桩。
class _BuildCounter extends StatefulWidget {
  const _BuildCounter({required this.label, required this.onBuild});
  final String label;
  final VoidCallback onBuild;

  @override
  State<_BuildCounter> createState() => _BuildCounterState();
}

class _BuildCounterState extends State<_BuildCounter> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild();
    return SizedBox(key: ValueKey('${widget.label}-surface'));
  }
}

class _TestController extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// 复刻 assistant_page.dart 的重建范围拆分：外层结构（侧栏/顶栏）位于
/// controller 监听之外，只有会话区订阅 controller。
class _ScopeHarness extends StatelessWidget {
  const _ScopeHarness({
    required this.controller,
    required this.onSidebarBuilt,
    required this.onHeaderBuilt,
    required this.onConversationBuilt,
  });
  final ChangeNotifier controller;
  final VoidCallback onSidebarBuilt;
  final VoidCallback onHeaderBuilt;
  final VoidCallback onConversationBuilt;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Row(
      children: [
        _BuildCounter(label: 'sidebar', onBuild: onSidebarBuilt),
        Expanded(
          child: Column(
            children: [
              _BuildCounter(label: 'header', onBuild: onHeaderBuilt),
              Expanded(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) {
                    onConversationBuilt();
                    return const SizedBox.expand(key: Key('conversation'));
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

void main() {
  testWidgets('controller 通知只重建会话区，侧栏/顶栏构建次数不增加', (tester) async {
    final controller = _TestController();
    addTearDown(controller.dispose);
    var sidebar = 0;
    var header = 0;
    var conversation = 0;

    await tester.pumpWidget(
      _ScopeHarness(
        controller: controller,
        onSidebarBuilt: () => sidebar++,
        onHeaderBuilt: () => header++,
        onConversationBuilt: () => conversation++,
      ),
    );
    // 首帧各构建一次。
    expect(sidebar, 1);
    expect(header, 1);
    expect(conversation, 1);

    // 模拟 controller 的结构性通知。
    controller.ping();
    await tester.pump();

    // 侧栏/顶栏不跟随通知重建，仅会话区重建。
    expect(sidebar, 1);
    expect(header, 1);
    expect(conversation, 2);

    controller.ping();
    await tester.pump();
    expect(sidebar, 1);
    expect(header, 1);
    expect(conversation, 3);
  });

  testWidgets('真实助手页：侧栏不在 controller 监听内，会话列表在监听内', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final database = AppDatabase(executor: NativeDatabase.memory());
    final missions = MissionService(DriftMissionRepository(database));
    final goals = goalServiceForTest(DriftGoalRepository(database));
    final controller = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
    );
    final development = DevelopmentModeController(supported: false);
    addTearDown(() async {
      await controller.close();
      controller.dispose();
      development.dispose();
      await missions.dispose();
      await goals.dispose();
      await database.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantPage(controller: controller, development: development),
      ),
    );
    await tester.pumpAndSettle();

    bool listensToController(Iterable<Element> elements) => elements.any(
      (element) => identical(
        (element.widget as ListenableBuilder).listenable,
        controller,
      ),
    );

    // 侧栏与 controller 的监听完全解耦：controller 通知不会重建侧栏。
    final sidebar = find.byKey(const Key('assistant-sidebar-pane'));
    expect(sidebar, findsOneWidget);
    expect(
      listensToController(
        find
            .ancestor(of: sidebar, matching: find.byType(ListenableBuilder))
            .evaluate(),
      ),
      isFalse,
    );

    // 会话区（空会话时为欢迎区）仍处于 controller 的 ListenableBuilder 内。
    final conversation = find.byKey(const Key('assistant-conversation-list'));
    expect(conversation, findsOneWidget);
    expect(
      listensToController(
        find
            .ancestor(
              of: conversation,
              matching: find.byType(ListenableBuilder),
            )
            .evaluate(),
      ),
      isTrue,
    );
  });
}
