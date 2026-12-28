import 'dart:async';

import 'package:agent_core/agent_core.dart' as agent;
import 'package:dsh_client/dsh_client.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    as shared;
import 'package:mission_book/application/assistant/development_model_sync.dart';
import 'package:mission_book/application/assistant/development_session_features.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mission_book/application/assistant/development_compatibility.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/assistant/development_workbench.dart';
import 'package:mission_book/presentation/assistant/settings/development_mode_settings_page.dart';
import 'package:mission_book/presentation/widgets/app_settings_widgets.dart';

import '../../support/fake_dsh_carrier.dart';

class _FakeSettingsStore extends DevelopmentModeSettingsStore {
  DevelopmentModeSettings value = const DevelopmentModeSettings();
  int saves = 0;
  bool failSave = false;
  Completer<void>? saveGate;

  @override
  Future<DevelopmentModeSettings> load() async => value;

  @override
  Future<void> save(DevelopmentModeSettings settings) async {
    saves++;
    if (saveGate case final gate?) await gate.future;
    if (failSave) throw StateError('fixture storage failed');
    value = settings;
  }
}

class _FakeRuntime extends LocalDevelopmentRuntime {
  DevelopmentRuntimeStatus statusValue = const DevelopmentRuntimeStatus(
    abi: 'x86_64',
  );
  DevelopmentRootStatus rootStatusValue = const DevelopmentRootStatus(
    checked: true,
    available: false,
    reasonCode: 'root_unavailable',
  );
  DevelopmentBackend? statusFailureBackend;
  DevelopmentBackend? lastStatusBackend;
  DevelopmentBackend? lastStartBackend;
  int installCalls = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int probeCalls = 0;
  final List<bool> probeForces = [];
  bool failStop = false;
  Completer<void>? installGate;
  Completer<String>? startGate;
  Completer<void>? probeGate;

  @override
  Stream<DevelopmentRuntimeProgress> get progress => const Stream.empty();

  @override
  Future<DevelopmentRuntimeStatus> status({DevelopmentBackend? backend}) async {
    lastStatusBackend = backend;
    if (backend != null && backend == statusFailureBackend) {
      throw StateError('backend status failed');
    }
    return statusValue;
  }

  @override
  Future<DevelopmentRootStatus> probeRoot({bool force = false}) async {
    probeCalls++;
    probeForces.add(force);
    final gate = probeGate;
    if (gate != null) await gate.future;
    return rootStatusValue;
  }

  @override
  Future<DevelopmentRuntimeStatus> install() async {
    installCalls++;
    final gate = installGate;
    if (gate != null) await gate.future;
    statusValue = const DevelopmentRuntimeStatus(
      abi: 'x86_64',
      installed: true,
      runtimeVersion: 'test-runtime',
    );
    return statusValue;
  }

  @override
  Future<void> cancelInstall() async {
    cancelCalls++;
    final gate = installGate;
    if (gate != null && !gate.isCompleted) {
      gate.completeError(PlatformException(code: 'runtime_install_cancelled'));
    }
  }

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) {
    startCalls++;
    lastStartBackend = backend;
    return startGate?.future ?? Future.value('http://127.0.0.1:1/?token=test');
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (failStop) throw StateError('fixture stop failed');
    statusValue = const DevelopmentRuntimeStatus(abi: 'x86_64');
  }

  @override
  Future<DevelopmentRuntimeUpdate> checkUpdate() async =>
      const DevelopmentRuntimeUpdate(
        abi: 'x86_64',
        installedVersion: 'old',
        remoteVersion: 'new',
        bytes: 10,
        updateAvailable: true,
      );
}

/// 只满足 DshClient 构造、不访问网络的 carrier。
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

/// 保留给两类与传输协议无关的用例：
/// 1) 控制器能力代际/迟到响应（`_TestController.reader` 注入）；
/// 2) 共享模型选择的逐会话快照状态机（需要随时改写每个会话的 projections）。
/// 工作台、会话订阅等协议相关路径已改走 [FakeDshCarrier]。
class _FakeClient extends DshClient {
  _FakeClient({Set<String>? deniedEndpoints, DshCarrier? carrier})
    : _deniedEndpoints = deniedEndpoints ?? const {},
      super.withCarrier(carrier ?? _FakeCarrier());

  final snapshots = <String, ModelSelection>{};
  final sessionSummaries = <SessionSummary>[];

  final Set<String> _deniedEndpoints;
  static const cwd = '/root';

  @override
  bool supportsEndpoint(String endpoint) =>
      !_deniedEndpoints.contains(endpoint);

  @override
  Future<List<SessionSummary>> listSessions() async => sessionSummaries;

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
      projections: SessionProjections(-1, {
        if (snapshots[sessionId] case final saved?)
          'modelSelection': {'next': saved.toJson()},
      }),
      assistantRevision: null,
    ),
  );

  @override
  Future<void> close() async {}
}

/// 订阅永不发快照的客户端：用于验证会话恢复超时后模型门闩会被解除。
class _SilentClient extends _ConflictClient {
  _SilentClient({super.carrier});

  @override
  Stream<DshEvent> watch(
    String sessionId, {
    WatchOptions options = const WatchOptions(),
  }) => const Stream<DshEvent>.empty();
}

class _ConflictClient extends _FakeClient {
  _ConflictClient({super.carrier});
  DshRemoteException? failure;
  final List<String> prompts = [];

  @override
  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    prompts.add(text);
    if (failure case final error?) throw error;
    return 'request-${prompts.length}';
  }
}

class _ModelCarrier extends _FakeCarrier {
  _ModelCarrier(this.config);
  final shared.ProviderCatalog config;
  final selections = <Map<String, Object?>>[];
  bool failSelection = false;
  DshRemoteException? selectionError;
  Completer<void>? selectionGate;

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) async {
    switch (endpoint) {
      case 'settings/describe':
        final profile = buildDevelopmentProviderProfile(
          config.providers.single,
          config.models,
        );
        return RpcOk({
          'namespaces': [
            {
              'ns': 'llm-pi-ai',
              'revision': 1,
              'value': {
                'providers': {profile.route: profile.toJson()},
              },
            },
          ],
        });
      case 'credentials/set':
        expect(args, {
          'ref': 'MB_FIXTURE_API_KEY',
          'value': 'fictional-local-fixture',
        });
        return const RpcOk(null);
      case 'models/catalog':
      case 'session/modelCatalog':
        return RpcOk({
          'groups': [
            {
              'id': 'mb-fixture',
              'models': [
                for (final model in config.models)
                  {
                    'id': model.modelId,
                    'reasoning': {
                      'efforts': [
                        for (final id in ['low', 'max']) {'id': id},
                      ],
                    },
                  },
              ],
            },
          ],
        });
      case 'session/selectModel':
        final request = args['request']! as Map<String, Object?>;
        selections.add(request);
        await selectionGate?.future;
        if (selectionError case final error?) throw error;
        if (failSelection) throw StateError('fixture RPC failed');
        return RpcOk({'selected': request});
      default:
        return super.call(endpoint, args, timeout: timeout);
    }
  }
}

shared.ProviderCatalog _sharedConfig() => shared.ProviderCatalog(
  providers: [
    shared.ProviderConfig(
      providerId: 'fixture',
      displayName: 'Fixture',
      baseAddress: 'https://model.invalid/v1',
      protocol: agent.ModelProtocol.chatCompletions,
      credentialRef: 'MISSIONBOOK_PROVIDER_FIXTURE',
    ),
  ],
  models: [
    shared.ProviderModel(
      profileId: 'plain',
      providerId: 'fixture',
      modelId: 'plain-api',
      reasoningEfforts: const {},
    ),
    shared.ProviderModel(
      profileId: 'shared',
      providerId: 'fixture',
      modelId: 'shared-api',
      reasoningEffort: agent.ReasoningEffort.low,
      reasoningEfforts: const {
        agent.ReasoningEffort.low: 'low',
        agent.ReasoningEffort.high: 'high',
        agent.ReasoningEffort.max: 'xhigh',
      },
    ),
  ],
  selection: const shared.ModelSelection(defaultProfileId: 'shared'),
);

typedef _CapabilityRead = ({
  RuntimeCapabilities? runtimeCapabilities,
  DshGoBridgeCapabilities? bridgeCapabilities,
});

class _TestController extends DevelopmentModeController {
  _TestController({
    required super.runtime,
    required super.settingsStore,
    super.connectClient,
    required super.supported,
    this.reader,
  });

  Future<_CapabilityRead> Function(DshClient client)? reader;

  @override
  Future<_CapabilityRead> readConnectionCapabilities(DshClient client) {
    final current = reader;
    return current == null
        ? super.readConnectionCapabilities(client)
        : current(client);
  }
}

Future<void> _flushMicrotasks() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _until(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('$description not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// 可注入会话事件流与权限控制流的客户端：验证权限预设跟随 DSH 实时状态。
class _LivePermissionClient extends _FakeClient {
  // ignore: close_sinks
  final events = StreamController<DshEvent>.broadcast();
  // ignore: close_sinks
  final controls = StreamController<SessionControlUpdate>.broadcast();
  final permissionCalls = <String>[];
  bool permissionSucceeds = true;

  @override
  Stream<DshEvent> watch(
    String sessionId, {
    WatchOptions options = const WatchOptions(),
  }) async* {
    yield SessionSnapshotEvent(
      sessionId: sessionId,
      header: SessionHeader(
        id: sessionId,
        version: 4,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
        isSeeded: false,
        cwd: _FakeClient.cwd,
      ),
      cursor: 0,
      events: const [],
      hasMore: false,
      projections: const SessionProjections(0, {
        'permissions': {'currentValue': 'workspace-write'},
      }),
      assistantRevision: null,
    );
    yield* events.stream;
  }

  @override
  Stream<SessionControlUpdate> watchSessionControl() => controls.stream;

  @override
  Future<void> setPermissionPreset(String sessionId, String preset) async {
    permissionCalls.add('$sessionId:$preset');
    if (!permissionSucceeds) {
      throw const DshRemoteException(
        'gateway/bad-request',
        'sandbox preset rejected',
      );
    }
  }
}

/// 工作台加载器替身：记录调用并允许注入错误、延迟和操作结果。
class _FakeWorkbenchLoader implements DevelopmentWorkbenchLoader {
  _FakeWorkbenchLoader({
    this.bundles = const [],
    this.plugins = const [],
    this.skills = const [],
  });

  final List<PluginBundle> bundles;
  final List<PluginEntry> plugins;
  final List<SkillInfo> skills;
  Object? loadError;
  Object? operationError;
  Object? documentError;
  Completer<String>? documentGate;
  PluginOperationResult result = const PluginOperationResult(
    changed: true,
    application: PluginApplication.applied,
  );
  Completer<void>? loadGate;
  int loadCalls = 0;
  String? lastSessionId;
  String document = '# SKILL.md\n\n这是技能正文。';
  final List<({String name, bool enabled})> bundleToggles = [];
  final List<({String entryId, bool enabled})> pluginToggles = [];

  @override
  Future<DevelopmentWorkbenchSnapshot> load({
    required String sessionId,
    required String workspacePath,
    required DevelopmentFeatureSupport features,
  }) async {
    loadCalls++;
    lastSessionId = sessionId;
    final gate = loadGate;
    if (gate != null) await gate.future;
    final error = loadError;
    if (error != null) throw error;
    return DevelopmentWorkbenchSnapshot(
      sessionId: sessionId,
      bundles: [...bundles],
      plugins: [...plugins],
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
    final error = operationError;
    if (error != null) return Future.error(error);
    return Future.value(result);
  }

  @override
  Future<PluginOperationResult> setPluginEnabled(String entryId, bool enabled) {
    pluginToggles.add((entryId: entryId, enabled: enabled));
    final error = operationError;
    if (error != null) return Future.error(error);
    return Future.value(result);
  }

  @override
  Future<String> readSkillDocument(String sessionId, String path) async {
    final error = documentError;
    if (error != null) throw error;
    final gate = documentGate;
    if (gate != null) return gate.future;
    return document;
  }
}

Future<DevelopmentModeController> _connectedWorkbenchController(
  _FakeWorkbenchLoader loader, {
  Set<String> deniedEndpoints = const {},
  String cwd = '/root',
}) async {
  final runtime = _FakeRuntime()
    ..statusValue = const DevelopmentRuntimeStatus(
      abi: 'x86_64',
      installed: true,
      dshVersion: '0.2.1',
    );
  // 走真实 DshClient + RPC + Mux，只把传输层换成内存 carrier；这样端点
  // 拒斥会让 allowsEndpoint 真正关闭能力，协议字段改名也会让用例失败。
  final host = FakeDshCarrier()
    ..defaultWorkspacePath = cwd
    ..addSession('s1', cwd: cwd);
  for (final endpoint in deniedEndpoints) {
    host.refuse(endpoint);
  }
  final controller = DevelopmentModeController(
    runtime: runtime,
    settingsStore: _FakeSettingsStore(),
    connectClient: (_) async => DshClient.withCarrier(host),
    workbenchLoaderFactory: (_) => loader,
    supported: true,
  );
  await controller.initialize();
  await controller.activate();
  await _flushMicrotasks();
  return controller;
}

void main() {
  test('安全存储读旧偏好，新模型空档位和旧档位不会跨重启拼接', () async {
    FlutterSecureStorage.setMockInitialValues({
      'assistant_development_model_profile': 'legacy',
      'assistant_development_reasoning_effort': 'high',
    });
    final store = DevelopmentModeSettingsStore();
    final old = await store.load();
    expect(old.modelProfileId, 'legacy');
    expect(old.reasoningEffort, 'high');
    await store.save(old.withModel('plain', null));
    final restored = await DevelopmentModeSettingsStore().load();
    expect(restored.modelProfileId, 'plain');
    expect(restored.reasoningEffort, isNull);
  });

  test('共享默认、开发偏好与恢复会话分别选择，校验实际 DSH 请求', () async {
    final config = _sharedConfig();
    final settings = _FakeSettingsStore();
    final carrier = _ModelCarrier(config);
    final client = _FakeClient(carrier: carrier);
    Future<DevelopmentModeController> launch() async {
      final controller = DevelopmentModeController(
        runtime: _FakeRuntime()
          ..statusValue = const DevelopmentRuntimeStatus(installed: true),
        settingsStore: settings,
        connectClient: (_) async => client,
        resolveCredential: (_) async => 'fictional-local-fixture',
        supported: true,
      );
      await controller.activate(config: config);
      return controller;
    }

    final controller = await launch();
    addTearDown(controller.dispose);
    void check(String session, String model, String? effort) {
      expect(carrier.selections.last, {
        'sessionId': session,
        'provider': 'mb-fixture',
        'model': model,
        'reasoningEffort': ?effort,
      });
    }

    check('s1', 'shared-api', 'low');
    expect(controller.offeredReasoningEfforts, ['low', 'max']);
    await expectLater(
      controller.selectReasoningEffort('high'),
      throwsStateError,
    );
    expect(carrier.selections, hasLength(1));
    await controller.selectReasoningEffort('max');
    check('s1', 'shared-api', 'max');
    expect(controller.selectedReasoningEffort, 'max');
    expect(config.models.last.reasoningEffort, agent.ReasoningEffort.low);
    await controller.selectModel('plain');
    check('s1', 'plain-api', null);
    expect(controller.offeredReasoningEfforts, isEmpty);
    expect(settings.value.modelProfileId, 'plain');
    expect(settings.value.reasoningEffort, isNull);
    expect(config.selection.defaultProfileId, 'shared');
    client.snapshots['old'] = client.snapshots['s1'] = const ModelSelection(
      provider: 'mb-fixture',
      model: 'shared-api',
      reasoningEffort: 'max',
    );
    final writesBeforeOpen = carrier.selections.length;
    await controller.openSession('old');
    expect(carrier.selections, hasLength(writesBeforeOpen));
    expect(controller.selectedProfileId, 'shared');
    expect(controller.selectedReasoningEffort, 'max');
    expect(settings.value.modelProfileId, 'plain');
    await controller.startNewSession();
    check('s1', 'plain-api', null);
    controller.dispose();
    final restarted = await launch();
    addTearDown(restarted.dispose);
    check('s1', 'plain-api', null);
    expect(restarted.selectedProfileId, 'plain');

    carrier.failSelection = true;
    await expectLater(restarted.selectModel('shared'), throwsStateError);
    expect(restarted.selectedProfileId, 'plain');
    expect(settings.value.modelProfileId, 'plain');
    carrier.failSelection = false;
    final rpc = carrier.selectionGate = Completer<void>();
    final save = settings.saveGate = Completer<void>();
    settings.failSave = true;
    final pending = restarted.selectModel('shared');
    await _flushMicrotasks();
    expect(restarted.canChangeModel, isFalse);
    await expectLater(restarted.selectModel('plain'), throwsStateError);
    await expectLater(restarted.send('test'), throwsStateError);
    rpc.complete();
    await _flushMicrotasks();
    expect(restarted.canChangeModel, isFalse);
    final failure = expectLater(pending, throwsStateError);
    save.complete();
    await failure;
    expect(restarted.selectedProfileId, 'shared');
    expect(settings.value.modelProfileId, 'plain');
    expect(restarted.canChangeModel, isTrue);
    settings.failSave = false;
    await restarted.selectReasoningEffort('max');
    expect(settings.value.reasoningEffort, 'max');
    restarted.dispose();
    final next = await launch();
    addTearDown(next.dispose);
    check('s1', 'shared-api', 'max');
    expect(next.selectedReasoningEffort, 'max');
    next.dispose();
    client.snapshots['old'] = const ModelSelection(
      provider: 'mb-fixture',
      model: 'shared-api',
      reasoningEffort: 'low',
    );
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 'old',
        updatedAt: DateTime.utc(2020),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    final writesBeforeRestore = carrier.selections.length;
    final restored = await launch();
    addTearDown(restored.dispose);
    expect(carrier.selections, hasLength(writesBeforeRestore));
    expect(restored.selectedProfileId, 'shared');
    expect(restored.selectedReasoningEffort, 'low');
    client.snapshots['host-default'] = const ModelSelection(
      provider: 'mb-fixture',
      model: 'shared-api',
    );
    await restored.openSession('host-default');
    expect(carrier.selections, hasLength(writesBeforeRestore));
    expect(restored.selectedProfileId, 'shared');
    expect(restored.selectedReasoningEffort, isNull);
    await restored.startNewSession();
    check('s1', 'shared-api', 'max');
    final lateRpc = carrier.selectionGate = Completer<void>();
    final stale = expectLater(restored.selectModel('plain'), throwsStateError);
    await _flushMicrotasks();
    await restored.disconnect(stopRuntime: false);
    lateRpc.complete();
    await stale;
    expect(settings.value.modelProfileId, 'shared');
    expect(settings.value.reasoningEffort, 'max');
    expect(restored.selectedProfileId, 'shared');
  });
  test('恢复历史不抢写入权，模型一致时跳过写入，冲突后保留草稿且不自动发消息', () async {
    final config = _sharedConfig();
    final carrier = _ModelCarrier(config);
    final client = _ConflictClient(carrier: carrier);
    client.sessionSummaries.add(SessionSummary(
      sessionId: 'history', updatedAt: DateTime.utc(2026), running: false, blank: false, agentAvailable: true,
    ));
    client.snapshots['history'] = const ModelSelection(
      provider: 'mb-fixture', model: 'shared-api', reasoningEffort: 'low',
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()..statusValue = const DevelopmentRuntimeStatus(installed: true),
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => client,
      resolveCredential: (_) async => 'fictional-local-fixture',
      supported: true,
    );
    addTearDown(controller.dispose);
    await controller.activate(config: config);
    expect(controller.currentSessionId, 'history');
    await controller.openSession('history', resubscribe: true);
    expect(carrier.selections, isEmpty);
    controller.saveDraft('草稿');
    const conflict = DshRemoteException('session/writer-held',
        'session "secret" is already owned by an active write handle');
    carrier.selectionError = conflict;
    await expectLater(controller.selectModel('plain'), throwsStateError);
    expect(controller.sessionIssue, DevelopmentSessionIssue.writerHeld);
    expect(controller.modelWarning, isNull);
    expect(controller.selectedProfileId, 'shared');
    expect(controller.describeError(conflict), isNot(contains('secret')));
    expect(controller.describeError(const DshRemoteException('session/agent-busy', 'busy')), contains('正在执行'));
    expect(controller.draft, '草稿');
    expect(client.prompts, isEmpty);
    client.failure = conflict;
    await expectLater(controller.send('草稿'), throwsA(isA<DshRemoteException>()));
    expect(controller.sessionIssue, DevelopmentSessionIssue.writerHeld);
    expect(carrier.selections, hasLength(1));
    await _flushMicrotasks();
    expect(client.prompts, ['草稿']);
    client.failure = null;
    await controller.send('重新提交');
    expect(controller.sessionIssue, isNull);
    expect(client.prompts, ['草稿', '重新提交']);
    await controller.openSession('other');
    expect(controller.sessionIssue, isNull);
    expect(controller.draft, isEmpty);
    await controller.openSession('history');
    expect(controller.draft, '草稿');
  });

  test('首次权限优先 DSH 默认值，绝不自动选择完全访问', () {
    expect(
      chooseInitialPermissionPreset(
        dshDefault: 'workspace-write',
        values: ['workspace-write', 'danger-full-access'],
      ),
      'workspace-write',
    );
    expect(
      chooseInitialPermissionPreset(
        dshDefault: 'danger-full-access',
        values: ['danger-full-access', 'workspace-write'],
      ),
      'workspace-write',
    );
    expect(
      chooseInitialPermissionPreset(
        dshDefault: 'danger-full-access',
        values: ['danger-full-access', 'read-only'],
      ),
      'read-only',
    );
    expect(
      chooseInitialPermissionPreset(
        dshDefault: 'danger-full-access',
        values: ['danger-full-access'],
      ),
      '',
    );
    expect(
      chooseInitialPermissionPreset(
        dshDefault: '',
        values: ['danger-full-access', 'auto'],
      ),
      'auto',
    );
  });

  test('安装完成但未连接时只更新环境状态，不启动 DSH', () async {
    final runtime = _FakeRuntime();
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();
    expect(controller.runtimeStatus.installed, isFalse);

    await controller.install(connect: false);

    expect(runtime.installCalls, 1);
    expect(runtime.startCalls, 0);
    expect(controller.runtimeStatus.installed, isTrue);
    expect(controller.connected, isFalse);
    expect(controller.error, isNull);
  });

  test('安装完成后 connect 参数会真正启动环境', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    await controller.install(connect: true);

    expect(runtime.installCalls, 1);
    expect(runtime.startCalls, 1);
    expect(controller.runtimeStatus.installed, isTrue);
    expect(controller.installing, isFalse);
  });

  test('取消安装会调用原生取消并显示可恢复错误', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    runtime.installGate = Completer<void>();

    final operation = controller.install(connect: false);
    await Future<void>.delayed(Duration.zero);
    expect(controller.installing, isTrue);

    await controller.cancelInstall();
    expect(runtime.cancelCalls, 1);
    await operation;

    expect(controller.installing, isFalse);
    expect(controller.cancelling, isFalse);
    expect(controller.error, contains('取消'));
  });

  testWidgets('关闭开发设置页不会停止聊天页共享的运行时', (tester) async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: DevelopmentModeSettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(runtime.stopCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    expect(runtime.stopCalls, 0);
    // 控制器仍然可用：设置页只消费状态，不拥有运行时。
    await controller.refreshStatus();
    expect(controller.runtimeStatus.installed, isTrue);
  });

  test('显式选择的权限会持久化，未激活时恢复前台不自动启动', () async {
    final runtime = _FakeRuntime();
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();

    await controller.setPermissionPreset('danger-full-access');
    expect(settings.value.permissionPreset, 'danger-full-access');
    expect(settings.saves, 1);

    controller.setForeground(false);
    controller.setForeground(true);
    await Future<void>.delayed(Duration.zero);
    expect(runtime.startCalls, 0);
  });

  test('权限预设跟随 DSH 实时事件与控制投影，不再停留在旧快照', () async {
    final client = _LivePermissionClient();
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2024),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(installed: true),
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => client,
      supported: true,
    );
    addTearDown(controller.dispose);
    addTearDown(client.events.close);
    addTearDown(client.controls.close);
    await controller.initialize();
    await controller.activate();
    await _flushMicrotasks();
    expect(controller.currentSessionId, 's1');
    expect(controller.permissionPreset, 'workspace-write');

    // DSH 自己（或完整界面）切换权限后，事件必须刷新应用层显示。
    client.events.add(
      PermissionPresetChangedEvent(
        5,
        DateTime.utc(2024),
        const {},
        preset: 'read-only',
      ),
    );
    await _flushMicrotasks();
    expect(controller.permissionPreset, 'read-only');

    // 控制投影是另一条广播路径，同样要生效。
    client.controls.add(
      const SessionControlProjection('s1', 'permissions', {
        'currentValue': 'danger-full-access',
      }, 6),
    );
    await _flushMicrotasks();
    expect(controller.permissionPreset, 'danger-full-access');
  });

  test('DSH 拒绝权限切换时回退真实预设并给出提示', () async {
    final client = _LivePermissionClient()..permissionSucceeds = false;
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2024),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(installed: true),
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => client,
      supported: true,
    );
    addTearDown(controller.dispose);
    addTearDown(client.events.close);
    addTearDown(client.controls.close);
    await controller.initialize();
    await controller.activate();
    await _flushMicrotasks();
    expect(controller.permissionPreset, 'workspace-write');

    await controller.setPermissionPreset('danger-full-access');
    expect(client.permissionCalls, ['s1:danger-full-access']);
    // 拒绝后不能假装已生效：回退到 DSH 当前预设并提示失败原因。
    expect(controller.permissionPreset, 'workspace-write');
    expect(controller.error, contains('未接受'));
  });

  test('未安装时激活不会自动开始下载', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.activate();
    expect(runtime.installCalls, 0);
    expect(runtime.startCalls, 0);
    expect(controller.runtimeStatus.installed, isFalse);
  });

  test('回到前台会为已激活的环境重新尝试启动', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    // connect 会因非法地址失败，但已经表达了“用户希望连接”的意图。
    await controller.activate();
    expect(runtime.startCalls, 1);

    controller.setForeground(false);
    controller.setForeground(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(runtime.startCalls, 2);
  });

  test('启动期间停止会使迟到的启动结果失效并清除忙碌状态', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      )
      ..startGate = Completer<String>();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    final activation = controller.activate();
    await Future<void>.delayed(Duration.zero);
    expect(controller.starting, isTrue);

    await controller.disconnect(stopRuntime: false);
    expect(controller.starting, isFalse);
    expect(controller.connecting, isFalse);
    runtime.startGate!.complete('http://127.0.0.1:1/?token=late');
    await activation;

    expect(controller.connected, isFalse);
    expect(controller.starting, isFalse);
    expect(controller.connecting, isFalse);
    controller.dispose();
  });

  test('更新检查返回远端与已安装版本', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    final update = await controller.checkUpdate();
    expect(update?.updateAvailable, isTrue);
    expect(update?.remoteVersion, 'new');
    expect(controller.checkingUpdate, isFalse);
  });

  test('未选择运行方式时默认 PRoot，未知值也回退 PRoot', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    expect(controller.backend, DevelopmentBackend.proot);
    expect(runtime.lastStatusBackend, DevelopmentBackend.proot);
    expect(DevelopmentBackend.parse(null), DevelopmentBackend.proot);
    expect(DevelopmentBackend.parse('unexpected'), DevelopmentBackend.proot);
    expect(DevelopmentBackend.parse('chroot'), DevelopmentBackend.chroot);
  });

  test('Root 不可用时不能切换到 chroot，并给出可读原因', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: false,
        reasonCode: 'root_denied',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    await controller.probeRoot();
    expect(controller.rootStatus.checked, isTrue);
    expect(controller.rootStatus.available, isFalse);

    final selected = await controller.selectBackend(DevelopmentBackend.chroot);
    expect(selected, isFalse);
    expect(controller.backend, DevelopmentBackend.proot);
    expect(controller.error, contains('Root'));
    expect(runtime.stopCalls, 0);
  });

  test('切换 chroot 前停止环境并持久化运行方式', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'KernelSU',
        suPath: '/system/bin/su',
        uid: 0,
      );
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();
    await controller.probeRoot();

    final selected = await controller.selectBackend(DevelopmentBackend.chroot);

    expect(selected, isTrue);
    expect(controller.backend, DevelopmentBackend.chroot);
    expect(runtime.stopCalls, 1);
    expect(settings.value.backend, DevelopmentBackend.chroot);
    expect(settings.saves, 1);
    expect(runtime.lastStatusBackend, DevelopmentBackend.chroot);
    expect(controller.error, isNull);
  });

  test('切换失败会恢复旧运行方式并保留错误', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'Magisk',
        suPath: '/sbin/su',
        uid: 0,
      );
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();
    await controller.probeRoot();
    runtime.statusFailureBackend = DevelopmentBackend.chroot;

    final selected = await controller.selectBackend(DevelopmentBackend.chroot);

    expect(selected, isFalse);
    expect(controller.backend, DevelopmentBackend.proot);
    expect(settings.value.backend, DevelopmentBackend.proot);
    expect(controller.error, isNotNull);
    expect(runtime.stopCalls, 1);
  });

  test('Root 探测结果在本次进程内复用，不重复授权', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    await controller.probeRoot();
    await controller.probeRoot();
    await controller.probeRoot();

    expect(runtime.probeCalls, 1);
    expect(controller.rootStatus.reasonCode, 'root_unavailable');
    expect(controller.probingRoot, isFalse);
  });

  test('未检测 Root 时选择 chroot 会自动探测并切换', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'KernelSU',
        suPath: '/data/adb/ksu/bin/su',
        uid: 0,
      );
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();
    expect(controller.rootStatus.checked, isFalse);
    expect(runtime.probeCalls, 0);

    final selected = await controller.selectBackend(DevelopmentBackend.chroot);

    expect(selected, isTrue);
    expect(runtime.probeForces, [false]);
    expect(controller.backend, DevelopmentBackend.chroot);
    expect(settings.value.backend, DevelopmentBackend.chroot);
    expect(controller.error, isNull);
  });

  test('自动授权被拒绝时不切换 chroot，并在错误里带上管理器名', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: false,
        manager: 'KernelSU',
        reasonCode: 'root_denied',
      );
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await controller.initialize();

    final selected = await controller.selectBackend(DevelopmentBackend.chroot);

    expect(selected, isFalse);
    expect(runtime.probeCalls, 1);
    expect(controller.backend, DevelopmentBackend.proot);
    expect(settings.value.backend, DevelopmentBackend.proot);
    expect(runtime.stopCalls, 0);
    expect(controller.error, contains('KernelSU'));
    expect(controller.error, contains('拒绝'));
  });

  test('授权失败后再次选择 chroot 会强制重新请求', () async {
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: false,
        manager: 'KernelSU',
        reasonCode: 'root_denied',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    expect(await controller.selectBackend(DevelopmentBackend.chroot), isFalse);
    expect(runtime.probeForces, [false]);

    // 用户这次在弹窗里点了允许；再次点击必须绕过缓存重新探测。
    runtime.rootStatusValue = const DevelopmentRootStatus(
      checked: true,
      available: true,
      manager: 'KernelSU',
      suPath: '/data/adb/ksu/bin/su',
      uid: 0,
    );
    expect(await controller.selectBackend(DevelopmentBackend.chroot), isTrue);
    expect(runtime.probeForces, [false, true]);
    expect(controller.backend, DevelopmentBackend.chroot);
  });

  test('等待授权期间 probingRoot 为 true 并复用同一次探测', () async {
    final gate = Completer<void>();
    final runtime = _FakeRuntime()
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'Magisk',
        suPath: '/debug_ramdisk/su',
        uid: 0,
      )
      ..probeGate = gate;
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    final first = controller.selectBackend(DevelopmentBackend.chroot);
    await _flushMicrotasks();
    expect(controller.probingRoot, isTrue);
    expect(controller.rootStatus.checked, isFalse);

    // 弹窗期间再次点击不叠加新的授权请求。
    final second = controller.selectBackend(DevelopmentBackend.chroot);
    await _flushMicrotasks();
    expect(runtime.probeCalls, 1);

    gate.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(controller.probingRoot, isFalse);
    expect(controller.backend, DevelopmentBackend.chroot);
  });

  test('启动环境时把当前运行方式传给原生层', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore()
        ..value = const DevelopmentModeSettings(
          backend: DevelopmentBackend.chroot,
        ),
      supported: true,
    );
    await controller.initialize();

    await controller.startRuntimeOnly();

    expect(runtime.lastStartBackend, DevelopmentBackend.chroot);
  });

  test('运行环境状态解析版本字段且不包含 token', () {
    final status = DevelopmentRuntimeStatus.fromMap({
      'abi': 'x86_64',
      'backend': 'chroot',
      'installed': true,
      'runtimeVersion': 'runtime-v1',
      'dshVersion': '0.2.2-rc.1',
      'nodeVersion': '24.22.1',
      'ubuntuVersion': '24.04.5',
      'bridgeVersion': '0.4.0',
      'running': false,
    });

    expect(status.backend, DevelopmentBackend.chroot);
    expect(status.dshVersion, '0.2.2-rc.1');
    expect(status.nodeVersion, '24.22.1');
    expect(status.ubuntuVersion, '24.04.5');
    expect(status.bridgeVersion, '0.4.0');
    expect(status.launchUrl, isNull);

    final root = DevelopmentRootStatus.fromMap({
      'checked': true,
      'available': true,
      'manager': 'KernelSU',
      'suPath': '/system/bin/su',
      'reasonCode': '',
      'uid': 0,
    });
    expect(root.available, isTrue);
    expect(root.manager, 'KernelSU');
    expect(root.suPath, '/system/bin/su');
    expect(root.uid, 0);
  });

  test('错误文本与诊断摘要脱敏并保留版本与错误码', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'runtime-v1',
        dshVersion: '0.2.2',
        nodeVersion: '24.22.1',
        ubuntuVersion: '24.04.5',
        bridgeVersion: '0.4.0',
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();

    final error = controller.describeError(
      PlatformException(
        code: 'custom',
        message:
            'code=root_denied url=http://127.0.0.1:3080/?token=secret '
            'key=sk-live-secret Bearer abc.def',
      ),
    );
    expect(error, isNot(contains('secret')));
    expect(error, isNot(contains('sk-live-secret')));
    expect(error, isNot(contains('abc.def')));
    expect(error, contains('code=root_denied'));

    final diagnostics = controller.diagnosticsText;
    expect(diagnostics, contains('backend: proot'));
    expect(diagnostics, contains('runtimeVersion: runtime-v1'));
    expect(diagnostics, contains('dshVersion: 0.2.2'));
    expect(diagnostics, contains('nodeVersion: 24.22.1'));
    expect(diagnostics, contains('ubuntuVersion: 24.04.5'));
    expect(diagnostics, contains('bridgeVersion: 0.4.0'));
    expect(diagnostics, contains('compatibility: verified'));
    expect(diagnostics, contains('featureSupport:'));
    expect(diagnostics, isNot(contains('token=')));
  });

  test('连接后读取能力快照并记录运行时版本', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        dshVersion: '0.2.2-rc.1',
        nodeVersion: '24.22.1',
      );
    final gate = Completer<void>();
    final controller = _TestController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => _FakeClient(),
      supported: true,
      reader: (_) async {
        await gate.future;
        return (
          runtimeCapabilities: const RuntimeCapabilities(
            platform: 'linux',
            arch: 'x86_64',
            nodeVersion: '24.22.1',
          ),
          bridgeCapabilities: const DshGoBridgeCapabilities(
            v: 1,
            bridge: '0.4.0',
            capabilities: {'native-ui'},
          ),
        );
      },
    );
    await controller.initialize();
    await controller.activate();
    expect(controller.connected, isTrue);

    gate.complete();
    await _flushMicrotasks();

    expect(controller.featureSupport.canReadPluginBundles, isTrue);
    expect(controller.featureSupport.canReadSkills, isTrue);
    expect(controller.featureSupport.canReadSkillFiles, isTrue);
    expect(controller.featureSupport.canReadRuntimeCapabilities, isTrue);
    expect(controller.featureSupport.canReachNativeUi, isTrue);
    expect(controller.diagnosticsText, contains('platform: linux'));
    expect(controller.diagnosticsText, contains('nodeVersion: 24.22.1'));
    expect(controller.compatibility, DevelopmentCompatibilityState.verified);
    controller.dispose();
  });

  test('能力读取失败只降低功能可用性，不阻断聊天', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        dshVersion: '0.2.1',
      );
    final controller = _TestController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => _FakeClient(),
      supported: true,
      reader: (_) async =>
          (runtimeCapabilities: null, bridgeCapabilities: null),
    );
    await controller.initialize();
    await controller.activate();
    await _flushMicrotasks();

    expect(controller.connected, isTrue);
    expect(controller.error, isNull);
    expect(controller.featureSupport.canReadPluginBundles, isTrue);
    expect(controller.featureSupport.canReadRuntimeCapabilities, isFalse);
    expect(controller.featureSupport.canReachNativeUi, isFalse);
    expect(controller.diagnosticsText, contains('platform: unknown'));
    expect(controller.compatibility, DevelopmentCompatibilityState.verified);
    controller.dispose();
  });

  test('断开连接后清空能力快照，迟到响应不覆盖', () async {
    final gate = Completer<void>();
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        dshVersion: '0.2.1',
      );
    final controller = _TestController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      connectClient: (_) async => _FakeClient(),
      supported: true,
      reader: (_) async {
        await gate.future;
        return (
          runtimeCapabilities: const RuntimeCapabilities(
            platform: 'linux',
            nodeVersion: '24.22.1',
          ),
          bridgeCapabilities: const DshGoBridgeCapabilities(
            v: 1,
            bridge: '0.4.0',
            capabilities: {'native-ui'},
          ),
        );
      },
    );
    await controller.initialize();
    await controller.activate();

    await controller.disconnect(stopRuntime: false);
    expect(controller.featureSupport.canReadPluginBundles, isFalse);
    expect(controller.diagnosticsText, contains('platform: unknown'));
    expect(controller.diagnosticsText, contains('nodeVersion: unknown'));

    // 旧连接的能力响应在断开后到达，必须被代际与客户端身份校验丢弃。
    gate.complete();
    await _flushMicrotasks();
    expect(controller.diagnosticsText, contains('platform: unknown'));
    expect(controller.diagnosticsText, contains('nodeVersion: unknown'));
    expect(controller.featureSupport.canReadPluginBundles, isFalse);
    controller.dispose();
  });

  testWidgets('设置页未检测 Root 时 chroot 行可点，点击后显示等待授权并自动切换', (tester) async {
    final gate = Completer<void>();
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      )
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'KernelSU',
        suPath: '/data/adb/ksu/bin/su',
        uid: 0,
      )
      ..probeGate = gate;
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: DevelopmentModeSettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    AppSettingsRow chrootRow() => tester.widget<AppSettingsRow>(
      find.ancestor(
        of: find.text(DevelopmentBackend.chroot.label),
        matching: find.byType(AppSettingsRow),
      ),
    );
    expect(chrootRow().enabled, isTrue);
    expect(chrootRow().onTap, isNotNull);
    expect(find.textContaining('轻点请求 Root 授权'), findsNothing);
    await tester.tap(
      find.byKey(ValueKey('help-${DevelopmentBackend.chroot.label}')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('轻点请求 Root 授权'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text(DevelopmentBackend.chroot.label));
    await tester.pump();
    expect(find.textContaining('正在请求 Root 授权'), findsNothing);
    await tester.tap(
      find.byKey(ValueKey('help-${DevelopmentBackend.chroot.label}')),
    );
    await tester.pump();
    expect(find.textContaining('正在请求 Root 授权'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();

    gate.complete();
    await tester.pumpAndSettle();
    expect(controller.backend, DevelopmentBackend.chroot);
    expect(find.textContaining('Root 状态：可用'), findsOneWidget);
    expect(find.textContaining('KernelSU'), findsWidgets);
  });

  testWidgets('切换 chroot 失败时保留标准模式并显示错误', (tester) async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'test-runtime',
      )
      ..rootStatusValue = const DevelopmentRootStatus(
        checked: true,
        available: true,
        manager: 'Magisk',
        suPath: '/sbin/su',
        uid: 0,
      )
      ..statusFailureBackend = DevelopmentBackend.chroot;
    final settings = _FakeSettingsStore();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: settings,
      supported: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: DevelopmentModeSettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('检测 Root 权限'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(DevelopmentBackend.chroot.label));
    await tester.pumpAndSettle();

    expect(controller.backend, DevelopmentBackend.proot);
    expect(settings.value.backend, DevelopmentBackend.proot);
    expect(controller.error, isNotNull);
    expect(find.textContaining('backend status failed'), findsWidgets);
    // 仍可重试 chroot，也能保持标准模式。
    expect(
      tester
          .widget<AppSettingsRow>(
            find.ancestor(
              of: find.text(DevelopmentBackend.chroot.label),
              matching: find.byType(AppSettingsRow),
            ),
          )
          .enabled,
      isTrue,
    );
  });

  test('无连接时加载工作台只给出可读错误，不建立快照', () async {
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime(),
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.loadWorkbench();

    expect(controller.workbench, isNull);
    expect(controller.workbenchLoading, isFalse);
    expect(controller.workbenchError, contains('尚未连接'));
  });

  test('连接后加载工作台快照并解析技能来源', () async {
    final loader = _FakeWorkbenchLoader(
      bundles: const [PluginBundle(name: 'demo-bundle', enabled: true)],
      skills: const [
        SkillInfo(
          name: 'project-alpha',
          description: '项目技能',
          path: '/root/ws/.dsh/skills/project-alpha/SKILL.md',
        ),
        SkillInfo(
          name: 'builtin-beta',
          description: '内置技能',
          path: '/opt/dsh/skills/builtin-beta/SKILL.md',
        ),
      ],
    );
    final controller = await _connectedWorkbenchController(
      loader,
      cwd: '/root/ws',
    );

    await controller.loadWorkbench();

    expect(controller.workbenchLoading, isFalse);
    expect(controller.workbenchError, isNull);
    expect(controller.workbench?.sessionId, 's1');
    expect(controller.workbench?.bundles.single.name, 'demo-bundle');
    expect(controller.workbench?.skills.map((record) => record.source), [
      DevelopmentSkillSource.project,
      DevelopmentSkillSource.builtIn,
    ]);
    expect(loader.lastSessionId, 's1');
  });

  test('切换 bundle 成功后刷新快照并记录操作', () async {
    final loader = _FakeWorkbenchLoader(
      bundles: const [PluginBundle(name: 'demo-bundle')],
    );
    final controller = await _connectedWorkbenchController(loader);
    await controller.loadWorkbench();
    final loadsBefore = loader.loadCalls;

    final ok = await controller.setWorkbenchBundleEnabled('demo-bundle', true);

    expect(ok, isTrue);
    expect(loader.bundleToggles.single.name, 'demo-bundle');
    expect(loader.bundleToggles.single.enabled, isTrue);
    expect(loader.loadCalls, loadsBefore + 1);
    expect(controller.workbenchError, isNull);
    expect(controller.isWorkbenchBusy('bundle:demo-bundle'), isFalse);
  });

  test('restart-required 会保留重启提示并返回成功', () async {
    final loader =
        _FakeWorkbenchLoader(bundles: const [PluginBundle(name: 'demo-bundle')])
          ..result = const PluginOperationResult(
            changed: true,
            application: PluginApplication.restartRequired,
          );
    final controller = await _connectedWorkbenchController(loader);
    await controller.loadWorkbench();

    final ok = await controller.setWorkbenchBundleEnabled('demo-bundle', false);

    expect(ok, isTrue);
    expect(controller.workbenchNeedsRestart, isTrue);
    expect(controller.workbenchError, isNull);
  });

  test('插件操作失败保留 Host 错误码并返回 false', () async {
    final loader =
        _FakeWorkbenchLoader(
            bundles: const [PluginBundle(name: 'demo-bundle')],
            plugins: const [
              PluginEntry(entryId: 'entry-1', moduleName: 'demo-module'),
            ],
          )
          ..result = const PluginOperationResult(
            changed: false,
            application: PluginApplication.failed,
            error: PluginManagerError('management-required'),
          );
    final controller = await _connectedWorkbenchController(loader);
    await controller.loadWorkbench();
    final loadsBefore = loader.loadCalls;

    final ok = await controller.setWorkbenchPluginEnabled('entry-1', true);

    expect(ok, isFalse);
    expect(controller.workbenchError, contains('management-required'));
    expect(loader.loadCalls, loadsBefore);
  });

  test('bundle 开关端点缺失时直接拒绝且不调用加载器', () async {
    final loader = _FakeWorkbenchLoader(
      bundles: const [PluginBundle(name: 'demo-bundle')],
    );
    final controller = await _connectedWorkbenchController(
      loader,
      deniedEndpoints: {'pluginManager/setBundleEnabled'},
    );
    await controller.loadWorkbench();

    final ok = await controller.setWorkbenchBundleEnabled('demo-bundle', true);

    expect(ok, isFalse);
    expect(loader.bundleToggles, isEmpty);
    expect(controller.workbenchError, contains('不支持'));
  });

  test('切换会话清空旧快照并按新会话重新加载', () async {
    final loader = _FakeWorkbenchLoader(
      skills: const [
        SkillInfo(
          name: 'demo',
          description: '技能',
          path: '/root/.dsh/skills/demo/SKILL.md',
        ),
      ],
    );
    final controller = await _connectedWorkbenchController(loader);
    await controller.loadWorkbench();
    expect(controller.workbench?.sessionId, 's1');

    final switching = controller.openSession('s2');
    expect(controller.workbench, isNull);
    await switching;
    await _flushMicrotasks();

    expect(loader.lastSessionId, 's2');
    expect(controller.workbench?.sessionId, 's2');
  });

  test('断开后迟到的快照不覆盖新状态', () async {
    final loader = _FakeWorkbenchLoader(
      bundles: const [PluginBundle(name: 'demo-bundle')],
    );
    final controller = await _connectedWorkbenchController(loader);
    loader.loadGate = Completer<void>();

    final loading = controller.loadWorkbench();
    await _flushMicrotasks();
    expect(controller.workbenchLoading, isTrue);

    await controller.disconnect(stopRuntime: false);
    loader.loadGate!.complete();
    await loading;
    await _flushMicrotasks();

    expect(controller.workbench, isNull);
    expect(controller.workbenchLoading, isFalse);
  });

  test('切换会话后丢弃原会话迟到的技能正文', () async {
    const skill = SkillInfo(
      name: 'demo',
      description: '',
      path: '/ws/SKILL.md',
    );
    final gate = Completer<String>();
    final loader = _FakeWorkbenchLoader(skills: const [skill])
      ..documentGate = gate;
    final controller = await _connectedWorkbenchController(loader);
    await controller.loadWorkbench();
    final reading = controller.loadSkillDocument(skill);
    await controller.openSession('s2');
    gate.complete('s1 document');
    await expectLater(reading, throwsStateError);
  });

  test('技能文档读取失败保留 Host code，成功时返回 Markdown', () async {
    final loader = _FakeWorkbenchLoader(
      skills: const [
        SkillInfo(
          name: 'demo',
          description: '技能',
          path: '/root/.dsh/skills/demo/SKILL.md',
        ),
      ],
    );
    final controller = await _connectedWorkbenchController(loader);
    const info = SkillInfo(
      name: 'demo',
      description: '技能',
      path: '/root/.dsh/skills/demo/SKILL.md',
    );

    await controller.loadWorkbench();
    await expectLater(
      controller.loadSkillDocument(
        const SkillInfo(
          name: 'demo',
          description: '',
          path: '/root/unlisted.md',
        ),
      ),
      throwsStateError,
    );
    expect(await controller.loadSkillDocument(info), contains('技能正文'));

    loader.documentError = const DshRemoteException(
      'workspace-file/not-found',
      'missing SKILL.md',
    );
    await expectLater(
      controller.loadSkillDocument(info),
      throwsA(isA<DshRemoteException>()),
    );
    expect(
      controller.workbenchErrorText(loader.documentError!),
      contains('workspace-file/not-found'),
    );
  });

  test('恢复会话快照超时后解除模型门闩，用已保存模型发送', () async {
    final config = _sharedConfig();
    final client = _SilentClient(carrier: _ModelCarrier(config));
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 'old',
        updatedAt: DateTime.utc(2020),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
        ),
      settingsStore: _FakeSettingsStore()
        ..value = const DevelopmentModeSettings(modelProfileId: 'plain'),
      connectClient: (_) async => client,
      resolveCredential: (_) async => 'fictional-local-fixture',
      supported: true,
    );
    addTearDown(controller.dispose);
    controller.sessionSnapshotTimeout = const Duration(milliseconds: 20);

    await controller.activate(config: config);

    expect(controller.currentSessionId, 'old');
    // 超时必须解除门闩，否则模型切换与发送会被永久拒绝。
    expect(controller.canChangeModel, isTrue);
    expect(controller.modelWarning ?? '', isNot(contains('等待')));
    await controller.send('hello');
    expect(client.prompts, ['hello']);
  });

  test('仅启动环境时断开连接，迟到的地址不能覆盖新启动', () async {
    final gate = Completer<String>();
    final runtime = _FakeLinuxRuntime()..startGate = gate;
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final old = controller.startRuntimeOnly();
    await controller.stopEnvironment();
    runtime.startGate = Completer<String>();
    final next = controller.startRuntimeOnly();
    gate.complete('http://127.0.0.1:2/');
    await old;
    expect(controller.starting, isTrue);
    runtime.startGate!.complete('http://127.0.0.1:1/');
    await next;
    expect(controller.starting, isFalse);
  });

  test('桌面环境启动期间销毁控制器也会请求停止', () async {
    final runtime = _FakeLinuxRuntime()..startGate = Completer<String>();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    final pending = controller.startRuntimeOnly();
    controller.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(runtime.stopCalls, 1);
    runtime.startGate!.complete('http://127.0.0.1:2/');
    await pending;
    expect(controller.webLaunchUrl, isNull);
  });

  test('停止运行时失败保留启动标记，dispose 再尝试一次', () async {
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        running: true,
      );
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    await controller.startRuntimeOnly();
    runtime.failStop = true;

    await controller.disconnect(stopRuntime: true);

    expect(runtime.stopCalls, 1);
    expect(controller.runtimeStatus.running, isTrue);
    // 旧实现会在此清掉标记，dispose 不再尝试停止；修复后必须再停一次。
    runtime.failStop = false;
    controller.dispose();
    await _until(
      () => runtime.stopCalls == 2,
      description: 'dispose retries stop',
    );
    expect(runtime.stopCalls, 2);
  });

  test('安装中 dispose 会取消安装并等待原生取消完成', () async {
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    await controller.initialize();
    final gate = runtime.installGate = Completer<void>();

    final installing = controller.install(connect: false);
    await _flushMicrotasks();
    expect(controller.installing, isTrue);

    controller.dispose();
    await _until(
      () => runtime.cancelCalls == 1,
      description: 'dispose cancels install',
    );
    expect(runtime.cancelCalls, 1);

    if (!gate.isCompleted) gate.complete();
    await installing;
    expect(controller.installing, isFalse);
  });

  test('开发设置 JSON 损坏时暴露可见 warning，无值时不报错', () async {
    FlutterSecureStorage.setMockInitialValues({
      'assistant_development_model_selection': '{',
    });
    final corrupt = DevelopmentModeController(
      runtime: _FakeRuntime(),
      settingsStore: DevelopmentModeSettingsStore(),
      supported: true,
    );
    addTearDown(corrupt.dispose);
    await corrupt.initialize();

    expect(corrupt.settingsError, isNotNull);
    expect(corrupt.settingsError, contains('损坏'));
    expect(corrupt.backend, DevelopmentBackend.proot);

    // “无值”与“损坏”必须区分：没有旧键时不应产生告警。
    FlutterSecureStorage.setMockInitialValues({});
    final clean = DevelopmentModeController(
      runtime: _FakeRuntime(),
      settingsStore: DevelopmentModeSettingsStore(),
      supported: true,
    );
    addTearDown(clean.dispose);
    await clean.initialize();
    expect(clean.settingsError, isNull);
    expect(clean.backend, DevelopmentBackend.proot);
  });

  test(
    'Windows 原生模式按 directoryPicker/defaultWorkspacePath 建默认工作区且跳过 Root/backend',
    () async {
      final runtime = _FakeWindowsRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
          runtimeVersion: 'windows-dsh0.2.2-rc.5-node24.21.0',
          dshVersion: '0.2.2-rc.5',
          nodeVersion: '24.21.0',
        );
      final carrier = FakeDshCarrier(hostHome: r'C:\Users\Liuxin')
        ..reply('directoryPicker/list', (_) {
          return const RpcOk({
            'path': r'C:\Users\Liuxin\Projects',
            'parent': r'C:\Users\Liuxin',
            'entries': <Map<String, Object?>>[],
          });
        });
      final controller = DevelopmentModeController(
        runtime: runtime,
        settingsStore: _FakeSettingsStore(),
        connectClient: (_) async => DshClient.withCarrier(carrier),
        supported: true,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.isWindowsNative, isTrue);
      expect(controller.supportsBackendSelection, isFalse);

      await controller.probeRoot();
      expect(runtime.probeCalls, 0);
      expect(
        await controller.selectBackend(DevelopmentBackend.chroot),
        isFalse,
      );
      expect(controller.backend, DevelopmentBackend.proot);

      await controller.activate();
      expect(controller.connected, isTrue);
      expect(controller.preferredWorkspace?.path, r'C:\Users\Liuxin\Projects');
      expect(carrier.workspaces.single['path'], r'C:\Users\Liuxin\Projects');
      expect(controller.diagnosticsText, contains('host: windows-native'));
      expect(controller.diagnosticsText, isNot(contains('backend:')));
    },
  );

  test(
    'Windows 原生模式在 directoryPicker 不可用时回退到 runtime.defaultWorkspacePath',
    () async {
      final runtime = _FakeWindowsRuntime()
        ..defaultWorkspaceOverride = r'C:\Users\Liuxin'
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
        );
      final carrier = FakeDshCarrier()..refuse('directoryPicker/list');
      final controller = DevelopmentModeController(
        runtime: runtime,
        settingsStore: _FakeSettingsStore(),
        connectClient: (_) async => DshClient.withCarrier(carrier),
        supported: true,
      );
      addTearDown(controller.dispose);

      await controller.activate();
      expect(controller.connected, isTrue);
      expect(controller.preferredWorkspace?.path, r'C:\Users\Liuxin');
      expect(carrier.workspaces.single['path'], r'C:\Users\Liuxin');
    },
  );

  test('Linux 原生模式跳过 Root/backend 并在诊断中标记 linux-native', () async {
    final runtime = _FakeLinuxRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    expect(controller.isLinuxNative, isTrue);
    expect(controller.isNativeDesktop, isTrue);
    expect(controller.supportsBackendSelection, isFalse);

    await controller.probeRoot();
    expect(runtime.probeCalls, 0);
    expect(await controller.selectBackend(DevelopmentBackend.chroot), isFalse);
    expect(controller.backend, DevelopmentBackend.proot);
    expect(controller.diagnosticsText, contains('host: linux-native'));
    expect(controller.diagnosticsText, isNot(contains('backend:')));
    expect(runtime.defaultWorkspacePath, '/home/tester');
  });

  test('默认平台支持判定包含 Linux 桌面与内嵌 WebView', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = DevelopmentModeController(
      runtime: _FakeLinuxRuntime(),
      settingsStore: _FakeSettingsStore(),
    );
    addTearDown(controller.dispose);

    expect(controller.supported, isTrue);
    expect(controller.supportsEmbeddedWebView, isTrue);
  });

  testWidgets('Windows 原生设置页隐藏运行方式与 Ubuntu/桥接行；不支持平台显示提示卡', (tester) async {
    final windowsRuntime = _FakeWindowsRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(
        abi: 'x86_64',
        installed: true,
        runtimeVersion: 'windows-dsh0.2.2-rc.5-node24.21.0',
        dshVersion: '0.2.2-rc.5',
        nodeVersion: '24.21.0',
      );
    final windowsController = DevelopmentModeController(
      runtime: windowsRuntime,
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(windowsController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: DevelopmentModeSettingsPage(controller: windowsController),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('运行方式'), findsNothing);
    expect(find.text(DevelopmentBackend.proot.label), findsNothing);
    expect(find.text('本机 DSH 运行环境'), findsOneWidget);
    expect(find.text('Ubuntu'), findsNothing);
    expect(find.text('桥接版本'), findsNothing);
    expect(find.text('Node.js'), findsOneWidget);

    final unsupportedController = DevelopmentModeController(
      runtime: _FakeRuntime(),
      settingsStore: _FakeSettingsStore(),
      supported: false,
    );
    addTearDown(unsupportedController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: DevelopmentModeSettingsPage(controller: unsupportedController),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前平台不支持本机开发环境'), findsOneWidget);
    expect(find.text('运行方式'), findsNothing);
    expect(find.text('本机 DSH 运行环境'), findsNothing);
  });

  testWidgets('Linux 原生设置页显示本机 DSH 运行环境并隐藏 PRoot 行', (tester) async {
    final controller = DevelopmentModeController(
      runtime: _FakeLinuxRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'arm64',
          installed: true,
          runtimeVersion: 'linux-dsh0.2.2-rc.5-node24.21.0',
          dshVersion: '0.2.2-rc.5',
          nodeVersion: '24.21.0',
        ),
      settingsStore: _FakeSettingsStore(),
      supported: true,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DevelopmentModeSettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('本机 DSH 运行环境'), findsOneWidget);
    expect(find.text('运行方式'), findsNothing);
    expect(find.text('Ubuntu'), findsNothing);
    expect(find.text('桥接版本'), findsNothing);
  });

  test('新建开发会话复用已同步的模型目录，不重复读取凭据且立即更新空态', () async {
    final config = _sharedConfig();
    final carrier = _CountingModelCarrier(config);
    final client = _FakeClient(carrier: carrier);
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 'used',
        updatedAt: DateTime.utc(2026),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    client.snapshots['used'] = const ModelSelection(
      provider: 'mb-fixture',
      model: 'shared-api',
      reasoningEffort: 'low',
    );
    var credentialReads = 0;
    final runtime = _FakeRuntime()
      ..statusValue = const DevelopmentRuntimeStatus(installed: true);
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: _FakeSettingsStore(),
      resolveCredential: (_) async {
        credentialReads++;
        return 'fictional-local-fixture';
      },
      connectClient: (_) async => client,
      supported: true,
    );
    addTearDown(controller.dispose);

    await controller.activate(config: config);
    expect(controller.currentSessionId, 'used');
    expect(controller.isCurrentSessionBlank, isFalse);
    expect(carrier.settingsDescribeCalls, 1);
    expect(carrier.modelCatalogCalls, 1);
    expect(credentialReads, 1);

    final gate = carrier.selectionGate = Completer<void>();
    final creating = controller.startNewSession();
    await _flushMicrotasks();
    expect(controller.openingSession, isTrue);
    expect(controller.canChangeModel, isFalse);
    gate.complete();
    await creating;

    expect(controller.openingSession, isFalse);
    expect(controller.canChangeModel, isTrue);
    expect(controller.currentSessionId, 's1');
    expect(controller.isCurrentSessionBlank, isTrue);
    expect(carrier.settingsDescribeCalls, 1);
    expect(carrier.modelCatalogCalls, 1);
    expect(credentialReads, 1);
    expect(carrier.selections.last['sessionId'], 's1');

    // 当前已是空白会话时再次调用不会重复创建会话或触发额外模型选择。
    final selectionCountBefore = carrier.selections.length;
    await controller.startNewSession();
    expect(controller.currentSessionId, 's1');
    expect(carrier.selections.length, selectionCountBefore);
  });

  test('send(duringRun) 的插话与并发排队、队列操作及 syncModelsToDsh 关闭均正常协作', () async {
    final client = _InteractiveClient();
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2026),
        running: true,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
        ),
      settingsStore: _FakeSettingsStore()
        ..value = const DevelopmentModeSettings(syncModelsToDsh: false),
      connectClient: (_) async => client,
      supported: true,
    );
    addTearDown(controller.dispose);

    await controller.activate();

    await controller.send('插话指令', duringRun: PromptMode.steer);
    // 连续两次并发排队不能相互打断抛出“会话已切换”。
    await Future.wait([
      controller.send('排队一', duringRun: PromptMode.queue),
      controller.send('排队二', duringRun: PromptMode.queue),
    ]);

    expect(client.recordedPrompts, [
      (sessionId: 's1', text: '插话指令', mode: PromptMode.steer),
      (sessionId: 's1', text: '排队一', mode: PromptMode.queue),
      (sessionId: 's1', text: '排队二', mode: PromptMode.queue),
    ]);

    const queued = QueuedPrompt(
      Message(
        id: 'qp-1',
        role: MessageRole.user,
        parts: [TextPart('排队一')],
        source: MessageSource('user', {}),
      ),
      steering: false,
    );
    await controller.steerQueuedPrompt(queued);
    await controller.withdrawQueuedPrompt(queued);
    expect(client.queueUpdates, [
      (sessionId: 's1', promptId: 'qp-1', steer: true, remove: false),
      (sessionId: 's1', promptId: 'qp-1', steer: false, remove: true),
    ]);
  });

  test('answerQuestion 与 rejectQuestion 按 eventId 幂等去重', () async {
    final client = _InteractiveClient();
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2026),
        running: true,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
        ),
      settingsStore: _FakeSettingsStore()
        ..value = const DevelopmentModeSettings(syncModelsToDsh: false),
      connectClient: (_) async => client,
      supported: true,
    );
    addTearDown(controller.dispose);
    await controller.activate();

    const request = UserQuestionRequest(
      eventId: 'q-evt-1',
      sessionId: 's1',
      questions: [
        UserQuestion(
          id: 'q1',
          question: '继续吗？',
          options: [QuestionOption('是', null)],
        ),
      ],
    );
    final gate = client.questionGate = Completer<void>();
    final first = controller.answerQuestion(request, const [
      QuestionAnswer('q1', selected: ['是']),
    ]);
    // 进行中的同 eventId 再次提交或拒绝必须被去重。
    expect(controller.isAnsweringQuestion('q-evt-1'), isTrue);
    await controller.answerQuestion(request, const [
      QuestionAnswer('q1', selected: ['是']),
    ]);
    await controller.rejectQuestion(request);
    gate.complete();
    await first;

    expect(controller.isAnsweringQuestion('q-evt-1'), isFalse);
    expect(client.answeredQuestionIds, ['q-evt-1']);
    expect(client.rejectedQuestionIds, isEmpty);

    client.questionGate = null;
    await controller.rejectQuestion(request);
    expect(client.rejectedQuestionIds, ['q-evt-1']);
  });

  test('会话流断线后按退避自动重订阅并在收到快照后恢复，且不并发风暴', () async {
    final client = _InteractiveClient();
    client.sessionSummaries.add(
      SessionSummary(
        sessionId: 's1',
        updatedAt: DateTime.utc(2026),
        running: false,
        blank: false,
        agentAvailable: true,
      ),
    );
    final controller = DevelopmentModeController(
      runtime: _FakeRuntime()
        ..statusValue = const DevelopmentRuntimeStatus(
          abi: 'x86_64',
          installed: true,
        ),
      settingsStore: _FakeSettingsStore()
        ..value = const DevelopmentModeSettings(syncModelsToDsh: false),
      connectClient: (_) async => client,
      reconnectBackoff: const [
        Duration(milliseconds: 40),
        Duration(milliseconds: 40),
      ],
      supported: true,
    );
    addTearDown(controller.dispose);

    await controller.activate();
    expect(client.watchCalls, 1);
    expect(controller.sessionReconnecting, isFalse);

    // 模拟当前流异常断开，触发退避重连并在重订阅后恢复。
    var observedReconnecting = false;
    controller.addListener(() {
      if (controller.sessionReconnecting) observedReconnecting = true;
    });
    client.failCurrentStream(StateError('socket closed'));
    await _until(
      () => client.watchCalls == 2 && !controller.sessionReconnecting,
      description: 'auto reconnect recovers on snapshot',
    );
    expect(observedReconnecting, isTrue);
    expect(controller.sessionReconnecting, isFalse);
    expect(controller.error, isNull);
  });
}

class _InteractiveClient extends _FakeClient {
  final List<({String sessionId, String text, PromptMode mode})>
  recordedPrompts = [];
  final List<({String sessionId, String promptId, bool steer, bool remove})>
  queueUpdates = [];
  final List<String> answeredQuestionIds = [];
  final List<String> rejectedQuestionIds = [];
  Completer<void>? questionGate;
  int watchCalls = 0;
  final List<StreamController<DshEvent>> _streams = [];

  void failCurrentStream(Object error) {
    if (_streams.isNotEmpty) _streams.last.addError(error);
  }

  @override
  Stream<DshEvent> watch(
    String sessionId, {
    WatchOptions options = const WatchOptions(),
  }) {
    watchCalls++;
    final controller = StreamController<DshEvent>();
    _streams.add(controller);
    scheduleMicrotask(() {
      if (controller.isClosed) return;
      controller.add(
        SessionSnapshotEvent(
          sessionId: sessionId,
          header: SessionHeader(
            id: sessionId,
            version: 4,
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            isSeeded: false,
            cwd: _FakeClient.cwd,
          ),
          cursor: 0,
          events: const [],
          hasMore: false,
          projections: const SessionProjections(0, {}),
          assistantRevision: null,
        ),
      );
    });
    return controller.stream;
  }

  @override
  Future<void> close() async {
    for (final stream in _streams) {
      await stream.close();
    }
    _streams.clear();
  }

  @override
  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    recordedPrompts.add((sessionId: sessionId, text: text, mode: mode));
    return 'req-${recordedPrompts.length}';
  }

  @override
  Future<void> updateQueue(
    String sessionId,
    String promptId, {
    String? editText,
    bool steer = false,
    bool remove = false,
  }) async {
    queueUpdates.add((
      sessionId: sessionId,
      promptId: promptId,
      steer: steer,
      remove: remove,
    ));
  }

  @override
  Future<void> answerQuestion(
    UserQuestionRequest request,
    List<QuestionAnswer> answers,
  ) async {
    answeredQuestionIds.add(request.eventId);
    if (questionGate != null) await questionGate!.future;
  }

  @override
  Future<void> rejectQuestion(
    UserQuestionRequest request, {
    String? code,
    String message = '',
    String name = '',
  }) async {
    rejectedQuestionIds.add(request.eventId);
    if (questionGate != null) await questionGate!.future;
  }
}

class _CountingModelCarrier extends _ModelCarrier {
  _CountingModelCarrier(super.config);
  int settingsDescribeCalls = 0;
  int modelCatalogCalls = 0;

  @override
  Future<RpcResult> call(
    String endpoint,
    Map<String, Object?> args, {
    Duration? timeout,
  }) {
    if (endpoint == 'settings/describe') settingsDescribeCalls++;
    if (endpoint == 'models/catalog' || endpoint == 'session/modelCatalog') {
      modelCatalogCalls++;
    }
    return super.call(endpoint, args, timeout: timeout);
  }
}

class _FakeWindowsRuntime extends _FakeRuntime {
  String? defaultWorkspaceOverride = r'C:\Users\Tester';

  @override
  DevelopmentRuntimeHostKind get hostKind =>
      DevelopmentRuntimeHostKind.windowsNative;

  @override
  bool get supportsBackendSelection => false;

  @override
  String? get defaultWorkspacePath => defaultWorkspaceOverride;
}

class _FakeLinuxRuntime extends _FakeRuntime {
  @override
  DevelopmentRuntimeHostKind get hostKind =>
      DevelopmentRuntimeHostKind.linuxNative;

  @override
  bool get supportsBackendSelection => false;

  @override
  String? get defaultWorkspacePath => '/home/tester';
}
