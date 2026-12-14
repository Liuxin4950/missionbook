import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/data/notifications/android_widget_bridges.dart';
import 'package:mission_book/data/settings/usage_widget_appearance.dart';
import 'package:mission_book/presentation/me/settings_page.dart';

import '../../support/me_fakes.dart';
import '../../support/platform_ports_fakes.dart';
import 'package:mission_book/application/platform/platform_ports.dart';

const _entry = Key('settings-usage-widget-entry');
const _close = Key('usage-widget-close');
const _save = Key('usage-widget-save');
const _reset = Key('usage-widget-reset');
const _status = Key('usage-widget-status');
const _surface = Key('usage-widget-preview-surface');
const _previewSmall = Key('usage-widget-preview-size-small');
const _themeDark = Key('usage-widget-theme-dark');
const _showChart = Key('usage-widget-showChart');
const _showScreenOn = Key('usage-widget-showScreenOn');

Map<String, Object?> usageMap([Map<String, Object?> changes = const {}]) {
  final map = UsageWidgetAppearance.defaults.toMap();
  map.addAll(changes);
  return map;
}

Map<String, Object?> usageEnvelope({Map<String, Object?>? appearance}) => {
  'version': 1,
  'appearance': appearance ?? usageMap(),
  'defaults': UsageWidgetAppearance.defaults.toMap(),
};

Map<String, Object?> usagePreviewEnvelope({
  String sizeClass = 'medium',
  String theme = 'light',
  int widthDp = 220,
  int heightDp = 109,
}) => {
  'version': 1,
  'sizeClass': sizeClass,
  'sizeSource': 'reference',
  'widthDp': widthDp,
  'heightDp': heightDp,
  'theme': theme,
  'state': 'data',
  'colors': {
    'surface': 0xFFF7F8F5.toSigned(32),
    'content': 0xFFFFFFFF.toSigned(32),
    'primaryText': 0xFF282E2A.toSigned(32),
    'secondaryText': 0xFF626A64.toSigned(32),
    'accent': 0xFF244D3D.toSigned(32),
    'accentSurface': 0xFFD9F28B.toSigned(32),
    'onAccent': 0xFF282E2A.toSigned(32),
    'warn': 0xFF805D28.toSigned(32),
    'hairline': 0xFFE0E5DD.toSigned(32),
  },
  'metrics': {
    'horizontalPadding': 10,
    'verticalPadding': 6,
    'radius': 16,
    'headerSp': 12,
    'totalSp': 18,
    'metaSp': 11,
    'appSp': 12,
    'headerHeight': 22,
    'totalHeight': 22,
    'appRowHeight': 24,
    'chartHeight': 36,
  },
  'header': {'title': '屏幕使用', 'date': '12月3日'},
  'total': '4 小时 32 分钟',
  'screenOn': '亮屏 6 小时 12 分钟',
  'apps': [
    {
      'label': '微信',
      'duration': '45 分钟',
      'shareText': '35%',
      'shareLevel': 3500,
    },
  ],
  'chart': {
    'visible': false,
    'levels': List<int>.filled(24, 0),
    'description': '24 小时使用分布',
  },
  'message': null,
  'hint': null,
  'footer': '点按查看详情 ›',
  'sample': true,
  'renderedPng': _png,
};

final Uint8List _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0B, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0xF8, 0x0F, 0x04, 0x00,
  0x09, 0xFB, 0x03, 0xFD, 0xFB, 0x5E, 0x6B, 0x2B,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
  0xAE, 0x42, 0x60, 0x82,
]);

void mockUsageWidgetChannel(
  WidgetTester tester,
  Future<Object?> Function(MethodCall call) handler,
) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(UsageWidgetBridge.channel, handler);
  addTearDown(
    () => messenger.setMockMethodCallHandler(UsageWidgetBridge.channel, null),
  );
}

Future<void> pumpSettings(
  WidgetTester tester, {
  Size size = const Size(480, 900),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: SettingsPage(device: TestAppDevice(), backup: TestBackup()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openUsageEditor(WidgetTester tester) async {
  final entry = find.byKey(_entry);
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => PlatformPortsScope.installFallback(buildTestPlatformPorts()),
  );

  testWidgets('入口只在 Android 展示，打开后读取外观并生成预览', (tester) async {
    final calls = <String>[];
    mockUsageWidgetChannel(tester, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope();
        case 'previewAppearance':
          return usagePreviewEnvelope();
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    expect(find.byKey(_entry), findsOneWidget);
    await openUsageEditor(tester);
    expect(calls, containsAllInOrder(['getAppearance', 'previewAppearance']));
    expect(find.byKey(const Key('usage-widget-loading')), findsNothing);
    expect(find.byKey(_surface), findsOneWidget);
    expect(find.text('示例数据'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('非 Android 不展示入口且不调用通道', (tester) async {
    final calls = <String>[];
    mockUsageWidgetChannel(tester, (call) async {
      calls.add(call.method);
      return usageEnvelope();
    });
    await pumpSettings(tester);
    expect(find.byKey(_entry), findsNothing);
    expect(calls, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('预览跟随色彩草稿，保存提交完整取值并反馈', (tester) async {
    final previews = <Map<Object?, Object?>>[];
    Map<Object?, Object?>? written;
    mockUsageWidgetChannel(tester, (call) async {
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope();
        case 'previewAppearance':
          final args = call.arguments as Map<Object?, Object?>;
          previews.add(args);
          return usagePreviewEnvelope(
            sizeClass: args['sizeClass'] as String? ?? 'medium',
            theme: args['theme'] == 'dark' ? 'dark' : 'light',
            heightDp: 109,
          );
        case 'setAppearance':
          final args = call.arguments as Map<Object?, Object?>;
          written = args['appearance'] as Map<Object?, Object?>;
          return {'appearance': written, 'widgets': 'requested'};
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    await openUsageEditor(tester);
    expect(previews.first['theme'], 'system');

    await tapVisible(tester, find.byKey(_themeDark));
    expect(previews.last['theme'], 'dark');
    expect(tester.widget<Text>(find.byKey(_status)).data, '有未保存的修改');

    await tapVisible(tester, find.byKey(_previewSmall));
    expect(previews.last['sizeClass'], 'small');

    await tapVisible(tester, find.byKey(_save));
    expect(written, isNotNull);
    expect(written!['theme'], 'dark');
    expect(written!['version'], 1);
    expect(find.text('已保存'), findsWidgets);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Top 数量、亮屏、图表与刷新频率都会进入保存回执', (tester) async {
    Map<Object?, Object?>? written;
    mockUsageWidgetChannel(tester, (call) async {
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope();
        case 'previewAppearance':
          return usagePreviewEnvelope();
        case 'setAppearance':
          written =
              (call.arguments as Map<Object?, Object?>)['appearance']
                  as Map<Object?, Object?>;
          return {'appearance': written, 'widgets': 'noInstances'};
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    await openUsageEditor(tester);

    await tapVisible(tester, find.byKey(const Key('usage-widget-top-5')));
    await tapVisible(tester, find.byKey(_showScreenOn));
    await tapVisible(tester, find.byKey(_showChart));
    await tapVisible(tester, find.byKey(const Key('usage-widget-refresh-15')));
    await tapVisible(tester, find.byKey(_save));

    expect(written!['topCount'], 5);
    expect(written!['showScreenOn'], isFalse);
    expect(written!['showChart'], isFalse);
    expect(written!['refreshMinutes'], 15);
    expect(find.text('已保存，尚未添加使用统计小组件'), findsWidgets);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('恢复默认只改草稿，保存前不写原生', (tester) async {
    var writes = 0;
    mockUsageWidgetChannel(tester, (call) async {
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope(
            appearance: usageMap({'theme': 'dark', 'topCount': 5}),
          );
        case 'previewAppearance':
          return usagePreviewEnvelope(theme: 'dark');
        case 'setAppearance':
          writes++;
          return {'appearance': usageMap(), 'widgets': 'requested'};
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    await openUsageEditor(tester);
    await tapVisible(tester, find.byKey(_reset));
    expect(writes, 0);
    expect(tester.widget<Text>(find.byKey(_status)).data, '有未保存的修改');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('保存失败保留草稿并显示原因', (tester) async {
    mockUsageWidgetChannel(tester, (call) async {
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope();
        case 'previewAppearance':
          return usagePreviewEnvelope();
        case 'setAppearance':
          throw PlatformException(
            code: 'invalidUsageAppearance',
            message: 'Top 应用数量超出范围',
          );
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    await openUsageEditor(tester);
    await tapVisible(tester, find.byKey(_themeDark));
    await tapVisible(tester, find.byKey(_save));
    expect(find.byKey(const Key('usage-widget-save-error')), findsOneWidget);
    expect(find.textContaining('Top 应用数量超出范围'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(_status)).data, '有未保存的修改');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('收起编辑器会确认未保存草稿', (tester) async {
    mockUsageWidgetChannel(tester, (call) async {
      switch (call.method) {
        case 'getAppearance':
          return usageEnvelope();
        case 'previewAppearance':
          return usagePreviewEnvelope();
        default:
          throw MissingPluginException(call.method);
      }
    });
    await pumpSettings(tester);
    await openUsageEditor(tester);
    await tapVisible(tester, find.byKey(_themeDark));
    await tapVisible(tester, find.byKey(_close));
    expect(find.text('放弃使用统计小组件外观修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byKey(_close), findsOneWidget);
    expect(find.byKey(_save), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
