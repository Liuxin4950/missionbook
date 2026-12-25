import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/assistant/configured_assistant_speech.dart';
import 'package:mission_book/data/speech/local_speech_types.dart';
import 'package:mission_book/domain/entities/record_entities.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_chat_helpers.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/presentation/goals/outline/goal_outline_section.dart';
import 'package:mission_book/presentation/missions/history/mission_history_page.dart';

import '../support/performance_audit_fixture.dart';
import '../support/me_fakes.dart';
import '../support/assistant_fakes.dart';
import '../support/widget_readiness.dart';

const _enabled = bool.fromEnvironment('RUN_PERFORMANCE_AUDIT');
const _paragraph = '这是一段用于性能测量的中文说明，包含 **重点**、`代码` 和普通段落。\n\n';

/// 主机调试采样只比较工作量与规模，不把耗时当作 Android 帧率。
void main() {
  test('后台目标总结按子节点逐项读取', () async {
    final fixture = PerformanceAuditFixture();
    addTearDown(fixture.dispose);
    await fixture.seedGoalNodes(500);
    fixture.queries.reset();
    final elapsed = Stopwatch()..start();
    final input = await DriftAnalysisStore(fixture.database).input(
      const AnalysisWork(
        AnalysisScope.goal,
        PerformanceAuditFixture.goalId,
        1,
        false,
      ),
    );
    elapsed.stop();
    expect(input.items, hasLength(500));
    expect(fixture.queries.statements.length, lessThanOrEqualTo(10));
    emitPerformanceSample('analysis_fanout', {
      'direct_nodes': input.items.length,
      'selects': fixture.queries.statements.length,
      'elapsed_ms': elapsed.elapsedMicroseconds / 1000,
    });
  }, skip: !_enabled);

  test('语音控制器关闭会释放已加载的离线后端', () async {
    final backend = _AuditLocalSpeech();
    final voice = AssistantVoiceController(
      ConfiguredAssistantSpeech(
        MemoryAssistantSettingsStore(),
        localBackend: backend,
      ),
    );
    await voice.warmUp();
    await voice.close();
    emitPerformanceSample('speech_lifetime', {
      'prepares': backend.prepares,
      'backend_disposals_after_voice_dispose': backend.disposals,
    });
    expect(backend.prepares, 1);
    expect(backend.disposals, 1);
  }, skip: !_enabled);

  for (final turns in [20, 200, 1000]) {
    test('会话加载与上下文估算：$turns 轮', () async {
      final fixture = PerformanceAuditFixture();
      addTearDown(fixture.dispose);
      await fixture.seedSession(
        'global',
        turns: turns,
        reply: List.filled(40, _paragraph).join(),
      );
      fixture.queries.reset();
      final assistant = fixture.createAssistant();
      final load = Stopwatch()..start();
      await assistant.initialize();
      await assistant.openGlobalConversation();
      load.stop();
      expect(assistant.transcript, hasLength(turns * 2));
      final estimate = Stopwatch()..start();
      final tokens = assistant.estimatedContextTokens;
      estimate.stop();
      final warm = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        expect(assistant.estimatedContextTokens, tokens);
      }
      warm.stop();
      emitPerformanceSample('session', {
        'turns': turns,
        'messages': assistant.transcript.length,
        'load_ms': load.elapsedMicroseconds / 1000,
        'read_pages': fixture.sessions.readPages,
        'read_rows': fixture.sessions.readRows,
        'query_rows': fixture.queries.returnedRows,
        'cold_estimate_ms': estimate.elapsedMicroseconds / 1000,
        'warm_estimate_mean_ms': warm.elapsedMicroseconds / 100000,
      });
    }, skip: !_enabled);
  }

  test('全局入口先打开最近对象会话再打开全局会话', () async {
    final fixture = PerformanceAuditFixture();
    addTearDown(fixture.dispose);
    await fixture.seedGoalNodes(0);
    await fixture.seedSession('global', turns: 200, reply: _paragraph);
    await fixture.seedSession('linked', turns: 200, reply: _paragraph);
    final assistant = fixture.createAssistant();
    final load = Stopwatch()..start();
    await assistant.initialize();
    await assistant.openGlobalConversation();
    load.stop();
    expect(assistant.currentSessionId, 'global');
    emitPerformanceSample('cold_global_after_linked', {
      'opened': fixture.sessions.opened,
      'read_pages': fixture.sessions.readPages,
      'read_rows': fixture.sessions.readRows,
      'load_ms': load.elapsedMicroseconds / 1000,
    });
  }, skip: !_enabled);

  for (final sections in [4, 40, 160]) {
    testWidgets('单条完整 Markdown：$sections 段', (tester) async {
      _phoneViewport(tester);
      final text = List.generate(
        sections,
        (i) =>
            '## 小节 $i\n\n$_paragraph- 第一项\n- 第二项\n\n```dart\nfinal value = $i;\n```\n\n',
      ).join();
      final plain = Stopwatch()..start();
      await tester.pumpWidget(_host(SingleChildScrollView(child: Text(text))));
      plain.stop();
      final plainElements = tester.allElements.length;
      final build = Stopwatch()..start();
      await tester.pumpWidget(
        _host(SingleChildScrollView(child: AssistantMarkdown(text: text))),
      );
      build.stop();
      emitPerformanceSample('markdown', {
        'sections': sections,
        'characters': text.length,
        'first_pump_ms': build.elapsedMicroseconds / 1000,
        'mounted_elements': tester.allElements.length,
        'plain_pump_ms': plain.elapsedMicroseconds / 1000,
        'plain_mounted_elements': plainElements,
      });
      expect(tester.takeException(), isNull);
    }, skip: !_enabled);
  }

  for (final nodes in [100, 500]) {
    testWidgets('目标目录构建与父级刷新：$nodes 节点', (tester) async {
      _phoneViewport(tester);
      final fixture = PerformanceAuditFixture();
      await tester.runAsync(() => fixture.seedGoalNodes(nodes));
      Widget page() => _host(
        SingleChildScrollView(
          child: GoalOutlineSection(
            service: fixture.goals,
            goal: PerformanceAuditFixture.auditGoal,
            embedded: true,
          ),
        ),
      );
      await tester.pumpWidget(page());
      await flushRealAsync(tester);
      final build = Stopwatch()..start();
      await tester.pump();
      build.stop();
      final mountedRows = find
          .byWidgetPredicate(
            (widget) =>
                widget.key is Key &&
                widget.key.toString().contains('node-row-audit-node-'),
          )
          .evaluate()
          .length;
      fixture.queries.reset();
      await tester.pumpWidget(page());
      await flushRealAsync(tester);
      emitPerformanceSample('goal_outline', {
        'nodes': nodes,
        'mounted_rows': mountedRows,
        'mounted_elements': tester.allElements.length,
        'build_pump_ms': build.elapsedMicroseconds / 1000,
        'parent_rebuild_selects': fixture.queries.statements.length,
      });
      // 可见窗口只挂载视口内的行：这是 1.0 对 100/500 节点的既定优化，
      // 不再将全部节点一次性挂载。
      expect(mountedRows, greaterThan(0));
      expect(
        mountedRows,
        lessThan(nodes),
        reason: '可见窗口只挂载视口内的行，避免 $nodes 个节点全部构建',
      );
      expect(fixture.queries.statements, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(fixture.dispose);
    }, skip: !_enabled);
  }

  for (final records in [100, 500]) {
    testWidgets('执行历史完整读取与分组：$records 天', (tester) async {
      _phoneViewport(tester);
      final fixture = PerformanceAuditFixture();
      await tester.runAsync(() => fixture.seedFinishedMissions(records));
      fixture.queries.reset();
      await tester.pumpWidget(
        _host(MissionHistoryPage(service: fixture.missions)),
      );
      await flushRealAsync(tester);
      final build = Stopwatch()..start();
      await tester.pump();
      build.stop();
      emitPerformanceSample('mission_history', {
        'records': records,
        'query_rows': fixture.queries.returnedRows,
        'selects': fixture.queries.statements.length,
        'build_pump_ms': build.elapsedMicroseconds / 1000,
        'mounted_elements': tester.allElements.length,
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(fixture.dispose);
    }, skip: !_enabled);
  }

  testWidgets('文字聊天不预热语音，重建复用图片解码缓存', (tester) async {
    _phoneViewport(tester);
    final fixture = PerformanceAuditFixture();
    const png =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aD1sAAAAASUVORK5CYII=';
    await tester.runAsync(() async {
      await fixture.seedSession(
        'global',
        turns: 1,
        reply: '图片测试',
        imageUrl: png,
      );
      await fixture.createAssistant().initialize();
      // 页面只负责展示，先显式打开全局会话，避免把会话加载时序算进首帧等待。
      await fixture.assistant!.openGlobalConversation();
    });
    final speech = _AuditSpeech();
    final voice = AssistantVoiceController(speech);
    // 用同步解码器替代 isolate 解码：_MessageImage 的 setState 由真实 isolate 完成，
    // 在帧驱动的 widget 测试里无法有界等待，注入后缓存复用语义保持不变。
    final imageCache = AssistantImageCache(
      decoder: (base64) async => base64Decode(base64),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantScope(
          controller: fixture.assistant!,
          development: DevelopmentModeController(supported: false),
          voice: voice,
          missions: fixture.missions,
          goals: fixture.goals,
          child: AssistantPage(
            controller: fixture.assistant!,
            development: DevelopmentModeController(supported: false),
            showBack: true,
            imageCache: imageCache,
          ),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(Image).evaluate().isNotEmpty,
      reason: '聊天图片消息未完成首帧',
    );
    final first = tester.widget<Image>(find.byType(Image).first).image;
    voice.editText('模拟共享语音状态变化');
    await tester.pump();
    final second = tester.widget<Image>(find.byType(Image).first).image;
    emitPerformanceSample('text_entry_resources', {
      'speech_warmups': speech.warmups,
      'image_provider_reused_after_rebuild': first == second,
    });
    expect(speech.warmups, 0);
    expect(first, isA<ResizeImage>());
    expect(second, isA<ResizeImage>());
    expect(
      identical(
        (first as ResizeImage).imageProvider,
        (second as ResizeImage).imageProvider,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    voice.dispose();
    await tester.runAsync(fixture.dispose);
  }, skip: !_enabled);

  testWidgets('聊天长回复复用主滚动并按可见块构建，回收后复用 AST', (tester) async {
    _phoneViewport(tester);
    final fixture = PerformanceAuditFixture();
    await tester.runAsync(() async {
      await fixture.seedSession(
        'global',
        turns: 20,
        reply: List.filled(20, _paragraph).join(),
      );
      await fixture.createAssistant().initialize();
    });
    await tester.pumpWidget(
      _host(
        AssistantPage(
          controller: fixture.assistant!,
          development: DevelopmentModeController(supported: false),
          showBack: true,
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(AssistantMarkdown).evaluate().isNotEmpty,
      reason: '聊天长回复未渲染',
    );
    final markdown = find.byType(AssistantMarkdown).last;
    expect(
      find.descendant(of: markdown, matching: find.byType(ListView)),
      findsNothing,
    );
    final original = tester.state(markdown);
    final scroll = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('assistant-conversation-list')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await pumpUntil(tester, () => !original.mounted, reason: '滚动到底后长回复未被回收');
    final disposedAway = !original.mounted;
    scroll.jumpTo(scroll.minScrollExtent);
    final rebuild = Stopwatch()..start();
    await pumpUntil(
      tester,
      () => find.byType(AssistantMarkdown).evaluate().isNotEmpty,
      reason: '返回顶部后长回复未重建',
    );
    rebuild.stop();
    emitPerformanceSample('chat_scroll_cache', {
      'messages': fixture.assistant!.transcript.length,
      'markdown_state_disposed_away': disposedAway,
      'state_recreated_after_return': !identical(
        original,
        tester.state(markdown),
      ),
      'mounted_elements_after_return': tester.allElements.length,
      'return_pump_ms': rebuild.elapsedMicroseconds / 1000,
    });
    expect(disposedAway, isTrue);
    expect(tester.allElements.length, lessThan(5000));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(fixture.dispose);
  }, skip: !_enabled);

  testWidgets('未访问的历史和我的不读取，打开后才按需加载', (tester) async {
    _phoneViewport(tester);
    final fixture = PerformanceAuditFixture();
    await tester.runAsync(() => fixture.seedFinishedMissions(100));
    fixture.queries.reset();
    await tester.pumpWidget(
      _host(
        AppShell(
          missionService: fixture.missions,
          goalService: fixture.goals,
          backupService: TestBackup(),
          device: TestAppDevice(),
        ),
      ),
    );
    await flushRealAsync(tester);
    await tester.pump();
    await flushRealAsync(tester);
    await pumpUntil(
      tester,
      () =>
          find.byKey(const ValueKey('navigation-icon-2')).evaluate().isNotEmpty,
      reason: 'AppShell 未渲染',
    );
    int finishedQueries() => fixture.queries.statements
        .where(
          (sql) => sql.contains(
            "SELECT COUNT(*) n FROM missions m WHERE EXISTS "
            "(SELECT 1 FROM execution_events e "
            "WHERE e.mission_id = m.id AND e.type = 'END')",
          ),
        )
        .length;
    int activitySummaryQueries() => fixture.queries.statements
        .where(
          (sql) =>
              sql.contains('SELECT m.id, m.title FROM missions m WHERE') &&
              sql.contains(
                "EXISTS (SELECT 1 FROM execution_events e "
                "WHERE e.mission_id = m.id AND e.type = 'END')",
              ),
        )
        .length;
    final initial = finishedQueries();
    final initialActivity = activitySummaryQueries();
    final initialRows = fixture.queries.returnedRows;
    fixture.queries.reset();
    fixture.missions.refreshAfterExternalCommit();
    await tester.pump();
    await flushRealAsync(tester);
    await pumpUntilIdle(tester, reason: '历史页刷新未稳定');
    emitPerformanceSample('hidden_pages', {
      'history_records': 100,
      'initial_finished_queries': initial,
      'initial_activity_queries': initialActivity,
      'initial_returned_rows': initialRows,
      'finished_queries_after_change': finishedQueries(),
      'returned_rows_after_change': fixture.queries.returnedRows,
    });
    expect(initial, 0);
    expect(initialActivity, 0);
    expect(finishedQueries(), 0);
    fixture.queries.reset();
    await tester.tap(find.byKey(const ValueKey('navigation-icon-2')));
    await tester.pump();
    await flushRealAsync(tester);
    await pumpUntil(
      tester,
      () => finishedQueries() >= 1,
      reason: '打开历史页后未读取已结束事实',
    );
    expect(finishedQueries(), 1);
    fixture.queries.reset();
    fixture.missions.refreshAfterExternalCommit();
    await tester.pump();
    await flushRealAsync(tester);
    await pumpUntilIdle(tester, reason: '历史页外部提交刷新未稳定');
    expect(finishedQueries(), 1);
    fixture.queries.reset();
    await tester.tap(find.byKey(const ValueKey('navigation-icon-3')));
    await tester.pump();
    await flushRealAsync(tester);
    await pumpUntilIdle(tester, reason: '我的页面切换未稳定');
    expect(finishedQueries(), 0);
    expect(activitySummaryQueries(), 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(fixture.dispose);
  }, skip: !_enabled);
}

Widget _host(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: child),
);

void _phoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _AuditSpeech implements AssistantSpeech, WarmUpSpeech {
  int warmups = 0;
  @override
  Future<void> warmUp() async {
    warmups++;
  }

  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => false;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
}

class _AuditLocalSpeech implements LocalSpeechBackend {
  int prepares = 0;
  int disposals = 0;
  @override
  bool get supported => true;
  @override
  String? get lastError => null;
  @override
  Future<bool> hasModel() async => true;
  @override
  Future<bool> prepare() async {
    prepares++;
    return true;
  }

  @override
  Future<String> transcribe(Uint8List pcm16) async => '';
  @override
  Future<void> dispose() async {
    disposals++;
  }
}
