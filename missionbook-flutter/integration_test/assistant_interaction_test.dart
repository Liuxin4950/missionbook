import 'package:integration_test/integration_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_launcher.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import '../test/support/performance_audit_fixture.dart';
import '../test/support/assistant_fakes.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../test/application/assistant/assistant_streaming_test.dart'
    as streaming;

/// 隔离内存库和可控模型，在设备上验证流式 Markdown、展开及失败恢复。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  streaming.main();

  testWidgets('规划权限切换和工具单行展开设备验收', (tester) async {
    final fixture = PerformanceAuditFixture();
    final settings = MemoryAssistantSettingsStore();
    final date = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 8))
        .toIso8601String()
        .substring(0, 10);
    final model = ScriptedModel([
      (_) => toolResponse('device-create', 'mission', {
        'method': 'post',
        'title': '隔离测试任务',
        'scheduledDate': date,
        'plannedMinutes': 15,
      }),
      (_) => toolResponse('device-receipt', 'mission', {
        'method': 'get',
        'scope': 'operation',
        'operationId': 'not-a-receipt',
      }),
      (_) => textResponse('任务已创建。'),
    ]);
    final assistant = AssistantController(
      sessionStore: fixture.sessions,
      settingsStore: settings,
      unifiedReader: DriftUnifiedReader(fixture.database),
      missions: fixture.missions,
      goals: fixture.goals,
      modelOverrides: {'deepseek-chat': model},
    );
    final development = DevelopmentModeController(supported: false);
    final voice = AssistantVoiceController(_SilentSpeech());
    final screen = GlobalKey();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await assistant.close();
      assistant.dispose();
      development.dispose();
      voice.dispose();
      await fixture.dispose();
    });
    await assistant.initialize();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RepaintBoundary(
          key: screen,
          child: AssistantScope(
            controller: assistant,
            development: development,
            voice: voice,
            missions: fixture.missions,
            goals: fixture.goals,
            child: AssistantPage(
              controller: assistant,
              development: development,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-permission-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-permission-full')));
    await tester.pumpAndSettle();
    expect(settings.permissionMode, AssistantPermissionMode.full);
    expect(find.byTooltip('操作权限 · 完全'), findsOneWidget);

    final run = await assistant.send('创建任务，再核对回执提示');
    expect(run?.answer, '任务已创建。');
    expect(await fixture.missions.reader.findAllDetails(), hasLength(1));
    await tester.pumpAndSettle();

    final created = find.text('创建任务 · 隔离测试任务');
    final failed = find.text('读取操作回执');
    expect(created, findsOneWidget);
    expect(failed, findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('未能执行'), findsOneWidget);
    expect(find.text('查看返回数据'), findsNothing);
    final foldedHeight = tester.getSize(failed).height;
    expect(foldedHeight, lessThan(48));

    Future<void> capture(String state) async {
      if (!const bool.fromEnvironment('MISSIONBOOK_CAPTURE_PLANNING_UI')) {
        return;
      }
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(
          '${Directory.systemTemp.path}/planning-tools-$state.png',
        ).writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    }

    await capture('collapsed');
    await tester.tap(failed);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前会话找不到该操作回执'), findsOneWidget);
    expect(find.text('查看返回数据'), findsOneWidget);
    await capture('expanded');
    await tester.tap(failed);
    await tester.pumpAndSettle();
    expect(find.text('查看返回数据'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('截图接续运行中的对象会话并恢复被覆盖聊天', (tester) async {
    final fixture = PerformanceAuditFixture();
    final settings = MemoryAssistantSettingsStore()
      ..permissionMode = AssistantPermissionMode.standard;
    final model = ScriptedModel([
      (_) => toolResponse('capture-device', 'getSchedule', {}),
      (_) => textResponse('已结束'),
    ]);
    final assistant = AssistantController(
      sessionStore: fixture.sessions,
      settingsStore: settings,
      unifiedReader: DriftUnifiedReader(fixture.database),
      missions: fixture.missions,
      goals: fixture.goals,
      modelOverrides: {'deepseek-chat': model},
    );
    final voice = AssistantVoiceController(_SilentSpeech());
    addTearDown(() async {
      assistant.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await assistant.close();
      assistant.dispose();
      voice.dispose();
      await fixture.dispose();
    });
    await assistant.initialize();
    final creation = fixture.missions.prepareCreation(
      title: '隔离截图验证',
      scheduledDate: '2026-11-09',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 15,
    );
    await fixture.missions.createPrepared(creation);
    await assistant.openMissionReference(
      (await fixture.missions.reader.findAllDetails()).single.mission.id,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (_, child) => AssistantScope(
          controller: assistant,
          development: DevelopmentModeController(supported: false),
          voice: voice,
          missions: fixture.missions,
          goals: fixture.goals,
          child: child!,
        ),
        home: const Scaffold(body: Center(child: AssistantLauncher())),
      ),
    );
    await tester.pumpAndSettle();
    final run = assistant.send('查询安排');
    for (var i = 0; i < 200 && assistant.operations.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      assistant.operations.single.status,
      AssistantOperationStatus.waitingConfirmation,
    );
    final id = assistant.currentSessionId;
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher),
    );
    final bytes = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    expect(await launcher.openCapturedScreen(bytes), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(assistant.currentSessionId, id);
    await tester.enterText(find.byKey(const Key('assistant-input')), '保留截图问题');
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('覆盖页面')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(await launcher.openCapturedScreen(bytes), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('覆盖页面'), findsNothing);
    expect(find.text('保留截图问题'), findsOneWidget);
    expect(assistant.currentSessionId, id);
    expect(assistant.attachmentsFor(assistant.draftKey), hasLength(2));
    assistant.stop();
    await run;
  });
}

class _SilentSpeech implements AssistantSpeech {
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
