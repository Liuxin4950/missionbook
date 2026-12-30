import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/presentation/assistant/desktop/windows_assistant_overlay.dart';
import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_mode_view.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:mission_book/application/assistant/assistant_media.dart';
import 'package:mission_book/application/assistant/assistant_controller.dart';
import 'package:mission_book/application/assistant/assistant_speech.dart';
import 'package:mission_book/application/goals/goal_service.dart';
import 'package:mission_book/application/missions/mission_service.dart';
import 'package:mission_book/core/layout/app_layout.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/core/theme/colors.dart';
import 'package:mission_book/data/assistant/drift_session_store.dart';
import 'package:mission_book/data/assistant/drift_unified_reader.dart';
import 'package:mission_book/data/local/app_database.dart';
import 'package:mission_book/data/repositories/drift_goal_repository.dart';
import 'package:mission_book/data/repositories/drift_mission_repository.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_page.dart';
import 'package:mission_book/presentation/assistant/entry/assistant_scope.dart';
import '../../support/assistant_fakes.dart';
import '../../support/service_fixtures.dart';

















class _ComposerController extends DevelopmentModeController {
  @override String get permissionPreset => 'workspace-write';
  _ComposerController({List<String>? efforts})
    : _efforts = efforts ?? const ['low', 'max'],
      _effort = ReasoningEffort.values.byName((efforts ?? const ['low']).first);

  final List<String> _efforts;
  ReasoningEffort _effort;

  @override
  bool get connected => true;
  @override
  bool get loading => false;
  @override
  bool syncingModels = false;
  @override
  String get modelDisplayName => '窄屏开发模型';
  @override
  List<String> get offeredReasoningEfforts => _efforts;
  @override
  String? get selectedReasoningEffort => _effort.name;
  @override
  Future<void> selectReasoningEffort(String effort) async {
    _effort = ReasoningEffort.values.byName(effort);
    notifyListeners();
  }

  @override
  List<({String value, String name, String? description})>
  get permissionOptions => const [
    (value: 'read-only', name: '只读', description: null),
    (value: 'workspace-write', name: '工作区写入', description: null),
  ];
  void sync() {
    syncingModels = true;
    notifyListeners();
  }
}



































/// 语音服务替身：本文件只关心麦克风入口占位，不触发真实识别。
class _TestSpeech implements AssistantSpeech {
  @override
  Future<bool> start({
    required void Function(String) onText,
    required VoidCallback onDone,
    VoidCallback? onProcessing,
    required void Function(String) onError,
  }) async => true;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
}

/// 持续生成直到被取消的模型：用来稳定停在「正在生成」三态上。
class _HangingModel implements StreamingAgentModel {
  final finish = Completer<void>();

  static ModelResponse get _response => ModelResponse(
    message: AssistantMessage(
      content: const [TextBlock(text: '我需要知道复习期限。')],
      provider: 'test',
      model: 'gated',
    ),
    stopReason: ModelStopReason.completed,
  );

  @override
  Future<ModelResponse> complete(
    ModelRequest request,
    CancellationToken cancellation,
  ) async {
    await cancellation.wait(finish.future);
    return _response;
  }

  @override
  Stream<ModelStreamEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    yield const ModelTextDelta(0, '我需要');
    await cancellation.wait(finish.future);
    yield const ModelTextDelta(0, '知道复习期限。');
    yield ModelCompleted(_response);
  }
}

void main() {
  setUpAll(() async {
    for (final name in ['Roboto','Ahem','Segoe UI','PlanPreview','Microsoft YaHei']) {
      final loader = FontLoader(name);
      loader.addFont(File('C:/Windows/Fonts/msyh.ttc').readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  final screen=GlobalKey();
  Future<void> capture(WidgetTester tester,String name) async {
    await tester.pumpAndSettle();
    final boundary = screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image=await boundary.toImage(pixelRatio:1.5);
      final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
      await File('C:/Users/Liuxin/.codex/visualizations/2026/12/19/01a28e0e-a4af-7411-a974-606bc3711ebe/implementation/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  late AppDatabase database;
  late MissionService missions;
  late GoalService goals;
  late AssistantController assistant;
  late AssistantVoiceController voice;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
    missions = MissionService(
      DriftMissionRepository(database),
      clock: () => DateTime.utc(2026, 11, 23),
    );
    goals = goalServiceForTest(DriftGoalRepository(database));
    voice = AssistantVoiceController(_TestSpeech());
  });

  void assistantTest(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        // 页面与控制器在真实异步区域收尾，避免挂起的会话让测试超时。
        assistant.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => assistant.close());
        assistant.dispose();
        voice.dispose();
        await tester.runAsync(() async {
          await missions.dispose();
          await goals.dispose();
          await database.close();
        });
      }
    });
  }

  final send = find.byKey(const Key('assistant-send'));
  final sendSurface = find.byKey(const Key('assistant-send-surface'));
  final input = find.byKey(const Key('assistant-input'));

  Future<void> mount(
    WidgetTester tester,
    AgentModel model, {
    double width = 390,
    double height = 844,
    List<AssistantAttachment> attachments = const [],
    MemoryAssistantSettingsStore? settingsStore,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final store = settingsStore ?? MemoryAssistantSettingsStore();
    // 服务的凭据引用仍是 legacy 键；用例显式准备 Key，避免依赖替身默认值。
    await store.saveCredential('DEEPSEEK_API_KEY', 'test-key');
    assistant = AssistantController(
      unifiedReader: DriftUnifiedReader(database),
      sessionStore: DriftSessionStore(database),
      settingsStore: store,
      missions: missions,
      goals: goals,
      modelOverrides: {'deepseek-chat': model},
      clock: () => DateTime.utc(2026, 11, 23, 9),
    );
    await assistant.initialize();
    if (attachments.isNotEmpty) {
      assistant.saveAttachments(assistant.draftKey, attachments);
    }
    await tester.pumpWidget(
      RepaintBoundary(key:screen,child:MaterialApp(
        debugShowCheckedModeBanner:false, theme: AppTheme.light.copyWith(tooltipTheme:const TooltipThemeData(textStyle:TextStyle(fontFamily:'PlanPreview',color:Colors.white)),outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(textStyle:const TextStyle(fontFamily:'PlanPreview'))),textTheme:AppTheme.light.textTheme.apply(fontFamily:"PlanPreview")),
        home: AssistantScope(
          controller: assistant,
          development: DevelopmentModeController(supported: false),
          voice: voice,
          missions: missions,
          goals: goals,
          child: AssistantPage(
            controller: assistant,
            development: DevelopmentModeController(supported: false),
            showBack: true,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    String reason = '等待助手状态超时',
  }) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue, reason: reason);
  }

  Color surfaceColor(WidgetTester tester) {
    final box = tester.widget<DecoratedBox>(sendSurface);
    return (box.decoration as BoxDecoration).color!;
  }

  Icon sendIcon(WidgetTester tester) =>
      tester.widget<IconButton>(send).icon as Icon;

  /// 发送按钮只保留一个语义节点：从根节点收集带指定 tooltip 的按钮节点。
  List<SemanticsNode> sendNodes(WidgetTester tester, String tooltip) {
    final root = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!;
    return collectAllSemanticsNodesFrom(root).where((node) {
      final data = node.getSemanticsData();
      return data.flagsCollection.isButton && data.tooltip == tooltip;
    }).toList();
  }

  assistantTest('空输入或纯空白时发送为 48dp 槽内 36dp 浅中性圆面，不可发且只剩一个语义节点', (tester) async {
    await mount(tester, ScriptedModel([]));

    // 触控 48dp、可见圆面 36dp、中心同心：圆面只绘制，不缩触控区。
    expect(send, findsOneWidget);
    expect(tester.getSize(send), const Size(48, 48));
    expect(tester.getSize(sendSurface), const Size(36, 36));
    expect(tester.getCenter(sendSurface), tester.getCenter(send));
    expect(surfaceColor(tester), AppColors.light.surfaceMuted);

    final icon = sendIcon(tester);
    expect(icon.icon, Icons.arrow_upward_rounded);
    expect(icon.size, AppMetrics.iconMd);
    expect(icon.color, AppColors.light.textSecondary);

    // 不可发：没有动作，读屏报告禁用按钮。
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    expect(find.byTooltip('发送'), findsOneWidget);
    final disabledNode = sendNodes(tester, '发送');
    expect(disabledNode, hasLength(1));
    final disabledData = disabledNode.single.getSemanticsData();
    expect(disabledData.flagsCollection.isButton, isTrue);
    expect(disabledData.flagsCollection.isEnabled, Tristate.isFalse);
    expect(disabledData.hasAction(SemanticsAction.tap), isFalse);
    expect(disabledNode.single.childrenCount, 0);

    // 附件、麦克风、上下文环、模型入口与发送触控槽等高且中心同线。
    final toolKeys = [
      'assistant-add-attachment',
      'assistant-composer-voice',
      'assistant-context-usage',
    ];
    for (final key in toolKeys) {
      final tool = find.byKey(Key(key));
      expect(tool, findsOneWidget, reason: '$key 应留在工具行');
      expect(tester.getSize(tool).height, AppMetrics.touchTargetMin);
      expect(tester.getCenter(tool).dy, tester.getCenter(send).dy);
    }
    // 模型与思考合成一个入口，与其余工具同线。
    final modelControl = find.byTooltip('模型与思考程度');
    expect(modelControl, findsOneWidget);
    expect(tester.getSize(modelControl).height, AppMetrics.touchTargetMin);
    expect(tester.getCenter(modelControl).dy, tester.getCenter(send).dy);

    await tester.tap(send);
    await tester.pump();
    expect(assistant.transcript, isEmpty, reason: '禁用状态点击不能发送');

    // 纯空白同样不能发送，外观仍是浅中性圆面。
    await tester.enterText(input, '   ');
    await tester.pump();
    expect(tester.widget<IconButton>(send).onPressed, isNull);
    expect(surfaceColor(tester), AppColors.light.surfaceMuted);
    expect(sendIcon(tester).icon, Icons.arrow_upward_rounded);
  });

  assistantTest('内容可发时同一末端槽换成森林绿 36dp 圆面与白色上箭头，48dp 边缘也能发送', (tester) async {
    final model = ScriptedModel([(_) => textResponse('收到')]);
    await mount(tester, model);
    await tester.enterText(input, '整理今天的安排');
    await tester.pump();

    expect(surfaceColor(tester), AppColors.light.primary);
    final icon = sendIcon(tester);
    expect(icon.icon, Icons.arrow_upward_rounded);
    expect(icon.size, AppMetrics.iconMd);
    expect(icon.color, AppTheme.light.colorScheme.onPrimary);
    expect(tester.getSize(sendSurface), const Size(36, 36));
    expect(tester.getSize(send), const Size(48, 48));
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    // 按压/焦点反馈仍在：可发状态保留主色上的白色状态层。
    expect(
      tester.widget<IconButton>(send).style?.overlayColor?.resolve({
        WidgetState.focused,
      }),
      isNotNull,
    );

    final enabledNode = sendNodes(tester, '发送');
    expect(enabledNode, hasLength(1));
    expect(
      enabledNode.single.getSemanticsData().flagsCollection.isEnabled,
      Tristate.isTrue,
    );
    expect(
      enabledNode.single.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );

    // 点在 48dp 槽内、36dp 圆面之外，仍应发送：证明触控没有跟着圆面缩小。
    await tester.tapAt(tester.getCenter(send) + const Offset(20, 20));
    await tester.pump();
    await pumpUntil(tester, () => model.requests.isNotEmpty);
    expect(
      assistant.transcript.whereType<UserMessage>().single.text,
      '整理今天的安排',
    );
  });

  assistantTest('规划发送「我需要」并继续追问，两轮回复按各自消息显示', (tester) async {
    final model = ScriptedModel([
      (_) => textResponse('你希望安排什么？'),
      (_) => textResponse('先列出复习目标。'),
    ]);
    await mount(tester, model, width: 1440);
    for (final (prompt, reply) in [('我需要', '你希望安排什么？'), ('安排复习', '先列出复习目标。')]) {
      await tester.enterText(input, prompt);
      await tester.pump();
      await tester.tap(send);
      await pumpUntil(tester, () => find.text(reply).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }
    expect(model.requests, hasLength(2));
    for (final message in assistant.transcript.whereType<UserMessage>()) {
      expect(find.byKey(ValueKey('turn-${message.id}')), findsOneWidget);
    }
    final reply = find
        .ancestor(of: find.text('先列出复习目标。'), matching: find.byType(Material))
        .first;
    final composer = find
        .ancestor(of: input, matching: find.byType(Material))
        .first;
    expect(tester.getSize(reply).width, AppLayout.assistantReadingMaxWidth);
    expect(tester.getSize(composer).width, tester.getSize(reply).width);
    expect(tester.getTopLeft(composer).dx, tester.getTopLeft(reply).dx);
    expect(tester.takeException(), isNull);
  });

  assistantTest('规划流式回复先显示「我需要」，完成事件到达后显示最终正文', (tester) async {
    final model = _HangingModel();
    await mount(tester, model);
    await tester.enterText(input, '请帮我制定计划');
    await tester.pump();
    await tester.tap(send);
    await pumpUntil(tester, () => find.text('我需要').evaluate().isNotEmpty);
    expect(assistant.isRunning, isTrue);
    model.finish.complete();
    await pumpUntil(
      tester,
      () =>
          !assistant.isRunning && find.text('我需要知道复习期限。').evaluate().isNotEmpty,
    );
    expect(
      assistant.transcript
          .whereType<AssistantMessage>()
          .single
          .content
          .whereType<TextBlock>()
          .single
          .text,
      '我需要知道复习期限。',
    );
    expect(tester.takeException(), isNull);
  });

  assistantTest('正在生成时原位切换为浅绿 36dp 圆面与深绿停止图标，读屏停止本轮且可停止', (tester) async {
    final model = _HangingModel();
    await mount(tester, model);
    await tester.enterText(input, '写一段总结');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    await pumpUntil(tester, () => assistant.isRunning);

    expect(surfaceColor(tester), AppColors.light.primarySoft);
    final icon = sendIcon(tester);
    expect(icon.icon, Icons.stop_rounded);
    expect(icon.size, AppMetrics.iconMd);
    expect(icon.color, AppColors.light.primary);
    expect(tester.getSize(sendSurface), const Size(36, 36));
    expect(tester.getSize(send), const Size(48, 48));

    // 停止不另做一处按钮：同一个末端槽，读屏名称换成「停止本轮」。
    expect(send, findsOneWidget);
    expect(find.byTooltip('停止本轮'), findsOneWidget);
    expect(find.byTooltip('发送'), findsNothing);
    final stopNodes = sendNodes(tester, '停止本轮');
    expect(stopNodes, hasLength(1));
    expect(
      stopNodes.single.getSemanticsData().flagsCollection.isButton,
      isTrue,
    );
    expect(stopNodes.single.childrenCount, 0);

    await tester.tap(send);
    await pumpUntil(tester, () => !assistant.isRunning);
    expect(sendIcon(tester).icon, Icons.arrow_upward_rounded);
    expect(find.byTooltip('发送'), findsOneWidget);
  });

  assistantTest('只有附件也能发送：附件与发送同排，发送保留在原末端槽', (tester) async {
    final file = AssistantAttachment.fromBytes(
      '笔记.txt',
      utf8.encode('今天先复盘再安排'),
    );
    final model = ScriptedModel([(_) => textResponse('收到附件')]);
    await mount(tester, model, attachments: [file]);

    expect(find.text('笔记.txt'), findsOneWidget);
    // 附件数量由输入区上方的附件行表达，工具行不再重复计数。
    // 附件菜单与发送在同一行、等高，发送在最右端。
    final attachment = find.byKey(const Key('assistant-add-attachment'));
    expect(tester.getCenter(attachment).dy, tester.getCenter(send).dy);
    expect(tester.getSize(attachment).height, AppMetrics.touchTargetMin);
    expect(
      tester.getBottomRight(send).dx,
      greaterThan(tester.getBottomRight(attachment).dx),
    );
    expect(surfaceColor(tester), AppColors.light.primary);
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);

    await tester.tap(send);
    await tester.pump();
    await pumpUntil(tester, () => model.requests.isNotEmpty);
    final user = assistant.transcript.whereType<UserMessage>().single;
    expect(user.content.whereType<TextBlock>().single.text, contains('笔记.txt'));
    expect(assistant.attachmentsFor(assistant.draftKey), isEmpty);
  });

  assistantTest('极窄宽度下模型控件收缩不换行，工具与发送保持同线且可点', (tester) async {
    await mount(tester, ScriptedModel([]), width: 320, height: 700);

    final attachment = find.byKey(const Key('assistant-add-attachment'));
    final mic = find.byKey(const Key('assistant-composer-voice'));
    final permission = find.byKey(const Key('assistant-permission-menu'));
    final model = find.byTooltip('模型与思考程度');

    // 320 宽不再把模型挤到上一行：整条工具行保持单行，模型标签自行收缩。
    expect(model, findsOneWidget);
    for (final control in [attachment, mic, permission, model]) {
      expect(tester.getCenter(control).dy, tester.getCenter(send).dy);
      expect(tester.getSize(control).height, AppMetrics.touchTargetMin);
    }
    // 发送是该行最右端，模型入口在上下文环右侧。
    expect(
      tester.getBottomRight(send).dx,
      greaterThan(tester.getBottomRight(mic).dx),
    );
    expect(permission.hitTestable(), findsOneWidget);
    expect(mic.hitTestable(), findsOneWidget);
    expect(
      tester.getSize(send),
      const Size(AppMetrics.touchTargetMin, AppMetrics.touchTargetMin),
    );
    expect(send.hitTestable(), findsOneWidget);
    expect(model.hitTestable(), findsOneWidget);

    // 300 宽同样保持单行且均可点，不产生溢出。
    tester.view.physicalSize = const Size(300, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final control in [attachment, mic, permission, model]) {
      expect(tester.getCenter(control).dy, tester.getCenter(send).dy);
    }
    expect(tester.getSize(attachment).height, AppMetrics.touchTargetMin);
    expect(tester.getSize(mic).height, AppMetrics.touchTargetMin);
    expect(send.hitTestable(), findsOneWidget);
    expect(model.hitTestable(), findsOneWidget);

    // 键盘避让：底部被键盘占用时发送仍在可用区域内且能点中，不被裁掉。
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();
    expect(send.hitTestable(), findsOneWidget);
    expect(tester.getBottomRight(send).dy, lessThanOrEqualTo(500));
    expect(tester.takeException(), isNull);
  });

  assistantTest('visualUI',(tester) async {
    await mount(tester,ScriptedModel([]),width:820,height:480);
    final mouse=await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.byKey(const Key('assistant-context-usage'))));
    await capture(tester,'composer-hover');
    await mouse.removePointer();
    await tester.tap(find.byKey(const Key('assistant-permission-menu')));
    await capture(tester,'composer-permissions');
    await tester.pumpWidget(const SizedBox());
    final dev=_ComposerController();
    final input=TextEditingController(text:'测试输入');
    final focus=FocusNode();
    await tester.pumpWidget(RepaintBoundary(key:screen, child:MaterialApp(debugShowCheckedModeBanner:false,theme:AppTheme.light.copyWith(textTheme:AppTheme.light.textTheme.apply(fontFamily:"PlanPreview")),home:Scaffold(body:Align(alignment:Alignment.bottomCenter,child:DevelopmentComposer(controller:dev,input:input,focusNode:focus,onSend:() async {},onStop:(){},onOpenSettings:(){}))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('development-permission-menu')));
    await capture(tester,'development-permissions');
    await tester.pumpWidget(const SizedBox());
    dev.dispose();input.dispose();focus.dispose();
  });

  testWidgets('visualUIWindows',(tester) async {
    tester.view.physicalSize=const Size(340,340);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.reset);
    const channel=MethodChannel('mission_book/windows_overlay');
    final messenger=tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel,(call) async=>null);
    addTearDown(()=>messenger.setMockMethodCallHandler(channel,null));
    final settings=ThemeSettings(read:() async=>null,write:(_) async{});
    addTearDown(settings.dispose);
    await tester.pumpWidget(RepaintBoundary(key:screen,child:WindowsAssistantOverlayApp(themeSettings:settings)));
    Future<void> fire(String method,Object data) async{
      await messenger.handlePlatformMessage(channel.name,channel.codec.encodeMethodCall(MethodCall(method,data)),(_){});await tester.pumpAndSettle();
    }
    await fire('layout',{'w':340,'h':340,'dock':0,'parts':[{'id':'pending','x':0,'y':0,'w':340,'h':340}]});
    await fire('pendingSummary',{'pendingCount':1,'pendingRequests':[{'id':'op:one','version':'v1','kind':'operationApproval','source':'chat','status':'pending','summary':'将「整理周报」调整到明天上午 10 点？','createdAt':1,'actions':[{'action':'approve','label':'允许调整','enabled':true},{'action':'reject','label':'拒绝','enabled':true},{'action':'openReview','label':'查看详情','enabled':true}]}]});
    await capture(tester,'overlay-permissions');
    await fire('layout',{'w':340,'h':340,'dock':0,'parts':[{'id':'chat','x':0,'y':0,'w':340,'h':340}]});
    await fire('state',{'generation':1,'revision':1,'key':'draft:1','draft':'明天再提醒我','title':'整理周报','messages':[{'id':'a','text':'你想把任务调整到什么时候？'}]});
    await capture(tester,'overlay-chat');
  });

  assistantTest('工具悬停仅填充内容轮廓，保留整格点击区', (tester) async {
    await mount(tester, ScriptedModel([]), width: 900);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    Color? hover;
    for (final button in [
      find.byKey(const Key('assistant-add-attachment')),
      find.byKey(const Key('assistant-permission-menu')),
      find.byKey(const Key('assistant-composer-voice')),
      find.byKey(const Key('assistant-context-usage')),
      find.byTooltip('模型与思考程度'),
    ]) {
      final surface = find.descendant(
        of: button,
        matching: find.byWidgetPredicate(
          (w) => w is AnimatedContainer && w.decoration is ShapeDecoration,
        ),
      );
      expect(tester.getSize(button).height, 48);
      expect(tester.getSize(surface).height, AppMetrics.iconButtonSurface);
      await mouse.moveTo(tester.getCenter(button));
      await tester.pumpAndSettle();
      final color =
          (tester.widget<AnimatedContainer>(surface).decoration
                  as ShapeDecoration)
              .color!;
      expect(color.a, greaterThan(0));
      hover ??= color;
      expect(color, hover);
    }
  });

  assistantTest('规划输入框切换全局操作权限，运行时禁用菜单', (tester) async {
    final store = MemoryAssistantSettingsStore();
    final model = _HangingModel();
    await mount(tester, model, width: 320, settingsStore: store);
    final menu = find.byKey(const Key('assistant-permission-menu'));
    expect(menu.hitTestable(), findsOneWidget);
    expect(find.byTooltip('操作权限 · 自动'), findsOneWidget);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('assistant-permission-full')));
    await tester.pumpAndSettle();
    expect(assistant.permissionMode, AssistantPermissionMode.full);
    expect((await store.load()).permissionMode, AssistantPermissionMode.full);
    expect(find.byTooltip('操作权限 · 完全'), findsOneWidget);
    expect(assistant.currentSessionId, isNull);

    await tester.runAsync(
      () => assistant.setPermissionMode(AssistantPermissionMode.standard),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('操作权限 · 询问'), findsOneWidget);

    try {
      await tester.enterText(input, '开始这轮测试');
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      await pumpUntil(
        tester,
        () => assistant.liveActivity.value.modelRequestRunning,
      );
      expect(
        tester.widget<PopupMenuButton<AssistantPermissionMode>>(menu).enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    } finally {
      model.finish.complete();
    }
    await pumpUntil(tester, () => !assistant.isRunning);
    expect(
      tester.widget<PopupMenuButton<AssistantPermissionMode>>(menu).enabled,
      isTrue,
    );
  });

  assistantTest('发送按钮可键盘聚焦并用 Enter 激活，三态共用一个按钮语义节点', (tester) async {
    final model = ScriptedModel([(_) => textResponse('已发送')]);
    await mount(tester, model);
    await tester.enterText(input, '用键盘发送');
    await tester.pump();

    final focusNode = Focus.of(
      tester.element(find.descendant(of: send, matching: find.byType(Icon))),
    );
    expect(focusNode.canRequestFocus, isTrue);
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    final nodes = sendNodes(tester, '发送');
    expect(nodes, hasLength(1));
    expect(nodes.single.childrenCount, 0, reason: '三态只用一个按钮承载，不叠加语义节点');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await pumpUntil(tester, () => model.requests.isNotEmpty);
    expect(assistant.transcript.whereType<UserMessage>().single.text, '用键盘发送');
  });

  assistantTest('输入法组合中的回车不发送，组合结束后的回车才发送', (tester) async {
    final model = ScriptedModel([(_) => textResponse('收到')]);
    await mount(tester, model);
    await tester.tap(input);
    await tester.pump();

    // 输入法仍在组合候选时，回车只确认候选，不能提交到会话。
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '组合文字',
        composing: TextRange(start: 0, end: 4),
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump();
    expect(assistant.draft, '组合文字');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(model.requests, isEmpty);

    // 组合结束后回车按真实用户路径发送。
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '组合文字',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpUntil(tester, () => model.requests.isNotEmpty);
    expect(assistant.transcript.whereType<UserMessage>().single.text, '组合文字');
  });

  assistantTest('Enter 发送，Shift+Enter 插入换行且不发送', (tester) async {
    // 桌面键盘：Enter 由输入区发送绑定处理，换行由文本输入动作产生。
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final model = ScriptedModel([(_) => textResponse('收到')]);
      await mount(tester, model);
      await tester.tap(input);
      await tester.pump();
      await tester.enterText(input, '第一行');
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      // 多行输入框的换行由引擎在文本输入中提交；键盘测试以同一编辑值模拟。
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '第一行\n',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(assistant.draft, contains('\n'));
      expect(model.requests, isEmpty);

      await tester.enterText(input, '直接发送');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpUntil(tester, () => model.requests.isNotEmpty);
      expect(assistant.transcript.whereType<UserMessage>().single.text, '直接发送');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  assistantTest('模型与思考弹层拖动滑杆松手后提交一次并回显档位', (tester) async {
    await mount(tester, ScriptedModel([]));
    final control = find.byTooltip('模型与思考程度');
    expect(control, findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);

    final efforts = assistant.reasoningEfforts;
    expect(efforts.length, greaterThan(1));
    final before = assistant.reasoningEffort;
    final target = before == efforts.last ? efforts.first : efforts.last;
    final delta = before == efforts.last ? -300.0 : 300.0;
    await tester.drag(find.byType(Slider), Offset(delta, 0));
    await tester.pumpAndSettle();

    // 松手只提交一次，浮层保持打开，允许立即调回原档。
    expect(assistant.reasoningEffort, target);
    expect(find.byType(Slider), findsOneWidget);
    await tester.drag(find.byType(Slider), Offset(-delta, 0));
    await tester.pumpAndSettle();
    expect(assistant.reasoningEffort, delta > 0 ? efforts.first : efforts.last);
    await tester.drag(find.byType(Slider), Offset(delta, 0));
    await tester.pumpAndSettle();
    expect(assistant.reasoningEffort, target);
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

  assistantTest('模型与思考弹层点外部关闭不改写档位', (tester) async {
    await mount(tester, ScriptedModel([]));
    final before = assistant.reasoningEffort;
    await tester.tap(find.byTooltip('模型与思考程度'));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);

    await tester.tapAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(assistant.reasoningEffort, before);
  });

  assistantTest('生成中模型与思考控件禁用，不能打开弹层', (tester) async {
    final model = _HangingModel();
    await mount(tester, model);
    await tester.enterText(input, '写一段总结');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    await pumpUntil(tester, () => assistant.isRunning);

    final control = find.byTooltip('模型与思考程度');
    final button = find.descendant(
      of: control,
      matching: find.byType(TextButton),
    );
    expect(button, findsOneWidget);
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    await tester.tap(control, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);

    model.finish.complete();
    await pumpUntil(tester, () => !assistant.isRunning);
  });

  assistantTest('模型只提供一个档位时直接打开模型选择，不显示思考滑杆', (tester) async {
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

    final control = find.byTooltip('选择模型');
    expect(control, findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('DeepSeek Flash (Messages)'), findsOneWidget);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek Flash (Messages)'), findsNothing);
  });

  assistantTest('空白会话选择模型只改新会话默认值，不创建会话', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), settingsStore: store);
    expect(assistant.currentSessionId, isNull);
    expect(store.profileId, 'deepseek-chat');

    await tester.tap(find.byTooltip('模型与思考程度'));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek Flash (Messages)'), findsNothing);
    await tester.tap(find.text('DeepSeek Flash'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('DeepSeek Flash (Messages)'));
    await pumpUntil(tester, () => store.profileId == 'deepseek');
    await tester.pumpAndSettle();

    expect(assistant.currentSessionId, isNull);
    expect(store.profileId, 'deepseek');
  });

  assistantTest('已有会话切换模型只作用于当前会话，不改默认模型', (tester) async {
    final store = MemoryAssistantSettingsStore();
    final model = ScriptedModel([(_) => textResponse('收到')]);
    await mount(tester, model, settingsStore: store);
    await tester.enterText(input, '创建会话');
    await tester.pump();
    await tester.tap(send);
    await pumpUntil(
      tester,
      () => assistant.currentSessionId != null && !assistant.isBusy,
    );
    await tester.pumpAndSettle();
    final sessionId = assistant.currentSessionId;
    final defaultBefore = store.profileId;

    await tester.tap(find.byTooltip('模型与思考程度'));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek Flash (Messages)'), findsNothing);
    await tester.tap(find.text('DeepSeek Flash'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('DeepSeek Flash (Messages)'));
    await pumpUntil(tester, () => assistant.modelProfileId == 'deepseek');
    await tester.pumpAndSettle();

    expect(assistant.currentSessionId, sessionId);
    expect(store.profileId, defaultBefore);
  });

  assistantTest('模型列表在上方独立浮层反复展开收起不崩溃，下方滑杆卡片尺寸与位置不变', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final store = MemoryAssistantSettingsStore();
      await mount(tester, ScriptedModel([]), settingsStore: store);

      final trigger = find.byTooltip('模型与思考程度');
      // 反复快速开关外层触发器，验证无动画残态或状态崩溃。
      for (var i = 0; i < 4; i++) {
        await tester.tap(trigger);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      // 奇数次为打开；此时已开关 4 次（关闭），再点一次打开。
      await tester.tap(trigger);
      await tester.pumpAndSettle();

      final reasoningCard = find.byKey(const Key('chat-reasoning-card'));
      final listCard = find.byKey(const Key('chat-model-list-card'));
      expect(reasoningCard, findsOneWidget);
      expect(listCard, findsNothing);
      final closedRect = tester.getRect(reasoningCard);

      // 连续反复展开/收起上方模型列表，下方思考强度卡片尺寸与位置纹丝不动。
      final toggleModelButton = find.descendant(
        of: reasoningCard,
        matching: find.text('DeepSeek Flash'),
      );
      for (var i = 0; i < 6; i++) {
        await tester.tap(toggleModelButton);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pumpAndSettle();
        if (i.isEven) {
          expect(listCard, findsOneWidget);
          final listRect = tester.getRect(listCard);
          final reasoningRect = tester.getRect(reasoningCard);
          expect(reasoningRect, closedRect);
          expect(listRect.bottom, lessThan(reasoningRect.top));
          expect(listRect.left, closeTo(reasoningRect.left, 0.5));
          expect(listRect.right, closeTo(reasoningRect.right, 0.5));
          expect(listRect.width, closeTo(reasoningRect.width, 0.5));
        } else {
          expect(listCard, findsNothing);
          expect(tester.getRect(reasoningCard), closedRect);
        }
      }

      // 再次展开并测试内联搜索与点选。
      await tester.tap(toggleModelButton);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '搜索模型'),
        'Messages',
      );
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek Flash (Messages)'), findsOneWidget);
      await tester.tap(find.text('DeepSeek Flash (Messages)'));
      await pumpUntil(tester, () => store.profileId == 'deepseek');
      await tester.pumpAndSettle();
      expect(listCard, findsNothing);
      expect(reasoningCard, findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  assistantTest('模型浮层在手机竖屏、极窄屏与软键盘弹出时左右齐平且不越界', (tester) async {
    final store = MemoryAssistantSettingsStore();
    await mount(tester, ScriptedModel([]), settingsStore: store);
    addTearDown(tester.view.resetPadding);

    final reasoningCard = find.byKey(const Key('chat-reasoning-card'));
    final listCard = find.byKey(const Key('chat-model-list-card'));
    final toggleModelButton = find.descendant(
      of: reasoningCard,
      matching: find.text('DeepSeek Flash'),
    );

    for (final scenario in [
      (size: const Size(390, 844), keyboard: 0.0, topPadding: 44.0),
      (size: const Size(390, 844), keyboard: 300.0, topPadding: 44.0),
      (size: const Size(320, 568), keyboard: 0.0, topPadding: 20.0),
    ]) {
      tester.view.physicalSize = scenario.size;
      tester.view.padding = FakeViewPadding(
        top: scenario.topPadding,
        bottom: 16,
      );
      tester.view.viewInsets = FakeViewPadding(bottom: scenario.keyboard);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('模型与思考程度'));
      await tester.pumpAndSettle();
      await tester.tap(toggleModelButton);
      await tester.pumpAndSettle();

      final listRect = tester.getRect(listCard);
      final reasoningRect = tester.getRect(reasoningCard);
      expect(listRect.left, closeTo(reasoningRect.left, 0.5));
      expect(listRect.right, closeTo(reasoningRect.right, 0.5));
      expect(listRect.width, closeTo(reasoningRect.width, 0.5));
      expect(listRect.bottom, lessThan(reasoningRect.top));
      expect(listRect.left, greaterThanOrEqualTo(0));
      expect(listRect.right, lessThanOrEqualTo(scenario.size.width));
      expect(listRect.top, greaterThanOrEqualTo(scenario.topPadding));
      expect(
        reasoningRect.bottom,
        lessThanOrEqualTo(scenario.size.height - scenario.keyboard),
      );
      expect(tester.takeException(), isNull);

      // 点击触发器收起弹层，为下一组视口尺寸做准备。
      await tester.tap(find.byTooltip('模型与思考程度'));
      await tester.pumpAndSettle();
      expect(reasoningCard, findsNothing);
    }
  });
}
