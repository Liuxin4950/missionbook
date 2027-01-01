import 'package:agent_core/agent_core.dart';
import 'package:dsh_client/dsh_client.dart' hide ReasoningEffort;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart' as shared;
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/assistant/development_session_features.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/chat/development_mode_view.dart';
import 'package:mission_book/presentation/assistant/chat/development_transcript.dart';
import 'package:mission_book/presentation/assistant/shared/assistant_display_widgets.dart';

class _ComposerController extends DevelopmentModeController {
  _ComposerController({List<String>? efforts})
    : _efforts = efforts ?? const ['low', 'max'],
      _effort = ReasoningEffort.values.byName((efforts ?? const ['low']).first);

  @override
  final selectableModelCatalog = shared.ProviderCatalog(
    providers: [shared.ProviderConfig(
      providerId: 'fixture', displayName: '测试服务', baseAddress: 'https://fixture.invalid',
      protocol: ModelProtocol.chatCompletions, credentialRef: 'MISSIONBOOK_PROVIDER_FIXTURE',
    )],
    models: [
      for (final name in ['甲模型', '乙模型'])
        shared.ProviderModel(profileId: name == '甲模型' ? 'a' : 'b', providerId: 'fixture', modelId: name),
    ],
    selection: const shared.ModelSelection(defaultProfileId: 'a'),
  );
  @override
  String selectedProfileId = 'a';
  @override
  Future<void> selectModel(String profileId) async {
    selectedProfileId = profileId;
    notifyListeners();
  }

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

class _DisconnectedController extends DevelopmentModeController {
  _DisconnectedController() : super(supported: true);
  @override
  bool get connected => false;
  @override
  bool get loading => false;
}

class _DisconnectedWindowsController extends DevelopmentModeController {
  _DisconnectedWindowsController({
    this.installedOverride = false,
    this.errorOverride,
    this.dshOverride = '',
    this.nodeOverride = '',
  }) : super(supported: true);

  final bool installedOverride;
  final String? errorOverride;
  final String dshOverride;
  final String nodeOverride;

  @override
  bool get connected => false;
  @override
  bool get loading => false;
  @override
  bool get isWindowsNative => true;
  @override
  DevelopmentRuntimeStatus get runtimeStatus => DevelopmentRuntimeStatus(
    installed: installedOverride,
    dshVersion: dshOverride,
    nodeVersion: nodeOverride,
  );
  @override
  String? get error => errorOverride;
}

void main() {
  testWidgets('320 宽开发输入区的模型弹层可拖动提交，忙时禁用入口', (tester) async {
    tester.view.physicalSize = const Size(320, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = _ComposerController();
    final input = TextEditingController(text: '测试');
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    var picks = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentComposer(
            controller: controller,
            input: input,
            focusNode: focus,
            onSend: () async {},
            onStop: () {},
            onOpenSettings: () => picks++,
          ),
        ),
      ),
    );

    // 权限与发送入口在同一输入区，目录选择不再占用工具槽。
    expect(find.byKey(const Key('development-pick-workspace')), findsNothing);
    expect(
      find.byKey(const Key('development-permission-menu')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('development-send')), findsOneWidget);

    // 打开模型与思考弹层，点模型名进入共享模型目录。
    final control = find.byTooltip('模型与思考程度');
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.text('窄屏开发模型'));
    await tester.pumpAndSettle();
    expect(picks, 0);
    expect(find.text('搜索模型'), findsOneWidget);
    await tester.ensureVisible(find.text('乙模型'));
    await tester.tap(find.text('乙模型'));
    await tester.pumpAndSettle();
    expect(controller.selectedProfileId, 'b');
    expect(picks, 0);

    // 取消不写入：打开弹层后点外部关闭，档位保持不变。
    await tester.tap(control);
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byType(BottomSheet));
    expect(sheet.top, greaterThan(0));
    await tester.tapAt(Offset(sheet.center.dx, sheet.top / 2));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(controller.selectedReasoningEffort, 'low');

    // 拖动滑杆到末端并松手，只提交一次并回显。
    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(controller.selectedReasoningEffort, 'max');
    expect(find.byType(Slider), findsOneWidget);
    await tester.tapAt(Offset(sheet.center.dx, sheet.top / 2));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(
      find.descendant(
        of: control,
        matching: find.textContaining(
          assistantReasoningLabel(ReasoningEffort.max),
        ),
      ),
      findsOneWidget,
    );

    // 忙碌时模型入口与发送都禁用。
    controller.sync();
    await tester.pump();
    final modelButton = find.descendant(
      of: control,
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(modelButton).onPressed, isNull);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('development-send')))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
  for (final size in const [Size(320, 390), Size(844, 390)]) {
    testWidgets('开发工作区和目录弹窗适配 ${size.width.toInt()}×${size.height.toInt()}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = DevelopmentModeController(supported: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () =>
                      showDevelopmentWorkspacePicker(context, controller),
                  child: const Text('打开工作区选择器'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开工作区选择器'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('浏览其他目录'));
      await tester.pumpAndSettle();
      expect(find.text('选择目录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('开发环境未连接时显示环境引导且不渲染发送入口', (tester) async {
    final controller = _DisconnectedController();
    addTearDown(controller.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentModeView(
            controller: controller,
            scrollController: scroll,
            onUsePrompt: (_) {},
            onOpenSettings: () {},
            onPickWorkspace: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('首次使用开发模式'), findsOneWidget);
    expect(find.byKey(const Key('development-send')), findsNothing);
    expect(find.byKey(const Key('development-input')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开发模型只提供一个档位时直接打开模型目录', (tester) async {
    final controller = _ComposerController(efforts: const ['max']);
    final input = TextEditingController(text: '测试');
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    var picks = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentComposer(
            controller: controller,
            input: input,
            focusNode: focus,
            onSend: () async {},
            onStop: () {},
            onOpenSettings: () => picks++,
          ),
        ),
      ),
    );
    final control = find.byTooltip('选择模型');
    expect(control, findsOneWidget);
    await tester.tap(control);
    await tester.pumpAndSettle();
    expect(picks, 0);
    expect(find.text('搜索模型'), findsOneWidget);
    await tester.ensureVisible(find.text('乙模型'));
    await tester.tap(find.text('乙模型'));
    await tester.pumpAndSettle();
    expect(controller.selectedProfileId, 'b');
    expect(picks, 0);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('Windows 原生开发环境未连接时显示 Node/npm 引导文案', (tester) async {
    final controller = _DisconnectedWindowsController();
    addTearDown(controller.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentModeView(
            controller: controller,
            scrollController: scroll,
            onUsePrompt: (_) {},
            onOpenSettings: () {},
            onPickWorkspace: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('首次使用开发模式'), findsOneWidget);
    expect(find.textContaining('@deepseek-ai/dsh'), findsOneWidget);
    expect(find.textContaining('/root'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 640), Size(1280, 800)]) {
    testWidgets(
      'Windows 已就绪与出错状态居中展示且无重复重试按钮 (${size.width.toInt()}×${size.height.toInt()})',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ready = _DisconnectedWindowsController(
          installedOverride: true,
          dshOverride: '0.2.2-rc.5',
          nodeOverride: '24.21.0',
        );
        addTearDown(ready.dispose);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: DevelopmentModeView(
                controller: ready,
                scrollController: scroll,
                onUsePrompt: (_) {},
                onOpenSettings: () {},
                onPickWorkspace: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('本机 DSH 环境已就绪'), findsOneWidget);
        expect(find.text('DSH 0.2.2-rc.5 · Node 24.21.0'), findsOneWidget);
        expect(find.text('启动并进入'), findsOneWidget);
        expect(find.text('选择项目目录'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final errored = _DisconnectedWindowsController(
          installedOverride: true,
          dshOverride: '0.2.2-rc.5',
          nodeOverride: '24.21.0',
          errorOverride: '启动失败示例',
        );
        addTearDown(errored.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: DevelopmentModeView(
                controller: errored,
                scrollController: scroll,
                onUsePrompt: (_) {},
                onOpenSettings: () {},
                onPickWorkspace: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('重试启动'), findsOneWidget);
        expect(find.text('启动并进入'), findsNothing);
        expect(find.text('重试'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('运行中输入区：空输入保留一键停止，有正文按插话/排队发送并清空草稿，中断模式始终停止', (tester) async {
    final controller = _RunningComposerController();
    final input = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    var stopCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentComposer(
            controller: controller,
            input: input,
            focusNode: focus,
            onSend: () async {},
            onStop: () => stopCount++,
            onOpenSettings: () {},
          ),
        ),
      ),
    );

    // 默认插话模式下空输入仍可直接一键停止。
    expect(find.byKey(const Key('development-send-mode-bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('development-send')));
    await tester.pump();
    expect(stopCount, 1);

    // 输入正文后以插话发送并清空输入框与草稿。
    await tester.enterText(find.byKey(const Key('development-input')), '先看测试');
    await tester.pump();
    await tester.tap(find.byKey(const Key('development-send')));
    await tester.pumpAndSettle();
    expect(controller.steered, ['先看测试']);
    expect(input.text, isEmpty);
    expect(controller.lastSavedDraft, '');

    // 切到排队模式发送。
    await tester.tap(find.byKey(const Key('development-send-mode-queue')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('development-input')), '下一轮重构');
    await tester.pump();
    await tester.tap(find.byKey(const Key('development-send')));
    await tester.pumpAndSettle();
    expect(controller.queued, ['下一轮重构']);
    expect(input.text, isEmpty);

    // 切到中断模式后即使有输入也触发停止而非发送。
    await tester.tap(find.byKey(const Key('development-send-mode-interrupt')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('development-input')), '草稿保留');
    await tester.pump();
    await tester.tap(find.byKey(const Key('development-send')));
    await tester.pump();
    expect(stopCount, 2);
    expect(input.text, '草稿保留');
  });

  testWidgets('占用提示可新建会话，不指向模型设置或重启进程', (tester) async {
    final controller = _ConflictController();
    final scroll = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: DevelopmentModeView(
        controller: controller, scrollController: scroll, onUsePrompt: (_) {},
        onOpenSettings: () => fail('错误跳转'), onPickWorkspace: () {},
      )),
    ));
    expect(find.textContaining('被占用'), findsOneWidget);
    expect(find.text('模型设置'), findsNothing);
    await tester.tap(find.byKey(const Key('development-conflict-new-session')));
    await tester.pumpAndSettle();
    expect(controller.created, 1);
  });

  testWidgets('开发视图展示提问卡、停靠条与重连提示条，且提问卡不被欢迎页遮挡', (tester) async {
    final controller = _InteractiveConversationController();
    final scroll = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentModeView(
            controller: controller,
            scrollController: scroll,
            onUsePrompt: (_) {},
            onOpenSettings: () {},
            onPickWorkspace: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('正在重连开发会话…'), findsOneWidget);
    expect(find.text('不会在重连中重复显示的错误'), findsNothing);
    expect(
      find.byKey(const Key('development-question-card-q1')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('development-todo-bar')), findsOneWidget);
    expect(find.byKey(const Key('development-queue-bar')), findsOneWidget);
  });

  testWidgets('开发输入区在窄屏与宽屏下支持 + 菜单、/ 指令、计划横幅、上下文环及附件气泡', (tester) async {
    for (final size in const [Size(320, 640), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final controller = _RichComposerController();
      final input = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(input.dispose);
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      DevelopmentUserBubble(
                        item: UserChatItem(
                          seq: 1,
                          time: DateTime(2026, 12, 13, 12),
                          text: '',
                          images: const [
                            ImageAttachment(
                              attachmentId: 'img-1',
                              mediaType: 'image/png',
                              name: 'screen.png',
                            ),
                          ],
                          files: const [
                            FileAttachment(
                              attachmentId: 'file-1',
                              name: 'spec.md',
                              bytes: 2048,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                DevelopmentComposer(
                  controller: controller,
                  input: input,
                  focusNode: focus,
                  onSend: () async {},
                  onStop: () {},
                  onOpenSettings: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('development-plan-banner')), findsOneWidget);
      expect(
        find.byKey(const Key('development-context-usage')),
        findsOneWidget,
      );
      expect(find.text('screen.png'), findsOneWidget);
      expect(find.text('spec.md · 2KB'), findsOneWidget);

      await tester.tap(find.byKey(const Key('development-plus-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('development-plus-panel')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('development-input')), '/pl');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('development-slash-palette')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('development-slash-item-plan')),
        findsOneWidget,
      );
    }
  });

  testWidgets('开发输入区经输入法发送后保持焦点，可以直接继续输入', (tester) async {
    final controller = _ComposerController();
    final input = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    final sent = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: DevelopmentComposer(
            controller: controller,
            input: input,
            focusNode: focus,
            onSend: () async {
              sent.add(input.text);
              input.clear();
            },
            onStop: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );

    final field = find.byKey(const Key('development-input'));
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, '继续开发');
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    expect(sent, ['继续开发']);
    expect(focus.hasFocus, isTrue, reason: '输入法发送后应保留输入框焦点，无需再次点击');
  });
}

class _RichComposerController extends _ComposerController {
  @override
  bool get planModeActive => true;

  @override
  DevelopmentSessionUsage get sessionUsage => const DevelopmentSessionUsage(
    uncachedInput: 1000,
    output: 300,
    projectedTokens: 16000,
    contextWindow: 64000,
    turns: 2,
  );

  @override
  List<DevelopmentSlashCommand> get slashCommands => const [
    DevelopmentSlashCommand(
      name: 'plan',
      label: '计划',
      description: '进入或退出计划模式',
      hint: '输入规划任务',
    ),
    DevelopmentSlashCommand(
      name: 'compact',
      label: '压缩',
      description: '压缩以上对话内容',
    ),
  ];
}

class _RunningComposerController extends _ComposerController {
  final List<String> steered = [];
  final List<String> queued = [];
  String? lastSavedDraft;

  @override
  bool get isRunning => true;

  @override
  bool get canChangeModel => false;

  @override
  void saveDraft(String text) {
    lastSavedDraft = text;
  }

  @override
  Future<void> send(
    String text, {
    List<DevelopmentPendingAttachment> attachments = const [],
    PromptMode? duringRun,
  }) async {
    if (duringRun == PromptMode.steer) {
      steered.add(text);
    } else {
      queued.add(text);
    }
  }
}

class _InteractiveConversationController extends _ComposerController {
  @override
  bool get sessionReconnecting => true;

  @override
  String? get error => '不会在重连中重复显示的错误';

  @override
  List<UserQuestionRequest> get pendingQuestions => const [
    UserQuestionRequest(
      eventId: 'q1',
      sessionId: 's1',
      questions: [
        UserQuestion(
          id: 'env',
          question: '确认继续？',
          options: [QuestionOption('是', null)],
        ),
      ],
    ),
  ];

  @override
  List<TodoItem> get todos => const [TodoItem('补齐单测', 'in_progress')];

  @override
  List<QueuedPrompt> get queuedPrompts => const [
    QueuedPrompt(
      Message(
        id: 'qp1',
        role: MessageRole.user,
        parts: [TextPart('排队消息')],
        source: MessageSource('user', {}),
      ),
      steering: false,
    ),
  ];
}

class _ConflictController extends _ComposerController {
  @override
  DevelopmentSessionIssue get sessionIssue => DevelopmentSessionIssue.writerHeld;
  int created = 0;
  @override
  Future<void> startNewSession() async {created++;}
}
