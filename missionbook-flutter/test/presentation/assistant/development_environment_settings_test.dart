import 'dart:async';

import 'package:agent_core/agent_core.dart' as agent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/assistant/development_mode_controller.dart';
import 'package:mission_book/application/assistant/development_runtime.dart';
import 'package:mission_book/application/assistant/missionbook_bridge.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/assistant/settings/development_mode_settings_page.dart';

class _Bridge extends ChangeNotifier implements MissionBookBridge {
  @override
  bool active = false;
  @override
  bool get connected => false;
  @override
  Null get createBusiness => null;
  @override
  final skills = agent.SkillCatalog([]);
  @override
  Future<String> open({bool fullAccess = false}) async {
    expect(fullAccess, isFalse);
    active = true;
    notifyListeners();
    return 'schedule-only';
  }

  @override
  Future<void> close() async {
    active = false;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Settings extends DevelopmentModeSettingsStore {
  @override
  Future<DevelopmentModeSettings> load() async =>
      const DevelopmentModeSettings();
}

class _Runtime extends LocalDevelopmentRuntime {
  _Runtime(this.desktop);
  final bool desktop;
  bool running = true;
  int stops = 0;
  final events = StreamController<DevelopmentRuntimeProgress>.broadcast();
  final gate = Completer<void>();
  Future<void> dispose() => events.close();

  @override
  DevelopmentRuntimeHostKind get hostKind => desktop
      ? DevelopmentRuntimeHostKind.windowsNative
      : DevelopmentRuntimeHostKind.androidLinux;
  @override
  bool get supportsBackendSelection => !desktop;
  @override
  Stream<DevelopmentRuntimeProgress> get progress => events.stream;

  @override
  Future<DevelopmentRuntimeStatus> status({
    DevelopmentBackend? backend,
  }) async => DevelopmentRuntimeStatus(
    installed: true,
    running: running,
    abi: 'x86_64',
    runtimeVersion: 'windows-dsh0.2.2-rc.5-node24.21.0',
    dshVersion: '0.2.2-rc.5',
    nodeVersion: '24.21.0',
    toolchain: const {
      'git': '2.54.0.windows.1',
      'python': '3.13.0',
      'pnpm': '11.28.5',
    },
  );

  @override
  Future<DevelopmentRuntimeUpdate> checkUpdate() async =>
      DevelopmentRuntimeUpdate(
        abi: 'x86_64',
        updateAvailable: true,
        remoteVersion: desktop
            ? '0.4.0-rc.1'
            : 'r16-dsh0.3.0-rc.1-node24.22.3-ubuntu24.04.5-25fe2bc632e3',
      );

  @override
  Future<DevelopmentRuntimeStatus> install() async {
    await gate.future;
    return status();
  }

  @override
  Future<void> stop() async {
    stops++;
    running = false;
  }

  @override
  Future<String> start({
    DevelopmentBackend backend = DevelopmentBackend.proot,
  }) async {
    expect(missionBookLaunch?.overlay, 'schedule-only');
    running = true;
    return 'http://127.0.0.1:1111';
  }
}

class _Controller extends DevelopmentModeController {
  _Controller(_Runtime runtime)
    : super(
        runtime: runtime,
        bridge: _Bridge(),
        settingsStore: _Settings(),
        supported: true,
      );
  @override
  Duration get installQuietTime => const Duration(seconds: 35);
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets('${desktop ? '桌面' : 'Android'} 更新状态及进度适配窄屏、大字号、横屏和平板', (
      tester,
    ) async {
      final runtime = _Runtime(desktop);
      final controller = _Controller(runtime);
      addTearDown(controller.dispose);
      addTearDown(runtime.dispose);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Future<void> render(Size size) async {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(size.width == 320 ? 1.6 : 1),
              ),
              child: child!,
            ),
            home: DevelopmentModeSettingsPage(controller: controller),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      const sizes = [
        Size(320, 640),
        Size(390, 844),
        Size(915, 412),
        Size(1024, 1366),
        Size(1600, 900),
      ];
      await render(sizes.last);
      await controller.checkUpdate();
      for (final size in sizes) {
        await render(size);
        expect(find.text(desktop ? '升级 DSH' : '升级环境'), findsOneWidget);
        final buttons = [
          for (final label in [
            desktop ? '升级 DSH' : '升级环境',
            '停止环境',
            '重启环境',
            '检查更新',
          ])
            find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
        ];
        final boxes = buttons.map(tester.getRect).toList();
        for (final box in boxes) {
          expect(box.height, greaterThanOrEqualTo(48));
          expect(box.height, closeTo(boxes.first.height, 0.01));
          expect(box.width, closeTo(boxes.first.width, 0.01));
        }
        if (size.width == 1600) {
          for (final box in boxes) {
            expect(box.center.dy, closeTo(boxes.first.center.dy, 0.01));
          }
        }
        for (final button in buttons) {
          final icon = find.descendant(of: button, matching: find.byType(Icon));
          final text = find.descendant(of: button, matching: find.byType(Text));
          expect(
            tester.getCenter(icon).dy,
            closeTo(tester.getCenter(text).dy, 0.01),
          );
        }
        expect(
          tester
              .widget<Text>(find.text('2.54.0.windows.1'))
              .maxLines,
          isNull,
        );
      }
      final installing = controller.install(connect: false);
      await tester.pump();
      runtime.events.add(
        DevelopmentRuntimeProgress(
          phase: desktop ? 'npm_archives' : 'downloading',
          received: desktop ? 0 : 1048576,
          total: desktop ? 0 : 4194304,
          npmRequests: desktop ? 654 : 0,
        ),
      );
      await tester.pump();
      for (final size in sizes) {
        await render(size);
        expect(find.text('启动环境'), findsNothing);
        expect(find.text('取消安装'), findsOneWidget);
        expect(find.textContaining('35 秒未收到新进度'), findsOneWidget);
        expect(
          find.text(desktop ? 'npm 已成功请求 654 次' : '已下载 1.0 / 4.0 MiB'),
          findsOneWidget,
        );
        expect(find.text('25%'), desktop ? findsNothing : findsOneWidget);
      }
      runtime.gate.complete();
      await tester.pump();
      await installing;
      await tester.pumpAndSettle();
      expect(find.text('取消安装'), findsNothing);
    });
  }

  testWidgets('运行中点击互通先确认，取消不停止，确认后仅授权日程并支持撤销', (tester) async {
    final runtime = _Runtime(true);
    final controller = _Controller(runtime);
    addTearDown(controller.dispose);
    addTearDown(runtime.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: DevelopmentModeSettingsPage(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('development-schedule-bridge'));
    expect(find.textContaining('开启互通需要重启环境'), findsOneWidget);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(runtime.stops, 0);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重启并开启'));
    await tester.pumpAndSettle();
    expect(runtime.stops, 1);
    expect(controller.bridgeEnabled, isTrue);
    expect(controller.bridge?.active, isTrue);
    expect(controller.fullBridgeAccess, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.bridgeEnabled, isFalse);
    expect(controller.bridge?.active, isFalse);
  });
}
