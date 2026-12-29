import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/core/theme/app_theme.dart';
import 'package:mission_book/presentation/me/about_page.dart';
import 'package:mission_book/presentation/me/privacy_policy_page.dart';

void main() {
  testWidgets('关于页提供真实仓库链接和隐私政策导航', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      launcherChannel,
      (call) async {
        calls.add(call);
        return false;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcherChannel,
        null,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const AboutPage(version: '0.2.31 (2033)'),
      ),
    );

    expect(find.text('MissionBook'), findsOneWidget);
    expect(find.text('版本 0.2.31 (2033)'), findsOneWidget);
    expect(find.text('MIT License'), findsOneWidget);

    await tester.tap(find.byKey(const Key('about-source')));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'launch');
    expect(
      (calls.single.arguments as Map)['url'],
      'https://github.com/Liuxin4950/MissionBook',
    );
    expect(find.text('无法打开链接，可以复制后查看'), findsOneWidget);

    final licenseRow = find.byKey(const Key('about-license'));
    await tester.ensureVisible(licenseRow);
    await tester.tap(licenseRow);
    await tester.pumpAndSettle();
    expect(
      (calls.last.arguments as Map)['url'],
      'https://github.com/Liuxin4950/MissionBook/blob/main/missionbook-flutter/LICENSE',
    );

    final privacyRow = find.byKey(const Key('about-privacy-policy'));
    await tester.ensureVisible(privacyRow);
    await tester.tap(privacyRow);
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyPolicyPage), findsOneWidget);
    expect(find.text('2. 本地保存与云端边界'), findsOneWidget);
    final lastSection = find.text('7. 联系方式和政策更新');
    await tester.scrollUntilVisible(
      lastSection,
      300,
      scrollable: find.descendant(
        of: find.byType(PrivacyPolicyPage),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('7. 联系方式和政策更新'), findsOneWidget);
  });

  testWidgets('隐私政策在窄屏和大字号下可滚动阅读', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: const PrivacyPolicyPage(),
      ),
    );

    expect(find.text('1. 我们处理哪些信息'), findsOneWidget);
    final lastSection = find.text('7. 联系方式和政策更新');
    await tester.scrollUntilVisible(
      lastSection,
      300,
      scrollable: find.descendant(
        of: find.byType(PrivacyPolicyPage),
        matching: find.byType(Scrollable),
      ),
    );
    expect(lastSection, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
