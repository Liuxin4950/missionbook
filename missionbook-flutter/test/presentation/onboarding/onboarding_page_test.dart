import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/application/settings/appearance_settings.dart';
import 'package:mission_book/application/settings/device_settings_ports.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/core/theme/app_tokens.dart';
import 'package:mission_book/presentation/launch/launch_page.dart';
import 'package:mission_book/presentation/me/settings_page.dart';
import 'package:mission_book/presentation/motion/app_motion_widgets.dart';
import 'package:mission_book/presentation/onboarding/onboarding_page.dart';
import 'package:mission_book/presentation/onboarding/onboarding_scene.dart';
import 'package:mission_book/presentation/onboarding/android_permission_gateway.dart';
import 'package:mission_book/presentation/onboarding/android_permission_setup_sheet.dart';
import 'package:mission_book/presentation/widgets/detail_pane.dart';

import '../../support/me_fakes.dart';

const _captureDir = String.fromEnvironment('UI_CAPTURE_DIR');
final _screen = GlobalKey();

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _open(
  WidgetTester tester, {
  Future<bool> Function()? onFinish,
  double scale = 1,
  bool reduced = false,
  Widget? home,
  AndroidPermissionGateway? permissionGateway,
  bool permissionSetupPending = false,
  Future<bool> Function()? onStartPermissionSetup,
  Future<void> Function()? onBackFromPermissionSetup,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: _captureDir.isEmpty
          ? AppTheme.light
          : AppTheme.light.copyWith(
              textTheme: AppTheme.light.textTheme.apply(
                fontFamily: 'UiPreview',
              ),
              textButtonTheme: TextButtonThemeData(
                style: AppTheme.light.textButtonTheme.style?.copyWith(
                  textStyle: WidgetStatePropertyAll(
                    AppTypography.secondaryAction.copyWith(
                      fontFamily: 'UiPreview',
                    ),
                  ),
                ),
              ),
              filledButtonTheme: FilledButtonThemeData(
                style: AppTheme.light.filledButtonTheme.style?.copyWith(
                  textStyle: WidgetStatePropertyAll(
                    AppTypography.primaryAction.copyWith(
                      fontFamily: 'UiPreview',
                    ),
                  ),
                ),
              ),
            ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
        ),
        child: RepaintBoundary(key: _screen, child: child),
      ),
      home:
          home ??
          OnboardingPage(
            onFinish: onFinish ?? () async => true,
            permissionGateway: permissionGateway,
            permissionSetupPending: permissionSetupPending,
            onStartPermissionSetup: onStartPermissionSetup,
            onBackFromPermissionSetup: onBackFromPermissionSetup,
          ),
    ),
  );
  await tester.pumpAndSettle();
}

class _FakePermissionGateway implements AndroidPermissionGateway {
  AndroidPermissionSnapshot snapshot = const AndroidPermissionSnapshot(
    notifications: false,
    executionNotifications: true,
    exactAlarms: false,
    overlayEnabled: false,
    usageEnabled: false,
    usageGranted: false,
    usagePaused: false,
  );
  final requests = <AndroidPermissionKind>[];
  var grantRequests = true;
  var readFails = false;
  var requestFails = false;

  @override
  Future<AndroidPermissionSnapshot> read() async {
    if (readFails) throw StateError('permission channel unavailable');
    return snapshot;
  }

  @override
  Future<void> request(AndroidPermissionKind kind) async {
    requests.add(kind);
    if (requestFails) throw StateError('permission request failed');
    if (!grantRequests) return;
    snapshot = switch (kind) {
      AndroidPermissionKind.notifications => AndroidPermissionSnapshot(
        notifications: true,
        executionNotifications: true,
        exactAlarms: snapshot.exactAlarms,
        overlayEnabled: snapshot.overlayEnabled,
        usageEnabled: snapshot.usageEnabled,
        usageGranted: snapshot.usageGranted,
      ),
      AndroidPermissionKind.exactAlarms => AndroidPermissionSnapshot(
        notifications: snapshot.notifications,
        executionNotifications: snapshot.executionNotifications,
        exactAlarms: true,
        overlayEnabled: snapshot.overlayEnabled,
        usageEnabled: snapshot.usageEnabled,
        usageGranted: snapshot.usageGranted,
      ),
      AndroidPermissionKind.overlay => AndroidPermissionSnapshot(
        notifications: snapshot.notifications,
        executionNotifications: snapshot.executionNotifications,
        exactAlarms: snapshot.exactAlarms,
        overlayEnabled: true,
        usageEnabled: snapshot.usageEnabled,
        usageGranted: snapshot.usageGranted,
      ),
      AndroidPermissionKind.usage => AndroidPermissionSnapshot(
        notifications: snapshot.notifications,
        executionNotifications: snapshot.executionNotifications,
        exactAlarms: snapshot.exactAlarms,
        overlayEnabled: snapshot.overlayEnabled,
        usageEnabled: true,
        usageGranted: true,
        usagePaused: false,
      ),
    };
  }

  @override
  Future<void> openSettings(AndroidPermissionKind kind) => request(kind);

  @override
  Future<void> configureUsage({bool? enabled, bool? paused}) async {
    snapshot = AndroidPermissionSnapshot(
      notifications: snapshot.notifications,
      executionNotifications: snapshot.executionNotifications,
      exactAlarms: snapshot.exactAlarms,
      overlayEnabled: snapshot.overlayEnabled,
      usageEnabled: enabled ?? snapshot.usageEnabled,
      usageGranted: snapshot.usageGranted,
      usagePaused: paused ?? snapshot.usagePaused,
    );
  }

  @override
  Future<bool> toggleAssistantOverlay() async {
    final next = !(snapshot.overlayEnabled ?? false);
    snapshot = AndroidPermissionSnapshot(
      notifications: snapshot.notifications,
      executionNotifications: snapshot.executionNotifications,
      exactAlarms: snapshot.exactAlarms,
      overlayEnabled: next,
      usageEnabled: snapshot.usageEnabled,
      usageGranted: snapshot.usageGranted,
      usagePaused: snapshot.usagePaused,
    );
    return next;
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDir.isEmpty) return;
  await tester.runAsync(() async {
    for (final (asset, width) in [
      ('assets/branding/mission_book_logo_v4.png', null),
      ('assets/branding/shuqi-avatar.png', 120),
    ]) {
      final ImageProvider provider = width == null
          ? AssetImage(asset)
          : ResizeImage(AssetImage(asset), width: width);
      await precacheImage(provider, _screen.currentContext!);
    }
  });
  await tester.pumpAndSettle();
  final boundary =
      _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final frame = await boundary.toImage();
    final data = await frame.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_captureDir).create(recursive: true);
    await File(
      '$_captureDir/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    frame.dispose();
  });
}

void main() {
  setUpAll(() async {
    if (_captureDir.isEmpty) return;
    final font = FontLoader('UiPreview')
      ..addFont(
        File(
          Platform.isWindows
              ? 'C:/Windows/Fonts/msyh.ttc'
              : '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
        ).readAsBytes().then(ByteData.sublistView),
      );
    await font.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  test('通知开启且执行通知渠道未被明确关闭时即算就绪', () {
    expect(
      const AndroidPermissionSnapshot(
        notifications: true,
      ).isReady(AndroidPermissionKind.notifications),
      isTrue,
    );
    expect(
      const AndroidPermissionSnapshot(
        notifications: false,
        executionNotifications: true,
      ).isReady(AndroidPermissionKind.notifications),
      isFalse,
    );
    expect(
      const AndroidPermissionSnapshot(
        notifications: true,
        executionNotifications: false,
      ).isReady(AndroidPermissionKind.notifications),
      isFalse,
    );
    expect(
      const AndroidPermissionSnapshot(
        notifications: true,
        executionNotifications: true,
      ).isReady(AndroidPermissionKind.notifications),
      isTrue,
    );
  });

  test('悬浮窗系统设置入口不会复用开启助手动作', () async {
    final calls = <String>[];
    const channel = MethodChannel('mission_book/device');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await MethodChannelAndroidPermissionGateway().openSettings(
      AndroidPermissionKind.overlay,
    );

    expect(calls, ['overlaySettings']);
  });

  testWidgets('三步引导只在结束时保存', (tester) async {
    _size(tester, const Size(390, 844));
    var finishes = 0;
    await _open(
      tester,
      onFinish: () async {
        finishes++;
        return true;
      },
    );
    expect(find.text('今天，先走一步'), findsOneWidget);
    await _capture(tester, 'phone-today');
    for (var i = 1; i < 3; i++) {
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
        i,
      );
      expect(finishes, 0);
      await _capture(tester, i == 1 ? 'phone-goal' : 'phone-assistant');
    }
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(finishes, 1);
  });

  testWidgets('Android 首次引导在介绍后进入可选权限步骤', (tester) async {
    _size(tester, const Size(390, 844));
    final gateway = _FakePermissionGateway();
    var started = 0;
    var finishes = 0;
    await _open(
      tester,
      permissionGateway: gateway,
      onStartPermissionSetup: () async {
        started++;
        return true;
      },
      onFinish: () async {
        finishes++;
        return true;
      },
    );
    await tester.tap(find.byKey(const Key('onboarding-indicator-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    await _capture(tester, 'permissions-390');
    expect(started, 1);
    expect(finishes, 0);
    expect(find.text('选择你想用到的功能'), findsOneWidget);
    expect(
      find.byKey(const Key('onboarding-permissions-skip')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('permission-feature-reminders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-permissions-start')));
    await tester.pumpAndSettle();
    expect(find.text('允许任务通知'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-permission-open')));
    await tester.pumpAndSettle();
    expect(gateway.requests, [AndroidPermissionKind.notifications]);
    expect(find.text('让固定任务提醒更准'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-permission-skip-item')));
    await tester.pumpAndSettle();
    expect(find.text('权限设置结果'), findsOneWidget);
    expect(find.text('已跳过，可在设置里开启'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-permissions-finish')));
    await tester.pumpAndSettle();
    expect(finishes, 1);
  });

  testWidgets('Windows 通知手动核对后不索取精确闹钟，不虚报已授权', (tester) async {
    final gateway = _FakePermissionGateway()
      ..snapshot = const AndroidPermissionSnapshot(
        platform: DevicePlatform.windows,
      );
    await _open(
      tester,
      permissionGateway: gateway,
      permissionSetupPending: true,
    );
    await tester.tap(find.byKey(const Key('permission-feature-reminders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-permissions-start')));
    await tester.pumpAndSettle();
    expect(find.text('打开通知设置'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-permission-skip-item')));
    await tester.pumpAndSettle();
    expect(find.text('请以 Windows 通知设置为准'), findsOneWidget);
    expect(find.text('已开启'), findsNothing);
    expect(gateway.requests, isEmpty);
  });

  testWidgets('权限读取失败时可重试，已选功能后续可以继续', (tester) async {
    _size(tester, const Size(390, 844));
    final gateway = _FakePermissionGateway()..readFails = true;
    await _open(
      tester,
      permissionGateway: gateway,
      permissionSetupPending: true,
    );
    await tester.tap(find.byKey(const Key('permission-feature-reminders')));
    await tester.pumpAndSettle();
    final start = find.byKey(const Key('onboarding-permissions-start'));
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    expect(find.text('暂时无法读取系统权限，请重试。'), findsOneWidget);

    gateway.readFails = false;
    await tester.tap(find.byKey(const Key('onboarding-permissions-refresh')));
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.text('允许任务通知'), findsOneWidget);
    expect(gateway.requests, isEmpty);
  });

  testWidgets('设置权限面板显示读取和授权失败，并允许重新读取', (tester) async {
    _size(tester, const Size(390, 844));
    final gateway = _FakePermissionGateway()
      ..readFails = true
      ..requestFails = true;
    await _open(
      tester,
      home: Scaffold(body: AndroidPermissionSetupSheet(gateway: gateway)),
    );
    expect(find.text('无法读取系统权限，请重新读取。'), findsOneWidget);
    expect(find.text('正在读取'), findsNothing);

    gateway.readFails = false;
    final reload = find.text('重新读取');
    await tester.ensureVisible(reload);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    final request = find.text('授权');
    await tester.ensureVisible(request);
    await tester.tap(request);
    await tester.pumpAndSettle();
    expect(gateway.requests, [AndroidPermissionKind.notifications]);
    expect(find.text('权限操作未完成，请重试。'), findsOneWidget);
    expect(find.text('尚未允许'), findsOneWidget);
  });

  testWidgets('已获系统权限的应用感知可直接恢复，短屏进入新步骤时从顶部显示', (tester) async {
    _size(tester, const Size(320, 420));
    final gateway = _FakePermissionGateway()
      ..snapshot = const AndroidPermissionSnapshot(
        usageEnabled: true,
        usageGranted: true,
        usagePaused: true,
      );
    await _open(
      tester,
      permissionGateway: gateway,
      permissionSetupPending: true,
      scale: 2,
    );
    final feature = find.byKey(const Key('permission-feature-appAwareness'));
    await tester.ensureVisible(feature);
    await tester.tap(feature);
    await tester.pumpAndSettle();
    final start = find.byKey(const Key('onboarding-permissions-start'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();

    final title = find.text('开启应用感知');
    final viewport = find.byKey(const ValueKey(AndroidPermissionKind.usage));
    expect(tester.getRect(viewport).contains(tester.getCenter(title)), isTrue);
    final open = find.byKey(const Key('onboarding-permission-open'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(gateway.requests, [AndroidPermissionKind.usage]);
    expect(find.text('权限设置结果'), findsOneWidget);
    expect(find.text('已开启'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('用户拒绝权限后保留当前项并可以跳过', (tester) async {
    _size(tester, const Size(390, 844));
    final gateway = _FakePermissionGateway()..grantRequests = false;
    await _open(
      tester,
      permissionGateway: gateway,
      onStartPermissionSetup: () async => true,
    );
    await tester.tap(find.byKey(const Key('onboarding-indicator-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('permission-feature-reminders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-permissions-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-permission-open')));
    await tester.pumpAndSettle();

    expect(find.text('允许任务通知'), findsOneWidget);
    expect(find.text('还没有检测到这项权限，可以重试或暂时跳过。'), findsOneWidget);
    expect(
      find.byKey(const Key('onboarding-permission-settings')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('onboarding-permission-skip-item')));
    await tester.pumpAndSettle();
    expect(find.text('让固定任务提醒更准'), findsOneWidget);
  });

  testWidgets('未完成权限设置会恢复并可返回助手介绍', (tester) async {
    _size(tester, const Size(390, 844));
    final gateway = _FakePermissionGateway();
    var cleared = 0;
    await _open(
      tester,
      permissionGateway: gateway,
      permissionSetupPending: true,
      onBackFromPermissionSetup: () async => cleared++,
    );
    expect(find.text('选择你想用到的功能'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-permissions-back')));
    await tester.pumpAndSettle();
    expect(cleared, 1);
    expect(find.text('有想法，交给书祺'), findsOneWidget);
  });

  testWidgets('连续过渡保留同一卡片且有真实中间位置，支持反向返回', (tester) async {
    _size(tester, const Size(390, 844));
    await _open(tester);
    final paper = find.byKey(const Key('onboarding-shared-paper'));
    final originalElement = tester.element(paper);
    Rect rect() {
      final positioned = tester.widget<Positioned>(paper);
      return Rect.fromLTWH(
        positioned.left!,
        positioned.top!,
        positioned.width!,
        positioned.height!,
      );
    }

    final start = rect();
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final middle = rect();
    expect(
      tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
      inExclusiveRange(0, 1),
    );
    expect(tester.element(paper), same(originalElement));
    await tester.pumpAndSettle();
    final end = rect();
    expect(middle.top, inExclusiveRange(start.top, end.top));
    expect(tester.element(paper), same(originalElement));
    await tester.tap(find.byKey(const Key('onboarding-back')));
    await tester.pumpAndSettle();
    expect(rect(), start);
    expect(tester.element(paper), same(originalElement));
  });

  testWidgets('触屏拖动跟手，松手落在正确步骤', (tester) async {
    _size(tester, const Size(390, 844));
    await _open(tester);
    final area = find.byKey(const Key('onboarding-pages'));
    final start = tester.getCenter(area);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-140, 0));
    await tester.pump();
    expect(
      tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
      inExclusiveRange(0, 1),
    );
    await gesture.moveBy(const Offset(-100, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
      1,
    );
  });

  for (final (size, scale) in [
    (const Size(320, 568), 1.0),
    (const Size(390, 844), 1.0),
    (const Size(600, 960), 1.0),
    (const Size(768, 1024), 1.0),
    (const Size(1024, 768), 1.0),
    (const Size(1440, 900), 1.0),
    (const Size(844, 390), 1.0),
    (const Size(320, 568), 2.0),
    (const Size(600, 360), 2.0),
  ]) {
    testWidgets('引导三步与封面适配 $size 字号 $scale', (tester) async {
      _size(tester, size);
      var finishes = 0;
      await _open(
        tester,
        scale: scale,
        onFinish: () async {
          finishes++;
          return true;
        },
      );
      final firstAction = tester.getSize(
        find.byKey(const Key('onboarding-next')),
      );
      for (var i = 0; i < 3; i++) {
        if (size == const Size(390, 844)) {
          await _capture(tester, 'guide-390-$i');
          final button = tester.getCenter(
            find.byKey(const Key('onboarding-next')),
          );
          expect(
            button.dy,
            inInclusiveRange(size.height * .56, size.height * .82),
          );
        }
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('onboarding-next')).hitTestable(),
          findsOneWidget,
        );
        if (i < 2) {
          await tester.tap(find.byKey(const Key('onboarding-next')));
          await tester.pumpAndSettle();
        }
      }
      await _capture(
        tester,
        'adapt-${size.width.toInt()}x${size.height.toInt()}-$scale',
      );
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(finishes, 1);
      await _open(
        tester,
        scale: scale,
        home: LaunchPage(onContinue: () {}),
      );
      expect(find.text('MissionBook'), findsOneWidget);
      if (size.width == 390) {
        expect(
          tester.getSize(find.byKey(const Key('launch-continue'))),
          firstAction,
        );
      }
      expect(
        find.byKey(const Key('launch-continue')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _capture(
        tester,
        'cover-${size.width.toInt()}x${size.height.toInt()}-$scale',
      );
    });
  }

  for (final size in [const Size(768, 1024), const Size(1024, 768)]) {
    testWidgets('平板重新组织画布与操作，不放大手机或挤成窄列 $size', (tester) async {
      _size(tester, size);
      await _open(tester);
      expect(
        tester.widget<OnboardingScene>(find.byType(OnboardingScene)).expanded,
        isTrue,
      );
      final horizontal = size.width > size.height;
      expect(
        find.byKey(const Key('onboarding-two-columns')),
        horizontal ? findsOneWidget : findsNothing,
      );
      final next = tester.getRect(find.byKey(const Key('onboarding-next')));
      final title = tester.getRect(find.text('今天，先走一步'));
      expect(next.top - title.bottom, lessThan(210));
      if (horizontal) {
        expect(next.center.dx, greaterThan(size.width / 2));
        expect(
          tester.getRect(find.byKey(const Key('onboarding-artwork'))).right,
          lessThan(next.left),
        );
      } else {
        expect(next.center.dx, closeTo(size.width / 2, 1));
      }
      await _capture(
        tester,
        'tablet-${horizontal ? 'landscape' : 'portrait'}-today',
      );
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      await _capture(
        tester,
        'tablet-${horizontal ? 'landscape' : 'portrait'}-goal',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('示意图语义独立于标题，减少动效中途切换收敛到目的步骤', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await _open(tester);
      expect(
        tester.getSemantics(find.byKey(const Key('onboarding-artwork'))).label,
        '操作示意：从今天的任务卡片开始一次二十分钟的阅读',
      );
      await tester.tap(find.byKey(const Key('onboarding-indicator-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await _open(tester, reduced: true);
      expect(
        tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
        2,
      );
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('封面允许用户提前进入', (tester) async {
    var entered = 0;
    await _open(tester, home: LaunchPage(onContinue: () => entered++));
    await tester.tap(find.byKey(const Key('launch-continue')));
    expect(entered, 1);
  });

  testWidgets('窗口旋转和桌面缩放保留当前步骤', (tester) async {
    _size(tester, const Size(390, 844));
    await _open(tester);
    await tester.tap(find.byKey(const Key('onboarding-indicator-1')));
    await tester.pumpAndSettle();
    for (final size in [
      const Size(1024, 768),
      const Size(844, 390),
      const Size(320, 568),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(
        tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
        1,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('键盘左右切换且减少动效立即到位', (tester) async {
    await _open(tester, reduced: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
      1,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(
      tester.widget<OnboardingScene>(find.byType(OnboardingScene)).progress,
      0,
    );
  });

  testWidgets('保存未完成时防止重复，失败后可以重试跳过', (tester) async {
    final pending = Completer<bool>();
    var calls = 0;
    await _open(
      tester,
      onFinish: () {
        calls++;
        return calls == 1 ? pending.future : Future.value(true);
      },
    );
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pump();
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('onboarding-skip')))
          .onPressed,
      isNull,
    );
    expect(calls, 1);
    pending.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('暂时没能保存，请再试一次。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('回调异常转为可重试提示', (tester) async {
    await _open(tester, onFinish: () async => throw StateError('failed'));
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pumpAndSettle();
    expect(find.text('暂时没能保存，请再试一次。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板半屏设置重看引导按全屏偏好打开，返回保留设置', (tester) async {
    _size(tester, const Size(1024, 768));
    final pane = DetailPaneController();
    final settings = MotionSettings(
      read: () async => null,
      write: (_) async {},
    );
    // 现行统一页面工作区：偏好决定新链并排或全屏；这里验证全屏形态。
    settings.openSubpagesInPane = false;
    addTearDown(pane.dispose);
    addTearDown(settings.dispose);
    await _open(
      tester,
      home: MotionSettingsHost(
        settings: settings,
        child: DetailPaneScope(
          controller: pane,
          child: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  children: [
                    const Expanded(child: ColoredBox(color: Colors.white)),
                    Expanded(
                      child: Navigator(
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => SettingsPage(
                            device: TestAppDevice(),
                            backup: TestBackup(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Positioned.fill(child: DetailPaneHost(controller: pane)),
              ],
            ),
          ),
        ),
      ),
    );
    final settingsElement = tester.element(find.byType(SettingsPage));
    final entry = find.byKey(const Key('settings-onboarding-entry'));
    // 半屏设置页需要先滚动到“使用引导”，再点击进入统一页面工作区。
    await tester.scrollUntilVisible(
      entry,
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(OnboardingPage)).width, 1024);
    expect(find.byKey(const Key('onboarding-two-columns')), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsNothing);
    expect(tester.element(find.byType(SettingsPage)), same(settingsElement));
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置重看引导结束后回到设置', (tester) async {
    _size(tester, const Size(390, 844));
    await _open(
      tester,
      home: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
    );
    final entry = find.byKey(const Key('settings-onboarding-entry'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsNothing);
    expect(find.byType(SettingsPage), findsOneWidget);
  });
}
