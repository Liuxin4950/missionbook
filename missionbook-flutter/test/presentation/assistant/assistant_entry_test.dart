import 'package:mission_book/application/notifications/notification_ports.dart';
import 'package:mission_book/application/notifications/pending_request_notifications.dart';
import 'package:mission_book/data/assistant/drift_proactive_inbox_store.dart';
import 'package:mission_book/domain/entities/proactive_inbox.dart';
import 'package:mission_book/domain/rules/interaction_rules.dart';
import 'dart:async';
import 'package:agent_core/agent_core.dart';
import 'package:mission_book/application/assistant/assistant_model_catalog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mission_book/application/assistant/assistant_media.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_settings.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/assistant/assistant_chat_read_aloud.dart';
import 'package:mission_book/application/assistant/assistant_voice_call.dart';
import 'package:mission_book/application/assistant/pending_request_service.dart';
import 'package:mission_book/application/assistant/assistant_pending_adapters.dart';
import 'package:mission_book/application/analysis/analysis_service.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/application/settings/device_capability_ports.dart';
import 'package:mission_book/application/settings/device_capability_service.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/application/records/record_service.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/analysis/drift_analysis_store.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/data/repositories/drift_record_repository.dart';
import 'package:mission_book/domain/entities/goal_entities.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_launcher.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_markdown.dart';
import 'package:mission_book/presentation/assistant/shared/pending_request_center.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_settings_page.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_planning_settings.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_model_settings_page.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_model_picker.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_interaction_card.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_provider_edit_page.dart';
import 'package:mission_book/presentation/assistant/settings/assistant_speech_settings_page.dart';
import 'package:mission_book/presentation/records/shared/record_shared.dart';
import 'package:mission_book/presentation/records/list/records_page.dart';
import 'package:mission_book/presentation/widgets/app_common_widgets.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';

import '../../support/assistant_fakes.dart';
import '../../support/me_fakes.dart';
import '../../support/platform_ports_fakes.dart';
import '../../support/service_fixtures.dart';
import 'package:mission_book/application/platform/platform_ports.dart';
import 'package:mission_book/presentation/shell/app_shell.dart';
import 'package:mission_book/presentation/missions/detail/mission_detail_page.dart';
import 'package:mission_book/presentation/widgets/detail_pane.dart';

const _captureDir = String.fromEnvironment('UI_CAPTURE_DIR');
final _screen = GlobalKey();

Future<void> capture(WidgetTester tester, String name) async {
  if (_captureDir.isEmpty) return;
  final providers = tester
      .widgetList<Image>(find.byType(Image))
      .map((image) => image.image)
      .toList();
  await tester.runAsync(() async {
    for (final provider in providers) {
      await precacheImage(provider, _screen.currentContext!);
    }
    await precacheImage(
      const ResizeImage(
        AssetImage('assets/illustrations/paper-leaf-background.png'),
        width: 1024,
      ),
      _screen.currentContext!,
    );
  });
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 250));
  final boundary =
      _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await Directory(_captureDir).create(recursive: true);
    await File(
      '$_captureDir/$name.png',
    ).writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

class TestSpeech implements AssistantSpeech {
  void Function(String)? emit;
  VoidCallback? finish;
  int starts = 0;
  int cancels = 0;
  int stops = 0;
  bool available = true;
  Completer<bool>? startGate;
  Completer<void>? stopGate;
  void Function(String)? fail;
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async {
    starts++;
    emit = onText;
    finish = onDone;
    fail = onError;
    return startGate == null ? available : await startGate!.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (stopGate != null) await stopGate!.future;
    finish?.call();
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }
}

class _TestSpeechOutput implements AssistantCallAudio {
  @override
  Stream<Uint8List> get audioFrames => const Stream.empty();
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  Future<void> setSpeechRate(double rate) async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> startCapture() async {}
  @override
  Future<void> stopCapture() async {}
  @override
  Future<void> stopSpeaking() async {}
}

/// 用可控完成信号停在流式阶段，复用页面与内存数据库验证真实约束链。
class _StreamingReplyModel extends ScriptedModel
    implements StreamingAgentModel {
  _StreamingReplyModel(this.reply) : super([]);

  final String reply;
  final finish = Completer<void>();

  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    yield ModelTextDelta(0, reply);
    await cancellation.wait(finish.future);
    yield ModelCompleted(textResponse(reply));
  }
}

class _BrokenToolModel extends ScriptedModel implements StreamingAgentModel {
  _BrokenToolModel() : super([]);

  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    requests.add(request);
    yield const ModelTextDelta(0, '正在创建学习 Java 目标。');
    throw const ModelException(
      'invalid_tool_arguments',
      '工具参数格式不完整，这批操作未执行。请重试或缩小任务范围。',
    );
  }
}

class _TestCapabilityGateway implements DeviceCapabilityGateway {
  _TestCapabilityGateway(this.snapshot);

  DeviceCapabilitySnapshot snapshot;
  final requests = <DeviceCapabilityKind>[];
  final openedSettings = <DeviceCapabilityKind>[];

  DeviceCapabilitySnapshot _copy({bool? notifications, bool? overlayEnabled}) =>
      DeviceCapabilitySnapshot(
        platform: snapshot.platform,
        notifications: notifications ?? snapshot.notifications,
        executionNotifications: snapshot.executionNotifications,
        exactAlarms: snapshot.exactAlarms,
        overlayEnabled: overlayEnabled ?? snapshot.overlayEnabled,
        usageEnabled: snapshot.usageEnabled,
        usageGranted: snapshot.usageGranted,
        usagePaused: snapshot.usagePaused,
      );

  @override
  Future<DeviceCapabilitySnapshot> read() async => snapshot;

  @override
  Future<void> request(DeviceCapabilityKind kind) async {
    requests.add(kind);
    if (kind == DeviceCapabilityKind.overlay) {
      snapshot = _copy(overlayEnabled: true);
    } else if (kind == DeviceCapabilityKind.notifications) {
      snapshot = _copy(notifications: true);
    }
  }

  @override
  Future<void> openSettings(DeviceCapabilityKind kind) async {
    openedSettings.add(kind);
  }

  @override
  Future<void> configureUsage({bool? enabled, bool? paused}) async {}

  @override
  Future<bool> toggleAssistantOverlay() async {
    final next = !(snapshot.overlayEnabled ?? false);
    snapshot = _copy(overlayEnabled: next);
    return next;
  }
}

class _UnavailableGoalRepository extends DriftGoalRepository {
  _UnavailableGoalRepository(super.database);

  @override
  Future<void> create(Goal goal) async {
    throw Exception('模拟无法确认结果的存储异常');
  }
}

class _OutlineOnlyLibrary implements PlanningLibrary {
  @override
  Future<Map<String, Object?>> outline(
    String id, {
    int offset = 0,
    int limit = 30,
    int? maxResultBytes,
    CancellationToken? token,
  }) async => {
    'fileId': id,
    'name': '长文档.pdf',
    'version': 'v1',
    'kind': 'pdf',
    'offset': offset,
    'total': 80,
    'returned': 30,
    'items': [
      {'title': '第一章', 'page': 1, 'depth': 0},
    ],
    'hasMore': true,
    'nextOffset': offset + 30,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() => PlatformPortsScope.installFallback(buildTestPlatformPorts()));
  var currentTextScale = 1.0;
  setUpAll(() async {
    if (_captureDir.isEmpty) return;
    final font = FontLoader('UiPreview');
    font.addFont(
      File(
        Platform.isWindows
            ? 'C:/Windows/Fonts/msyh.ttc'
            : '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    await font.load();
    final codeFont = FontLoader('monospace');
    codeFont.addFont(
      File(
        Platform.isWindows
            ? 'C:/Windows/Fonts/msyh.ttc'
            : '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    await codeFont.load();
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late AssistantController assistant;
  late AssistantVoiceController voice;
  late TestSpeech speech;
  late RecordService records;
  late AnalysisService analysis;
  late String missionId;
  late MotionSettings motion;

  setUp(() async {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => DateTime.utc(2026, 10, 29),
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    records = RecordService(DriftRecordRepository(database), missions);
    analysis = AnalysisService(
      store: DriftAnalysisStore(database),
      mainBusy: () => false,
      model: (profile, {imageKey, mime, json = false}) async => '摘要',
    );
    await createMissionForTest(
      missions,
      title: '复习布局',
      scheduledDate: '2026-10-30',
      timeZone: 'Asia/Shanghai',
      plannedDurationMinutes: 30,
    );
    // 初始化阶段只准备一条任务；用例的编号必须来自这条唯一记录。
    missionId = (await missions.reader.findAllDetails()).single.mission.id;
    speech = TestSpeech();
    voice = AssistantVoiceController(speech);
    motion = MotionSettings(read: () async => null, write: (_) async {});
  });

  tearDown(() async {
    await assistant.close();
    assistant.dispose();
    voice.dispose();
    motion.dispose();
    await missions.dispose();
    await goals.dispose();
    await analysis.dispose();
    await database.close();
  });

  void assistantTest(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        assistant.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => assistant.close());
      }
    });
  }

  Future<void> mount(
    WidgetTester tester,
    ScriptedModel model, {
    double width = 390,
    double height = 844,
    double textScale = 1,
    bool shell = false,
    bool realDetail = false,
    bool recordsPage = false,
    bool settingsPage = false,
    bool chatPage = false,
    bool dark = false,
    DriftProactiveInboxStore? inbox,
    Future<AssistantAttachment?> Function()? pickAvatar,
    bool initializeAssistant = true,
    MemoryAssistantSettingsStore? settingsStore,
    AssistantModelCatalog modelCatalog = const AssistantModelCatalog(),
    DevelopmentModeController? development,
    PendingRequestService? pendingRequests,
    PendingRequestNotifier? delivery,
    Stream<String> openRequests = const Stream.empty(),
    DeviceCapabilityService? deviceCapabilities,
    PlanningLibrary? library,
    PlanningScheduleService? planningSchedules,
    bool readAloud = false,
  }) async {
    currentTextScale = textScale;
    final dev = development ?? DevelopmentModeController(supported: false);
    tester.view.resetViewInsets();
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      proactiveInboxStore: inbox,
      settingsStore: settingsStore ?? MemoryAssistantSettingsStore(),
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model},
      modelCatalog: modelCatalog,
      library: library,
      planningSchedules: planningSchedules,
    );
    if (initializeAssistant) await assistant.initialize();
    final reader = readAloud
        ? AssistantChatReadAloud(assistant, _TestSpeechOutput())
        : null;
    final theme = dark ? AppTheme.dark : AppTheme.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: _captureDir.isEmpty
            ? theme
            : theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'UiPreview'),
                listTileTheme: theme.listTileTheme.copyWith(
                  titleTextStyle: theme.listTileTheme.titleTextStyle?.copyWith(
                    fontFamily: 'UiPreview',
                  ),
                  subtitleTextStyle: theme.listTileTheme.subtitleTextStyle
                      ?.copyWith(fontFamily: 'UiPreview'),
                ),
                dialogTheme: theme.dialogTheme.copyWith(
                  titleTextStyle: theme.dialogTheme.titleTextStyle?.copyWith(
                    fontFamily: 'UiPreview',
                  ),
                  contentTextStyle: theme.dialogTheme.contentTextStyle
                      ?.copyWith(fontFamily: 'UiPreview'),
                ),
                filledButtonTheme: FilledButtonThemeData(
                  style: theme.filledButtonTheme.style!.copyWith(
                    textStyle: WidgetStatePropertyAll(
                      theme.textTheme.labelLarge!.copyWith(
                        fontFamily: 'UiPreview',
                      ),
                    ),
                  ),
                ),
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style: theme.outlinedButtonTheme.style!.copyWith(
                    textStyle: WidgetStatePropertyAll(
                      theme.textTheme.labelLarge!.copyWith(
                        fontFamily: 'UiPreview',
                      ),
                    ),
                  ),
                ),
                textButtonTheme: TextButtonThemeData(
                  style: theme.textButtonTheme.style!.copyWith(
                    textStyle: WidgetStatePropertyAll(
                      theme.textTheme.labelLarge!.copyWith(
                        fontFamily: 'UiPreview',
                      ),
                    ),
                  ),
                ),
              ),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(currentTextScale)),
          child: MotionSettingsHost(
            settings: motion,
            child: AssistantScope(
              controller: assistant,
              development: dev,
              voice: voice,
              readAloud: reader,
              missions: missions,
              goals: goals,
              backup: TestBackup(),
              device: TestAppDevice(),
              deviceCapabilities: deviceCapabilities,
              pendingRequests: pendingRequests,
              requestDelivery: delivery,
              onAssistantConversationVisibilityChanged: delivery == null
                  ? null
                  : (visible) {
                      delivery.setConversation(
                        visible ? assistant.matchesConversation : null,
                      );
                    },
              child: RecordScope(
                service: records,
                analysis: analysis,
                child: RepaintBoundary(key: _screen, child: child!),
              ),
            ),
          ),
        ),
        home: settingsPage
            ? AssistantSettingsPage(
                controller: assistant,
                pickAvatar: pickAvatar,
              )
            : shell
            ? AppShell(
                assistant: assistant,
                pendingRequests: pendingRequests,
                requestDelivery: delivery,
                pendingRequestOpenRequests: openRequests,
                missionService: missions,
                goalService: goals,
                backupService: TestBackup(),
                device: TestAppDevice(),
                clock: () => DateTime.utc(2026, 10, 29),
              )
            : realDetail
            ? MissionDetailPage(missionId: missionId, missionService: missions)
            : recordsPage
            ? RecordsPage(missionId: missionId)
            : chatPage
            ? AssistantPage(controller: assistant, development: dev)
            : AssistantSurface(
                missionId: missionId,
                child: Scaffold(
                  appBar: AppBar(title: const Text('原任务页面')),
                  body: ListView(
                    children: const [
                      TextField(
                        key: Key('original-draft'),
                        decoration: InputDecoration(labelText: '原页面草稿'),
                      ),
                      ExpansionTile(
                        title: Text('原步骤'),
                        initiallyExpanded: true,
                        children: [Text('保留展开内容')],
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpUntil(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(condition(), isTrue);
  }

  assistantTest('窄屏从助手设置进入执行策略与定时任务，返回、新建和取消各自响应', (tester) async {
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
    );
    addTearDown(schedules.dispose);
    await schedules.start();
    await mount(
      tester,
      ScriptedModel([]),
      settingsPage: true,
      width: 320,
      planningSchedules: schedules,
    );
    for (final key in [
      'assistant-execution-settings-entry',
      'assistant-planning-schedules-entry',
    ]) {
      final entry = find.byKey(Key(key));
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byIcon(Icons.arrow_back)),
        const Size.square(AppMetrics.iconMd),
      );
      if (key == 'assistant-execution-settings-entry') {
        expect(
          find.byKey(const Key('execution-preset-balanced')),
          findsOneWidget,
        );
        expect(find.text('推荐预设'), findsOneWidget);
      } else {
        final add = find.byKey(const Key('planning-schedule-add-button'));
        expect(
          tester.getSize(add),
          const Size.square(AppMetrics.touchTargetMin),
        );
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.text('保存'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(schedules.tasks, isEmpty);
      }
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(entry, findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  for (final width in [390.0, 768.0, 1578.0]) {
    assistantTest('应用设置进入同一助手设置并导出数据 $width', (tester) async {
      await mount(
        tester,
        ScriptedModel([]),
        width: width,
        height: 956,
        shell: true,
      );
      final meNavigation = find.byKey(const ValueKey('navigation-item-3'));
      await tester.ensureVisible(meNavigation);
      await tester.tap(meNavigation);
      await tester.pumpAndSettle();
      await capture(tester, 'me-page-${width.toInt()}');
      final meSettings = find.byKey(const Key('me-settings'));
      await tester.ensureVisible(meSettings);
      await tester.tap(meSettings);
      await tester.pumpAndSettle();
      await capture(tester, 'app-settings-${width.toInt()}');
      final assistantEntry = find.byKey(const Key('settings-assistant-entry'));
      await tester.ensureVisible(assistantEntry);
      await tester.tap(assistantEntry);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AssistantSettingsPage>(find.byType(AssistantSettingsPage))
            .controller,
        same(assistant),
      );
      if (_captureDir.isNotEmpty) {
        await capture(tester, 'assistant-settings-${width.toInt()}');
        await tester.tap(
          find.byKey(const Key('assistant-model-settings-entry')),
        );
        await tester.pumpAndSettle();
        await capture(tester, 'model-settings-${width.toInt()}');
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assistant-speech-settings-entry')),
        );
        await tester.pumpAndSettle();
        await capture(tester, 'speech-settings-${width.toInt()}');
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
      }
      final exportEntry = find.byKey(const Key('assistant-backup-entry'));
      Future<void> revealInNearestScrollView(Finder target) async {
        final element = tester.element(target);
        final scrollable = Scrollable.of(element);
        await scrollable.position.ensureVisible(
          element.findRenderObject()!,
          alignment: 0.8,
          duration: Duration.zero,
        );
        await tester.pumpAndSettle();
      }

      await revealInNearestScrollView(exportEntry);
      await tester.tap(exportEntry);
      await tester.pumpAndSettle();
      final export = find.byKey(const Key('backup-export'));
      await revealInNearestScrollView(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup-scope-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('已取消保存，可以随时重新导出'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'settings-export-${width.toInt()}');
    });
  }

  assistantTest('助手设置离开前可保留输入或明确放弃，返回原设置工作区', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1578,
      height: 956,
      shell: true,
    );
    await tester.tap(find.byKey(const ValueKey('navigation-item-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('me-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-assistant-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-model-settings-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-add-provider')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      '未保存的测试输入',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('放弃添加服务修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('未保存的测试输入'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    // 放弃后回到服务目录总览，再返回才是助手设置页。
    expect(find.byType(AssistantModelSettingsPage), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantSettingsPage), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantSettingsPage), findsNothing);
    expect(find.byKey(const Key('settings-assistant-entry')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('从应用设置直接进入未初始化的助手设置会先回填再保存', (tester) async {
    final store = MemoryAssistantSettingsStore()
      ..persona = const AssistantPersona(name: '原有角色')
      ..profileId = 'deepseek';
    await mount(
      tester,
      ScriptedModel([]),
      width: 1106,
      height: 956,
      shell: true,
      initializeAssistant: false,
      settingsStore: store,
    );
    expect(assistant.initialized, isFalse);
    await tester.tap(find.byKey(const ValueKey('navigation-item-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('me-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-assistant-entry')));
    await pumpUntil(tester, () => assistant.initialized);
    await tester.pumpAndSettle();
    expect(find.textContaining('原有角色'), findsOneWidget);
    expect(find.textContaining('DeepSeek'), findsWidgets);
    await tester.tap(find.byKey(const Key('assistant-persona-section')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-persona-name')),
      '新角色',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(tester, () => store.persona.name == '新角色');
    expect(store.profileId, 'deepseek');
    expect(find.textContaining('设置未保存'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  assistantTest('助手欢迎页在桌面、平板和手机切换保留输入与真实会话侧栏', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1578,
      height: 956,
      shell: true,
    );
    final brand = find.byKey(const Key('navigation-brand'));
    final rail = find.byKey(const Key('navigation-rail-width'));
    final launcher = find.byKey(const Key('assistant-launcher')).hitTestable();
    final railCenter = tester.getCenter(rail).dx;
    // 品牌字标、图标＋标签组合都对准侧栏中线。
    expect(tester.getCenter(brand).dx, closeTo(railCenter, 1));
    final icon = tester.getRect(find.byKey(const Key('navigation-icon-0')));
    final label = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('navigation-item-0')),
        matching: find.text('今天'),
      ),
    );
    expect(icon.expandToInclude(label).center.dx, closeTo(railCenter, 1));
    // 展开态圆形助手入口与侧栏中线对齐，不跟随导航图标贴左。
    expect(tester.getCenter(launcher).dx, closeTo(railCenter, .5));
    await tester.tap(find.byKey(const Key('assistant-launcher')).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await tester.pumpAndSettle();

    // 1578 分屏：右栏按 50:50 夹取，面板未到 1000 时会话侧栏收起，
    // 顶栏入口仍在；输入区宽度等于真实右栏宽度而不是整窗。
    final composer = find.byKey(const Key('assistant-composer'));
    final splitPaneWidth = tester.getSize(find.byType(AssistantPage)).width;
    expect(splitPaneWidth, lessThanOrEqualTo(AppLayout.assistantPaneMaxWidth));
    expect(splitPaneWidth, lessThan(1578 - 176 - AppLayout.splitDoorWidth));
    expect(find.byKey(const Key('assistant-sidebar-new')), findsNothing);
    expect(find.byKey(const Key('assistant-history')), findsNothing);
    expect(find.byKey(const Key('assistant-sidebar-open')), findsOneWidget);
    expect(find.byKey(const Key('assistant-settings')), findsOneWidget);
    expect(find.text('助手设置与数据导出'), findsNothing);

    // 拖动只改变宽度，不再贴边吸附或折叠；点击分隔门才进入全屏。
    final door = find.byKey(const Key('pane-split-door'));
    expect(door, findsOneWidget);
    final doorRect = tester.getRect(door);
    final drag = await tester.startGesture(doorRect.center);
    await drag.moveBy(const Offset(-800, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-sidebar-new')), findsNothing);
    await tester.tap(door);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-sidebar-new')), findsOneWidget);
    expect(find.byKey(const Key('assistant-history')), findsNothing);
    expect(find.byKey(const Key('assistant-sidebar-open')), findsNothing);
    final modeSwitch = find.byKey(const Key('assistant-mode-switch'));
    expect(modeSwitch, findsOneWidget);
    expect(tester.getSize(modeSwitch).height, AppMetrics.touchTargetMin);
    // 会话侧栏按右栏正文实际宽度决定显示，输入区只占侧栏外的剩余宽度。
    expect(
      tester.getSize(find.byType(AssistantPage)).width,
      greaterThanOrEqualTo(AppLayout.assistantSidebarBreakpoint),
    );
    expect(
      tester.getSize(composer).width,
      lessThan(tester.getSize(find.byType(AssistantPage)).width),
    );
    expect(find.byKey(const Key('assistant-history-search')), findsNothing);
    // 展开时应按完整侧栏宽度排版，避免长标题与搜索行在动画首帧被挤出。
    final sidebarBack = find.descendant(
      of: find.byKey(const Key('assistant-sidebar-pane')),
      matching: find.byIcon(Icons.arrow_back),
    );
    expect(tester.getSize(sidebarBack), const Size.square(AppMetrics.iconMd));
    await tester.tap(find.byKey(const Key('assistant-sidebar-collapse')));
    await tester.pumpAndSettle();
    expect(tester.getSize(sidebarBack), const Size.square(AppMetrics.iconMd));
    for (final key in [
      'assistant-sidebar-expand',
      'assistant-new-session',
      'assistant-settings',
    ]) {
      final button = find.byKey(Key(key));
      final surface = find.descendant(of: button, matching: find.byType(Material));
      final icon = find.descendant(of: button, matching: find.byType(Icon));
      expect(tester.getSize(button), const Size.square(AppMetrics.touchTargetMin));
      expect(tester.getSize(surface), const Size.square(AppMetrics.iconButtonSurface));
      expect(tester.getSize(icon), tester.getSize(sidebarBack));
    }
    await tester.tap(find.byKey(const Key('assistant-sidebar-expand')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    // 宽屏搜索直接过滤侧栏会话，不再跳到独立的会话记录页。
    final sidebarSearch = find.byKey(
      const Key('assistant-sidebar-search-input'),
    );
    expect(sidebarSearch, findsOneWidget);
    final modeSwitchRect = tester.getRect(modeSwitch);
    final sidebarSearchRect = tester.getRect(sidebarSearch);
    expect(modeSwitchRect.left, sidebarSearchRect.left);
    expect(
      modeSwitchRect.right,
      tester.getRect(find.byKey(const Key('assistant-sidebar-new'))).right,
    );
    expect(
      tester.getCenter(sidebarSearch).dy,
      closeTo(
        tester.getCenter(find.byKey(const Key('assistant-sidebar-new'))).dy,
        1,
      ),
    );
    await tester.enterText(sidebarSearch, '不存在的会话名称');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的会话'), findsOneWidget);
    expect(find.byKey(const Key('assistant-history-search')), findsNothing);
    await tester.enterText(sidebarSearch, '');
    await tester.pumpAndSettle();
    final pane = tester
        .widget<DetailPaneHost>(find.byType(DetailPaneHost))
        .controller;
    tester.view.physicalSize = const Size(2560, 1440);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('assistant-page-content'))).width,
      2560,
    );
    expect(
      tester.getSize(find.byKey(const Key('assistant-sidebar-pane'))).width,
      288,
    );
    expect(tester.takeException(), isNull);

    pane.restorePaneSplit();
    tester.view.physicalSize = const Size(1578, 956);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant-input')), '缩放保留的输入');
    await capture(tester, 'assistant-welcome-1578');
    for (final width in [768.0, 390.0]) {
      tester.view.physicalSize = Size(width, 956);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant-sidebar-new')), findsNothing);
      expect(
        find
                .byKey(const Key('assistant-mode-switch-compact'))
                .evaluate()
                .length +
            find.byKey(const Key('assistant-mode-switch')).evaluate().length,
        1,
      );
      expect(find.byKey(const Key('assistant-history')), findsNothing);
      expect(find.byKey(const Key('assistant-sidebar-open')), findsOneWidget);
      expect(find.byKey(const Key('assistant-settings')), findsOneWidget);
      expect(find.text('缩放保留的输入'), findsOneWidget);
      expect(tester.getSize(composer).width, width);
      if (width == 390) {
        final trigger = find.byKey(const Key('assistant-mode-switch-compact'));
        final settings = find.byKey(const Key('assistant-settings'));
        expect(tester.getSize(trigger).height, AppMetrics.touchTargetMin);
        expect(tester.getSize(trigger).width, lessThan(width / 3));
        expect(
          tester.getSize(settings),
          const Size.square(AppMetrics.touchTargetMin),
        );
        await tester.tap(find.byTooltip('当前模式：规划').hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text('开发').hitTestable());
        await tester.pumpAndSettle();
        expect(find.byTooltip('当前模式：开发'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('当前模式：开发').hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text('规划').hitTestable());
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await capture(tester, 'assistant-welcome-${width.toInt()}');
    }
  });

  assistantTest('侧栏创建文件夹、搜索已折叠目录并在目录中新建会话', (tester) async {
    await mount(
      tester,
      ScriptedModel([(_) => textResponse('收到')]),
      width: 1440,
      chatPage: true,
    );
    await tester.enterText(find.byKey(const Key('assistant-input')), '排练安排');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => assistant.conversations.isNotEmpty && !assistant.isBusy,
    );
    await tester.pumpAndSettle();
    final id = assistant.currentSessionId!;
    await tester.tap(find.byKey(ValueKey('assistant-sidebar-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-folder-name')),
      '合唱团',
    );
    await tester.pump();
    await tester.tap(find.text('创建并移入'));
    await pumpUntil(tester, () => assistant.currentFolderName == '合唱团');
    await tester.pumpAndSettle();
    expect(assistant.currentFolderName, '合唱团');
    await tester.tap(find.text('合唱团'));
    await tester.pumpAndSettle();
    final tile = find.byKey(ValueKey('assistant-sidebar-$id'));
    expect(tile, findsNothing);
    final search = find.byKey(const Key('assistant-sidebar-search-input'));
    await tester.enterText(search, '合唱团');
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
    await tester.tap(find.byTooltip('在合唱团中新建会话'));
    await pumpUntil(
      tester,
      () => !assistant.isBusy && assistant.currentSessionId == null,
    );
    await tester.pumpAndSettle();
    expect(assistant.currentSessionId, isNull);
    expect(assistant.currentFolderName, '合唱团');
  });

  assistantTest('助手图标提示显示时缩放窗口可正常重排', (tester) async {
    await mount(tester, ScriptedModel([]), width: 390);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    try {
      await mouse.moveTo(
        tester.getCenter(find.byKey(const Key('assistant-settings'))),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('助手设置'), findsOneWidget);
      for (final width in [1440.0, 768.0, 320.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    } finally {
      await mouse.removePointer();
    }
  });

  assistantTest('聊天语音按光标替换选区，完成只回填而不自动发送', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    final input = tester
        .widget<TextField>(find.byKey(const Key('assistant-input')))
        .controller!;
    input.value = const TextEditingValue(
      text: '早上旧安排晚上',
      selection: TextSelection(baseOffset: 2, extentOffset: 5),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => voice.listening);
    await tester.pump();
    speech.emit!('读书');
    await tester.pump();
    expect(input.text, '早上读书晚上');
    expect(find.byTooltip('结束录音并转文字'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(tester, () => !voice.busy && !voice.listening);
    await tester.pump();
    expect(input.text, '早上读书晚上');
    expect(input.selection.baseOffset, 4);
    expect(assistant.transcript, isEmpty);
    expect(find.byTooltip('发送'), findsOneWidget);
    speech.emit!('迟到结果');
    await tester.pump();
    expect(input.text, '早上读书晚上');
    await capture(tester, 'voice-review');
  });

  assistantTest('窄屏朗读在顶栏右端，输入区保留麦克风，设置可从侧栏打开', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true, readAloud: true);
    final speaker = find.byKey(const Key('assistant-read-aloud'));
    final composer = find.byKey(const Key('assistant-composer'));
    expect(find.descendant(of: composer, matching: speaker), findsNothing);
    expect(
      find.descendant(
        of: composer,
        matching: find.byKey(const Key('assistant-composer-voice')),
      ),
      findsOneWidget,
    );
    for (final width in [320.0, 390.0]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(speaker).dx,
        greaterThan(
          tester.getCenter(find.byKey(const Key('assistant-new-session'))).dx,
        ),
      );
      expect(
        tester.getRect(speaker).bottom,
        lessThan(tester.getRect(composer).top),
      );
      expect(
        tester.getSize(speaker).width,
        greaterThanOrEqualTo(AppMetrics.touchTargetMin),
      );
      expect(tester.takeException(), isNull);
    }
    await capture(tester, 'assistant-reader-header');
    await tester.tap(find.byKey(const Key('assistant-sidebar-open')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('assistant-drawer-settings')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('assistant-sidebar-drawer-close')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('开启语音朗读'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-read-aloud')));
    await tester.pump();
    expect(find.byTooltip('关闭语音朗读'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-read-aloud')));
    await tester.pump();
    expect(find.byTooltip('开启语音朗读'), findsOneWidget);
    final reader = AssistantScope.of(
      tester.element(find.byKey(const Key('assistant-read-aloud'))),
    ).readAloud!;
    await tester.runAsync(reader.close);
    reader.dispose();
  });

  assistantTest('取消聊天录音恢复原稿与光标，并隔离迟到识别', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    final input = tester
        .widget<TextField>(find.byKey(const Key('assistant-input')))
        .controller!;
    const before = TextEditingValue(
      text: '保留这段文字',
      selection: TextSelection.collapsed(offset: 2),
    );
    input.value = before;
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => voice.listening);
    await tester.pump();
    speech.emit!('临时识别');
    await tester.pump();
    expect(find.text('保留临时识别这段文字'), findsOneWidget);
    expect(
      find.text(assistantVoicePhaseTitle(AssistantVoicePhase.listening)),
      findsOneWidget,
    );
    await capture(tester, 'voice-recording');
    expect(input.text, '保留临时识别这段文字');
    await tester.tap(find.byTooltip('取消本次语音').first);
    await pumpUntil(tester, () => !voice.busy);
    await tester.pump();
    expect(input.value, before);
    expect(assistant.draft, before.text);
    speech.emit!('取消后返回');
    await tester.pump();
    expect(input.value, before);
    expect(speech.cancels, 1);
  });

  assistantTest('语音准备期间可取消，迟到授权不重开录音，随后可重试', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    speech.startGate = Completer<bool>();
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await tester.pump();
    expect(voice.starting, isTrue);
    await tester.tap(find.byTooltip('取消本次语音').first);
    await pumpUntil(tester, () => !voice.busy);
    await tester.pump();
    speech.startGate!.complete(true);
    await tester.pump();
    expect(voice.listening, isFalse);
    speech.startGate = null;
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => voice.listening);
    await tester.pump();
    expect(speech.starts, 2);
    await tester.tap(find.byTooltip('取消本次语音').first);
    await pumpUntil(tester, () => !voice.busy);
    await tester.pump();
  });

  assistantTest('语音权限拒绝可见且能重试，转写中取消仍保留原稿', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    await tester.enterText(find.byKey(const Key('assistant-input')), '原稿');
    speech.available = false;
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => !voice.starting);
    await tester.pump();
    expect(find.textContaining('麦克风未获授权'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('assistant-input')))
          .controller!
          .text,
      '原稿',
    );
    speech.available = true;
    speech.stopGate = Completer<void>();
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => voice.listening);
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await tester.pump();
    expect(voice.stopping, isTrue);
    await tester.tap(find.byTooltip('取消本次语音').first);
    await pumpUntil(tester, () => !voice.busy);
    await tester.pump();
    speech.emit!('取消后的识别');
    speech.stopGate!.complete();
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('assistant-input')))
          .controller!
          .text,
      '原稿',
    );
    expect(assistant.transcript, isEmpty);
  });

  for (final (width, height, scale) in [
    (320.0, 568.0, 2.0),
    (1024.0, 768.0, 1.0),
  ]) {
    assistantTest('录音与转写操作在 $width 宽 $scale 字号可取消和完成', (tester) async {
      await mount(
        tester,
        ScriptedModel([]),
        chatPage: true,
        width: width,
        height: height,
        textScale: scale,
      );
      await tester.tap(find.byKey(const Key('assistant-composer-voice')));
      await pumpUntil(tester, () => voice.listening);
      await tester.pump();
      expect(find.text('完成'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('assistant-send')));
      await pumpUntil(tester, () => !voice.busy && !voice.listening);
      await tester.pump();
      expect(find.byTooltip('语音输入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('后台取消共享语音时恢复聊天原稿并保存，旧结果不再回填', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    await tester.enterText(find.byKey(const Key('assistant-input')), '原稿');
    await tester.tap(find.byKey(const Key('assistant-composer-voice')));
    await pumpUntil(tester, () => voice.listening);
    speech.emit!('暂存');
    await tester.pump();
    await voice.cancel();
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('assistant-input')))
          .controller!
          .text,
      '原稿',
    );
    expect(assistant.draft, '原稿');
    speech.emit!('迟到');
    await tester.pump();
    expect(assistant.draft, '原稿');
  });

  assistantTest('语音单独校验保存，试用识别不改聊天草稿也不创建会话', (tester) async {
    final store = MemoryAssistantSettingsStore()
      ..persona = const AssistantPersona(name: '保留角色');
    await mount(tester, ScriptedModel([]), settingsStore: store);
    voice.editText('聊天已有语音草稿');
    final trial = TestSpeech();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantSpeechSettingsPage(
          controller: assistant,
          createVoiceTest: () => AssistantVoiceController(trial),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-speech-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('录音转写服务').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('assistant-save-settings')),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const Key('assistant-speech-endpoint')),
      'https://example.invalid/v1/audio/transcriptions',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-speech-model')),
      'transcribe-test',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-speech-credential')),
      'fake-speech-test-key',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await tester.pumpAndSettle();
    expect(store.speech.model, 'transcribe-test');
    expect(store.transcriptionCredential, 'fake-speech-test-key');
    expect(store.credential, 'test-credential');
    expect(store.persona.name, '保留角色');
    expect(store.profileId, 'deepseek-chat');
    await tester.scrollUntilVisible(
      find.byKey(const Key('assistant-speech-test')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('assistant-speech-test')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('speech-test-record')));
    await tester.pump();
    trial.emit!('独立识别结果');
    await tester.pump();
    await tester.tap(find.byKey(const Key('speech-test-record')));
    await tester.pumpAndSettle();
    expect(find.text('独立识别结果'), findsOneWidget);
    expect(voice.text, '聊天已有语音草稿');
    expect(assistant.currentSessionId, isNull);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(trial.cancels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 768.0]) {
    assistantTest('独立 AI 与语音页在 $width 宽双倍字号可滚动操作', (tester) async {
      await mount(
        tester,
        ScriptedModel([]),
        width: width,
        height: 844,
        textScale: 2,
      );
      Widget wrap(Widget home) => MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: home,
      );
      await tester.pumpWidget(
        wrap(AssistantModelSettingsPage(controller: assistant)),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('assistant-add-provider')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const Key('assistant-add-provider')),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        wrap(AssistantSpeechSettingsPage(controller: assistant)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistant-speech-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('录音转写服务').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('assistant-speech-credential')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const Key('assistant-speech-credential')),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (width, textScale, dark) in [
    (320.0, 2.0, false),
    (1106.0, 1.0, false),
    (1106.0, 1.0, true),
  ]) {
    assistantTest('角色置顶且操作权限默认折叠并可保存 $width dark=$dark', (tester) async {
      await mount(
        tester,
        ScriptedModel([]),
        width: width,
        height: 956,
        textScale: textScale,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: AssistantSettingsPage(controller: assistant),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('角色与风格')).dy,
        lessThan(tester.getTopLeft(find.text('AI 模型')).dy),
      );
      final mode = find.byKey(const Key('assistant-permission-full'));
      final permissionTitle = find.text('操作权限');
      final permissionValue = find.descendant(
        of: find.byKey(const Key('assistant-permission-section')),
        matching: find.text(assistant.permissionMode.label),
      );
      expect(mode, findsNothing);
      await tester.ensureVisible(permissionTitle);
      await tester.pumpAndSettle();
      final permissionHelp = find.byKey(const ValueKey('help-操作权限'));
      expect(
        tester.getTopLeft(permissionValue).dx,
        greaterThan(tester.getTopRight(permissionHelp).dx),
      );
      expect(
        tester.getCenter(permissionValue).dy,
        closeTo(tester.getCenter(permissionHelp).dy, 1),
      );
      final permissionRule = find.textContaining('规划提案始终由你核对后保存');
      expect(permissionRule, findsNothing);
      await tester.tap(permissionHelp);
      await tester.pumpAndSettle();
      expect(permissionRule, findsOneWidget);
      final palette = dark ? AppColors.dark : AppColors.light;
      expect(
        tester.widget<Text>(permissionRule).style?.color,
        palette.textPrimary,
      );
      expect(
        find.ancestor(
          of: permissionRule,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color == palette.card,
          ),
        ),
        findsOneWidget,
      );
      final helpBounds = tester.getRect(permissionRule);
      expect(helpBounds.left, greaterThan(0));
      expect(helpBounds.right, lessThan(width));
      expect(mode, findsNothing);
      await tester.tap(find.text('操作权限'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(mode);
      await tester.pumpAndSettle();
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('操作权限'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('操作权限'));
      await tester.pumpAndSettle();
      expect(mode, findsNothing);
      expect(find.text('完全'), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant-save-settings')));
      await pumpUntil(
        tester,
        () => assistant.permissionMode == AssistantPermissionMode.full,
      );
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('规划策略与授权可设置、修改并立即撤回', (tester) async {
    await mount(tester, ScriptedModel([]), width: 390, height: 900);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ListView(
            children: [AssistantPlanningSettings(controller: assistant)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final initialStrategy = assistant.planningStrategy;
    expect(assistant.planningMessageMode, PlanningMessageMode.queue);
    final strategyHeader = find.text('规划策略');
    final authorizationHeader = find.text('排期授权');
    final autonomous = find.byKey(const Key('planning-strategy-autonomous'));
    final edit = find.byKey(const Key('planning-authorization-edit'));
    expect(find.text(initialStrategy.label), findsOneWidget);
    expect(find.text('未授权'), findsOneWidget);
    expect(autonomous, findsNothing);
    expect(edit, findsNothing);
    final strategyHelp = find.byKey(const ValueKey('help-规划策略'));
    final strategyRule = find.textContaining('只提出可编辑建议');
    expect(strategyRule, findsNothing);
    await tester.longPress(strategyHelp);
    await tester.pumpAndSettle();
    expect(strategyRule, findsOneWidget);
    expect(assistant.planningStrategy, initialStrategy);
    expect(autonomous, findsNothing);

    await tester.tap(strategyHeader);
    await tester.pumpAndSettle();
    expect(edit, findsNothing);
    await tester.ensureVisible(autonomous);
    await tester.tap(autonomous);
    await pumpUntil(
      tester,
      () => assistant.planningStrategy.name == 'autonomous',
    );
    await tester.ensureVisible(strategyHeader);
    await tester.tap(strategyHeader);
    await tester.pumpAndSettle();
    expect(autonomous, findsNothing);
    expect(find.text('自主管理'), findsOneWidget);

    final messageModeHeader = find.text('生成期间消息模式');
    await tester.ensureVisible(messageModeHeader);
    await tester.tap(messageModeHeader);
    await tester.pumpAndSettle();
    final steerMode = find.byKey(const Key('planning-message-mode-steer'));
    await tester.ensureVisible(steerMode);
    await tester.tap(steerMode);
    await pumpUntil(
      tester,
      () => assistant.planningMessageMode == PlanningMessageMode.steer,
    );
    expect(assistant.planningMessageMode, PlanningMessageMode.steer);

    await tester.ensureVisible(authorizationHeader);
    await tester.tap(authorizationHeader);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      edit,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('planning-authorization-confirm')),
    );
    await tester.tap(find.byKey(const Key('planning-authorization-confirm')));
    await pumpUntil(tester, () => assistant.planningAuthorization != null);
    await tester.pumpAndSettle();
    expect(find.text('已授权'), findsOneWidget);
    expect(find.textContaining('有效至'), findsOneWidget);
    expect(assistant.planningAuthorization!.confirmed, isTrue);
    expect(assistant.planningAuthorization!.dailyNewLoadLimitMinutes, 60);

    await tester.scrollUntilVisible(
      edit,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final loadLimit = find.byKey(const Key('planning-authorization-load'));
    await tester.ensureVisible(loadLimit);
    await tester.enterText(loadLimit, '90');
    await tester.tap(find.byKey(const Key('planning-authorization-confirm')));
    await pumpUntil(
      tester,
      () => assistant.planningAuthorization?.dailyNewLoadLimitMinutes == 90,
    );
    await tester.pumpAndSettle();

    final revoke = find.byKey(const Key('planning-authorization-revoke'));
    await tester.ensureVisible(revoke);
    await tester.tap(revoke);
    await pumpUntil(tester, () => assistant.planningAuthorization!.revoked);
    await tester.pumpAndSettle();
    expect(find.text('已撤回'), findsOneWidget);
    await tester.ensureVisible(authorizationHeader);
    await tester.tap(authorizationHeader);
    await tester.pumpAndSettle();
    expect(edit, findsNothing);
    expect(find.text('已撤回'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('会话已打开时可从待处理卡和中心打开完整计划并确认', (tester) async {
    final pending = PendingRequestService();
    await pending.start();
    addTearDown(pending.dispose);
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('review-plan', 'mission', {
          'method': 'post',
          'scope': 'plan',
          'intent': 'PLAN',
          'title': '周四年级会',
          'items': [
            {
              'itemId': 'meeting',
              'kind': 'CREATE',
              'title': '年级大会',
              'scheduledDate': '2026-10-30',
              'plannedMinutes': 80,
              'description': '15:50前到场',
            },
          ],
        }),
        (_) => textResponse('已保存。'),
      ]),
      width: 1200,
      height: 900,
      chatPage: true,
      pendingRequests: pending,
    );
    pending.attach(AssistantOperationPendingAdapter(assistant));
    final sending = assistant.send('先提出会议计划');
    await pumpUntil(
      tester,
      () =>
          assistant.operationFor('review-plan')?.status ==
          AssistantOperationStatus.waitingConfirmation,
    );
    await pending.refresh();
    await tester.pump(const Duration(milliseconds: 300));
    final review = find.text('查看完整提案');
    expect(review, findsWidgets);
    await tester.tap(review.first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('完整提案'), findsOneWidget);
    expect(find.text('确认保存 1 项'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('查看').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('待处理中心'), findsOneWidget);
    await tester.tap(find.text('查看完整提案').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('完整提案'), findsOneWidget);
    expect(find.text('任务说明：15:50前到场'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-plan-meeting')).last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(
      find.byKey(const Key('plan-item-description')),
      '15:40到场签到',
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('更新预览')),
      alignment: 0.5,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('更新预览').hitTestable());
    await pumpUntil(
      tester,
      () => assistant.operationFor('review-plan')?.canConfirmPlan == true,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('任务说明：15:40到场签到'), findsOneWidget);
    await tester.ensureVisible(find.text('确认保存 1 项'));
    await tester.tap(find.text('确认保存 1 项'));
    await pumpUntil(
      tester,
      () =>
          assistant.operationFor('review-plan')?.status ==
          AssistantOperationStatus.succeeded,
    );
    await sending;
    final meeting = (await missions.reader.findAllDetails()).where(
      (d) => d.mission.title == '年级大会',
    );
    expect(meeting, hasLength(1));
    expect(meeting.single.mission.description, '15:40到场签到');
    expect(tester.takeException(), isNull);
  });

  assistantTest('资料库目录结果卡按 outline 范围与默认 limit 继续浏览', (tester) async {
    final model = ScriptedModel([
      (_) => toolResponse('lib-outline', 'library', {
        'method': 'get',
        'scope': 'outline',
        'fileId': 'f1',
      }),
      (_) => textResponse('目录已读取。'),
      (_) => textResponse('已继续浏览。'),
    ]);
    await mount(
      tester,
      model,
      width: 1200,
      height: 900,
      chatPage: true,
      library: _OutlineOnlyLibrary(),
    );
    final sending = assistant.send('查看资料目录');
    await pumpUntil(
      tester,
      () =>
          assistant.operationFor('lib-outline')?.status ==
              AssistantOperationStatus.succeeded &&
          !assistant.isBusy,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await sending;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.textContaining('处理过程'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('读取资料目录'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('读取下一段'), findsOneWidget);
    await tester.ensureVisible(find.text('读取下一段'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('读取下一段').hitTestable());
    await pumpUntil(tester, () => model.requests.length >= 3);
    await tester.pump(const Duration(milliseconds: 300));
    final prompt = model.requests.last.messages
        .whereType<UserMessage>()
        .last
        .text;
    expect(prompt, startsWith('继续浏览'));
    expect(prompt, contains('"scope":"outline"'));
    expect(prompt, contains('"limit":30'));
    expect(prompt, contains('"offset":30'));
    expect(prompt, contains('"fileId":"f1"'));
    expect(tester.takeException(), isNull);
  });

  assistantTest('问候即便返回旧版菜单也不会展示选项、额外输入框或待处理', (tester) async {
    const menu = '''```missionbook-interaction
{"kind":"quick_replies","question":"今天先从哪入手？","options":[{"label":"安排新任务"},{"label":"其他问题"}],"allowFreeText":true}
```''';
    final pending = PendingRequestService();
    addTearDown(pending.dispose);
    final model = ScriptedModel([
      (_) => textResponse('你好呀！\n$menu'),
      (_) => textResponse(
        '你好！\n${menu.replaceFirst("quick_replies", "single_choice")}',
      ),
    ]);
    await mount(
      tester,
      model,
      chatPage: true,
      dark: true,
      pendingRequests: pending,
    );
    pending.attach(AssistantOperationPendingAdapter(assistant));
    pending.attach(ProactivePendingAdapter(assistant));
    await pending.start();
    final sending = assistant.send('你好啊');
    await pumpUntil(
      tester,
      () => model.requests.isNotEmpty && !assistant.isBusy,
    );
    await sending;
    await tester.pumpAndSettle();
    final message = assistant.transcript.whereType<AssistantMessage>().single;
    expect(assistant.interactionsFor(message), isEmpty);
    expect(assistant.displayTextFor(message), '你好呀！');
    expect(find.byType(AssistantInteractionCard), findsNothing);
    expect(find.text('安排新任务'), findsNothing);
    expect(find.text('待处理 1 项'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(pending.pendingCount, 0);
    expect(model.requests.single.tools, isEmpty);
    await capture(tester, 'greeting');
    final next = assistant.send('HELLO!');
    await pumpUntil(
      tester,
      () => model.requests.length == 2 && !assistant.isBusy,
    );
    await next;
    await tester.pumpAndSettle();
    expect(model.requests, hasLength(2));
    expect(model.requests.last.tools, isEmpty);
    expect(find.byType(AssistantInteractionCard), findsNothing);
    expect(pending.pendingCount, 0);
    expect(tester.takeException(), isNull);
  });

  assistantTest('结构化澄清只在原回复内出现一次，消息操作在选项之后，回答可恢复', (tester) async {
    const question = '''```missionbook-interaction
{"kind":"single_choice","question":"先安排哪一项？","options":[{"label":"只安排见面会"},{"label":"建立简历目标"}],"allowFreeText":true}
```''';
    final model = ScriptedModel([
      (_) => textResponse('先选一个重点。\n$question'),
      (_) => textResponse('收到，我先只安排见面会。'),
    ]);
    final pending = PendingRequestService();
    addTearDown(pending.dispose);
    await mount(
      tester,
      model,
      width: 390,
      height: 900,
      chatPage: true,
      dark: true,
      pendingRequests: pending,
    );
    pending.attach(AssistantOperationPendingAdapter(assistant));
    pending.attach(ProactivePendingAdapter(assistant));
    await pending.start();
    final firstSend = assistant.send('你好，帮我安排相关计划');
    await pumpUntil(tester, () => model.requests.isNotEmpty);
    await firstSend;
    expect(model.requests.single.tools, isNotEmpty);
    final message = assistant.transcript.whereType<AssistantMessage>().single;
    final request = assistant.interactionsFor(message).single.request;
    await tester.pumpAndSettle();
    final option = find.text('只安排见面会');
    expect(option, findsOneWidget);
    expect(find.text('待处理 1 项'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('自由输入回答'), findsNothing);
    expect(find.text('补充情况'), findsOneWidget);
    expect(
      tester.getBottomLeft(option).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const Key('assistant-message-actions')))
            .dy,
      ),
    );
    expect(
      find.ancestor(
        of: option,
        matching: find.byKey(const Key('assistant-conversation-list')),
      ),
      findsOneWidget,
    );
    expect(pending.pendingCount, 0);
    await capture(tester, 'inline-question');
    await tester.tap(
      find.byKey(ValueKey('interaction-option-${request.id}-opt-1')),
    );
    await pumpUntil(
      tester,
      () => assistant.transcript.whereType<UserMessage>().length == 2,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('interaction-answered-${request.id}')),
      findsOneWidget,
    );
    expect(model.requests, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  Future<DriftProactiveInboxStore> seedFollowUp() async {
    final goal = goals.prepareCreation(title: '学习 Java');
    await goals.create(goal);
    final inbox = DriftProactiveInboxStore(database);
    await inbox.publishReady(
      ProactiveInboxDraft(
        id: 'java-review',
        kind: ProactiveInboxKind.checkIn,
        goalId: goal.id,
        analysisVersion: 1,
        dedupeKey: 'java-review',
      ),
      question: '集合练习完成后，下一步怎么安排？',
      quickRepliesJson: jsonEncode(['继续练习', '明天再看']),
      now: DateTime.now().millisecondsSinceEpoch,
    );
    return inbox;
  }

  assistantTest('今日页气泡跟随底部头像，面板和补充输入打开时不遮挡也不重复', (tester) async {
    final inbox = await seedFollowUp();
    final pending = PendingRequestService();
    addTearDown(pending.dispose);
    final delivery = PendingRequestNotifier(
      pending,
      const UnsupportedPendingRequestNotificationPort(),
    );
    addTearDown(delivery.dispose);
    final model = ScriptedModel([(_) => textResponse('好，继续练习集合。')]);
    await mount(
      tester,
      model,
      shell: true,
      dark: true,
      inbox: inbox,
      pendingRequests: pending,
      delivery: delivery,
    );
    pending.attach(ProactivePendingAdapter(assistant));
    await pending.start();
    await delivery.start();
    await tester.pumpAndSettle();
    final bubble = find.byType(AssistantRequestBubble);
    final answer = find.text('继续练习');
    expect(answer, findsOneWidget);
    expect(
      tester.getBottomLeft(bubble).dy,
      lessThan(tester.getTopLeft(find.byType(AssistantLauncher)).dy),
    );
    await capture(tester, 'today-bubble');
    await tester.tap(find.byType(PendingRequestBadge));
    await tester.pumpAndSettle();
    expect(find.byType(PendingRequestSheet), findsOneWidget);
    expect(bubble, findsNothing);
    expect(answer, findsOneWidget);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(bubble, findsOneWidget);
    await tester.tap(find.text('补充情况'));
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(answer, findsOneWidget);
    await tester.tap(answer);
    await pumpUntil(
      tester,
      () => pending.pendingCount == 0 && !assistant.isBusy,
    );
    await tester.pumpAndSettle();
    expect(model.requests, hasLength(1));
    expect(bubble, findsNothing);
    expect(tester.takeException(), isNull);
  });

  assistantTest('实际跟进从通知正文进入关联会话，选择一次就消费并收起', (tester) async {
    final inbox = await seedFollowUp();
    final pending = PendingRequestService();
    addTearDown(pending.dispose);
    final model = ScriptedModel([(_) => textResponse('好，继续练习集合。')]);
    final opens = StreamController<String>.broadcast(sync: true);
    addTearDown(opens.close);
    final notifier = PendingRequestNotifier(
      pending,
      const UnsupportedPendingRequestNotificationPort(),
      onOpen: (id) async => opens.add(id),
    );
    addTearDown(notifier.dispose);
    await mount(
      tester,
      model,
      shell: true,
      dark: true,
      inbox: inbox,
      pendingRequests: pending,
      delivery: notifier,
      openRequests: opens.stream,
    );
    pending.attach(ProactivePendingAdapter(assistant));
    await pending.start();
    await notifier.start();
    await tester.pumpAndSettle();
    expect(notifier.bubble.value, isNotNull);
    const channel = MethodChannel('mission_book/assistant_overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    final notice = notifier.notificationFor(pending.summaries.single);
    final payloads = [notice.requestId, notice.toPayload()];
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'consumeAssistantRequest'
          ? payloads.removeAt(0)
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> tapNotice() async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('pendingAssistantRequest'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await tapNotice();
    expect(find.byType(AssistantPage), findsNothing);
    expect(pending.pendingCount, 1);
    expect(find.text('这条提醒已更新，请从助手入口查看'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pumpAndSettle();
    await tapNotice();
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(notifier.bubble.value, isNull);
    expect(find.text('集合练习完成后，下一步怎么安排？'), findsOneWidget);
    expect(find.text('继续练习'), findsOneWidget);
    expect(find.text('打开关联会话'), findsNothing);
    expect(find.text('待处理 1 项'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await capture(tester, 'follow-up');
    await tester.tap(find.text('继续练习'));
    await pumpUntil(
      tester,
      () => pending.pendingCount == 0 && !assistant.isBusy,
    );
    await tester.pumpAndSettle();
    expect(model.requests, hasLength(1));
    expect(
      parseInteractionAnswer(
        assistant.transcript.whereType<UserMessage>().single.text,
      )?.optionIds,
      ['opt-1'],
    );
    expect(
      (await inbox.findById('java-review'))?.status,
      ProactiveInboxStatus.consumed,
    );
    expect(find.text('明天再看'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  assistantTest('工具参数纠正失败仅显示一个继续入口，残片可展开查看', (tester) async {
    final model = _BrokenToolModel();
    await mount(
      tester,
      model,
      chatPage: true,
      dark: true,
      width: 360,
      height: 800,
    );
    final sending = assistant.send('帮我创建学习 Java 目标，生成三个月的学习大纲');
    await pumpUntil(
      tester,
      () => assistant.errorMessage != null && !assistant.isBusy,
    );
    await sending;
    await tester.pumpAndSettle();
    expect(model.requests, hasLength(2));
    final failed = find.textContaining('查看未完成的输出');
    expect(failed, findsOneWidget);
    expect(find.textContaining('正在创建学习 Java'), findsNothing);
    expect(find.byKey(const Key('assistant-message-actions')), findsNothing);
    expect(find.text('继续本轮'), findsOneWidget);
    await capture(tester, 'tool-error');
    await tester.tap(failed);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('正在创建学习 Java', findRichText: true),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  assistantTest('定位与风格参考可复制，窄屏自定义内容保存后回显', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await mount(
      tester,
      ScriptedModel([]),
      width: 320,
      height: 956,
      textScale: 2,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: RepaintBoundary(key: _screen, child: child!),
        ),
        home: AssistantSettingsPage(controller: assistant),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-persona-section')));
    await tester.pumpAndSettle();
    for (final (key, text) in [
      ('assistant-persona-role', '协助我修改小说，保留我的原意。'),
      ('assistant-reply-style', '每次先给结论，然后列两条要点。'),
    ]) {
      final entry = find.byKey(Key(key));
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(ChoiceChip), findsNWidgets(6));
      await tester.tap(find.byKey(const Key('persona-text-help')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('复制示例'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制示例'));
      await tester.pump();
      expect(copied, isNotEmpty);
      // 大字号下 ensureVisible 会把下一项贴到顶部，先关闭仍覆盖在上方的提示。
      await tester.pumpAndSettle();
      expect(find.text('已复制'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('复制提示词'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制提示词'));
      await tester.pump();
      expect(copied, contains('MissionBook'));
      expect(copied, contains('【填写'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('知道了'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('persona-text-input'));
      await tester.enterText(input, '');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('persona-text-done')))
            .onPressed,
        isNull,
      );
      await tester.enterText(input, text);
      await tester.pump();
      await tester.tap(find.byKey(const Key('persona-text-done')));
      await tester.pumpAndSettle();
    }
    await capture(tester, 'persona-before-save');
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(tester, () => assistant.persona.customRole != null);
    expect(assistant.persona.customRole, '协助我修改小说，保留我的原意。');
    expect(assistant.persona.customReplyStyle, '每次先给结论，然后列两条要点。');
    expect(tester.takeException(), isNull);
  });

  assistantTest('预览主会话的实际提示词，独立技能不写入常驻角色', (tester) async {
    await mount(tester, ScriptedModel([]), width: 1106);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantSettingsPage(controller: assistant),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-persona-section')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-custom-mode')), findsNothing);
    expect(find.text('查看预设角色提示词'), findsNothing);

    expect(find.byKey(const Key('assistant-persona-skills')), findsNothing);
    await tester.ensureVisible(
      find.byKey(const Key('assistant-preview-prompt')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-preview-prompt')));
    await tester.pumpAndSettle();
    expect(find.text('生效提示词预览'), findsOneWidget);
    final prompt = assistant.systemPromptFor(assistant.persona);
    expect(prompt, contains(assistant.persona.activeRole));
    expect(prompt, contains('今天做什么'));
    expect(find.text(prompt), findsOneWidget);
    expect(find.textContaining('个人技能（按需读取）'), findsNothing);
    await tester.ensureVisible(find.text('关闭').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  assistantTest('角色名称、回答风格和图标可以在设置里修改并保存', (tester) async {
    await mount(tester, ScriptedModel([]), width: 1106);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AssistantSettingsPage(controller: assistant),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-persona-section')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('assistant-persona-name')))
          .controller!
          .text,
      '书祺',
    );
    expect(find.byKey(const Key('assistant-avatar-spark')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('assistant-avatar-spark')),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('assistant-persona-name')),
      '小书',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-user-address')),
      '小刘',
    );
    await tester.tap(find.byKey(const Key('assistant-reply-style')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('耐心理顺').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('persona-text-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-persona-role')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('persona-text-input')),
      '围绕我的写作目标，帮助我梳理提纲与修改文字。',
    );
    await tester.tap(find.byKey(const Key('persona-text-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-avatar-fish')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(tester, () => assistant.persona.name == '小书');
    expect(assistant.persona.replyStyle, AssistantReplyStyle.explanatory);
    expect(assistant.persona.customRole, '围绕我的写作目标，帮助我梳理提纲与修改文字。');
    expect(assistant.persona.avatar, AssistantAvatar.fish);
    expect(assistant.persona.userAddress, '小刘');
    expect(tester.takeException(), isNull);
  });

  for (final (width, textScale) in [(390.0, 1.0), (320.0, 2.0)]) {
    assistantTest('角色设置头像预览与窄屏布局 $width $textScale', (tester) async {
      const deviceChannel = MethodChannel('mission_book/device');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(deviceChannel, (_) async => false);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(deviceChannel, null);
      });
      await mount(
        tester,
        ScriptedModel([]),
        width: width,
        textScale: textScale,
        settingsPage: true,
      );
      final section = find.byKey(const Key('assistant-persona-section'));
      await tester.ensureVisible(section);
      await tester.tap(section);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('assistant-persona-name')))
            .style
            ?.fontSize,
        14,
      );
      expect(
        Theme.of(tester.element(section))
            .inputDecorationTheme
            .labelStyle
            ?.fontSize,
        12,
      );
      await tester.enterText(
        find.byKey(const Key('assistant-persona-name')),
        '小书',
      );
      await tester.pump();
      expect(find.text('小书 · 目标督促伙伴 · 直接利落'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      final choice = find.byKey(const Key('assistant-avatar-claude'));
      await Scrollable.ensureVisible(tester.element(choice), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(choice.hitTestable(), findsOneWidget);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: choice, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistant-avatar-book')), findsNothing);
      expect(find.byKey(const Key('assistant-avatar-compass')), findsNothing);
      for (final name in [
        'spark',
        'fish',
        'gemini',
        'chatgpt',
        'claude',
        'custom',
      ]) {
        expect(
          find.descendant(
            of: find.byKey(Key('assistant-avatar-$name')),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );
        final size = tester.getSize(find.byKey(Key('assistant-avatar-$name')));
        expect(size.width, greaterThanOrEqualTo(AppMetrics.touchTargetMin));
        expect(size.height, greaterThanOrEqualTo(AppMetrics.touchTargetMin));
      }
      expect(assistant.persona.avatar, AssistantAvatar.spark);
      final gemini = find.byKey(const Key('assistant-avatar-gemini'));
      await Scrollable.ensureVisible(tester.element(gemini), alignment: 0.48);
      await tester.pumpAndSettle();
      await tester.tap(gemini);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: gemini, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget,
      );
      expect(assistant.persona.avatar, AssistantAvatar.spark);
      await capture(tester, 'assistant-avatars-${width.toInt()}');
      final defaultChoice = find.byKey(const Key('assistant-avatar-spark'));
      await Scrollable.ensureVisible(
        tester.element(defaultChoice),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(defaultChoice);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('assistant-persona-name')),
        '书祺',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await Scrollable.ensureVisible(tester.element(section), alignment: 0);
      await tester.pumpAndSettle();
      await capture(tester, 'persona-settings-${width.toInt()}');
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('自定义头像预览保存、取消选择和恢复默认均走角色设置', (tester) async {
    final store = MemoryAssistantSettingsStore();
    AssistantAttachment? selected = AssistantAttachment.fromBytes(
      'avatar.png',
      img.encodePng(img.Image(width: 24, height: 48, numChannels: 4)),
    );
    var failSelection = false;
    await mount(
      tester,
      ScriptedModel([]),
      width: 1106,
      settingsPage: true,
      settingsStore: store,
      pickAvatar: () async {
        if (failSelection) throw const FormatException('图片无法解码，请重新选择');
        return selected;
      },
    );
    await tester.tap(find.byKey(const Key('assistant-persona-section')));
    await tester.pumpAndSettle();
    final custom = find.byKey(const Key('assistant-avatar-custom'));
    await tester.ensureVisible(custom);
    await tester.tap(custom);
    await pumpUntil(
      tester,
      () =>
          find.byKey(const Key('assistant-avatar-reset')).evaluate().isNotEmpty,
    );
    expect(assistant.persona.customAvatarBase64, isNull);
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(tester, () => assistant.persona.customAvatarBase64 != null);
    final saved = (await store.load()).persona.customAvatarBase64;
    expect(saved, isNotNull);
    selected = null;
    await tester.ensureVisible(custom);
    await tester.tap(custom);
    await tester.pumpAndSettle();
    expect((await store.load()).persona.customAvatarBase64, saved);
    failSelection = true;
    await tester.tap(custom);
    await pumpUntil(
      tester,
      () => find.textContaining('图片无法解码').evaluate().isNotEmpty,
    );
    expect((await store.load()).persona.customAvatarBase64, saved);
    final reset = find.byKey(const Key('assistant-avatar-reset'));
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-avatar-reset')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(tester, () => assistant.persona.customAvatarBase64 == null);
    expect((await store.load()).persona.customAvatarBase64, isNull);
    expect(tester.takeException(), isNull);
  });

  assistantTest('悬浮入口与快捷模式的读屏标签和实际操作一致', (tester) async {
    await mount(tester, ScriptedModel([]));
    final handle = tester.ensureSemantics();
    try {
      expect(
        tester.getSemantics(find.byKey(const Key('assistant-launcher'))),
        isSemantics(
          label: 'AI 助手，打开快捷菜单',
          hint: '长按后滑动可选择文字对话或语音输入',
          isButton: true,
          hasExpandedState: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      await tester.longPress(find.byKey(const Key('assistant-launcher')));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(const Key('assistant-launcher'))).label,
        'AI 助手，打开快捷菜单',
      );
      expect(find.text('浮窗'), findsNothing);
      final launcher = tester.getRect(
        find.byKey(const Key('assistant-launcher')),
      );
      final textBubble = tester.getRect(
        find.byKey(const Key('assistant-mode-bubble-0')),
      );
      final voiceBubble = tester.getRect(
        find.byKey(const Key('assistant-mode-bubble-1')),
      );
      expect(textBubble.size, const Size(56, 56));
      expect(voiceBubble.size, const Size(56, 56));
      expect(textBubble.bottom, lessThan(launcher.top));
      expect(
        launcher.top - textBubble.bottom,
        closeTo(AppMetrics.spaceXxl, 0.1),
      );
      expect(
        tester.getSemantics(find.text('文字')),
        isSemantics(label: '文字对话', isButton: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.text('语音')),
        isSemantics(label: '语音输入', isButton: true, hasTapAction: true),
      );
    } finally {
      handle.dispose();
    }
  });

  assistantTest('快捷按钮展开收起有中间帧，连续操作与减少动效可立即收敛', (tester) async {
    await mount(tester, ScriptedModel([]));
    final launcher = find.byKey(const Key('assistant-launcher'));
    double opacity() => tester
        .widget<Opacity>(find.byKey(const ValueKey('assistant-mode-opacity-0')))
        .opacity;
    await tester.tap(launcher);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(opacity(), inExclusiveRange(0, 1));
    final beforeReverse = opacity();
    final state = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher),
    );
    state.resetContext();
    await tester.pump();
    expect(opacity(), closeTo(beforeReverse, .001));
    await tester.pump(const Duration(milliseconds: 20));
    expect(opacity(), lessThan(beforeReverse));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-mode-bubble-0')), findsNothing);
    await tester.tap(launcher);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await motion.select(MotionPreference.reduced);
    await tester.pump();
    expect(opacity(), 1);
    state.resetContext();
    await tester.pump();
    expect(find.byKey(const Key('assistant-mode-bubble-0')), findsNothing);
    await tester.tap(launcher);
    await tester.pump();
    expect(opacity(), 1);
    await tester.tap(find.text('文字'));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('快捷菜单退出期间连续关闭与跨导航形态缩放可完成', (tester) async {
    await mount(tester, ScriptedModel([]), shell: true);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher),
    );
    launcher.resetContext();
    launcher.resetContext();
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pump();
    await motion.select(MotionPreference.reduced);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-mode-bubble-0')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-mode-bubble-0')), findsOneWidget);
    for (final size in [const Size(768, 1024), const Size(320, 640)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final bubble = tester.getRect(
        find.byKey(const Key('assistant-mode-bubble-0')),
      );
      expect(bubble.left, greaterThanOrEqualTo(12));
      expect(bubble.top, greaterThanOrEqualTo(12));
      expect(bubble.right, lessThanOrEqualTo(size.width - 12));
      expect(bubble.bottom, lessThanOrEqualTo(size.height - 12));
    }
    launcher.resetContext();
    launcher.resetContext();
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-mode-bubble-0')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in [
    (const Size(320, 640), 2.0),
    (const Size(844, 390), 1.3),
    (const Size(1440, 900), 1.0),
  ]) {
    assistantTest('快捷按钮适配字号并支持滑动激活 $size $scale', (tester) async {
      await mount(
        tester,
        ScriptedModel([]),
        width: size.width,
        height: size.height,
        textScale: scale,
        shell: true,
      );
      await tester.ensureVisible(find.byKey(const Key('assistant-launcher')));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('assistant-launcher'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      for (var index = 0; index < 2; index++) {
        final rect = tester.getRect(
          find.byKey(Key('assistant-mode-bubble-$index')),
        );
        expect(rect.left, greaterThanOrEqualTo(12));
        expect(rect.top, greaterThanOrEqualTo(12));
        expect(rect.right, lessThanOrEqualTo(size.width - 12));
        expect(rect.bottom, lessThanOrEqualTo(size.height - 12));
        expect(rect.height, greaterThanOrEqualTo(56));
      }
      final target = find.byKey(const Key('assistant-mode-bubble-0'));
      await gesture.moveTo(tester.getCenter(target));
      await tester.pumpAndSettle();
      final surface = tester.widget<Material>(target);
      // 悬停高亮沿用全局交互面约定：surfaceMuted；primarySoft 只表示选中。
      expect(surface.color, AppColors.light.surfaceMuted);
      await capture(tester, 'launcher-motion-${size.width.toInt()}-$scale');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('已打开聊天接收截图立即显示并复用当前路由和文字草稿', (tester) async {
    await mount(tester, ScriptedModel([]));
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher).first,
    );
    final bytes = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('assistant-input')), '保留这段输入');
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(assistant.attachmentsFor(assistant.draftKey).length, 2);
    // 附件数量由输入区上方的附件行表达，工具行不再重复计数。
    expect(find.text('保留这段输入'), findsOneWidget);
    final preview = find.byTooltip(RegExp(r'^预览图片 '));
    expect(preview, findsNWidgets(2));
    expect(tester.getSize(preview.first).width, lessThanOrEqualTo(48));
    await tester.tap(preview.first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pumpAndSettle();
    await tester.tap(preview.first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移除图片'));
    await tester.pumpAndSettle();
    expect(assistant.attachmentsFor(assistant.draftKey).length, 1);
    expect(tester.takeException(), isNull);
  });

  assistantTest('对象会话运行时从系统截图进入，接续原会话并显示附件', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('capture-running', 'mission', {
          'method': 'get',
          'scope': 'schedule',
        }),
        (_) => textResponse('完成'),
      ]),
    );
    await tester.runAsync(() => assistant.openMissionReference(missionId));
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher).first,
    );
    // 默认权限让工具暂停在确认阶段，确保截图发生在本轮运行期间。
    await tester.runAsync(
      () => assistant.setPermissionMode(AssistantPermissionMode.standard),
    );
    final run = assistant.send('查询当前任务');
    await pumpUntil(
      tester,
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    final original = assistant.currentSessionId;
    final bytes = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    expect(assistant.currentSessionId, original);
    expect(assistant.reference?.id, missionId);
    expect(assistant.attachmentsFor(assistant.draftKey), hasLength(1));
    expect(find.byType(AssistantPage), findsOneWidget);
    assistant.stop();
    await pumpUntil(tester, () => !assistant.isRunning);
    await run;
    await tester.pumpAndSettle();
  });

  assistantTest('截图返回恢复被详情路由遮挡的原聊天且保留输入', (tester) async {
    await mount(tester, ScriptedModel([]));
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher).first,
    );
    final bytes = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant-input')), '保留草稿');
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('遮挡页面')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('遮挡页面'), findsOneWidget);
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    expect(find.text('遮挡页面'), findsNothing);
    expect(find.text('保留草稿'), findsOneWidget);
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(assistant.attachmentsFor(assistant.draftKey), hasLength(2));
  });

  assistantTest('截图返回不绕过未保存编辑的返回保护', (tester) async {
    await mount(tester, ScriptedModel([]));
    final launcher = tester.state<AssistantLauncherState>(
      find.byType(AssistantLauncher).first,
    );
    final bytes = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const PopScope(
          canPop: false,
          child: Scaffold(body: Text('尚未保存的编辑')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(() => launcher.openCapturedScreen(bytes)),
      true,
    );
    await tester.pumpAndSettle();
    expect(find.text('尚未保存的编辑'), findsOneWidget);
    expect(assistant.attachmentsFor(assistant.draftKey), hasLength(2));
    expect(find.byType(AssistantPage, skipOffstage: false), findsOneWidget);
  });

  assistantTest('附件菜单只保留附件入口', (tester) async {
    await mount(tester, ScriptedModel([]));
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-add-attachment')));
    await tester.pumpAndSettle();
    expect(find.text('添加图片'), findsOneWidget);
    expect(find.text('添加文件'), findsOneWidget);
    expect(find.widgetWithText(PopupMenuItem<String>, '查看今天安排'), findsNothing);
    expect(find.widgetWithText(PopupMenuItem<String>, '帮我规划今天'), findsNothing);
    expect(find.widgetWithText(PopupMenuItem<String>, '压缩会话'), findsNothing);
  });

  assistantTest('长按助手回答选区提供复制操作', (tester) async {
    await mount(tester, ScriptedModel([(_) => textResponse('可长按复制的回答内容')]));
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant-input')), '你好');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(tester, () => !assistant.isRunning);
    await tester.pumpAndSettle();

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.longPress(find.text('可长按复制的回答内容'));
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, isNotEmpty);
  });

  assistantTest('加号菜单选择目标后显示目标标签，发送即创建持续目标', (tester) async {
    final model = _StreamingReplyModel('已收到目标');
    await mount(tester, model, chatPage: true);

    await tester.tap(find.byKey(const Key('assistant-add-attachment')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('assistant-goal-menu-item')), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-goal-menu-item')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('assistant-goal-tag')), findsOneWidget);
    expect(find.text('目标'), findsOneWidget);
    expect(
      find.byKey(const Key('planning-goal-objective-input')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '写完十章小说并制作阅读器',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () =>
          assistant.activePlanningGoal != null &&
          assistant.transcript.whereType<UserMessage>().isNotEmpty,
    );

    expect(assistant.activePlanningGoal!.objective, '写完十章小说并制作阅读器');
    expect(find.byKey(const Key('assistant-goal-tag')), findsNothing);
    expect(
      assistant.transcript.whereType<UserMessage>().last.text,
      '写完十章小说并制作阅读器',
    );
    await tester.runAsync(() => assistant.pausePlanningGoal());
    model.finish.complete();
    await pumpUntil(tester, () => !assistant.isRunning);
    await tester.pumpAndSettle();
  });

  assistantTest('输入框输入斜杠可呼出目标指令并切换为目标标签态', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true);
    await tester.enterText(find.byKey(const Key('assistant-input')), '/');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('planning-slash-palette')), findsOneWidget);
    await tester.tap(find.byKey(const Key('planning-slash-item-goal')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('assistant-goal-tag')), findsOneWidget);
    expect(find.byKey(const Key('planning-slash-palette')), findsNothing);
    final input = tester.widget<TextField>(
      find.byKey(const Key('assistant-input')),
    );
    expect(input.controller!.text, isEmpty);
  });

  assistantTest('聊天页悬浮窗能力请求跳转悬浮授权而不是通知设置', (tester) async {
    final gateway = _TestCapabilityGateway(
      const DeviceCapabilitySnapshot(
        platform: DevicePlatform.android,
        notifications: true,
        executionNotifications: true,
        overlayEnabled: false,
      ),
    );
    final pending = PendingRequestService();
    await pending.start();
    final capabilities = DeviceCapabilityService(
      pendingRequests: pending,
      gateway: gateway,
    );
    await capabilities.refresh();
    await pending.refresh();
    try {
      await mount(
        tester,
        ScriptedModel([]),
        chatPage: true,
        pendingRequests: pending,
        deviceCapabilities: capabilities,
      );
      expect(find.text('跨应用悬浮窗未开启，应用外无法发现待处理请求。'), findsNothing);
      await tester.tap(find.text('查看'));
      await tester.pumpAndSettle();
      expect(find.text('跨应用悬浮窗未开启，应用外无法发现待处理请求。'), findsOneWidget);
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();
      expect(gateway.requests, [DeviceCapabilityKind.overlay]);
      expect(gateway.openedSettings, isEmpty);
      expect(find.text('跨应用悬浮窗未开启，应用外无法发现待处理请求。'), findsNothing);
    } finally {
      capabilities.dispose();
      pending.dispose();
    }
  });

  testWidgets('跨应用悬浮窗开关提供名称、状态和可操作语义', (tester) async {
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('mission_book/device'),
            (call) async => switch (call.method) {
              'assistantOverlayEnabled' => true,
              'toggleAssistantOverlay' => false,
              _ => null,
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('mission_book/device'),
              null,
            ),
      );
      await mount(tester, ScriptedModel([]), width: 1106);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AssistantSettingsPage(controller: assistant),
        ),
      );
      await tester.pumpAndSettle();
      final overlaySwitch = find.byType(Switch).last;
      await tester.ensureVisible(overlaySwitch);
      await tester.pumpAndSettle();
      final handle = tester.ensureSemantics();
      try {
        expect(
          tester.getSemantics(overlaySwitch),
          isSemantics(
            label: '跨应用悬浮窗',
            hasEnabledState: true,
            isEnabled: true,
            hasToggledState: true,
            isToggled: true,
            hasTapAction: true,
          ),
        );
        await tester.tap(overlaySwitch);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(find.byType(Switch).last),
          isSemantics(
            label: '跨应用悬浮窗',
            hasEnabledState: true,
            isEnabled: true,
            hasToggledState: true,
            isToggled: false,
            hasTapAction: true,
          ),
        );
      } finally {
        handle.dispose();
      }
    } finally {
      assistant.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => assistant.close());
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  assistantTest('思考程度通过模型弹层展示，拖动滑杆松手后回显当前档位', (tester) async {
    await mount(tester, ScriptedModel([]));
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    final control = find.byTooltip('模型与思考程度');
    expect(control, findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
    final slider = find.byType(Slider);
    expect(slider, findsOneWidget);

    final efforts = assistant.reasoningEfforts;
    expect(efforts.length, greaterThan(1));
    final before = assistant.reasoningEffort;
    final target = before == efforts.last ? efforts.first : efforts.last;
    await tester.drag(slider, Offset(before == efforts.last ? -300 : 300, 0));
    await tester.pumpAndSettle();

    expect(assistant.reasoningEffort, target);
    expect(slider, findsOneWidget);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(
      find.descendant(
        of: control,
        matching: find.textContaining(assistantReasoningLabel(target)),
      ),
      findsOneWidget,
    );
  });

  assistantTest('上下文提示分别显示输入预算、输出预留和总窗口', (tester) async {
    await mount(tester, ScriptedModel([]));
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    final indicator = find.byKey(const Key('assistant-context-usage'));
    expect(
      find.ancestor(of: indicator, matching: find.byType(Tooltip)),
      findsNothing,
    );
    final semantics = tester.ensureSemantics();
    final semanticLabel = tester.getSemantics(indicator).label;
    semantics.dispose();
    expect(
      assistant.contextInputLimit,
      assistant.contextWindowTokens - assistant.reservedOutputTokens - 512,
    );
    expect(
      semanticLabel,
      contains(
        '输入估算 ${assistant.estimatedContextTokens} / 可用输入 ${assistant.contextInputLimit} tokens',
      ),
    );
    expect(
      semanticLabel,
      contains('输出预留 ${assistant.reservedOutputTokens} tokens'),
    );
    expect(
      semanticLabel,
      contains('上下文总窗口 ${assistant.contextWindowTokens} tokens'),
    );
    final progress = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: indicator,
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(
      progress.value,
      (assistant.estimatedContextTokens / assistant.contextInputLimit).clamp(
        0.0,
        1.0,
      ),
    );
    await tester.longPress(indicator);
    await tester.pumpAndSettle();
    expect(find.text('上下文与用量'), findsOneWidget);
    expect(find.text('输入占用约'), findsNothing);
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      tester.getSize(sheet).width,
      tester.view.physicalSize.width / tester.view.devicePixelRatio,
    );
    await tester.tap(find.byTooltip('关闭用量面板'));
    await tester.pumpAndSettle();
    await tester.tap(indicator);
    await tester.pumpAndSettle();
    expect(find.text('上下文与用量'), findsOneWidget);
    expect(find.text('当前输入估算'), findsOneWidget);
    expect(find.text('本会话实际用量'), findsNothing);
    expect(find.text('尚无供应商报告的用量。'), findsNothing);
    expect(find.text('达到可用输入预算的 80% 时自动压缩早期对话。'), findsNothing);
    currentTextScale = 2;
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('关闭用量面板'));
    await tester.pumpAndSettle();
    expect(find.text('上下文与用量'), findsNothing);
  });

  testWidgets('桌面用量浮层在窗口变化后关闭，可在窄窗口大字号下重新打开', (tester) async {
    await mount(tester, ScriptedModel([]), chatPage: true, width: 960);
    final indicator = find.byKey(const Key('assistant-context-usage'));
    final title = find.text('上下文与用量');
    final panel = find
        .ancestor(of: title, matching: find.byType(Material))
        .first;
    await tester.tap(indicator);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.getSize(panel).width, lessThanOrEqualTo(340));
    currentTextScale = 2;
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(indicator, findsNothing);
    await tester.tap(find.byKey(const Key('assistant-add-attachment')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('用量'));
    await tester.tap(find.text('用量'));
    await tester.pumpAndSettle();
    expect(title, findsOneWidget);
    expect(tester.getRect(panel).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(panel).right, lessThanOrEqualTo(320));
    await tester.tap(find.byTooltip('关闭用量面板'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  assistantTest('上下文提示显示会话实际用量与正文缓存命中率', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => textResponse(
          '带用量的回复',
          usage: const TokenUsage(
            inputTokens: 100,
            outputTokens: 20,
            cachedInputTokens: 60,
            cacheReported: true,
          ),
        ),
      ]),
    );
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant-input')), '记录实际用量');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => !assistant.isRunning && assistant.transcript.isNotEmpty,
    );
    await tester.pumpAndSettle();
    final indicator = find.byKey(const Key('assistant-context-usage'));
    final semantics = tester.ensureSemantics();
    final semanticLabel = tester.getSemantics(indicator).label;
    semantics.dispose();
    expect(semanticLabel, contains('会话累计输入 100 / 输出 20 tokens'));
    expect(semanticLabel, contains('正文缓存命中率 60.0%'));
    expect(semanticLabel, contains('最近一次正文输入 100 tokens'));
    expect(
      find.ancestor(of: indicator, matching: find.byType(Tooltip)),
      findsNothing,
    );
    expect(assistant.sessionUsage.cacheHitRate, .6);
    await tester.longPress(indicator);
    await tester.pumpAndSettle();
    expect(find.text('本会话实际用量'), findsOneWidget);
    expect(find.text('尚无供应商报告的用量。'), findsNothing);
    await tester.tap(find.byTooltip('关闭用量面板'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  assistantTest('文字在独立二级路由引用当前任务，返回保留原页面草稿和展开', (tester) async {
    await mount(tester, ScriptedModel([]));
    await tester.enterText(
      find.byKey(const Key('original-draft')),
      '尚未保存的原页面草稿',
    );
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    expect(find.text('文字'), findsOneWidget);
    expect(find.text('语音'), findsOneWidget);
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('当前任务 · 复习布局'), findsOneWidget);
    expect(
      find.byKey(const Key('assistant-launcher')).hitTestable(),
      findsNothing,
    );
    expect(assistant.transcript, isEmpty);
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '还没发送的对话草稿',
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('尚未保存的原页面草稿'), findsOneWidget);
    expect(find.text('保留展开内容'), findsOneWidget);
    expect(assistant.draft, '还没发送的对话草稿');
    expect(speech.starts, 0);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('任务记录列表可直接打开带任务上下文的助手', (tester) async {
    await mount(tester, ScriptedModel([]), recordsPage: true);
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('当前任务 · 复习布局'), findsOneWidget);
  });

  assistantTest('长按滑到语音，原页提案展开同一会话，确认后只改一次', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('voice-move', 'mission', {
          'method': 'update',
          'scope': 'schedule',
          'missionId': missionId,
          'scheduledDate': '2026-10-31',
          'plannedMinutes': 45,
        }),
        (_) => textResponse('已调整到后天，计划45分钟。'),
      ]),
    );
    final center = tester.getCenter(
      find.byKey(const Key('assistant-launcher')),
    );
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(center + const Offset(48, -88));
    await tester.pump();
    await gesture.up();
    await pumpUntil(tester, () => speech.starts == 1);
    speech.emit!('把这个任务挪到后天，改成45分钟');
    speech.finish!();
    await tester.pump();
    await tester.tap(find.text('发送'));
    await pumpUntil(
      tester,
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(
      (await missions.findDetail(missionId: missionId))!.schedule.scheduledDate,
      '2026-10-30',
    );
    final session = assistant.currentSessionId;
    await tester.tap(find.byTooltip('展开同一对话'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(assistant.currentSessionId, session);
    expect(find.text('把这个任务挪到后天，改成45分钟'), findsOneWidget);
    if (find.text('确认执行').evaluate().isEmpty) {
      final operation = find.byKey(
        PageStorageKey(('assistant-tool', session, 'voice-move')),
      );
      await tester.ensureVisible(operation);
      await tester.tap(operation);
    }
    await tester.pumpAndSettle();
    final confirm = find.text('确认执行');
    await Scrollable.ensureVisible(tester.element(confirm), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(confirm.hitTestable());
    await pumpUntil(tester, () => !assistant.isRunning);
    final detail = (await missions.findDetail(missionId: missionId))!;
    expect(detail.schedule.scheduledDate, '2026-10-31');
    expect(detail.schedule.plannedDurationMinutes, 45);
    expect(detail.schedule.revisionNumber, 2);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('原任务页面'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('320宽与两倍字号可选择文字，不发生布局溢出', (tester) async {
    await mount(tester, ScriptedModel([]), width: 320, textScale: 2);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => assistant.close());
  });
  assistantTest('取消节点助手菜单后，普通入口使用当前任务上下文', (tester) async {
    final goal = goals.prepareCreation(title: '目标');
    await goals.create(goal);
    final node = goals.prepareNodeCreation(goalId: goal.id, title: '节点');
    await goals.createNode(node);
    await mount(tester, ScriptedModel([]));
    final pageContext = tester.element(find.byKey(const Key('original-draft')));
    AssistantEntryScope.maybeOf(pageContext)!.openNode(node.id);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    expect(assistant.reference?.type, AssistantReferenceType.mission);
    expect(assistant.reference?.id, missionId);
  });

  assistantTest('保存形象后 AppShell 呼出入口同步更新，原模型与名称不变', (tester) async {
    await mount(tester, ScriptedModel([]), shell: true);
    final profile = assistant.modelProfileId;
    final name = assistant.persona.name;
    final launcher = find.byKey(const Key('assistant-launcher'));
    final image = find.descendant(of: launcher, matching: find.byType(Image));
    for (final preset in AssistantAvatar.presets) {
      await assistant.savePersona(AssistantPersona(name: name, avatar: preset));
      await tester.pumpAndSettle();
      final provider = tester.widget<Image>(image).image as ResizeImage;
      expect((provider.imageProvider as AssetImage).assetName, preset.asset);
      expect(
        tester.getSize(image),
        Size.square(tester.getSize(launcher).shortestSide),
      );
      expect(assistant.modelProfileId, profile);
      expect(assistant.persona.name, name);
      if (preset == AssistantAvatar.fish) {
        await capture(tester, 'launcher-fish');
      }
    }
  });

  for (final width in [320.0, 390.0, 768.0, 1200.0]) {
    assistantTest('真实AppShell $width 宽中央入口可用且不会切换主导航', (tester) async {
      await mount(tester, ScriptedModel([]), width: width, shell: true);
      expect(
        find.byKey(const Key('assistant-launcher')).hitTestable(),
        findsOneWidget,
      );
      final avatar = find.descendant(
        of: find.byKey(const Key('assistant-launcher')),
        matching: find.byType(Image),
      );
      expect(avatar, findsOneWidget);
      final launcherSize = tester.getSize(
        find.byKey(const Key('assistant-launcher')),
      );
      expect(tester.getSize(avatar), Size.square(launcherSize.shortestSide));
      await capture(tester, 'shuqi-launcher-${width.toInt()}');
      await tester.tap(
        find.byKey(const Key('assistant-launcher')).hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('文字').hitTestable(), findsOneWidget);
      await tester.tap(find.text('文字'));
      await pumpUntil(
        tester,
        () => find.byType(AssistantPage).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(assistant.reference, isNull);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('assistant-launcher')).hitTestable(),
        findsOneWidget,
      );
      await tester.runAsync(() => assistant.close());
    });
  }

  assistantTest('真实任务页的圆泡、原位提案、聊天键盘与返回截图', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('visual-move', 'mission', {
          'method': 'update',
          'scope': 'schedule',
          'missionId': missionId,
          'scheduledDate': '2026-10-31',
          'plannedMinutes': 45,
        }),
        (_) => textResponse('已调整到10月31日，计划45分钟。'),
      ]),
      realDetail: true,
    );
    await tester.longPress(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await capture(tester, '01-task-round-menu');
    await tester.tap(find.text('语音'));
    await pumpUntil(tester, () => speech.starts == 1);
    speech.emit!('把这个任务挪到后天，改成45分钟');
    speech.finish!();
    await tester.pump();
    await capture(tester, '02-voice-transcription');
    await tester.tap(find.text('发送'));
    await pumpUntil(
      tester,
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    await tester.pump();
    await capture(tester, '03-inline-proposal');
    await tester.tap(find.byTooltip('展开同一对话'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await capture(tester, '04-secondary-conversation');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 350));
    await capture(tester, '05-conversation-keyboard-space');
    expect(
      tester.getBottomRight(find.byKey(const Key('assistant-input'))).dy,
      lessThanOrEqualTo(544),
    );
    tester.view.resetViewInsets();
    assistant.cancelProposal('visual-move');
    await pumpUntil(tester, () => !assistant.isRunning);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(
      (await missions.findDetail(missionId: missionId))!.schedule.scheduledDate,
      '2026-10-30',
    );
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });
  assistantTest('从实际提案编辑表单保存再确认，不注入其他工具的字段', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('edited-create', 'mission', {
          'method': 'post',
          'title': '待编辑标题',
          'scheduledDate': '2026-10-31',
          'plannedMinutes': 25,
        }),
        (_) => textResponse('已按修改后的提案创建。'),
      ]),
    );
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '创建一个复习任务',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => assistant.operations.any(
        (item) => item.status == AssistantOperationStatus.waitingConfirmation,
      ),
    );
    expect(find.text('确认执行'), findsNothing);
    final operation = find.text('创建任务 · 待编辑标题');
    await tester.ensureVisible(operation);
    await tester.tap(operation);
    await tester.pumpAndSettle();
    final edit = find.text('修改');
    await Scrollable.ensureVisible(tester.element(edit), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(edit.hitTestable());
    await tester.pumpAndSettle();
    final title = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '名称',
    );
    await tester.ensureVisible(title);
    await tester.enterText(title, '通过表单修改的新标题');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final save = find.text('保存提案');
    await Scrollable.ensureVisible(tester.element(save), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();
    expect(assistant.operations.single.input.keys.toSet(), {
      'method',
      'title',
      'scheduledDate',
      'plannedMinutes',
    });
    expect(assistant.operations.single.input['title'], '通过表单修改的新标题');
    final confirm = find.text('确认执行');
    await Scrollable.ensureVisible(tester.element(confirm), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(confirm.hitTestable());
    await pumpUntil(tester, () => !assistant.isRunning);
    expect(
      (await missions.reader.findAllDetails()).any(
        (item) => item.mission.title == '通过表单修改的新标题',
      ),
      isTrue,
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('用户消息可编辑后重发，原会话保留', (tester) async {
    final model = ScriptedModel([
      (_) => textResponse('第一答'),
      (_) => textResponse('修改后答'),
    ]);
    await mount(tester, model);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    final attachment = AssistantAttachment.fromBytes(
      'plan.md',
      Uint8List.fromList(utf8.encode('需要保留的附件正文')),
    );
    await tester.runAsync(
      () => assistant.sendMessage(
        UserMessage.withContent(
          content: [
            const TextBlock(text: '第一句'),
            attachment.block,
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final originalId = assistant.currentSessionId!;
    await tester.tap(
      find.byKey(const Key('assistant-user-message-actions')).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-edit-resend')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-edit-message-input')),
      '修改后的一句',
    );
    await tester.tap(find.byKey(const Key('assistant-edit-message-send')));
    await pumpUntil(
      tester,
      () => assistant.currentSessionId != originalId && !assistant.isRunning,
    );
    await tester.pumpAndSettle();
    expect(
      assistant.transcript
          .whereType<UserMessage>()
          .single
          .content
          .whereType<TextBlock>()
          .where((block) => AssistantAttachment.textFile(block) == null)
          .single
          .text,
      '修改后的一句',
    );
    expect(
      assistant.transcript
          .whereType<UserMessage>()
          .single
          .content
          .map(AssistantAttachment.textFile)
          .whereType<({String name, String text})>()
          .single
          .text,
      '需要保留的附件正文',
    );
    expect(find.text('修改后的一句'), findsOneWidget);
    await tester.runAsync(() => assistant.close());
  });

  for (final (size, scale) in [
    (const Size(320, 640), 2.0),
    (const Size(844, 390), 1.0),
  ]) {
    assistantTest('编辑重发在短屏与大字号下可操作 ${size.width}×${size.height}', (
      tester,
    ) async {
      await mount(
        tester,
        ScriptedModel([
          (_) => textResponse('第一答'),
          (_) => textResponse('重发回答'),
        ]),
        width: size.width,
        height: size.height,
        textScale: scale,
      );
      await tester.tap(find.byKey(const Key('assistant-launcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文字'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => assistant.send('原问题'));
      await tester.pumpAndSettle();
      final original = assistant.currentSessionId;
      final actions = find.byKey(const Key('assistant-user-message-actions'));
      await tester.ensureVisible(actions);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(actions).shortestSide,
        greaterThanOrEqualTo(AppMetrics.touchTargetMin),
      );
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistant-edit-resend')));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      await tester.pumpAndSettle();
      final input = find.byKey(const Key('assistant-edit-message-input'));
      final send = find.byKey(const Key('assistant-edit-message-send'));
      await tester.enterText(input, '');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.enterText(input, '修改后的问题');
      await tester.pumpAndSettle();
      expect(
        tester.getBottomRight(send).dy,
        lessThanOrEqualTo(size.height - 160),
      );
      expect(tester.takeException(), isNull);
      await capture(tester, 'edit-resend-${size.width.toInt()}');
      await tester.tap(send);
      await pumpUntil(
        tester,
        () => assistant.currentSessionId != original && !assistant.isRunning,
      );
      expect(
        assistant.transcript.whereType<UserMessage>().single.text,
        '修改后的问题',
      );
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('助手回答可通过更多按钮从这里分支', (tester) async {
    final model = ScriptedModel([(_) => textResponse('第一次回答')]);
    await mount(tester, model);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => assistant.send('同一个问题'));
    await tester.pumpAndSettle();
    final originalId = assistant.currentSessionId!;
    await tester.tap(find.byKey(const Key('assistant-message-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-branch-message')));
    await pumpUntil(tester, () => assistant.currentSessionId != originalId);
    await tester.pumpAndSettle();
    expect(
      assistant.transcript.whereType<UserMessage>().map(
        (message) => message.text,
      ),
      ['同一个问题'],
    );
    expect(assistant.transcript.whereType<AssistantMessage>(), hasLength(1));
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('助手回答可重新回答且不重复用户消息', (tester) async {
    final model = ScriptedModel([
      (_) => textResponse('第一次回答'),
      (_) => textResponse('重新生成'),
    ]);
    await mount(tester, model);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => assistant.send('同一个问题'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-message-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-regenerate')));
    await pumpUntil(
      tester,
      () =>
          !assistant.isRunning &&
          assistant.transcript.whereType<AssistantMessage>().lastOrNull?.text ==
              '重新生成',
    );
    await tester.pumpAndSettle();
    expect(
      assistant.transcript.whereType<UserMessage>().map(
        (message) => message.text,
      ),
      ['同一个问题'],
    );
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('服务页从未保存表单获取模型，搜索选择后保存并重开', (tester) async {
    final longModelId = 'model-beta-${'x' * 100}';
    final store = MemoryAssistantSettingsStore();
    final catalog = AssistantModelCatalog(
      clientFactory: () => MockClient((request) async {
        expect(request.url.toString(), 'https://example.invalid/v1/models');
        expect(request.headers['Authorization'], 'Bearer draft-key');
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'model-alpha'},
              {'id': longModelId},
            ],
          }),
          200,
        );
      }),
    );
    await mount(
      tester,
      ScriptedModel([]),
      settingsStore: store,
      modelCatalog: catalog,
    );
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantModelSettingsPage(controller: assistant),
          ),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-add-provider')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      '测试服务',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-address')),
      'https://example.invalid',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-credential')),
      'draft-key',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-provider-fetch-models')),
    );
    await tester.tap(find.byKey(const Key('assistant-provider-fetch-models')));
    await tester.pumpAndSettle();
    // 获取列表只使用草稿，不写目录和凭据。
    expect(
      store.catalog.providers.any((item) => item.displayName == '测试服务'),
      isFalse,
    );
    expect(store.credentials.values.contains('draft-key'), isFalse);
    await tester.enterText(find.widgetWithText(TextField, '搜索模型'), 'beta');
    await tester.pumpAndSettle();
    expect(find.text('model-alpha'), findsNothing);
    await tester.tap(find.text(longModelId));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-model-save')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(
      tester,
      () => store.catalog.providers.any((item) => item.displayName == '测试服务'),
    );
    await tester.pumpAndSettle();
    final provider = store.catalog.providers.singleWhere(
      (item) => item.displayName == '测试服务',
    );
    expect(provider.baseAddress, 'https://example.invalid');
    expect(
      store.catalog.modelsOfProvider(provider.providerId).single.modelId,
      longModelId,
    );
    expect(
      store.catalog
          .modelsOfProvider(provider.providerId)
          .single
          .profileId
          .length,
      lessThanOrEqualTo(64),
    );
    expect(store.credentials[provider.credentialRef], 'draft-key');
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.textContaining('放弃编辑服务修改'), findsNothing);
    expect(find.byType(AssistantProviderEditPage), findsNothing);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantModelSettingsPage(controller: assistant),
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('测试服务'), findsOneWidget);
    await tester.tap(find.text('测试服务'));
    await tester.pumpAndSettle();
    expect(find.text(longModelId), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('模型页声明思考档位与拼写，保存后目录按声明生效', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), width: 1024, settingsStore: store);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(
              controller: assistant,
              provider: store.catalog.providerOf('deepseek-api'),
            ),
          ),
        );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-provider-add-model')),
    );
    await tester.tap(find.byKey(const Key('assistant-provider-add-model')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-model-id')),
      'gpt-test',
    );
    await tester.pumpAndSettle();
    final contextPreset = find.byKey(
      const Key('assistant-model-context-preset-128000'),
    );
    await tester.ensureVisible(contextPreset);
    await tester.tap(contextPreset);
    await tester.pumpAndSettle();
    // 新模型默认不思考；打开后预选 DeepSeek 适配的三档。
    final thinking = find.byKey(const Key('assistant-model-thinking'));
    // 顶部有悬浮工具栏，滚到视口中央再点击，避免命中栏底。
    await Scrollable.ensureVisible(tester.element(thinking), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(thinking);
    await tester.pumpAndSettle();
    // 档位整行点按即勾选或取消：加中档，去掉最高档。
    final medium = find.byKey(const Key('assistant-model-effort-medium'));
    await tester.ensureVisible(medium);
    await tester.tap(medium);
    await tester.pumpAndSettle();
    final max = find.byKey(const Key('assistant-model-effort-max'));
    await tester.ensureVisible(max);
    await tester.tap(max);
    await tester.pumpAndSettle();
    final defaultHigh = find.byKey(
      const Key('assistant-model-default-effort-high'),
    );
    await tester.ensureVisible(defaultHigh);
    await tester.tap(defaultHigh);
    await tester.pumpAndSettle();
    final advanced = find.byKey(const Key('assistant-model-advanced'));
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    final completionField = find.byKey(
      const Key('assistant-model-output-field-maxCompletionTokens'),
    );
    await tester.ensureVisible(completionField);
    await tester.pumpAndSettle();
    await tester.tap(completionField);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-model-temperature')),
      '0.7',
    );
    await tester.pumpAndSettle();
    await capture(tester, 'model-editor-declared');
    final saveModel = find.byKey(const Key('assistant-model-save'));
    await tester.ensureVisible(saveModel);
    await tester.tap(saveModel);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(
      tester,
      () => store.catalog.models.any((model) => model.modelId == 'gpt-test'),
    );
    final saved = store.catalog.models.singleWhere(
      (model) => model.modelId == 'gpt-test',
    );
    expect(saved.reasoningEffort, ReasoningEffort.high);
    expect(saved.contextWindowTokens, 128000);
    expect(saved.reasoningEfforts, {
      ReasoningEffort.off: null,
      ReasoningEffort.low: 'low',
      ReasoningEffort.medium: 'medium',
      ReasoningEffort.high: 'high',
    });
    expect(saved.offeredEfforts, [
      ReasoningEffort.off,
      ReasoningEffort.low,
      ReasoningEffort.medium,
      ReasoningEffort.high,
    ]);
    expect(saved.temperature, 0.7);
    expect(saved.outputLimitField, OutputLimitField.maxCompletionTokens);
    expect(tester.takeException(), isNull);
  });

  assistantTest('新模型单次回复预算默认为 DeepSeek 官方值并可一键选 128K 预设', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), width: 1024, settingsStore: store);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(
              controller: assistant,
              provider: store.catalog.providerOf('deepseek-api'),
            ),
          ),
        );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-provider-add-model')),
    );
    await tester.tap(find.byKey(const Key('assistant-provider-add-model')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-model-id')),
      'deepseek-budget',
    );
    await tester.pumpAndSettle();
    // 预设服务手动新增模型沿用目录的输出预算。
    final budget = tester.widget<TextField>(
      find.byKey(const Key('assistant-model-output-budget')),
    );
    expect(budget.controller!.text, '${DeepSeekFlash.defaultOutputTokens}');
    final contextPreset = find.byKey(
      const Key('assistant-model-context-preset-256000'),
    );
    await tester.ensureVisible(contextPreset);
    await tester.tap(contextPreset);
    await tester.pumpAndSettle();
    final outputPreset = find.byKey(
      const Key('assistant-model-output-preset-131072'),
    );
    await tester.ensureVisible(outputPreset);
    await tester.tap(outputPreset);
    await tester.pumpAndSettle();
    final saveModel = find.byKey(const Key('assistant-model-save'));
    await tester.ensureVisible(saveModel);
    await tester.tap(saveModel);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(
      tester,
      () => store.catalog.models.any(
        (model) => model.modelId == 'deepseek-budget',
      ),
    );
    final saved = store.catalog.models.singleWhere(
      (model) => model.modelId == 'deepseek-budget',
    );
    expect(saved.contextWindowTokens, 256000);
    expect(saved.maxOutputTokens, 131072);
    expect(tester.takeException(), isNull);
  });

  assistantTest('模型只声明一个档位时直接打开模型选择，不显示思考滑杆', (tester) async {
    final store = MemoryAssistantSettingsStore();
    store.catalog = store.catalog.copyWith(
      models: [
        for (final model in store.catalog.models)
          if (model.profileId == 'deepseek-chat')
            model.copyWith(
              reasoningEffort: ReasoningEffort.high,
              reasoningEfforts: const {ReasoningEffort.high: 'high'},
            )
          else
            model,
      ],
    );
    await mount(tester, ScriptedModel([]), settingsStore: store);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    // 单档位不提供滑杆，点按入口直接展开锚定模型列表，不弹全局对话框。
    final control = find.byTooltip('选择模型');
    expect(control, findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('DeepSeek Flash (Messages)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('删除整项服务可取消，确认后从列表移除', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), settingsStore: store);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantModelSettingsPage(controller: assistant),
          ),
        );
    await tester.pumpAndSettle();
    final action = find.byKey(
      const Key('assistant-delete-provider-deepseek-api'),
    );
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(action, findsNothing);
    expect(store.catalog.selection.defaultProfileId, isNull);
  });

  assistantTest('服务模型停用只改草稿，放弃后原配置仍然可用', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), settingsStore: store);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(
              controller: assistant,
              provider: store.catalog.providerOf('deepseek-anthropic'),
            ),
          ),
        );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('assistant-provider-toggle-deepseek'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byTooltip('恢复模型'), findsOneWidget);
    expect(store.catalog.isSelectable('deepseek'), isTrue);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改'));
    await tester.pumpAndSettle();
    expect(store.catalog.isSelectable('deepseek'), isTrue);
  });

  assistantTest('默认模型入口保留独立摘要选择，跟随默认需显式选择', (tester) async {
    final store = MemoryAssistantSettingsStore();
    store.catalog = store.catalog.copyWith(
      selection: const ModelSelection(
        defaultProfileId: 'deepseek-chat',
        summaryProfileId: 'deepseek-chat',
      ),
    );
    await mount(tester, ScriptedModel([]), settingsStore: store);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantModelSettingsPage(controller: assistant),
          ),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-default-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek Flash (Messages)'));
    await tester.pumpAndSettle();
    expect(store.catalog.selection.defaultProfileId, 'deepseek');
    expect(store.catalog.selection.summaryProfileId, 'deepseek-chat');
    await tester.tap(find.byKey(const Key('assistant-summary-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随默认模型'));
    await tester.pumpAndSettle();
    expect(store.catalog.selection.summaryProfileId, isNull);
  });

  for (final (size, scale) in [
    (const Size(320, 568), 1.0),
    (const Size(390, 844), 1.0),
    (const Size(600, 960), 1.0),
    (const Size(768, 1024), 1.3),
    (const Size(1024, 768), 1.0),
    (const Size(1440, 900), 1.0),
    (const Size(844, 390), 1.0),
    (const Size(320, 640), 2.0),
    (const Size(600, 420), 2.0),
  ]) {
    assistantTest('模型设置适配 ${size.width}×${size.height} 字号 $scale', (
      tester,
    ) async {
      final store = MemoryAssistantSettingsStore();
      await mount(
        tester,
        ScriptedModel([]),
        width: size.width,
        height: size.height,
        textScale: scale,
        settingsStore: store,
      );
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => AssistantModelSettingsPage(controller: assistant),
            ),
          );
      await tester.pumpAndSettle();
      final captureName = '${size.width.toInt()}x${size.height.toInt()}-$scale';
      await capture(tester, 'model-overview-$captureName');
      await tester.tap(find.byKey(const Key('assistant-default-model')));
      await tester.pumpAndSettle();
      final defaultModel = store.catalog.modelOfProfile(
        store.catalog.selection.defaultProfileId,
      )!;
      final selected = find.descendant(
        of: find.byType(AssistantModelChoicePicker),
        matching: find.text(defaultModel.label),
      );
      // 模型选择行已改用共享交互面，选中状态由 AppInteractiveSurface 提供。
      final selectedRow = find.ancestor(
        of: selected,
        matching: find.byType(AppInteractiveSurface),
      );
      expect(
        tester.widget<AppInteractiveSurface>(selectedRow).selected,
        isTrue,
      );
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpAndSettle();
        expect(
          RegExp(
            RegExp.escape(defaultModel.label),
          ).allMatches(tester.getSemantics(selectedRow).label).length,
          1,
        );
      } finally {
        semantics.dispose();
      }
      final keyboard = size.height < 500 ? 160.0 : 240.0;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '搜索服务或模型'),
        'DeepSeek',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(selected);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(find.byType(AssistantModelChoicePicker), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      final providerEntry = find.byKey(
        const Key('assistant-provider-deepseek-anthropic'),
      );
      await tester.ensureVisible(providerEntry);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: providerEntry,
          matching: find.byIcon(Icons.dns_outlined),
        ),
      );
      await tester.pumpAndSettle();
      final connection = find.byKey(
        const Key('assistant-provider-connection-section'),
      );
      final models = find.byKey(const Key('assistant-provider-models-section'));
      if (size.width >= 1024 && scale == 1) {
        expect(tester.getTopLeft(connection).dy, tester.getTopLeft(models).dy);
        expect(
          tester.getTopLeft(models).dx - tester.getTopRight(connection).dx,
          AppMetrics.sectionGap,
        );
      } else {
        expect(
          tester.getTopLeft(models).dy,
          greaterThan(tester.getBottomLeft(connection).dy),
        );
      }
      await capture(tester, 'provider-$captureName');
      await tester.ensureVisible(
        find.byKey(const Key('assistant-provider-add-model')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistant-provider-add-model')));
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('assistant-model-id')),
        'ui-check-model',
      );
      await tester.pumpAndSettle();
      final saveModel = find.byKey(const Key('assistant-model-save'));
      await tester.ensureVisible(saveModel);
      await tester.pumpAndSettle();
      final footerWidth = size.width - 2 * (size.width < 360 ? 16 : 24);
      expect(
        tester.getSize(saveModel).width,
        footerWidth < AppLayout.mediumBreakpoint ? footerWidth : 240,
      );
      expect(
        tester.getBottomRight(saveModel).dy,
        lessThanOrEqualTo(size.height - keyboard),
      );
      expect(tester.takeException(), isNull);
      await capture(tester, 'model-editor-keyboard-$captureName');
      await tester.tap(saveModel);
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final nameField = find.byKey(const Key('assistant-provider-name'));
      await tester.ensureVisible(nameField);
      await tester.enterText(nameField, '适配检查');
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      final saveProvider = find.byKey(const Key('assistant-save-settings'));
      expect(
        tester.getBottomRight(saveProvider).dy,
        lessThanOrEqualTo(size.height - keyboard),
      );
      expect(
        tester.getSize(saveProvider).height,
        greaterThanOrEqualTo(AppMetrics.actionMinHeight),
      );
      await tester.tap(saveProvider);
      await pumpUntil(
        tester,
        () =>
            store.catalog.providerOf('deepseek-anthropic').displayName ==
            '适配检查',
      );
      expect(
        store.catalog
            .modelsOfProvider('deepseek-anthropic')
            .any((model) => model.modelId == 'ui-check-model'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('服务草稿和模型参数在宽窄窗口切换后保留', (tester) async {
    await mount(tester, ScriptedModel([]), width: 1440);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(
              controller: assistant,
              provider: assistant.providerCatalog.providerOf(
                'deepseek-anthropic',
              ),
            ),
          ),
        );
    await tester.pumpAndSettle();
    final name = find.byKey(const Key('assistant-provider-name'));
    final address = find.byKey(const Key('assistant-provider-address'));
    await tester.enterText(name, '保留草稿');
    await tester.enterText(address, 'http://localhost:11434/v1');
    final toggle = find.byKey(const Key('assistant-provider-toggle-deepseek'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    for (final width in [320.0, 768.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(name).controller!.text, '保留草稿');
      expect(
        tester.widget<TextField>(address).controller!.text,
        'http://localhost:11434/v1',
      );
      expect(find.byTooltip('恢复模型'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  assistantTest('服务编辑页在320宽双倍字号下可滚动保存且不溢出', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(
      tester,
      ScriptedModel([]),
      width: 320,
      textScale: 2,
      settingsStore: store,
    );
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantProviderEditPage(controller: assistant),
          ),
        );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      '窄屏服务',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-address')),
      'http://localhost:11434/v1',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('assistant-save-settings')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(
      tester,
      () => store.catalog.providers.any((item) => item.displayName == '窄屏服务'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });

  assistantTest('服务缺少地址时保存被拒绝，保存成功后凭据与该服务独立', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), settingsStore: store);
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('助手设置'));
    await tester.pumpAndSettle();
    expect(find.byType(AssistantSettingsPage), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant-model-settings-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-add-provider')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      '独立服务',
    );
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await tester.pumpAndSettle();
    expect(find.textContaining('服务地址'), findsWidgets);
    await tester.enterText(
      find.byKey(const Key('assistant-provider-address')),
      'https://example.invalid/v1',
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-credential')),
      'fake-custom-only-for-test',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('assistant-save-settings')),
    );
    await tester.tap(find.byKey(const Key('assistant-save-settings')));
    await pumpUntil(
      tester,
      () => store.catalog.providers.any((item) => item.displayName == '独立服务'),
    );
    await tester.pumpAndSettle();
    final provider = store.catalog.providers.singleWhere(
      (item) => item.displayName == '独立服务',
    );
    expect(
      store.credentials[provider.credentialRef],
      'fake-custom-only-for-test',
    );
    expect(store.credentials['DEEPSEEK_API_KEY'], 'test-credential');
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => assistant.close());
  });
  for (final width in [390.0, 320.0]) {
    assistantTest('待核对会话明确提示并可新建发送，原草稿和未知结果保留 $width', (tester) async {
      await tester.runAsync(() => goals.dispose());
      goals = goalServiceForTest(_UnavailableGoalRepository(database));
      final model = ScriptedModel([
        (_) => toolResponse('unknown-goal', 'goal', {
          'method': 'post',
          'title': '测试目标',
        }),
        (_) => textResponse('新会话可以正常发送'),
      ]);
      await mount(
        tester,
        model,
        width: width,
        textScale: width == 320 ? 2 : 1,
        settingsStore: MemoryAssistantSettingsStore()
          ..permissionMode = AssistantPermissionMode.full,
      );
      await tester.runAsync(
        () => assistant.send('创建测试目标').timeout(const Duration(seconds: 5)),
      );
      expect(assistant.needsOutcomeResolution, true);
      final originalId = assistant.currentSessionId!;
      assistant.saveDraft(originalId, '原聊天尚未发送的文字');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(width == 320 ? 2 : 1)),
            child: child!,
          ),
          home: AssistantPage(
            controller: assistant,
            development: DevelopmentModeController(supported: false),
            showBack: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('assistant-outcome-pending')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('assistant-send')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('assistant-input')))
            .controller!
            .text,
        '原聊天尚未发送的文字',
      );
      await tester.tap(find.text('新会话继续'));
      await pumpUntil(
        tester,
        () => !assistant.isBusy && assistant.currentSessionId == null,
      );
      await tester.pumpAndSettle();
      expect(assistant.needsOutcomeResolution, false);
      expect(assistant.draftFor(originalId), '原聊天尚未发送的文字');
      expect(model.requests, hasLength(1));
      expect(find.byKey(const Key('assistant-outcome-pending')), findsNothing);
      await tester.enterText(find.byKey(const Key('assistant-input')), '新会话消息');
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('assistant-send')))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('assistant-send')));
      await pumpUntil(
        tester,
        () => !assistant.isRunning && model.requests.length == 2,
      );
      await tester.pumpAndSettle();
      expect(find.text('新会话可以正常发送'), findsOneWidget);
      await tester.runAsync(() => assistant.openConversation(originalId));
      await tester.pumpAndSettle();
      expect(assistant.needsOutcomeResolution, true);
      expect(assistant.draft, '原聊天尚未发送的文字');
      expect(model.requests, hasLength(2));
      expect(tester.takeException(), isNull);
    });
  }

  assistantTest('发送按钮随输入激活、清空禁用，启用箭头使用主色上的白色', (tester) async {
    await mount(tester, ScriptedModel([]));
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    IconButton send() =>
        tester.widget<IconButton>(find.byKey(const Key('assistant-send')));
    expect(send().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('assistant-input')), '调整明天任务');
    await tester.pump();
    expect(send().onPressed, isNotNull);
    final icon = send().icon as Icon;
    expect(icon.color, AppTheme.light.colorScheme.onPrimary);
    await tester.enterText(find.byKey(const Key('assistant-input')), '   ');
    await tester.pump();
    expect(send().onPressed, isNull);
    await tester.tap(find.byTooltip('助手设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant-model-settings-entry')));
    await tester.pumpAndSettle();
    // 目录总览不持有草稿，保存按钮只出现在单个服务的编辑页。
    expect(find.byKey(const Key('assistant-save-settings')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant-add-provider')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('assistant-save-settings')),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const Key('assistant-provider-name')),
      '新服务',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('assistant-save-settings')),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  assistantTest('平板横屏浮层避开侧栏，正文宽度、旋转和分屏键盘均适配', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) => toolResponse('tablet-query', 'mission', {
          'method': 'get',
          'scope': 'schedule',
          'date': '2026-10-29',
        }),
        (_) => textResponse(
          '## 当前安排\n\n**今天没有排期。**\n\n- 可以创建新的学习任务\n- 也可以调整现有安排\n\n```dart\nfinal title = "复习布局";\n```',
        ),
      ]),
      width: 1280,
      height: 800,
      shell: true,
    );
    expect(
      tester.getCenter(find.byKey(const Key('assistant-launcher'))).dy,
      greaterThan(700),
    );
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('文字')).left, greaterThan(192));
    await capture(tester, '06-tablet-side-menu');
    await tester.tap(find.text('语音'));
    await pumpUntil(tester, () => !voice.starting && speech.starts == 1);
    speech.emit!('调整任务');
    await tester.pump();
    final bubble = tester.getRect(
      find.byKey(const Key('assistant-voice-bubble')),
    );
    expect(bubble.left, greaterThanOrEqualTo(176));
    expect(bubble.right, lessThanOrEqualTo(1268));
    expect(bubble.top, greaterThanOrEqualTo(12));
    expect(bubble.bottom, lessThanOrEqualTo(788));
    await capture(tester, '07-tablet-voice-bubble');
    await tester.tap(find.byTooltip('展开同一对话'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant-input')), '看看安排');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(tester, () => !assistant.isRunning);
    await tester.pumpAndSettle();
    // 分屏后输入区跟随真实右栏宽度，不再等于整窗扣侧栏的固定值。
    final paneWidth = tester.getSize(find.byType(AssistantPage)).width;
    expect(
      tester.getSize(find.byKey(const Key('assistant-composer'))).width,
      paneWidth,
    );
    expect(paneWidth, greaterThanOrEqualTo(AppLayout.paneRightMin));
    expect(paneWidth, lessThanOrEqualTo(AppLayout.assistantPaneMaxWidth));
    expect(paneWidth, lessThan(1280 - AppLayout.railWidthExtended));
    await tester.tap(find.textContaining('处理过程').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(
            find.byKey(
              PageStorageKey((
                'assistant-tool',
                assistant.currentSessionId,
                'tablet-query',
              )),
            ),
          )
          .height,
      lessThan(80),
    );
    await capture(tester, '08-tablet-markdown-conversation');
    await tester.enterText(find.byKey(const Key('assistant-input')), '旋转保留的草稿');
    tester.view.physicalSize = const Size(800, 1280);
    await tester.pumpAndSettle();
    expect(find.text('旋转保留的草稿'), findsOneWidget);
    await capture(tester, '09-tablet-portrait-conversation');
    tester.view.physicalSize = const Size(600, 420);
    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomRight(find.byKey(const Key('assistant-send'))).dy,
      lessThanOrEqualTo(260),
    );
    expect(tester.takeException(), isNull);
    await capture(tester, '10-split-window-keyboard');
  });
  Future<void> openAssistantChat(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('assistant-launcher')).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
  }

  DetailPaneController paneController(WidgetTester tester) =>
      tester.widget<DetailPaneHost>(find.byType(DetailPaneHost)).controller;

  assistantTest('真实 AppShell：橱窗门门槛按 864 正文宽，952/953 跨阈值不丢会话', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1280,
      height: 956,
      shell: true,
    );
    await openAssistantChat(tester);
    final controller = paneController(tester);
    final chat = find.byType(AssistantPage);
    final door = find.byKey(const Key('pane-split-door'));
    expect(door, findsOneWidget);
    expect(tester.getSize(door).width, AppLayout.splitDoorWidth);
    expect(
      tester.getSize(find.byKey(const Key('pane-split-door-track'))).width,
      AppLayout.splitDoorTrackWidth,
    );
    final pageState = tester.state(chat);
    await tester.enterText(find.byKey(const Key('assistant-input')), '跨阈值草稿');

    // 952：正文 863 < 864，聊天铺满窗口，没有门。
    tester.view.physicalSize = const Size(952, 956);
    await tester.pumpAndSettle();
    expect(door, findsNothing);
    expect(tester.getSize(chat).width, 952);
    expect(find.byKey(const Key('assistant-input')), findsOneWidget);

    // 953：正文 864，刚好进入分屏，工作区与门同时出现。
    tester.view.physicalSize = const Size(953, 956);
    await tester.pumpAndSettle();
    expect(door, findsOneWidget);
    // 门槛处两栏都取最小值：工作区 480、助手 360。
    expect(tester.getSize(chat).width, AppLayout.paneRightMin);
    expect(find.byKey(const Key('today-list')), findsOneWidget);
    expect(find.text('跨阈值草稿'), findsOneWidget);
    expect(tester.state(chat), same(pageState));
    expect(controller.paneSplitRatio, 0.5);
    expect(tester.takeException(), isNull);
  });

  assistantTest('真实助手会话：分隔门全屏与还原不重建页面或清除草稿', (tester) async {
    await mount(
      tester,
      ScriptedModel([(_) => textResponse('折叠也要保留这条回复')]),
      width: 1578,
      height: 956,
      shell: true,
    );
    await openAssistantChat(tester);
    final controller = paneController(tester);
    final chat = find.byType(AssistantPage);
    final chatState = tester.state(chat);
    final navigator = controller.navigatorKey.currentState;
    await tester.enterText(find.byKey(const Key('assistant-input')), '折叠前的草稿');

    // 点分隔门令右侧页面全屏，工作区隐藏但聊天不 pop。
    final door = find.byKey(const Key('pane-split-door'));
    await tester.tap(door);
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byKey(const Key('pane-split-door')), findsNothing);
    expect(find.byKey(const Key('pane-restore-split')), findsOneWidget);
    expect(tester.state(chat), same(chatState));
    expect(controller.navigatorKey.currentState, same(navigator));
    expect(controller.entries, hasLength(1));

    // 顶栏还原动作保留同一个会话和同一份未发送草稿。
    await tester.tap(find.byKey(const Key('pane-restore-split')));
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(tester.state(chat), same(chatState));
    expect(find.text('折叠前的草稿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('真实 AppShell：顶栏与系统返回在全屏返回深度优先恢复分栏', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1280,
      height: 956,
      shell: true,
    );
    await openAssistantChat(tester);
    final controller = paneController(tester);
    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    final restore = find.byKey(const Key('pane-restore-split'));
    expect(restore, findsOneWidget);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);

    // 顶栏返回箭头与系统返回同义：到进入全屏时的栈深先恢复分栏。
    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(controller.entries, hasLength(1));
    expect(find.byType(AssistantPage), findsOneWidget);

    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(controller.entries, hasLength(1));
    expect(find.byType(AssistantPage), findsOneWidget);

    // 再返回才离开聊天，回到可见工作区。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.entries, isEmpty);
    expect(find.byType(AssistantPage, skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('today-list')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('门不抢输入框方向键，读屏动作与拖动改同一条比例', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1280,
      height: 956,
      shell: true,
    );
    await openAssistantChat(tester);
    final controller = paneController(tester);
    expect(controller.paneSplitRatio, 0.5);

    // 输入框获得焦点后按方向键：只移动光标，不改分屏比例。
    await tester.tap(find.byKey(const Key('assistant-input')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(controller.paneSplitRatio, 0.5);
    expect(controller.paneDisplayMode, PaneDisplayMode.split);

    // 读屏「加宽」动作走同一控制器：比例与两栏一起变。
    final data = tester
        .getSemantics(find.byKey(const Key('pane-split-door-semantics')))
        .getSemanticsData();
    expect(data.value, '右侧页面占宽 50%');
    // 读屏仍提供加/减动作名，走同一条控制器比例。
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.hasAction(SemanticsAction.decrease), isTrue);
    expect(tester.takeException(), isNull);
  });

  assistantTest('全屏助手跨窄窗缩放保留实例，回到宽窗可显式还原', (tester) async {
    await mount(
      tester,
      ScriptedModel([]),
      width: 1280,
      height: 956,
      shell: true,
    );
    await openAssistantChat(tester);
    final controller = paneController(tester);
    final chatState = tester.state(find.byType(AssistantPage));
    await tester.enterText(find.byKey(const Key('assistant-input')), '恢复后的草稿');
    controller.togglePaneFullScreen();
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(390, 956);
    await tester.pumpAndSettle();
    expect(controller.isPaneFullScreen, isTrue);
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(controller.entries, hasLength(1));

    tester.view.physicalSize = const Size(1280, 956);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pane-restore-split')));
    await tester.pumpAndSettle();
    expect(controller.paneDisplayMode, PaneDisplayMode.split);
    expect(tester.state(find.byType(AssistantPage)), same(chatState));
    expect(find.text('恢复后的草稿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  assistantTest('新会话按钮连续点击不写空历史，第一条发送才出现一条会话', (tester) async {
    await mount(
      tester,
      ScriptedModel([(_) => textResponse('第一条回复')]),
      width: 390,
    );
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byTooltip('新会话'));
      await pumpUntil(tester, () => !assistant.isBusy);
      await tester.pumpAndSettle();
    }
    expect(assistant.currentSessionId, isNull);
    expect(assistant.conversations, isEmpty);
    expect(await database.select(database.assistantSessions).get(), isEmpty);
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '第一条真正发送的消息',
    );
    expect(assistant.conversations, isEmpty);
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => !assistant.isRunning && assistant.transcript.isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(assistant.currentSessionId, isNotNull);
    expect(assistant.conversations, hasLength(1));
    await tester.tap(find.byTooltip('新会话'));
    await pumpUntil(tester, () => !assistant.isBusy);
    await tester.pumpAndSettle();
    expect(assistant.currentSessionId, isNull);
    expect(find.text('第一条真正发送的消息'), findsNothing);
    expect(assistant.conversations, hasLength(1));
  });

  assistantTest('手机端呼出侧栏抽屉支持搜索、重命名状态与切换会话，窄屏大字适配', (tester) async {
    await mount(
      tester,
      ScriptedModel([(_) => textResponse('阅读建议'), (_) => textResponse('学习建议')]),
      width: 390,
    );
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => assistant.send('讨论阅读计划'));
    final first = assistant.currentSessionId!;
    await tester.runAsync(() => assistant.renameConversation(first, '调整阅读计划'));
    await tester.runAsync(
      () => assistant.startNewSession(clearReference: true),
    );
    await tester.runAsync(() => assistant.send('讨论本周学习'));
    final second = assistant.currentSessionId!;
    await tester.runAsync(() => assistant.renameConversation(second, '本周学习安排'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('assistant-history')), findsNothing);
    await tester.tap(find.byKey(const Key('assistant-sidebar-open')));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const Key('assistant-sidebar-drawer'));
    expect(drawer, findsOneWidget);
    expect(
      find.descendant(of: drawer, matching: find.text('调整阅读计划')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('本周学习安排')),
      findsOneWidget,
    );
    await capture(tester, '11-phone-conversation-sidebar-drawer');

    // 在抽屉里重命名当前会话，验证空标题/未改名时禁用保存。
    await tester.tap(find.byKey(ValueKey('assistant-sidebar-menu-$second')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    FilledButton save() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存'));
    expect(save().onPressed, isNull);
    final rename = find.byKey(const Key('assistant-rename-input'));
    await tester.enterText(rename, '  ');
    await tester.pump();
    expect(save().onPressed, isNull);
    await tester.enterText(rename, '学习安排调整');
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('保存'));
    await pumpUntil(
      tester,
      () => assistant.conversations.any((item) => item.title == '学习安排调整'),
    );
    await tester.pumpAndSettle();
    expect(assistant.currentSessionId, second);

    // 抽屉内搜索并切换回另一段会话，窄屏 2x 大字无溢出，点击后自动收起抽屉。
    await tester.enterText(
      find.byKey(const Key('assistant-sidebar-search-input')),
      '阅读',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: drawer, matching: find.text('调整阅读计划')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('学习安排调整')),
      findsNothing,
    );
    currentTextScale = 2;
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(
      find.descendant(of: drawer, matching: find.text('调整阅读计划')),
    );
    await pumpUntil(tester, () => assistant.currentSessionId == first);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byType(AssistantPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (width, textScale) in [
    (320.0, 2.0),
    (390.0, 1.0),
    (768.0, 1.0),
    (1440.0, 1.0),
  ]) {
    assistantTest('短回复卡片使用正文可用宽度 $width 字号 $textScale', (tester) async {
      await mount(
        tester,
        ScriptedModel([(_) => textResponse('收到。')]),
        width: width,
        textScale: textScale,
      );
      await tester.tap(find.byKey(const Key('assistant-launcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('文字'));
      await pumpUntil(
        tester,
        () => find.byType(AssistantPage).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('assistant-input')), '你好');
      await tester.pump();
      await tester.tap(find.byKey(const Key('assistant-send')));
      await pumpUntil(tester, () => !assistant.isRunning);
      await tester.pumpAndSettle();
      final list = find.byKey(const Key('assistant-conversation-list'));
      expect(tester.widget<ListView>(list).reverse, isFalse);
      expect(
        tester.getTopLeft(find.text('你好')).dy,
        lessThan(tester.getTopLeft(list).dy + tester.getSize(list).height / 2),
        reason: '短会话从顶部开始排列，不应贴在视口底部',
      );
      final padding = tester
          .widget<ListView>(list)
          .padding!
          .resolve(TextDirection.ltr);
      final available = tester.getSize(list).width - padding.horizontal;
      final bubble = find
          .ancestor(
            of: find.byType(AssistantMarkdown),
            matching: find.byType(Material),
          )
          .first;
      expect(
        tester.getSize(bubble).width,
        closeTo(available.clamp(0.0, 860.0), .01),
        reason: '短回复也应获得完整阅读宽度，宽屏最多 860；不能只给 maxWidth 后随文字收缩',
      );
      final userBubble = find
          .ancestor(of: find.text('你好'), matching: find.byType(Material))
          .first;
      expect(
        tester.getSize(userBubble).width,
        lessThan(tester.getSize(bubble).width),
      );
      expect(
        tester.getTopRight(userBubble).dx,
        closeTo(tester.getTopRight(list).dx - padding.right, .01),
      );
      final bodyLeft = tester.getTopLeft(bubble).dx + AppMetrics.spaceLg;
      expect(
        tester.getTopLeft(find.byType(AssistantMarkdown)).dx,
        closeTo(bodyLeft, .01),
        reason: '正文必须从卡片左侧内边距开始，不能随短回复收窄后被推到右侧',
      );
      expect(tester.getTopLeft(find.text('收到。')).dx, closeTo(bodyLeft, .01));
      final copy = find.byTooltip('复制回复');
      final copyButton = find.ancestor(
        of: copy,
        matching: find.byType(IconButton),
      );
      expect(
        tester.getSize(copyButton),
        const Size.square(AppMetrics.touchTargetMin),
      );
      expect(
        copyButton.hitTestable(at: const Alignment(-.9, 0)),
        findsOneWidget,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const Key('assistant-message-actions')))
            .dx,
        closeTo(tester.getTopLeft(bubble).dx, .01),
        reason: '回复操作行位于卡片下方并与卡片左缘对齐',
      );
      expect(
        tester.getTopLeft(copy).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(bubble).dy),
        reason: '回复操作不再占用卡片内部空间',
      );
      expect(tester.takeException(), isNull);
      await capture(tester, 'reply-width-${width.toInt()}');
    });
  }

  for (final width in [390.0, 1440.0]) {
    assistantTest('流式与完成后的段落列表正文都靠左 $width', (tester) async {
      final model = _StreamingReplyModel(
        '你好，我是书祺。\n\n我可以帮你：\n\n- 安排任务\n- 回顾执行\n\n你想从哪件事开始？',
      );
      await mount(tester, model, width: width, chatPage: true);
      await tester.enterText(find.byKey(const Key('assistant-input')), '你好');
      await tester.pump();
      await tester.tap(find.byKey(const Key('assistant-send')));
      await pumpUntil(
        tester,
        () => find.byType(AssistantMarkdown).evaluate().isNotEmpty,
      );
      await tester.pump();
      expect(assistant.isRunning, isTrue);

      void expectBodyAtLeft() {
        final markdown = find.byType(AssistantMarkdown);
        final bubble = find
            .ancestor(of: markdown, matching: find.byType(Material))
            .first;
        final left = tester.getTopLeft(bubble).dx + AppMetrics.spaceLg;
        expect(tester.getTopLeft(markdown).dx, closeTo(left, .01));
        final firstText = find
            .descendant(of: markdown, matching: find.byType(RichText))
            .first;
        expect(tester.getTopLeft(firstText).dx, closeTo(left, .01));
        expect(tester.takeException(), isNull);
      }

      expectBodyAtLeft();
      model.finish.complete();
      await pumpUntil(tester, () => !assistant.isRunning);
      await tester.pumpAndSettle();
      expectBodyAtLeft();
      expect(find.byTooltip('复制回复'), findsOneWidget);
      await capture(tester, 'reply-paragraphs-${width.toInt()}');
    });
  }

  assistantTest('手机消息间距与超长文本在320宽两倍字号下仍可滚动发送', (tester) async {
    await mount(
      tester,
      ScriptedModel([
        (_) =>
            textResponse('**调整建议**\n\n先查看任务内容，再确认新的安排。\n\n- 保留任务说明\n- 确认后再保存'),
      ]),
      width: 390,
    );
    await tester.tap(find.byKey(const Key('assistant-launcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文字'));
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '帮我调整阅读计划',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(tester, () => !assistant.isRunning);
    await tester.pumpAndSettle();
    final user = find.text('帮我调整阅读计划');
    final answer = find.text('调整建议');
    expect(
      tester.getTopLeft(answer).dy - tester.getBottomLeft(user).dy,
      greaterThanOrEqualTo(12),
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    final copy = find.byTooltip('复制回复');
    expect(copy, findsOneWidget);
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, '**调整建议**\n\n先查看任务内容，再确认新的安排。\n\n- 保留任务说明\n- 确认后再保存');
    expect(find.text('已复制回复'), findsOneWidget);
    await capture(tester, '12-phone-message-spacing');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    // 同时模拟系统大字号，避免只按固定设备宽度检查。
    currentTextScale = 2;
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      '还有一个很长的修改意图，需要保留草稿并且让发送按钮能够看见',
    );
    await tester.pump();
    expect(
      find.byKey(const Key('assistant-send')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  assistantTest('任务助手宽屏左下、窄屏居中且快捷消息只预填不发送', (tester) async {
    await mount(
      tester,
      ScriptedModel([(_) => textResponse('先完成最小一步。')]),
      realDetail: true,
      width: 1280,
      height: 900,
    );
    final launcher = find.byKey(const Key('assistant-launcher'));
    final help = find.byKey(const Key('assistant-quick-help'));
    expect(help, findsOneWidget);
    // 「我卡住了」与「我需要帮助」语义相同，只保留一个入口。
    expect(find.byKey(const Key('assistant-quick-stuck')), findsNothing);
    expect(tester.getCenter(launcher).dx, lessThan(100));
    expect(
      tester.getCenter(help).dx,
      greaterThan(tester.getCenter(launcher).dx),
    );

    tester.view.physicalSize = const Size(640, 900);
    await tester.pumpAndSettle();
    expect(help, findsNothing);
    expect(tester.getCenter(launcher).dx, closeTo(320, .01));

    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    await tester.tap(help);
    await pumpUntil(
      tester,
      () => find.byType(AssistantPage).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(
      find.byKey(const Key('assistant-input')),
    );
    expect(input.controller!.text, contains('我需要帮助'));
    // 只预填草稿，不立即发送。
    expect(assistant.isRunning, isFalse);
    expect(find.text('先完成最小一步。'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  assistantTest('侧栏资料空间、定时任务与会话项高度紧凑且定时任务可内联打开', (tester) async {
    final schedules = PlanningScheduleService(
      store: MemoryPlanningScheduleStore(),
      onDeliver: (_) async {},
    );
    addTearDown(schedules.dispose);
    await schedules.start();
    await mount(
      tester,
      ScriptedModel([
        (_) => textResponse('第一轮回复'),
        (_) => textResponse('第二轮回复'),
      ]),
      width: 1440,
      height: 900,
      chatPage: true,
      library: _OutlineOnlyLibrary(),
      planningSchedules: schedules,
    );

    // 创建两条会话，使第一条未选中、第二条选中，验证两者高度一致。
    await tester.enterText(find.byKey(const Key('assistant-input')), '上周复盘');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => assistant.conversations.length == 1 && !assistant.isBusy,
    );
    final firstId = assistant.currentSessionId!;
    await tester.tap(find.byKey(const Key('assistant-sidebar-new')));
    await pumpUntil(
      tester,
      () => assistant.currentSessionId == null && !assistant.isBusy,
    );
    await tester.enterText(find.byKey(const Key('assistant-input')), '你好');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => assistant.conversations.length == 2 && !assistant.isBusy,
    );
    await tester.pumpAndSettle();
    final secondId = assistant.currentSessionId!;

    final libraryItem = find.byKey(const Key('assistant-sidebar-library'));
    final schedulesItem = find.byKey(const Key('assistant-sidebar-schedules'));
    final unselectedTile = find.byKey(ValueKey('assistant-sidebar-$firstId'));
    final selectedTile = find.byKey(ValueKey('assistant-sidebar-$secondId'));
    expect(libraryItem, findsOneWidget);
    expect(schedulesItem, findsOneWidget);
    expect(unselectedTile, findsOneWidget);
    expect(selectedTile, findsOneWidget);

    final libraryRect = tester.getRect(libraryItem);
    final schedulesRect = tester.getRect(schedulesItem);
    expect(schedulesRect.top, greaterThanOrEqualTo(libraryRect.bottom));
    expect(libraryRect.height, lessThanOrEqualTo(38));
    expect(schedulesRect.height, lessThanOrEqualTo(38));
    expect(tester.getSize(unselectedTile).height, lessThanOrEqualTo(38));
    expect(tester.getSize(selectedTile).height, lessThanOrEqualTo(38));
    expect(
      tester.getSize(selectedTile).height,
      closeTo(tester.getSize(unselectedTile).height, 0.5),
    );

    // 展开态点击资料空间：会话行取消双高亮，点击当前会话或再次点击资料空间都可返回对话。
    await tester.tap(libraryItem);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-search-input')), findsOneWidget);
    expect(
      tester.widget<AppInteractiveSurface>(selectedTile).selected,
      isFalse,
    );
    await tester.tap(selectedTile);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-search-input')), findsNothing);
    expect(find.byKey(const Key('assistant-input')), findsOneWidget);
    expect(
      tester.widget<AppInteractiveSurface>(selectedTile).selected,
      isTrue,
    );
    await tester.tap(libraryItem);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-search-input')), findsOneWidget);
    await tester.tap(libraryItem);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-search-input')), findsNothing);
    expect(find.byKey(const Key('assistant-input')), findsOneWidget);

    // 展开态点击定时任务，内联显示定时任务管理且默认仅展示规划标签页。
    await tester.tap(schedulesItem);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedules-tab-planning')), findsOneWidget);
    expect(find.byKey(const Key('schedules-tab-development')), findsOneWidget);
    expect(find.byKey(const Key('planning-schedule-create-row')), findsOneWidget);
    expect(find.text('DSH 实例'), findsNothing);
    expect(find.byKey(const Key('planning-schedule-add-button')), findsNothing);
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tap(find.byKey(const Key('schedules-tab-development')));
    await tester.pumpAndSettle();
    expect(find.text('DSH 实例'), findsOneWidget);
    expect(find.byKey(const Key('planning-schedule-create-row')), findsNothing);
    await tester.tap(find.byKey(const Key('schedules-tab-planning')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('planning-schedule-create-row')), findsOneWidget);

    // 点选会话可切回对话。
    await tester.tap(selectedTile);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('planning-schedule-create-row')), findsNothing);
    expect(find.byKey(const Key('assistant-input')), findsOneWidget);

    // 折叠侧栏后仍可通过图标入口切换定时任务。
    await tester.tap(find.byKey(const Key('assistant-sidebar-collapse')));
    await tester.pumpAndSettle();
    final collapsedSchedules = find.byKey(
      const Key('assistant-sidebar-collapsed-schedules'),
    );
    expect(collapsedSchedules, findsOneWidget);
    await tester.tap(collapsedSchedules);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('planning-schedule-create-row')), findsOneWidget);
    await tester.tap(collapsedSchedules);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('planning-schedule-create-row')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  assistantTest('会话忙时打开资料空间，仍可点击当前会话回到对话', (tester) async {
    final model = _StreamingReplyModel('迟到的回复');
    await mount(
      tester,
      model,
      width: 1440,
      height: 900,
      chatPage: true,
      library: _OutlineOnlyLibrary(),
    );
    await tester.enterText(find.byKey(const Key('assistant-input')), '开始忙');
    await tester.pump();
    await tester.tap(find.byKey(const Key('assistant-send')));
    await pumpUntil(
      tester,
      () => assistant.currentSessionId != null && assistant.isBusy,
    );
    final currentId = assistant.currentSessionId!;
    final currentTile = find.byKey(ValueKey('assistant-sidebar-$currentId'));

    await tester.tap(find.byKey(const Key('assistant-sidebar-library')));
    await tester.pump();
    expect(find.byKey(const Key('library-search-input')), findsOneWidget);

    await tester.tap(currentTile);
    await tester.pump();
    expect(find.byKey(const Key('library-search-input')), findsNothing);
    expect(find.byKey(const Key('assistant-input')), findsOneWidget);

    model.finish.complete();
    await pumpUntil(tester, () => !assistant.isBusy);
    expect(tester.takeException(), isNull);
  });
}
