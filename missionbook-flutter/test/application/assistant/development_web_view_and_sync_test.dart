import 'dart:async';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart' as core;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/assistant_provider_catalog.dart'
    as catalog;
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/assistant/development_session_features.dart';
import 'package:mission_book/presentation/assistant/chat/development_web_surface.dart';
import 'package:mission_book/presentation/assistant/settings/development_mode_settings_page.dart';

import '../../support/fake_dsh_carrier.dart';

class _InMemorySettingsStore extends DevelopmentModeSettingsStore {
  DevelopmentModeSettings value = const DevelopmentModeSettings();
  int saves = 0;

  @override
  Future<DevelopmentModeSettings> load() async => value;

  @override
  Future<void> save(DevelopmentModeSettings settings) async {
    saves++;
    value = settings;
  }
}

class _FakeRuntime extends LocalDevelopmentRuntime {
  DevelopmentRuntimeStatus statusValue = const DevelopmentRuntimeStatus(
    abi: 'x86_64',
    installed: true,
    runtimeVersion: 'windows-dsh0.3.0-rc.1',
    dshVersion: '0.3.0-rc.1',
  );
  static const launchUrlToReturn = 'http://127.0.0.1:43123/?token=secret-token';

  @override
  DevelopmentRuntimeHostKind get hostKind =>
      DevelopmentRuntimeHostKind.windowsNative;

  @override
  Stream<DevelopmentRuntimeProgress> get progress => const Stream.empty();

  @override
  Future<DevelopmentRuntimeStatus> status({DevelopmentBackend? backend}) async =>
      statusValue;

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async {
    statusValue = statusValue.copyWith(
      running: true,
      launchUrl: launchUrlToReturn,
    );
    return launchUrlToReturn;
  }

  @override
  Future<void> stop() async {
    statusValue = DevelopmentRuntimeStatus(
      abi: statusValue.abi,
      installed: statusValue.installed,
      runtimeVersion: statusValue.runtimeVersion,
      dshVersion: statusValue.dshVersion,
      running: false,
    );
  }
}

void main() {
  test('DevelopmentModeSettingsStore 持久化 syncModelsToDsh 与 viewMode', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = DevelopmentModeSettingsStore();

    final initial = await store.load();
    expect(initial.syncModelsToDsh, isTrue);
    expect(initial.viewMode, DevelopmentViewMode.native);

    await store.save(
      initial.copyWith(
        syncModelsToDsh: false,
        viewMode: DevelopmentViewMode.web,
      ),
    );
    final updated = await store.load();
    expect(updated.syncModelsToDsh, isFalse);
    expect(updated.viewMode, DevelopmentViewMode.web);

    await store.save(
      updated.copyWith(
        syncModelsToDsh: true,
        viewMode: DevelopmentViewMode.native,
      ),
    );
    final restored = await store.load();
    expect(restored.syncModelsToDsh, isTrue);
    expect(restored.viewMode, DevelopmentViewMode.native);
  });

  test('关闭自动同步模型到 DSH 后不再写入 provider/凭据，且不阻断发送与启动 Web 视图', () async {
    final store = _InMemorySettingsStore()
      ..value = const DevelopmentModeSettings(syncModelsToDsh: false);
    final runtime = _FakeRuntime();
    final carrier = FakeDshCarrier();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: store,
      supported: true,
      connectClient: (_) => DshClient.connectCarrier(carrier),
    );
    addTearDown(controller.dispose);

    await controller.activate();

    expect(controller.connected, isTrue);
    expect(controller.webReady, isTrue);
    expect(controller.webLaunchUrl, _FakeRuntime.launchUrlToReturn);
    // 诊断文本绝不泄露启动令牌
    expect(controller.diagnosticsText, isNot(contains('secret-token')));
    // 未同步模型时不会因缺少共享模型而告警，也不调用 settings/mutate 或 credentials/set
    expect(controller.syncModelsToDsh, isFalse);
    expect(controller.modelWarning, isNull);
    expect(carrier.calls.map((c) => c.endpoint), isNot(contains('settings/mutate')));
    expect(carrier.calls.map((c) => c.endpoint), isNot(contains('credentials/set')));

    // 视图切换与停止清理
    await controller.setViewMode(DevelopmentViewMode.web);
    expect(controller.viewMode, DevelopmentViewMode.web);
    expect(store.value.viewMode, DevelopmentViewMode.web);

    await controller.disconnect(stopRuntime: true);
    expect(controller.webReady, isFalse);
    expect(controller.webLaunchUrl, isNull);
  });

  testWidgets('设置页可交互切换自动同步模型开关与视图模式', (tester) async {
    final store = _InMemorySettingsStore();
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: store,
      supported: true,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DevelopmentModeSettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(controller.syncModelsToDsh, isTrue);
    final switchFinder = find.byKey(const Key('development-sync-models-switch'));
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(controller.syncModelsToDsh, isFalse);
    expect(store.value.syncModelsToDsh, isFalse);

    final webModeRow = find.byKey(const Key('development-view-mode-web'));
    await tester.ensureVisible(webModeRow);
    await tester.pumpAndSettle();
    await tester.tap(webModeRow);
    await tester.pumpAndSettle();

    expect(controller.viewMode, DevelopmentViewMode.web);
    expect(store.value.viewMode, DevelopmentViewMode.web);
  });

  test('isSameDshOrigin 正确区分本机回环同源与外部网页链接', () {
    final base = Uri.parse('http://127.0.0.1:43123/?token=abc');

    expect(isSameDshOrigin(Uri.parse('http://127.0.0.1:43123/'), base), isTrue);
    expect(
      isSameDshOrigin(Uri.parse('http://localhost:43123/sessions/1'), base),
      isTrue,
    );
    expect(isSameDshOrigin(Uri.parse('about:blank'), base), isTrue);
    expect(
      isSameDshOrigin(Uri.parse('blob:http://127.0.0.1:43123/uuid'), base),
      isTrue,
    );

    expect(isSameDshOrigin(Uri.parse('http://127.0.0.1:9999/'), base), isFalse);
    expect(isSameDshOrigin(Uri.parse('https://deepseek.com/docs'), base), isFalse);
  });

  test('连续快速切换视图模式会合并落盘只写最新状态', () async {
    final store = _InMemorySettingsStore();
    final saveGate = Completer<void>();
    final gatedStore = _GatedSettingsStore(saveGate, store);
    final runtime = _FakeRuntime();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: gatedStore,
      supported: true,
    );
    addTearDown(controller.dispose);

    await controller.initialize();
    final first = controller.setViewMode(DevelopmentViewMode.web);
    final second = controller.setViewMode(DevelopmentViewMode.native);
    final third = controller.setViewMode(DevelopmentViewMode.web);
    expect(controller.viewMode, DevelopmentViewMode.web);

    saveGate.complete();
    await Future.wait([first, second, third]);

    expect(store.value.viewMode, DevelopmentViewMode.web);
    // 被覆盖的中间快照会被跳过，只写最终那次状态
    expect(store.saves, 1);
  });

  test('纯文本模型在开发模式发送前拦截图片，且远端拒绝图片错误可读', () async {
    final store = _InMemorySettingsStore();
    final runtime = _FakeRuntime();
    final carrier = FakeDshCarrier();
    final controller = DevelopmentModeController(
      runtime: runtime,
      settingsStore: store,
      supported: true,
      resolveCredential: (_) async => 'test-key',
      connectClient: (_) => DshClient.connectCarrier(carrier),
    );
    addTearDown(controller.dispose);

    final textOnlyCatalog = catalog.ProviderCatalog(
      providers: [
        catalog.ProviderConfig(
          providerId: 'local-text',
          displayName: 'Local Text',
          baseAddress: 'http://localhost:11434/v1',
          protocol: core.ModelProtocol.chatCompletions,
          credentialRef: catalog.ProviderCatalog.credentialRefFor('local-text'),
          requiresCredential: false,
        ),
      ],
      models: [
        catalog.ProviderModel(
          profileId: 'local-text-m',
          providerId: 'local-text',
          modelId: 'qwen3',
          supportsImages: false,
        ),
      ],
      selection: const catalog.ModelSelection(defaultProfileId: 'local-text-m'),
    );

    await controller.activate(config: textOnlyCatalog);
    expect(controller.supportsImages, isFalse);

    await expectLater(
      controller.send(
        '看这张图',
        attachments: [
          DevelopmentPendingAttachment(
            name: 'test.png',
            bytes: Uint8List.fromList([1, 2, 3]),
            isImage: true,
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
    expect(carrier.calls.map((c) => c.endpoint), isNot(contains('session/prompt')));

    final message = controller.describeError(
      DshRemoteException(
        'session/attachment-invalid',
        'Model "qwen3" does not support image input.',
        const {'reason': 'MODEL_DOES_NOT_SUPPORT_IMAGES'},
      ),
    );
    expect(message, contains('图片'));
  });
}

class _GatedSettingsStore extends DevelopmentModeSettingsStore {
  _GatedSettingsStore(this._gate, this._inner);

  final Completer<void> _gate;
  final _InMemorySettingsStore _inner;

  @override
  Future<DevelopmentModeSettings> load() => _inner.load();

  @override
  Future<void> save(DevelopmentModeSettings settings) async {
    await _gate.future;
    await _inner.save(settings);
  }
}
