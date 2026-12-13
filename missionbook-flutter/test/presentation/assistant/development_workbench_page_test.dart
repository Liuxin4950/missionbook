import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_compatibility.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/assistant/development_workbench.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/workbench/development_workbench_page.dart';

class _FakeSettingsStore extends DevelopmentModeSettingsStore {
  @override
  Future<DevelopmentModeSettings> load() async =>
      const DevelopmentModeSettings();

  @override
  Future<void> save(DevelopmentModeSettings settings) async {}
}

class _FakeRuntime extends LocalDevelopmentRuntime {
  @override
  Stream<DevelopmentRuntimeProgress> get progress => const Stream.empty();

  @override
  Future<DevelopmentRuntimeStatus> status({
    DevelopmentBackend? backend,
  }) async => const DevelopmentRuntimeStatus(
    abi: 'x86_64',
    installed: true,
    runtimeVersion: 'test-runtime',
    dshVersion: '0.2.1',
  );

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async => 'http://127.0.0.1:1/?token=test';

  @override
  Future<void> stop() async {}

  @override
  Future<DevelopmentRootStatus> probeRoot({bool force = false}) async =>
      const DevelopmentRootStatus();
}

class _FakeCarrier extends DshCarrier {
  @override
  String get kind => 'fake';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) async => throw StateError('fake carrier cannot call $endpoint');

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async =>
      throw StateError('fake carrier cannot open a link');

  @override
  Future<void> close() async {}
}

class _FakeClient extends DshClient {
  _FakeClient() : super.withCarrier(_FakeCarrier());

  static const cwd = '/root/ws';

  @override
  bool supportsEndpoint(String endpoint) => true;

  @override
  Future<List<SessionSummary>> listSessions() async => const [];

  @override
  Stream<WorkspaceUpdate> watchWorkspaces() =>
      Stream.value(const WorkspaceBaseline([], [], []));

  @override
  Stream<SessionControlUpdate> watchSessionControl() => const Stream.empty();

  @override
  Future<
    ({
      List<({String value, String name, String? description})> options,
      List<({String value, String name, String? description})> defaultOptions,
      String defaultPreset,
    })
  >
  permissionPresets() async {
    const List<({String value, String name, String? description})> empty = [];
    return (options: empty, defaultOptions: empty, defaultPreset: '');
  }

  @override
  Future<({Workspace workspace, bool created})> createWorkspace(
    String path,
  ) async => (
    workspace: Workspace(
      workspaceId: 'w1',
      path: path,
      title: 'root',
      sessionIds: const [],
    ),
    created: true,
  );

  @override
  Future<SessionCreated> createSession({
    String? cwd,
    String? workspaceId,
    String? agentPreset,
    String? sessionId,
  }) async => const SessionCreated('s1', null);

  @override
  Stream<DshEvent> watch(
    String sessionId, {
    WatchOptions options = const WatchOptions(),
  }) => Stream<DshEvent>.value(
    SessionSnapshotEvent(
      sessionId: sessionId,
      header: SessionHeader(
        id: sessionId,
        version: 4,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
        isSeeded: false,
        cwd: cwd,
      ),
      cursor: -1,
      events: const [],
      hasMore: false,
      projections: SessionProjections.empty,
      assistantRevision: null,
    ),
  );

  @override
  Future<void> close() async {}
}

class _FakeWorkbenchLoader implements DevelopmentWorkbenchLoader {
  _FakeWorkbenchLoader({this.bundles = const [], this.skills = const []});

  final List<PluginBundle> bundles;
  final List<SkillInfo> skills;
  Object? loadError;
  Object? skillError;
  Completer<void>? loadGate;
  String document = '# SKILL.md\n\n这是技能正文。';
  final List<({String name, bool enabled})> bundleToggles = [];

  @override
  Future<DevelopmentWorkbenchSnapshot> load({
    required String sessionId,
    required String workspacePath,
    required DevelopmentFeatureSupport features,
  }) async {
    final gate = loadGate;
    if (gate != null) await gate.future;
    final error = loadError;
    if (error != null) throw error;
    return DevelopmentWorkbenchSnapshot(
      sessionId: sessionId,
      bundles: [...bundles],
      plugins: const [],
      skillError: skillError,
      skills: [
        for (final skill in skills)
          DevelopmentSkillRecord(
            info: skill,
            source: skillSourceOf(skill.path, workspacePath),
          ),
      ],
      features: features,
    );
  }

  @override
  Future<PluginOperationResult> setBundleEnabled(String name, bool enabled) {
    bundleToggles.add((name: name, enabled: enabled));
    return Future.value(
      const PluginOperationResult(
        changed: true,
        application: PluginApplication.applied,
      ),
    );
  }

  @override
  Future<PluginOperationResult> setPluginEnabled(
    String entryId,
    bool enabled,
  ) => Future.value(
    const PluginOperationResult(
      changed: true,
      application: PluginApplication.applied,
    ),
  );

  @override
  Future<String> readSkillDocument(String sessionId, String path) async =>
      document;
}

Future<DevelopmentModeController> _connectedController(
  _FakeWorkbenchLoader loader,
) async {
  final controller = DevelopmentModeController(
    runtime: _FakeRuntime(),
    settingsStore: _FakeSettingsStore(),
    connectClient: (_) async => _FakeClient(),
    workbenchLoaderFactory: (_) => loader,
    supported: true,
  );
  await controller.initialize();
  await controller.activate();
  return controller;
}

Widget _app(DevelopmentWorkbenchPage page, {double textScale = 1}) =>
    MaterialApp(
      theme: AppTheme.light,
      home: page,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    );

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

List<SkillInfo> _skills() => const [
  SkillInfo(
    name: 'project-a',
    description: '项目里的发布检查',
    path: '/root/ws/.dsh/skills/project-a/SKILL.md',
  ),
  SkillInfo(
    name: 'user-b',
    description: '用户级整理技能',
    path: '/root/.dsh/skills/user-b/SKILL.md',
  ),
  SkillInfo(
    name: 'builtin-c',
    description: 'DSH 内置技能',
    path: '/opt/dsh/skills/builtin-c/SKILL.md',
    modelInvocable: false,
  ),
];

void main() {
  testWidgets('未连接时显示连接引导，不显示假开关', (tester) async {
    _setSize(tester, const Size(390, 844));
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime(),
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('开发环境尚未连接'), findsOneWidget);
    expect(find.text('返回聊天并连接'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('插件'), findsNothing);
  });

  testWidgets('加载中显示进度，完成后显示插件分组', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(
      bundles: const [
        PluginBundle(
          name: '@deepseek-ai/demo-bundle',
          version: '1.2.0',
          enabled: true,
          meta: PluginDisplayMeta(
            title: LocalizedText({'zh': '演示插件', 'en': 'Demo'}),
            description: LocalizedText({'zh': '演示说明'}),
          ),
        ),
        PluginBundle(name: 'third-party', version: '0.1.0'),
      ],
    )..loadGate = Completer<void>();
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    loader.loadGate!.complete();
    await tester.pumpAndSettle();

    expect(find.text('演示插件'), findsOneWidget);
    expect(find.text('DSH 官方'), findsOneWidget);
    expect(find.text('第三方'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('workbench-bundle-toggle-@deepseek-ai/demo-bundle'),
      ),
      findsOneWidget,
    );
    // 取消控制器内的会话刷新计时器，避免测试结束仍残留 pending timer。
    controller.dispose();
  });

  testWidgets('加载失败显示原因并可重试', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(
      bundles: const [PluginBundle(name: 'demo-bundle')],
    )..loadError = StateError('工作台读取失败');
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('无法读取插件'), findsOneWidget);
    expect(find.byKey(const Key('workbench-retry')), findsOneWidget);

    loader.loadError = null;
    await tester.tap(find.byKey(const Key('workbench-retry')));
    await tester.pumpAndSettle();

    expect(find.text('无法读取插件'), findsNothing);
    expect(
      find.byKey(const ValueKey('workbench-bundle-toggle-demo-bundle')),
      findsOneWidget,
    );
    controller.dispose();
  });

  testWidgets('技能列表出错时显示宿主原因，插件仍可操作，刷新后恢复', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader =
        _FakeWorkbenchLoader(bundles: const [PluginBundle(name: 'demo')])
          ..skillError = const DshRemoteException(
            'METHOD_NOT_ALLOWED',
            'token=secret',
          );
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('workbench-bundle-toggle-demo')),
    );
    await tester.pumpAndSettle();
    expect(loader.bundleToggles.single.name, 'demo');
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();
    expect(find.textContaining('METHOD_NOT_ALLOWED'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('当前会话没有可用技能。'), findsNothing);
    loader.skillError = null;
    await tester.tap(find.byTooltip('刷新').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('当前会话没有可用技能。'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('插件开关调用控制器并刷新快照', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(
      bundles: const [
        PluginBundle(
          name: 'demo-bundle',
          enabled: false,
          meta: PluginDisplayMeta(title: LocalizedText({'zh': '演示插件'})),
        ),
      ],
    );
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('workbench-bundle-toggle-demo-bundle')),
    );
    await tester.pumpAndSettle();

    expect(loader.bundleToggles.single.name, 'demo-bundle');
    expect(loader.bundleToggles.single.enabled, isTrue);
    expect(controller.workbenchError, isNull);
    controller.dispose();
  });

  testWidgets('只读或出错的插件禁用开关并显示原因', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(
      bundles: const [
        PluginBundle(
          name: 'locked-bundle',
          enabled: true,
          readOnlyReason: 'management-required',
          meta: PluginDisplayMeta(title: LocalizedText({'zh': '只读插件'})),
        ),
        PluginBundle(
          name: 'broken-bundle',
          error: PluginManagerError('operation-error'),
          meta: PluginDisplayMeta(title: LocalizedText({'zh': '出错插件'})),
        ),
      ],
    );
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('只读：management-required'), findsOneWidget);
    expect(find.textContaining('错误：operation-error'), findsOneWidget);
    final lockedSwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('workbench-bundle-toggle-locked-bundle')),
    );
    expect(lockedSwitch.onChanged, isNull);
    final brokenSwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('workbench-bundle-toggle-broken-bundle')),
    );
    expect(brokenSwitch.onChanged, isNotNull);
    controller.dispose();
  });

  testWidgets('技能按来源分组、可搜索并预览 SKILL.md', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(skills: _skills());
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();

    expect(find.text('项目技能'), findsOneWidget);
    expect(find.text('用户技能'), findsOneWidget);
    expect(find.text('内置技能'), findsOneWidget);
    expect(find.text('/project-a'), findsOneWidget);
    expect(find.text('仅手动调用'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('workbench-skill-search')),
      'user-b',
    );
    await tester.pumpAndSettle();
    expect(find.text('/project-a'), findsNothing);
    expect(find.text('/user-b'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('workbench-skill-search')), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('/project-a'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('workbench-skill-detail')), findsOneWidget);
    expect(find.textContaining('这是技能正文'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('使用技能与新建项目技能通过回调填回输入框', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(skills: _skills());
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);
    String? used;
    String? created;

    await tester.pumpWidget(
      _app(
        DevelopmentWorkbenchPage(
          controller: controller,
          onUseSkill: (text) => used = text,
          onCreateSkill: (text) => created = text,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('/project-a'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workbench-use-skill')));
    await tester.pumpAndSettle();

    expect(used, '/project-a ');

    await tester.tap(find.byKey(const Key('workbench-create-skill')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workbench-create-skill-name')),
      '新技能',
    );
    await tester.tap(find.byKey(const Key('workbench-create-skill-confirm')));
    await tester.pumpAndSettle();

    expect(created, contains('.dsh/skills/新技能/SKILL.md'));
    controller.dispose();
  });

  for (final width in [390.0, 1440.0]) {
    testWidgets('$width 宽度使用手动技能后返回开发输入框', (tester) async {
      _setSize(tester, Size(width, 900));
      final controller = await _connectedController(
        _FakeWorkbenchLoader(skills: _skills()),
      );
      addTearDown(controller.dispose);
      controller.saveDraft('检查本次变更');
      final input = TextEditingController(text: controller.draft);
      addTearDown(input.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextField(controller: input),
                  TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DevelopmentWorkbenchPage(
                          controller: controller,
                          onUseSkill: (value) => input.text = value,
                        ),
                      ),
                    ),
                    child: const Text('工作台'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('工作台'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('技能'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('/builtin-c'));
      await tester.tap(find.text('/builtin-c'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用技能'));
      await tester.pumpAndSettle();
      expect(find.byType(DevelopmentWorkbenchPage), findsNothing);
      expect(find.text('/builtin-c 检查本次变更'), findsOneWidget);
      controller.dispose();
    });
  }

  testWidgets('弹层打开时替换技能列表，同名技能需要重新选择', (tester) async {
    _setSize(tester, const Size(390, 844));
    final controller = await _connectedController(
      _FakeWorkbenchLoader(skills: _skills()),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/project-a'));
    await tester.pumpAndSettle();
    expect(find.text('复制技能调用'), findsOneWidget);
    await controller.loadWorkbench();
    await tester.pumpAndSettle();
    expect(find.textContaining('这是技能正文'), findsNothing);
    expect(find.byKey(const Key('workbench-use-skill')), findsNothing);
    expect(find.textContaining('重新选择'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('宽屏左侧列表加右侧详情，窄屏使用弹层', (tester) async {
    _setSize(tester, const Size(1440, 900));
    final loader = _FakeWorkbenchLoader(skills: _skills());
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/project-a'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('workbench-skills-split')), findsOneWidget);
    expect(find.byKey(const Key('workbench-skill-detail')), findsOneWidget);
    expect(find.textContaining('这是技能正文'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('窄屏技能详情使用底部弹层', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(skills: _skills());
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/project-a'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('workbench-skills-split')), findsNothing);
    expect(find.byKey(const Key('workbench-skill-detail')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('2.0 字号下两个页签都不溢出', (tester) async {
    _setSize(tester, const Size(390, 844));
    final loader = _FakeWorkbenchLoader(
      bundles: const [
        PluginBundle(
          name: 'demo-bundle',
          version: '1.2.0',
          meta: PluginDisplayMeta(
            title: LocalizedText({'zh': '演示插件'}),
            description: LocalizedText({'zh': '比较长的插件说明，用来验证大字号换行。'}),
          ),
        ),
      ],
      skills: _skills(),
    );
    final controller = await _connectedController(loader);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(DevelopmentWorkbenchPage(controller: controller), textScale: 2),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('技能'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('项目技能'), findsOneWidget);
    controller.dispose();
  });
}
