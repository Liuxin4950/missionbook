import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_model_settings_page.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_provider_edit_page.dart';

import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

class _GatedModel implements AgentModel {
  _GatedModel(this.gate);
  final Completer<ModelResponse> gate;
  final requests = <ModelRequest>[];

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) {
    requests.add(request);
    return gate.future;
  }
}

void main() {
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late MemoryAssistantSettingsStore store;
  late AssistantController assistant;

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(DriftMissionRepository(database));
    goals = goalServiceForTest(DriftGoalRepository(database));
    store = MemoryAssistantSettingsStore();
  });

  tearDown(() async {
    await assistant.close();
    assistant.dispose();
    await missions.dispose();
    await goals.dispose();
    await database.close();
  });

  Future<void> mount(WidgetTester tester, {AgentModel? model}) async {
    tester.view.physicalSize = const Size(1024, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: store,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model ?? ScriptedModel([])},
    );
    await assistant.initialize();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AssistantModelSettingsPage(controller: assistant),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openProvider(WidgetTester tester, String providerId) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(
              controller: assistant,
              provider: store.catalog.providerOf(providerId),
            ),
          ),
        );
    await tester.pumpAndSettle();
  }

  Future<void> testConnection(WidgetTester tester) async {
    final row = find.byKey(const Key('assistant-test-connection'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump();
  }

  Future<void> toggleArchive(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('assistant-provider-archive-menu')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('assistant-provider-archive-toggle')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('测试连接成功显示返回结果', (tester) async {
    final model = _GatedModel(Completer<ModelResponse>());
    await mount(tester, model: model);

    await testConnection(tester);
    expect(
      find.byKey(const Key('assistant-connection-progress')),
      findsOneWidget,
    );

    model.gate.complete(textResponse('连接正常'));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接正常'), findsOneWidget);
    expect(find.textContaining('正在连接'), findsNothing);
    expect(model.requests.single.tools, isEmpty);
  });

  for (final (error, expected) in [
    (const ModelException('http_error', '模型凭据无效', statusCode: 401), 'API Key'),
    (const ModelException('transport_error', '无法连接'), '服务地址'),
    (const ModelException('invalid_response', '数据不符合协议'), '协议'),
    (const ModelException('context_too_large', '预算不足'), '预算'),
  ]) {
    testWidgets('测试连接失败显示可读原因：$expected', (tester) async {
      final model = ScriptedModel([(_) => throw error]);
      await mount(tester, model: model);

      await testConnection(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining(expected), findsOneWidget);
      expect(find.textContaining('401'), findsNothing);
      expect(find.textContaining('正在连接'), findsNothing);
    });
  }

  testWidgets('服务停用开关保存后提交归档并保留模型', (tester) async {
    await mount(tester);
    await openProvider(tester, 'deepseek-anthropic');

    await toggleArchive(tester);
    expect(find.text('编辑服务 · 已停用'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await tester.pumpAndSettle();

    expect(store.catalog.providerOf('deepseek-anthropic').archived, isTrue);
    expect(store.catalog.modelsOfProvider('deepseek-anthropic'), hasLength(1));
    expect(find.textContaining('服务已停用'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已停用'), findsOneWidget);
  });

  testWidgets('服务停用开关取消后不提交', (tester) async {
    await mount(tester);
    await openProvider(tester, 'deepseek-anthropic');

    await toggleArchive(tester);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();

    expect(store.catalog.providerOf('deepseek-anthropic').archived, isFalse);
    expect(find.byType(AssistantProviderEditPage), findsNothing);
  });

  testWidgets('停用默认模型所在服务被拒绝且保留选择', (tester) async {
    await mount(tester);
    await openProvider(tester, 'deepseek-api');

    await toggleArchive(tester);
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await tester.pumpAndSettle();

    expect(find.textContaining('默认模型'), findsOneWidget);
    expect(store.catalog.providerOf('deepseek-api').archived, isFalse);
    expect(store.catalog.selection.defaultProfileId, 'deepseek-chat');
    // 保存被拒绝后仍停留在编辑页，且保留用户刚做的停用开关，便于改回再提交。
    expect(find.text('编辑服务 · 已停用'), findsOneWidget);
  });

  testWidgets('已停用服务在总览与编辑页显示停用态', (tester) async {
    store.catalog = store.catalog.copyWith(
      providers: [
        for (final provider in store.catalog.providers)
          provider.providerId == 'deepseek-anthropic'
              ? provider.copyWith(archived: true)
              : provider,
      ],
    );
    await mount(tester);

    expect(find.textContaining('已停用'), findsOneWidget);

    await openProvider(tester, 'deepseek-anthropic');
    expect(find.text('编辑服务 · 已停用'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-provider-archive-menu')));
    await tester.pumpAndSettle();
    expect(find.text('恢复服务'), findsOneWidget);
  });

  testWidgets('支持选择 Responses 协议、勾选图片输入类型并校验重复模型编号', (tester) async {
    await mount(tester);
    await tester.tap(find.byKey(const Key('assistant-add-provider')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      'OpenAI 网关',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-address')),
      'https://api.openai.com/v1',
    );

    final protocolField = find.byKey(
      const ValueKey('assistant-provider-protocol-ModelProtocol.chatCompletions'),
    );
    await tester.ensureVisible(protocolField);
    await tester.tap(protocolField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI Responses').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('openai-responses'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const Key('assistant-provider-add-model')),
    );
    await tester.tap(find.byKey(const Key('assistant-provider-add-model')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('assistant-model-id')),
      'gpt-5',
    );
    final imageToggle = find.byKey(const Key('assistant-model-input-image'));
    await tester.ensureVisible(imageToggle);
    await tester.tap(imageToggle);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('assistant-model-save')));
    await tester.tap(find.byKey(const Key('assistant-model-save')));
    await tester.pumpAndSettle();
    expect(find.text('文本 · 图片'), findsOneWidget);

    // 再添加一个同名模型编号，保存时拦截。
    await tester.ensureVisible(
      find.byKey(const Key('assistant-provider-add-model')),
    );
    await tester.tap(find.byKey(const Key('assistant-provider-add-model')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-model-id')),
      'gpt-5',
    );
    await tester.ensureVisible(find.byKey(const Key('assistant-model-save')));
    await tester.tap(find.byKey(const Key('assistant-model-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await tester.pumpAndSettle();
    expect(find.textContaining('重复'), findsOneWidget);
  });
}
